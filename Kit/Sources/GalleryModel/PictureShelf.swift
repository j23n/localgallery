import Foundation

/// Small pictures that this device made from the library's own and keeps, so
/// that it doesn't have to make them again. Any of them can go at any time.
public protocol PictureShelf: Sendable {
    /// Nil when it isn't there.
    func picture(_ name: String) -> Data?
    func has(_ name: String) -> Bool
    func keep(_ picture: Data, as name: String) throws
    /// Deletes all others.
    func keepOnly(_ names: Set<String>) throws
}
