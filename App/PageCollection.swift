import SwiftUI
import UniformTypeIdentifiers

// Independent local snapshot per Pages owner. No API or agent context.
struct PageCSV: Sendable {
    struct Entry: Identifiable, Sendable {
        let id: Int
        let fields: [String]
        let name: String
        let setName: String
        let number: String
        let quantity: Int
        let price: String
        let currency: String
    }
    let headers: [String]
    let entries: [Entry]
    let skipped: Int
    let repeated: Int
    let priceHeader: String?
    let total: Int

    enum Issue: LocalizedError {
        case format, empty, size, changed
        var errorDescription: String? {
            switch self {
            case .format: "Tjek CSV-filen. Den skal være UTF-8 og have Category, Product Name og Quantity. Tjek også anførselstegn og antal felter."
            case .empty: "Ingen matchende rækker med positivt antal uden for ønskelisten."
            case .size: "Vælg en mindre eksport. Maks. 8 MB, 25.000 rækker og 100 kolonner."
            case .changed: "Samlingen er ændret. Åbn den igen før import."
            }
        }
    }

    static func read(_ url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let chunk = try file.read(upToCount: 65536), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= 8_000_000 else { throw Issue.size }
        }
        return data
    }

    init(_ data: Data, pokemon: Bool) throws {
        guard var text = String(data: data, encoding: .utf8) else { throw Issue.format }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        let first = text.prefix { !$0.isNewline }
        let separator: Character = first.filter { $0 == ";" }.count > first.filter { $0 == "," }.count ? ";" : ","
        var rows = [[String]](), row = [String](), field = ""
        var quoted = false, closed = false
        text.append("\n")
        for ch in text {
            if quoted {
                if ch == "\"" { quoted = false; closed = true }
                else { field.append(ch) }
            } else if ch == "\"" {
                guard closed || field.isEmpty else { throw Issue.format }
                if closed { field.append(ch) }
                quoted = true
                closed = false
            } else if ch == separator || ch.isNewline {
                row.append(field)
                guard row.count <= 100 else { throw Issue.size }
                field = ""
                closed = false
                if ch.isNewline {
                    if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                    row = []
                    guard rows.count <= 25_001 else { throw Issue.size }
                }
            } else {
                guard !closed else { throw Issue.format }
                field.append(ch)
            }
        }
        guard !quoted, let head = rows.first else { throw Issue.format }
        let keys = head.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard Set(keys).count == keys.count, !keys.contains(""),
              ["category","product name","quantity"].allSatisfy({ keys.contains($0) }) else { throw Issue.format }
        let prices = keys.indices.filter { keys[$0] == "market price" || keys[$0].hasPrefix("market price (") }
        let index = prices.count == 1 ? prices.first : nil
        headers = head
        priceHeader = index.map { head[$0] }
        var results = [Entry](), seen = Set<[String]>(), repeats = 0, count = 0
        for (i, fields) in rows.dropFirst().enumerated() {
            guard fields.count == keys.count else { throw Issue.format }
            func get(_ key: String) -> String {
                guard let j = keys.firstIndex(of: key) else { return "" }
                return fields[j].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let category = get("category").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            guard !pokemon || ["pokemon","pokemon tcg","pokemon cards"].contains(category),
                  ["","false","no","0","nej"].contains(get("watchlist").lowercased()),
                  !get("product name").isEmpty, let q = Int(get("quantity")), q > 0 else { continue }
            guard count <= Int.max - q else { throw Issue.format }
            count += q
            if !seen.insert(fields).inserted { repeats += 1 }
            results.append(Entry(id: i, fields: fields, name: get("product name"), setName: get("set"),
                                 number: get("card number"), quantity: q,
                                 price: index.map { fields[$0].trimmingCharacters(in: .whitespacesAndNewlines) } ?? "",
                                 currency: get("currency")))
        }
        guard !results.isEmpty else { throw Issue.empty }
        total = count
        skipped = rows.count - 1 - results.count
        repeated = repeats
        entries = results
    }
}

