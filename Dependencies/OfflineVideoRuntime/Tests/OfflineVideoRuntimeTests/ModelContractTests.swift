import XCTest
@testable import OfflineVideoRuntime

final class ModelContractTests: XCTestCase {
    func testPinnedFilesHaveUniqueNamesAndFullSHA256() {
        XCTAssertEqual(FastWanAssets.files.count, 3)
        XCTAssertEqual(Set(FastWanAssets.files.map(\.name)).count, 3)
        for file in FastWanAssets.files {
            XCTAssertEqual(file.url.scheme, "https")
            XCTAssertEqual(file.url.host, "huggingface.co")
            XCTAssertFalse(file.url.path.contains("/main/"))
            XCTAssertEqual(file.sha256.count, 64)
            XCTAssertTrue(file.sha256.allSatisfy { "0123456789abcdef".contains($0) })
        }
    }
    func testAnEmptyFolderOrForgedReceiptDoesNotBecomeReady() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertFalse(OfflineVideoRuntime.installed(at: root))
        let forged = FastWanAssets.Receipt(source: FastWanAssets.files[0].sha256, hash: String(repeating: "0", count: 64), bytes: 42, version: 1)
        try JSONEncoder().encode(forged).write(to: root.appendingPathComponent("prepared.json"))
        XCTAssertFalse(OfflineVideoRuntime.installed(at: root))
    }
}
