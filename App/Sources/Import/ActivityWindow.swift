#if os(macOS)
    import GalleryModel
    import SwiftUI

    /// Everything that the app does by itself: the imports, faces and tags. It
    /// shows how far each is and what there is already, also while nothing
    /// happens.
    struct ActivityWindow: View {
        static let id = "activity"

        @Environment(AppModel.self) private var app

        var body: some View {
            Group {
                if let library = app.library {
                    let topics = topics(library)
                    let topic = topics.first { $0 == app.activityTopic } ?? topics[0]
                    HStack(spacing: 0) {
                        ActivitySidebar(topics: topics, chosen: topic)
                        page(topic, library)
                    }
                    .environment(library)
                    .onAppear { if app.activityTopic == nil { app.activityTopic = start(library) } }
                } else {
                    ContentUnavailableView(
                        "Open your library first", systemImage: "photo.stack",
                        description: Text("Then this window shows what LocalGallery works on."))
                }
            }
            .frame(minWidth: 820, idealWidth: 880, minHeight: 560, idealHeight: 640)
            .background(Design.background)
            // Otherwise the title bar is white over the off-white page.
            .containerBackground(Design.background, for: .window)
            .toolbarBackground(.hidden, for: .windowToolbar)
            .foregroundStyle(Design.ink)
        }

        /// What runs, or else an import that has begun, or faces and tags.
        private func start(_ library: LibraryModel) -> Activity.Kind? {
            if let running = Activities(app, library).list.first { return running.kind }
            if let model = app.photosImport, model.contents != nil || model.left != nil { return .applePhotos }
            return topics(library).first { $0.look != nil }
        }

        /// There are always the tags.
        private func topics(_ library: LibraryModel) -> [Activity.Kind] {
            var topics: [Activity.Kind] = []
            if app.photosImport != nil { topics.append(.applePhotos) }
            if library.importing != nil { topics.append(.files) }
            if SyncLook(app, library.state) != nil { topics.append(.sync) }
            if library.state.faceFinding.isPossible { topics.append(.faces) }
            return topics + [.tags]
        }

        @ViewBuilder private func page(_ topic: Activity.Kind, _ library: LibraryModel) -> some View {
            switch topic {
            case .applePhotos: if let model = app.photosImport { ImportPage(model: model) }
            case .files: if let progress = library.importing { FilesPage(progress: progress) }
            case .sync: if let look = SyncLook(app, library.state) { SyncActivityPage(look: look) }
            case .faces: LookPage(look: Look(.faces, library.state)).id(topic)
            case .tags: LookPage(look: Look(.tags, library.state)).id(topic)
            }
        }
    }

    // MARK: The list on the left

    private struct ActivitySidebar: View {
        @Environment(AppModel.self) private var app
        @Environment(LibraryModel.self) private var library
        let topics: [Activity.Kind]
        let chosen: Activity.Kind

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(topics, id: \.self) { topic in
                    row(topic)
                    if topic == .applePhotos, topic == chosen, let model = app.photosImport {
                        ImportSteps(model: model).padding(.leading, 14).padding(.bottom, 8)
                    }
                }
                Spacer()
                Text(note)
                    .font(.callout)
                    .foregroundStyle(Design.ink2)
                    .padding(.horizontal, 10)
            }
            .padding(12)
            .padding(.bottom, 12)
            .frame(width: 236, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background(Design.grouped)
        }

        private var note: String {
            switch chosen {
            case .applePhotos: "Apple Photos stays as it is. The import only copies."
            case .sync: "Everything is encrypted before it leaves this Mac. Only your devices can read it."
            case .files, .faces, .tags: "Faces and tags are found on your devices. Nobody else learns of them."
            }
        }

        private func row(_ topic: Activity.Kind) -> some View {
            let state = state(topic)
            return Button {
                app.activityTopic = topic
            } label: {
                HStack(spacing: 10) {
                    TopicMark(symbol: topic.symbol, fraction: state.fraction, isStopped: state.isStopped)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(topic.name).fontWeight(.semibold)
                        Text(state.text).font(.callout).monospacedDigit().foregroundStyle(Design.ink2)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(topic == chosen ? Design.ink.opacity(0.08) : .clear, in: .rect(cornerRadius: 10))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(topic == chosen ? .isSelected : [])
        }

        /// - Returns: the fraction is nil when there's nothing left to do.
        private func state(_ topic: Activity.Kind) -> (text: String, fraction: Double?, isStopped: Bool) {
            func part(_ done: Int, _ total: Int) -> Double { Double(done) / Double(max(1, total)) }
            switch topic {
            case .files:
                guard let progress = library.importing else { return ("", nil, false) }
                return (
                    "\(progress.done.formatted()) of \(progress.total.formatted())",
                    part(progress.done, progress.total),
                    false
                )
            case .applePhotos:
                guard let model = app.photosImport else { return ("", nil, false) }
                if let left = model.left {
                    return ("Stopped at \(left.done.formatted())", part(left.done, left.total), true)
                }
                guard model.isRunning else { return (model.isCopied ? "Copied" : "Not running", nil, false) }
                guard model.isCopying, let progress = model.progress else { return ("Looking", nil, false) }
                return (
                    "\(progress.done.formatted()) of \(progress.total.formatted())",
                    part(progress.done, progress.total),
                    false
                )
            case .sync:
                guard let look = SyncLook(app, library.state) else { return ("", nil, false) }
                return (look.brief, look.fraction, false)
            case .faces, .tags:
                let look = Look(topic == .faces ? .faces : .tags, library.state)
                return (look.brief, look.hasBar ? look.fraction : nil, look.status != .running)
            }
        }
    }

    /// The topic's symbol, in a ring that says how far it is.
    private struct TopicMark: View {
        let symbol: String
        let fraction: Double?
        let isStopped: Bool

        var body: some View {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .frame(width: 26, height: 26)
                .background {
                    if let fraction {
                        Circle().inset(by: 1.5).stroke(Design.ink.opacity(0.15), lineWidth: 2.5)
                        Circle().inset(by: 1.5)
                            .trim(from: 0, to: min(max(fraction, 0), 1))
                            .stroke(
                                isStopped ? Design.ink3 : Design.accentText,
                                style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.default, value: fraction)
                    }
                }
                .accessibilityHidden(true)
        }
    }

    // MARK: Pages

    private struct FilesPage: View {
        let progress: ImportProgress

        var body: some View {
            StepPage(title: "Importing files", text: "You can go on using LocalGallery meanwhile.") {
                BarCard(
                    fraction: Double(progress.done) / Double(max(1, progress.total)),
                    text: "\(progress.done.formatted()) of \(progress.total.formatted())")
            } buttons: {
            }
        }
    }

    /// How far sync is, and the way to its page in the settings.
    private struct SyncActivityPage: View {
        @Environment(AppModel.self) private var app
        @Environment(\.openSettings) private var openSettings
        let look: SyncLook

        var body: some View {
            StepPage(title: "Sync", text: look.text) {
                switch look.status {
                case .starting, .busy:
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text(look.headline.title).font(.headline)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                case .uploading:
                    BarCard(fraction: look.fraction ?? 0, text: look.brief, detail: look.filesLeft ?? "")
                // The text above says why.
                case .waiting: Fact("pause.circle", look.headline.title)
                case .asking: Fact("exclamationmark.circle", look.headline.title)
                case .done: Fact("checkmark.circle", look.headline.title, look.headline.detail)
                }
            } buttons: {
                Button("Sync Settings…") {
                    app.settingsTab = .sync
                    openSettings()
                }
                .buttonStyle(SecondButtonStyle())
            }
        }
    }

    /// Faces or tags: how far it is, what there is, the switch, and the reset.
    private struct LookPage: View {
        @Environment(LibraryModel.self) private var library
        let look: Look
        @State private var isResetting = Launch.reset != nil

        var body: some View {
            StepPage(title: look.kind.name, text: text) {
                status
                HStack(spacing: 12) {
                    ForEach(look.numbers(library.state), id: \.name) {
                        NumberCard(value: $0.value.formatted(), name: $0.name)
                    }
                }
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(look.kind.setting).font(.headline)
                        Text(note).font(.callout).foregroundStyle(Design.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Toggle(
                        look.kind.setting,
                        isOn: Binding {
                            look.isOn
                        } set: { _ in
                            library.send(look.turned)
                        }
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
                .padding(14)
                .card()
            } buttons: {
                Button("Reset \(look.kind.name)…") { isResetting = true }.buttonStyle(SecondButtonStyle())
                if look.canResume {
                    Button("Resume") { library.settle { await $0.resumeLooking() } }
                        .buttonStyle(MainButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
            }
            .sheet(isPresented: $isResetting) { ResetSheet(kind: look.kind) }
        }

        @ViewBuilder private var status: some View {
            switch look.status {
            case .off: EmptyView()
            case .running:
                BarCard(fraction: look.fraction, text: "\(look.brief) photos", detail: "Newest first")
            case .paused:
                BarCard(
                    fraction: look.fraction, text: "\(look.brief) of \(Words.photos(look.total))",
                    detail: "\(look.state.ready.formatted()) left", note: look.reason, isStopped: true)
            case .failed: Fact("exclamationmark.triangle", look.brief, look.reason)
            case .away: Fact("arrow.down.circle", look.brief, look.reason)
            case .done:
                Fact("checkmark.circle", "Up to date", "LocalGallery has looked at \(Words.photos(look.state.done)).")
            }
        }

        private var text: String {
            switch look.status {
            case .off: "LocalGallery doesn’t look for \(look.kind.rawValue)."
            case .running: "LocalGallery is finding \(look.kind.rawValue). You can go on using it."
            case .paused, .failed, .away: "LocalGallery hasn’t looked at every photo yet."
            case .done: "LocalGallery looks at each new photo when it comes in."
            }
        }

        private var note: String {
            look.kind == .faces
                ? "Puts faces together that look alike. Turned off, what it learned about faces is deleted, and the names that you gave stay."
                : "Sees what’s on a photo, such as a dog or a beach, so that a search finds it. Turned off, the tags it found don’t show."
        }
    }

    /// A bar, with how far it is below.
    private struct BarCard: View {
        let fraction: Double
        let text: String
        var detail = ""
        var note: String?
        var isStopped = false

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: min(max(fraction, 0), 1))
                    .tint(isStopped ? Design.ink3 : Design.accentText)
                    .accessibilityHidden(true)
                HStack {
                    Text(text).fontWeight(.semibold)
                    Spacer()
                    Text(detail).foregroundStyle(Design.ink2)
                }
                .monospacedDigit()
                if let note { Text(note).font(.callout).foregroundStyle(Design.ink2) }
            }
            .padding(16)
            .card()
        }
    }
#endif
