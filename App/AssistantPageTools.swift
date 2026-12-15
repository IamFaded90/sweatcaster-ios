import Foundation
import PhoneAgentCore

enum AssistantPageTools {
    static let names = Set(specs.map(\.name))
    static let specs: [AgentToolSpec] = [
        .init("list_pages", "Find eksisterende Pages for denne AI. input: tom tekst. Se efter emnet før oprettelse."),
        .init("get_page", "Læs Page med aktuelt indhold og version. input: sidens id."),
        .init("create_page", "Opret en Page. input JSON: id (slug), title, content, refresh_prompt (valgfri). content: summary, kpis, charts, tables. Brug kilder fra denne opgave.", changesData: true, approval: true, inputSources: ["list_pages"]),
        .init("update_page", "Opdatér en Page og bevar historikken. input JSON: id, expected_version, content (summary, kpis, charts, tables). Brug get_page først.", changesData: true, approval: true, inputSources: ["get_page"]),
        .init("set_page_schedule", "Skift en Pages opdateringsplan. input JSON: id, expected_version, enabled, interval_minutes, update_prompt. Planen kræver godkendelse.", changesData: true, approval: true, inputSources: ["get_page"])
    ]

    static let instructions = """
        Hvis brugeren beder om en Page, et dashboard eller Mine bilfund, brug list_pages efterfulgt af get_page for det eksisterende emne. Brug create_page kun for en ny side. Opdatér den eksisterende side med dens id og expected_version, og citér den gemte kvittering. Rettelser bevarer det øvrige sideindhold.
        content skal have summary samt kpis [{label,value,target?,delta?,trend}], charts [{id,title,type,labels,datasets:[{label,values}]}] og tables [{title,columns,rows}]. Brug up/down/neutral og line/bar/pie/progress. Tomme lister er tilladt. Manglende grafværdier er null. Angiv kilder i tabellen og markér estimater eller manglende data udtrykkeligt. Tal skal komme fra læste kilder, brugerens besked, eller en beregningskvittering. En overskrift i søgeresultatet er ikke bekræftet pris eller bytteaftale.
        For Mine bilfund bruges tabellen med kolonnerne Bil, Pris, Sted, Indbytning, Kilde. Hver række har det eksakte HTTPS-link og den pris i DKK, der står på den læste salgsside. Indbytning er "Forhandleren omtaler indbytning · Polo ubekræftet" eller "Ikke bekræftet". Udelad annoncer uden bekræftet pris. Kontakt ingen sælgere.
        set_page_schedule er en særskilt handling. Sæt kun en plan, hvis brugeren beder om det. Brug et interval i minutter og en kort instruktion baseret på offentlige oplysninger. Planen indhenter forfaldne opdateringer, mens appen er aktiv.
        """

    struct Update: Decodable {
        let id: String
        let expectedVersion: Int?
        let title: String?
        let content: AssistantPage.Content
        let refreshPrompt: String?
    }
    private struct Schedule: Decodable {
        let id: String
        let expectedVersion: Int
        let enabled: Bool
        let intervalMinutes: Int?
        let updatePrompt: String?
    }
    private struct PageIndex: Codable {
        let id: String
        let title: String
        let version: Int
        let isDemo: Bool
        let instanceId: UUID
    }
    private struct PageState: Codable {
        let index: PageIndex
        let content: AssistantPage.Content
    }
    private struct WebRead: Decodable {
        let url: String
        let text: String
    }

    /// Display a link only for a verified mutation in this revision. A model
    /// answer, a prior revision or a page with the same slug is not a receipt.
    struct ResultLink: Equatable {
        let owner: UUID
        let id: String
        let instanceID: UUID
        let version: Int
        let title: String

        func matches(_ page: AssistantPage) -> Bool {
            page.owner == owner && page.id == id && page.instanceID == instanceID && page.version >= version
        }
    }

    static func result(in task: AgentRecord, owner: UUID) -> ResultLink? {
        guard task.owner == owner, task.cloudProvider == nil,
              let receipt = task.currentReceipts.last(where: {
                  $0.verified && $0.changesData && !task.deletedResults.contains($0.id)
                  && ["create_page", "update_page", "set_page_schedule"].contains($0.tool)
              }),
              let call = task.calls.last(where: { $0.id == receipt.id && $0.tool == receipt.tool }),
              let index = try? decode(PageIndex.self, receipt.output), !index.isDemo,
              let fields = try? JSONSerialization.jsonObject(with: Data(call.input.utf8)) as? [String: Any],
              fields["id"] as? String == index.id else { return nil }
        return .init(owner: owner, id: index.id, instanceID: index.instanceId, version: index.version, title: index.title)
    }

