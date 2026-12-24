import GalleryModel
import SwiftUI

/// What the library takes on this device, and whether all originals stay here.
struct StorageSection: View {
    @Environment(LibraryModel.self) private var library
    @State private var isAsking = false
    @State private var isFreeing = false

    var body: some View {
        Section {
            LabeledContent("Library on this device", value: Words.bytes(library.state.sync.localBytes))
            Toggle(
                "Keep all originals here",
                isOn: Binding {
                    storage.keepsOriginals
                } set: { keeps in
                    library.settle { try await $0.setKeepsOriginals(keeps) }
                })
            if isFreeing {
                ProgressView("Freeing up space").controlSize(.small)
            } else if !storage.keepsOriginals, storage.freeable > 0 {
                Button("Free Up \(Words.bytes(storage.freeable))…") { isAsking = true }
                    .formButton()
                    .confirmationDialog(
                        "Delete the originals on this device?", isPresented: $isAsking, titleVisibility: .visible
                    ) {
                        Button("Free Up Space") { freeUp() }
                    } message: {
                        Text(
                            "The originals stay in iCloud, and each comes back when you zoom into the photo, edit, share or export it. You need a connection for that."
                        )
                    }
            }
        } header: {
            Text("Storage")
        } footer: {
            Text(note)
        }
    }

    private var storage: DeviceStorage { library.state.sync.storage }

    private var note: String {
        if storage.keepsOriginals, storage.missing > 0 {
            return
                "\(Words.bytes(storage.missing)) don’t fit on this device. They stay in iCloud and are downloaded when you need them, or once there’s room."
        }
        return storage.keepsOriginals
            ? "Every original is on this device, so you never need a connection for one."
            : "Small versions of your photos are always here. An original is downloaded when you zoom into the photo, edit, share or export it, or play a video. When this device gets full, the ones of your oldest photos are deleted here first. They stay in iCloud."
    }

    private func freeUp() {
        isFreeing = true
        Task {
            do {
                if try await library.library.freeUpSpace() == 0 {
                    library.failure =
                        "There’s nothing to delete yet. An original goes only once it’s in iCloud and another of your devices knows about it. Open LocalGallery there, and try again."
                }
            } catch { library.failure = error.localizedDescription }
            isFreeing = false
        }
    }
}
