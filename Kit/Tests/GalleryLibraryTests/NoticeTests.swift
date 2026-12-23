import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import Testing

/// What SyncKit leaves to the person: that they hear of it, and that there's
/// a way on.
@Suite struct NoticeTests {
    @Test func devicesThatRemovedEachOther() async throws {
        let world = try World(), mac = try await world.first(), opener = SyncedLibraryOpener(world.configuration("Phone", .phone))
        let phone = try await world.join(opener, "Phone", to: mac), pad = try await world.join("Pad", .pad, to: mac)
        try await world.settle(mac, phone, pad)
        let macID = try await mac.id(of: "Mac"), phoneID = try await mac.id(of: "Phone")
        try await world.atOnce { _ = try await mac.engine.remove(phoneID) } _: { _ = try await phone.engine.remove(macID) }
        try await pad.sync()
        #expect(await pad.notices() == [.held(id: macID, name: "Mac"), .held(id: phoneID, name: "Phone")])
        #expect(await pad.state().sync.isPaused)
        try await pad.trustDevice(macID)
        #expect(await pad.notices() == [.held(id: phoneID, name: "Phone")])
        try await pad.removeDevice(phoneID)
        try await world.settle(pad, mac)
        #expect(await pad.notices().isEmpty)
        #expect(await !pad.state().sync.isPaused)
        #expect(await mac.notices().isEmpty)

        // The iPhone hears of it, and can join again with what it has.
        await #expect(throws: LibraryError.self) { try await phone.sync() }
        #expect(await phone.notices() == [.removed])
        let again = try await world.join(opener, "Phone", to: mac)
        _ = try await again.add(world.file("a.jpg", "photo a"))
        try await world.settle(again, mac, pad)
        // Each device asks about the ones that it saw removed.
        for device in [again, mac, pad] {
            for case .held(let id, _) in await device.notices() { try await device.trustDevice(id) }
        }
        try await world.settle(again, mac, pad)
        #expect(await again.notices() == [])
        #expect(await mac.notices() == [])
        #expect(await pad.notices() == [])
        #expect(await mac.state().photos.map(\.name) == ["a.jpg"])
        #expect(await mac.state().devices.count == 3)
    }

    @Test func aRemovedDeviceKeepsItsPhotosWhenItJoinsAgain() async throws {
        let world = try World(), mac = try await world.first(), opener = SyncedLibraryOpener(world.configuration("Phone", .phone))
        let phone = try await world.join(opener, "Phone", to: mac)
        try await world.settle(mac, phone)
        _ = try await mac.engine.remove(mac.id(of: "Phone"))
        // It doesn't know yet, and imports a photo.
        _ = try await phone.add(world.file("a.jpg", "photo a"))
        await #expect(throws: LibraryError.self) { try await phone.sync() }
        let again = try await world.join(opener, "Phone", to: mac)
        try await world.settle(again, mac)
        #expect(await mac.state().photos.map(\.name) == ["a.jpg"])
        #expect(try await mac.text(#require(mac.state().photos.first).id) == "thumb of photo a")
    }

