import AVFAudio
@testable import Fenir
import Testing

@MainActor struct InterruptionTests {
    /// Only the begin of an interruption takes the microphone away. Its end must not stop a new recording.
    @Test func onlyItsBeginCounts() async throws {
        var times = 0
        let interruptions = Interruptions { times += 1 }
        func says(_ type: AVAudioSession.InterruptionType) async throws {
            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue])
            try await Task.sleep(for: .milliseconds(50))
        }
        try await says(.began)
        #expect(times == 1)
        try await says(.ended)
        #expect(times == 1)
        withExtendedLifetime(interruptions) {}
    }
}
