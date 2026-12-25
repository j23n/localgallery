import GalleryModel

/// Something that the app works on for a while.
struct Activity: Identifiable, Equatable {
    /// In the order in which they show.
    enum Kind { case files, applePhotos, faces, tags }

    let kind: Kind
    let done: Int
    let total: Int

    var id: Kind { kind }
    var isImport: Bool { kind == .files || kind == .applePhotos }
}

/// All that the app works on now.
struct Activities: Equatable {
    let list: [Activity]
    /// What an import looks for on each photo that it brings, so that it has no
    /// number of its own.
    let alongside: [Activity.Kind]

    init(files: ImportProgress?, applePhotos: OutsideProgress?, tagging: Tagging, faces: FaceFinding) {
        var list: [Activity] = []
        if let files { list.append(Activity(kind: .files, done: files.done, total: files.total)) }
        if let applePhotos {
            list.append(Activity(kind: .applePhotos, done: applePhotos.done, total: applePhotos.total))
        }
        var alongside: [Activity.Kind] = []
        let isImporting = !list.isEmpty
        func look(_ kind: Activity.Kind, _ isOn: Bool, _ progress: LookProgress?) {
            guard isOn else { return }
            if let progress {
                list.append(Activity(kind: kind, done: progress.done, total: progress.total))
            } else if isImporting {
                alongside.append(kind)
            }
        }
        look(.faces, faces.isOn == true && faces.isPossible, faces.progress)
        look(.tags, tagging.isOn, tagging.progress)
        self.list = list
        self.alongside = alongside
    }

    @MainActor init(_ app: AppModel, _ library: LibraryModel) {
        // The Mac has the one, an iPhone or iPad the other.
        let photos = app.photosImport.flatMap { $0.isCopying ? $0.progress : nil } ?? app.newPhotos?.progress
        self.init(
            files: library.importing, applePhotos: photos, tagging: library.state.tagging,
            faces: library.state.faceFinding)
    }

    /// How much of everything together is done.
    var fraction: Double {
        let total = list.reduce(0) { $0 + $1.total }
        return total > 0 ? Double(list.reduce(0) { $0 + $1.done }) / Double(total) : 0
    }

    /// One line about all of it. What's done already is left out.
    var title: String {
        let open = list.filter { $0.done < $0.total }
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
