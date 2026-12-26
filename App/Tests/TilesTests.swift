import Testing

@testable import LocalGallery

@MainActor @Test func aWiderPageHasMoreTilesNextToEachOther() {
    let size = TileSize(width: 100, narrowest: 80)
    // Two margins of 16, and a gap of 12 between tiles.
    #expect(size.columns(onPage: 32 + 100) == 1)
    #expect(size.columns(onPage: 32 + 211) == 1)
    #expect(size.columns(onPage: 32 + 212) == 2)
    #expect(size.columns(onPage: 32 + 8 * 112 - 12) == 8)
    #expect(size.columns(onPage: 0) == 1)
    #expect(size.columns(onPage: 32 + 3 * 92 - 12) == 2)
    #expect(size.columns(onPage: 32 + 3 * 92 - 12, isNarrow: true) == 3)
}

@MainActor @Test func aRowGoesPastTheEdgeOfThePage() {
    let size = TileSize(width: 100)
    // A margin of 16, three tiles with gaps, and at least 20 of the fourth.
    #expect(size.columns(inRowOn: 16 + 3 * 112 + 20) == 4)
    #expect(size.columns(inRowOn: 16 + 3 * 112 + 19) == 3)
    #expect(size.columns(inRowOn: 16 + 4 * 112 + 20) == 5)
    #expect(size.columns(inRowOn: 0) == 2)
}

@MainActor @Test func theLastPlaceIsForShowAllWhenNotEverythingFits() {
    #expect(TileSize.shown(5, of: 5, room: 16) == 5)
    #expect(TileSize.shown(16, of: 16, room: 16) == 16)
    #expect(TileSize.shown(17, of: 17, room: 16) == 15)
    // Two memories for today, and more on their page.
    #expect(TileSize.shown(2, of: 9, room: 3) == 2)
    #expect(TileSize.shown(3, of: 9, room: 3) == 2)
    // Today's can also be ones that the page doesn't have.
    #expect(TileSize.shown(4, of: 3, room: 5) == 4)
    #expect(TileSize.shown(2, of: 2, room: 1) == 0)
}
