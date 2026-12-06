import Foundation
import XCTest
@testable import SweatCaster

final class MusicRadioTests: XCTestCase {
    private func song(_ index: Int, title: String = "House", duration: Double = 180) -> MusicTrack {
        .init(id: String(format: "%011d", index), title: title, artist: "Artist", duration: duration)
    }
    func testParsesMixtapeSearchAndRadioRenderersAndRejectsBadIDs() throws {
        let fixture = #"""
        {"contents":[
          {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"abcdefghijk"},
             "flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"House song"}]}}},
                            {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Artist"},{"text":" • "},{"text":"Album"}]}}}],
             "fixedColumns":[{"musicResponsiveListItemFixedColumnRenderer":{"text":{"simpleText":"3:20"}}}],
             "thumbnail":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"//i.ytimg.com/test.jpg"}]}}}}},
          {"playlistPanelVideoRenderer":{"videoId":"lmnopqrstuv","title":{"runs":[{"text":"Radio song"}]},"longBylineText":{"simpleText":"DJ"},"lengthText":{"runs":[{"text":"4:05"}]}}},
          {"playlistPanelVideoRenderer":{"videoId":"abcdefghijk","title":{"simpleText":"Duplicate"}}},
          {"playlistPanelVideoRenderer":{"videoId":"../bad","title":{"simpleText":"Bad"}}},
          {"playlistPanelVideoRenderer":{"videoId":"00000000000","title":{"simpleText":"Blocked"},"unplayableText":{}}}
        ]}
        """#
        let tracks = try MusicRadioCatalog.parse(Data(fixture.utf8))
        XCTAssertEqual(tracks.map(\.title), ["House song", "Radio song"])
        XCTAssertEqual(tracks.map(\.duration), [200, 245])
        XCTAssertEqual(tracks[0].artist, "Artist")
        XCTAssertEqual(tracks[0].artwork?.scheme, "https")
        XCTAssertThrowsError(try MusicRadioCatalog.parse(Data("<html>login</html>".utf8)))
        XCTAssertEqual(try MusicRadioCatalog.parse(Data("{\"error\":\"login\"}".utf8)), [])
    }
    func testLocalAIOutputIsBoundedAndCannotInventPlayableSongs() throws {
        let plan = try MusicRadioPlan.decode("```json\n{\"query\":\"instrumental house\",\"focus\":[\"house\"],\"avoid\":[\"live\"]}\n```")
        XCTAssertEqual(plan.query, "instrumental house")
        for invalid in ["no JSON", "{\"query\":\"https://example.com\",\"focus\":[],\"avoid\":[]}", "{\"query\":\" \",\"focus\":[],\"avoid\":[]}"] {
            XCTAssertThrowsError(try MusicRadioPlan.decode(invalid))
        }
        let tracks = [song(1), song(2), song(3)]
        XCTAssertEqual(try MusicRadioPlan.reordered("{\"order\":[2,0]}", candidates: tracks), [tracks[2], tracks[0], tracks[1]])
        for order in ["[4]", "[-1]", "[0,0]", "[]", "[\"fake-song\"]"] {
            XCTAssertThrowsError(try MusicRadioPlan.reordered("{\"order\":\(order)}", candidates: tracks))
        }
    }
    func testRankingExcludesUnwantedLongAndDuplicateSongsAndRespectsSkips() {
        let plan = MusicRadioPlan(query: "house", focus: ["house"], avoid: ["live"])
        let tracks = [song(1), song(1), song(2, title: "House LIVE"), song(3, duration: 7200), song(4), song(5, duration: .nan)]
        XCTAssertEqual(plan.candidates(tracks, favorites: [], skips: [song(1).id: 3]).map(\.id), [song(4).id, song(1).id])
    }
    func testFavoritesBlendUsesRequestedRatioAndFallsBackToAvailableSongs() {
        let tracks = (0..<20).map { song($0) }, favorites = Set((0..<10).map { song($0).id })
        let half = MusicRadioPlan.blend(tracks, favorites: favorites, familiar: 0.5)
        XCTAssertEqual(half.count, 12)
        XCTAssertEqual(half.filter { favorites.contains($0.id) }.count, 6)
        XCTAssertEqual(MusicRadioPlan.blend(Array(tracks.prefix(3)), favorites: favorites, familiar: 0).count, 3)
        XCTAssertEqual(MusicRadioPlan.blend(tracks, favorites: favorites, familiar: .nan).count, 12)
    }
    func testRevisionPreservesCurrentSongAndHistoryAndRemovesDuplicates() {
        let tracks = (0..<5).map { song($0) }
        XCTAssertEqual(MusicRadioPlan.replacingUpcoming(queue: tracks, index: 1, with: [tracks[0], tracks[1], tracks[4], tracks[4]]), [tracks[0], tracks[1], tracks[4]])
        XCTAssertEqual(MusicRadioPlan.replacingUpcoming(queue: tracks, index: 99, with: []), tracks)
    }
    @MainActor func testOfflineMixNeverCallsSearchOrRadioAndChecksActualFiles() async throws {
        var draft = MusicRadioDraft(); draft.offline = true; draft.seed = song(3)
        let local = song(1)
        let result = try await MusicRadioDiscovery.collect(draft: draft, query: "house", stored: [local, song(2), local], isDownloaded: { $0 == local },
            search: { _ in XCTFail("Offline search leaked to the network"); return [] },
            radio: { _ in XCTFail("Offline seed radio leaked to the network"); return [] })
        XCTAssertEqual(result.tracks, [local])
        XCTAssertTrue(result.notices.isEmpty)
    }
    @MainActor func testNetworkFailureFallsBackOnlyToDownloadsWithoutTryingSeedRadio() async throws {
        var draft = MusicRadioDraft(); draft.seed = song(3)
        let local = song(1)
        let result = try await MusicRadioDiscovery.collect(draft: draft, query: "house", stored: [local, song(2)], isDownloaded: { $0 == local },
            search: { _ in throw URLError(.notConnectedToInternet) },
            radio: { _ in XCTFail("No more network calls after failed search"); return [] })
        XCTAssertEqual(result.tracks, [local]); XCTAssertEqual(result.notices.count, 1)
    }
    @MainActor func testOnlineDiscoveryUsesSeedRadioAndKeepsSearchWhenRadioFails() async throws {
        var draft = MusicRadioDraft(); draft.seed = song(1)
        let result = try await MusicRadioDiscovery.collect(draft: draft, query: "deep house", stored: [], isDownloaded: { _ in false },
            search: { query in XCTAssertEqual(query, "deep house"); return [self.song(2)] },
            radio: { id in XCTAssertEqual(id, self.song(1).id); throw URLError(.badServerResponse) })
        XCTAssertEqual(result.tracks.map(\.id), [song(1).id, song(2).id]); XCTAssertEqual(result.notices.count, 1)
    }
    func testDraftSurvivesReopeningIncludingChangesAndChosenLocalModel() throws {
        var draft = MusicRadioDraft(); draft.modelID = "local-test"; draft.offline = true; draft.familiar = 0.8
        draft.tracks = [song(2), song(1)]; draft.revision = "Mere energi"; draft.seed = song(3)
        let restored = try JSONDecoder().decode(MusicRadioDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(restored.tracks, draft.tracks); XCTAssertEqual(restored.modelID, "local-test")
        XCTAssertTrue(restored.offline); XCTAssertEqual(restored.revision, "Mere energi"); XCTAssertEqual(restored.seed, draft.seed)
    }
}
