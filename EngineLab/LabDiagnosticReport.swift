import Foundation

/// Deliberately typed rather than redacting a device log. No arbitrary strings,
/// URLs, timestamps, identifiers, localized errors, transcript or file paths.
struct LabDiagnosticReport: Encodable {
    let schema = 1
    let checks: [LabTestProgress.Result]
    let observations: [LabObservation]

    @MainActor init(_ metrics:LabMetrics) {
        checks = metrics.tests
        observations = metrics.rows
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        return try encoder.encode(self)
    }
}

#if canImport(UIKit)
import SwiftUI
import UniformTypeIdentifiers

private struct LabReportDocument: FileDocument, Identifiable {
    static let readableContentTypes: [UTType] = [.json]
    let id = UUID()
    let bytes: Data
    init(_ bytes:Data) { self.bytes = bytes }
    init(configuration:ReadConfiguration) throws {
        throw CocoaError(.fileReadUnsupportedScheme)
    }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents:bytes)
    }
}

@MainActor struct LabReportPanel: View {
    @ObservedObject private var metrics = LabMetrics.shared
    @State private var document: LabReportDocument?
    @State private var clear = false
    @State private var failed = false
    let running: Bool
    let onClear: () -> Void

    var body: some View {
        Section {
            Button("Gennemse fejlrapport",systemImage:"doc.text.magnifyingglass") {
                do { document = try LabReportDocument(LabDiagnosticReport(metrics).encoded()) }
                catch { failed = true }
            }.disabled(disabled)
            Button("Ryd målinger",systemImage:"trash",role:.destructive) { clear = true }
                .disabled(disabled)
            if failed { Text("Rapporten kunne ikke oprettes. Målingerne er bevaret.").foregroundStyle(.orange) }
        } header: {
            Text("Fejlrapport")
        } footer: {
            Text("Seneste test og op til 30 målinger i hukommelsen. De ryddes ved botskift eller lukning af processen. Ingen automatisk deling.")
        }
        .sheet(item:$document) { LabReportPreview(document:$0) }
        .confirmationDialog("Ryd målinger og sidste test?",isPresented:$clear,titleVisibility:.visible) {
            Button("Ryd målinger",role:.destructive) { metrics.clear(); onClear() }
            Button("Annuller",role:.cancel) {}
        } message: { Text("Dette påvirker ikke samtaler, modeller eller allerede gemte rapporter.") }
    }

    private var disabled: Bool {
        running || metrics.sampling || (metrics.rows.isEmpty && metrics.tests.isEmpty)
    }
}

@MainActor private struct LabReportPreview: View {
    let document: LabReportDocument
    @Environment(\.dismiss) private var dismiss
    @State private var exporting = false
    @State private var status = ""
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Text("Rapporten indeholder teststatus, motortyper, tider, RAM og faste fejlkoder. Ingen beskeder, lyd, kontonavne, nøgler eller filnavne.")
                        .font(.subheadline)
                    Text("Vælg På min iPhone for at beholde filen lokalt.").foregroundStyle(.secondary)
                    Button("Gem JSON i Filer",systemImage:"square.and.arrow.down") {
                        status = ""
                        exporting = true
                    }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                    if !status.isEmpty { Text(status).font(.footnote) }
                    Text(verbatim:String(decoding:document.bytes,as:UTF8.self))
                        .font(.caption.monospaced()).textSelection(.enabled)
                        .padding().frame(maxWidth:.infinity,alignment:.leading)
                        .background(.thinMaterial,in:RoundedRectangle(cornerRadius:16))
                }.padding()
            }
            .navigationTitle("Fejlrapport")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Luk") { dismiss() } } }
        }
        .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"FadedAI-Test-rapport") { result in
            switch result {
            case .success: status = "Rapporten er gemt."
            case .failure: status = "Rapporten blev ikke gemt."
            }
        }
    }
}
#endif
