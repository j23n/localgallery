import GalleryModel
import GalleryWidgets
import SwiftUI
import SyncKitUI
import UniformTypeIdentifiers

/// Whatever fits the library's state: the first launch, or the library.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        @Bindable var app = app
        Group {
            switch app.phase {
            case .opening:
                ProgressView("Opening your library")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .firstLaunch:
                if let syncing = app.syncing {
                    SyncWelcomeView(model: syncing, icon: Image("Icon")) { Task { await app.begin() } }
                }
            case .open(let library):
                LibraryView()
                    .environment(library)
                    .task(id: ObjectIdentifier(library)) { await library.follow() }
                    .task(id: ObjectIdentifier(library.contacts)) { await library.contacts.follow() }
                    #if os(macOS)
                        .onAppear {
                            guard app.opensActivity else { return }
                            app.opensActivity = false
                            if Launch.importStep != nil { app.photosImport?.open() }
                            openWindow(id: ActivityWindow.id)
                        }
                    #endif
                    .fileImporter(
                        isPresented: $app.isImporting, allowedContentTypes: [.image, .movie, .folder],
                        allowsMultipleSelection: true
                    ) { result in
                        guard case .success(let urls) = result else { return }
                        Task { await library.importFiles(urls) }
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        guard app.canAdd else { return false }
                        Task { await library.importFiles(urls) }
                        return true
                    }
            case .failed(let error):
                SyncOpeningFailureView(app: Libraries.info, error: error) {
                    Task { await app.open() }
                } startAgain: {
                    Task { await app.startAgain() }
                }
            }
        }
        .background(Design.background)
        #if os(macOS)
            // Otherwise the title bar is white over the off-white screens.
            .containerBackground(Design.background, for: .window)
            .toolbarBackground(.hidden, for: .windowToolbar)
            // The sidebar and a photo's buttons need this much room.
            .frame(minWidth: 860, minHeight: 560)
        #endif
        #if os(iOS)
            .statusBarHidden(app.isOnBlack)
        #endif
        .task { await app.start() }
        .onOpenURL { url in app.link = WidgetLink(url) }
        // A click on a widget goes to a window that's open.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onChange(of: scenePhase, initial: true) {
            #if os(iOS)
                // A look at Notification Center doesn't stop a sync.
                app.setActive(scenePhase != .background)
                if scenePhase == .background { BackgroundSync.leave() }
            #else
                if scenePhase == .active { Task { await app.sync() } }
            #endif
        }
    }
}
