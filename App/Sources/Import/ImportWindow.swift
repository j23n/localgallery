#if os(macOS)
    import GalleryModel
    import SwiftUI
    import SyncKitUI

    /// Brings an Apple Photos library over, step by step. It also shows what
    /// else the app works on.
    struct ImportWindow: View {
        static let id = "photos-import"

        @Environment(AppModel.self) private var app

        var body: some View {
            Group {
                if let model = app.photosImport {
                    HStack(spacing: 0) {
                        ImportSteps(model: model)
                        ImportPage(model: model)
                    }
                } else if let library = app.library {
                    ActivityPage(library: library)
                } else {
                    ContentUnavailableView(
                        "Open your library first", systemImage: "photo.stack",
                        description: Text("Then the import can copy your photos into it."))
                }
            }
            .frame(minWidth: 820, idealWidth: 880, minHeight: 560, idealHeight: 640)
            .background(Design.background)
            .containerBackground(Design.background, for: .window)
            .foregroundStyle(Design.ink)
        }
    }

    /// Opens the window. Only a Mac with macOS 27 has it.
    struct ImportPhotosButton: View {
        @Environment(AppModel.self) private var app
        @Environment(\.openWindow) private var openWindow

        var body: some View {
            if Libraries.canImportPhotos {
                Button("Import from Apple Photos…", systemImage: "photo.on.rectangle.angled") {
                    app.photosImport?.open()
                    openWindow(id: ImportWindow.id)
                }
                .disabled(!app.canAdd)
            }
        }
    }

    /// The steps on the left, with a mark for those that are done.
    private struct ImportSteps: View {
        let model: PhotosImport

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(PhotosImport.Step.allCases.enumerated()), id: \.element) { index, step in
                    HStack(spacing: 10) {
                        Group {
                            if step < model.step {
                                Image(systemName: "checkmark").font(.caption.bold())
                            } else {
                                Text("\(index + 1)").font(.caption.weight(.semibold))
                            }
                        }
                        .frame(width: 22, height: 22)
                        .background(step == model.step ? Design.accent : Design.soft, in: .circle)
                        Text(Self.name(step)).fontWeight(step == model.step ? .semibold : .regular)
                    }
                    .foregroundStyle(step > model.step ? Design.ink2 : Design.ink)
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(step == model.step ? .isSelected : [])
                }
                Spacer()
                Text("Apple Photos stays as it is. The import only copies.")
                    .font(.callout)
                    .foregroundStyle(Design.ink2)
            }
            .padding(24)
            .frame(width: 220, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background(Design.grouped)
        }

        private static func name(_ step: PhotosImport.Step) -> String {
            switch step {
            case .look: "Look first"
            case .album: "Try one album"
            case .copy: "Copy"
            case .check: "Check"
            }
        }
    }

    private struct ImportPage: View {
        let model: PhotosImport

        var body: some View {
            switch model.step {
            case .look: LookStep(model: model)
            case .album: AlbumStep(model: model)
            case .copy: CopyStep(model: model)
            case .check: CheckStep(model: model)
            }
        }
    }

    // MARK: Parts

    /// A title, what the step shows, and its buttons at the bottom.
    private struct StepPage<Content: View, Buttons: View>: View {
        let title: String
        let text: String
        @ViewBuilder var content: Content
        @ViewBuilder var buttons: Buttons

        var body: some View {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.title.bold())
                            Text(text).foregroundStyle(Design.ink2)
                        }
                        content
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(28)
                }
                .scrollBounceBehavior(.basedOnSize)
                HStack(spacing: 10) {
                    Spacer()
                    buttons
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 18)
            }
        }
    }

    /// One thing to know, with a sentence about it.
    private struct Fact<Accessory: View>: View {
        let symbol: String
        var isWarning = false
        let title: String
        var text: String?
        @ViewBuilder var accessory: Accessory

        var body: some View {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(isWarning ? Design.destructive : Design.accentText)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let text {
                        Text(text).font(.callout).foregroundStyle(Design.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                accessory
            }
            .padding(14)
            .card()
        }
    }

    extension Fact where Accessory == EmptyView {
        fileprivate init(_ symbol: String, _ title: String, _ text: String? = nil, isWarning: Bool = false) {
            self.init(symbol: symbol, isWarning: isWarning, title: title, text: text) { EmptyView() }
        }
    }

    /// Something to know about several photos, with a list of them.
    private struct ListedFact: View {
        let symbol: String
        let title: String
        let text: String
        let lines: [String]
        var isWarning = false
        @State private var isShown = false

        private static var most: Int { 200 }

        var body: some View {
            Fact(symbol: symbol, isWarning: isWarning, title: title, text: text) {
                Button("Show") { isShown = true }
                    .buttonStyle(SecondButtonStyle())
            }
            .popover(isPresented: $isShown, arrowEdge: .trailing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(lines.prefix(Self.most).enumerated()), id: \.offset) { Text($0.element) }
                        if lines.count > Self.most {
                            Text("And \((lines.count - Self.most).formatted()) more").foregroundStyle(Design.ink2)
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                }
                .frame(width: 380, height: 300)
            }
        }
    }

    /// What the app works on besides the import from Apple Photos.
    private struct OtherWork: View {
        @Environment(AppModel.self) private var app

        var body: some View {
            if let library = app.library {
                ActivityCard(activities: Activities(app, library), without: .applePhotos)
            }
        }
    }

    private struct FailureFact: View {
        let text: String?
        var body: some View {
            if let text { Fact("exclamationmark.triangle", "That didn’t work", text, isWarning: true) }
        }
    }

    // MARK: 1. Look first

    private struct LookStep: View {
        @Environment(AppModel.self) private var app
        let model: PhotosImport

        var body: some View {
            StepPage(
                title: "Your Apple Photos library",
                text: hasLooked ? "Nothing is copied yet." : "LocalGallery looks first, and copies nothing yet."
            ) {
                FailureFact(text: model.failure)
                OtherWork()
                if let contents = model.contents {
                    numbers(contents)
                    warnings(contents)
                    comesOver(contents)
                } else if model.isRunning {
                    VStack(spacing: 12) {
                        if let looked = model.looked, looked.total > 0 {
                            ProgressView(value: Double(looked.done), total: Double(looked.total))
                            Text("\(looked.done.formatted()) of \(looked.total.formatted())").monospacedDigit()
                        } else {
                            ProgressView()
                            Text("If macOS asks, allow access to all your photos.")
                        }
                    }
                    .foregroundStyle(Design.ink2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
                }
            } buttons: {
                if !model.isRunning {
                    Button(hasLooked ? "Look Again" : "Look") { model.look() }.buttonStyle(SecondButtonStyle())
                }
                Button("Continue") { model.step = .album }
                    .buttonStyle(MainButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.contents?.photos.isEmpty != false || model.isRunning)
            }
        }

        private var hasLooked: Bool { model.contents != nil || model.isRunning || model.failure != nil }

        private func numbers(_ contents: OutsideContents) -> some View {
            let videos = contents.photos.count { $0.kind == .video }
            let albums = contents.albums.count { $0.kind == .album }
            let bytes = contents.photos.reduce(Int64(0)) { $0 + $1.bytes }
            return HStack(spacing: 12) {
                number((contents.photos.count - videos).formatted(), "photos")
                number(videos.formatted(), "videos")
                number(albums.formatted(), "albums")
                number(Words.bytes(bytes), model.room.unknown > 0 ? "at least" : "in all")
            }
        }

        private func number(_ value: String, _ name: String) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text(name).font(.callout).foregroundStyle(Design.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .card()
            .accessibilityElement(children: .combine)
        }

        @ViewBuilder private func warnings(_ contents: OutsideContents) -> some View {
            if !model.known.isEmpty {
                Fact(
                    "checkmark.circle", "\(model.known.count.formatted()) are in LocalGallery already",
                    "The import brings the others, and what you changed in Apple Photos since.")
            }
            if model.room.isTight, let free = model.room.free {
                Fact(
                    "externaldrive.badge.exclamationmark", "This Mac can’t hold both libraries",
                    "The copy needs up to \(Words.bytes(model.room.needed)), and \(Words.bytes(free)) are free. "
                        + "The newest photos come first. The import stops while \(Words.bytes(model.room.reserve)) "
                        + "are left, and resumes when you make room.",
                    isWarning: true)
            }
            if Libraries.usesCloud, app.syncing?.isOn == true {
                let bytes = contents.photos.reduce(Int64(0)) { $0 + $1.bytes }
                Fact(
                    "icloud", "iCloud holds a second copy",
                    "LocalGallery puts about \(Words.bytes(bytes)) into iCloud, beside what Apple Photos has there.")
            }
            if !contents.photos.contains(where: \.isHidden) {
                Fact(
                    "eye.slash", "No hidden photos found",
                    "Photos doesn’t say when it leaves them out. If you have some, turn off Use Password or Touch ID "
                        + "in Photos’ settings and look again.")
            }
        }

        private func comesOver(_ contents: OutsideContents) -> some View {
            let edits = contents.photos.count(where: \.isEdited)
            return HStack(alignment: .top, spacing: 16) {
                list(
                    "Comes over", "checkmark",
                    [
                        ("Originals", "With RAW files and Live Photos"),
                        (
                            edits == 1 ? "1 finished edit" : "\(edits.formatted()) finished edits",
                            "You can go back to the original"
                        ),
                        ("Details", "Dates, places, captions, keywords, ratings"),
                        ("Albums and folders", "In the same order"),
                    ])
                list(
                    "Stays behind", "minus",
                    [
                        ("Edit steps", "Only Apple Photos can read them"),
                        ("People and titles", "Apple Photos doesn’t share them"),
                        ("Recently Deleted", "Apple Photos doesn’t share it"),
                        ("Shared and smart albums", "Your photos in smart albums still come"),
                    ])
            }
        }

        private func list(_ title: String, _ symbol: String, _ lines: [(String, String)]) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline)
                ForEach(lines, id: \.0) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: symbol).font(.caption.bold()).foregroundStyle(Design.accentText)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(line.0)
                            Text(line.1).font(.callout).foregroundStyle(Design.ink2)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .card()
        }
    }

    // MARK: 2. Try one album

    private struct AlbumStep: View {
        let model: PhotosImport
        @State private var search = ""
        @State private var chosen: OutsideAlbum.ID?

        var body: some View {
            StepPage(
                title: "Try one album first",
                text: "Look at the result in LocalGallery before you copy the rest."
            ) {
                OtherWork()
                TextField("Search \(albums.count.formatted()) albums", text: $search)
                    .textFieldStyle(.roundedBorder)
                LazyVStack(spacing: 0) {
                    ForEach(found) { album in
                        Button {
                            chosen = album.id
                        } label: {
                            row(album)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(chosen == album.id ? .isSelected : [])
                        if album.id != found.last?.id { Divider() }
                    }
                }
                .card()
                if found.isEmpty { Text("No album has this name.").foregroundStyle(Design.ink2) }
            } buttons: {
                Button("Back") { model.step = .look }.buttonStyle(SecondButtonStyle())
                Button("Skip and Copy Everything") { model.copy() }.buttonStyle(SecondButtonStyle())
                Button(name.map { "Copy \($0)" } ?? "Copy") { if let chosen { model.copy(album: chosen) } }
                    .buttonStyle(MainButtonStyle())
                    .lineLimit(1)
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen == nil)
            }
        }

        private var albums: [OutsideAlbum] {
            (model.contents?.albums ?? []).filter { $0.kind == .album && !$0.photos.isEmpty }
        }

        private var found: [OutsideAlbum] {
            search.isEmpty ? albums : albums.filter { $0.name.localizedCaseInsensitiveContains(search) }
        }

        private var name: String? { albums.first { $0.id == chosen }?.name }

        private func row(_ album: OutsideAlbum) -> some View {
            HStack(spacing: 12) {
                ChoiceMark(isOn: chosen == album.id)
                VStack(alignment: .leading, spacing: 1) {
                    Text(album.name)
                    Text(detail(album)).font(.callout).foregroundStyle(Design.ink2)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .contentShape(.rect)
        }

        private func detail(_ album: OutsideAlbum) -> String {
            let folder = model.contents?.albums.first { $0.id == album.parent }?.name
            return [folder, Words.photos(album.photos.count)].compactMap { $0 }.joined(separator: ", ")
        }
    }

    // MARK: 3. Copy

    private struct CopyStep: View {
        let model: PhotosImport

        var body: some View {
            StepPage(title: title, text: text) {
                FailureFact(text: model.failure)
                if let progress = model.progress {
                    bar(progress)
                    OtherWork()
                    ImportNotes(progress: progress)
                } else {
                    if model.isRunning { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40) }
                    OtherWork()
                }
                if model.isRunning {
                    Fact(
                        "arrow.clockwise", "You can stop at any time",
                        "The import resumes where it left off, even if you quit LocalGallery or restart the Mac. "
                            + "Originals from Apple Photos that are only in iCloud take longer to import.")
                }
            } buttons: {
                if model.isRunning {
                    Button("Pause") { model.pause() }.buttonStyle(SecondButtonStyle())
                } else if !model.isCopied {
                    Button("Resume") { model.copy(album: model.copied) }
                        .buttonStyle(MainButtonStyle())
                        .keyboardShortcut(.defaultAction)
                } else if model.copied != nil {
                    Button("Another Album") { model.step = .album }.buttonStyle(SecondButtonStyle())
                    Button("Copy Everything") { model.copy() }
                        .buttonStyle(MainButtonStyle())
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Check the Copy") { model.compare() }
                        .buttonStyle(MainButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
            }
        }

        private var album: String? { model.contents?.albums.first { $0.id == model.copied }?.name }

        private var title: String {
            if model.isRunning { return "Copying \(album ?? "your library")" }
            return model.isCopied ? "\(album ?? "Your library") is copied" : "The copy has stopped"
        }

        private var text: String {
            if model.isRunning { return "You can start using LocalGallery during the import." }
            guard model.isCopied else { return "What’s copied so far is in your library." }
            return album == nil
                ? "Now compare it with Apple Photos." : "Look at it in LocalGallery, then copy the rest."
        }

        private func bar(_ progress: OutsideProgress) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                HStack {
                    Text("\(progress.done.formatted()) of \(progress.total.formatted())").fontWeight(.semibold)
                    Spacer()
                    Text("\(Words.bytes(progress.doneBytes)) of \(Words.bytes(progress.totalBytes))")
                }
                .monospacedDigit()
                if model.isRunning, let date = progress.date {
                    Text("Now at \(date.formatted(.dateTime.month(.wide).year()))")
                        .font(.callout)
                        .foregroundStyle(Design.ink2)
                }
            }
            .padding(16)
            .card()
        }
    }

    /// What a run has to say besides how far it is.
    private struct ImportNotes: View {
        let progress: OutsideProgress

        var body: some View {
            if progress.updated > 0 {
                Fact(
                    "arrow.triangle.2.circlepath", "\(Words.photos(progress.updated)) updated",
                    "They were imported before, and you changed something about them in Apple Photos since, such as a "
                        + "caption or an edit. LocalGallery has the changes now.")
            }
            if progress.matched > 0 {
                Fact(
                    "square.on.square", "\(Words.photos(progress.matched)) already in LocalGallery",
                    "Apple Photos has the same picture more than once, or you added it before from a file or another "
                        + "Mac. LocalGallery keeps one.")
            }
            if !progress.kept.isEmpty {
                ListedFact(
                    symbol: "hand.raised", title: "\(Words.photos(progress.kept.count)) with different details",
                    text: "Something about them, such as the caption or the edit, isn’t the same in both apps. "
                        + "What you have in LocalGallery stays.", lines: progress.kept)
            }
            if progress.deleted > 0 {
                Fact(
                    "trash", "\(Words.photos(progress.deleted)) left out",
                    "You deleted them in LocalGallery.")
            }
            if !progress.failed.isEmpty {
                ListedFact(
                    symbol: "exclamationmark.triangle",
                    title: "\(Words.photos(progress.failed.count)) not copied completely",
                    text: "The next import tries again.",
                    lines: progress.failed.map { "\($0.name): \($0.reason)" }, isWarning: true)
            }
        }
    }

    // MARK: 4. Check

    private struct CheckStep: View {
        @Environment(AppModel.self) private var app
        @Environment(\.dismiss) private var dismiss
        let model: PhotosImport

        var body: some View {
            StepPage(title: title, text: text) {
                FailureFact(text: model.failure)
                OtherWork()
                if model.isRunning {
                    if let check = model.check, check.total > 0 {
                        ProgressView(value: Double(check.done), total: Double(check.total))
                        Text("\(check.done.formatted()) of \(check.total.formatted())").monospacedDigit()
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                    }
                } else if let check = model.check {
                    results(check)
                }
            } buttons: {
                if model.isRunning {
                    Button("Stop") { model.pause() }.buttonStyle(SecondButtonStyle())
                } else {
                    Button("Check Again") { model.compare() }.buttonStyle(SecondButtonStyle())
                    Button("Catch Up") { model.catchUp() }.buttonStyle(SecondButtonStyle())
                    Button("Done") { dismiss() }
                        .buttonStyle(MainButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
            }
        }

        private var title: String {
            if model.isRunning { return "Comparing both libraries" }
            guard let check = model.check, check.done == check.total else { return "The check has stopped" }
            return check.isComplete ? "Everything is here" : "Not everything is here"
        }

        private var text: String {
            if model.isRunning { return "Every file on this Mac is read back." }
            return "Keep your Apple Photos library. LocalGallery is new, and it shouldn’t have your only copy."
        }

        @ViewBuilder private func results(_ check: OutsideCheck) -> some View {
            Fact(
                "checkmark.circle", "\(check.good.formatted()) of \(check.total.formatted()) are here",
                "Every file on this Mac could be read back.")
            if !check.missing.isEmpty {
                ListedFact(
                    symbol: "questionmark.circle", title: "\(Words.photos(check.missing.count)) missing",
                    text: "Catch Up tries again. Photos you erased in LocalGallery count too.",
                    lines: check.missing, isWarning: true)
            }
            if !check.damaged.isEmpty {
                ListedFact(
                    symbol: "exclamationmark.triangle", title: "\(Words.photos(check.damaged.count)) incomplete",
                    text: "A file is missing, or it can’t be read back as it was copied.", lines: check.damaged,
                    isWarning: true)
            }
            if check.differentAlbums.isEmpty {
                Fact("rectangle.stack", "\(check.albums.formatted()) albums have the same photos in the same order")
            } else {
                ListedFact(
                    symbol: "rectangle.stack", title: "\(check.differentAlbums.count.formatted()) albums are different",
                    text: "Catch Up brings them over.", lines: check.differentAlbums, isWarning: true)
            }
            if check.deleted > 0 {
                Fact("trash", "\(Words.photos(check.deleted)) in Recently Deleted in LocalGallery")
            }
            if check.gone > 0 {
                Fact(
                    "minus.circle", "\(Words.photos(check.gone)) no longer in Apple Photos",
                    "What you imported stays in LocalGallery.")
            }
            if let syncing = app.syncing, !syncing.isOn { alone(syncing) }
            if let upload = app.library?.state.sync.upload {
                Fact(
                    "icloud.and.arrow.up", "\(Words.bytes(upload.total - upload.done)) still have to go up",
                    "Until then, they’re only on this Mac.")
            }
            Fact(
                symbol: "externaldrive", title: "Make a plain copy on a drive",
                text: "Originals, finished edits and .xmp files that open without LocalGallery."
            ) {
                Button("Export…") { app.library?.toExport = .everything }.buttonStyle(SecondButtonStyle())
            }
        }

        /// Without sync, the new library has no second copy.
        @ViewBuilder private func alone(_ syncing: SyncModel) -> some View {
            SyncOfferView(model: syncing)
            if !syncing.offersSync {
                Fact(
                    "icloud.slash", "Only on this Mac",
                    "Backups of this Mac don’t hold LocalGallery’s library. Until you turn on sync, a plain copy on a "
                        + "drive is the only other one.")
            }
        }
    }
#endif
