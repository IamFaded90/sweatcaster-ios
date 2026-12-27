import CryptoKit
import ImageIO
import UIKit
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
    func remove(_ id: UUID) async throws {
        try? await CardCatalog.shared.clear(id)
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
    @State private var imageRevision = 0
    @State private var selected: PageCSV.Entry?
    @ScaledMetric private var width: CGFloat = 142

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let issue { Label(issue, systemImage: "exclamationmark.triangle").font(.callout) }
            if busy { ProgressView() }
            if let items = preview ?? current {
                if layout.style == .pixel {
                    Text("Tryk på et kort for at vælge billede").font(.caption).foregroundStyle(palette.secondary)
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
                        if preview == nil {
                            CardImagePicker(input: CardLookup(item, headers: items.headers, page: page.instanceID),
                                            page: page.instanceID, revision: $imageRevision)
                        }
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
                if preview == nil, let current {
                    let lookup = CardLookup(item, headers: current.headers, page: page.instanceID)
                    CatalogFace(key: lookup.key, page: page.instanceID, revision: imageRevision)
                        .padding(.top, 22)
                } else {
                    Text("Forhåndsvisning").font(.caption).frame(maxWidth: .infinity, minHeight: 65)
                }
                Text("×\(item.quantity)").font(.caption.bold().monospaced()).padding(4)
                    .background(palette.raised, in: .capsule)
            }
            Text(verbatim: item.name).font(layout.style == .pixel ? .headline.monospaced() : .headline).lineLimit(2)
            Text(verbatim: [item.setName, item.number].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(palette.secondary).lineLimit(2)
            Text(verbatim: item.price.isEmpty ? "Pris ukendt" : item.price + (item.currency.isEmpty ? " · valuta ikke særskilt angivet" : " " + item.currency))
                .font(.caption.bold()).foregroundStyle(palette.cyan)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.card, in: RoundedRectangle(cornerRadius: layout.style == .pixel ? 6 : 16))
            .overlay {
                if layout.style == .pixel {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(palette.cyan.opacity(0.35), lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct CardLookup: Sendable {
    let key: String
    let language: String
    let setID: String
    let setName: String
    let number: String
    let variant: String
    init(_ item: PageCSV.Entry, headers: [String], page: UUID) {
        func field(_ names: String...) -> String {
            guard let index = headers.firstIndex(where: { names.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }) else { return "" }
            return item.fields[index].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let raw = field("language", "card language").lowercased()
        switch raw {
        case "en","english","engelsk","eng": language = "en"
        case "ja","jp","jpn","japanese","japansk","日本語": language = "ja"
        default: language = raw.isEmpty ? "" : "unsupported"
        }
        setID = field("tcgdex set id","set id")
        setName = item.setName
        number = item.number
        variant = field("variance","variant","finish")
        // Identical imported rows can share a selection. The hash never leaves the device.
        let bytes = (try? JSONEncoder().encode([page.uuidString] + headers + item.fields)) ?? Data(UUID().uuidString.utf8)
        key = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

private struct CatalogChoice: Codable, Sendable {
    let id: String
    let name: String
    let language: String
    let source: String
    let referenceOnly: Bool
}

private final class BlockCatalogRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URL,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

private actor CardCatalog {
    static let shared = CardCatalog()
    private struct Series: Decodable { let id: String; let name: String }
    private struct Card: Decodable {
        let id: String
        let localId: String
        let name: String
        let set: Series
        let image: String?
        let variants: [String: Bool]?
    }
    enum Failure: LocalizedError {
        case identity, image, limit
        var errorDescription: String? {
            switch self {
            case .identity: "Sprog, sæt og kortnummer giver ikke ét sikkert match."
            case .image: "Intet verificeret billede i kataloget."
            case .limit: "Svaret er for stort eller har et ukendt format."
            }
        }
    }
    private let network: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 7
        config.timeoutIntervalForResource = 12
        return URLSession(configuration: config, delegate: BlockCatalogRedirect(), delegateQueue: nil)
    }()

    private func fetch(_ address: String, image: Bool = false) async throws -> Data {
        guard let url = URL(string: address), url.scheme == "https",
              url.host == (image ? "assets.tcgdex.net" : "api.tcgdex.net"),
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil else { throw Failure.identity }
        let (bytes, response) = try await network.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == url, http.mimeType == (image ? "image/png" : "application/json") else {
            throw image ? Failure.image : Failure.identity
        }
        let limit = image ? 1_000_000 : 600_000
        guard response.expectedContentLength <= limit else { throw Failure.limit }
        var result = Data()
        for try await byte in bytes {
            guard result.count < limit else { throw Failure.limit }
            result.append(byte)
        }
        return result
    }

    func lookup(_ input: CardLookup, language: String) async throws -> (CatalogChoice, Data) {
        guard ["en","ja"].contains(language), input.language.isEmpty || input.language == language,
              input.number.range(of: #"^[A-Za-z0-9-]{1,14}$"#, options: .regularExpression) != nil,
              !input.setID.isEmpty || !input.setName.isEmpty else { throw Failure.identity }
        let api = "https://api.tcgdex.net/v2/" + language + "/sets"
        // Resolve names on device, never place the CSV's set, name or notes in a URL.
        let series = try JSONDecoder().decode([Series].self, from: try await fetch(api))
        let matches = series.filter {
            input.setID.isEmpty ? $0.name.caseInsensitiveCompare(input.setName) == .orderedSame :
                $0.id.caseInsensitiveCompare(input.setID) == .orderedSame
        }
        guard matches.count == 1, let match = matches.first,
              input.setName.isEmpty || match.name.caseInsensitiveCompare(input.setName) == .orderedSame,
              match.id.range(of: #"^[A-Za-z0-9._-]{1,32}$"#, options: .regularExpression) != nil,
              match.id != ".", match.id != ".." else { throw Failure.identity }
        let path = api + "/" + match.id + "/" + input.number
        let card = try JSONDecoder().decode(Card.self, from: try await fetch(path))
        guard card.set.id == match.id, card.localId == input.number,
              card.id == match.id + "-" + input.number else { throw Failure.identity }
        guard let base = card.image, base.hasPrefix("https://assets.tcgdex.net/" + language + "/"),
              base.hasSuffix("/" + match.id + "/" + input.number), !base.contains("..") else { throw Failure.image }
        let source = base + "/low.png"
        let data = try await fetch(source, image: true)
        guard data.starts(with: [137,80,78,71,13,10,26,10]),
              let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
              let w = info[kCGImagePropertyPixelWidth as String] as? Int,
              let h = info[kCGImagePropertyPixelHeight as String] as? Int,
              (1...1024).contains(w), (1...1024).contains(h),
              CGImageSourceCreateImageAtIndex(src, 0, nil) != nil else { throw Failure.image }
        let normalOnly = card.variants?.filter { $0.value }.map { $0.key } == ["normal"]
        let reference = !normalOnly || input.variant.lowercased() != "normal"
        return (CatalogChoice(id: card.id, name: card.name, language: language, source: source,
                              referenceOnly: reference), data)
    }

    private func folder(_ page: UUID) throws -> URL {
        var url = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true)
            .appendingPathComponent("PagesArt").appendingPathComponent(page.uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
        return url
    }
    func clear(_ page: UUID) throws {
        let path = try folder(page)
        if let cacheDir = try? cache() {
            for key in try FileManager.default.contentsOfDirectory(atPath: path.path) where key.count == 64 {
                try? FileManager.default.removeItem(at: cacheDir.appendingPathComponent(key))
            }
        }
        try FileManager.default.removeItem(at: path)
    }
    private func cache() throws -> URL {
        let dir = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("PagesArt")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    func saved(_ key: String, page: UUID) throws -> (CatalogChoice, Data?)? {
        let file = try folder(page).appendingPathComponent(key)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let choice = try JSONDecoder().decode(CatalogChoice.self, from: Data(contentsOf: file))
        return (choice, try? Data(contentsOf: cache().appendingPathComponent(key)))
    }
    func keep(_ choice: CatalogChoice, data: Data, key: String, page: UUID) throws {
        let dir = try cache()
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
        // At most 32 images, each at most 1 MB. Keep the mapping when evicted.
        if files.count >= 32 {
            let dated = try files.map { ($0, try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast) }
            for file in dated.sorted(by: { $0.1 < $1.1 }).prefix(files.count - 31) {
                try FileManager.default.removeItem(at: file.0)
            }
        }
        try data.write(to: dir.appendingPathComponent(key), options: [.atomic, .completeFileProtection])
        try JSONEncoder().encode(choice).write(to: folder(page).appendingPathComponent(key), options: [.atomic, .completeFileProtection])
    }
}

@MainActor private struct CatalogFace: View {
    let key: String
    let page: UUID
    let revision: Int
    @State private var cached: (CatalogChoice, Data?)?
    var body: some View {
        VStack {
            if let cached, let bytes = cached.1, let art = UIImage(data: bytes) {
                Image(uiImage: art).resizable().scaledToFit().frame(height: 154)
                    .accessibilityLabel(cached.0.name)
                Text(cached.0.referenceOnly ? "Variant ubekræftet" : "TCGdex").font(.caption2)
            } else {
                Image(systemName: "photo").font(.title2).accessibilityHidden(true)
                Text(cached == nil ? "Intet billede" : "Ikke gemt offline").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 90)
        .task(id: String(revision) + key) {
            cached = nil
            let result = try? await CardCatalog.shared.saved(key, page: page)
            if !Task.isCancelled { cached = result }
        }
        .id(key)
    }
}

@MainActor private struct CardImagePicker: View {
    let input: CardLookup
    let page: UUID
    @Binding var revision: Int
    @State private var language = ""
    @State private var candidate: (CatalogChoice, Data)?
    @State private var previous: CatalogChoice?
    @State private var note: String?
    @State private var busy = false
    var body: some View {
        Section("Kortbillede") {
            if let previous {
                CatalogFace(key: input.key, page: page, revision: revision)
                Text("TCGdex · \(previous.id) · \(previous.language)").font(.caption)
                Text(verbatim: previous.source).font(.caption2).textSelection(.enabled)
            }
            if input.language.isEmpty {
                Picker("Kortets sprog", selection: $language) {
                    Text("Vælg").tag("")
                    Text("Engelsk").tag("en")
                    Text("Japansk").tag("ja")
                }.disabled(busy).onChange(of: language) { _, _ in candidate = nil; note = nil }
            }
            if input.language == "unsupported" || input.number.isEmpty || (input.setName.isEmpty && input.setID.isEmpty) {
                Text("Intet sikkert opslag. Kræver sæt, nummer og engelsk eller japansk sprog.")
            } else {
                Text("Kun sprog, katalogets sæt-ID og kortnummer bruges til opslag hos TCGdex.").font(.caption)
                Button("Find billede hos TCGdex", systemImage: "photo.badge.magnifyingglass") {
                    let chosen = input.language.isEmpty ? language : input.language
                    busy = true; note = nil; candidate = nil
                    Task {
                        defer { busy = false }
                        do { candidate = try await CardCatalog.shared.lookup(input, language: chosen) }
                        catch { note = (error as? CardCatalog.Failure)?.errorDescription ?? "Opslag mislykkedes. Tjek forbindelsen og prøv igen." }
                    }
                }.disabled(busy || (input.language.isEmpty && language.isEmpty))
            }
            if busy { ProgressView() }
            if let candidate, let image = UIImage(data: candidate.1) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 300)
                Text(verbatim: candidate.0.name + " · " + candidate.0.id)
                if candidate.0.referenceOnly {
                    Text("Katalogeksempel. Det præcise variantbillede er ikke bekræftet.").font(.footnote)
                }
                Button(candidate.0.referenceOnly ? "Gem som reference" : "Brug dette billede") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await CardCatalog.shared.keep(candidate.0, data: candidate.1, key: input.key, page: page)
                            previous = candidate.0; revision += 1; self.candidate = nil
                        } catch { note = "Kunne ikke gemme billedet lokalt." }
                    }
                }.disabled(busy)
            }
            if let note { Text(note).font(.footnote) }
        }
        .task {
            let saved = try? await CardCatalog.shared.saved(input.key, page: page)
            previous = saved?.0
        }
    }
}
