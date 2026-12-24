import GalleryLibrary
import GalleryModel
import SwiftUI

#if os(macOS)
    /// The Settings window. It has no library before the first launch is done.
    struct SyncSettings: View {
        @Environment(AppModel.self) private var app

        var body: some View {
            Group {
                if let library = app.library {
                    SyncView().environment(library)
                } else {
                    ContentUnavailableView("Start your library first", systemImage: "photo.stack")
                }
            }
            .frame(width: 520, height: 560)
        }
    }
#endif

/// How sync is doing, and the devices that have the library.
struct SyncView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryModel.self) private var library
    @State private var isAdding = false
    @State private var removing: Device?
    @State private var toExport: ExportSelection?
    @State private var isChangingCode = Launch.changesCode
    @State private var notice: NoticeSections.Sheet?
    @State private var showsLicenses = false
    @State private var isConnected = Libraries.connection.isOn

    var body: some View {
        ScrollViewReader { reader in
            form.task {
                guard Launch.showsEnd else { return }
                // The rows have to be there first.
                try? await Task.sleep(for: .seconds(1))
                reader.scrollTo("end", anchor: .bottom)
            }
        }
    }

    private var form: some View {
        Form {
            CloudSection()
            NoticeSections(sheet: $notice, isAdding: $isAdding, removing: $removing)
            Section("Library") {
                LabeledContent {
                    if case .syncing = sync.phase {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Sync Now") { library.sync() }.formButton()
                    }
                } label: {
                    Text(status)
                    if let last = sync.lastSync {
                        Text("Last synced \(last.formatted(.relative(presentation: .named)))")
                    }
                }
                if let upload = sync.upload {
                    ProgressView(value: upload.fraction) {
                        Text("Uploading originals")
                    } currentValueLabel: {
                        Text("\(Words.bytes(upload.done)) of \(Words.bytes(upload.total))")
                    }
                }
                LabeledContent("Photos and videos", value: library.index.grid.count.formatted())
                LabeledContent("All originals", value: Words.bytes(sync.libraryBytes))
            }
            StorageSection()
            TaggingSection()
            if library.state.faceFinding.isPossible { FacesSection() }
            Section {
                ForEach(library.state.devices) { device in
                    // LabeledContent would put the button under a long name.
                    HStack {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name)
                                Text(detail(device)).font(.subheadline).foregroundStyle(Design.ink2)
                            }
                        } icon: {
                            // As wide as the widest, so the names line up on the Mac.
                            Image(systemName: Words.symbol(device.kind)).foregroundStyle(Design.accentText)
                                .frame(width: 24)
                        }
                        Spacer(minLength: 12)
                        if !device.isThisDevice {
                            Button("Remove") { removing = device }.formButton().fixedSize()
                        }
                    }
                }
                Button("Add a Device…", systemImage: "plus") { isAdding = true }.formButton()
            } header: {
                Text("Devices")
            } footer: {
                Text("Your library is encrypted. Only these devices can open it.")
            }
            Section {
                Button("Get a New Code…", systemImage: "key") { isChangingCode = true }.formButton()
            } header: {
                Text("Recovery code")
            } footer: {
                Text(
                    "The code opens your library when you’ve lost all your devices. Get a new one if someone else has seen yours. You need the current one for that."
                )
            }
            Section {
                Button("Export Everything…", systemImage: "square.and.arrow.up") { toExport = .everything }
                    .formButton()
                    .disabled(library.exporting != nil || library.state.photos.isEmpty)
            } header: {
                Text("Your files")
            } footer: {
                Text(Self.exportNote)
            }
            Section("Place names") {
                Text(
                    "The names of places come from a list of towns in the app, so nobody learns where you took your photos. Only when you show a photo’s place on a map does Apple send that map and learn the area. The list is by [GeoNames](https://www.geonames.org), under the [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) license."
                )
                .font(.subheadline)
                .foregroundStyle(Design.ink2)
            }
            Section {
                Button("Acknowledgments…") { showsLicenses = true }.formButton().id("end")
            }
            if app.opener is SyncedLibraryOpener, !Libraries.usesCloud {
                Section {
                    Toggle("Connected to the other devices", isOn: $isConnected)
                        .onChange(of: isConnected) {
                            Libraries.connection.isOn = isConnected
                            if isConnected { library.sync() }
                        }
                } header: {
                    Text("For testing")
                } footer: {
                    Text(
                        "Turn it off on two devices, change one photo on both, and turn it on again to get a conflict.")
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        #if os(macOS)
            // Or the headings show through the title. The main window hides its
            // toolbar's background, and any edge effect with it.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0).background(Design.background, ignoresSafeAreaEdges: .top)
            }
        #endif
        .background(Design.background)
        .navigationTitle("Sync and Devices")
        .inlineTitle()
        .sheet(isPresented: $isAdding) { AddDeviceView() }
        .sheet(isPresented: $isChangingCode) { RecoveryCodeView() }
        .sheet(isPresented: $showsLicenses) { LicensesView() }
        .sheet(item: $notice) { sheet in
            switch sheet {
            case .join:
                JoinView { notice = nil }.overSettings("Join a Library") { notice = nil }
            case .settle:
                RecoverView(action: "Settle It") { code, list, acceptingLosses in
                    try await library.library.settleDevices(code: code, list: list, acceptingLosses: acceptingLosses)
                    notice = nil
                }
                .overSettings("Recovery Code") { notice = nil }
            }
        }
        .exportPicker($toExport) {
            #if os(iOS)
                // The library shows how far it is.
                dismiss()
            #endif
        }
        .confirmationDialog(
            "Remove \(removing?.name ?? "this device")?",
            isPresented: Binding {
                removing != nil
            } set: {
                if !$0 { removing = nil }
            }, titleVisibility: .visible, presenting: removing
        ) { device in
            Button("Remove", role: .destructive) { remove(device) }
        } message: { _ in
            Text("It can’t open new photos and changes anymore. What’s already on it stays there.")
        }
    }

    private static var exportNote: String {
        let note =
            "Copies every original into a folder by year and month, hidden photos too. Edited photos get a second file. "
            + "Tags, people, captions and dates go into .xmp files, and each album into a list. The copies aren’t encrypted."
        #if os(iOS)
            return note + " Keep LocalGallery open until it’s done."
        #else
            return note
        #endif
    }

    private var sync: SyncStatus { library.state.sync }

    private var status: String {
        if sync.isPaused { return "Waiting for you" }
        return switch sync.phase {
        case .off: "Only on this device"
        case .idle: "Up to date"
        case .syncing: "Syncing"
        case .failed(let reason): reason
        }
    }

    private func detail(_ device: Device) -> String {
        if device.isThisDevice { return "This device" }
        guard let seen = device.lastSeen else { return "Not seen yet" }
        let when = seen.formatted(.relative(presentation: .named))
        return device.isQuiet
            ? "Last seen \(when). While it’s here, deleted photos can’t be erased for good." : "Last seen \(when)"
    }

    private func remove(_ device: Device) {
        Task {
            do { try await library.library.removeDevice(device.id) } catch {
                library.failure = error.localizedDescription
            }
        }
    }
}

