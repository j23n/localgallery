import GalleryModel
import SwiftUI
import UniformTypeIdentifiers

/// Whatever fits the library's state: the first launch, or the library.
struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            switch app.phase {
            case .opening:
                ProgressView("Opening your library")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .firstLaunch:
                WelcomeView()
            case .open(let library):
                LibraryView()
                    .environment(library)
                    .task(id: ObjectIdentifier(library)) { await library.follow() }
                    .fileImporter(
                        isPresented: $app.isImporting, allowedContentTypes: [.image, .movie, .folder],
                        allowsMultipleSelection: true
                    ) { result in
                        guard case .success(let urls) = result else { return }
                        Task { await library.importFiles(urls) }
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        Task { await library.importFiles(urls) }
                        return true
                    }
            case .failed(let reason):
                ContentUnavailableView {
                    Label("Your library didn’t open", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(reason)
                } actions: {
                    Button("Try Again") { Task { await app.open() } }
                        .buttonStyle(MainButtonStyle())
                }
            }
        }
        .background(Design.background)
        .foregroundStyle(Design.ink)
        .task { await app.start() }
    }
}
