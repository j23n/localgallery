import GalleryFiles
import SwiftUI

/// Whether the Files app shows photos from the library.
struct FilesSection: View {
    let model: PhotosInFiles

    var body: some View {
        Section {
            Toggle(
                "Show photos in the Files app",
                isOn: Binding {
                    model.isOn
                } set: { isOn in
                    Task { if isOn { await model.turnOn() } else { await model.turnOff() } }
                }
            )
            .disabled(model.isBusy)
            if model.isBusy, model.isOn {
                ProgressView("Copying photos").controlSize(.small)
            } else if model.isOn {
                LabeledContent("Room for the copies", value: Words.bytes(model.bytes))
            }
            if model.isTurnedOffInFiles {
                Label(
                    "LocalGallery is turned off in the Files app. Choose Edit in the menu of its Browse tab, and turn it on.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.subheadline)
            }
            if let failure = model.failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.subheadline)
            }
        } header: {
            Text("Choosing photos in other apps")
        } footer: {
            Text(note)
        }
        .task(id: model.isBusy) { await model.look() }
    }

    private var note: String {
        "Where another app lets you choose a file, you find LocalGallery there with your \(FilesPlan.mostPhotos) newest photos and videos and your \(FilesPlan.mostPhotos) newest favorites. Pickers that show Apple Photos can’t show LocalGallery.\n\n"
            + "They’re copies. LocalGallery encrypts its own, but the system knows their names, can find them in Search, and keeps the ones that you open unencrypted. Turn this off, and all copies are deleted."
    }
}
