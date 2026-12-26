import GalleryModel
import SwiftUI

/// Copying new photos from Apple Photos, in the settings.
struct NewPhotosSection: View {
    let model: NewPhotos
    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            Toggle(
                "Copy new photos",
                isOn: Binding {
                    model.isOn
                } set: { isOn in
                    if isOn { Task { await model.turnOn() } } else { model.turnOff() }
                })
            if model.isOn {
                if model.access == .all { choices } else { AllowPhotosRow(access: model.access) }
            }
        } header: {
            Text("New photos from Apple Photos")
        } footer: {
            Text(note)
        }
        .task { await model.findDeletable() }
    }

    @ViewBuilder private var choices: some View {
        DatePicker(
            "Added since",
            selection: Binding {
                model.start
            } set: { start in
                Task { await model.setStart(Calendar.current.startOfDay(for: start)) }
            }, in: ...Date(), displayedComponents: .date)
        if let failure = model.failure { Label(failure, systemImage: "exclamationmark.triangle").font(.subheadline) }
        if let first = model.failed.first {
            let title =
                model.failed.count == 1
                ? "\(first.name) isn’t copied yet." : "\(Words.photos(model.failed.count)) aren’t copied yet."
            Label("\(title) \(first.reason)", systemImage: "exclamationmark.triangle").font(.subheadline)
        }
        Toggle(
            "Offer to delete copied photos",
            isOn: Binding {
                model.offersToDelete
            } set: { offers in
                Task { await model.setOffersToDelete(offers) }
            })
        if model.offersToDelete {
            if app.syncing?.isOn != true {
                Text("Turn on sync first. Until then, the copies are only on this device.").font(.subheadline)
                    .foregroundStyle(Design.ink2)
            } else if model.deletable.isEmpty, !model.isDeleting {
                Text(
                    "Nothing to delete now. A photo can go once its copy has gone up with sync. While you sync through a folder, all photos stay, because the folder may be on this device only."
                )
                .font(.subheadline)
                .foregroundStyle(Design.ink2)
            } else {
                DeleteCopiedButton(
                    model: model, title: "Delete \(Words.photos(model.deletable.count)) in Apple Photos…"
                )
                .formButton()
            }
            if !model.different.isEmpty { DifferentNote(count: model.different.count) }
        }
    }

    private var note: String {
        var text =
            "LocalGallery copies what’s added to Apple Photos when you open it, and at times in the background. An earlier day brings older photos too. Photos that are here already don’t come twice."
        if model.isOn, model.access == .all, model.offersToDelete { text += " " + Self.aboutDeleting }
        return text
    }

    static let aboutDeleting =
        "The system asks you before anything is deleted. If you use iCloud Photos, the photos go from Apple Photos on all your devices. They stay in its Recently Deleted album for up to 30 days."
}

/// In Collections: the offer to copy new photos, and later the one to delete
/// what's copied.
struct NewPhotosCards: View {
    let model: NewPhotos
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Group {
            if model.isUndecided {
                // One question at a time.
                if !library.asksAboutFaces, library.isLoaded { offer }
            } else if model.isDeleting || !model.deletable.isEmpty && !model.isDeletingLater {
                delete
            }
        }
        // The last file has just gone up.
        .onChange(of: library.state.sync.upload == nil) { _, isDone in
            if isDone { Task { await model.findDeletable() } }
        }
    }

    private var offer: some View {
        card(
            "Copy new photos by itself?",
            "LocalGallery can copy the photos you take from now on. It does that when you open it, and at times in the background. Apple Photos keeps them too, until you delete them there."
        ) {
            Button("Copy New Photos") { Task { await model.turnOn() } }.buttonStyle(MainButtonStyle())
            Button("Not Now") { model.turnOff() }.buttonStyle(SecondButtonStyle())
        }
    }

    private var delete: some View {
        card(
            "\(Words.photos(model.deletable.count)) copied from Apple Photos",
            "They’re in your library and have gone up with sync, so you can delete them in Apple Photos. "
                + NewPhotosSection.aboutDeleting
        ) {
            DeleteCopiedButton(model: model, title: "Delete in Apple Photos…").buttonStyle(MainButtonStyle())
            Button("Not Now") { model.isDeletingLater = true }.buttonStyle(SecondButtonStyle())
                .disabled(model.isDeleting)
        }
    }

    private func card(_ title: String, _ text: String, @ViewBuilder buttons: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(Design.ink2).fixedSize(horizontal: false, vertical: true)
            // Below each other on a narrow iPhone, so that no title breaks.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons() }
                VStack(alignment: .leading, spacing: 10) { buttons() }
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: 560, alignment: .leading)
        .card()
        .padding(.horizontal, 16)
    }
}

private struct DeleteCopiedButton: View {
    let model: NewPhotos
    let title: String
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Button(model.isDeleting ? "Comparing the Copies…" : title) {
            Task { if let failure = await model.delete() { library.failure = failure } }
        }
        .disabled(model.isDeleting)
    }
}

private struct DifferentNote: View {
    let count: Int

    var body: some View {
        Text(
            "\(Words.photos(count)) \(count == 1 ? "stays" : "stay") in Apple Photos, because the copy isn’t the same."
        )
        .font(.subheadline)
        .foregroundStyle(Design.ink2)
    }
}

/// Copying needs all photos: with only some of them allowed, new ones don't
/// show.
private struct AllowPhotosRow: View {
    let access: OutsideAccess
    @Environment(\.openURL) private var openURL

    var body: some View {
        Text(
            access == .limited
                ? "LocalGallery may see only some of your photos, so it doesn’t learn of new ones. Allow all of them in Settings."
                : "LocalGallery may not see your photos. Allow all of them in Settings."
        )
        .font(.subheadline)
        #if os(iOS)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .formButton()
        #endif
    }
}
