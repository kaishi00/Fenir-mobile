import Foundation

private final class Here {}

/// A file that comes with the tests.
func testFile(_ name: String) -> URL { Bundle(for: Here.self).url(forResource: name, withExtension: "json")! }
