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
        } footer: {
            Text(
                "When this is off, new photos and videos wait until this \(SyncText.deviceNoun) is on another connection, such as Wi-Fi. A personal hotspot counts as cellular data. In Low Data Mode, they always wait. Downloads go on, and so do changes such as albums and favorites."
            )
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
            return
                "That’s not so for \(Words.bytes(storage.missing)) that don’t fit on this \(SyncText.deviceNoun). They’re downloaded when you need them, or once there’s room."
        }
        return
            "Small versions of your photos always stay. When this \(SyncText.deviceNoun) gets full, the originals of your oldest photos are deleted here first."
    }
}

extension View {
    /// Gives SyncKit's screens the app's background and cards.
    func syncColors() -> some View {
        environment(\.syncPageColor, Design.background).environment(\.syncCardColor, Design.card)
    }
}
