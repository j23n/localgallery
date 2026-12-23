import GalleryModel
import SyncKit

extension SyncedLibrary {
    public func checkRecoveryCode(_ text: String) async throws {
        guard let code = RecoveryCode(text) else { throw LibraryError.wrongCode }
        // None for a code that was replaced.
        guard try await withSentences({ try await engine.keyringSides(with: code) }).isEmpty == false else { throw LibraryError.wrongCode }
    }

    public func changeRecoveryCode(from current: String, to new: String) async throws {
        guard let current = RecoveryCode(current), let new = RecoveryCode(new) else { throw LibraryError.wrongCode }
        try await withSentences { try await engine.changeRecoveryCode(from: current, to: new) }
        wake()
    }
}
