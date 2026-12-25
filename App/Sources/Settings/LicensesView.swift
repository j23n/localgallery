import SwiftUI

/// The code by others in the app, with the licenses that ask to be shown.
struct LicensesView: View {
    private struct Library: Identifiable {
        let name: String
        let use: String
        /// The file with its license.
        let id: String

        var license: String {
            let file = Bundle.main.url(forResource: id, withExtension: "txt")
            return file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        }
    }

    private static let libraries = [
        Library(name: "SQLCipher", use: "Encrypts the library on this device.", id: "SQLCipher"),
        Library(name: "Automerge", use: "Merges changes from several devices.", id: "Automerge"),
        Library(name: "Swift Crypto", use: "Works out the names of photos from their content.", id: "SwiftCrypto"),
        Library(name: "YuNet", use: "Finds faces in photos.", id: "YuNet"),
        Library(name: "SFace", use: "Tells whether two faces are the same person.", id: "SFace"),
        Library(name: "SigLIP 2", use: "Sees what’s on a photo, to find tags.", id: "SigLIP2"),
    ]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(Self.libraries) { library in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(library.name).font(.headline).accessibilityAddTraits(.isHeader)
                            Text(library.use).foregroundStyle(Design.ink2)
                            Text(library.license).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Design.background)
            .navigationTitle("Acknowledgments")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .foregroundStyle(Design.ink)
        #if os(macOS)
            .frame(width: 560, height: 520)
        #endif
    }
}
