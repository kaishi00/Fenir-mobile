import Foundation

/// Hears made-up words, one after the other.
@MainActor final class MadeUpMicrophone: Microphone {
    private let hears: (_ conversation: String) -> AsyncStream<String>

    init(_ hears: @escaping (_ conversation: String) -> AsyncStream<String>) { self.hears = hears }

    var isAllowed: Bool? { true }
    func ask() async -> Bool { true }
    func record(for chat: String) -> any Recording { Words(hears(chat)) }
    func left() -> [(spoken: Spoken, recording: any Recording)] { [] }

    private final class Words: Recording {
        let heard: AsyncStream<Caught>
        let isSound = false
        init(_ words: AsyncStream<String>) {
            heard = AsyncStream { into in
                let task = Task {
                    for await word in words { into.yield(.word(word)) }
                    into.finish()
                }
                into.onTermination = { _ in task.cancel() }
            }
        }
        func end() async -> Spoken? { nil }
        let wasCut = false
        func keep() {}
        func drop() {}
    }
}
