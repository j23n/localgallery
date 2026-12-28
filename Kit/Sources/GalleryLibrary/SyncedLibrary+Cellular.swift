import Foundation
#if canImport(Network)
import Network
#endif

/// Files wait while the device is on cellular data, if the person wants that.
/// Changes to the library are small and always go out, and downloads go on.
extension SyncedLibrary {
    var uploadsOnCellular: Bool { notes.uploadsOnCellular ?? true }

    /// Whether files have to wait. Also until the device knows what it's on.
    var mayNotSend: Bool { !uploadsOnCellular && isOnCellular != false }

    public func setUploadsOnCellular(_ uploads: Bool) async throws {
        guard uploads != uploadsOnCellular else { return }
        notes.uploadsOnCellular = uploads
        notes.save()
        await stopOrGoOn()
        await publish()
    }

    func noteCellular(_ isOn: Bool) async {
        guard isOn != isOnCellular else { return }
        isOnCellular = isOn
        // Otherwise nothing depends on it.
        if !uploadsOnCellular { await stopOrGoOn() }
    }

    private func stopOrGoOn() async {
        if mayNotSend { sending?.cancel() }
        await noteUploads()
        guard await engine.phase == .on else { return }
        if !mayNotSend { startTransfers() }
        // The sync screens look again.
        askForSync()
    }

    /// What the system says. A personal hotspot is another device's cellular
    /// data. Without a connection, nothing goes up anyway.
    static var systemCellular: AsyncStream<Bool> {
        #if canImport(Network)
        AsyncStream { continuation in
            let task = Task {
                for await path in NWPathMonitor() where path.status == .satisfied {
                    // The system may not count a fast cellular network as expensive.
                    continuation.yield(path.isExpensive || path.usesInterfaceType(.cellular))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        #else
        AsyncStream { $0.yield(false) }
        #endif
    }
}
