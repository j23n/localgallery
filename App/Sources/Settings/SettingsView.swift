import GalleryModel
import SwiftUI
import SyncKitUI

#if os(macOS)
    /// The Settings window. It has no library before the first launch is done.
    struct SettingsWindow: View {
        enum Page { case general, sync }

        @Environment(AppModel.self) private var app

        var body: some View {
            @Bindable var app = app
            Group {
                if let library = app.library {
                    TabView(selection: $app.settingsTab) {
                        Tab("General", systemImage: "gearshape", value: Page.general) { SettingsView() }
                        Tab("Sync", systemImage: SyncSummary.pageSymbol, value: Page.sync) { SyncPage() }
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
                    Section("Sync") {
                        NavigationLink {
                            SyncPage()
                        } label: {
                            SyncStatusRow(model: syncing)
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
            if library.inPeople.isPossible { InPeopleSection() }
            Section("About") {
                LabeledContent("Version", value: Self.version)
                // Their license asks for it.
                Text(
                    "Place names by [GeoNames](https://www.geonames.org), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)"
                )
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

    private static var version: String {
        func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
        return "\(value("CFBundleShortVersionString")) (\(value("CFBundleVersion")))"
    }

    private static var exportNote: String {
        let note = "Exports include hidden photos and aren’t encrypted."
        #if os(iOS)
            return note + " Keep Pellicola open until an export is done."
        #else
            return note
        #endif
    }
}

extension View {
    /// The app's background behind a form, and a short title.
    func settingsPage() -> some View {
        scrollContentBackground(.hidden)
            .coversTitleBar()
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
                            let warning = app.syncing.flatMap { $0.badge > 0 ? $0.summary.symbol : nil }
                            Button("Settings", systemImage: warning ?? "gearshape") {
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
