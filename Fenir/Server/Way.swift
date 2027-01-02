import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A way to reach a Fenir. One that has an address is asked over the system's own HTTP.
protocol Way: Sendable {
    func ask(_ method: String, _ path: String, headers: [String: String], body: Data?, within seconds: TimeInterval) async throws -> Heard
    /// What comes for as long as the connection stands. It ends with an error when that breaks.
    func listen(_ path: String, headers: [String: String]) -> AsyncThrowingStream<Piece, any Error>
    /// A whole file, straight into one of this phone, however large it is. Gives the status. Nothing is written with another than 200.
    func load(_ path: String, headers: [String: String], to file: URL) async throws -> Int
    /// The part of it that surely leads to the one it was made for. What that says may change where later requests go.
    var surest: any Way { get }
}

extension Way {
    var surest: any Way { self }
    func load(_ path: String, headers: [String: String], to file: URL) async throws -> Int {
        let heard = try await ask("GET", path, headers: headers, body: nil, within: 600)
        if heard.status == 200 { try heard.body.write(to: file) }
        return heard.status
    }
}

struct Heard: Sendable {
    var status: Int
    var headers: [String: String] = [:]
    var body: Data
}

enum Piece: Sendable {
    /// Comes first, once.
    case began(status: Int, type: String)
    case bytes(Data)
}

final class AddressWay: Way {
    let address: URL
    private let session: URLSession
    private let listener = Listener()

    private static let lock = NSLock()
    private nonisolated(unsafe) static var last: AddressWay?
    /// The same one again, whose connections are still open.
    static func at(_ address: URL) -> AddressWay {
        lock.withLock {
            if let last, last.address == address { return last }
            let new = AddressWay(address)
            last = new
            return new
        }
    }

    init(_ address: URL) {
        self.address = address
        // Nothing of an answer stays on the phone but what the app itself saves.
        let how = URLSessionConfiguration.ephemeral
        how.httpCookieStorage = nil
        how.urlCache = nil
        how.timeoutIntervalForResource = 7 * 24 * 3600 // for the updates. Each request has its own time
        session = URLSession(configuration: how, delegate: listener, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    private func request(_ method: String, _ path: String, _ headers: [String: String], _ seconds: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: address.absoluteString.trimmingSuffix("/") + path)!, timeoutInterval: seconds)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    func ask(_ method: String, _ path: String, headers: [String: String], body: Data?, within seconds: TimeInterval) async throws -> Heard {
        var request = request(method, path, headers, seconds)
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var all: [String: String] = [:]
        for (name, value) in http.allHeaderFields { if let name = name as? String, let value = value as? String { all[name.lowercased()] = value } }
        return Heard(status: http.statusCode, headers: all, body: data)
    }

    #if os(iOS)
    func load(_ path: String, headers: [String: String], to file: URL) async throws -> Int {
        // The time is for each piece of it, not for all.
        let (got, response) = try await session.download(for: request("GET", path, headers, 60))
        defer { try? FileManager.default.removeItem(at: got) }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 200 { try FileManager.default.moveItem(at: got, to: file) }
        return http.statusCode
    }
    #endif

    func listen(_ path: String, headers: [String: String]) -> AsyncThrowingStream<Piece, any Error> {
        // The server says something every 20 seconds, so a connection that is silent for longer is dead.
        let task = session.dataTask(with: request("GET", path, headers, 45))
        return AsyncThrowingStream { into in
            listener.add(into, for: task.taskIdentifier)
            into.onTermination = { _ in task.cancel() }
            task.resume()
        }
    }

    private final class Listener: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var open: [Int: AsyncThrowingStream<Piece, any Error>.Continuation] = [:]

        func add(_ into: AsyncThrowingStream<Piece, any Error>.Continuation, for task: Int) { lock.withLock { open[task] = into } }
        private func of(_ task: URLSessionTask) -> AsyncThrowingStream<Piece, any Error>.Continuation? { lock.withLock { open[task.taskIdentifier] } }

        func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let http = response as? HTTPURLResponse
            of(dataTask)?.yield(.began(status: http?.statusCode ?? 0, type: http?.value(forHTTPHeaderField: "content-type") ?? ""))
            completionHandler(.allow)
        }
        func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { of(dataTask)?.yield(.bytes(data)) }
        func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            lock.withLock { open.removeValue(forKey: task.taskIdentifier) }?.finish(throwing: error)
        }
        /// Fenir never sends anyone elsewhere, and the sign-in must not go to whoever does.
        func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

private extension String {
    func trimmingSuffix(_ end: String) -> String { hasSuffix(end) ? String(dropLast(end.count)) : self }
}

/// The server answered, and it was no. `why` is a sentence to show, in the person's language.
struct Refused: Error, Equatable {
    var status: Int
    var why: String
    /// Seconds until it is worth another try.
    var wait: Int = 0
    /// How many bytes of a file are there, if the ones before these are missing.
    var has: Int?
}

/// No answer. Whether the server got it isn't known.
struct NoAnswer: Error {}

/// Asks one Fenir, as one person once someone is signed in. Nothing here asks a second time by itself.
struct Asker: Sendable {
    let way: any Way
    var secret: String?
    /// For the errors that the server writes.
    var language = Locale.preferredLanguages.first ?? "en"

    var headers: [String: String] {
        var all = ["accept-language": language]
        if let secret { all["authorization"] = "Bearer \(secret)" }
        return all
    }

    func ask<T: Decodable>(_ what: T.Type, _ method: String, _ path: String, _ body: (some Encodable)? = String?.none, within seconds: TimeInterval = 60) async throws -> T {
        try await ask(what, method, path, data: body.map { try JSONEncoder().encode($0) }, type: "application/json", within: seconds)
    }

    func ask<T: Decodable>(_: T.Type, _ method: String, _ path: String, data: Data?, type: String, within seconds: TimeInterval = 60) async throws -> T {
        var headers = headers
        if data != nil { headers["content-type"] = type }
        let heard: Heard
        do { heard = try await way.ask(method, path, headers: headers, body: data, within: seconds) } catch {
            if Task.isCancelled { throw CancellationError() }
            throw NoAnswer()
        }
        if (200..<300).contains(heard.status) {
            guard let answer = try? JSONDecoder().decode(T.self, from: heard.body) else { throw NoAnswer() }
            return answer
        }
        // Something between the phone and Fenir may answer too, and then nobody said that it is a no.
        guard let no = try? JSONDecoder().decode(No.self, from: heard.body) else { throw NoAnswer() }
        throw Refused(status: heard.status, why: no.error, wait: heard.headers["retry-after"].flatMap { Int($0) } ?? 0, has: no.has)
    }
}

/// How the server says no.
struct No: Decodable { var error: String; var has: Int? }

/// For an answer of which only matters that it came.
struct Anything: Decodable {}
