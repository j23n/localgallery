import Foundation
import GalleryModel
import SyncKit

/// What to tell the person about an error.
extension SyncedLibrary {
    static func sentence(_ error: any Error) -> String {
        switch error {
        case let error as SyncError: sentence(error)
        case is CloudDataCleared: "LocalGallery’s data was deleted in iCloud. Your photos are still on this device."
        case is CloudAccountChanged: "Another iCloud account is signed in on this device. Your library isn’t synced with it."
        case ObjectStoreError.unavailable(TestStore.offline): "Offline"
        case ObjectStoreError.unavailable(let reason): "The other devices can’t be reached: \(reason)"
        case let error as LibraryError: error.errorDescription ?? "Something went wrong."
        default: "Something went wrong: \(error)"
        }
    }

    /// It has no default, so that a new error needs a sentence.
    private static func sentence(_ error: SyncError) -> String {
        switch error {
        case .damaged, .unknownKeyring: "Something in iCloud is damaged, or hasn’t all arrived yet."
        case .untrusted: "It isn’t certain that this comes from your other device. Get a new code and try again."
        case .alreadySetUp: "There’s already a library here. Join it from this device instead."
        case .notSetUp: "This device isn’t in a library."
        case .notReady: "This device is still catching up with your other devices. Try again in a moment."
        case .thisDevice: "A device can’t remove itself. Remove it on another one."
        case .removed: "This device was removed from the library on another device."
        case .wrongCode: LibraryError.wrongCode.localizedDescription
        case .codeExpired: LibraryError.expired.localizedDescription
        case .incomplete: LibraryError.incomplete.localizedDescription
        case .keyringIncomplete: "The list of your devices in iCloud isn’t complete. Open LocalGallery on a device that has your library, and it puts the list right."
        case .notOnEverySide: "One of the devices can’t stay, because your devices don’t agree about it. Add it again afterwards."
        case .needsNewerApp: "Another device uses a newer version of LocalGallery. Update this one."
        case .keyringStalemate: "Your devices don’t agree on which of them are in the library. Your recovery code settles it."
        case .replaced: "This device’s copy is older than what it put into iCloud. The next sync puts it right."
        case .deleted: LibraryError.notFound.localizedDescription
        case .tooLarge: "This holds too much to be synced."
        case .unsound: "This change can’t be saved."
        case .inUse: "LocalGallery already has this library open."
        case .unreadableCopy: "The library on this device can’t be opened, because its key is missing."
        case .contentLost: "The content of a photo on this device is damaged."
        case .notUploadedYet: "The other device is still uploading this photo."
        case .notDownloaded: LibraryError.notReachable.localizedDescription
        }
    }

    /// Runs what the person asked for, and throws only what can be shown.
    func withSentences<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch is CancellationError { throw CancellationError() } catch let error as LibraryError {
            throw error
        } catch SyncError.wrongCode { throw LibraryError.wrongCode } catch { throw LibraryError.failed(Self.sentence(error)) }
    }
}
