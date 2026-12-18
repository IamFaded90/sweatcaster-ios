import Foundation
import PhoneAgentCore

struct LabBotPermissions: Codable, Equatable {
    var web = true
    var services = true
    var cloud = true
    var handoff = true
    var reminders = true
    var suggestTools: Bool?
}

// Adapted from Kilde/SwiftKilde/Agent18.swift and the managed SKILL.md format.
// Only declarative guidance is imported. Commands, dependencies and tool grants
// from the front matter are never installed or interpreted.
extension LabSkill {
    static func parse(_ data:Data) throws -> LabSkill {
        let invalid = PhoneAgentError.invalid("Vælg en SKILL.md i UTF-8 med name, description og instruktioner. Maks. 12.000 tegn i selve metoden.")
        guard data.count <= 65536, let raw = String(data:data,encoding:.utf8), !raw.contains("\0") else { throw invalid }
        let lines = raw.trimmingCharacters(in:CharacterSet(charactersIn:"\u{feff}"))
            .replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
        guard lines.first == "---", let end = lines.indices.dropFirst().first(where:{lines[$0] == "---"}), end <= 80 else { throw invalid }
        var fields = [String:String]()
        var previous = ""
        for line in lines[1..<end] {
            if line.hasPrefix(" ") && previous == "description" {
                fields[previous,default:""] += " " + line.trimmingCharacters(in:.whitespaces)
                continue
            }
            previous = ""
            guard let sep = line.firstIndex(of:":") else { continue }
            let key = String(line[..<sep])
            guard key == "name" || key == "description" else { continue }
            guard fields[key] == nil else { throw invalid }
            var value = line[line.index(after:sep)...].trimmingCharacters(in:.whitespaces)
            if ["|",">","|-",">-"].contains(value) { value = "" }
            if value.first == "\"", let plain = try? JSONDecoder().decode(String.self,from:Data(value.utf8)) { value = plain }
            else if value.first == "'", value.last == "'", value.count >= 2 { value = String(value.dropFirst().dropLast()) }
            fields[key] = value
            previous = key
        }
        let name = fields["name"]?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let summary = fields["description"]?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let body = lines.dropFirst(end+1).joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...50).contains(name.count), !name.contains(where:\.isNewline), (1...500).contains(summary.utf16.count),
              (1...12000).contains(body.utf16.count), !containsSecret(name+"\n"+summary+"\n"+body) else { throw invalid }
        return LabSkill(name:name,instructions:body,enabled:false,summary:summary)
    }
    static func containsSecret(_ text:String) -> Bool {
        text.range(of:#"(?i)(?:\b(?:sk-|gh[pousr]_|github_pat_|nvapi-)[\w.-]{8,}|(?:api[_ -]?key|authorization|access_token|password|client_secret)\s*[:=]\s*\S+|\bbearer\s+\S+|-----BEGIN [A-Z ]*PRIVATE KEY)"#,options:.regularExpression) != nil
    }
    var markdown:String {
        func quoted(_ value:String) -> String { String(decoding:(try? JSONEncoder().encode(value)) ?? Data(),as:UTF8.self) }
        return "---\nname: \(quoted(name))\ndescription: \(quoted(summary?.isEmpty == false ? summary! : name))\n---\n\n\(instructions)\n"
    }
    func relevance(_ goal:String) -> Int {
        func terms(_ s:String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 2 }.map(String.init))
        }
        let query = terms(goal)
        return query.intersection(terms(name)).count * 3 + query.intersection(terms(summary ?? "")).count * 2 +
            query.intersection(terms(String(instructions.prefix(360)))).count
    }
    // Preserve the revision warning from Agent18, including non-ASCII text.
    func substantialLoss(after:String) -> Bool {
        func lost(_ before:Int, _ after:Int, _ allowance:Int) -> Bool { before - after > max(before / 4, allowance) }
        func letters(_ text:String) -> Int {
            text.unicodeScalars.filter { !$0.isASCII && CharacterSet.letters.contains($0) }.count
        }
        return lost(instructions.utf16.count,after.utf16.count,200) || lost(letters(instructions),letters(after),10)
    }
    // Never persist model output, arguments, URLs or an account identifier in a learned method.
    static func learned(from task:AgentRecord) -> LabSkill? {
        guard task.state == .completed, !task.receipts.isEmpty,
              task.receipts.allSatisfy(\.verified), task.pending == nil, !task.answer.isEmpty else { return nil }
        let steps = [
            "source_read": "Læs det valgte bilag og angiv, hvis oplysninger mangler.",
            "calculator": "Regn på kildens tal og kontrollér enhederne.",
            "mail_find": "Bed om adgang til de relevante mails og afgræns opslaget.",
            "mail_read": "Læs den valgte tråd og skeln mellem aftaler og åbne spørgsmål.",
            "web_search": "Søg efter aktuelle kilder.",
            "web_read": "Læs kilden og kontrollér dato og indhold.",
            "mcp_read": "Kontrollér forbindelsen og brug kun det godkendte opslag.",
            "document_create": "Vis resultatet, få godkendelse og kontrollér den gemte fil."
        ]
        var unique = Set<String>()
        let lines = task.receipts.compactMap { r -> String? in
            guard unique.insert(r.tool).inserted else { return nil }
            if r.tool.hasPrefix("catalog_read") || r.tool.hasPrefix("mcp_read") || r.tool == "service_read" {
                return steps["mcp_read"]
            }
            return steps[r.tool]
        }
        guard !lines.isEmpty else { return nil }
        var seen = Set<String>()
        return LabSkill(name:"Metode fra opgave",instructions:lines.filter { seen.insert($0).inserted }.joined(separator:"\n"),enabled:false)
    }
}

