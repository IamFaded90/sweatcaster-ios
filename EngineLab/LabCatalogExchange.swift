#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UniformTypeIdentifiers

private struct LabCatalogDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let bytes:Data
    init(_ package: LabCatalogPackage) throws {
        bytes = try JSONEncoder().encode(package)
        _ = try LabCatalogPackage.parse(bytes)
    }
    init(configuration:ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw DirectError.invalid }
        _ = try LabCatalogPackage.parse(data)
        bytes = data
    }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:bytes) }
}

@MainActor struct LabCatalogExchange:View {
    let owner:UUID
    @Environment(\.dismiss) private var dismiss
    @State private var choices = [LabCatalogPackage.Service]()
    @State private var exporting = Set<String>()
    @State private var showImport = false
    @State private var showExport = false
    @State private var output:LabCatalogDocument?
    @State private var incoming:LabCatalogPackage?
    @State private var notice = ""

    var body:some View {
        NavigationStack {
            List {
                Section {
                    Button { showImport = true } label: { Label("Vælg JSON fra Filer",systemImage:"square.and.arrow.down") }
                    if let package = incoming {
                        ForEach(package.services) { service in detail(service) }
                        Button("Gem \(package.services.count) forslag til denne bot") {
                            do {
                                let count = try LabCatalogStore.merge(package,owner:owner)
                                notice = "\(count) nye eller ændrede forslag. Tilslut dem i Forbindelser."
                                incoming = nil
                                choices = try LabCatalogStore.exports(owner:owner)
                            } catch { notice = "Kunne ikke gemme. Højst 40 forslag." }
                        }.disabled(package.services.isEmpty)
                        Button("Forkast",role:.cancel) { incoming = nil }
                    }
                } header: {
                    Text("Fra FadedAI på PC")
                } footer: {
                    Text("Filen tilføjer kun forslag. Ingen kontakt til serverne, før du selv vælger Test og gem. Åbn kun en fil, du stoler på.")
                }
                if !notice.isEmpty { Text(notice).font(.callout) }
                if !choices.isEmpty {
                    Section {
                        ForEach(choices) { service in
                            Toggle(isOn:Binding(get:{ exporting.contains(service.id) },set:{ include in
                                if include { exporting.insert(service.id) } else { exporting.remove(service.id) }
                            })) { detail(service) }
                        }
                        Button("Eksportér valgte som JSON") {
                            do {
                                let selected = choices.filter { exporting.contains($0.id) }
                                output = try LabCatalogDocument(.init(services:selected))
                                showExport = true
                            } catch { notice = "Kunne ikke danne filen." }
                        }.disabled(exporting.isEmpty || exporting.count > 40)
                    } header: {
                        Text("Del opsætning")
                    } footer: {
                        Text("Kun viste navne, typer og adresser deles. Kontrollér, at der ingen private oplysninger er i dem. Nøgler, konti og tilladelser følger aldrig med.")
                    }
                }
            }
            .navigationTitle("Flyt opsætning").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Luk") { dismiss() } } }
            .onAppear {
                do { choices = try LabCatalogStore.exports(owner:owner) }
                catch { notice = "Kunne ikke læse forbindelser." }
            }
            .fileImporter(isPresented:$showImport,allowedContentTypes:[.json]) { result in
                incoming = nil
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let handle = try FileHandle(forReadingFrom:url)
                    defer { try? handle.close() }
                    let data = try handle.read(upToCount:131073) ?? Data()
                    incoming = try LabCatalogPackage.parse(data)
                    notice = ""
                } catch { notice = "Ikke en gyldig FadedAI-opsætning. Kontrollér format og HTTPS-adresser." }
            }
            .fileExporter(isPresented:$showExport,document:output,contentType:.json,defaultFilename:"FadedAI-services") { result in
                switch result {
                case .success: notice = "Opsætning gemt."
                case .failure: notice = "Opsætningen blev ikke gemt."
                }
                exporting = []; output = nil
            }
        }
    }

    private func detail(_ service:LabCatalogPackage.Service) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(service.name + " · " + service.kind.rawValue).font(.headline)
            Text(service.url).font(.caption.monospaced()).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}
#endif
