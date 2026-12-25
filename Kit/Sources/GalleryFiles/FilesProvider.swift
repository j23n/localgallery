#if canImport(FileProvider)
    import FileProvider
    import Foundation
    import UniformTypeIdentifiers

    /// What the extension for the Files app does. It only reads: the photos in
    /// the Files app are copies, and nothing there changes the library.
    ///
    /// All of it is quick and local, so it answers right away.
    open class FilesProvider: NSObject, NSFileProviderReplicatedExtension, NSFileProviderThumbnailing {
        private let store: () throws -> FilesStore?
        private let temporary: () throws -> URL

        /// - Parameters:
        ///   - store: what the app left, once it has made the key.
        ///   - temporary: where a file can be until the system takes it.
        public init(store: @escaping () throws -> FilesStore?, temporary: @escaping () throws -> URL) {
            self.store = store
            self.temporary = temporary
        }

        /// The extension says where its store is.
        public required init(domain: NSFileProviderDomain) {
            store = { nil }
            temporary = { throw NSFileProviderError(.serverUnreachable) }
        }

        open func invalidate() {}

        /// The system asks again later when the app has left nothing, or the
        /// Keychain is still locked.
        private func opened() throws -> (store: FilesStore, content: FilesContent) {
            guard let store = try? store(), let content = store.content() else {
                throw NSFileProviderError(.serverUnreachable)
            }
            return (store, content)
        }

        // MARK: Reading

        open func item(
            for identifier: NSFileProviderItemIdentifier, request: NSFileProviderRequest,
            completionHandler: @escaping (NSFileProviderItem?, (any Error)?) -> Void
        ) -> Progress {
            do {
                completionHandler(try item(identifier), nil)
            } catch {
                completionHandler(nil, error)
            }
            return Self.done
        }

        private func item(_ identifier: NSFileProviderItemIdentifier) throws -> NSFileProviderItem {
            if identifier == .rootContainer { return ProvidedFolder(nil) }
            if let folder = FilesFolder(rawValue: identifier.rawValue) { return ProvidedFolder(folder) }
            guard let item = try opened().content.item(identifier.rawValue) else {
                throw NSFileProviderError(.noSuchItem)
            }
            return ProvidedFile(item)
        }

        open func enumerator(
            for container: NSFileProviderItemIdentifier, request: NSFileProviderRequest
        ) throws -> any NSFileProviderEnumerator {
            let part: FilesEnumerator.Part
            if container == .rootContainer {
                part = .folders
            } else if container == .workingSet {
                part = .everything
            } else if let folder = FilesFolder(rawValue: container.rawValue) {
                part = .folder(folder)
            } else {
                // There's no trash.
                throw Self.unsupported
            }
            return FilesEnumerator(part) { [self] in try opened().content }
        }

        open func fetchContents(
            for identifier: NSFileProviderItemIdentifier, version: NSFileProviderItemVersion?,
            request: NSFileProviderRequest,
            completionHandler: @escaping (URL?, NSFileProviderItem?, (any Error)?) -> Void
        ) -> Progress {
            let progress = Progress(totalUnitCount: 1)
            do {
                let (store, content) = try opened()
                guard let item = content.item(identifier.rawValue) else { throw NSFileProviderError(.noSuchItem) }
                let file = try temporary().appending(path: UUID().uuidString)
                try store.copy(item, to: file) { !progress.isCancelled }
                completionHandler(file, ProvidedFile(item), nil)
            } catch is CancellationError {
                completionHandler(nil, nil, CocoaError(.userCancelled))
            } catch {
                completionHandler(nil, nil, error)
            }
            progress.completedUnitCount = 1
            return progress
        }

        open func fetchThumbnails(
            for identifiers: [NSFileProviderItemIdentifier], requestedSize size: CGSize,
            perThumbnailCompletionHandler: @escaping (NSFileProviderItemIdentifier, Data?, (any Error)?) -> Void,
            completionHandler: @escaping ((any Error)?) -> Void
        ) -> Progress {
            do {
                let (store, content) = try opened()
                for identifier in identifiers {
                    autoreleasepool {
                        do {
                            let picture = try content.item(identifier.rawValue).map(store.picture)
                            perThumbnailCompletionHandler(identifier, picture, nil)
                        } catch {
                            perThumbnailCompletionHandler(identifier, nil, error)
                        }
                    }
                }
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
            return Self.done
        }

        // MARK: Changes in the Files app

        open func createItem(
            basedOn template: NSFileProviderItem, fields: NSFileProviderItemFields, contents: URL?,
            options: NSFileProviderCreateItemOptions, request: NSFileProviderRequest,
            completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, (any Error)?) -> Void
        ) -> Progress {
            completionHandler(nil, [], false, Self.unsupported)
            return Self.done
        }

        /// The system says when a file was opened, or that it got a tag. It gets
        /// the item back as it is here.
        open func modifyItem(
            _ item: NSFileProviderItem, baseVersion version: NSFileProviderItemVersion,
            changedFields: NSFileProviderItemFields, contents: URL?, options: NSFileProviderModifyItemOptions,
            request: NSFileProviderRequest,
            completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, (any Error)?) -> Void
        ) -> Progress {
            do {
                completionHandler(
                    try self.item(item.itemIdentifier), [], changedFields.contains(.contents), nil)
            } catch {
                completionHandler(nil, [], false, error)
            }
            return Self.done
        }

        open func deleteItem(
            identifier: NSFileProviderItemIdentifier, baseVersion version: NSFileProviderItemVersion,
            options: NSFileProviderDeleteItemOptions, request: NSFileProviderRequest,
            completionHandler: @escaping ((any Error)?) -> Void
        ) -> Progress {
            // It may be gone from the library too.
            let isHere = (try? item(identifier)) != nil
            completionHandler(isHere ? NSFileProviderError(.deletionRejected) : nil)
            return Self.done
        }

        private static var unsupported: any Error { CocoaError(.featureUnsupported) }

        private static var done: Progress {
            let progress = Progress(totalUnitCount: 1)
            progress.completedUnitCount = 1
            return progress
        }
    }

    /// Lists the photos of a folder, and what changed since the last time.
    final class FilesEnumerator: NSObject, NSFileProviderEnumerator {
        enum Part {
            case folders
            case folder(FilesFolder)
            /// What the system keeps up to date: both folders with their photos.
            case everything
        }

        /// Few enough for the little memory of an extension.
        static let most = 100

        private let part: Part
        private let content: () throws -> FilesContent

        init(_ part: Part, content: @escaping () throws -> FilesContent) {
            self.part = part
            self.content = content
        }

        func invalidate() {}

        func enumerateItems(for observer: any NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
            let last = Self.last(page)
            do {
                if last == nil {
                    switch part {
                    case .folders, .everything: observer.didEnumerate(FilesFolder.allCases.map { ProvidedFolder($0) })
                    case .folder: break
                    }
                }
                let items: [FilesItem]
                switch part {
                case .folders: items = []
                case .folder(let folder): items = try content().items(in: folder, after: last, most: Self.most)
                case .everything: items = try content().items(in: nil, after: last, most: Self.most)
                }
                observer.didEnumerate(items.map { ProvidedFile($0) })
                let next = items.count == Self.most ? items.last.map { NSFileProviderPage(Data($0.id.utf8)) } : nil
                observer.finishEnumerating(upTo: next)
            } catch {
                observer.finishEnumeratingWithError(error)
            }
        }

        func enumerateChanges(for observer: any NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) {
            do {
                let content = try content()
                guard let changes = content.changes(since: String(decoding: anchor.rawValue, as: UTF8.self)) else {
                    throw NSFileProviderError(.syncAnchorExpired)
                }
                switch part {
                case .folders: break
                case .folder(let folder):
                    observer.didUpdate(changes.changed.filter { $0.folder == folder }.map { ProvidedFile($0) })
                    let prefix = folder.rawValue + "/"
                    observer.didDeleteItems(
                        withIdentifiers: changes.gone.filter { $0.hasPrefix(prefix) }.map { .init($0) })
                case .everything:
                    observer.didUpdate(changes.changed.map { ProvidedFile($0) })
                    observer.didDeleteItems(withIdentifiers: changes.gone.map { .init($0) })
                }
                observer.finishEnumeratingChanges(upTo: Self.anchor(content), moreComing: false)
            } catch {
                observer.finishEnumeratingWithError(error)
            }
        }

        func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
            completionHandler((try? content()).map(Self.anchor))
        }

        private static func anchor(_ content: FilesContent) -> NSFileProviderSyncAnchor {
            NSFileProviderSyncAnchor(Data(content.anchor.utf8))
        }

        /// The last item of the part before, or nil at the start.
        private static func last(_ page: NSFileProviderPage) -> String? {
            let starts = [NSFileProviderPage.initialPageSortedByDate, NSFileProviderPage.initialPageSortedByName]
            if starts.contains(where: { $0 as Data == page.rawValue }) { return nil }
            return String(decoding: page.rawValue, as: UTF8.self)
        }
    }

    /// LocalGallery itself, for nil, or a folder in it.
    final class ProvidedFolder: NSObject, NSFileProviderItem {
        private let folder: FilesFolder?

        init(_ folder: FilesFolder?) { self.folder = folder }

        var itemIdentifier: NSFileProviderItemIdentifier { folder.map { .init($0.rawValue) } ?? .rootContainer }
        var parentItemIdentifier: NSFileProviderItemIdentifier { .rootContainer }
        var filename: String { folder?.name ?? "LocalGallery" }
        var contentType: UTType { .folder }
        var capabilities: NSFileProviderItemCapabilities { [.allowsReading, .allowsContentEnumerating] }
        var itemVersion: NSFileProviderItemVersion {
            NSFileProviderItemVersion(contentVersion: Data("1".utf8), metadataVersion: Data("1".utf8))
        }
    }

    final class ProvidedFile: NSObject, NSFileProviderItem {
        private let item: FilesItem

        init(_ item: FilesItem) { self.item = item }

        var itemIdentifier: NSFileProviderItemIdentifier { .init(item.id) }
        var parentItemIdentifier: NSFileProviderItemIdentifier { .init(item.folder.rawValue) }
        var filename: String { item.name }
        var contentType: UTType {
            UTType(filenameExtension: URL(filePath: item.name).pathExtension) ?? .data
        }
        var capabilities: NSFileProviderItemCapabilities { .allowsReading }
        var documentSize: NSNumber? { NSNumber(value: item.bytes) }
        var creationDate: Date? { item.date }
        var contentModificationDate: Date? { item.date }
        var itemVersion: NSFileProviderItemVersion {
            NSFileProviderItemVersion(
                contentVersion: Data(item.file.utf8),
                metadataVersion: Data("\(item.name) \(item.date.timeIntervalSince1970)".utf8))
        }
    }
#endif
