import Foundation

/// A recording on this phone, made for one conversation.
struct Spoken: Codable, Equatable, Sendable {
    var id: String
    var chat: String
    /// In milliseconds since 1970.
    var started: Int
    /// How many seconds it is long. None while it is being made, and if the app ended meanwhile.
    var seconds: Double?
}

/// What comes of listening, as it happens.
enum Caught: Equatable, Sendable {
    /// Only where words come at once, as in the example.
    case word(String)
    /// How loud it is, from 0 to 1.
    case loud(Double)
    /// There is enough to keep.
    case something
    /// It ended by itself, as when the microphone is lost.
    case cut
    /// It never began, and no other app is why. The system's number for it is all that says more.
    case failed(Int)
}

/// One thing being said, until someone decides what becomes of it.
@MainActor protocol Recording: AnyObject {
    var heard: AsyncStream<Caught> { get }
    /// Whether it is kept as sound. If not, its words are all there is.
    var isSound: Bool { get }
    /// Stops listening. What was said stays on the phone. Nil if nothing of it is there.
    func end() async -> Spoken?
    /// Whether the system ended it before the person did. Known once it has ended.
    var wasCut: Bool { get }
    /// It has ended, and the person decides later what becomes of it.
    func keep()
    /// Stops listening and forgets it.
    func drop()
}

@MainActor protocol Microphone: AnyObject {
    /// Nil: the person hasn't been asked yet.
    var isAllowed: Bool? { get }
    func ask() async -> Bool
    func record(for chat: String) -> any Recording
    /// What was said and neither sent nor thrown away, such as before the app broke off. The oldest first.
    func left() -> [(spoken: Spoken, recording: any Recording)]
}
