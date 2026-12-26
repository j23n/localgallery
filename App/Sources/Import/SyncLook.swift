import GalleryModel
import SwiftUI
import SyncKitUI

/// How the app is doing with sync, and what the activity says about it.
@MainActor
struct SyncLook {
    enum Status: Equatable {
        /// The first sync sends what the library knows about every photo. The
        /// files go up after it.
        case starting
        case uploading(Transfer, files: Int)
        /// Anything else on its way, such as what another device added.
        case busy
        /// It didn't work, or the person has to decide something.
        case waiting
        case done
    }

    let status: Status
    let headline: SyncHeadline

    /// Nil while sync is off, and in a build that can't sync.
    init?(_ app: AppModel, _ library: LibraryState) {
        guard app.canSync, let syncing = app.syncing, let headline = syncing.headline else { return nil }
        self.init(
            headline, isFirst: syncing.isFirstSync, upload: library.sync.upload, files: syncing.transfers.uploadsLeft)
    }

    init(_ headline: SyncHeadline, isFirst: Bool, upload: Transfer?, files: Int) {
        self.headline = headline
        status =
            switch headline.kind {
            case .waits: .waiting
            case _ where isFirst: .starting
            case .good: .done
            case .busy: if let upload, files > 0 { .uploading(upload, files: files) } else { .busy }
            }
    }

    /// The status in a few words.
    var brief: String {
        switch status {
        case .starting: "Getting ready"
        case .uploading(let upload, _): "\(Words.bytes(upload.done)) of \(Words.bytes(upload.total))"
        case .busy: "Syncing"
        case .waiting: "Waiting"
        case .done: "Up to date"
        }
    }

    /// Nil when nobody knows how far it is, or nothing is left to do.
    var fraction: Double? { if case .uploading(let upload, _) = status { upload.fraction } else { nil } }

    var filesLeft: String? {
        guard case .uploading(_, let files) = status else { return nil }
        return files == 1 ? "1 file left" : "\(files.formatted()) files left"
    }

    /// What it does now, or why it waits.
    var text: String {
        switch status {
        case .starting:
            "LocalGallery sends your albums, people and what it knows about each photo. The photos themselves follow. You can go on using it."
        case .uploading:
            "Your photos go to your iCloud. You can go on using LocalGallery. If you quit it, the upload goes on the next time you open it."
        case .busy: headline.detail ?? "LocalGallery brings your devices up to date. You can go on using it."
        case .waiting: headline.detail ?? "It’s tried again by itself."
        case .done: "What you change goes to your other devices after a few seconds."
        }
    }
}
