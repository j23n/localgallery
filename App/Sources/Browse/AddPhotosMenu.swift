import CoreTransferable
import GalleryModel
import PhotosUI
import SwiftUI

/// Adds photos from files or from the Photos app.
struct AddPhotosMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    var title = "Add Photos"
    @State private var isPicking = false
    @State private var picked: [PhotosPickerItem] = []

    var body: some View {
        Group {
            #if os(iOS)
                Menu(title, systemImage: "plus") {
                    Button("From Photos…", systemImage: "photo.on.rectangle") { isPicking = true }
                    Button("From Files…", systemImage: "folder") { app.isImporting = true }
                }
            #else
                if Libraries.canImportPhotos {
                    Menu(title, systemImage: "plus") {
                        ImportPhotosButton()
                        Button("Import Files…", systemImage: "folder") { app.isImporting = true }
                    }
                } else {
                    Button(title, systemImage: "plus") { app.isImporting = true }
                }
            #endif
        }
        .disabled(!app.canAdd)
        .photosPicker(isPresented: $isPicking, selection: $picked, preferredItemEncoding: .current)
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            let items = picked
            picked = []
            Task { await add(items) }
        }
    }

    private func add(_ items: [PhotosPickerItem]) async {
        var files: [URL] = []
        for item in items {
            if let file = try? await item.loadTransferable(type: PickedFile.self) { files.append(file.url) }
        }
        await library.importFiles(files)
        for file in files { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    }
}

/// A copy of a picked photo or video, in a folder of its own.
private struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { try copy($0) }
        FileRepresentation(importedContentType: .movie) { try copy($0) }
    }

    private static func copy(_ received: ReceivedTransferredFile) throws -> PickedFile {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: received.file.lastPathComponent)
        try FileManager.default.copyItem(at: received.file, to: copy)
        return PickedFile(url: copy)
    }
}
