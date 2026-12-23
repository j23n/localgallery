import GalleryModel
import SwiftUI

@main
struct LocalGalleryApp: App {
    @State private var app = AppModel(opener: Libraries.opener())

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
            Settings {
                SyncSettings()
                    .environment(app)
                    .tint(Design.accentText)
                    .preferredColorScheme(.light)
            }
        #endif
    }
}
