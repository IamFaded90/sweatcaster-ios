import XCTest
@testable import PhoneAgentCore

final class TaskListTests: XCTestCase {
    func testSavings() {
        let header = "| Post | Før | Efter |\n"
        XCTAssertNil(AgentTaskList.checkedTable(header + "| A | 50 | 300 |", requireSavings:true))
        let rows = "| A | 1.200 | 900 |\n| B | 400 | 200 |\n| Samlet pris | 900 | 50 |"
        XCTAssertTrue(AgentTaskList.checkedTable(header + rows, requireSavings:true)?.contains("Besparelse: 500 kr.") == true)
    }

    func testListDelivery() {
        let prompt = """
        * »Planlæg en weekendtur til København for 3.000 kr.«
        * »Gør den billigere.«
        * »Lav en pakkeliste til turen.«
        * »Saml det hele i et dokument.«
        """
        XCTAssertEqual(AgentTaskList.steps(prompt).count, 4)
        XCTAssertTrue(AgentIntent.needsSavedArtifact(prompt))
        XCTAssertTrue(AgentIntent.needsSavedArtifact("1. Vælg tre bøger\n2. Sammenlign dem\n3. Gem som fil"))
        XCTAssertFalse(AgentIntent.needsSavedArtifact("Oversæt følgende:\n" + prompt))
        XCTAssertFalse(AgentIntent.needsSavedArtifact(prompt + "\n* Gem ikke noget."))
        XCTAssertFalse(AgentIntent.needsSavedArtifact("- Lav en liste\n- Saml ikke listen i et dokument."))
        XCTAssertFalse(AgentIntent.needsSavedArtifact("- Beskriv mulighederne\n- Vælg den bedste"))
    }
}
