import GalleryMemories
import GalleryModel
import SwiftUI

@main
struct LocalGalleryApp: App {
    /// The delegate needs it before there's a window.
    static let model = AppModel(opener: Libraries.opener())

    #if os(macOS)
        @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    #else
        @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    #endif
    @State private var app = model

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .tint(Design.accentText)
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
                    .disabled(app.library == nil)
                #if os(macOS)
                    ImportPhotosButton().environment(app)
                #endif
                Button("Export Everything…") { app.library?.toExport = .everything }
                    .disabled(app.library?.exporting != nil || app.library?.index.state.photos.isEmpty != false)
            }
            CommandGroup(after: .toolbar) {
                Button("Sync Now") { app.library?.sync() }
                    .keyboardShortcut("r")
                    .disabled(app.library == nil)
            }
        }

        #if os(macOS)
            Window("Import from Apple Photos", id: ImportWindow.id) {
                ImportWindow()
                    .environment(app)
                    .tint(Design.accentText)
                    .preferredColorScheme(.light)
            }
            .defaultSize(width: 880, height: 640)
            // It opens only when it's asked for, and not from the Window menu.
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .commandsRemoved()

            WindowGroup("Memory", id: SlideshowView.window, for: Memory.ID.self) { $memory in
                if let memory, let library = app.library { SlideshowView(id: memory).environment(library) }
            }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 1120, height: 760)
            .restorationBehavior(.disabled)
            // Or the File menu would offer an empty one.
            .commandsRemoved()

            Settings {
                SyncSettings()
                    .environment(app)
                    .tint(Design.accentText)
                    .preferredColorScheme(.light)
            }
        #endif
    }
}
