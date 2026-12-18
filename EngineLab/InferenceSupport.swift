// Shared inference adapters extracted from FadedAI. No media or account dependencies.
import Foundation
import PhoneAgentCore
import Darwin
import os

enum PhoneModelError: Error { case invalidBundle, contextLimit, emptyResponse }
enum APIError: Error { case storage }
enum LocalComputeError: Error { case lowMemory }
@MainActor enum LocalCompute {
    nonisolated static var headroom: UInt64 { UInt64(os_proc_available_memory()) }
    static var loading = false
    static func beginModelLoad() { loading = true }
    static func didLoadModel() { loading = false }
    nonisolated static func footprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }
}
enum PhoneModels {
    struct ChatExchange { let prompt: String; let reply: String }
    static func hasDownloadSpace(bytes: Int64) -> Bool {
        guard let values = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let free = values.volumeAvailableCapacityForImportantUsage else { return false }
        return bytes <= free
    }
}
enum GGUFHub {
    struct File { let repository: String; let revision: String; let name: String; let bytes: Int64; let sha256: String }
    // The test app imports user-selected files only. No fixed catalog folders.
    static func catalogFile(in id: UUID) -> File? { nil }
    static let miniCPM = File(repository: "openbmb/MiniCPM5-1B-GGUF",
                              revision: "5385560dd3e232bcc3577fd9442c332cad2facbd",
                              name: "MiniCPM5-1B-Q4_K_M.gguf", bytes: 688_065_920,
                              sha256: "81b64d05a23b17b34c475f42b3e72fbde62d4b92cc34541f7a8031d0752deafa")
}
enum OfflineAgentModels {
    // Non-thinking instruct model: reasoning does not consume the mobile reply budget.
    static let chat = GGUFHub.File(repository: "unsloth/Qwen3-4B-Instruct-2507-GGUF",
        revision: "a06e946bb6b655725eafa393f4a9745d460374c9",
        name: "Qwen3-4B-Instruct-2507-Q4_K_M.gguf", bytes: 2_497_281_120,
        sha256: "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597")

    static func matches(_ model: GGUFPhoneModel) -> Bool {
        model.url.lastPathComponent == chat.name && model.bytes == chat.bytes
    }
}
// Only the app's separate planning request has a typed list of offered tools.
// Never infer that list from free-form instructions, receipts or earlier turns.
enum PhonePlanGrammar {
    private struct Input: Decodable {
        let goal: String
        let photo, save, sharedFile: Bool
        let tools, required: [String]
    }

    static func select(xxs: Bool, task: Bool, structured: Bool, instructions: String?, prompt: String) -> String? {
        guard xxs, task, structured, instructions == AgentWorkPlan.rules,
              prompt.utf8.count <= 24_000 else { return nil }
        // AgentWorkPlan.request emits one JSON line. The agent can append
        // repair hints on later lines, which must never add grammar choices.
        let first = prompt.prefix { $0 != "\n" }
        guard let input = try? JSONDecoder().decode(Input.self, from: Data(first.utf8)),
              (1...96).contains(input.tools.count) else { return nil }
        var names = Set<String>()
        for item in input.tools {
            guard let separator = item.range(of: " · ") else { return nil }
            let name = String(item[..<separator.lowerBound])
            guard (1...64).contains(name.utf8.count),
                  name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }),
                  !["tool_help", "receipt_read"].contains(name), names.insert(name).inserted else { return nil }
        }
        guard names.isSuperset(of: input.required) else { return nil }
        return PhoneObjectFormat.plan(names.sorted())
    }
}
extension PhoneModels.ChatExchange {
    // Adapted from SwiftKilde/LokalKontekst.maal and gentagetUdenVaekst.
    // Count the rendered prompt again after each edit. A byte reduction is
    // not proof of token savings. State lives only for this native decode.
    struct ContextPressure {
        private var previous: Int?
        private var ineffective = 0
        private var attempts = 0

        mutating func tryShorterReply(measured: Int, capacity: Int) -> Bool {
            guard attempts < 3, capacity > 0 else { return false }
            if let previous {
                if measured <= 0 || (previous > 0 && measured >= previous) { ineffective += 1 }
                else { ineffective = 0 }
            }
            guard ineffective < 2 else { return false }
            previous = measured
            attempts += 1
            return true
        }
    }

    /// Only rank the user's side, never a request embedded in model output.
    /// Preserve the immediate antecedent of “ret kun det” and the latest
    /// earlier constraint where possible. Age breaks ties deterministically.
    static func turnToRemove(_ prompts: [String]) -> Int? {
        guard !prompts.isEmpty else { return nil }
        let earlier = prompts.indices.dropLast()
        return earlier.first { index in
            prompts[index].range(of: #"\b(?:kun|uden|aldrig|skal|maks(?:imum)?|mindst|budget|højst|rettelse|i stedet|ændr|behold|ikke|only|must|instead|never|keep|without)\b"#,
                                  options: [.regularExpression, .caseInsensitive]) == nil
        } ?? prompts.startIndex
    }

