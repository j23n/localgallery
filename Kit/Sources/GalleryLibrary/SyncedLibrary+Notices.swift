import Foundation
import GalleryModel
import SyncKit

/// What the person has to know or decide about sync, from SyncKit's report.
extension SyncedLibrary {
    /// Works out the notices after a sync that worked.
    func note(_ report: SyncReport) async {
        let day: TimeInterval = 86400
        var since: [String: Date] = [:]
        func names(_ devices: some Sequence<String>) async -> [(id: String, name: String)] {
            var result: [(id: String, name: String)] = []
            for id in devices { result.append((id, await name(of: id) ?? "A device")) }
            return result.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        }

        var notices: [SyncNotice] = []
        for device in await names(report.heldFor) { notices.append(.held(id: device.id, name: device.name)) }
        if report.isLeftOut { notices.append(.leftOut) }
        let waiting = lasting("waiting/", report.waitingFor.subtracting(report.heldFor), day, &since)
        for device in await names(waiting) { notices.append(.waiting(id: device.id, name: device.name)) }
        // Removing the lost one of two that removed each other settles it.
        if report.isKeyringDisputed, report.heldFor.isEmpty { notices.append(.disputed) }
        if report.needsNewerApp { notices.append(.needsNewerApp) }
        otherVault = report.otherVault?.vault
        if let other = report.otherVault, !notes.dismissed.contains(other.vault) { notices.append(.otherLibrary(joinsIt: other.wins)) }
        if report.recoveryCodeChanged { notices.append(.recoveryCodeChanged) }
        if !report.tooLarge.isEmpty { notices.append(.tooLarge(report.tooLarge.map(title).sorted())) }
        if !lasting("rejected/", report.rejected, day, &since).isEmpty { notices.append(.unreadable) }
        let behind = await names(lasting("behind/", report.behind, 3 * day, &since))
        if !behind.isEmpty { notices.append(.behind(behind.map(\.name))) }

        status.notices = notices
        notes.since = since
        notes.save()
    }

    /// The ones that have been there for so long. Keeps in `since` when each was first seen.
    private func lasting(
        _ kind: String, _ ids: some Sequence<String>, _ time: TimeInterval, _ since: inout [String: Date]
    ) -> [String] {
        let now = configuration.now()
        return ids.filter { id in
            let first = min(notes.since[kind + id] ?? now, now)
            since[kind + id] = first
            return now.timeIntervalSince(first) >= time
        }
    }

    /// What the person calls it.
    private func title(_ id: DocumentID) -> String {
        let key = id.description
        return catalog.albums[key]?.album.name ?? catalog.people[key]?.person.name ?? catalog.photos[key]?.photo.name ?? "Something deleted"
    }

    private func take(away isGone: (SyncNotice) -> Bool) async {
        status.notices.removeAll(where: isGone)
        await publish()
    }

    public func dismiss(_ notice: SyncNotice) async throws {
        switch notice {
        case .recoveryCodeChanged:
            var read = SyncReport()
            read.recoveryCodeChanged = true
            try await withSentences { [read] in try await engine.handled(read) }
        case .otherLibrary:
            if let otherVault { notes.dismissed.insert(otherVault) }
            notes.save()
        default: return
        }
        await take { $0 == notice }
    }

    public func trustDevice(_ id: String) async throws {
        try await withSentences { try await engine.trust(id) }
        await take { if case .held(id, _) = $0 { true } else { false } }
        wake()
    }

    public func keepThisList() async throws {
        do { try await engine.giveUpOtherSides() } catch SyncError.notReady {
            throw LibraryError.failed("That doesn’t settle it yet. Add the devices you have again, and remove their old entries from the list. If it still doesn’t work, use your recovery code.")
        } catch { throw LibraryError.failed(Self.sentence(error)) }
        await take { $0 == .disputed }
        wake()
    }

    public func settleDevices(code: String, list: DeviceList.ID?, acceptingLosses: Bool) async throws {
        try await withSentences { try await engine.recoverLibrary(code: code, list: list, acceptingLosses: acceptingLosses) }
        try await load()
        await take { $0 == .disputed }
        wake()
    }

    /// Before this device joins the other library, it gets what only the
    /// current one has.
    func fetchAllForOtherLibrary() async throws {
        guard otherVault != nil else { return }
        try await withSentences { for blob in try await engine.blobsElsewhere() { try await engine.download(blob) } }
    }
}

extension SyncEngine {
    /// Opens the library with its recovery code. The other devices stay; the
    /// person removes a lost one afterwards.
    func recoverLibrary(code text: String, list: DeviceList.ID?, acceptingLosses: Bool) async throws {
        guard let code = RecoveryCode(text) else { throw LibraryError.wrongCode }
        let sides = try await keyringSides(with: code), staying = sides.first?.onEverySide ?? []
        do { try await recover(with: code, keeping: staying, keepingEdits: true, side: list, acceptingLosses: acceptingLosses) } catch SyncError.incomplete {
            throw LibraryError.incomplete
        } catch let error where [.keyringStalemate, .keyringIncomplete].contains(error as? SyncError) {
            throw LibraryError.chooseDevices(sides.map { side in
                DeviceList(id: side.id, changed: side.changedAt, devices: side.devices.map { SyncedLibrary.device($0) }, staying: side.onEverySide)
            })
        }
    }
}

/// What concerns only this device. It's in a file next to the library, and
/// holds only random names.
struct DeviceNotes: Codable, Equatable {
    /// Since when something has been in the reports.
    var since: [String: Date] = [:]
    /// The other libraries that the person has read about.
    var dismissed: Set<String> = []
    /// Whether the person wants every original here. Nil until they said so.
    var keepsOriginals: Bool?
    private var file: URL?

    private enum CodingKeys: CodingKey { case since, dismissed, keepsOriginals }

    init(of folder: URL) {
        let file = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + ".notes")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Self.self, from: data) { self = saved }
        self.file = file
    }

    /// Without it, a notice comes later or once more. So a failure is no news.
    func save() {
        guard let file, let data = try? JSONEncoder().encode(self), data != (try? Data(contentsOf: file)) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
