import Foundation

/// An outside library that says what's new in it, so that its new photos can
/// be copied one by one.
public protocol WatchedOutsideLibrary: OutsideLibrary {
    /// Whether the app may see the photos there. It doesn't ask the person.
    var access: OutsideAccess { get async }
    /// Asks the person, if nobody has before.
    func askForAccess() async -> OutsideAccess

    /// The photos that were added there since a date, as far as they're new or
    /// changed since the last look.
    /// - Parameter mark: where the last look ended; nil for all of them.
    func news(since start: Date, after mark: Data?) async throws -> OutsideNews

    /// What it has for these photos, newest first. Those it no longer has are
    /// missing.
    func photos(_ ids: Set<OutsidePhoto.ID>) async throws -> [OutsidePhoto]

    /// Deletes photos there, once the person has confirmed it to the system.
    /// - Returns: whether they did.
    func delete(_ ids: Set<OutsidePhoto.ID>) async throws -> Bool
}

public enum OutsideAccess: Hashable, Sendable {
    case notAsked
    case all
    /// Only the photos that the person picked, so new ones don't show.
    case limited
    case denied
}

public struct OutsideNews: Hashable, Sendable {
    public var photos: Set<OutsidePhoto.ID>
    /// Where this look ended, for the next one.
    public var mark: Data

    public init(photos: Set<OutsidePhoto.ID> = [], mark: Data = Data()) {
        self.photos = photos
        self.mark = mark
    }
}
