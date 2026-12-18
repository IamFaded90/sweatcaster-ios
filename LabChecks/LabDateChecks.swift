import Foundation
@testable import PhoneAgentCore

@main struct LabDateChecks {
    static func main() {
        for source in ["21. juli 2026","21 juli 2026","2026-07-21"] {
            var task = AgentRecord(owner:UUID(),goal:"Gem et svarudkast om det aftalte.",model:"local")
            let call = AgentCall(tool:"mail_read",input:"fixture:thread")
            task.calls = [call]
            task.receipts = [.init(call:call,output:"Vi ses den \(source).",verified:true)]
            for (day,accepted) in [("21. juli 2026",true),("21. juli",true),("21. juli 2027",false),("22. juli",false)] {
                let issue = AgentMessageDraft.deliveryIssue("Vi ses den \(day).",task:task)
                precondition((issue == nil) == accepted, "\(source) -> \(day), \(issue ?? "accepted")")
            }
        }
        print("PASS 12 date checks")
    }
}
