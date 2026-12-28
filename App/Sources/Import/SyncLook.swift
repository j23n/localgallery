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
        /// The last try didn't work, and the next one comes by itself. Or files
        /// wait until the device is off cellular data.
        case waiting
        /// Something on the Sync page waits for the person's answer.
        case asking
        case done
    }

    let status: Status
    let headline: SyncHeadline

    /// Nil while sync is off.
    init?(_ app: AppModel, _ library: LibraryState) {
        guard let syncing = app.syncing, let headline = syncing.headline else { return nil }
        self.init(
            headline, asksPerson: syncing.badge > 0, isFirst: syncing.isFirstSync, upload: library.sync.upload,
            files: syncing.transfers.uploadsLeft)
    }

    init(_ headline: SyncHeadline, asksPerson: Bool = false, isFirst: Bool, upload: Transfer?, files: Int) {
        self.headline = headline
        status =
            switch headline.kind {
            case .waits: asksPerson ? .asking : .waiting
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
        // Such as "2 questions for you".
        case .asking: headline.title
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
            "Your photos go up encrypted, so that your other devices can get them. You can go on using LocalGallery. If you quit it, the upload goes on the next time you open it."
        case .busy: headline.detail ?? "LocalGallery brings your devices up to date. You can go on using it."
        case .waiting: headline.detail ?? "It’s tried again by itself."
        case .asking:
            [
                headline.detail.map { $0.hasSuffix(".") ? $0 : $0 + "." },
                "The Sync page in the settings says what it needs from you.",
            ]
            .compactMap(\.self).joined(separator: " ")
        case .done: "What you change goes to your other devices after a few seconds."
        }
    }
}
