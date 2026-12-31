import GalleryModel
import SwiftUI
import SyncKitUI

/// The shared page for sync, with what this app adds to it: whether files go up
/// on cellular data, and whether all originals stay on this device.
struct SyncPage: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library

    var body: some View {
        if let syncing = app.syncing {
            SyncView(model: syncing, keeping: originals(isSynced: syncing.isOn), options: { cellular })
                .settingsPage()
        }
    }

    private var cellular: some View {
        Section {
            Toggle(
                "Upload on cellular data",
                isOn: Binding {
                    library.state.sync.uploadsOnCellular
                } set: { uploads in
                    library.settle { try await $0.setUploadsOnCellular(uploads) }
                })
        }
    }

    private var storage: DeviceStorage { library.state.sync.storage }

    private func originals(isSynced: Bool) -> SyncKeepsFiles {
        SyncKeepsFiles(
            "originals",
            keepsAll: Binding {
                storage.keepsOriginals
            } set: { keeps in
                library.settle { try await $0.setKeepsOriginals(keeps) }
            },
            freeable: storage.freeable, note: isSynced ? note : nil
        ) {
            try await library.library.freeUpSpace() > 0
        }
    }

    /// What this device does about its originals by itself.
    private var note: String? {
        if storage.keepsOriginals {
            guard storage.missing > 0 else { return nil }
            return "\(Words.bytes(storage.missing)) of originals don’t fit on this \(SyncText.deviceNoun)."
        }
        return "When this \(SyncText.deviceNoun) is full, the oldest originals that have synced are deleted here."
    }
}

extension View {
    /// Gives SyncKit's screens the app's background and cards.
    func syncColors() -> some View {
        environment(\.syncPageColor, Design.background).environment(\.syncCardColor, Design.card)
    }
}