struct LabHandoff: Codable, Equatable {
    let source: UUID
    let excerpt: String
    let question: String
}

extension LabDirectory {
    // SelectedWork.unsentHandoff, restricted to an explicitly reviewed single excerpt.
    mutating func handoff(_ task:AgentRecord,to recipient:UUID,excerpt:String,question:String) throws {
        let excerpt = excerpt.trimmingCharacters(in:.whitespacesAndNewlines)
        let question = question.trimmingCharacters(in:.whitespacesAndNewlines)
        guard task.owner == active, task.state == .completed, current.access.handoff,
              (task.conversationID ?? Self.originalThread) == current.selected,
              recipient != active, (1...4000).contains(excerpt.count), (1...500).contains(question.count),
              task.answer.contains(excerpt), !LabSkill.containsSecret(excerpt+"\n"+question) else {
            throw PhoneAgentError.invalid("Vælg ét sammenhængende uddrag fra svaret (maks. 4.000 tegn) og et spørgsmål uden nøgler.")
        }
        let packet = LabHandoff(source:task.id,excerpt:excerpt,question:question)
        try editBot(recipient) { bot in
            guard bot.access.handoff else { throw PhoneAgentError.invalid("Modtageren tillader ikke overdragelse.") }
            if let thread = bot.threads.first(where:{ $0.handoff == packet }) {
                bot.selected = thread.id
                return
            }
            var thread = LabThread(title:"Til gennemgang · "+String(question.prefix(56)))
            thread.handoff = packet
            bot.threads.insert(thread,at:0)
            bot.selected = thread.id
        }
        try select(recipient)
    }

    mutating func claim(_ plan:LabPlan,now:Date,model:String,calendar:Calendar = .current) throws {
        guard current.access.reminders, plan.localModel == model, plan.due(at:now,calendar:calendar),
              let index = current.plans?.firstIndex(of:plan), !plan.prompt.isEmpty else { throw PhoneAgentError.missing }
        let owner = active
        addThread()
        try editBot(owner) { bot in
            bot.plans?[index].lastRun = now
            bot.plans?[index].lastThread = bot.selected
            bot.threads[0].model = model
            bot.threads[0].title = "Plan · " + String(plan.prompt.prefix(60))
            // A crash between claiming and starting leaves a recoverable draft.
            bot.threads[0].queue = [LabQueued(text:plan.prompt)]
        }
    }
}

extension LabPlan {
    func due(at now:Date,calendar:Calendar = .current) -> Bool {
        guard localModel != nil, date <= now else { return false }
        if !daily { return lastRun == nil }
        guard let today = calendar.date(bySettingHour:calendar.component(.hour,from:date),
            minute:calendar.component(.minute,from:date),second:0,of:now) else { return false }
        return now >= today && (lastRun ?? .distantPast) < today
    }
}
