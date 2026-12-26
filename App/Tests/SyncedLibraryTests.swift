import CoreImage
import Foundation
import GalleryLibrary
import GalleryModel
import SyncKit
import SyncKitUI
import Testing

@testable import LocalGallery

/// Two devices with the app's own reader and renderer. The package's tests
/// have the rest, with pictures made of text.
struct SyncedLibraryTests {
    private struct Device {
        let opener: SyncedLibraryOpener
        let connection = TestConnection()

        init(_ name: String, _ kind: GalleryModel.Device.Kind, in folder: URL) {
            opener = SyncedLibraryOpener(
                .test(
                    profile: name, home: folder, store: folder.appending(path: "Store"), defaults: .standard, connection: connection,
                    deviceName: name, deviceKind: kind, reader: SystemMediaReader(), renderer: Renderer.jpeg))
        }
    }

    private func photo(in folder: URL) throws -> URL {
        let image = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(
            to: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let url = folder.appending(path: "red.jpg")
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try #require(CIContext().jpegRepresentation(of: image, colorSpace: space)).write(to: url)
        return url
    }

    /// Waits for a state that fits, as the screens do.
    private func state(
        of library: any Library, _ sentence: Comment, where fits: @escaping @Sendable (LibraryState) -> Bool
    ) async throws -> LibraryState {
        let found = try await withThrowingTaskGroup(of: LibraryState?.self) { group in
            group.addTask { await library.updates().first(where: fits) }
            group.addTask {
                try await Task.sleep(for: .seconds(60))
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        return try #require(found, sentence)
    }

    /// Sends and fetches everything, as the app does.
    private func sync(_ library: SyncedLibrary) async throws {
        _ = try await LibrarySync(library).sync()
        try await library.transfer()
    }

    /// What the two shared screens do.
    private func join(_ library: SyncedLibrary, to other: SyncedLibrary) async throws {
        let new = LibrarySync(library), old = LibrarySync(other), offeredAt = Date.now
        let code = PairingCode(app: await old.appID)
        try await new.requestToJoin(with: code, keepingEdits: true)
        #expect(try await old.joinRequest(for: code, offeredAt: offeredAt) == nil)
        let step = try await new.continueJoining(with: code)
        let request = try #require(try await old.joinRequest(for: code, offeredAt: offeredAt))
        #expect(step == .confirm(request.confirmation))
        try await old.approve(request, for: code, offeredAt: offeredAt)
        try await new.confirmJoining(with: code)
        #expect(try await new.continueJoining(with: code) == .joined)
        try await new.reload()
    }

    @Test func twoDevicesMeetInAConflict() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = Device("Mac", .mac, in: folder)
        let second = Device("iPhone", .phone, in: folder)
        let mac = try await first.opener.open()
        #expect(await mac.isNew())
        for try await progress in mac.importFiles([try photo(in: folder)]) { #expect(progress.failed.isEmpty) }

        // Sync goes on after the photo is there. Then the new device joins with a code.
        try await LibrarySync(mac).start(savedCode: RecoveryCode(), besidesOthers: false)
        try await sync(mac)
        let phone = try await second.opener.open()
        try await join(phone, to: mac)
        try await sync(phone)

        // The photo comes across, with a picture.
        let photo = try #require(try await state(of: phone, "the photo comes") { !$0.photos.isEmpty }.photos.first)
        #expect(photo.width == 1200 && photo.height == 800)
        let thumb = try await phone.picture(of: photo.id, edit: nil, size: .thumb)
        #expect(Bitmap.decode(thumb, longestSide: 400)?.image.width == 400)

        // Offline, both edit it. The iPhone only has the preview, as after
        // opening the photo.
        _ = try await phone.picture(of: photo.id, edit: nil, size: .preview)
        first.connection.isOn = false
        second.connection.isOn = false
        try await mac.perform(.saveEdit(photo.id, EditSteps(light: .init(exposure: 0.5)), base: nil))
        try await phone.perform(.saveEdit(photo.id, EditSteps(mono: .init()), base: nil))
        first.connection.isOn = true
        second.connection.isOn = true
        for library in [mac, phone, mac] { try await sync(library) }
        let review = try #require(
            try await state(of: mac, "the conflict shows") { !$0.reviews.isEmpty }.reviews.first)
        guard case .edits(_, let options, let combined) = review.question else {
            Issue.record("It asks about \(review.question).")
            return
        }
        #expect(options.count == 2 && combined != nil)
        try await mac.perform(.answer(reviewID: review.id, .combineEdits))
        for library in [mac, phone] { try await sync(library) }
        let end = try await state(of: phone, "the answer comes") {
            $0.reviews.isEmpty && $0.photos.first?.edits.count == 3
        }
        #expect(end.photos.first?.shown?.steps == combined)
    }

    /// The app in a simulator meets the one on the Mac in this folder.
    @Test(.enabled(if: sharesAFolder)) func reachesTheSharedFolder() throws {
        let file = URL(filePath: "/Users/Shared").appending(path: UUID().uuidString)
        try Data("a".utf8).write(to: file)
        #expect(try Data(contentsOf: file) == Data("a".utf8))
        try FileManager.default.removeItem(at: file)
    }
}

private let sharesAFolder: Bool = {
    #if os(macOS) || targetEnvironment(simulator)
        return true
    #else
        return false
    #endif
}()
