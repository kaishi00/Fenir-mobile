import Foundation

/// Streams to one server over a connection that is encrypted from end to end.
protocol Streams: AnyObject, Sendable {
    /// Sends a request. What it gives reads the answer, part by part, and nothing once that has ended.
    /// `mayGo` is asked right before anything of it is sent, and nothing is if it says no.
    func ask(_ request: Data, mayGo: @escaping @Sendable () -> Bool) async throws -> @Sendable () async throws -> Data
    /// Makes a connection if there is none.
    func connect() async throws
    /// The phone is on another network, or was asleep.
    func moved() async
    /// Nothing comes any more. The next request makes a new connection.
    func drop() async
    /// How much has arrived so far over the connection that there is. Nothing without one.
    func mark() async -> Mark?
    /// Like `drop`, if nothing at all arrived since then. A server that is there confirms whatever it gets, however long
    /// its answer takes and however slow the network is.
    func drop(ifNothingSince: Mark) async
}

struct Mark: Equatable, Sendable { var connection: Int, arrived: Int64 }

/// The way to a server that is known by its key, and not by an address that anyone could answer at.
final class FarWay: Way {
    struct Silent: Error {}
    /// There was no connection, so the server surely didn't get it.
    struct NotSent: Error {}

    private let streams: any Streams
    private let lock = NSLock()
    private nonisolated(unsafe) var heard = ContinuousClock.now
    /// The server says something every 20 seconds while the updates are open.
    private let silence: Duration
    /// Without anything from a server for so long after a request, it is gone. One that is there confirms it at once.
    private let gone: Duration

    init(_ streams: any Streams, silence: Duration = .seconds(45), gone: Duration = .seconds(10)) { (self.streams, self.silence, self.gone) = (streams, silence, gone) }

    /// Nobody waits for it, so it isn't asked for again until it is done.
    private nonisolated(unsafe) var isMaking = false

    func moved() async { await streams.moved() }

    /// Whether there is a connection by then. One that takes longer is still being made.
    func isOpen(within time: Duration) async -> Bool {
        if await streams.mark() != nil { return true }
        if time == .zero {
            // One that is being made is enough, however many ask meanwhile.
            guard lock.withLock({ defer { isMaking = true }; return !isMaking }) else { return false }
            Task { [self] in
                try? await streams.connect()
                lock.withLock { isMaking = false }
            }
            return false
        }
        let first = First<Bool>()
        Task { [streams] in first.end(.success((try? await streams.connect()) != nil)) }
        let end = Task { try await Task.sleep(for: time); first.end(.success(false)) }
        defer { end.cancel() }
        return await withTaskCancellationHandler { (try? await first.value()) ?? false } onCancel: { first.end(.success(false)) }
    }

    func ask(_ method: String, _ path: String, headers: [String: String], body: Data?, within seconds: TimeInterval) async throws -> Heard {
        let before = await streams.mark()
        // After Fenir started anew, nothing else says that the connection is dead.
        let look = before.map { before in
            Task { [streams, gone] in
                try await Task.sleep(for: gone)
                await streams.drop(ifNothingSince: before)
            }
        }
        defer { look?.cancel() }
        do { return try await answer(method, path, headers, body, .seconds(seconds)) } catch where error is Silent || error is NotSent {
            if let before { await streams.drop(ifNothingSince: before) }
            throw error
        }
    }

    private func answer(_ method: String, _ path: String, _ headers: [String: String], _ body: Data?, _ time: Duration) async throws -> Heard {
        try await within(time) { [self] in
            var answer: Heard?
            try await read(method, path, headers, body, silence: time) { part in
                switch part {
                case .began(let status, let headers): answer = Heard(status: status, headers: headers, body: Data())
                case .bytes(let data): answer?.body += data
                }
            }
            guard let answer else { throw Http.Broken() }
            return answer
        }
    }

