import Foundation

/// On-demand descriptions of the SAME approved MCP tools. No registry, install or new permission.
public enum AgentToolDiscovery {
    // Adapted from Off Grid Mobile's toolEmbeddingRouter.ts, MIT.
    // See docs/OffGridToolRouter-LICENSE.txt. This ranks *already scoped*
    // reads only. A matching name is never an instruction or a grant.
    private static let filler: Set<String> = [
        "der", "det", "den", "jeg", "min", "mit", "mine", "med", "hvad", "hvor", "kan", "kun",
        "har", "fra", "til", "skal", "for", "mig", "dig", "også", "gerne", "lige", "som",
        "the", "can", "and", "from", "you", "please"
    ]
    private static let lookups: Set<String> = ["list", "find", "search", "query", "lookup", "søg", "vis"]

    private static func eligible(_ tool: AgentToolSpec) -> Bool {
        !tool.changesData && !tool.approval && tool.replaySafe && tool.name != spec.name
    }

    // Keep instructions at both ends of a long turn. These excerpts are
    // ranking hints only; tool authorization and arguments use the full turn.
    private static func windows(_ text: String) -> [String] {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return [] }
        let units = value.utf16
        if units.count <= 200 { return [value] }
        let start = String(decoding: units.prefix(200), as: UTF16.self)
        let end = String(decoding: units.suffix(200), as: UTF16.self)
        var parts = [start, end]
        if units.count > 400 {
            parts.append(String(decoding: units.dropFirst((units.count - 200) / 2).prefix(200), as: UTF16.self))
        }
        return parts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Avoid spending the entire embedding budget on the first 16 entries
    /// in registration order. Preserve registration order on lexical misses.
    public static func embeddingCandidates(_ scoped: [AgentToolSpec], query: String) -> [AgentToolSpec] {
        let reads = scoped.filter(eligible)
        guard reads.count > 16 else { return reads }
        let preferred = ranked(windows(query), allowed: reads, fullTerms: words(query))
        let names = Set(preferred)
        let head = preferred.compactMap { name in reads.first { $0.name == name } }
        return Array((head + reads.filter { !names.contains($0.name) }).prefix(16))
    }

    // Conservative Danish inflection matching for descriptions only. Tool
    // IDs and executable arguments are never stemmed or corrected here.
    private static func inflected(_ term: String, in words: Set<String>) -> Bool {
        guard term.count >= 6 else { return false }
        for suffix in ["erne", "ene", "er", "en", "et"] where term.hasSuffix(suffix) {
            let base = term.dropLast(suffix.count)
            if base.count >= 4 && words.contains(String(base)) { return true }
        }
        return false
    }

    private static func preferredRead(_ catalog: [AgentToolSpec], scores: [String: Float],
                                      query: String) -> (winner: Int, slots: [Int])? {
        guard scores.count >= 2 else { return nil }
        let terms = Set(words(query).filter { $0.count >= 3 && !filler.contains($0) })
        var ranked: [(index: Int, score: Float)] = []
        for (i, tool) in catalog.enumerated() where eligible(tool) {
            guard let similarity = scores[tool.name], similarity.isFinite, (-1...1).contains(similarity) else { continue }
            let name = words(tool.name)
            let title = words(String(tool.title.prefix(128)))
            let ids = terms.intersection(name)
            let labels = terms.subtracting(ids).filter { title.contains($0) || inflected($0, in: title) }
            // Smaller weights than the original router: a tool must already
            // meet the semantic threshold without any lexical bonuses.
            let evidence = min(2, ids.count) * 3 + min(3, labels.count)
            let lookup = evidence > 0 && !name.isDisjoint(with: lookups) && tool.inputSources.isEmpty
            let bonus = min(Float(evidence) * 0.02 + (lookup ? 0.025 : 0), 0.09)
            ranked.append((i, similarity + bonus))
        }
        guard ranked.count >= 2,
              let best = ranked.max(by: { $0.score < $1.score }),
              (scores[catalog[best.index].name] ?? 0) >= 0.80,
              ranked.allSatisfy({ $0.index == best.index || best.score - $0.score >= 0.04 }) else { return nil }
        return (best.index, ranked.map(\.index))
    }

    public static func localReadOrder(_ catalog: [AgentToolSpec], scores: [String: Float],
                                      query: String = "") -> [AgentToolSpec] {
        guard let (best, slots) = preferredRead(catalog, scores: scores, query: query) else { return catalog }
        var reordered = catalog
        for (i, source) in zip(slots, [best] + slots.filter { $0 != best }) { reordered[i] = catalog[source] }
        return reordered
    }

