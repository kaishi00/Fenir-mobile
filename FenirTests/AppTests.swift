import Foundation
import Testing

/// These run inside the app, so they pass only if it starts.
struct AppTests {
    /// Signing, notifications and what the app saves on the phone hang on this name.
    @Test func keepsItsIdentifier() {
        #expect(Bundle.main.bundleIdentifier == "com.milim.fenir")
    }
}