    func load(_ path: String, headers: [String: String], to file: URL) async throws -> Int {
        // However large it is, it goes on for as long as something comes.
        let half = URL.temporaryDirectory.appending(path: UUID().uuidString)
        guard FileManager.default.createFile(atPath: half.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? FileManager.default.removeItem(at: half) }
        let into = try FileHandle(forWritingTo: half)
        defer { try? into.close() }
        var status = 0
        try await read("GET", path, headers, nil) { part in
            switch part {
            case .began(let its, _): status = its
            case .bytes(let data): if status == 200 { try into.write(contentsOf: data) }
            }
        }
        if status == 200 { try FileManager.default.moveItem(at: half, to: file) }
        return status
    }

    func listen(_ path: String, headers: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
        AsyncThrowingStream { into in
            let task = Task { [self] in
                do {
                    try await read("GET", path, headers, nil) { part in
                        switch part {
                        case .began(let status, let headers): into.yield(.began(status: status, type: headers["content-type"] ?? ""))
                        case .bytes(let data): into.yield(.bytes(data))
                        }
                    }
                    into.finish()
                } catch { into.finish(throwing: error) }
            }
            into.onTermination = { _ in task.cancel() }
        }
    }

    private func read(_ method: String, _ path: String, _ headers: [String: String], _ body: Data?, silence: Duration? = nil, _ take: (Http.Reader.Part) throws -> Void) async throws {
        let silence = silence ?? self.silence
        let next: @Sendable () async throws -> Data
        let decided = Once()
        do {
            next = try await within(silence) { [streams] in try await streams.ask(Http.request(method, path, headers: headers, body: body)) { decided.isFirst() } }
        } catch {
            // Either it was let go or it is held back from now on, so nobody hears that it wasn't sent while it still goes.
            let isHeldBack = decided.isFirst()
            throw isHeldBack && !(error is CancellationError) ? NotSent() : error
        }
        var reader = Http.Reader()
        while !reader.isOver {
            try Task.checkCancellation()
            let data = try await within(silence, next)
            lock.withLock { heard = .now }
            if data.isEmpty {
                if reader.canEnd { return }
                throw Http.Broken()
            }
            for part in try reader.take(data) { try take(part) }
        }
    }

    /// What reads from the network may not hear that it isn't wanted any more, so nobody waits for it then.
    private func within<T: Sendable>(_ time: Duration, _ f: @escaping @Sendable () async throws -> T) async throws -> T {
        let first = First<T>()
        let work = Task { first.end(await Result.of(f)) }
        let wait = Task {
            try await Task.sleep(for: time)
            // What came at the last moment still counts, and so does its connection.
            guard first.end(.failure(Silent())) else { return }
            // One slow answer says nothing about the connection as long as others come.
            let isDead = lock.withLock {
                guard ContinuousClock.now - heard > silence / 2 else { return false }
                // The next connection gets its own time.
                heard = .now
                return true
            }
            if isDead { await streams.drop() }
        }
        defer { work.cancel(); wait.cancel() }
        return try await withTaskCancellationHandler { try await first.value() } onCancel: { first.end(.failure(CancellationError())) }
    }
}

/// Of all who ask, one is the first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var isDecided = false
    func isFirst() -> Bool { lock.withLock { defer { isDecided = true }; return !isDecided } }
}

/// Whichever of some is there first. Without any, why the last one isn't.
final class First<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var left: Int
    private var result: Result<T, any Error>?
    private var waits: CheckedContinuation<T, any Error>?

    init(of count: Int = 1) { left = count }

    /// Whether it still counted.
    @discardableResult func end(_ with: Result<T, any Error>) -> Bool {
        let (counts, waiting): (Bool, CheckedContinuation<T, any Error>?) = lock.withLock {
            guard result == nil else { return (false, nil) }
            left -= 1
            if case .failure = with, left > 0 { return (true, nil) }
            result = with
            defer { waits = nil }
            return (true, waits)
        }
        waiting?.resume(with: with)
        return counts
    }
    func value() async throws -> T {
        try await withCheckedThrowingContinuation { on in
            let now: Result<T, any Error>? = lock.withLock {
                if result == nil { waits = on }
                return result
            }
            if let now { on.resume(with: now) }
        }
    }
}

extension Result where Failure == any Error, Success: Sendable {
    static func of(_ f: @Sendable () async throws -> Success) async -> Self { do { return .success(try await f()) } catch { return .failure(error) } }
}
