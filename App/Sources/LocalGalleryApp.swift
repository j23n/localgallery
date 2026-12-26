import GalleryMemories
import GalleryModel
import SwiftUI

@main
struct LocalGalleryApp: App {
    /// The delegate needs it before there's a window.
    static let model = AppModel(source: Libraries.source())

    #if os(macOS)
        @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    #else
        @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    #endif
    @State private var app = model

    /// The main window's ID. Without one, the Mac remembers the window under a
    /// name made from the types of its views, which a new version may change.
    static let window = "main"

    var body: some Scene {
        WindowGroup(id: Self.window) {
            RootView()
                .environment(app)
                .tint(Design.accentText)
                .syncColors()
                .preferredColorScheme(.light)
        }
        #if os(macOS)
            .defaultSize(width: 1280, height: 800)
            .windowResizability(.contentMinSize)
        #endif
        .commands {
            CommandGroup(after: .importExport) {
                Button("Import Files…") { app.isImporting = true }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                    .disabled(!app.canAdd)
                #if os(macOS)
                    ImportPhotosButton().environment(app)
                #endif
                Button("Export Everything…") { app.library?.toExport = .everything }
                    .disabled(app.library?.exporting != nil || app.library?.index.state.photos.isEmpty != false)
            }
            CommandGroup(after: .textEditing) { SearchCommand() }
            CommandGroup(after: .toolbar) {
                Button("Sync Now") { Task { await app.sync() } }
                    .keyboardShortcut("r")
                    .disabled(app.library == nil || app.syncing?.isOn != true)
            }
        }

        #if os(macOS)
            // The Window menu opens it.
            Window("Activity", id: ActivityWindow.id) {
                ActivityWindow()
                    .environment(app)
                    .tint(Design.accentText)
                    .syncColors()
                    .preferredColorScheme(.light)
            }
            .defaultSize(width: 880, height: 640)
            // It opens only when it's asked for.
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)

            WindowGroup("Memory", id: SlideshowView.window, for: Memory.ID.self) { $memory in
                if let memory, let library = app.library { SlideshowView(id: memory).environment(library) }
            }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 1120, height: 760)
            .restorationBehavior(.disabled)
            // Or the File menu would offer an empty one.
            .commandsRemoved()

            Settings {
                SettingsWindow()
                    .environment(app)
                    .tint(Design.accentText)
                    .syncColors()
                    .preferredColorScheme(.light)
            }
        #endif
    }
}
