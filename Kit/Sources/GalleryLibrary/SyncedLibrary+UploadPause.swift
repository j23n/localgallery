import Foundation
import GalleryModel
#if canImport(Network)
import Network
#endif

/// What uploads need to know about the network that a device is on.
struct Connection: Equatable, Sendable {
    /// A personal hotspot counts too: it's another device's cellular data.
    var isCellular = false
    /// Whether Low Data Mode is on for it.
    var isLowData = false
}

/// Files wait in Low Data Mode, and if the person wants that also while the
/// device is on cellular data. Changes to the library are small and always go
/// out, and downloads go on.
extension SyncedLibrary {
    var uploadsOnCellular: Bool { notes.uploadsOnCellular ?? true }

    /// Why files have to wait on this connection.
    var uploadPause: UploadPause? {
        guard let connection else { return nil }
        // On another network, Low Data Mode may be off.
        if connection.isCellular, !uploadsOnCellular { return .cellular }
        return connection.isLowData ? .lowData : nil
    }

    /// Whether files have to wait. If cellular data matters, also until the
    /// device knows what it's on.
    var mayNotSend: Bool { uploadPause != nil || connection == nil && !uploadsOnCellular }

    public func setUploadsOnCellular(_ uploads: Bool) async throws {
        guard uploads != uploadsOnCellular else { return }
        notes.uploadsOnCellular = uploads
        notes.save()
        await stopOrGoOn()
        await publish()
    }

    func note(_ connection: Connection) async {
        let before = (uploadPause, mayNotSend)
        self.connection = connection
        // Otherwise nothing depends on it.
        if before != (uploadPause, mayNotSend) { await stopOrGoOn() }
    }

    private func stopOrGoOn() async {
        if mayNotSend { sending?.cancel() }
        await noteUploads()
        guard await engine.phase == .on else { return }
        if !mayNotSend { startTransfers() }
        // The sync screens look again.
        askForSync()
    }

    /// What the system says. Without a connection, nothing goes up anyway.
    static var systemConnection: AsyncStream<Connection> {
        #if canImport(Network)
        AsyncStream { continuation in
            let task = Task {
                for await path in NWPathMonitor() where path.status == .satisfied {
                    // The system may not count a fast cellular network as expensive.
                    continuation.yield(Connection(isCellular: path.isExpensive || path.usesInterfaceType(.cellular), isLowData: path.isConstrained))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        #else
        AsyncStream { $0.yield(Connection()) }
        #endif
    }
}
