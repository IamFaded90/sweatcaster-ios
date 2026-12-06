import XCTest
@testable import SweatCaster

final class PhoneVideoModelStorageTests: XCTestCase {
    private var root: URL!
    private var locations: PhoneVideoModelStorage.Locations!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("video-model-test-" + UUID().uuidString)
        locations = .init(containers: [root], wan: [root.appendingPathComponent("Models")],
                          fastWan: root.appendingPathComponent("Models/FastWan13B"),
                          reference: root.appendingPathComponent("Models/WanReferenceVideo"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        if let root { try FileManager.default.removeItem(at: root) }
    }
    private func write(_ name: String, in folder: URL, bytes: Int = 16) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: folder.appendingPathComponent(name))
    }
    private func exists(_ name: String, in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
    }

    func testWanDeletionPreservesVideosImagesAndFastWanAndCanBeRepeated() throws {
        for name in PhoneVideoModelStorage.wanFiles { try write(name, in: locations.wan[0]) }
        try write("flux_2_klein_4b_q8p.ckpt", in: locations.wan[0])
        try write("fastwan-vsa-Q8_0.gguf", in: locations.fastWan)
        let videos = root.appendingPathComponent("GeneratedVideos")
        try write("my-video.mp4", in: videos)
        let removed = try PhoneVideoModelStorage.remove(.wan, at: locations)
        XCTAssertEqual(removed.bytes, 48)
        XCTAssertTrue(try PhoneVideoModelStorage.inventory(.wan, at: locations).removable.isEmpty)
        XCTAssertTrue(exists("my-video.mp4", in: videos))
        XCTAssertTrue(exists("flux_2_klein_4b_q8p.ckpt", in: locations.wan[0]))
        XCTAssertTrue(exists("fastwan-vsa-Q8_0.gguf", in: locations.fastWan))
        XCTAssertTrue(try PhoneVideoModelStorage.remove(.wan, at: locations).removable.isEmpty)
        // A later download becomes deletable again without a stale prepared flag.
        try write(PhoneVideoModelStorage.wanModel, in: locations.wan[0])
        XCTAssertEqual(try PhoneVideoModelStorage.inventory(.wan, at: locations).removable.count, 1)
    }

    func testOtherWanCheckpointInAnotherRootKeepsSharedDependencies() throws {
        locations = .init(containers: [root], wan: [locations.wan[0], root.appendingPathComponent("Imported")],
                          fastWan: locations.fastWan, reference: locations.reference)
        for folder in locations.wan {
            for name in PhoneVideoModelStorage.wanFiles { try write(name, in: folder) }
        }
        try write("wan_v2.2_other.ckpt", in: locations.wan[1])
        let removed = try PhoneVideoModelStorage.remove(.wan, at: locations)
        XCTAssertEqual(removed.removable.count, 2)
        XCTAssertEqual(removed.retained.count, 4)
        for folder in locations.wan {
            XCTAssertFalse(exists(PhoneVideoModelStorage.wanModel, in: folder))
            XCTAssertTrue(exists("umt5_xxl_encoder_q8p.ckpt", in: folder))
        }
    }

    func testExplicitSharedImageAssetIsPreserved() throws {
        locations.protectedWanFiles = ["umt5_xxl_encoder_q8p.ckpt"]
        for name in PhoneVideoModelStorage.wanFiles { try write(name, in: locations.wan[0]) }
        let removed = try PhoneVideoModelStorage.remove(.wan, at: locations)
        XCTAssertEqual(removed.retained.count, 1)
        XCTAssertTrue(exists("umt5_xxl_encoder_q8p.ckpt", in: locations.wan[0]))
    }

    func testFastWanDeletionIncludesPartialDownloadsReceiptsAndZeroByteFiles() throws {
        let names = PhoneVideoModelStorage.fastWanFiles + PhoneVideoModelStorage.fastWanShared
        for name in names {
            try write(name, in: locations.fastWan)
            try write(name + ".pending", in: locations.fastWan, bytes: 0)
            try write(name + ".resume", in: locations.fastWan)
        }
        try write("keep-me.mp4", in: locations.fastWan)
        try write(PhoneVideoModelStorage.wanModel, in: locations.wan[0])
        let removed = try PhoneVideoModelStorage.remove(.fastWan, at: locations)
        XCTAssertEqual(removed.removable.count, 15)
        XCTAssertTrue(try PhoneVideoModelStorage.inventory(.fastWan, at: locations).removable.isEmpty)
        XCTAssertTrue(exists("keep-me.mp4", in: locations.fastWan))
        XCTAssertTrue(exists(PhoneVideoModelStorage.wanModel, in: locations.wan[0]))
    }

    func testReferenceProbeSharingIsRecheckedBeforeDeletion() throws {
        for name in PhoneVideoModelStorage.fastWanFiles + PhoneVideoModelStorage.fastWanShared {
            try write(name, in: locations.fastWan)
        }
        XCTAssertEqual(try PhoneVideoModelStorage.inventory(.fastWan, at: locations).removable.count, 5)
        // Even a partly imported reference model claims its encoder and VAE.
        try write(PhoneVideoModelStorage.referenceModel, in: locations.reference, bytes: 1)
        let removed = try PhoneVideoModelStorage.remove(.fastWan, at: locations)
        XCTAssertEqual(removed.removable.count, 3)
        XCTAssertEqual(removed.retained.count, 2)
        XCTAssertTrue(exists(PhoneVideoModelStorage.referenceModel, in: locations.reference))
        for name in PhoneVideoModelStorage.fastWanShared { XCTAssertTrue(exists(name, in: locations.fastWan)) }
    }

    func testSymlinkRefusesWholeRemovalBeforeAnyFileIsDeleted() throws {
        try write(PhoneVideoModelStorage.wanModel, in: locations.wan[0])
        try write("outside.bin", in: root)
        try FileManager.default.createSymbolicLink(at: locations.wan[0].appendingPathComponent("umt5_xxl_encoder_q8p.ckpt"),
                                                  withDestinationURL: root.appendingPathComponent("outside.bin"))
        XCTAssertThrowsError(try PhoneVideoModelStorage.remove(.wan, at: locations))
        XCTAssertTrue(exists(PhoneVideoModelStorage.wanModel, in: locations.wan[0]))
        XCTAssertTrue(exists("outside.bin", in: root))
    }

    func testDeletingReferenceRetainsSharedFilesUntilFastWanIsAlsoRemoved() throws {
        try write(PhoneVideoModelStorage.referenceModel, in: locations.reference)
        for name in PhoneVideoModelStorage.fastWanShared { try write(name, in: locations.fastWan) }
        try write("fastwan-original.safetensors.pending", in: locations.fastWan)
        let removed = try PhoneVideoModelStorage.removeReference(at: locations)
        XCTAssertEqual(removed.removable.count, 1)
        XCTAssertEqual(removed.retained.count, 2)
        XCTAssertFalse(exists(PhoneVideoModelStorage.referenceModel, in: locations.reference))
        XCTAssertEqual(try PhoneVideoModelStorage.remove(.fastWan, at: locations).removable.count, 3)
    }

    func testDeletingReferenceWithoutFastWanReleasesUnusedSharedAssets() throws {
        try write(PhoneVideoModelStorage.referenceModel, in: locations.reference)
        for name in PhoneVideoModelStorage.fastWanShared { try write(name, in: locations.fastWan) }
        let removed = try PhoneVideoModelStorage.removeReference(at: locations)
        XCTAssertEqual(removed.removable.count, 3)
        XCTAssertTrue(removed.retained.isEmpty)
    }

    func testUnapprovedRootAndSymbolicLinkDirectoryAreRejected() throws {
        let unsafe = PhoneVideoModelStorage.Locations(containers: [root.appendingPathComponent("Other")],
            wan: locations.wan, fastWan: locations.fastWan, reference: locations.reference)
        XCTAssertThrowsError(try PhoneVideoModelStorage.remove(.wan, at: unsafe))
        let actual = root.appendingPathComponent("Actual")
        try write(PhoneVideoModelStorage.wanModel, in: actual)
        try FileManager.default.createSymbolicLink(at: locations.wan[0], withDestinationURL: actual)
        XCTAssertThrowsError(try PhoneVideoModelStorage.remove(.wan, at: locations))
        XCTAssertTrue(exists(PhoneVideoModelStorage.wanModel, in: actual))
    }

    @MainActor func testEveryStudioAndProbeMustFinishBeforeModelRemoval() async {
        let video = UUID(), probe = UUID()
        defer { PhoneVideoModelActivity.finish(video); PhoneVideoModelActivity.finish(probe) }
        PhoneVideoModelActivity.begin(video)
        PhoneVideoModelActivity.begin(probe)
        XCTAssertFalse(PhoneVideoModelActivity.canRemove(computeBusy: false, imageDownloadBusy: false))
        PhoneVideoModelActivity.finish(video)
        XCTAssertFalse(PhoneVideoModelActivity.canRemove(computeBusy: false, imageDownloadBusy: false))
        PhoneVideoModelActivity.finish(probe)
        XCTAssertFalse(PhoneVideoModelActivity.canRemove(computeBusy: true, imageDownloadBusy: false))
        XCTAssertFalse(PhoneVideoModelActivity.canRemove(computeBusy: false, imageDownloadBusy: true))
        XCTAssertTrue(PhoneVideoModelActivity.canRemove(computeBusy: false, imageDownloadBusy: false))
    }
}
