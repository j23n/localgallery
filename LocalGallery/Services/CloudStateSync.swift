import Foundation
import os

/// The persisted people and memories decisions that follow the user across
/// devices. Everything else in UserDefaults stays per device on purpose:
/// sort order, cellular/prefetch toggles and scan bookkeeping describe the
/// device, and contact links hold `CNContact` identifiers, which are not
/// stable from one device to the next.
enum SyncedStateKey: String, CaseIterable, Sendable {
    case hiddenPeople
    case featuredPeople
    case mePersonPath
    case featuredPhotos
    case hiddenMemories
    case seenMemories
    case birthdaysEnabled

    /// The key in the iCloud store. Versioned so a future change of encoding
    /// can move to `v2.` without reading a peer's old format as the new one.
    var cloudKey: String { "v1.\(rawValue)" }

    init?(cloudKey: String) {
        guard cloudKey.hasPrefix("v1.") else { return nil }
        self.init(rawValue: String(cloudKey.dropFirst(3)))
    }
}

/// The seam over `NSUbiquitousKeyValueStore`, so tests run against an
/// in-memory store instead of the signed-in iCloud account.
protocol CloudKeyValueStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: CloudKeyValueStore {}

/// Mirrors `PeopleStore` and `MemoryCoordinator` decisions through iCloud's
/// key-value store, so hiding a person or a memory, featuring someone, picking
/// "me" or a cover photo on the iPhone shows up on the Mac, and the other way
/// round. Photos, tags and face names already travel with the library folder
/// (sidecars); this covers the state that only lived in UserDefaults.
///
/// UserDefaults stays the local source of truth: the stores keep writing it,
/// this type only pushes their values up and pulls a peer's values back in
/// through `applySynced`. Without an iCloud account (or without the
/// entitlement) the key-value store still works as a local cache and simply
/// never receives a change, so nothing here needs an availability check.
///
/// Conflict rules, per key:
/// - Last writer wins, which is iCloud's own rule for a key. Concurrent edits
///   to the *same* key on two offline devices keep only one of them.
/// - Seen dates always merge (later date per memory id), so the
///   seen-within-six-months penalty holds no matter which device showed it.
/// - The first time a device syncs, its local values are merged into the
///   cloud's (sets unioned, feature lists appended) rather than overwritten,
///   so turning sync on for a second device that already has state of its
///   own loses neither side.
///
/// Cover photos cross as **library-relative paths**, not photo ids: an id is
/// derived from the absolute path, and the same library lives under a
/// different absolute path on each device.
@MainActor
final class CloudStateSync {
    /// Set once this device has done its first merge with the cloud.
    static let mergedOnceDefaultsKey = "cloudStateSync.mergedOnce"

    private let cloud: any CloudKeyValueStore
    private let defaults: UserDefaults
    private let people: PeopleStore
    private let memories: MemoryCoordinator

    /// Photo id → path relative to the library root, or nil when the photo is
    /// not in the current library (yet). Set by the Store.
    var relativePath: (UUID) -> String? = { _ in nil }
    /// Library-relative path → the id this device derives for it, or nil
    /// while no library root is known. Set by the Store.
    var photoID: (String) -> UUID? = { _ in nil }

    /// True while a peer's value is being written into the stores, so the
    /// stores' change callbacks do not echo it straight back.
    private var isApplying = false
    /// Cover photos pulled before a library root was known. Resolved by
    /// `libraryDidChange()`.
    private var pendingFeaturedPhotos: [String: String]?
    /// A local cover photo could not be expressed as a relative path when it
    /// was pushed (library not loaded yet); push again once it can.
    private var featuredPhotosNeedPush = false
    private nonisolated(unsafe) var observer: (any NSObjectProtocol)?

    init(
        cloud: any CloudKeyValueStore,
        defaults: UserDefaults,
        people: PeopleStore,
        memories: MemoryCoordinator
    ) {
        self.cloud = cloud
        self.defaults = defaults
        self.people = people
        self.memories = memories
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Wire the store callbacks, listen for peers, and reconcile once.
    func start() {
        people.onSyncedStateChange = { [weak self] key in self?.localDidChange(key) }
        memories.onSyncedStateChange = { [weak self] key in self?.localDidChange(key) }
        if let kvs = cloud as? NSUbiquitousKeyValueStore {
            observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                object: kvs,
                queue: .main
            ) { [weak self] note in
                let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
                MainActor.assumeIsolated {
                    self?.handleExternalChange(cloudKeys: keys)
                }
            }
        }
        cloud.synchronize()
        reconcile()
    }

    /// First pass at launch: pull what the cloud has, seed what it lacks.
    func reconcile() {
        let firstMerge = !defaults.bool(forKey: Self.mergedOnceDefaultsKey)
        for key in SyncedStateKey.allCases {
            if cloud.object(forKey: key.cloudKey) == nil {
                push(key)
            } else {
                pull(key, mergeWithLocal: firstMerge)
                // A first merge (or a seen merge) can leave local ahead of
                // the cloud; push writes only when the values differ.
                push(key)
            }
        }
        defaults.set(true, forKey: Self.mergedOnceDefaultsKey)
        Log.cache.info("iCloud state sync reconciled (first merge: \(firstMerge))")
    }

