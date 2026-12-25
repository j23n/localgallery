import GalleryModel

/// Something that the app works on for a while.
struct Activity: Identifiable, Equatable {
    /// In the order in which they show.
    enum Kind: String {
        case files, applePhotos, faces, tags

        var name: String {
            switch self {
            case .files: "Files"
            case .applePhotos: "Apple Photos"
            case .faces: LookKind.faces.name
            case .tags: LookKind.tags.name
            }
        }

        var symbol: String {
            switch self {
            case .files: "folder"
            case .applePhotos: "photo.on.rectangle.angled"
            case .faces: LookKind.faces.symbol
            case .tags: LookKind.tags.symbol
            }
        }

        var look: LookKind? { LookKind(rawValue: rawValue) }
    }

    let kind: Kind
    let done: Int
    let total: Int

    var id: Kind { kind }
    var isImport: Bool { kind == .files || kind == .applePhotos }
}

/// All that the app works on now.
struct Activities: Equatable {
    let list: [Activity]

    init(files: ImportProgress?, applePhotos: OutsideProgress?, tagging: Tagging, faces: FaceFinding) {
        var list: [Activity] = []
        if let files { list.append(Activity(kind: .files, done: files.done, total: files.total)) }
        if let applePhotos {
            list.append(Activity(kind: .applePhotos, done: applePhotos.done, total: applePhotos.total))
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
            files: library.importing, applePhotos: photos, tagging: library.state.tagging,
            faces: library.state.faceFinding)
    }

    /// How much is done of what has the most left to do. Together they would
    /// say little: faces and tags count the whole library, an import only its
    /// own photos.
    var fraction: Double { list.map { Double($0.done) / Double(max(1, $0.total)) }.min() ?? 0 }

    /// One line about all of it. What's done already is left out, unless an
    /// import is about to bring more.
    var title: String {
        let isImporting = list.contains { $0.isImport && $0.done < $0.total }
        let open = list.filter { $0.done < $0.total || isImporting && !$0.isImport }
        let shown = open.isEmpty ? list : open
        let finds = shown.filter { !$0.isImport }.map { $0.kind == .faces ? "faces" : "tags" }
        let imports = shown.count - finds.count
        if shown.count == 1, let only = shown.first {
            let count = "\(only.done.formatted()) of \(only.total.formatted())"
            return only.isImport ? "Importing \(count)" : "Finding \(finds.joined()), \(count)"
        }
        let found = finds.joined(separator: " and ")
        let what =
            switch (imports > 0, finds.count) {
            case (false, _): "Finding \(found)"
            case (true, 0): "Importing"
            case (true, 1): "Importing and finding \(found)"
            default: "Importing, finding \(found)"
            }
        return "\(what), \(Int(fraction * 100))%"
    }
}