    /// Without a third device, only the recovery code settles it.
    @Test func theRecoveryCodeSettlesIt() async throws {
        for isNew in [true, false] {
            let world = try World(), first = SyncedLibraryOpener(world.configuration("Mac")), code = await first.newRecoveryCode()
            let mac = try await first.startEmpty(savedCode: code) as! SyncedLibrary, phone = try await world.join("Phone", to: mac)
            _ = try await mac.add(world.file("a.jpg", "photo a"))
            try await world.settle(mac, phone)
            let macID = try await mac.id(of: "Mac"), phoneID = try await mac.id(of: "Phone")
            try await world.atOnce { _ = try await mac.engine.remove(phoneID) } _: { _ = try await phone.engine.remove(macID) }
            try await mac.sync()
            #expect(await mac.notices() == [.disputed])
            await #expect(throws: LibraryError.self) { try await mac.keepThisList() }
            #expect(await mac.notices() == [.disputed])
            if isNew {
                let second = SyncedLibraryOpener(world.configuration("New Mac"))
                var lists: [DeviceList] = []
                do { _ = try await second.recover(code: code) } catch LibraryError.chooseDevices(let found) { lists = found }
                #expect(Set(lists.map { $0.devices.map(\.name) }) == [["Mac"], ["Phone"]])
                let list = try #require(lists.first { $0.devices.map(\.name) == ["Mac"] })
                #expect(list.staying.isEmpty)
                let new = try await second.recover(code: code, list: list.id, acceptingLosses: false) as! SyncedLibrary
                #expect(await new.state().photos.map(\.name) == ["a.jpg"])
                #expect(await new.notices().isEmpty)
            } else {
                await #expect(throws: LibraryError.wrongCode) { try await mac.settleDevices(code: first.newRecoveryCode(), list: nil, acceptingLosses: false) }
                try await mac.settleDevices(code: code, list: nil, acceptingLosses: false)
                try await mac.sync()
                #expect(await mac.notices().isEmpty)
                #expect(await mac.state().photos.map(\.name) == ["a.jpg"])
                #expect(await mac.state().devices.map(\.name) == ["Mac"])
            }
        }
    }

