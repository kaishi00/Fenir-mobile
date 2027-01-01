import Testing

/// Says which of Fenir's promises a test shows, by their IDs in contract/behaviors.ts there. scripts/needs.mjs reads it.
struct Shows: TestTrait, SuiteTrait {}

extension Trait where Self == Shows {
    static func shows(_ promises: String...) -> Self { Shows() }
}
