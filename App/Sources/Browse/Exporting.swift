import GalleryModel
import SwiftUI

extension View {
    /// Asks for a folder while there's something to export, then exports it there.
    func exportPicker(_ selection: Binding<ExportSelection?>, started: @escaping () -> Void = {}) -> some View {
        modifier(ExportPicker(selection: selection, started: started))
    }
}

private struct ExportPicker: ViewModifier {
    @Environment(LibraryModel.self) private var library
    @Binding var selection: ExportSelection?
    let started: () -> Void
    /// The picker clears the selection before it returns the folder.
    @State private var picking: ExportSelection?

    func body(content: Content) -> some View {
        content
            .onChange(of: selection) { _, new in picking = new ?? picking }
            // On a view of its own, because a view has only one file picker.
            .background {
                Color.clear.fileImporter(
                    isPresented: Binding {
                        selection != nil
                    } set: {
                        if !$0 { selection = nil }
                    }, allowedContentTypes: [.folder]
                ) { result in
                    guard case .success(let folder) = result, let picking else { return }
                    library.export(picking, to: folder)
                    started()
                }
                .fileDialogConfirmationLabel("Export Here")
                .fileDialogMessage("Choose a folder for the copies.")
            }
    }
}

/// How far an export is.
struct ExportBanner: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        if let progress = library.exporting {
            HStack(spacing: 12) {
                ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                Text("Exporting \(progress.done) of \(progress.total)")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                Button {
                    library.stopExporting()
                } label: {
                    // The frame is in the label, so all of it can be clicked.
                    Label("Stop", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Design.accentText)
                .help("Stop")
            }
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .padding(.vertical, 5)
            .glassEffect()
        }
    }
}

/// Asks where an export goes, and says how it went.
struct ExportAlert: ViewModifier {
    @Environment(LibraryModel.self) private var library

    func body(content: Content) -> some View {
        @Bindable var library = library
        content
            .exportPicker($library.toExport)
            .alert(
                library.exported.map(title) ?? "",
                isPresented: Binding {
                    library.exported != nil
                } set: {
                    if !$0 { library.exported = nil }
                },
                presenting: library.exported
            ) { progress in
                #if os(macOS)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([progress.folder]) }
                #endif
                Button("OK", role: .cancel) {}
            } message: { progress in
                Text(message(progress))
            }
    }

    private func title(_ progress: ExportProgress) -> String {
        progress.failed.isEmpty ? "Exported \(Words.photos(progress.total))" : "Some files weren’t exported"
    }

    private func message(_ progress: ExportProgress) -> String {
        let name = "“\(progress.folder.lastPathComponent)”"
        guard let first = progress.failed.first else {
            return progress.total == 1 ? "It’s in \(name)." : "They’re in \(name)."
        }
        let folder = "The others are in \(name)."
        return progress.failed.count == 1
            ? "\(first.name) is missing. \(first.reason) \(folder)"
            : "\(progress.failed.count) files are missing, such as \(first.name). \(first.reason) \(folder)"
    }
}