    /// The devices of the other side come back one by one, or are given up.
    @Test func twoNewRecoveryCodesAtOnce() async throws {
        for comesBack in [true, false] {
            let world = try World(), first = SyncedLibraryOpener(world.configuration("Mac")), code = await first.newRecoveryCode()
            let mac = try await first.startEmpty(savedCode: code) as! SyncedLibrary, second = SyncedLibraryOpener(world.configuration("Phone", .phone))
            let phone = try await world.join(second, "Phone", to: mac)
            try await world.settle(mac, phone)
            let macID = try await mac.id(of: "Mac"), phoneID = try await mac.id(of: "Phone")
            func change(_ library: SyncedLibrary, removing id: String) async throws {
                if !comesBack { _ = try await library.engine.remove(id) }
                try await library.engine.changeRecoveryCode(from: #require(RecoveryCode(code)), to: RecoveryCode())
            }
            try await world.atOnce { try await change(mac, removing: phoneID) } _: { try await change(phone, removing: macID) }
            try await mac.sync()
            #expect(await mac.notices().contains(.disputed))
            if comesBack {
                // The iPhone's old entry is still there.
                await #expect(throws: LibraryError.self) { try await mac.keepThisList() }
                let again = try await world.join(second, "Phone", to: mac)
                try await mac.removeDevice(phoneID)
                try await world.settle(mac, again)
                #expect(await again.notices().isEmpty)
                #expect(await mac.state().devices.count == 2)
            } else { try await mac.keepThisList() }
            try await mac.sync()
            #expect(await mac.notices().isEmpty)
        }
    }

    @Test func aNewRecoveryCodeIsNewsUntilItsRead() async throws {
        let world = try World(), first = SyncedLibraryOpener(world.configuration("Mac")), code = await first.newRecoveryCode()
        let mac = try await first.startEmpty(savedCode: code) as! SyncedLibrary, phone = try await world.join("Phone", to: mac)
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        try await world.settle(mac, phone)
        try await mac.changeRecoveryCode(from: code, to: first.newRecoveryCode())
        _ = try await mac.add(world.file("b.jpg", "photo b"))
        try await world.settle(mac, phone)
        #expect(await mac.notices().isEmpty)
        #expect(await phone.notices() == [.recoveryCodeChanged])
        #expect(await !phone.state().sync.isPaused)
        try await phone.dismiss(.recoveryCodeChanged)
        #expect(await phone.notices().isEmpty)
        try await phone.sync()
        #expect(await phone.notices().isEmpty)
    }

    /// A log of a lost device may never come.
    @Test func recoversWithoutWhatIsMissing() async throws {
        let world = try World(), first = SyncedLibraryOpener(world.configuration("Mac")), code = await first.newRecoveryCode()
        let mac = try await first.startEmpty(savedCode: code) as! SyncedLibrary
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        try await mac.sync()
        let before = try world.objects()
        _ = try await mac.add(world.file("b.jpg", "photo b"))
        try await mac.sync()
        let middle = try world.objects().subtracting(before).filter { $0.hasPrefix("log") }
        _ = try await mac.add(world.file("c.jpg", "photo c"))
        try await mac.sync()
        #expect(!middle.isEmpty)
        for name in middle { try FileManager.default.removeItem(at: world.object(name)) }
        let second = SyncedLibraryOpener(world.configuration("New Mac"))
        await #expect(throws: LibraryError.incomplete) { _ = try await second.recover(code: code) }
        let new = try await second.recover(code: code, list: nil, acceptingLosses: true) as! SyncedLibrary
        #expect(await new.state().photos.contains { $0.name == "a.jpg" })
    }

    @Test func twoLibrariesStartedAtOnce() async throws {
        let world = try World(), openers = [SyncedLibraryOpener(world.configuration("Mac")), SyncedLibraryOpener(world.configuration("Phone", .phone))]
        var libraries: [SyncedLibrary] = []
        func start(_ index: Int) async throws {
            let library = try await openers[index].startEmpty(savedCode: openers[index].newRecoveryCode()) as! SyncedLibrary
            _ = try await library.add(world.file("\(index).jpg", "photo \(index)"))
            try await library.sync()
            libraries.append(library)
        }
        try await world.atOnce { try await start(0) } _: { try await start(1) }
        for library in libraries { try await library.sync() }
        let joins = try #require(await libraries[0].notices() == [.otherLibrary(joinsIt: true)] ? 0 : 1)
        let stays = 1 - joins
        #expect(await libraries[joins].notices() == [.otherLibrary(joinsIt: true)])
        #expect(await libraries[stays].notices() == [.otherLibrary(joinsIt: false)])
        try await libraries[stays].dismiss(.otherLibrary(joinsIt: false))
        try await libraries[stays].sync()
        #expect(await libraries[stays].notices().isEmpty)
        let joined = try await world.join(openers[joins], joins == 0 ? "Mac" : "Phone", to: libraries[stays])
        try await world.settle(joined, libraries[stays])
        #expect(await joined.notices().isEmpty)
        for library in [joined, libraries[stays]] { #expect(await Set(library.state().photos.map(\.name)) == ["0.jpg", "1.jpg"]) }
    }

    /// A damaged object may be on its way still, so it's only news after a day,
    /// also when the app was closed meanwhile.
    @Test func whatStaysUnreadable() async throws {
        let world = try World(), secrets = MemorySecrets(), configuration = world.configuration("Mac", secrets: secrets)
        let mac = try await SyncedLibraryOpener(configuration).startEmpty(savedCode: RecoveryCode().text) as! SyncedLibrary
        let phone = try await world.join("Phone", to: mac)
        try await world.settle(mac, phone)
        let before = try world.objects()
        _ = try await phone.add(world.file("a.jpg", "photo a"))
        try await phone.sync()
        for name in try world.objects().subtracting(before) where !name.contains("blob") {
            try Data("nothing".utf8).write(to: world.object(name))
        }
        try await mac.sync()
        #expect(await mac.notices().isEmpty)
        #expect(await mac.state().photos.isEmpty)
        await mac.close()
        world.clock.advance(90_000)
        let again = try #require(try await SyncedLibraryOpener(configuration).open() as? SyncedLibrary)
        try await again.sync()
        #expect(await again.notices() == [.unreadable])
        #expect(await !again.state().sync.isPaused)
    }

    @Test func everyErrorHasASentence() {
        for error in [SyncError.keyringStalemate, .keyringIncomplete, .notOnEverySide("x"), .damaged("x"), .notReady, .incomplete] {
            #expect(!SyncedLibrary.sentence(error).contains("Something went wrong"))
        }
    }
}
