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

    public static let spec = AgentToolSpec("tool_help", "Læs argumenter til op til seks tilgængelige værktøjer. Input er værktøjsnavne eller JSON med query (søgeord) eller queries (liste af delopgaver).")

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
