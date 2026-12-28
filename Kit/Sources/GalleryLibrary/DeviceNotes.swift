import Foundation

/// What concerns only this device. It's in a file next to the library.
struct DeviceNotes: Codable, Equatable {
    /// Whether the person is done with the first launch.
    var hasBegun: Bool?
    /// Whether the person wants every original here. Nil until they said so.
    var keepsOriginals: Bool?
    /// Whether files go up on cellular data too. Nil until the person said so,
    /// and then they do.
    var uploadsOnCellular: Bool?
    private var file: URL?

    private enum CodingKeys: CodingKey { case hasBegun, keepsOriginals, uploadsOnCellular }

    static func file(of folder: URL) -> URL { folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + ".notes") }

    init(of folder: URL) {
        let file = Self.file(of: folder)
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Self.self, from: data) { self = saved }
        self.file = file
    }

    /// Without it, the app asks once more. So a failure is no news.
    func save() {
        guard let file, let data = try? JSONEncoder().encode(self), data != (try? Data(contentsOf: file)) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
