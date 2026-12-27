#if os(iOS)
    import GalleryModel
    import SwiftUI

    /// Everything that the app does by itself, how far it is, and what there is
    /// already. It shows that also while nothing happens.
    struct ActivityPage: View {
        @Environment(AppModel.self) private var app
        @Environment(LibraryModel.self) private var library
        @State private var resetting = Launch.reset == nil ? nil : Launch.activityTopic.flatMap(\.look)
        @State private var showsSync = false

        var body: some View {
            let looks = Look.all(library.state)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let importing = library.importing {
                        ActivityCard("Importing files", symbol: "folder", done: importing.done, total: importing.total)
                    }
                    if let newPhotos = app.newPhotos, newPhotos.isOn { NewPhotosCard(model: newPhotos) }
                    if let look = SyncLook(app, library.state) {
                        SyncActivityCard(look: look) { showsSync = true }
                    }
                    if let stopped = looks.first(where: \.canResume) { ResumeCard(look: stopped) }
                    ForEach(looks, id: \.kind) { look in LookCard(look: look) { resetting = look.kind } }
                    Text("Faces and tags are found on your devices. Nobody else learns of them.")
                        .font(.subheadline)
                        .foregroundStyle(Design.ink2)
                        .padding(.horizontal, 4)
                }
                .padding(16)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Design.background)
            .foregroundStyle(Design.ink)
            .navigationTitle("Activity")
            .inlineTitle()
            .sheet(item: $resetting) { ResetSheet(kind: $0) }
            // Here and not in the card, which goes away when sync is turned off there.
            .navigationDestination(isPresented: $showsSync) { SyncPage() }
        }
    }

    struct ActivitySheet: View {
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                ActivityPage().toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .presentationDetents([.large])
        }
    }

    /// The way there from the settings.
    struct ActivityRow: View {
        @Environment(AppModel.self) private var app
        @Environment(LibraryModel.self) private var library

        var body: some View {
            NavigationLink {
                ActivityPage()
            } label: {
                LabeledContent {
                    Text(state)
                } label: {
                    Label("Activity", systemImage: "clock.arrow.circlepath")
                }
            }
        }

        private var state: String {
            let activities = Activities(app, library)
            if !activities.list.isEmpty { return "\(Int(activities.fraction * 100))%" }
            let hasStopped = Look.all(library.state).contains(where: \.canResume) || app.newPhotos?.isUnfinished == true
            return hasStopped ? "Not finished" : ""
        }
    }

    /// One thing with its state, a bar while it isn't done, and more below.
    private struct ActivityCard<More: View>: View {
        let title: String
        let symbol: String
        let state: String
        /// Nil without a bar.
        let fraction: Double?
        @ViewBuilder let more: More

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                // With large text, the state goes below, or both break within words.
                ViewThatFits(in: .horizontal) {
                    HStack {
                        name
                        Spacer()
                        status
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        name
                        status
                    }
                }
                .accessibilityElement(children: .combine)
                if let fraction { ProgressView(value: min(max(fraction, 0), 1)).accessibilityHidden(true) }
                more
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }

        private var name: some View { Label(title, systemImage: symbol).fontWeight(.semibold) }
        private var status: some View { Text(state).monospacedDigit().foregroundStyle(Design.ink2) }
    }

    extension ActivityCard where More == EmptyView {
        fileprivate init(_ title: String, symbol: String, done: Int, total: Int) {
            self.init(
                title: title, symbol: symbol, state: "\(done.formatted()) of \(total.formatted())",
                fraction: Double(done) / Double(max(1, total))
            ) { EmptyView() }
        }
    }

    private struct NewPhotosCard: View {
        let model: NewPhotos

        var body: some View {
            ActivityCard(
                title: "New photos", symbol: "photo.on.rectangle.angled", state: state,
                fraction: model.progress.map { Double($0.done) / Double(max(1, $0.total)) }
            ) {
                if model.isUnfinished {
                    if let failure = model.failure {
                        Text(failure).font(.subheadline).foregroundStyle(Design.ink2)
                    }
                    Button("Resume") { Task { await model.copy() } }.buttonStyle(MainButtonStyle(isWide: true))
                }
            }
        }

        private var state: String {
            if let progress = model.progress { return "\(progress.done.formatted()) of \(progress.total.formatted())" }
            guard model.isUnfinished else { return "Up to date" }
            return model.waiting > 0 ? "\(Words.photos(model.waiting)) left" : "Stopped"
        }
    }

    private struct SyncActivityCard: View {
        let look: SyncLook
        let openSettings: () -> Void

        var body: some View {
            ActivityCard(title: "Sync", symbol: Activity.Kind.sync.symbol, state: look.brief, fraction: look.fraction) {
                Text([look.filesLeft, look.text].compactMap(\.self).joined(separator: ". "))
                    .font(.subheadline)
                    .foregroundStyle(Design.ink2)
                Divider()
                Button("Sync Settings", action: openSettings).foregroundStyle(Design.accentText)
            }
        }
    }

    /// Why faces or tags have stopped, with the button to go on.
    private struct ResumeCard: View {
        @Environment(LibraryModel.self) private var library
        let look: Look

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("LocalGallery hasn’t looked at every photo").fontWeight(.semibold)
                    if let reason = look.reason { Text(reason).font(.subheadline).foregroundStyle(Design.ink2) }
                }
                Button("Resume") { library.settle { await $0.resumeLooking() } }
                    .buttonStyle(MainButtonStyle(isWide: true))
            }
            .padding(16)
            .card()
        }
    }

    private struct LookCard: View {
        @Environment(LibraryModel.self) private var library
        @Environment(\.dynamicTypeSize) private var textSize
        let look: Look
        let reset: () -> Void

        var body: some View {
            ActivityCard(
                title: look.kind.name, symbol: look.kind.symbol, state: look.brief,
                fraction: look.hasBar ? look.fraction : nil
            ) {
                // The card above says why the others have stopped.
                if !look.canResume, let reason = look.reason {
                    Text(reason).font(.subheadline).foregroundStyle(Design.ink2)
                }
                // Three columns are too narrow for the words in large text.
                let layout =
                    textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
                layout {
                    ForEach(look.numbers(library.state), id: \.name) { number in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(number.value.formatted()).font(.title3.bold()).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6)
                            Text(number.name).font(.footnote).foregroundStyle(Design.ink2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                Divider()
                Button("Reset \(look.kind.name)…", action: reset).foregroundStyle(Design.accentText)
            }
        }
    }
#endif
