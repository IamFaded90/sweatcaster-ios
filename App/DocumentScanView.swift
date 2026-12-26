import PhotosUI
import SwiftUI
import UIKit
import VisionKit

@MainActor struct DocumentScanView: View {
    let bot: VillageBot
    let model: String
    @State private var picks: [PhotosPickerItem] = []
    @State private var scanner = false
    @State private var camera = false
    @State private var result: DocumentScanNative.Result?
    @State private var title = "Mit dokument"
    @State private var records: [ScanDocument.Record] = []
    @State private var savedID: UUID?
    @State private var reviewingPDF = false
    @State private var busy = false
    @State private var operation: Task<Void, Never>?
    @State private var notice: String?
    @State private var followUp = false
    @Environment(\.dismiss) private var dismiss
    private var store: ScanDocument.Store { .init(botID: bot.id) }
    var body: some View {
        NavigationStack {
            List {
                Section("Papir og QR · på iPhone") {
                    Button("Scan papir eller kvittering", systemImage: "doc.viewfinder") { scanner = true }.frame(minHeight: 44).disabled(busy || !VNDocumentCameraViewController.isSupported)
                    Button("Fotografér QR-kode", systemImage: "qrcode.viewfinder") { camera = true }.frame(minHeight: 44).disabled(busy || !UIImagePickerController.isSourceTypeAvailable(.camera))
                    PhotosPicker(selection: $picks, maxSelectionCount: 10, matching: .images) { Label("Vælg fotos · højst 10 sider", systemImage: "photo.on.rectangle") }.frame(minHeight: 44).disabled(busy)
                    Text("Scanner, tekstanalyse og PDF foregår lokalt. Kontrollér især beløb, navne og datoer i den genkendte tekst.").font(.caption).foregroundStyle(.secondary)
                    if busy { ProgressView("Læser sider og bygger PDF…"); Button("Stop") { operation?.cancel() }.frame(minHeight: 44) }
                    if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                }.museRowSurface()
                if let result {
                    Section("Gennemgå dokumentet") {
                        VStack(alignment: .leading, spacing: 6) {
                            FadedFieldLabel("Dokumentets titel")
                            if savedID != nil { Text(verbatim: title).font(.headline) }
                            else {
                                TextField("Dokumentets titel", text: $title, axis: .vertical)
                                    .lineLimit(1...3).textFieldStyle(.fadedTask).disabled(busy)
                                if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    FadedDetailText("Skriv en titel, så du kan gemme PDF’en.")
                                } else if title.count > 160 {
                                    FadedDetailText("Forkort titlen til højst 160 tegn. Den er nu \(title.count) tegn.")
                                }
                            }
                        }
                        if let first = result.pages.first, let image = UIImage(data: first.photo) { Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Første scannede side") }
                        MusePanel("Genkendt tekst · \(result.pages.count) sider", icon: "photo") { Text(result.text).textSelection(.enabled) }
                        ForEach(Array(ScanDocument.amounts(in: result.text).enumerated()), id: \.offset) { _, amount in
                            VStack(alignment: .leading, spacing: 4) { Text("Muligt totalbeløb: \(amount.value)").font(.headline); Text("“\(amount.quote)”").font(.caption) }
                        }
                        ForEach(result.codes, id: \.self) { code in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(code).textSelection(.enabled)
                                if let url = ScanDocument.qrURL(code) { Link("Åbn \(url.host ?? "linket")", destination: url).frame(minHeight: 44) }
                            }
                        }
                        Button(savedID == nil ? "Se hele PDF’en før du gemmer" : "PDF gemt",
                               systemImage: savedID == nil ? "doc.text.magnifyingglass" : "checkmark.circle") { reviewingPDF = true }
                            .frame(minHeight: 44).disabled(busy || savedID != nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 160)
                        if let savedID { ShareLink(item: store.file(savedID)) { Label("Del PDF", systemImage: "square.and.arrow.up") }.frame(minHeight: 44) }
                        Button("Noter og opfølgning fra teksten", systemImage: "square.and.pencil") { followUp = true }.frame(minHeight: 44).disabled(busy || result.text.count > 6_000)
                        if result.text.count > 6_000 { Text("Vælg og del et kortere tekstuddrag til opfølgning.").font(.caption) }
                    }.museRowSurface()
                }
                Section("Gemte scanninger") {
                    ForEach(records) { record in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(record.title).font(.headline)
                            Text("\(record.pages) sider · \(record.created.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                            HStack {
                                ShareLink(item: store.file(record.id)) { Label("PDF", systemImage: "square.and.arrow.up") }
                                Spacer()
                                Button("Brug hos \(bot.name)", systemImage: "doc.text.magnifyingglass") { attach(record) }.disabled(busy)
                            }.frame(minHeight: 44)
                        }.swipeActions { Button("Slet PDF og tekst", role: .destructive) { do { try store.remove(record.id); if savedID == record.id { savedID = nil }; records = try store.load() } catch { notice = error.localizedDescription } }.disabled(busy) }
                    }
                }.museRowSurface()
            }.musePageSurface()
                .navigationTitle("Scan og gem").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Luk") { dismiss() } }
                .onAppear { do { records = try store.load() } catch { notice = error.localizedDescription } }
                .onDisappear { operation?.cancel() }
                .onChange(of: picks) { _, selected in
                    guard !selected.isEmpty, !busy else { return }; busy = true; notice = nil
                    operation = Task {
                        defer { busy = false }
                        do {
                            var photos: [Data] = []
                            for item in selected { guard let bytes = try await item.loadTransferable(type: Data.self) else { throw ScanDocument.Failure.format }; photos.append(try CameraGuideImage.normalize(bytes)) }
                            let prepared = try await DocumentScanNative.prepare(photos); try Task.checkCancellation()
                            result = prepared; savedID = nil; title = suggestedTitle; picks = []
                        } catch { if !Task.isCancelled { notice = error.localizedDescription } }
                    }
                }
                .sheet(isPresented: $scanner) { DocumentScanCamera { response in do { prepare(try response.get()) } catch { notice = error.localizedDescription } } }
                .sheet(isPresented: $camera) { CameraGuideCapture(captured: { prepare([$0]) }, failed: { notice = $0 }) }
                .sheet(isPresented: $reviewingPDF) {
                    if let result {
                        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let pages = result.pages.count == 1 ? "1 side" : "\(result.pages.count) sider"
                        LocalSavePreview(title: "Gennemgå PDF", scope: "\(pages) · \(name)\nPDF og genkendt tekst gemmes under Gemte scanninger på denne iPhone.",
                                         action: "Gem søgbar PDF", approve: { try save(result, name: name) }) {
                            AssistantPDFPreview(data: result.pdf)
                        }
                    }
                }
                .sheet(isPresented: $followUp) { if let result { CaptureReviewView(bot: bot, model: model, initial: result.text, initialSource: title) } }
        }
    }
    private var suggestedTitle: String {
        let text = result?.pages.first?.lines.first?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "Mit dokument" : String(text.prefix(160))
    }
    private func prepare(_ photos: [Data]) {
        guard !busy else { return }; busy = true; notice = nil
        operation = Task { defer { busy = false }; do {
            let prepared = try await DocumentScanNative.prepare(photos); try Task.checkCancellation()
            result = prepared; savedID = nil; title = suggestedTitle
        } catch { if !Task.isCancelled { notice = error.localizedDescription } } }
    }
    private func save(_ reviewed: DocumentScanNative.Result, name: String) throws {
        guard !busy, savedID == nil, result?.pdf == reviewed.pdf,
              title.trimmingCharacters(in: .whitespacesAndNewlines) == name else { throw CreativeProject.ReviewError.changed }
        let record = ScanDocument.Record(title: name, text: reviewed.text, pages: reviewed.pages.count, totals: ScanDocument.amounts(in: reviewed.text))
        try store.save(record, pdf: reviewed.pdf)
        savedID = record.id
        do {
            records = try store.load()
            notice = "Den søgbare PDF og kildekopien er gemt på telefonen."
        } catch { notice = "PDF’en er gemt. Åbn scanningerne igen for at opdatere listen." }
    }
    private func attach(_ record: ScanDocument.Record) {
        busy = true; notice = nil
        operation = Task { defer { busy = false }; do {
            let file = store.file(record.id)
            let worker = Task.detached(priority: .userInitiated) { try AgentDocumentIndex.ingest(file) }
            let document = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            let named = AgentDocument(id: document.id, name: record.title + ".pdf", model: document.model, passages: document.passages)
            try AgentDocumentLibrary(botID: bot.id).add(named)
            notice = "PDF’en er tilføjet agentens dokumentbibliotek. Vælg den under Dokumenter i chatten."
        } catch { if !Task.isCancelled { notice = error.localizedDescription } } }
    }
}

@MainActor struct DocumentScanEntry: View {
    @State private var showing = false
    @AppStorage(AppStorageKeys.phoneModel) private var model = "apple"
    var body: some View {
        FadedSecondaryButton("Scan og gem", icon: "doc.viewfinder") { showing = true }
            .sheet(isPresented: $showing) {
                let bots = ((try? MigratedAppData.shared.loadBots().get()) ?? []).filter { $0.id != VillageBot.lumiID }
                if let bot = bots.first(where: { $0.name.caseInsensitiveCompare("Adam") == .orderedSame }) ?? bots.first { DocumentScanView(bot: bot, model: model) }
                else { Text("Opret en agent i Landsbyen først.").padding() }
            }
    }
}
