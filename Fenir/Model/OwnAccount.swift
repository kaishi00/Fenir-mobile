import Foundation

/// What a person has of their own in Fenir besides their bots, and who else is there. Errors are sentences to show.
@MainActor protocol OwnAccount: AnyObject {
    var me: Wire.Me { get }
    /// What all of their bots know about them.
    func about() async throws -> String
    /// `was`: as it was when the person began, so that nothing written elsewhere meanwhile is lost.
    func saveAbout(_ text: String, was: String) async throws -> String
    func devices() async throws -> [Wire.Device]
    func signOut(_ device: String) async throws
    /// Signs all their other devices out.
    func change(password now: String, to next: String) async throws
    func people() async throws -> [Wire.Someone]
    /// Only the owner can ask for them.
    func invites() async throws -> [Wire.Invite]
    func invite(_ name: String, as role: String) async throws -> Wire.NewInvite
    func withdraw(_ invite: String) async throws
    /// What the person's requests to models took in the last 30 days.
    func spent() async throws -> [Wire.Spent]
    /// The names of their accounts at providers, by ID.
    func accountNames() async throws -> [String: String]
    /// What someone opens to join.
    func link(_ code: String) -> URL?
}
