import GalleryModel
import SwiftUI

/// What the person has to know or decide about sync, with a way on for each.
struct NoticeSections: View {
    /// What opens over the settings.
    enum Sheet: Identifiable {
        case join, settle
        var id: Self { self }
    }

    @Environment(LibraryModel.self) private var library
    @Binding var sheet: Sheet?
    @Binding var isAdding: Bool
    @Binding var removing: Device?
    @State private var isKeepingList = false

    var body: some View {
        ForEach(library.state.sync.notices, id: \.self) { notice in
            NoticeSection(title: title(notice), text: text(notice), footer: notice.stopsSync ? Self.paused : nil) {
                actions(notice)
            }
        }
    }

    private static let paused =
        "Until then, this device sends no changes. You can go on using your library here."

    @ViewBuilder private func actions(_ notice: SyncNotice) -> some View {
        switch notice {
        case .removed, .leftOut:
            Button("Join Again…") { sheet = .join }.formButton()
        case .held(let id, let name):
            Button("Remove \(name)…") { remove(id, name) }.formButton()
            Button("Let \(name) Stay") { library.settle { try await $0.trustDevice(id) } }.formButton()
        case .waiting(let id, let name):
            Button("Remove \(name)…") { remove(id, name) }.formButton()
        case .disputed:
            Button("Use Your Recovery Code…") { sheet = .settle }.formButton()
            Button("Go On with the Devices Below…") { isKeepingList = true }
                .formButton()
                .confirmationDialog(
                    "Go on with the devices in this list?", isPresented: $isKeepingList, titleVisibility: .visible
                ) {
                    Button("Go On", role: .destructive) { library.settle { try await $0.keepThisList() } }
                } message: {
                    Text(
                        "First add every device again that you still have and that isn’t in the list. What only the others have is lost."
                    )
                }
        case .otherLibrary(let joinsIt):
            if joinsIt {
                Button("Join the Other Library…") { sheet = .join }.formButton()
            } else {
                Button("Add the Other Device…") { isAdding = true }.formButton()
            }
            Button("Keep Them Apart") { dismiss(notice) }.formButton()
        case .recoveryCodeChanged:
            Button("OK") { dismiss(notice) }.formButton()
        case .needsNewerApp, .tooLarge, .unreadable, .behind:
            EmptyView()
        }
    }

    private func dismiss(_ notice: SyncNotice) { library.settle { try await $0.dismiss(notice) } }

    private func remove(_ id: String, _ name: String) {
        removing = library.state.devices.first { $0.id == id } ?? Device(id: id, name: name, kind: .mac)
    }

    private func title(_ notice: SyncNotice) -> String {
        switch notice {
        case .removed: "This device was removed"
        case .leftOut: "This device isn’t in the list"
        case .held(_, let name): "\(name) was removed, but it’s back"
        case .waiting(_, let name): "Sync waits for \(name)"
        case .disputed: "Your devices don’t agree"
        case .needsNewerApp: "Update LocalGallery"
        case .otherLibrary: "There’s a second library"
        case .recoveryCodeChanged: "Your recovery code was changed"
        case .tooLarge: "Something holds too much to be synced"
        case .unreadable: "Some changes can’t be read"
        case .behind: "Some changes are missing"
        }
    }

    private func text(_ notice: SyncNotice) -> String {
        switch notice {
        case .removed:
            "Someone removed it on another of your devices. Your photos are still here. Join again to sync, and what you changed here goes along."
        case .leftOut:
            "Another change to your devices came in between when it was added. Open LocalGallery on the device that added it. If that doesn’t help, join again."
        case .held:
            "Your devices don’t agree whether it’s in your library. If you’ve lost it, remove it. If you still have it, let it stay. Your other devices may ask too."
        case .waiting(_, let name):
            "It wrote something that hasn’t arrived in more than a day. Open LocalGallery on it. If you don’t have it anymore or that doesn’t help, remove \(name)."
        case .disputed:
            "Two of them removed each other, or the recovery code was changed on two at once. So they may not see each other’s changes. Your recovery code settles it for the devices below."
        case .needsNewerApp:
            "Another of your devices has a newer version, and this one can’t read all its changes. Nothing is lost."
        case .otherLibrary(true):
            "Another of your devices started a library too. Join it from here, and the photos of both are in one."
        case .otherLibrary(false):
            "Another of your devices started a library too. Add that device here, and the photos of both are in one."
        case .recoveryCodeChanged:
            "It was changed on another device, so the one you saved before doesn’t work anymore. If it wasn’t you, remove the devices you don’t know below."
        case .tooLarge(let names):
            "\(names.map { "“\($0)”" }.formatted(.list(type: .and))) got so many changes on several devices that they may not show the same. If it’s an album, make smaller ones from it on each device, then delete it."
        case .unreadable:
            "Something in iCloud has been damaged or missing for more than a day. Open LocalGallery on your other devices, which can send it again."
        case .behind(let names):
            "Not everything from \(names.formatted(.list(type: .and))) has arrived for days. Open LocalGallery there, and on your other devices."
        }
    }
}

extension View {
    /// A sheet over the settings, with a way to close it.
    func overSettings(_ title: String, close: @escaping () -> Void) -> some View {
        NavigationStack {
            navigationTitle(title)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) } }
        }
        #if os(macOS)
            .frame(width: 480, height: 480)
        #endif
        .foregroundStyle(Design.ink)
    }
}
