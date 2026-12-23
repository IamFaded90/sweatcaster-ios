import Foundation
import PhoneAgentCore

struct LabDeliverySource: Codable, Identifiable {
    let id: String
    let receipt: UUID
    let url: URL
    let read: Bool
    let excerpt: String

    // Associate only a single explicit URL on the same line. Never guess by rank.
    func citations(in answer: String) -> [String] {
        answer.components(separatedBy: "\n").filter { line in
            let links = line.split(whereSeparator: { $0.isWhitespace || "()<>".contains($0) })
                .filter { $0.hasPrefix("https://") || $0.hasPrefix("http://") }
            return links.count == 1 && String(links[0]) == url.absoluteString
        }
    }

    // A literal comparison only. Matching digits do not establish that the claim is true.
    private static let figure = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\d])[-−+]?\d+(?:[.,:/–-]\d+)*(?:\s*(?:%|kr\.?|dkk|eur|usd|gb|tb|kg|km|cm|mg|ml|millioner|milliarder)(?!\p{L}))?"#,
        options: .caseInsensitive)

    func unmatchedFigures(in answer: String) -> [String] {
        guard read, let pattern = Self.figure else { return [] }
        func values(_ text: String) -> [String] {
            let clean = text.replacingOccurrences(of: #"https?://\S+"#, with: " ", options:.regularExpression)
            let ns = clean as NSString
            return pattern.matches(in:clean,range:NSRange(location:0,length:ns.length)).map { ns.substring(with:$0.range) }
        }
        func key(_ value:String) -> String {
            value.lowercased().filter { !$0.isWhitespace }.replacingOccurrences(of:"−",with:"-")
                .replacingOccurrences(of:#"(?:kr\.?|dkk)$"#,with:"dkk",options:.regularExpression)
        }
        let cited = citations(in:answer)
        guard !cited.isEmpty else { return [] }
        var seen = Set(values(excerpt).map(key))
        return cited.flatMap { line in
            values(line.replacingOccurrences(of: #"^\s*(?:\d+[.)]\s+|\[\d+\]\s*)"#,with:"",options:.regularExpression))
        }.filter { seen.insert(key($0)).inserted }
    }

    static func sources(_ receipts: [AgentReceipt], excluding deleted: Set<UUID> = []) -> [Self] {
        var result = [Self]()
        for r in receipts where !deleted.contains(r.id) && r.verified && ["web_read", "web_search"].contains(r.tool) {
            let read = r.tool == "web_read"
            let payload = try? JSONDecoder().decode([String:String].self, from: Data(r.output.utf8))
            let lines = r.output.components(separatedBy: "\n")
            for (index, raw) in (r.sourceURLs ?? []).enumerated() {
                guard let url = LabWeb.url(raw), url.absoluteString == raw else { continue }
                let excerpt: String
                if read {
                    guard r.sourceURLs?.count == 1, payload?["url"] == raw,
                          let text = payload?["text"], !text.isEmpty else { continue }
                    excerpt = text
                } else {
                    guard let pos = lines.firstIndex(of: raw), lines.indices.contains(pos+1) else { continue }
                    excerpt = lines[pos+1]
                }
                result.append(Self(id: "\(r.id)-\(index)", receipt: r.id, url: url, read: read, excerpt: excerpt))
            }
        }
        return result
    }
}

struct LabDeliveryPackage: Codable {
    static func verify(answer: String, documents: [Document], expected: String, forbidden: String) -> [String] {
        let contents = [answer] + documents.map(\.working)
        var results = [String]()
        for (input, required) in [(expected,true),(forbidden,false)] {
            for raw in input.split(separator:"\n") {
                let term = raw.trimmingCharacters(in:.whitespaces)
                if term.isEmpty { continue }
                let found = contents.contains { $0.contains(term) }
                results.append((found == required ? "Bestået · " : "Fejl · ") + (required ? "Skal indeholde " : "Skal udelade ") + term)
            }
        }
        return results
    }
    struct Document: Codable {
        let receipt: UUID
        let original: String
        var working: String

        mutating func replace(line: Int, with text: String) {
            var lines = working.components(separatedBy: "\n")
            guard lines.indices.contains(line) else { return }
            lines[line] = text
            working = lines.joined(separator: "\n")
        }
    }
    let task: UUID
    let revision: Int
    let previousAnswer: String?
    let answer: String
    let documents: [Document]
    let sources: [LabDeliverySource]
    let checks: [String]
    let manualTestLog: String?
}

#if canImport(UIKit)
import SwiftUI
import UniformTypeIdentifiers

private struct LabDeliveryFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .png, .plainText] }
    let bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

#if canImport(MessageUI)
import MessageUI

private struct LabExternalDraft: Identifiable {
    enum Route { case mail, message }
    let id = UUID()
    let route: Route
    let body: String
}

private struct LabExternalComposer: UIViewControllerRepresentable {
    let draft: LabExternalDraft
    let finish: (String) -> Void

    @MainActor final class Coordinator: NSObject, MFMailComposeViewControllerDelegate, MFMessageComposeViewControllerDelegate {
        private var reply: ((String) -> Void)?
        init(_ finish: @escaping (String) -> Void) { reply = finish }
        private func resolve(_ text:String) {
            let callback = reply
            reply = nil
            callback?(text)
        }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            guard error == nil else { resolve("Mail kunne ikke bekræfte afsendelsen. Tjek Sendt."); return }
            switch result {
            case .sent: resolve("Afleveret til Mail. Levering er ikke bekræftet.")
            case .saved: resolve("Gemt som kladde i Mail.")
            case .cancelled: resolve("Annulleret i Mail.")
            case .failed: resolve("Mail kunne ikke sende. Tjek udbakken.")
            @unknown default: resolve("Ukendt status. Kontrollér Mail.")
            }
        }
        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            switch result {
            case .sent: resolve("Afleveret til Beskeder. Levering er ikke bekræftet.")
            case .cancelled: resolve("Annulleret i Beskeder.")
            case .failed: resolve("Beskeder kunne ikke sende. Kontrollér samtalen.")
            @unknown default: resolve("Ukendt status. Kontrollér Beskeder.")
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIViewController {
        switch draft.route {
        case .mail:
            let view = MFMailComposeViewController()
            view.mailComposeDelegate = context.coordinator
            view.setMessageBody(draft.body,isHTML:false)
            return view
        case .message:
            let view = MFMessageComposeViewController()
            view.messageComposeDelegate = context.coordinator
            view.body = draft.body
            return view
        }
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

private struct LabExternalActions: View {
    let answer: String
    @State private var draft: LabExternalDraft?
    @State private var status = ""
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Menu {
                Button("Åbn i Mail",systemImage:"envelope") {
                    guard MFMailComposeViewController.canSendMail() else {
                        status = "Opsæt Mail på iPhone, eller vælg Del for at bruge Gmail."
                        return
                    }
                    present(.mail)
                }
                Button("Åbn i Beskeder",systemImage:"message") {
                    guard MFMessageComposeViewController.canSendText() else {
                        status = "Beskeder er ikke tilgængelig på denne enhed."
                        return
                    }
                    present(.message)
                }
                ShareLink(item:answer) { Label("Del via en anden app",systemImage:"square.and.arrow.up") }
            } label: { Label("Send svar videre",systemImage:"paperplane") }
            .disabled(draft != nil)
            Text(status.isEmpty ? "Kun svarteksten deles. Du vælger modtager og godkender i appen." : status)
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item:$draft) { item in
            LabExternalComposer(draft:item) { result in
                guard draft?.id == item.id else { return }
                status = result
                draft = nil
            }.interactiveDismissDisabled()
        }
        .onChange(of:answer) { _,_ in status = "" }
    }
    private func present(_ route:LabExternalDraft.Route) {
        guard draft == nil, !answer.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        status = ""
        draft = LabExternalDraft(route:route,body:answer)
    }
}
#endif

extension AgentRecord {
    var reviewWarning: String? {
        guard state == .completed else { return nil }
        if let gap = deliveryGap { return gap }
        let sources = LabDeliverySource.sources(currentReceipts, excluding:deletedResults)
        let question = goal.replacingOccurrences(of:#"^Søg på nettet efter "#,with:"",options:.regularExpression)
        if sources.isEmpty, LabSearchIntent.publicQuestion(question),
           answer.range(of:#"\d"#,options:.regularExpression) != nil {
            return "Jeg fandt ingen kilde til tallet. Tjek det med et opslag."
        }
        guard !sources.isEmpty else { return nil }
        if sources.contains(where:{ $0.read && !$0.unmatchedFigures(in:answer).isEmpty }) {
            return "Et tal eller en dato i svaret kunne ikke findes i den angivne kilde."
        }
        let report = FadedEvidence.assess(sources.map { .init(url:$0.url,text:$0.excerpt,read:$0.read) },query:goal)
        if !report.conflicts.isEmpty { return "Kilderne er uenige. Tjek oplysningerne før du bruger dem." }
        if report.unique == 0 { return "Jeg har kun søgeuddrag eller mangler tekst fra siderne." }
        if report.weakMatch { return "Kilderne passer kun delvist til spørgsmålet." }
        return nil
    }
}

struct LabReviewedAnswer: View {
    let item: AgentRecord
    let canSearch: Bool
    let investigate: () -> Void
    var body: some View {
        if let warning = item.reviewWarning {
            Label(warning,systemImage:"exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            if !item.answer.isEmpty {
                DisclosureGroup("Vis ubekræftet svar") {
                    LabAnswer(text:item.answer).textSelection(.enabled).labBubble(own:false)
                }
            }
            if canSearch && !item.hasUncertainChange && !item.goal.isEmpty && item.requiresArtifact != true &&
                item.isSharedExcerpt != true && !item.currentReceipts.contains(where: { $0.tool.hasPrefix("mail_") }) {
                Button("Undersøg nærmere",systemImage:"magnifyingglass",action:investigate)
            }
        } else if !item.answer.isEmpty {
            LabAnswer(text:item.answer).textSelection(.enabled).labBubble(own:false)
        }
    }
}

struct LabDeveloperDeliveries: View {
    @ObservedObject var chat: LabChat
    @State private var selected: UUID?
    var body: some View {
        List {
            let items = chat.rows.filter { $0.state == .completed }
            if items.isEmpty { Text("Der er ingen afsluttede svar i denne samtale.") }
            ForEach(items.reversed(),id:\.id) { item in
                Button(String(item.goal.prefix(100))) { selected = item.id }
            }
        }
        .navigationTitle("Aflevering")
        .sheet(isPresented:Binding(get:{ selected != nil },set:{ if !$0 { selected = nil } })) {
            if let item = chat.rows.first(where:{ $0.id == selected }) {
                LabDeliverySheet(item:item,file:{ chat.file(item,$0) },speak:nil,developer:true).id(item.runID)
            }
        }
    }
}

struct LabDeliveryView: View {
    let item: AgentRecord
    let file: (UUID) -> URL?
    let speak: () -> Void
    @State private var show = false
    var body: some View {
        if item.currentReceipts.contains(where: {
            $0.verified && $0.tool == "document_create" && !item.deletedResults.contains($0.id) && file($0.id) != nil
        }) {
            Button("Åbn dokumenter", systemImage:"doc.on.doc") { show = true }
                .sheet(isPresented:$show) {
                    LabDeliverySheet(item:item,file:file,speak:speak,developer:false).id(item.runID)
                }
        }
    }
}

private struct LabDeliverySheet: View {
    let item: AgentRecord
    let file: (UUID) -> URL?
    let speak: (() -> Void)?
    let developer: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var docs = [LabDeliveryPackage.Document]()
    private var sources: [LabDeliverySource] {
        LabDeliverySource.sources(item.currentReceipts, excluding:item.deletedResults)
    }
    @State private var log = ""
    @State private var status = ""
    @State private var exporting = false
    @State private var output: LabDeliveryFile?
    @State private var type: UTType = .json
    @State private var initialized = false
    @State private var expected = ""
    @State private var forbidden = ""
    private var verification: [String] {
        LabDeliveryPackage.verify(answer:item.answer, documents:docs, expected:expected, forbidden:forbidden)
    }
    @State private var editing: LineEdit?

    struct LineEdit: Identifiable {
        let id = UUID()
        let document: Int
        let line: Int
        var text: String
    }

    var body: some View {
        NavigationStack {
            List {
                if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
                if !item.answer.isEmpty {
                    Section("Svar") {
                        Text(verbatim: item.answer).textSelection(.enabled)
                        Menu("Vælg leverance") {
                            Button("Tekstfil") { export(Data(item.answer.utf8), .plainText) }
                            Button("Billede af svaret") { renderCard() }
                            if let speak { Button("Lyd · læs svaret op") { dismiss(); speak() } }
                        }
                    }
                }
                ForEach(docs.indices, id: \.self) { i in
                    Section("Dokument \(i+1) · arbejdskopi") {
                        DisclosureGroup("Vis gemt original") {
                            Text(verbatim: docs[i].original).textSelection(.enabled)
                        }
                        let lines = docs[i].working.components(separatedBy: "\n")
                        ForEach(lines.indices, id: \.self) { line in
                            Button {
                                editing = LineEdit(document: i, line: line, text: lines[line])
                            } label: {
                                Label { Text(verbatim: lines[line].isEmpty ? "Tom linje" : lines[line]) }
                                icon: { Image(systemName: "pencil") }
                            }
                        }
                        Button("Eksportér arbejdskopi") { export(Data(docs[i].working.utf8), .plainText) }
                    }
                }
                let cited = sources.filter { !$0.citations(in: item.answer).isEmpty }
                if !cited.isEmpty {
                    Section("Linjer med kildehenvisning") {
                        ForEach(cited) { source in
                            Link(destination: source.url) {
                                Text(verbatim: source.citations(in: item.answer).joined(separator: "\n"))
                            }
                            if !source.read {
                                Text("Kun søgeuddrag. Siden er ikke læst.").font(.caption)
                            } else {
                                let absent = source.unmatchedFigures(in:item.answer)
                                if !absent.isEmpty {
                                    Text("Tjek selv · findes ikke i samme form i den læste tekst: " + absent.prefix(6).joined(separator:", "))
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
                sourceSection(true)
                sourceSection(false)
                if developer {
                Section("Samlet aflevering") {
                    Text("Test svar og arbejdskopier samlet. Én tekst pr. linje. Store og små bogstaver tæller. Testkrav og resultater følger med i eksporten.").font(.footnote)
                    TextField("Skal forekomme",text:$expected,axis:.vertical)
                    TextField("Må ikke forekomme",text:$forbidden,axis:.vertical)
                    ForEach(Array(verification.enumerated()), id: \.offset) { row in
                        Label(row.element,systemImage:row.element.hasPrefix("Fejl") ? "exclamationmark.triangle" : "checkmark.circle")
                    }
                    TextField("Manuel testlog (valgfri)", text: $log, axis: .vertical)
                    Text("JSON indeholder svar, evt. tidligere svar, dokumenter før og efter, kildeuddrag og testlog. Kopier og log findes kun her, indtil du eksporterer.")
                        .font(.caption)
                    Button("Eksportér samlet som JSON") { deliver() }
                }
                }
            }
            .navigationTitle(developer ? "Aflevering" : "Dokumenter")
            .toolbar { Button("Luk") { dismiss() } }
            .onAppear {
                guard !initialized else { return }
                initialized = true
                for id in documentIDs {
                    guard let url = file(id), let text = try? String(contentsOf: url, encoding: .utf8) else {
                        status = "Et dokument kunne ikke læses. Samlet eksport er blokeret."
                        continue
                    }
                    docs.append(.init(receipt: id, original: text, working: text))
                }
            }
            .sheet(item: $editing) { edit in
                NavigationStack {
                    TextEditor(text: Binding(get: { editing?.text ?? "" }, set: { editing?.text = $0 }))
                        .padding().navigationTitle("Ret afsnit \(edit.line+1)")
                        .toolbar {
                            Button("Annuller") { editing = nil }
                            Button("Anvend") {
                                guard let change = editing else { return }
                                docs[change.document].replace(line: change.line, with: change.text)
                                editing = nil
                            }
                        }
                }
            }
            .fileExporter(isPresented: $exporting, document: output, contentType: type,
                          defaultFilename: "Aflevering-\(item.id)") { result in
                switch result {
                case .success: status = "Eksporteret"
                case .failure(let error): status = error.localizedDescription
                }
            }
        }
    }

    private var documentIDs: [UUID] {
        item.currentReceipts.filter { $0.verified && $0.tool == "document_create" && !item.deletedResults.contains($0.id) }.map(\.id)
    }

    @ViewBuilder private func sourceSection(_ read: Bool) -> some View {
        let pages = sources.filter { $0.read == read }
        if !pages.isEmpty {
            Section(read ? "Læste sider" : "Søgeresultater") {
                ForEach(pages) { page in
                    Link(destination: page.url) {
                        VStack(alignment: .leading) {
                            Text(verbatim: page.excerpt).lineLimit(5)
                            Text(verbatim: page.url.absoluteString).font(.caption)
                        }
                    }
                }
            }
        }
    }

    private func export(_ data: Data, _ kind: UTType) {
        type = kind
        output = LabDeliveryFile(data)
        exporting = true
    }

    @MainActor private func renderCard() {
        let card = Text(verbatim: item.answer).font(.body).foregroundStyle(.black)
            .frame(width: 540, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .padding(30).background(Color.white)
        let renderer = ImageRenderer(content: card)
        var fits = false
        renderer.render { size, _ in fits = size.height <= 6000 }
        guard fits, let png = renderer.uiImage?.pngData() else {
            status = "Svaret kunne ikke gemmes som ét billede. Vælg tekstfil."
            return
        }
        export(png, .png)
    }

    private func deliver() {
        do {
            guard docs.map(\.receipt) == documentIDs else { throw CocoaError(.fileReadNoSuchFile) }
            var checks = verification
            for doc in docs {
                guard let url = file(doc.receipt), try Data(contentsOf: url) == Data(doc.original.utf8)
                else { throw CocoaError(.fileReadCorruptFile) }
                checks.append("\(doc.receipt) · original matcher gemt fil byte for byte")
            }
            for source in sources where source.read {
                let absent = source.unmatchedFigures(in:item.answer)
                if !absent.isEmpty {
                    checks.append("Tjek tal og datoer ved \(source.id) · ingen direkte tekstmatch for " + absent.prefix(6).joined(separator:", "))
                }
            }
            let package = LabDeliveryPackage(task: item.id, revision: item.revision ?? 0,
                previousAnswer: item.previousAnswer, answer: item.answer, documents: docs,
                sources: sources, checks: checks, manualTestLog: log.isEmpty ? nil : log)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            export(try encoder.encode(package), .json)
        } catch { status = error.localizedDescription }
    }
}

struct LabActionHistory: View {
    let item: AgentRecord
    let file: (UUID) -> URL?

    private static func title(_ step: AgentRecord.WorkItem) -> String {
        switch step.name {
        case "mail_find": return "Søg i Gmail"
        case "mail_read": return "Læs mail"
        case "web_search": return "Søg på nettet"
        case "web_read": return "Læs webside"
        case "source_read", "source_search": return "Gennemgå kilde"
        case "document_create": return "Opret dokument"
        case "memory_search": return "Søg i hukommelsen"
        case "memory_remember": return "Gem i hukommelsen"
        case "calculator": return "Beregn"
        default: return step.role
        }
    }

    private static func status(_ phase: AgentRecord.Stage.Phase) -> (String,String) {
        switch phase {
        case .suggested: return ("Planlagt","circle.dotted")
        case .waiting: return ("Venter","clock")
        case .running: return ("I gang","hourglass")
        case .verified: return ("Bekræftet","checkmark.circle")
        case .unconfirmed: return ("Ikke bekræftet","questionmark.circle")
        case .paused: return ("På pause","pause.circle")
        }
    }

    var body: some View {
        let steps = item.workTimeline
        let count = steps.filter { $0.phase == .verified }.count
        if let plan = item.verifiedPlanProgress, plan.total > 1 {
            ProgressView(value: Double(plan.done), total: Double(plan.total)) {
                Text("Plan · \(plan.done) af \(plan.total) trin bekræftet")
            }
            .accessibilityIdentifier("chat.plan.progress")
        }
        if !steps.isEmpty {
            DisclosureGroup("Handlinger · \(count) af \(steps.count) bekræftet") {
                ForEach(steps) { step in
                    let state = Self.status(step.phase)
                    VStack(alignment: .leading, spacing: 5) {
                        Label(Self.title(step) + " · " + state.0, systemImage:state.1)
                            .accessibilityIdentifier("chat.action." + step.id)
                        if step.phase == .verified || step.phase == .unconfirmed,
                           let r = item.currentReceipts.last(where: { $0.id.uuidString == step.id && !item.deletedResults.contains($0.id) }) {
                            if let ms = r.receivedAtMilliseconds {
                                Text(Date(timeIntervalSince1970:Double(ms)/1000), format:.dateTime.day().month().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if !r.verified && r.changesData {
                                Text("Handlingen kan være udført. Kontrollér resultatet, før du prøver igen.")
                                    .font(.caption)
                            }
                            DisclosureGroup("Se resultat") {
                                Text(verbatim:r.tool).foregroundStyle(.secondary)
                                if r.verified && (r.tool.hasPrefix("catalog_read") || r.tool.hasPrefix("mcp_read") || r.tool == "service_read") {
                                    LabReceiptView(output:r.output)
                                } else {
                                    Text(verbatim:r.output).textSelection(.enabled).privacySensitive()
                                }
                                if r.verified, r.tool == "document_create", let url = file(r.id) {
                                    ShareLink("Del dokument",item:url)
                                }
                            }.font(.caption)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            }.font(.callout).accessibilityIdentifier("chat.actions")
        }
    }
}
#endif

enum FadedEvidence {
    struct Input {
        let url: URL
        let text: String
        let read: Bool
        var published: Date? = nil
    }
    struct Report {
        var unique = 0
        var copies = 0
        var similar = 0
        var pricePairs = [(Int,Int)]()
        var weakMatch = false
        var timeSensitive = false
        var recent = false
        var hosts = Set<String>()
        var repeatedClaim = false
        var differentPrices = false
        var conflicts = [(Int,Int,String)]()
        var summary: String {
            if unique == 0 { return "Kun søgeresultater eller manglende tekst. Ingen læst passage kan bekræfte svaret." }
            var note = unique == 1 ? "Kun én særskilt læst tekst." : "\(unique) forskellige læste tekster. Enighed er ikke bekræftet."
            if hosts.count == 1 && unique > 1 { note += " Kun ét værtsnavn." }
            if repeatedClaim && conflicts.isEmpty { note += " Samme udsagn findes flere steder. Kilderne kan have fælles ophav." }
            if copies > 0 { note += " Gentagne uddrag tæller kun én gang." }
            if similar > 0 { note += " Næsten ens tekster tæller ikke som uafhængige kilder." }
            if !conflicts.isEmpty { note = "Mulig uenighed mellem kilder. Sammenlign uddragene. " + note }
            if differentPrices { note += " Forskellige priser for samme betegnelse. Tjek variant, dato og forhandler." }
            if weakMatch { note += " Ingen direkte træffere på søgeordene i de læste uddrag." }
            if timeSensitive && !recent { note += " Aktualitet er ikke bekræftet. Undlad at kalde oplysningerne aktuelle." }
            return note
        }
    }
    // Compare only bounded, actually read passages. Do not equate different
    // prices, units, dates or negations merely because the boilerplate matches.
    private struct Passage {
        let phrases: Set<String>
        let anchors: [String]
        init(_ text: String) {
            let tokens = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            let guards: Set<String> = ["ikke","ingen","aldrig","uden","kun","nej","not","never","no","without","only","kr","dkk","usd","eur","gb","tb","mg","kg"]
            anchors = tokens.filter { guards.contains($0) || $0.contains(where: \.isNumber) }
            phrases = tokens.count < 16 ? [] : Set((0..<(tokens.count - 3)).map {
                tokens[$0...($0 + 3)].joined(separator: " ")
            })
        }
        func resembles(_ other: Passage) -> Bool {
            guard anchors == other.anchors, phrases.count >= 10, other.phrases.count >= 10 else { return false }
            let common = phrases.intersection(other.phrases).count
            return common * 100 >= 85 * max(phrases.count, other.phrases.count)
        }
    }

    static func assess(_ sources: [Input], query:String = "", now:Date = Date()) -> Report {
        var report = Report()
        func words(_ value:String) -> Set<String> {
            Set(value.lowercased().split(whereSeparator:{ !$0.isLetter && !$0.isNumber }).map(String.init))
        }
        let terms = words(String(query.prefix(700)))
        let topics = terms.filter { $0.count >= 3 }.subtracting(["hvad","hvilke","hvor","hvordan","koster","prisen","find","pris","lige","aktuelle","nyeste","seneste","med","for","kan","jeg","den","det","til","der","som","vil","har","mig","dag","the","price","latest","today","current","what","and","for"])
        var seen = Set<String>()
        var match = false
        report.timeSensitive = !terms.isDisjoint(with:["koster","pris","prisen","priser","seneste","nyeste","aktuel","aktuelle","now","today","latest","current","price"]) || query.lowercased().contains("i dag")
        func related(_ a:String,_ b:String) -> Bool {
            a == b || a.hasSuffix("." + b) || b.hasSuffix("." + a)
        }
        struct Evidence {
            let index: Int
            let host: String
            let sentence: String
            let positive: String
            let negative: Bool
        }
        var rows: [Evidence] = []
        var prices = [String:[(String,Int,Int)]]()
        var passages = [Passage]()
        let pricePattern = try? NSRegularExpression(pattern: #"^([\p{L}\d][\p{L}\d +_-]{3,88}) (koster|costs) ([1-9]\d{0,6}(?:[.,]\d{2})?|[1-9]\d{0,2}(?:\.\d{3}){1,2}(?:,\d{2})?) (kr|dkk|eur|usd|nok|sek)\.?$"#)
        func cents(_ raw:String, danish:Bool) -> Int? {
            let decimal: Character = danish ? "," : "."
            if !danish && raw.contains(",") { return nil }
            let pieces = raw.split(separator:decimal)
            guard (1...2).contains(pieces.count), pieces.count == 1 || pieces[1].count == 2 else { return nil }
            let groups = pieces[0].split(separator:".")
            guard groups.dropFirst().allSatisfy({ $0.count == 3 }),
                  let whole = Int(groups.joined()), whole <= 999999999 else { return nil }
            return whole * 100 + (pieces.count == 2 ? Int(pieces[1]) ?? 0 : 0)
        }
        // Keep original indices for comparison links. A search snippet cannot
        // consume one of the twelve slots for pages actually read.
        for (i, source) in sources.enumerated().lazy.filter({ $0.element.read }).prefix(12) {
            guard var host = source.url.host?.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:".")),
                  !host.isEmpty, source.url.user == nil, source.url.password == nil,
                  ["https","http"].contains(source.url.scheme?.lowercased() ?? "") else { continue }
            let excerpt = String(source.text.prefix(350))
            let key = excerpt.lowercased().split(whereSeparator:\.isWhitespace).joined(separator:" ")
            guard key.contains(where: \.isLetter) else { continue }
            guard seen.insert(key).inserted else { report.copies += 1; continue }
            let passage = Passage(excerpt)
            let similar = passages.contains { passage.resembles($0) }
            if similar { report.similar += 1 }
            else { passages.append(passage); report.unique += 1 }
            if topics.isEmpty || !words(excerpt).isDisjoint(with:topics) {
                match = true
                if !similar, let date = source.published, (0...86400).contains(now.timeIntervalSince(date)) { report.recent = true }
            }
            if host.hasPrefix("www.") { host.removeFirst(4) }
            if !similar { report.hosts.insert(host) }
            guard !excerpt.contains("?"), !excerpt.contains("“"), !excerpt.contains("\"") else { continue }
            for segment in excerpt.components(separatedBy:"\n") {
                let text = segment.lowercased().split(whereSeparator:\.isWhitespace).joined(separator:" ")
                let value = text as NSString
                guard let match = pricePattern?.firstMatch(in:text,range:NSRange(location:0,length:value.length)),
                      let amount = cents(value.substring(with:match.range(at:3)),danish:value.substring(with:match.range(at:2)) == "koster") else { continue }
                let subject = value.substring(with:match.range(at:1))
                guard subject.split(separator:" ").count >= 2 else { continue }
                let currency = value.substring(with:match.range(at:4))
                let key = subject + "|" + (currency == "kr" ? "dkk" : currency)
                if let other = prices[key]?.first(where:{ !related($0.0,host) && $0.1 != amount }) {
                    report.pricePairs.append((other.2,i))
                    report.differentPrices = true
                }
                prices[key,default:[]].append((host,amount,i))
            }
            let lines = String(excerpt.prefix(350)).components(separatedBy: CharacterSet(charactersIn: ".!\n"))
            for line in lines.dropLast() {
                let sentence = line.trimmingCharacters(in: .whitespacesAndNewlines)
                let words = sentence.lowercased().split(whereSeparator:\.isWhitespace).map(String.init)
                guard (4...22).contains(words.count), sentence.count < 240,
                      !sentence.contains(where: { ",:;’\"“”".contains($0) }),
                      words.allSatisfy({ $0.allSatisfy(\.isLetter) }),
                      let verb = words.firstIndex(where: { ["er","is","are","har","has"].contains($0) }),
                      verb > 0, verb + 1 < words.count,
                      words.filter({ ["er","is","are","har","has"].contains($0) }).count == 1,
                      Set(words).isDisjoint(with: ["hvis","if","måske","possibly","kun","only","but","men","eller","or","aldrig","never"]) else { continue }
                let negative = ["ikke","not"].contains(words[verb+1])
                guard words.filter({ $0 == "ikke" || $0 == "not" }).count == (negative ? 1 : 0) else { continue }
                var canonical = words
                if negative { canonical.remove(at:verb+1) }
                guard canonical.count >= 4 else { continue }
                rows.append(Evidence(index:i, host:host, sentence:sentence, positive:canonical.joined(separator:" "), negative:negative))
            }
        }
        report.weakMatch = !match && !topics.isEmpty
        report.repeatedClaim = rows.contains { left in
            rows.contains { right in
                left.positive == right.positive && left.negative == right.negative && !related(left.host,right.host)
            }
        }
        for left in rows where !left.negative {
            guard let right = rows.first(where: { $0.negative && !related($0.host,left.host) && $0.positive == left.positive }),
                  !rows.contains(where: { $0.positive == left.positive && ((related($0.host,left.host) && $0.negative) || (related($0.host,right.host) && !$0.negative)) })
            else { continue }
            if !report.conflicts.contains(where: { $0.0 == left.index && $0.1 == right.index }) {
                report.conflicts.append((left.index,right.index,left.sentence))
            }
        }
        return report
    }
}
