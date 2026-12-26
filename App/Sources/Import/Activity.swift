import GalleryModel
import SyncKitUI

/// Something that the app works on for a while.
struct Activity: Identifiable, Equatable {
    /// In the order in which they show.
    enum Kind: String {
        case files, applePhotos, sync, faces, tags

        var name: String {
            switch self {
            case .files: "Files"
            case .applePhotos: "Apple Photos"
            case .sync: "Sync"
            case .faces: LookKind.faces.name
            case .tags: LookKind.tags.name
            }
        }

        var symbol: String {
            switch self {
            case .files: "folder"
            case .applePhotos: "photo.on.rectangle.angled"
            case .sync: SyncSummary.pageSymbol
            case .faces: LookKind.faces.symbol
            case .tags: LookKind.tags.symbol
            }
        }

        var look: LookKind? { LookKind(rawValue: rawValue) }
    }

    let kind: Kind
    /// Bytes for sync, and photos for the others.
    let done: Int
    /// Nothing while the first sync gets ready: nobody knows yet how long that takes.
    let total: Int

    var id: Kind { kind }
    var isImport: Bool { kind == .files || kind == .applePhotos }
    var isOpen: Bool { done < total || total == 0 }
}

/// All that the app works on now.
struct Activities: Equatable {
    let list: [Activity]

    init(
        files: ImportProgress?, applePhotos: OutsideProgress?, syncing: SyncLook.Status? = nil, tagging: Tagging,
        faces: FaceFinding
    ) {
        var list: [Activity] = []
        if let files { list.append(Activity(kind: .files, done: files.done, total: files.total)) }
        if let applePhotos {
            list.append(Activity(kind: .applePhotos, done: applePhotos.done, total: applePhotos.total))
        }
        switch syncing {
        case .starting: list.append(Activity(kind: .sync, done: 0, total: 0))
        // A few files are gone in a moment. The sync status says so too.
        case .uploading(let upload, let files) where files >= 20:
            list.append(Activity(kind: .sync, done: Int(upload.done), total: Int(upload.total)))
        default: break
        }
        func look(_ kind: Activity.Kind, _ isOn: Bool, _ progress: LookProgress?) {
            guard isOn, let progress else { return }
            list.append(Activity(kind: kind, done: progress.done, total: progress.total))
        }
        look(.faces, faces.isOn == true && faces.isPossible, faces.look.progress)
        look(.tags, tagging.isOn, tagging.look.progress)
        self.list = list
    }

    @MainActor init(_ app: AppModel, _ library: LibraryModel) {
        // The Mac has the one, an iPhone or iPad the other.
        let photos = app.photosImport.flatMap { $0.isCopying ? $0.progress : nil } ?? app.newPhotos?.progress
        self.init(
            files: library.importing, applePhotos: photos, syncing: SyncLook(app, library.state)?.status,
            tagging: library.state.tagging, faces: library.state.faceFinding)
    }

    /// How much is done of what has the most left to do. Together they would
    /// say little: faces and tags count the whole library, an import only its
    /// own photos.
    var fraction: Double { list.filter { $0.total > 0 }.map { Double($0.done) / Double($0.total) }.min() ?? 0 }

    /// One line about all of it. What's done already is left out, unless an
    /// import is about to bring more.
    var title: String {
        let isImporting = list.contains { $0.isImport && $0.isOpen }
        let open = list.filter { $0.isOpen || isImporting && !$0.isImport }
        let shown = open.isEmpty ? list : open
        let finds = shown.filter { $0.kind.look != nil }.map { $0.kind == .faces ? "faces" : "tags" }
        let sync = shown.first { $0.kind == .sync }
        if shown.count == 1, let only = shown.first {
            if only.kind == .sync {
                guard only.total > 0 else { return "Syncing for the first time" }
                return "Uploading \(Words.bytes(Int64(only.done))) of \(Words.bytes(Int64(only.total)))"
            }
            let count = "\(only.done.formatted()) of \(only.total.formatted())"
            return only.isImport ? "Importing \(count)" : "Finding \(finds.joined()), \(count)"
        }
        var parts: [String] = []
        if shown.contains(where: \.isImport) { parts.append("importing") }
        if let sync { parts.append(sync.total > 0 ? "uploading" : "syncing") }
        if !finds.isEmpty { parts.append("finding \(finds.joined(separator: " and "))") }
        let what = parts.joined(separator: parts.count == 2 && finds.count < 2 ? " and " : ", ")
        return "\(Words.capitalized(what)), \(Int(fraction * 100))%"
    }
}
