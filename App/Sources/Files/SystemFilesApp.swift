#if os(iOS)
    import FileProvider

    /// The Files app of this iPhone or iPad.
    struct SystemFilesApp: FilesApp {
        private static let identifier = NSFileProviderDomainIdentifier("photos")

        private var domain: NSFileProviderDomain {
            NSFileProviderDomain(identifier: Self.identifier, displayName: "LocalGallery")
        }

        func add() async throws { try await NSFileProviderManager.add(domain) }

        func remove() async throws {
            guard try await current() != nil else { return }
            try await NSFileProviderManager.remove(domain)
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
