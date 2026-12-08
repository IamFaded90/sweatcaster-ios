import XCTest
@testable import PhoneAgentCore

final class AgentMediaExportProgressTests: XCTestCase {
    func testOnlyReportFiniteExportProgressAndNeverCallItComplete() {
        XCTAssertNil(AgentMediaExportProgress(.nan))
        XCTAssertNil(AgentMediaExportProgress(.infinity))
        XCTAssertEqual(AgentMediaExportProgress(-0.2)?.percent, 0)
        XCTAssertEqual(AgentMediaExportProgress(0.51)?.percent, 51)
        XCTAssertEqual(AgentMediaExportProgress(0.999)?.fraction, 0.99)
        XCTAssertEqual(AgentMediaExportProgress(1)?.percent, 99)
        XCTAssertEqual(AgentMediaExportProgress(4)?.percent, 99)
    }
}
