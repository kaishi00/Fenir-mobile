import Network
import SafariServices
import SwiftUI

/// One thing that is being done, and why it didn't work.
@MainActor @Observable final class Trying {
    private(set) var isBusy = false
    var problem: String?

    /// `unsure`: what to say when no answer came.
    func go(unsure: String? = nil, _ f: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        problem = nil
        Task {
            do { try await f() } catch is CancellationError {} catch let no as NoAnswer { problem = unsure ?? no.inWords } catch { problem = error.inWords }
            isBusy = false
        }
    }
}

/// What a form does when it is filled in.
struct Go: View {
    let title: LocalizedStringResource
    let busy: LocalizedStringResource
    let trying: Trying
    var isOff = false
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(spacing: 10) {
                if trying.isBusy { Sign(activity: .thinks, size: 16, tint: .page) }
                Text(trying.isBusy ? busy : title).font(.fenir(.strong, 17)).multilineTextAlignment(.center)
            }
            .foregroundStyle(isOff ? Color.quiet : Color.page).padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(isOff ? Color.clear : Color.ink, in: .mainButton)
            // Only an edge: filled, it would look like one more place to write.
            .overlay { if isOff { UnevenRoundedRectangle.mainButton.strokeBorder(Color.edge) } }
        }
        .buttonStyle(Press())
        .disabled(isOff || trying.isBusy)
        .padding(.top, 18)
    }
}

/// A button of words alone.
struct Quiet: View {
    let title: LocalizedStringResource
    let press: () -> Void

    var body: some View {
        Button(action: press) { Text(title).font(.fenir(.strong, 16)).foregroundStyle(Color.turn).multilineTextAlignment(.leading).frame(minHeight: 48).contentShape(.rect) }.buttonStyle(Press())
    }
}

/// A place to write with what it is for above it. `isSecret`: it is never shown, kept or suggested.
struct Entry: View {
    let title: LocalizedStringResource
    @Binding var text: String
    var prompt = ""
    var isSecret = false
    var kind = UIKeyboardType.asciiCapable
    var go: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.fenir(.medium, 15)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
            Group {
                if isSecret { SecureField(text: $text, prompt: Text(verbatim: "")) { Text(title) }.textContentType(.init(rawValue: "")) } else {
                    TextField(text: $text, prompt: Text(verbatim: prompt).foregroundStyle(Color.quiet.opacity(0.6))) { Text(title) }.keyboardType(kind)
                }
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(go).modifier(PlaceToWrite(color: .raised))
        }
        .padding(.top, 16)
    }
}

/// A switch with what it does.
struct Turn: View {
    let title: LocalizedStringResource
    let more: Text
    let isOn: Bool
    var isBusy = false
    let turn: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding { isOn } set: { if !isBusy { turn($0) } }) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.fenir(.medium, 17)).foregroundStyle(Color.ink)
                more.font(.fenir(.text, 14)).foregroundStyle(Color.quiet)
            }
            .padding(.trailing, 12)
        }
        .padding(.trailing, 2).tint(.turn).padding(.vertical, 12)
    }
}

/// A page of someone else's, in Safari's own view. Fenir sees nothing of what is typed there.
struct Outside: UIViewControllerRepresentable {
    struct Page: Identifiable { let url: URL; var id: String { url.absoluteString } }
    let page: Page
    func makeUIViewController(context _: Context) -> SFSafariViewController { SFSafariViewController(url: page.url) }
    func updateUIViewController(_: SFSafariViewController, context _: Context) {}
}

/// Waits on this phone for the browser at the end of a sign-in. Nothing outside the phone can reach it.
@MainActor final class LandingPlace {
    private var listener: NWListener?
    private nonisolated static let queue = DispatchQueue(label: "fenir.landing")

    func open(_ landing: Landing, found: @escaping @MainActor (String) -> Void) {
        close()
        guard let port = NWEndpoint.Port(rawValue: landing.port) else { return }
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        how.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: how) else { return } // then the person brings the address by hand
        listener.newConnectionHandler = { connection in
            connection.start(queue: Self.queue)
            Self.read(connection, Data(), landing) { address in Task { @MainActor in found(address) } }
        }
        listener.start(queue: Self.queue)
        self.listener = listener
    }

    func close() {
        listener?.cancel()
        listener = nil
    }

    private nonisolated static func read(_ connection: NWConnection, _ before: Data, _ landing: Landing, found: @escaping @Sendable (String) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, isLast, error in
            let got = before + (data ?? Data())
            guard error == nil, !got.isEmpty else { return connection.cancel() }
            // A browser sends far less than this.
            guard got.range(of: Data("\r\n\r\n".utf8)) != nil || isLast || got.count > 65536 else { return read(connection, got, landing, found: found) }
            let address = landing.address(String(decoding: got, as: UTF8.self))
            connection.send(content: Landing.page(address != nil), completion: .contentProcessed { _ in connection.cancel() })
            if let address { found(address) }
        }
    }
}
