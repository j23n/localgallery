#if os(iOS)
    import FileProvider
    import GalleryModel

    /// The Files app of this iPhone or iPad.
    struct SystemFilesApp: FilesApp {
        private static let identifier = NSFileProviderDomainIdentifier("photos")

        private var domain: NSFileProviderDomain {
            NSFileProviderDomain(identifier: Self.identifier, displayName: "LocalGallery")
        }

        func add() async throws {
            do {
                try await NSFileProviderManager.add(domain)
            } catch let error as NSFileProviderError where error.code == .providerNotFound && ExtensionPlace.isTest {
                throw LibraryError.failed("The system only allows it in a build that’s signed with a team.")
            }
        }

        func remove() async throws {
            do {
                guard try await current() != nil else { return }
                try await NSFileProviderManager.remove(domain)
            } catch let error as NSFileProviderError where error.code == .providerNotFound {
                // The system doesn't know the extension, so it's nowhere.
            }
        }

        func refresh() async {
            // The system has just been told that there's something, so a failure
            // means that it looks later by itself.
            try? await NSFileProviderManager(for: domain)?.signalEnumerator(for: .workingSet)
        }

        func isTurnedOff() async -> Bool {
            let domain = try? await current()
            return domain?.userEnabled == false
        }

        private func current() async throws -> NSFileProviderDomain? {
            try await NSFileProviderManager.domains().first { $0.identifier == Self.identifier }
        }
    }
#endif
