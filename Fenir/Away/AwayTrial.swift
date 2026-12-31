import Network
import SwiftUI
import UIKit

/// A test of reaching a server from anywhere with a real phone: how long it takes, and what happens to the connection
/// when the phone sleeps or changes networks. It goes once the app does that by itself.
@MainActor @Observable final class AwayTrial {
    struct Line: Identifiable, Codable { var id = UUID(); var at = Date(); var text: String }
    /// The link is in a file, which goes with the app. The phone's key and the sign-in are in its keychain.
    private struct Saved { var link: AppLink; var own: Own }
    private struct Own: Codable { var phone: Data; var secret: String }

    static let shared = AwayTrial()
    private(set) var lines: [Line] = []
    private(set) var busy = false
    var isIn: Bool { saved != nil }

    @ObservationIgnored private var saved: Saved?
    @ObservationIgnored private var far: Far?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private let watch = NWPathMonitor()
    @ObservationIgnored private var network = ""
    @ObservationIgnored private var left: Date?
    private static let file = URL.applicationSupportDirectory.appending(path: "away-trial.json")
    private static let name = "away-trial"
    private static let log = URL.applicationSupportDirectory.appending(path: "away-trial-log.json")

    private init() {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        lines = (try? JSONDecoder().decode([Line].self, from: Data(contentsOf: Self.log))) ?? []
        if let link = try? JSONDecoder().decode(AppLink.self, from: Data(contentsOf: Self.file)), let own = Kept.read(Self.name).flatMap({ try? JSONDecoder().decode(Own.self, from: $0) }) { saved = Saved(link: link, own: own) }
        UIDevice.current.isBatteryMonitoringEnabled = true
        watch.pathUpdateHandler = { path in
            let name = path.status != .satisfied ? "no network" : path.usesInterfaceType(.wifi) ? "Wi-Fi" : path.usesInterfaceType(.cellular) ? "mobile data" : "another network"
            Task { @MainActor in await AwayTrial.shared.on(name) }
        }
        watch.start(queue: .main)
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { AwayTrial.shared.away() } }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in Task { @MainActor in await AwayTrial.shared.back() } }
    }

    /// Whether someone joined with this phone, without starting anything.
    static var isUsed: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// The first request of an app that was just opened.
    func opened() async {
        guard let saved, far == nil else { return }
        far = Far(link: saved.link, secret: saved.own.phone)
        await time("Opened the app")
        listen()
    }

    func join(_ typed: String) async {
        guard let link = AppLink(typed), let code = link.code, link.key != nil else { return say("That isn’t a code for this test.") }
        busy = true
        defer { busy = false }
        let phone = Far.newSecret(), new = Far(link: link, secret: phone), start = ContinuousClock.now
        do {
            let body = try JSONSerialization.data(withJSONObject: ["code": code, "password": UUID().uuidString, "device": "iPhone, trial", "keep": "secret"])
            let answer = try await new.ask("POST", "/v1/join", body: body)
            guard answer.status == 200, let secret = (try JSONSerialization.jsonObject(with: answer.body) as? [String: Any])?["secret"] as? String else {
                await new.end()
                return say("The server said no (\(answer.status)). A code works once.")
            }
            let next = Saved(link: link, own: Own(phone: phone, secret: secret))
            try Kept.write(JSONEncoder().encode(next.own), as: Self.name)
            try JSONEncoder().encode(link).write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            saved = next
            far = new
            say("Joined in \(ms(start)), \(await new.way ?? "")")
            listen()
        } catch {
            await new.end()
            say("Couldn’t join after \(ms(start)): \(error.localizedDescription)")
        }
    }

    /// Everything anew, as if the app had been closed.
    func again() async {
        busy = true
        defer { busy = false }
        listening?.cancel() // or it says that the connection ended
        await far?.close()
        await time("From nothing")
        listen()
    }

    func ask() async {
        busy = true
        defer { busy = false }
        await time("One request")
        await time("And another")
    }

    func forget() async {
        listening?.cancel()
        let old = far
        far = nil // so that what is still under way writes nothing more
        saved = nil
        try? FileManager.default.removeItem(at: Self.file)
        Kept.remove(Self.name)
        lines = []
        write()
        await old?.end()
    }

    private func away() { guard isIn else { return }; left = Date(); say("Left the app, battery \(battery)") }
    private func back() async {
        guard let left, far != nil else { return await opened() }
        self.left = nil
        let gone = Duration.seconds(Date().timeIntervalSince(left)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
        await time("Back after \(gone)\(await far?.isConnected == true ? "" : ", connection was gone"), battery \(battery)")
        listen()
    }

    private func on(_ name: String) async {
        guard name != network else { return }
        let first = network.isEmpty
        network = name
        guard !first, let far else { return }
        await far.moved()
        if name != "no network" { await time("Now on \(name)") } else { say("No network") }
    }

    private func time(_ what: String) async {
        guard let far, let saved else { return }
        let start = ContinuousClock.now
        for turn in 1...3 {
            do {
                let answer = try await far.ask("GET", "/v1/me", secret: saved.own.secret), way = await far.way ?? "no way"
                guard self.far === far else { return }
                return say("\(what): \(ms(start)), \(way), \(network)\(turn > 1 ? ", try \(turn)" : "")\(answer.status == 200 ? "" : ", said \(answer.status)")")
            } catch {
                guard self.far === far else { return }
                if turn == 3 { say("\(what): nothing after \(ms(start)), \(network). \(error.localizedDescription)") }
            }
        }
    }

    /// The updates stay open, as in the app itself. Every silence that is longer than it should be is written down.
    private func listen() {
        listening?.cancel()
        guard let far, let saved else { return }
        listening = Task {
            do { try await far.listen("/v1/updates", secret: saved.own.secret) { _ in } } catch {}
            if !Task.isCancelled { AwayTrial.shared.say("The open connection ended") }
        }
    }

    private var battery: String { "\(Int((UIDevice.current.batteryLevel * 100).rounded())) %\(UIDevice.current.batteryState == .unplugged ? "" : " (charging)")" }
    private func ms(_ start: ContinuousClock.Instant) -> String { "\(Int((ContinuousClock.now - start) / .milliseconds(1))) ms" }
    private func say(_ text: String) {
        lines.append(Line(text: text))
        write()
    }
    private func write() { try? JSONEncoder().encode(lines.suffix(500)).write(to: Self.log, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    var report: String { lines.map { "\($0.at.formatted(.iso8601.time(includingFractionalSeconds: false))) \($0.text)" }.joined(separator: "\n") }
}

struct AwayTrialView: View {
    @State private var trial = AwayTrial.shared
    @State private var typed = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if trial.isIn {
                        Text("Use the phone as always, at home and outside, and open the app now and then. Each time is written down here. Send the list back when you’re done.")
                            .foregroundStyle(Color.quiet)
                        HStack(spacing: 10) {
                            button("Ask") { await trial.ask() }
                            button("Start from nothing") { await trial.again() }
                        }
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(trial.lines.reversed()) { line in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(line.at, format: .dateTime.day().month().hour().minute().second()).font(.fenir(.text, 13)).foregroundStyle(Color.quiet)
                                    Text(line.text).foregroundStyle(Color.ink)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        Button("End the test on this phone") { Task { await trial.forget() } }.foregroundStyle(Color.broken).frame(minHeight: 44)
                    } else {
                        Text("Paste the test’s code. It works once and leads to an empty test server, not to your own Fenir.")
                            .foregroundStyle(Color.quiet)
                        TextField("fenir://open#…", text: $typed, axis: .vertical)
                            .lineLimit(2...5).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(14).background(Color.raised, in: .rect(cornerRadius: 14))
                            .accessibilityIdentifier("away-code")
                        button("Connect") { await trial.join(typed) }
                        if let last = trial.lines.last { Text(last.text).foregroundStyle(Color.ink) }
                    }
                }
                .font(.fenir(.text, 16))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .background(Color.page)
            .navigationTitle("Remote access test")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if trial.isIn { ToolbarItem(placement: .primaryAction) { ShareLink("Send the list", item: trial.report) } }
            }
        }
    }

    private func button(_ name: String, _ go: @escaping () async -> Void) -> some View {
        Button { if !trial.busy { Task { await go() } } } label: {
            Text(name).font(.fenir(.strong, 16)).foregroundStyle(Color.page)
                .padding(.horizontal, 18).frame(minHeight: 46)
                .background(Color.ink, in: .rect(cornerRadius: 14))
        }
        .opacity(trial.busy ? 0.5 : 1)
    }
}
