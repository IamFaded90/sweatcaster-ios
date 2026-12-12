import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import SweatCaster
#endif

final class ArcadeContinueTests: XCTestCase {
    func testCurrentGameMatchesConsoleAndFavoritesAndRequiresActualPlay() {
        let now = Date(timeIntervalSince1970: 12345)
        let plain = ArcadeGame(id: UUID(), title: "Test", system: .gameBoy, fileName: "a.gb",
                               imported: now, lastPlayed: now, favorite: false)
        let color = ArcadeGame(id: UUID(), title: "Test", system: .gameBoy, fileName: "b.gbc",
                               imported: now, lastPlayed: now.addingTimeInterval(-12), favorite: true)
        let unused = ArcadeGame(id: UUID(), title: "Ny", system: .ds, fileName: "d.nds",
                                imported: now.addingTimeInterval(30), favorite: true)
        let games = [plain, color, unused]
        XCTAssertEqual(ArcadeGame.mostRecentlyPlayed(in: games, console: nil, favoritesOnly: false)?.id, plain.id)
        XCTAssertEqual(ArcadeGame.mostRecentlyPlayed(in: games, console: nil, favoritesOnly: true)?.id, color.id)
        XCTAssertEqual(ArcadeGame.mostRecentlyPlayed(in: games, console: .gameBoyColor, favoritesOnly: false)?.id, color.id)
        XCTAssertNil(ArcadeGame.mostRecentlyPlayed(in: games, console: .gameBoy, favoritesOnly: true))
        XCTAssertNil(ArcadeGame.mostRecentlyPlayed(in: games, console: .ds, favoritesOnly: false))
    }

    func testOldThumbnailCannotRepresentANewSave() {
        let date = Date(timeIntervalSince1970: 12345)
        let shot = ArcadeStateThumbnail(savedAt: date, stateBytes: 120, jpeg: Data([1]))
        XCTAssertTrue(shot.matches(savedAt: date, stateBytes: 120))
        XCTAssertFalse(shot.matches(savedAt: date.addingTimeInterval(1), stateBytes: 120))
        XCTAssertFalse(shot.matches(savedAt: date, stateBytes: 128))
    }
}