    static func validate(_ call: AgentCall, task: AgentRecord) throws {
        guard task.cloudProvider == nil else { throw PhoneAgentError.invalid("Åbn Pages på iPhone for at bruge dine lokale data med en lokal model.") }
        switch call.tool {
        case "create_page", "update_page":
            let update = try decode(Update.self, call.input)
            if let recipe = AgentSkillLibrary.Recipe.selected(in: task.goal) {
                guard recipe.writesPage, update.refreshPrompt == nil else {
                    throw PhoneAgentError.invalid("Metoden tillader kun den viste Page uden ny opdateringsinstruktion.")
                }
                let reads = task.currentReceipts.filter { $0.verified && !$0.changesData && !task.deletedResults.contains($0.id) }
                guard recipe.requiredReads.isSubset(of: Set(reads.map(\.tool))) else {
                    throw PhoneAgentError.invalid("Læs kilden og oversigten over Pages først.")
                }
                if recipe == .publicPage {
                    let urls = Set(reads.filter { $0.tool == "web_read" }.compactMap { try? decode(WebRead.self, $0.output).url })
                    let cited = links(update.content.summary + "\n" + update.content.tables.flatMap { $0.rows.flatMap { $0 } }.joined(separator: "\n"))
                    guard !cited.isEmpty, cited.isSubset(of: urls) else {
                        throw PhoneAgentError.invalid("Angiv et præcist link til en læst webside i resuméet eller tabellen. Udelad ulæste links.")
                    }
                }
            }
            if call.tool == "create_page", update.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                throw PhoneAgentError.invalid("En ny Page skal have en titel.")
            }
            if call.tool == "update_page" {
                _ = try readVersion(id: update.id, version: update.expectedVersion, task: task)
            }
            guard !AgentIntent.forbidsSavedArtifact(task.userRequest) else {
                throw PhoneAgentError.invalid("Brugeren bad om svar uden at gemme.")
            }
            try checkEvidence(update.content, task: task)
            if update.id == AssistantPage.mineBilfundID { try checkCarRows(update.content, task: task) }
        case "set_page_schedule":
            let plan = try decode(Schedule.self, call.input)
            _ = try readVersion(id: plan.id, version: plan.expectedVersion, task: task)
            if plan.enabled {
                guard let interval = plan.intervalMinutes, interval > 0,
                      let prompt = plan.updatePrompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PhoneAgentError.invalid("Vælg et interval og skriv, hvad Page skal opdatere.")
                }
            }
        default: break
        }
    }

    static func execute(_ call: AgentCall, task: AgentRecord, pageStore store: AssistantPageStore = .shared) async throws -> AgentReceipt {
        try validate(call, task: task)
        let owner = task.owner
        let text: String
        switch call.tool {
        case "list_pages":
            text = try encode(try await store.list(owner: owner).map(index))
        case "get_page":
            let page = try await store.get(id: call.input.trimmingCharacters(in: .whitespacesAndNewlines), owner: owner)
            text = try encode(PageState(index: index(page), content: page.content))
        case "create_page":
            let update = try decode(Update.self, call.input)
            let saved = try await store.create(id: update.id, owner: owner, title: update.title ?? "",
                                               content: update.content, refreshPrompt: update.refreshPrompt, operationID: call.id)
            text = try encode(index(saved))
        case "update_page":
            let update = try decode(Update.self, call.input)
            guard let version = update.expectedVersion else { throw PhoneAgentError.missing }
            let saved = try await store.update(id: update.id, owner: owner, expectedVersion: version,
                                               content: update.content, expectedInstanceID: try readVersion(
                                                id: update.id, version: version, task: task), operationID: call.id)
            text = try encode(index(saved))
        case "set_page_schedule":
            let request = try decode(Schedule.self, call.input)
            let page = try await store.get(id: request.id, owner: owner)
            let plan: AssistantPage.Schedule?
            if request.enabled, let interval = request.intervalMinutes, let prompt = request.updatePrompt {
                plan = .init(intervalMinutes: interval, updatePrompt: prompt)
            } else if var previous = page.schedule {
                previous.enabled = false
                plan = previous
            } else { plan = nil }
            let saved = try await store.setSchedule(id: request.id, owner: owner, expectedVersion: request.expectedVersion,
                                                    schedule: plan, expectedInstanceID: try readVersion(
                                                        id: request.id, version: request.expectedVersion, task: task), operationID: call.id)
            text = try encode(index(saved))
        default: throw PhoneAgentError.missing
        }
        return .init(call: call, output: text, verified: true,
                     changesData: specs.first { $0.name == call.tool }?.changesData == true)
    }

    static func preparedUpdate(_ call: AgentCall, task: AgentRecord, page: AssistantPage) throws -> Update {
        let update = try decode(Update.self, call.input)
        guard task.owner == page.owner, update.id == page.id, update.expectedVersion == page.version else {
            throw PhoneAgentError.invalid("Opdateringen skal bruge denne Page og dens aktuelle version.")
        }
        guard task.currentReceipts.contains(where: {
            $0.verified && !$0.output.isEmpty && ["web_read", "calculator"].contains($0.tool)
        }) else { throw PhoneAgentError.invalid("Der mangler nye læste data eller en beregning. Den gemte Page bevares.") }
        guard try readVersion(id: page.id, version: page.version, task: task) == page.instanceID else {
            throw PhoneAgentError.invalid("Siden er udskiftet siden sidste opslag.")
        }
        try checkEvidence(update.content, task: task, isRefresh: true)
        if page.id == AssistantPage.mineBilfundID { try checkCarRows(update.content, task: task) }
        return update
    }

    static func pageState(_ page: AssistantPage) throws -> String {
        try encode(PageState(index: index(page), content: page.content))
    }

    static func decode<T: Decodable>(_ type: T.Type, _ input: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(type, from: Data(input.utf8)) }
        catch { throw PhoneAgentError.invalid("Page-kaldet mangler gyldige JSON-felter. Læs værktøjsbeskrivelsen og prøv igen.") }
    }

    private static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(value)
        guard bytes.count <= 12_000 else { throw PhoneAgentError.tooLarge }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func index(_ page: AssistantPage) -> PageIndex {
        .init(id: page.id, title: page.title, version: page.version, isDemo: page.isDemo, instanceId: page.instanceID)
    }

    private static func readVersion(id: String, version: Int?, task: AgentRecord) throws -> UUID {
        let read = task.currentReceipts.reversed().lazy
            .filter { $0.verified && $0.tool == "get_page" && !task.deletedResults.contains($0.id) }
            .compactMap { try? decode(PageState.self, $0.output).index }
            .first { $0.id == id }
        guard let read, read.version == version else {
            throw PhoneAgentError.invalid("Læs den aktuelle Page-version med get_page først.")
        }
        return read.instanceId
    }

    /// Search previews establish candidate URLs, never values. Browsed pages, exact shared material and calculator receipts may establish values.
    static func checkEvidence(_ content: AssistantPage.Content, task: AgentRecord, isRefresh: Bool = false) throws {
        let factualTools: Set<String> = ["web_read", "source_read", "source_search", "workspace_read", "mail_read", "calendar_list", "reminder_list", "calculator", "date", "get_page"]
        let evidence = task.currentReceipts.filter { receipt in
            receipt.verified && !task.deletedResults.contains(receipt.id) && factualTools.contains(receipt.tool)
            && (!isRefresh || receipt.tool != "get_page")
        }
        let retrieved = evidence.map { receipt in
            if receipt.tool == "web_read", let read = try? decode(WebRead.self, receipt.output) {
                return read.url + "\n" + read.text
            }
            return receipt.output
        }
        let sourceText = (isRefresh ? [] : [task.userRequest]) + retrieved
        var fields = [content.summary]
        for kpi in content.kpis { fields += [kpi.label, kpi.value, kpi.delta ?? "", kpi.target ?? ""] }
        for chart in content.charts {
            fields.append(chart.title)
            fields += chart.labels
            for dataset in chart.datasets {
                fields.append(dataset.label)
                fields += dataset.values.compactMap { value in value.map { String($0) } }
            }
        }
        for table in content.tables {
            fields.append(table.title)
            fields += table.columns
            fields += table.rows.flatMap { $0 }
        }
        let documentedNumbers = sourceText.reduce(into: Set<String>()) { $0.formUnion(numbers($1)) }
        guard fields.allSatisfy({ numbers($0).isSubset(of: documentedNumbers) }) else {
            throw PhoneAgentError.invalid("En Page-værdi mangler en kilde. Læs eller beregn tallet, eller markér det som manglende.")
        }
        let documentedLinks = sourceText.reduce(into: Set<String>()) { $0.formUnion(links($1)) }
        guard fields.allSatisfy({ links($0).isSubset(of: documentedLinks) }) else {
            throw PhoneAgentError.invalid("En Page-kilde blev ikke læst eller delt i denne opgave.")
        }
    }

    private static func checkCarRows(_ content: AssistantPage.Content, task: AgentRecord) throws {
        let sources = task.currentReceipts.filter {
            $0.verified && $0.tool == "web_read" && !task.deletedResults.contains($0.id)
        }.compactMap { try? decode(WebRead.self, $0.output) }
        let fields = ["bil", "pris", "sted", "indbytning", "kilde"]
        var seen = Set<String>()
        for table in content.tables where !table.rows.isEmpty {
            let headings = table.columns.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            guard headings == fields else { throw PhoneAgentError.invalid("Brug bilfundets kolonner Bil, Pris, Sted, Indbytning og Kilde.") }
            for row in table.rows {
                guard row.count == fields.count, seen.insert(row[4]).inserted,
                      let source = sources.last(where: { $0.url == row[4] }),
                      numbers(row[1]).count == 1, numbers(row[1]).isSubset(of: documentedCarPrices(source.text)),
                      !row[2].isEmpty,
                      source.text.localizedStandardContains(row[2]) || row[2] == "Ikke bekræftet" else {
                    throw PhoneAgentError.invalid("Bilfundets pris og sted skal høre til den samme læste annonce. Fjern uunderbyggede eller dobbelte rækker.")
                }
                let years = numbers(row[0]).union(numbers(row[2])).filter { Int($0).map { (1900...2099).contains($0) } ?? false }
                guard Set(years).isSubset(of: numbers(source.text)) else {
                    throw PhoneAgentError.invalid("Annoncen dokumenterer ikke bilens årgang.")
                }
                let mentionsTradeIn = ["indbyt", "byttebil", "din bil i bytte"].contains(where: source.text.localizedStandardContains)
                guard row[3] == "Ikke bekræftet" || (mentionsTradeIn && row[3] == "Forhandleren omtaler indbytning · Polo ubekræftet") else {
                    throw PhoneAgentError.invalid("Skeln mellem forhandlerens generelle vilkår og en aftale om brugerens Polo.")
                }
            }
        }
    }

    private static let numberExpression = #"[+-]?(?:\d{1,3}(?:[. \u00a0\u202f]\d{3})+(?:,\d+)?|\d+(?:[.,]\d+)?)"#

    private static func documentedCarPrices(_ source: String) -> Set<String> {
        let space = #"[ \t\u00a0\u202f]*"#
        let amount = #"(?<![\d.,\p{L}-])"# + numberExpression + #"(?![\d.]|,\d)"#
        let currency = #"(?:DKK\b|kr(?:\.|(?![.\p{L}])))"#
        let cashPriceLabel = #"(?i)\b(?:kontantpris|salgspris)\b"# + space + "[:=]?" + space
        let pricedInOtherCurrency = "(?!" + space + #"(?:€|\$|(?:EUR|USD|GBP|SEK|NOK)\b))"#
        let explicit = matches(cashPriceLabel + "(?:" + currency + space + ")?" + amount + pricedInOtherCurrency, in: source)
        if !explicit.isEmpty {
            return explicit.reduce(into: Set<String>()) { $0.formUnion(numbers($1)) }
        }

        let recurringOrDistance = "(?!" + space + #"(?:/|\b(?:pr\.?|per)[ \t]+|\bkm\b))"#
        let currencyAfter = "(?i)" + amount + #"(?:,-)?"# + space + currency + recurringOrDistance
        let currencyBefore = #"(?i)\b"# + currency + space + amount + recurringOrDistance
        return (matches(currencyAfter, in: source) + matches(currencyBefore, in: source)).reduce(into: Set<String>()) {
            $0.formUnion(numbers($1))
        }
    }


    private static func numbers(_ value: String) -> Set<String> {
        let text = links(value).reduce(value) { $0.replacingOccurrences(of: $1, with: "") }
        return Set(matches(numberExpression, in: text).compactMap { token in
            var number = token
            for separator in [" ", "\u{00a0}", "\u{202f}"] { number = number.replacingOccurrences(of: separator, with: "") }
            if number.range(of: #"^[+-]?\d{1,3}(?:\.\d{3})+(?:,\d+)?$"#, options: .regularExpression) != nil {
                number = number.replacingOccurrences(of: ".", with: "")
            }
            return Decimal(string: number.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))?.description
        })
    }

    private static func links(_ text: String) -> Set<String> {
        Set(matches(#"https://[^\s\"<>\])\\]+"#, in: text).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;")) })
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }
}