    /// Keep both the introduction and late corrections when shortening a previous message.
    func excerpt(promptLimit: Int, replyLimit: Int) -> Self {
        func shorten(_ text: String, to limit: Int) -> String {
            let scalars = text.unicodeScalars
            guard scalars.count > limit else { return text }
            let omission = " […] "
            let available = limit - omission.unicodeScalars.count
            guard available >= 2 else { return String(scalars.suffix(max(0, limit))) }
            let tail = (available + 1) / 2
            return String(scalars.prefix(available - tail)) + omission + String(scalars.suffix(tail))
        }
        return .init(prompt: shorten(prompt, to: promptLimit), reply: shorten(reply, to: replyLimit))
    }

    /// One earlier, clearly related user constraint can displace the oldest
    /// of six recent replies. Never mine assistant prose for user instructions.
    /// Only on-device chat supplies more than six owner-filtered exchanges.
    static func candidates(_ exchanges: [Self], for message: String) -> [Self] {
        var recent = Array(exchanges.suffix(6))
        guard exchanges.count > 6 else { return recent }
        let ignore: Set<String> = ["hvad", "hvilken", "hvordan", "hvorfor", "skal", "eller", "ændre", "samme",
                                   "gerne", "ikke", "uden", "bliver", "mere", "find", "svar", "lige", "dette"]
        func terms(_ text: String) -> Set<String> {
            Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }
                .filter { $0.count >= 4 && $0.contains(where: \.isLetter) }.map(String.init)).subtracting(ignore)
        }
        let subject = terms(message)
        guard !subject.isEmpty else { return recent }
        // Keep the latest matching constraint, including a newer correction.
        // An older rule does not override a newer one already inside the window.
        for (index, turn) in exchanges.suffix(20).reversed().enumerated() {
            guard turn.prompt.range(of: #"\b(?:kun|uden|aldrig|skal|maks(?:imum)?|mindst|budget|højst|rettelse|i stedet|ændr|behold|only|must|instead)\b"#,
                                    options: [.regularExpression, .caseInsensitive]) != nil,
                  !terms(turn.prompt).isDisjoint(with: subject) else { continue }
            if index >= 6 { recent[0] = turn }
            break
        }
        return recent
    }

    /// Keep a fair share of context for earlier turns. The native tokenizer
    /// still has final say, as in SwiftKilde/LokalKontekst.indenForGraensen.
    static func recent(_ exchanges: [Self], for message: String) -> [Self] {
        let candidates = Self.candidates(exchanges, for: message)
        var remaining = 3_000 - message.unicodeScalars.count
        let cost = candidates.reduce(0) { $0 + $1.prompt.unicodeScalars.count + $1.reply.unicodeScalars.count + 24 }
        if cost <= remaining { return Array(candidates) }
        var recent: [Self] = []
        for (index, turn) in candidates.reversed().enumerated() {
            let available = remaining - 24
            guard available >= 32 else { break }
            let earlier = candidates.count - index - 1
            let reserve = min(available / 2, earlier * 280)
            let share = available - reserve
            let promptLimit = min(480, turn.prompt.unicodeScalars.count,
                                  max(share / 2, share - turn.reply.unicodeScalars.count))
            let clipped = turn.excerpt(promptLimit: promptLimit, replyLimit: min(960, share - promptLimit))
            recent.append(clipped)
            remaining -= clipped.prompt.unicodeScalars.count + clipped.reply.unicodeScalars.count + 24
        }
        return Array(recent.reversed())
    }

    /// On token overflow shrink a long assistant turn before losing an
    /// entire exchange. The system prompt and current question are never cut.
    static func compactedAnswer(_ answers: [String]) -> (index: Int, text: String)? {
        guard let index = answers.indices.max(by: { answers[$0].utf8.count < answers[$1].utf8.count }) else { return nil }
        let answer = answers[index]
        let count = answer.unicodeScalars.count
        guard count > 180 else { return nil }
        let compact = Self(prompt: "", reply: answer).excerpt(promptLimit: 0, replyLimit: max(90, count / 2))
        return (index, compact.reply)
    }

    static func studioHistory(_ exchanges: [Self], tokenBudget: Int) -> [Self] {
        // The studio estimates one token per three UTF-8 bytes and reserves 16 per message pair.
        func cost(_ turn: Self) -> Int { (turn.prompt.utf8.count + 2) / 3 + (turn.reply.utf8.count + 2) / 3 + 16 }
        var remaining = tokenBudget
        var recent: [Self] = []
        for turn in exchanges.suffix(8).reversed() {
            guard remaining >= 18 else { break }
            var candidate = turn
            var scalarLimit = min(1_440, (remaining - 16) * 3)
            while cost(candidate) > remaining {
                let promptLimit = min(turn.prompt.unicodeScalars.count, scalarLimit / 2)
                candidate = turn.excerpt(promptLimit: promptLimit, replyLimit: scalarLimit - promptLimit)
                scalarLimit /= 2
            }
            guard !candidate.prompt.isEmpty, !candidate.reply.isEmpty else { break }
            recent.append(candidate)
            remaining -= cost(candidate)
        }
        return Array(recent.reversed())
    }
}
