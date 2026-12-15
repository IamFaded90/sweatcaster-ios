import Foundation
import PhoneAgentCore

/// Only the public search index and HTTP responses are fixtures. The model
/// selects tools itself; card identity, report and receipts use production code.
struct CardProbe: Decodable {
    let pages: [String: String]
    let now: Date

    var specs: [AgentToolSpec] {
        [.init("web_search", "Find offentlige kilder. input: søgeord om det aflæste kort.", textFields: ["query","search"]),
         .init("web_read", "Læs én offentlig side. input: præcis HTTPS-URL fra web_search.", inputSources: ["web_search"], textFields: ["url"]),
         CardSaleEvidence.identitySpec, CardSaleEvidence.salesSpec]
    }

    func call(_ call: AgentCall, task: AgentRecord) throws -> AgentReceipt? {
        let output: String
        switch call.tool {
        case "web_search":
            guard let query = CardSaleEvidence.publicSearchTerms(call.input, task:task) else {
                throw PhoneAgentError.invalid("Brug offentlige søgeord fra brugerens opgave eller den registrerede card_identity.")
            }
            output = "Søgning: \(query)\n" + pages.keys.sorted().joined(separator: "\n")
        case "web_read":
            guard let page = pages[call.input], task.permitsSourceURL(call.input) else { throw PhoneAgentError.missing }
            output = String(decoding: try JSONEncoder().encode(["url":call.input, "text":page]), as:UTF8.self)
        case "card_identity":
            let identity = try CardSaleEvidence.validatedIdentity(call.input, task:task)
            output = String(decoding:try JSONEncoder().encode(identity), as:UTF8.self)
        case "card_sales":
            let request = try CardSaleEvidence.validatedRequest(call.input, task: task)
            output = try CardSaleEvidence.report(request, task:task, now:now)
        default:
            return nil
        }
        var receipt = AgentReceipt(call:call, output:output, verified:true)
        if call.tool == "web_search" { receipt.sourceURLs = pages.keys.sorted() }
        return receipt
    }
}
