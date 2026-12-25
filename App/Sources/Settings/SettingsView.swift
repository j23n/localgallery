import GalleryModel
import SwiftUI
import SyncKitUI

#if os(macOS)
    /// The Settings window. It has no library before the first launch is done.
    struct SettingsWindow: View {
        @Environment(AppModel.self) private var app

        var body: some View {
            Group {
                if let library = app.library {
                    TabView {
                        Tab("General", systemImage: "gearshape") { SettingsView() }
                        Tab("Sync", systemImage: "icloud") { SyncPage() }
                    }
                    .environment(library)
                } else {
                    ContentUnavailableView("Start your library first", systemImage: "photo.stack")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Design.background)
                }
            }
            .frame(width: 520, height: 560)
        }
    }
#endif

/// Everything about the library that isn't in it: adding and exporting photos,
/// what the app finds by itself, and about the app. The Mac has sync in a tab
/// of its own.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryModel.self) private var library
    @State private var toExport: ExportSelection?
    @State private var showsLicenses = false
    @State private var isConnected = Libraries.connection.isOn

    var body: some View {
        ScrollViewReader { reader in
            form.task {
                guard Launch.showsEnd else { return }
                // The rows have to be there first.
                try? await Task.sleep(for: .seconds(1))
                reader.scrollTo("end", anchor: .bottom)
            }
        }
    }

    private var form: some View {
        Form {
            #if os(iOS)
                if let syncing = app.syncing {
                    Section {
                        NavigationLink {
                            SyncPage()
                        } label: {
                            LabeledContent {
                                Text(state(of: syncing))
                            } label: {
                                Label("Sync", systemImage: syncing.badge > 0 ? "exclamationmark.icloud" : "icloud")
                            }
                        }
                    }
                }
                Section { ActivityRow() }
            #endif
            Section {
                LabeledContent("Photos and videos", value: library.index.grid.count.formatted())
                LabeledContent("All originals", value: Words.bytes(library.state.sync.libraryBytes))
                AddPhotosMenu(title: "Import Photos…")
                    .labelStyle(.titleOnly)
                    .formButton()
                Button("Export Everything…") { toExport = .everything }
                    .formButton()
                    .disabled(library.exporting != nil || library.state.photos.isEmpty)
            } header: {
                Text("Library")
            } footer: {
                Text(Self.exportNote)
            }
            if let newPhotos = app.newPhotos { NewPhotosSection(model: newPhotos) }
            if let files = app.files { FilesSection(model: files) }
            TaggingSection()
            if library.state.faceFinding.isPossible { FacesSection() }
            ContactsSection()
            Section("Places") {
                Text(
                    "The names of places come from a list of towns in the app, so nobody learns where you took your photos. The small map over your places is in the app too. Only when you open the large one, or show a photo’s place on one, does Apple send a map and learn the area. It doesn’t get your photos. The list is by [GeoNames](https://www.geonames.org), under the [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) license."
                )
                .font(.subheadline)
                .foregroundStyle(Design.ink2)
            }
            Section("About") {
                LabeledContent("Version", value: Self.version)
                Button("Acknowledgments…") { showsLicenses = true }.formButton().id("end")
            }
            if app.canGoOffline {
                Section {
                    Toggle("Connected to the other devices", isOn: $isConnected)
                        .onChange(of: isConnected) {
                            Libraries.connection.isOn = isConnected
                            if isConnected { Task { await app.sync() } }
                        }
                } header: {
                    Text("For testing")
                } footer: {
                    Text(
                        "Turn it off on two devices, change one photo on both, and turn it on again to get a conflict.")
                }
            }
        }
        .formStyle(.grouped)
        .settingsPage()
        .navigationTitle("Settings")
        .sheet(isPresented: $showsLicenses) { LicensesView() }
        .exportPicker($toExport) {
            #if os(iOS)
                // The library shows how far it is.
                dismiss()
            #endif
        }
    }

    private func state(of syncing: SyncModel) -> String {
        if syncing.badge > 0 { return "Needs you" }
        return syncing.isOn && app.canSync ? "On" : "Off"
    }

    private static var version: String {
        func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
        return "\(value("CFBundleShortVersionString")) (\(value("CFBundleVersion")))"
    }

    private static var exportNote: String {
        let note =
            "Import copies photos in, as often as you like. Export copies every original into a folder by year and month, hidden photos too. Edited photos get a second file. "
            + "Tags, people, captions and dates go into .xmp files, and each album into a list. The copies aren’t encrypted."
        #if os(iOS)
            return note + " Keep LocalGallery open until it’s done."
        #else
            return note
        #endif
    }
}

extension View {
    /// The app's background behind a form, and a short title.
    func settingsPage() -> some View {
        scrollContentBackground(.hidden)
            #if os(macOS)
                // Or the headings show through the title. The main window hides its
                // toolbar's background, and any edge effect with it.
                .safeAreaInset(edge: .top, spacing: 0) {
                    Color.clear.frame(height: 0).background(Design.background, ignoresSafeAreaEdges: .top)
                }
            #endif
            .background(Design.background)
            .inlineTitle()
    }

    /// The button for the settings. The Mac has them in its menu.
    func settingsButton(isShown: Bool = true) -> some View { modifier(SettingsButton(isShown: isShown)) }
}

private struct SettingsButton: ViewModifier {
    let isShown: Bool
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .toolbar {
                    if isShown {
                        ToolbarItem {
                            let needsPerson = app.syncing.map { $0.badge > 0 } ?? false
                            Button("Settings", systemImage: needsPerson ? "exclamationmark.icloud" : "gearshape") {
                                app.showsSettings = true
                            }
                        }
                    }
                }
        #else
            content
        #endif
    }
}

/// The settings over the library. They're apart from the button, or they would
/// take on the text color of its screen, and so would the shared sync screens.
struct SettingsSheet: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        #if os(iOS)
            @Bindable var app = app
            content.sheet(isPresented: $app.showsSettings) {
                NavigationStack {
                    SettingsView().toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { app.showsSettings = false } }
                    }
                }
            }
        #else
            content
        #endif
    }
}