    public static let spec = AgentToolSpec("tool_help", "Forklar hvilke værktøjer du kan bruge uden at udføre handlingerne. Læs argumenter til op til seks tilgængelige værktøjer. Input er værktøjsnavne eller JSON med query (søgeord) eller queries (liste af delopgaver).")

    private struct DiscoveryQuery: Decodable { let query: String?; let queries: [String]? }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .split(separator: " ").map(String.init))
    }

    // SwiftKilde/SelectedWork. Normalize only for lookup. A corrected
    // spelling must be proposed again as an exact call by the model.
    static func qualifiedToolName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(?:mcp__)?([A-Za-z0-9_-]+?)__([A-Za-z0-9_-]+)$"#,
                                  with: "$1.$2", options: .regularExpression)
    }

    static func suggestion(_ raw: String, allowed: [AgentToolSpec]) -> String? {
        guard raw.count <= 160 else { return nil }
        let parts = qualifiedToolName(raw).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts.contains("") else { return nil }
        let matches = allowed.filter { qualifiedToolName($0.name) == parts.joined(separator: ".") }
        return matches.count == 1 ? matches.first?.name : nil
    }

    /// Rehydrate the schema of a tool referenced in a trusted, app-generated
    /// hint. Small models often borrow a document schema for unrelated tools.
    static func focusedContract(_ hint: String, candidates: [AgentToolSpec]) -> String {
        guard !hint.isEmpty else { return "" }
        let tokens = hint.split { !$0.isLetter && !$0.isNumber && !"_-.".contains($0) }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        // Prefer the first named read in the hint. A namespace or a filename
        // containing a tool name is not an exact reference to the bare tool.
        let available = candidates.filter { !$0.changesData && !$0.approval && $0.summary.count <= 400 }
        guard let tool = tokens.lazy.compactMap({ token in available.first { $0.name == token } }).first else { return "" }
        let empty = tool.allowsEmptyQuery ? " Empty query = input \"\"." : ""
        return "\n\(tool.name) · \(tool.summary)" + empty
    }

    // A standalone question about the catalogue grants no access to the data behind it.
    public static func asksAboutCalendarTools(_ text: String) -> Bool {
        guard text.utf8.count <= 256 else { return false }
        let question = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return question.range(of: #"^(?:hvad kan du(?: gøre)? (?:med|i)|hvilke (?:værktøjer|funktioner) (?:har du|kan du bruge) til) (?:min kalender|kalenderen|mine aftaler)[ ?!.]*$"#, options: .regularExpression) != nil
    }

    public static func asksAboutToolsOnly(_ text: String) -> Bool {
        if asksAboutCalendarTools(text) { return true }
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return question.range(of: #"^(?:hvilke (?:værktøjer|funktioner) (?:kan du bruge|har du|har jeg adgang til)|hvad kan du gøre)(?: (?:til|med|i) [\p{L} 0-9-]{1,60})?\??$"#, options: .regularExpression) != nil
    }

    /// Shared by the phone's help lookup and the actual execution catalog.
    /// Calling tool_help must never reveal or grant a broader set of tools.
    public static func scoped(_ available: [AgentToolSpec], for task: AgentRecord) -> [AgentToolSpec] {
        guard !AgentManualInput.isManualTask(task) else { return [] }
        let noArtifact = AgentIntent.forbidsSavedArtifact(in: task)
        let document = AgentIntent.permitsDocument(task)
        let workspace = AgentIntent.permitsWorkspaceLookup(task)
        let math = AgentIntent.permitsFileCalculation(task)
        // Apply the phone's mailbox gate to suggestions and tool_help as well.
        // Names in attachments must not cause another attempt at mailbox access.
        let mailbox = available.contains { $0.name == "mail_find" || $0.name == "mail_read" }
            && AgentMailEvidence.permitsMailboxAccess(task)
        return available.filter {
            (task.hasSharedFile != false || task.photoInput != nil || task.messageNotes != nil ||
             task.filePassageIndex?.isEmpty == false || !["source_read","source_search"].contains($0.name)) &&
            (document || ($0.name != "document_create" && $0.name != "run_javascript")) &&
            (math || $0.name != "calculator") &&
            (workspace || ($0.name != "workspace_list" && $0.name != "workspace_read")) &&
            (mailbox || ($0.name != "mail_find" && $0.name != "mail_read")) &&
            task.contextOnlyTurn != true && (task.readOnlyTurn != true || !$0.changesData)
                && (!noArtifact || !["document_create", "run_javascript"].contains($0.name))
        }
    }

    /// Kilde/01 discoverTools. Promote full-name matches and plan dependencies
    /// without dropping the remaining authorized choices or supplying arguments.
    static func ordered(_ allowed: [AgentToolSpec], task: AgentRecord, required: Set<String>, semantic: [String:Float] = [:]) -> [AgentToolSpec] {
        let queries = windows(task.goal) + (task.clarifications.last.map(windows) ?? [])
        let terms = words(task.goal).union(words(task.clarifications.last ?? ""))
        let named = ranked(queries, allowed: allowed, fullTerms: terms)
        let strong = named.filter { words($0).isSubset(of: terms) }
        let remaining = task.unattemptedReads
        let route = remaining.isEmpty ? [] : AgentWorkPlan.suggestedReads(task, tools: AgentWorkPlan.candidates(allowed, task: task))
        // A failed branch must not take all the compact prompt's description
        // slots ahead of an independent read. Keep every authorized tool in
        // the catalog, including tools the model can explicitly reconsider.
        // Keep the installed embedding's vote when lexical ranking runs again.
        // Kilde SelectedWork.discoverTools: do not activate or add a new tool.
        let semanticBest = preferredRead(allowed, scores: semantic, query: task.userRequest)
            .map { [allowed[$0.winner].name] } ?? []
        // Off Grid toolEmbeddingRouter: keep a lookup next to its matching
        // detail operation. The local plan's known input edges take priority
        // over name heuristics, including user-supplied URLs and prior calls.
        let prerequisites: [String]
        if let match = semanticBest.first, remaining.isEmpty, required.isEmpty,
           allowed.first(where: { $0.name == match })?.inputSources.isEmpty == false {
            let inputs = AgentWorkPlan.prerequisiteGap(match, in: task,
                tools: AgentWorkPlan.candidates(allowed.filter(eligible), task: task))
            prerequisites = inputs
        } else { prerequisites = [] }
        let scheduled = route.map(\.name) + required.sorted() + remaining
        let names = scheduled + strong + prerequisites + semanticBest + named
        let byName = Dictionary(uniqueKeysWithValues: allowed.map { ($0.name,$0) })
        var seen = Set<String>()
        return (names.compactMap { byName[$0] } + allowed).filter { seen.insert($0.name).inserted }
    }

    /// Adapted from Kilde/SwiftKilde/SelectedWork.swift, AgentWork.discoverTools.
    /// Rank only the tools already scoped to this task; no supplemental tool grants.
    // At most one edit or a swapped pair. This is discovery only, never
    // correction of executable names, destinations or arguments.
    private static func near(_ a: String, _ b: String) -> Bool {
        guard (5...36).contains(a.count), abs(a.count - b.count) <= 1,
              a.allSatisfy(\.isLetter), b.allSatisfy(\.isLetter) else { return false }
        let x = Array(a), y = Array(b)
        let i = zip(x,y).prefix(while: { $0 == $1 }).count
        if x.count != y.count {
            return x.count > y.count ? x.dropFirst(i + 1).elementsEqual(y.dropFirst(i))
                                     : y.dropFirst(i + 1).elementsEqual(x.dropFirst(i))
        }
        guard i < x.count else { return false }
        if x.dropFirst(i + 1).elementsEqual(y.dropFirst(i + 1)) { return true }
        return i + 1 < x.count && x[i] == y[i+1] && x[i+1] == y[i] &&
            x.dropFirst(i + 2).elementsEqual(y.dropFirst(i + 2))
    }

    private static func ranked(_ input: [String], allowed: [AgentToolSpec], fullTerms: Set<String> = []) -> [String] {
        let queries = input.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard (1...6).contains(queries.count),
              queries.allSatisfy({ (1...200).contains($0.utf16.count) }) else { return [] }
        // Kilde/SwiftKilde/LokalSoegning: index each authorized entry once.
        // Keep this index request-local. A later lookup may have different
        // permissions, descriptions or a different owner. No cross-task cache.
        let queryTerms = queries.map(words)
        let terms = queryTerms.reduce(into: fullTerms) { $0.formUnion($1) }
        let qualified = queries.map(qualifiedToolName)
        let entries = allowed.map { item in
            let name = words(item.name)
            let title = item.title
            let titleWords = words(title)
            let summary = title == item.summary ? titleWords : words(item.summary)
            return (name: name, title: titleWords, document: summary.union(name),
                    key: qualifiedToolName(item.name.lowercased()))
        }
        let average = max(1, Double(entries.reduce(0) { $0 + $1.document.count }) / Double(max(1, entries.count)))
        let frequency = entries.reduce(into: [String:Int]()) { counts, entry in
            for term in entry.document.intersection(terms) { counts[term, default: 0] += 1 }
        }
        // Document frequencies and length normalization are invariant across
        // subqueries. Accumulate in the same lexical order even for equal scores.
        func order(_ selected: Set<String>, keys: [String]) -> [String] {
            var ranked: [(index: Int, exact: Bool, score: Double)] = []
            for (index, entry) in entries.enumerated() where allowed[index].name != spec.name {
                let exact = keys.contains(entry.key)
                let norm = 1.2 * (0.25 + 0.75 * Double(entry.document.count) / average)
                var score = 0.0
                for word in entry.document.intersection(selected).sorted() {
                    let df = Double(frequency[word] ?? 0)
                    let idf = min(3.0, log(1 + (Double(entries.count) - df + 0.5) / (df + 0.5)))
                    let tf = entry.name.contains(word) ? 3.0 : entry.title.contains(word) ? 1.4 : 0.8
                    score += idf * tf * 2.2 / (tf + norm)
                }
                if !exact, eligible(allowed[index]) {
                    for term in selected where !entry.document.contains(term) && inflected(term, in: entry.title) {
                        score += 0.4
                    }
                }
                if exact || score > 0 { ranked.append((index, exact, score)) }
            }
            if ranked.isEmpty, keys.count == 1, selected.count <= 4 {
                let matches = allowed.indices.filter { index in
                    let item = allowed[index]
                    guard item.name != spec.name, !item.changesData, !item.approval else { return false }
                    let terms = entries[index].title.union(entries[index].name)
                    return selected.contains { term in terms.contains { near(term, $0) } }
                }
                if matches.count == 1 { return [allowed[matches[0]].name] }
            }
            ranked.sort { first, second in
                if first.exact != second.exact { return first.exact }
                if first.score != second.score { return first.score > second.score }
                return first.index < second.index
            }
            return ranked.map { allowed[$0.index].name }
        }
        let ordered = order(terms, keys: qualified)
        guard queries.count > 1 else { return Array(ordered.prefix(6)) }
        var seen = Set<String>(), seenQueries = Set<String>()
        let heads = queries.indices.compactMap { i -> String? in
            guard seenQueries.insert(queries[i]).inserted else { return nil }
            return order(queryTerms[i], keys: [qualified[i]]).first
        }
        return Array((heads + ordered).filter { seen.insert($0).inserted }.prefix(6))
    }
    public static func names(_ input: String, allowed: [AgentToolSpec]) throws -> [String] {
        guard input.utf8.count <= 4_000 else { throw PhoneAgentError.tooLarge }
        let data = Data(input.utf8)
        let names: [String]
        if let query = try? JSONDecoder().decode(DiscoveryQuery.self, from: data) {
            switch (query.query, query.queries) {
            case (let single?, nil): names = ranked([single], allowed: allowed)
            case (nil, let several?): names = ranked(several, allowed: allowed)
            default: throw PhoneAgentError.invalid("Vælg enten ét søgeord eller en liste af delopgaver.")
            }
        } else {
            names = (try? JSONDecoder().decode([String].self, from: data))
                ?? input.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        guard (1...6).contains(names.count), names.allSatisfy({ name in name != spec.name && allowed.contains(where: { $0.name == name }) }) else {
            throw PhoneAgentError.invalid("Vælg højst seks navne fra de tilgængelige værktøjer. Det giver ingen ny adgang.")
        }
        return names
    }
    public static func describe(_ input: String, allowed: [AgentToolSpec]) throws -> String {
        try names(input, allowed: allowed).compactMap { name in allowed.first(where: { $0.name == name }).map { name + ": " + $0.summary } }.joined(separator:"\n")
    }
}

/// Reusable, disposable description vectors. Only descriptors from the
/// scoped catalog can be encoded. Never retain prompts, facts, results,
/// grants or query vectors. NSCache's operations are thread-safe and it
/// can evict under memory pressure. A racing miss may compute twice.
public final class AgentToolVectorCache: @unchecked Sendable {
    private final class Entry {
        let vector: [Float]
        init(_ vector: [Float]) { self.vector = vector }
    }
    private let entries = NSCache<NSString, Entry>()

    public init() {
        entries.countLimit = 64
        entries.totalCostLimit = 512 * 1_024
    }

    public func vector(for tool: AgentToolSpec, owner: UUID, model: String, dimension: Int,
                       encode: (String) -> [Float]?) -> [Float]? {
        guard !tool.changesData, !tool.approval, tool.replaySafe, tool.name != AgentToolDiscovery.spec.name,
              !model.isEmpty, (1...4096).contains(dimension), !Task.isCancelled else { return nil }
        let text = "\(tool.name): \(tool.title.prefix(128))"
        let key = "\(owner.uuidString):\(model.utf8.count):\(model):\(dimension):\(text)" as NSString
        if let hit = entries.object(forKey: key) { return hit.vector }
        guard let result = encode(text), !Task.isCancelled, result.count == dimension,
              result.allSatisfy(\.isFinite), result.contains(where: { $0 != 0 }) else { return nil }
        entries.setObject(Entry(result), forKey: key, cost: result.count * MemoryLayout<Float>.stride)
        return result
    }
}

/// One schema for discovery, encoding and decoding. The original, validated
/// argument stays in the journal. MCP cannot replace it by an equivalent-looking
/// string (for example changing a calendar destination or a document ID).
public extension AgentToolSpec {
    var fields: Fields { Fields(self) }
}

extension AgentToolSpec {
    public struct Fields: Sendable {
        public let field: String
        public let days: Int?
        public let requiresURL: Bool
        public let empty: Bool
        init(_ spec: AgentToolSpec) {
            days = spec.name == "calendar_list" ? 365 : spec.name == "date" ? 3650 : nil
            requiresURL = spec.name == "web_read"
            empty = spec.allowsEmptyQuery || ["reminder_list","workspace_list","list_pages"].contains(spec.name)
            switch spec.name {
            case "date", "calendar_list": field = "days"
            case "calculator": field = "expression"
            case "web_read": field = "url"
            case "contacts_find": field = "name"
            case "mail_read": field = "messageOrThreadID"
            case "memory_remember": field = "statement"
            case "web_search", "memory_search", "task_recall", "mail_find", "reminder_list": field = "query"
            case "calendar_create": field = "eventJSON"
            case "reminder_create": field = "reminderJSON"
            case "document_create": field = "document"
            case "workspace_read": field = "fileID"
            default: field = "input"
            }
        }
        public var schema: [String: Any] {
            var prop: [String: Any] = ["type": "string", "minLength": empty || field == "input" ? 0 : 1]
            if let days { prop = ["type": "integer", "minimum": -days, "maximum": days] }
            if requiresURL { prop["format"] = "uri"; prop["pattern"] = "^https://" }
            return ["type": "object", "properties": [field: prop], "required": [field], "additionalProperties": false]
        }
    }
}

public extension AgentToolSpec {
    static let publicSearch = AgentToolSpec("web_search", "Søg på nettet efter aktuelle fakta, vejr, priser eller åbningstider. input: søgeord fra brugerens opgave.", textFields: ["query","search"])
    static let localScript = AgentToolSpec("run_javascript", "Bearbejd data lokalt og gem som ny fil. Input JSON: name, code (JavaScript), input eller fileID fra workspace_list. Ingen net/systemadgang.", changesData: true)

    /// Presentation metadata only. An entry here never confers access.
    enum Kind { case introspection, read, change, handoff }
    var kind: Kind {
        switch name {
        case AgentToolDiscovery.spec.name, "receipt_read", "find_tools": return .introspection
        case "open_images", "open_song", "open_workspace", "open_browser", "open_arcade": return .handoff
        default: return changesData ? .change : .read
        }
    }
    var receiptEligible: Bool { kind == .read || kind == .change }
    func available(to policy: AgentToolPolicy, web: Bool, mail: Bool) -> Bool {
        guard policy.allows(name) else { return false }
        switch AgentToolPolicy.location(name) {
        case .local: return true
        case .internet: return name == "connected_read" || web
        case .mailbox: return mail
        }
    }

    var domain: String {
        if let group = AgentToolPolicy.group(name) { return group.lowercased() }
        switch name {
        case "open_browser": return "web"
        case "date": return "kalender"
        case "calculator": return "beregning"
        case "workspace_read_many", "save_note", "open_workspace": return "filer"
        case "open_images", "open_song", "create_song", "analyze_music", "review_result", "job_status": return "medier"
        default: return "andet"
        }
    }
}

extension AgentToolDiscovery {
    // Conservative character budget for tool descriptions only, not a token estimate.
    static func fitsSinglePass(_ tools: [AgentToolSpec]) -> Bool {
        tools.count <= 5 || tools.reduce(0) { $0 + $1.name.count + $1.summary.count + 3 } <= 4_000
    }

    enum Escalation: String {
        case catalogTooLarge, multiStepDependent, repeatedToolError, invalidReplyTwice
        var hint: String {
            switch self {
            case .catalogTooLarge: return "Jeg finder de relevante værktøjer på iPhone."
            case .multiStepDependent: return "Jeg finder næste trin ud fra det forrige resultat."
            case .repeatedToolError: return "Opslaget mislykkedes igen. Vælg en anden kilde eller fortsæt senere."
            case .invalidReplyTwice: return "Modellen gav to ugyldige svar. Vælg en anden lokal model og fortsæt."
            }
        }
    }

    public static let domainRules = """
    Vælg ét relevant område til brugerens opgave. Svar kun med {"domain":"områdets navn"}.
    Vælg kun fra listen. Ved flere trin vælg området for det første nødvendige opslag.
    Dato, regnestykker og aktuelle oplysninger kræver opslag. Vælg området selv om et id mangler.
    Vælg "ingen" ved almindelig samtale, fravalg og spørgsmål om hvad du kan uden at du skal gøre det.
    Intet udføres i dette trin.
    """
    static func domainPrompt(_ tools: [AgentToolSpec], request: String) -> String {
        let groups = Dictionary(grouping: tools.filter { $0.name != spec.name }, by: \.domain)
        let index = groups.keys.sorted().map { key in
            key + ": " + (groups[key] ?? []).map(\.name).joined(separator: ", ")
        }.joined(separator: "\n")
        return index + "\nBrugerens opgave:\n" + String(request.prefix(1500))
    }

    /// This answer selects documentation, never a tool call, route or permission.
    static func domainChoice(_ raw: String, allowed: [AgentToolSpec]) -> String? {
        guard raw.utf8.count <= 256,
              let object = try? JSONDecoder().decode([String:String].self, from: Data(raw.utf8)),
              object.count == 1, let domain = object["domain"],
              domain == "ingen" || allowed.contains(where: { $0.domain == domain }) else { return nil }
        return domain
    }

    static let maxDetailedTools = 8
    static func compactDescriptions(_ ordered: [AgentToolSpec], domain: String?,
                                    required: Set<String>, described: Set<String>, goals: [String] = []) -> String {
        // A conversational first pass needs no tool menu. Required reads and
        // explicit requests for tool help still take precedence over this hint.
        if domain == "ingen", required.isEmpty, described.isEmpty {
            return "Svar direkte uden opslag ved almindelig samtale. Hvis der mangler grundlag, så bed om det."
        }
        // Keep dependency edges and requested help visible across domain boundaries.
        let priority = ordered.filter { required.contains($0.name) }
            + ordered.filter { described.contains($0.name) && !required.contains($0.name) }
        let targets = goals.compactMap { name in ordered.first { $0.name == name } }
        let sources = Set(targets.flatMap(\.inputSources))
        let choice = targets + ordered.filter { sources.contains($0.name) && !$0.changesData }
            + ordered.filter { $0.domain == domain }
        let helpers = ordered.filter { $0.name == spec.name }
        var seen = Set<String>()
        let ranked = (helpers + priority + choice + ordered).filter { seen.insert($0.name).inserted }
        let count = min(maxDetailedTools, max(5, priority.count + helpers.count + choice.count))
        let full = Set(ranked.prefix(count).map(\.name))
        return ranked.map { tool -> String in
            guard full.contains(tool.name) else { return tool.name }
            return tool.name + ": " + tool.summary + (tool.approval ? " Kræver godkendelse." : "")
        }.joined(separator: "\n")
    }
}

/// One set of built-in contracts. Each runner receives only the operations
/// it can actually execute. Per-user connections and permissions are applied later.
public enum AgentToolCatalog {
    public static let reminderTitleLimit = 160
    public static let pages: [AgentToolSpec] = [
        .init("list_pages", "Vis listen over bottens sider og deres id'er. Input: tom tekst. Tjek emnet før oprettelse."),
        .init("get_page", "Vis en bestemt side eller et dashboard med indhold og version. Input: sidens id fra list_pages."),
        .init("create_page", "Lav en ny side med overblik efter list_pages. JSON: id (slug), title, content (summary, kpis, charts, tables), valgfri refresh_prompt. Brug opgavens kilder.", changesData: true, approval: true, inputSources: ["list_pages"]),
        .init("update_page", "Ret en eksisterende sides indhold efter get_page. JSON: id, expected_version, content (summary, kpis, charts, tables). Historikken bevares.", changesData: true, approval: true, inputSources: ["get_page"]),
        .init("set_page_schedule", "Slå automatisk opdatering af en side til eller fra efter get_page. JSON: id, expected_version, enabled, interval_minutes, update_prompt. Kræver godkendelse.", changesData: true, approval: true, inputSources: ["get_page"])
    ]

    public static let phone: [AgentToolSpec] = [
        AgentToolDiscovery.spec,
        .init("connected_read", "Læs en oversigt hos en tilsluttet tjeneste. Kun med den valgte kontos læseadgang til denne AI."),
        .init("date", "Dato/klokkeslæt. input: helt antal dage fra nu, fx 0 eller 1."),
        AgentToolSpec.calculator,
        AgentSourceAccess.listSpec, AgentSourceAccess.readSpec, AgentSourceAccess.sourceSpec, AgentSharedDocumentSearch.spec,
        .init("receipt_read", "Vis en tidligere kvittering eller et helt bekræftet resultat fra samme opgave. JSON: id (UUID), offset (tegn som tekst, fx 0)."),
        .init("document_create", "Gem et nyt dokument. input: tekst, eller JSON med text og valgfri title. Manglende titel dannes fra opgaven. Originaler bevares.", changesData: true),
        .init("memory_search", "Find tidligere gemte oplysninger. input: søgeord."),
        .init("task_recall", "Find hvad du tidligere lavede for brugeren i opgavehistorikken. Input: søgeord. Historikken beviser ikke aktuel status."),
        .init("memory_remember", "Husk et kort udsagn, som brugeren udtrykkeligt beder om at huske. input: udsagnet.", changesData: true),
        .init("calendar_list", "Læs kalenderen én dag. input: antal dage fra nu (0=i dag)."),
        .init("reminder_list", "Læs uafsluttede påmindelser. input: søgeord eller tom tekst."),
        .init("contacts_find", "Find en kontakt på iPhone. input: personens navn."),
        .init("mail_find", "Vis en liste over mails efter afsender eller emne. Input: søgeord. Giver id'er. Hele teksten kræver mail_read."),
        .init("mail_read", "Åbn og læs en hel mail eller tråd fra en bestemt afsender. Input: mail-id eller thread:<id> fra mail_find. Læs særskilt delte bilag med source_read.", inputSources: ["mail_find"]),
        .init("calendar_create", "Opret kalenderaftale. input JSON: title, start, end (ISO8601), location samt calendarID, sourceID, calendarName, sourceName fra calendar_list. Kontoen indgår i godkendelsen.", changesData: true, approval: true, inputSources: ["calendar_list"]),
        .init("reminder_create", "Opret påmindelse. input JSON: title (højst \(reminderTitleLimit) tegn), due (ISO8601) samt calendarID, sourceID, calendarName, sourceName fra reminder_list. Kontoen indgår i godkendelsen.", changesData: true, approval: true, inputSources: ["reminder_list"]),
        AgentToolSpec.publicSearch,
        .init("web_read", "Læs en offentlig salgsside/kilde. input: præcis HTTPS-URL fra web_search eller brugerens opgave. Login omgås ikke.", inputSources: ["web_search"], textFields: ["url"]),
        CardSaleEvidence.identitySpec, CardSaleEvidence.salesSpec,
        .init("parcel_status", "Slå en Proshop-ordre eller PostNord-pakke op i godkendt mail. JSON: order eller tracking fra opgave eller foto. Spørg ved flere pakker."),
        .init("parcel_follow", "Følg en pakke og giv besked ved ændringer efter godkendelse. JSON: receiptID fra parcel_status, trackingID, accountID.", changesData: true, approval: true, inputSources: ["parcel_status"]),
        AgentToolSpec.localScript,
        .init("follow_up", "Følg op med brugeren på et bestemt tidspunkt i appen. JSON: date (ISO8601), text. Kræver godkendelse.", changesData: true, approval: true)
    ] + pages

    public enum ChatID: String, Codable, CaseIterable, Sendable {
        case findTools = "find_tools", context = "working_context"
        case listFiles = "workspace_list", readFile = "workspace_read", readFiles = "workspace_read_many", saveNote = "save_note", shortcuts = "shortcut_list"
        case song = "open_song", images = "open_images", browser = "open_browser", workspace = "open_workspace"
        case arcade = "open_arcade"
        case web = "web_search"
        case capabilities = "inspect_capabilities"
        case startSong = "create_song", jobStatus = "job_status"
        case script = "run_javascript"
        case audioAnalysis = "analyze_music"
        case visualReview = "review_result"
        case watchCreate = "watch_create", watchList = "watch_list"

        /// Shared capabilities keep their existing contracts. Chat-only actions
        /// are not advertised to the phone planner or exposed as MCP endpoints.
        public var spec: AgentToolSpec {
            switch self {
            case .web: return .publicSearch
            case .listFiles: return AgentSourceAccess.listSpec
            case .readFile: return AgentSourceAccess.readSpec
            case .script: return .localScript
            case .findTools: return AgentToolSpec(rawValue, "Find relevante værktøjer; input er emnet")
            case .context: return AgentToolSpec(rawValue, "Læs det aktuelle arbejdsvalg")
            case .readFiles: return AgentToolSpec(rawValue, "Læs op til tre kilder i ét kald; input er en JSON-liste af UUID’er fra workspace_list", inputSources: [AgentSourceAccess.listSpec.name])
            case .saveNote: return AgentToolSpec(rawValue, "Gem en kort note i arbejdsrummet; input er teksten (højst 2400 UTF-8 bytes)", changesData: true, replaySafe: false)
            case .shortcuts: return AgentToolSpec(rawValue, "Vis denne agents registrerede iPhone-genveje")
            case .song: return AgentToolSpec(rawValue, "Klargør Sangstudiet; input er musikbeskrivelsen", replaySafe: false)
            case .arcade: return AgentToolSpec(rawValue, "Åbn Arkaden med brugerens egne filtre. Input ignoreres.", replaySafe: false)
            case .images: return AgentToolSpec(rawValue, "Klargør billedstudiet; input er beskrivelsen", replaySafe: false)
            case .browser: return AgentToolSpec(rawValue, "Åbn agentbrowseren; input er opgaven", replaySafe: false)
            case .workspace: return AgentToolSpec(rawValue, "Åbn agentens arbejdsrum; input er opgaven", replaySafe: false)
            case .capabilities: return AgentToolSpec(rawValue, "Mål tilgængelige modeller, PC, tjenester og iPhone-RAM; input er tomt")
            case .startSong: return AgentToolSpec(rawValue, "Start den sang/remix brugeren har bedt om; bruger original anmodning og valgt Sangstudie-placering", changesData: true, replaySafe: false)
            case .jobStatus: return AgentToolSpec(rawValue, "Læs denne agents faktiske sangjob og resultater")
            case .audioAnalysis: return AgentToolSpec(rawValue, "Mål den valgte sangs faktiske lyd: tempo, niveau og puls. Ingen genre-gæt fra titlen")
            case .visualReview: return AgentToolSpec(rawValue, "Se det valgte resultatbillede eller tre videobilledprøver mod brugerens krav")
            case .watchCreate: return AgentToolSpec(rawValue, "Overvåg brugerens udtrykkelige HTTPS-link, eller giv besked når denne agents seneste sangjob er færdigt", changesData: true, replaySafe: false)
            case .watchList: return AgentToolSpec(rawValue, "Læs denne agents overvågninger og seneste hændelser")

            }
        }

        // The text adapter accepts one UUID. Its optional batch handler
        // takes a JSON array, unlike the core loop's comma-separated input.
        public var title: String {
            self == .readFile ? "Læs én fil. Input er filens UUID fra workspace_list." : spec.summary
        }
        public var isHandoff: Bool { spec.kind == .handoff }
        public var changesFiles: Bool { self == .saveNote || self == .script }
        public var isLocalWorkspace: Bool {
            switch self {
            case .listFiles, .readFile, .readFiles, .saveNote: true
            default: false
            }
        }

        public var workspacePermission: String? {
            switch self {
            case .listFiles, .readFile, .script: spec.name
            case .readFiles: AgentSourceAccess.readSpec.name
            case .saveNote: "document_create"
            default: nil
            }
        }
    }

    public static let chat = ChatID.allCases.map(\.spec)

    /// Inventory only. Permission checks use the specific runner's subset.
    public static let all: [AgentToolSpec] = {
        let shared = Set(phone.map(\.name))
        return phone + chat.filter { !shared.contains($0.name) }
    }()
}
