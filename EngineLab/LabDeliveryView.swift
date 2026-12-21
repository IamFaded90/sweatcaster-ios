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

    static func sources(_ receipts: [AgentReceipt]) -> [Self] {
        var result = [Self]()
        for r in receipts where r.verified && ["web_read", "web_search"].contains(r.tool) {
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

struct LabDeliveryView: View {
    let item: AgentRecord
    let file: (UUID) -> URL?
    let speak: () -> Void
    @State private var show = false

    var body: some View {
        if !item.answer.isEmpty || item.currentReceipts.contains(where: {
            $0.verified && ["document_create","web_read","web_search"].contains($0.tool)
        }) {
            Button("Dokumenter, kilder og eksport", systemImage: "doc.on.doc") { show = true }
                .sheet(isPresented: $show) {
                    LabDeliverySheet(item: item, file: file, speak: speak)
                        .id(item.runID)
                }
        }
    }
}

private struct LabDeliverySheet: View {
    let item: AgentRecord
    let file: (UUID) -> URL?
    let speak: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var docs = [LabDeliveryPackage.Document]()
    @State private var sources = [LabDeliverySource]()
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
                            Button("Lyd · læs svaret op") { dismiss(); speak() }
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
                        }
                    }
                }
                sourceSection(true)
                sourceSection(false)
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
            .navigationTitle("Aflevering")
            .toolbar { Button("Luk") { dismiss() } }
            .onAppear {
                guard !initialized else { return }
                initialized = true
                sources = LabDeliverySource.sources(item.currentReceipts)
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
