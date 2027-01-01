import XCTest

extension XCTestCase {
    /// Says which of Fenir's promises a test shows, as `.shows` does where tests have traits. scripts/needs.mjs reads it.
    func shows(_ promises: String...) {}
}
