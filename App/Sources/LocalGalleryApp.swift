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
