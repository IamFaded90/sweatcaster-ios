import Foundation

/// A destination is read from the approved account, never invented by the model.
public struct AgentDestination: Codable, Equatable, Sendable {
    public let calendarID: String, sourceID: String, calendarName: String, sourceName: String
    public init(calendarID: String, sourceID: String, calendarName: String, sourceName: String) {
        self.calendarID=calendarID; self.sourceID=sourceID; self.calendarName=calendarName; self.sourceName=sourceName
    }
    public struct Snapshot: Codable, Sendable {
        public let summary: String
        public let destinations: [AgentDestination]
        public init(summary: String, destinations: [AgentDestination]) { self.summary=summary; self.destinations=destinations }
    }
    public static func validated(_ fields: [String:String], task: AgentRecord, readTool: String) throws -> Self {
        guard let calendarID=fields["calendarID"],let sourceID=fields["sourceID"],let calendarName=fields["calendarName"],let sourceName=fields["sourceName"] else {
            throw PhoneAgentError.invalid("Læs \(readTool) først og kopiér calendarID, sourceID, calendarName og sourceName fra den valgte destination.")
        }
        let wanted=Self(calendarID:calendarID,sourceID:sourceID,calendarName:calendarName,sourceName:sourceName)
        guard task.currentReceipts.contains(where: { receipt in
            receipt.tool == readTool && receipt.verified && !task.deletedResults.contains(receipt.id) &&
            (try? JSONDecoder().decode(Snapshot.self,from:Data(receipt.output.utf8)))?.destinations.contains(wanted) == true
        }) else { throw PhoneAgentError.invalid("Destination og konto matcher ikke en kontrolleret læsning i denne opgave. Læs dem igen før godkendelse.") }
        return wanted
    }
}
