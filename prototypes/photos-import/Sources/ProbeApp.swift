import Photos
import SwiftUI
import UniformTypeIdentifiers

@main
struct ProbeApp: App {
    var body: some Scene {
        WindowGroup { ProbeView() }
    }
}

@MainActor @Observable
final class ProbeModel {
    var sections: [Section] = []
    var status = ""
    var fingerprints: Fingerprints?
    private var uuids: Set<String>?
    private var task: Task<Void, Never>?

    var isRunning: Bool { task != nil }
    var text: String { sections.map(\.text).joined(separator: "\n\n") }

    #if os(macOS)
    static let device = "Mac"
    #else
    static let device = "iPhone or iPad"
    #endif

    func scan() {
        run { model in
            let found = try await ScanCheck.run(progress: model.progress)
            model.uuids = found.uuids
            return [found.section]
        }
    }

    func download() { run { [try await DownloadCheck.run(progress: $0.progress)] } }

    func identify() {
        run { model in
            let (section, found) = try await IdentifierCheck.run(device: Self.device, progress: model.progress)
            model.fingerprints = found
            return [section]
        }
    }

    func compare(_ file: URL) {
        guard let fingerprints else { return }
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        do {
            show(IdentifierCheck.compare(fingerprints, try JSONDecoder().decode(Fingerprints.self, from: Data(contentsOf: file))))
        } catch { status = "Couldn't read that file: \(Describe.error(error))" }
    }

    #if os(macOS)
    func readDatabase(_ library: URL) {
        run(needsPhotos: false) { model in
            var usual = DatabaseCheck.triesUsualPlace()
            usual.add("Permission for Photos", "\(PHPhotoLibrary.authorizationStatus(for: .readWrite).rawValue) (3 is full access)")
            return [usual, await DatabaseCheck.run(library: library, uuids: model.uuids, progress: model.progress)]
        }
    }
    #endif

    func stop() { task?.cancel() }

    private var progress: @Sendable (String) -> Void {
        { text in Task { @MainActor in if self.isRunning { self.status = text } } }
    }

    private func run(needsPhotos: Bool = true, _ check: @escaping @MainActor (ProbeModel) async throws -> [Section]) {
        guard task == nil else { return }
        status = "Starting"
        task = Task {
            defer { task = nil }
            if needsPhotos {
                let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                guard access == .authorized else {
                    status = "This needs full access to Photos. Turn it on in the privacy settings. (Now: \(access.rawValue))"
                    return
                }
            }
            do {
                for section in try await check(self) { show(section) }
                status = "Done"
            } catch is CancellationError { status = "Stopped" } catch { status = "Failed: \(Describe.error(error))" }
        }
    }

    /// A check that ran again replaces what it found before.
    private func show(_ section: Section) {
        sections.removeAll { $0.title == section.title }
        sections.append(section)
    }
}

struct ProbeView: View {
    private enum Picking { case library, fingerprints }

    @State private var model = ProbeModel()
    @State private var picking = Picking.fingerprints
    @State private var isPicking = false
    @State private var saving: SavedFile?
    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nothing here edits your library. Photos may keep the originals that 3 and 4 download. The results hold counts and error codes, no names or pictures.")
            VStack(alignment: .leading) {
                Button("1. Scan the library") { model.scan() }
                #if os(macOS)
                Button("2. Read Photos' database…") { pick(.library) }
                #endif
                Button("3. Test downloads from iCloud (up to about 600 MB)") { model.download() }
                Button("4. Read identifiers (downloads up to 20 photos and 200 small edit files)") { model.identify() }
                Button("Save identifiers for another device…") { saveFingerprints() }.disabled(model.fingerprints == nil)
                Button("Compare with another device's identifiers…") { pick(.fingerprints) }.disabled(model.fingerprints == nil)
            }
            .disabled(model.isRunning)
            HStack {
                Text(model.status).foregroundStyle(.secondary)
                if model.isRunning { Button("Stop") { model.stop() } }
            }
            ScrollView {
                Text(model.text).font(.body.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Save results…") { save(Data(model.text.utf8), "photos-import.probe.txt", .plainText) }.disabled(model.sections.isEmpty)
        }
        .padding()
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 640)
        #endif
        .fileImporter(isPresented: $isPicking, allowedContentTypes: picking == .library ? [.package] : [.json]) { result in
            guard case .success(let file) = result else { return }
            switch picking {
            case .library:
                #if os(macOS)
                model.readDatabase(file)
                #endif
            case .fingerprints: model.compare(file)
            }
        }
        .fileExporter(isPresented: $isSaving, document: saving, contentType: saving?.type ?? .plainText, defaultFilename: saving?.name) { result in
            if case .failure(let error) = result { model.status = "Couldn't save: \(Describe.error(error))" }
        }
    }

    private func pick(_ what: Picking) {
        picking = what
        isPicking = true
    }

    private func saveFingerprints() {
        guard let found = model.fingerprints, let data = try? JSONEncoder().encode(found) else { return }
        save(data, "identifiers.probe.json", .json)
    }

    private func save(_ data: Data, _ name: String, _ type: UTType) {
        saving = SavedFile(data: data, name: name, type: type)
        isSaving = true
    }
}

struct SavedFile: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText, .json]
    var data: Data, name: String, type: UTType

    init(data: Data, name: String, type: UTType) { (self.data, self.name, self.type) = (data, name, type) }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