    /// A peer changed some keys (or the iCloud account changed). `nil`
    /// means the notification did not say which, so everything is re-read.
    func handleExternalChange(cloudKeys: [String]?) {
        let keys = cloudKeys.map { $0.compactMap(SyncedStateKey.init(cloudKey:)) }
            ?? SyncedStateKey.allCases
        for key in keys {
            if cloud.object(forKey: key.cloudKey) == nil {
                push(key)
            } else {
                pull(key, mergeWithLocal: false)
                if key == .seenMemories { push(key) }
            }
        }
    }

    /// The library was (re)indexed: photo ids and relative paths can now be
    /// translated, so settle any cover photos that were waiting on that.
    func libraryDidChange() {
        if let pending = pendingFeaturedPhotos {
            applyFeaturedPhotos(pending)
        }
        if featuredPhotosNeedPush {
            push(.featuredPhotos)
        }
    }

    // MARK: Local → cloud

    private func localDidChange(_ key: SyncedStateKey) {
        guard !isApplying else { return }
        push(key)
    }

    private func push(_ key: SyncedStateKey) {
        let value: Any
        switch key {
        case .hiddenPeople:
            value = people.hiddenPeople.sorted()
        case .featuredPeople:
            value = people.featuredPeople
        case .mePersonPath:
            value = people.mePersonPath
        case .featuredPhotos:
            guard let encoded = encodeFeaturedPhotos() else { return }
            value = encoded
        case .hiddenMemories:
            value = memories.hiddenMemories.sorted()
        case .seenMemories:
            value = memories.seenMemoryIDs
        case .birthdaysEnabled:
            value = memories.birthdaysEnabled
        }
        if let current = cloud.object(forKey: key.cloudKey) as? NSObject,
           let next = value as? NSObject,
           current.isEqual(next) {
            return
        }
        cloud.set(value, forKey: key.cloudKey)
    }

    /// Cover photos as `[personPath: relativePath]`. A person whose photo
    /// cannot be translated right now keeps the cloud's entry rather than
    /// losing it, and the push is retried by `libraryDidChange()`.
    private func encodeFeaturedPhotos() -> [String: String]? {
        // Cloud covers this device has not adopted yet would be filtered
        // out below as "removed locally". Wait until they are resolved.
        guard pendingFeaturedPhotos == nil else {
            featuredPhotosNeedPush = true
            return nil
        }
        let local = people.featuredPhotoByPerson
        let existing = cloud.object(forKey: SyncedStateKey.featuredPhotos.cloudKey) as? [String: String]
        var out = (existing ?? [:]).filter { local[$0.key] != nil }
        var unresolved = false
        for (person, id) in local {
            if let rel = relativePath(id) {
                out[person] = rel
            } else {
                unresolved = true
            }
        }
        featuredPhotosNeedPush = unresolved
        // Nothing translatable yet and nothing in the cloud: writing `[:]`
        // now would claim "no cover photos" to every other device.
        if unresolved && out.isEmpty && existing == nil { return nil }
        return out
    }

    // MARK: Cloud → local

    private func pull(_ key: SyncedStateKey, mergeWithLocal merge: Bool) {
        let raw = cloud.object(forKey: key.cloudKey)
        isApplying = true
        defer { isApplying = false }
        switch key {
        case .hiddenPeople:
            guard let remote = raw as? [String] else { return }
            let set = Set(remote)
            people.applySynced(hiddenPeople: merge ? set.union(people.hiddenPeople) : set)
        case .featuredPeople:
            guard let remote = raw as? [String] else { return }
            let extra = merge ? people.featuredPeople.filter { !remote.contains($0) } : []
            people.applySynced(featuredPeople: remote + extra)
        case .mePersonPath:
            guard let remote = raw as? String else { return }
            let keepLocal = merge && remote.isEmpty
            people.applySynced(mePersonPath: keepLocal ? people.mePersonPath : remote)
        case .featuredPhotos:
            guard var remote = raw as? [String: String] else { return }
            if merge {
                // Local-only covers survive the first merge; they are
                // pushed (as paths) right after.
                for person in people.featuredPhotoByPerson.keys where remote[person] == nil {
                    if let id = people.featuredPhotoByPerson[person], let rel = relativePath(id) {
                        remote[person] = rel
                    }
                }
            }
            applyFeaturedPhotos(remote)
        case .hiddenMemories:
            guard let remote = raw as? [String] else { return }
            let set = Set(remote)
            memories.applySynced(hiddenMemories: merge ? set.union(memories.hiddenMemories) : set)
        case .seenMemories:
            guard let remote = raw as? [String: Date] else { return }
            memories.applySynced(seenMemoryIDs: remote)
        case .birthdaysEnabled:
            guard let remote = raw as? Bool else { return }
            memories.applySynced(birthdaysEnabled: remote)
        }
    }

    private func applyFeaturedPhotos(_ remote: [String: String]) {
        var resolved: [String: UUID] = [:]
        for (person, rel) in remote {
            guard let id = photoID(rel) else {
                // No library root yet; try again once there is one.
                pendingFeaturedPhotos = remote
                return
            }
            resolved[person] = id
        }
        pendingFeaturedPhotos = nil
        let wasApplying = isApplying
        isApplying = true
        defer { isApplying = wasApplying }
        people.applySynced(featuredPhotoByPerson: resolved)
    }
}
