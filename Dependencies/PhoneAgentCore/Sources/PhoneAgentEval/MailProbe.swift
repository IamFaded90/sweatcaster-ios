import Foundation
import PhoneAgentCore

/// A synthetic, read-only account. The same account/receipt check used by the
/// iPhone gates message reads. No account credentials or network transport.
struct MailProbe: Decodable {
    struct Message: Decodable {
        let id: String
        let threadID: String
        let subject: String
        let sender: String
        let date: String
        let body: String
    }

    let accountID: String
    let messages: [Message]
    let specs: [AgentToolSpec] = [
        .init("mail_find", "Find mails i den tilsluttede Gmail via telefonens internet. input: søgeord."),
        .init("mail_read", "Læs én mail med dens id, eller læs en hel mailtråd med thread:<id> fra mail_find. Læs separat vedhæftede filer via source_read.", inputSources: ["mail_find"])
    ]

    enum CodingKeys: String, CodingKey { case accountID, messages }

    func call(_ call: AgentCall, task: AgentRecord) throws -> AgentReceipt? {
        switch call.tool {
        case "mail_find":
            if let bound = try AgentMailEvidence.boundAccount(in: task), bound != accountID {
                throw PhoneAgentError.missing
            }
            let terms = call.input.lowercased().components(separatedBy: .alphanumerics.inverted).filter { $0.count > 2 }
            let found = messages.filter { message in
                let haystack = (message.subject + " " + message.sender + " " + message.body).lowercased()
                return terms.contains { haystack.contains($0) }
            }.prefix(8)
            let summary = found.map { "id=\($0.id) thread:\($0.threadID)\n\($0.sender) · \($0.subject) · \($0.date)" }.joined(separator: "\n\n")
            guard Set(found.map(\.id)).count == found.count else {
                throw PhoneAgentError.invalid("Flere søgeresultater har samme mail-ID. Gentag søgningen.")
            }
            var result = AgentMailEvidence(accountID: accountID, messageIDs: found.map(\.id),
                                           summary: found.isEmpty ? "Ingen mails matcher." : summary,
                                           threadIDs: Array(Set(found.map(\.threadID))).sorted(),
                                           messageThreads: Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0.threadID) }))
            result.confirmPair(in: task, headers: found.map { ($0.id, $0.sender, $0.subject) })
            return .init(call: call, output: String(decoding: try JSONEncoder().encode(result), as: UTF8.self), verified: true, changesData: false)
        case "mail_read":
            let key = try AgentMailEvidence.selection(for: call.input, task: task)
            guard try AgentMailEvidence.account(for: key, task: task) == accountID else { throw PhoneAgentError.missing }
            let selected: [Message]
            if key.hasPrefix("thread:") {
                selected = messages.filter { $0.threadID == String(key.dropFirst(7)) }
            } else {
                selected = messages.filter { $0.id == key }
            }
            guard !selected.isEmpty else { throw PhoneAgentError.missing }
            let prefix = key.hasPrefix("thread:") ? "Mailtråd " + String(key.dropFirst(7)) + "\n" : ""
            let body = prefix + selected.map { "Mail " + $0.id + " · " + $0.sender + " · " + $0.date + "\n" + $0.body }.joined(separator: "\n\n")
            var receipt = AgentReceipt(call: call, output: body, verified: true, changesData: false)
            if key.hasPrefix("thread:") { receipt.completeMailThreadID = String(key.dropFirst(7)) }
            return receipt
        default: return nil
        }
    }
}