/// Shows a code, waits for the new device, and compares the number.
struct AddDeviceView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var code: PairingCode?
    @State private var request: JoinRequest?
    @State private var isWorking = false
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 18) {
            if let request {
                Image(systemName: Words.symbol(request.deviceKind)).font(.largeTitle).foregroundStyle(Design.accentText)
                Text("\(request.device) wants to join your library").font(.title2.bold())
                    .multilineTextAlignment(.center)
                Text("Check that it shows the same number. It can then open all your photos.")
                    .foregroundStyle(Design.ink2).multilineTextAlignment(.center)
                NumberView(number: request.number)
                Button("They Match, Add It") { answer(request, isRight: true) }
                    .buttonStyle(MainButtonStyle(isWide: true))
                Button("They’re Different") { answer(request, isRight: false) }
                    .buttonStyle(SecondButtonStyle(isWide: true))
            } else {
                Text("Add a device").font(.title2.bold())
                Text("Open LocalGallery on the new device, choose Join from Another Device, and enter this code.")
                    .foregroundStyle(Design.ink2).multilineTextAlignment(.center)
                if let code {
                    Text(code.text)
                        .font(.title2.monospaced())
                        .textSelection(.enabled)
                        .multilineTextAlignment(.center)
                        .padding(20)
                        .frame(maxWidth: .infinity)
                        .card()
                    ProgressView("Waiting for the new device")
                } else if failure == nil {
                    ProgressView()
                }
                if failure != nil {
                    Button("New Code") { attempt += 1 }.buttonStyle(MainButtonStyle(isWide: true))
                }
                Button("Cancel") { dismiss() }.buttonStyle(SecondButtonStyle(isWide: true))
            }
            FailureText(failure)
        }
        .disabled(isWorking)
        .padding(28)
        .frame(maxWidth: 440, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .background(Design.background)
        .foregroundStyle(Design.ink)
        #if os(macOS)
            .frame(width: 460, height: 440)
        #endif
        .task(id: attempt) { await wait() }
    }

    private func wait() async {
        failure = nil
        code = nil
        request = nil
        do {
            code = try await library.library.pairingCode()
            request = try await library.library.joinRequest()
        } catch is CancellationError {
        } catch {
            code = nil
            failure = error.localizedDescription
        }
    }

    private func answer(_ request: JoinRequest, isRight: Bool) {
        isWorking = true
        Task {
            if isRight {
                do {
                    try await library.library.approve(request)
                    dismiss()
                } catch {
                    failure = error.localizedDescription
                }
            } else {
                await library.library.decline(request)
                dismiss()
            }
            isWorking = false
        }
    }
}

extension View {
    /// The button for sync and devices. The Mac has them in its settings.
    func syncButton(isShown: Bool = true) -> some View { modifier(SyncButton(isShown: isShown)) }
}

private struct SyncButton: ViewModifier {
    let isShown: Bool
    @Environment(LibraryModel.self) private var library
    @State private var showsSync = false

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .toolbar {
                    if isShown {
                        ToolbarItem {
                            let needsPerson = library.state.sync.needsPerson
                            Button(
                                "Sync and Devices", systemImage: needsPerson ? "exclamationmark.icloud" : "gearshape"
                            ) {
                                showsSync = true
                            }
                        }
                    }
                }
                .sheet(isPresented: $showsSync) {
                    NavigationStack {
                        SyncView().toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showsSync = false } }
                        }
                    }
                }
        #else
            content
        #endif
    }
}