actor PageCollectionFiles {
    static let shared = PageCollectionFiles()
    private func location(_ owner: UUID) throws -> URL {
        var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true).appendingPathComponent("PagesCollections", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try dir.setResourceValues(flags)
        return dir.appendingPathComponent(owner.uuidString + ".csv")
    }
    func load(_ owner: UUID) throws -> Data? {
        let file = try location(owner)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try Data(contentsOf: file)
    }
    func remove(_ id: UUID) throws {
        let url = try location(id)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    func save(_ data: Data, owner: UUID, replacing previous: Data?) throws {
        guard try load(owner) == previous else { throw PageCSV.Issue.changed }
        try data.write(to: location(owner), options: [.atomic, .completeFileProtection])
    }
}

@MainActor struct PageCollectionView: View {
    let page: AssistantPage
    let layout: AssistantPage.CollectionLayout
    @Environment(\.fadedPalette) private var palette
    @State private var saved: Data?
    @State private var current: PageCSV?
    @State private var preview: PageCSV?
    @State private var candidate: Data?
    @State private var picking = false
    @State private var busy = true
    @State private var issue: String?
    @State private var query = ""
    @State private var selectedSet = ""
    @State private var selected: PageCSV.Entry?
    @ScaledMetric private var width: CGFloat = 142

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let issue { Label(issue, systemImage: "exclamationmark.triangle").font(.callout) }
            if busy { ProgressView() }
            if let items = preview ?? current {
                if layout.style == .pixel {
                    Text("Pixelmønstre · ikke kortfotos").font(.caption).foregroundStyle(palette.secondary)
                }
                if preview != nil {
                    Label("Forhåndsvisning · ikke gemt", systemImage: "eye").font(.headline)
                    Text("Hele CSV-filen gemmes på denne iPhone, også skjulte rækker og ekstra felter. En ny fil erstatter denne sides tidligere import.").font(.footnote)
                    if candidate == saved { Text("Denne fil er allerede gemt.") }
                    HStack {
                        Button(saved == nil ? "Gem lokalt" : "Erstat import") { confirm() }
                            .buttonStyle(.borderedProminent).disabled(candidate == saved)
                        Button("Annuller") { clearPreview() }.buttonStyle(.bordered)
                    }.disabled(busy)
                }
                HStack(spacing: 22) {
                    metric("Antal", items.total)
                    metric("Rækker", items.entries.count)
                    metric("Sæt", Set(items.entries.map(\.setName).filter { !$0.isEmpty }).count)
                }
                Text("Collectr · CSV · ingen livepriser").font(.caption.bold()).foregroundStyle(palette.cyan)
                if let title = items.priceHeader {
                    Text(title.lowercased() == "market price" ? "Market Price · prisdato ikke angivet" : title).font(.caption)
                }
                Text(layout.scope == .pokemon ? "Pokémon · hele samlingen" : "Alle kategorier · hele samlingen").font(.caption)
                if items.skipped > 0 { Text("\(items.skipped) udeladt fra visningen pga. kategori, ønskeliste, navn eller antal.") }
                if items.repeated > 0 { Label("\(items.repeated) gentagne rækker i filen er medregnet. Kontrollér originalen.", systemImage: "exclamationmark.triangle") }
                HStack {
                    TextField("Søg i samlingen", text: $query).textFieldStyle(.roundedBorder)
                    Menu {
                        Button("Alle sæt") { selectedSet = "" }
                        ForEach(Array(Set(items.entries.map(\.setName))).sorted().filter { !$0.isEmpty }, id: \.self) { name in
                            Button(name) { selectedSet = name }
                        }
                    } label: { Label(selectedSet.isEmpty ? "Sæt" : selectedSet, systemImage: "line.3.horizontal.decrease.circle").lineLimit(1) }
                }
                let results = items.entries.filter { item in
                    (selectedSet.isEmpty || item.setName == selectedSet) &&
                    (query.isEmpty || item.fields.contains { $0.localizedCaseInsensitiveContains(query) })
                }
                if results.isEmpty { Text("Ingen match. Prøv et andet sæt eller søgeord.") }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: width), spacing: 12)], spacing: 12) {
                    ForEach(results) { item in
                        Button { selected = item } label: { tile(item) }.buttonStyle(MusePress())
                    }
                }
            } else if !busy {
                Label("Vælg en Collectr-eksport fra Filer", systemImage: "rectangle.stack")
                Text("Du ser indholdet, før noget gemmes. Kun på din iPhone.").font(.footnote)
            }
            if preview == nil {
                Button { picking = true } label: {
                    Label(current == nil ? "Vælg CSV" : "Læs ny CSV", systemImage: "folder")
                }.buttonStyle(.bordered).disabled(busy)
            }
        }
        .task {
            do {
                let data = try await PageCollectionFiles.shared.load(page.instanceID)
                if let data {
                    let parsed = try await parse(data)
                    saved = data
                    current = parsed
                }
            } catch { issue = "Kunne ikke åbne den lokale kopi." }
            busy = false
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .delimitedText]) { result in
            guard case .success(let url) = result else { return }
            busy = true
            issue = nil
            Task {
                defer { busy = false }
                do {
                    let data = try await Task.detached { try PageCSV.read(url) }.value
                    let parsed = try await parse(data)
                    query = ""; selectedSet = ""
                    candidate = data; preview = parsed
                } catch { issue = (error as? PageCSV.Issue)?.errorDescription ?? "Filen kunne ikke læses." }
            }
        }
        .sheet(item: $selected) { item in
            NavigationStack {
                List {
                    if let items = preview ?? current {
                        ForEach(items.headers.indices, id: \.self) { i in
                            VStack(alignment: .leading) {
                                Text(verbatim: items.headers[i]).font(.caption).foregroundStyle(palette.cyan)
                                Text(verbatim: item.fields[i].isEmpty ? "Ikke angivet" : item.fields[i]).textSelection(.enabled)
                            }.listRowBackground(palette.card)
                        }
                    }
                }.scrollContentBackground(.hidden).background { FadedBackground(variant: .pages) }
                .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Luk") { selected = nil } }
            }
        }
    }

    private func parse(_ data: Data) async throws -> PageCSV {
        let pokemon = layout.scope == .pokemon
        return try await Task.detached { try PageCSV(data, pokemon: pokemon) }.value
    }

    private func clearPreview() {
        candidate = nil; preview = nil; query = ""; selectedSet = ""
    }

    private func confirm() {
        guard let candidate, let preview, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let latest = try await AssistantPageStore.shared.get(id: page.id, owner: page.owner)
                guard latest.instanceID == page.instanceID, latest.version == page.version else { throw PageCSV.Issue.changed }
                try await PageCollectionFiles.shared.save(candidate, owner: page.instanceID, replacing: saved)
                current = preview; saved = candidate; issue = nil; clearPreview()
            } catch { issue = (error as? PageCSV.Issue)?.errorDescription ?? "Kunne ikke gemme samlingen." }
        }
    }

    private func metric(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading) {
            Text(value.formatted()).font(.title2.bold().monospacedDigit())
            Text(title).font(.caption).foregroundStyle(palette.secondary)
        }
    }

    private func tile(_ item: PageCSV.Entry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                if layout.style == .pixel {
                    // Decorative mosaic from the name, never a purported card scan.
                    let seed = item.name.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) }
                    Canvas { context, size in
                        let step = floor(min(size.width / 11, size.height / 9))
                        for y in 0..<7 {
                            for x in 0..<4 where (seed >> (y * 4 + x)) & 1 == 1 || x == 3 && y == 3 {
                                for col in Set([x, 6 - x]) {
                                    let rect = CGRect(x: floor(size.width / 2) + (CGFloat(col) - 3.5) * step,
                                                      y: step * CGFloat(y + 1), width: step, height: step)
                                    context.fill(Path(rect), with: .color(y < 3 ? .cyan : .mint))
                                }
                            }
                        }
                    }.frame(height: 90).background(Color.indigo.opacity(0.35)).accessibilityHidden(true)
                }
                Text("×\(item.quantity)").font(.caption.bold().monospaced()).padding(4)
                    .background(palette.raised, in: .capsule)
            }
            Text(verbatim: item.name).font(.headline).lineLimit(2)
            Text(verbatim: [item.setName, item.number].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(palette.secondary).lineLimit(2)
            Text(verbatim: item.price.isEmpty ? "Pris ukendt" : item.price + (item.currency.isEmpty ? " · valuta ikke særskilt angivet" : " " + item.currency))
                .font(.caption.bold()).foregroundStyle(palette.cyan)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.card, in: RoundedRectangle(cornerRadius: layout.style == .pixel ? 6 : 16))
    }
}
