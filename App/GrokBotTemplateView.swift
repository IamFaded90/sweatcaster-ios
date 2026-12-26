import SwiftUI

struct GrokTemplateReceipt: Decodable, Sendable {
    let name: String
    let instructions: String
    let source: URL
    let hasDetails: Bool
}

@MainActor struct GrokBotTemplateView: View {
    let api: LiveAPI?
    let onUse: (VillageBot) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @State private var previewLink = ""
    @State private var result: GrokTemplateReceipt?
    @State private var fetchedLink: String?
    @State private var notice: String?
    @State private var loading = false
    @State private var request: Task<Void, Never>?

    private var link: String { previewLink.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var currentResult: GrokTemplateReceipt? { fetchedLink == link ? result : nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("Find en skabelon") {
                    if let guide = URL(string: "https://grok.com/marketplace") {
                        Link(destination: guide) {
                            Label("Se Groks skabeloner", systemImage: "arrow.up.right.square")
                        }
                    }
                    TextField("Indsæt et Grok-skabelonlink", text: $previewLink)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                    Text("Tjek kladden før du gemmer. Kun offentligt navn og tekst hentes.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if loading {
                        ProgressView("Henter skabelon fra Grok…")
                        Button("Stop", role: .cancel, action: reset)
                    } else if let url = Self.officialURL(link) {
                        Button { start(url, via: nil) } label: {
                            MuseControlLabel(title: "Hent på iPhone", icon: "iphone")
                        }.buttonStyle(MusePress())
                        if let api {
                            Button { start(url, via: api) } label: {
                                MuseControlLabel(title: "Hent via PC", icon: "desktopcomputer")
                            }.buttonStyle(MusePress())
                        }
                        Text("Ved tryk sendes linket uden ekstra parametre og fragmenter.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if !link.isEmpty {
                        Text("Indsæt link til én offentlig bot fra Groks markedsplads.")
                            .foregroundStyle(palette.coralText)
                    }
                    if let notice { Text(notice).foregroundStyle(palette.coralText) }
                }.museRowSurface()
                if let result = currentResult {
                    Section("Din botkladde") {
                        Text(result.name).font(.headline)
                        Text(result.instructions).textSelection(.enabled)
                        if !result.hasDetails {
                            Text("Grok viser kun botbeskrivelsen for dette link.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Link("Se kilden hos Grok", destination: result.source)
                    }.museRowSurface()
                }
            }
            .musePageSurface()
            .foregroundStyle(palette.text)
            .navigationTitle("Fra Grok Bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annullér") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Brug som kladde", action: apply)
                        .disabled(currentResult == nil)
                }
            }
        }
        .onChange(of: link) { _, _ in reset() }
        .onDisappear(perform: reset)
    }

    private func reset() {
        request?.cancel()
        request = nil
        result = nil
        fetchedLink = nil
        notice = nil
        loading = false
    }

    private func start(_ url: URL, via pc: LiveAPI?) {
        reset()
        let address = link
        loading = true
        request = Task {
            defer { if !Task.isCancelled { loading = false } }
            do {
                let receipt: GrokTemplateReceipt
                if let pc { receipt = try await pc.grokTemplate(url.absoluteString) }
                else { receipt = try await GrokPublicTemplate.fetch(url) }
                try Task.checkCancellation()
                guard link == address, GrokPublicTemplate.valid(receipt, for: url) else { throw GrokPublicTemplate.Failure.content }
                fetchedLink = address
                result = receipt
            } catch {
                guard !Task.isCancelled, link == address else { return }
                if let failure = error as? GrokPublicTemplate.Failure { notice = failure.localizedDescription }
                else if pc != nil { notice = "PC’en kunne ikke hente skabelonen. Prøv »Hent på iPhone«." }
                else { notice = "iPhone kunne ikke hente skabelonen. Tjek internetforbindelsen og prøv igen." }
            }
        }
    }

    private func apply() {
        guard let result = currentResult else { return }
        onUse(VillageBot(name: result.name, prompt: result.instructions, notifications: false))
        dismiss()
    }

    nonisolated static func officialURL(_ value: String) -> URL? {
        GrokPublicTemplate.url(value)
    }
}

/// Public HTML only. No browser, script execution, embedded resources or signed-in cookies.
enum GrokPublicTemplate {
    enum Failure: LocalizedError {
        case blocked, content, rate
        var errorDescription: String? {
            switch self {
            case .blocked: "Grok afviste linket. Tjek, at botten er offentlig og stadig findes."
            case .content: "Grok viste ingen bekræftet botbeskrivelse. Kopiér linket fra selve botten på markedspladsen."
            case .rate: "Grok beder om en pause. Prøv igen senere."
            }
        }
    }

    static func url(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 2_048, !text.unicodeScalars.contains(where: {
            $0.value <= 32 || $0.value == 127 || $0.value == 92
        }) else { return nil }
        let address = String(text.prefix { $0 != "?" && $0 != "#" })
        guard let host = address.range(of: #"(?i)^https://(?:www\.)?(?:grok\.com|x\.ai)(?::443)?/"#,
                                       options: .regularExpression) else { return nil }
        let legacy = address[host].lowercased().contains("x.ai")
        var path = String(address[host.upperBound...])
        if path.hasSuffix("/") { path.removeLast() }
        if legacy {
            guard path.hasPrefix("bot/") else { return nil }
            if path.hasPrefix("bot/marketplace/") { path.removeFirst(4) }
        } else if path.hasPrefix("product/bot/") { path.removeFirst(8) }
        else if !path.hasPrefix("marketplace/") { return nil }
        if path.range(of: #"^marketplace/bots/[a-z0-9][a-z0-9-]{0,95}\z"#, options: .regularExpression) != nil {
            return URL(string: "https://grok.com/" + path)
        }
        guard path.range(of: #"^bot/[a-zA-Z0-9_-]{16,80}\z"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://x.ai/" + path)
    }

    static func valid(_ receipt: GrokTemplateReceipt, for requested: URL) -> Bool {
        guard let source = url(receipt.source.absoluteString), source == receipt.source,
              source == requested || (requested.host == "x.ai" && source.host == "grok.com"),
              (1...80).contains(receipt.name.count), !receipt.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (1...4_000).contains(receipt.instructions.utf8.count),
              !receipt.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return true
    }

    static func fetch(_ source: URL) async throws -> GrokTemplateReceipt {
        guard url(source.absoluteString) == source else { throw Failure.content }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 24
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: source)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue("FadedAI", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == source else { throw Failure.blocked }
        if http.statusCode == 429 { throw Failure.rate }
        guard http.statusCode == 200 else { throw Failure.blocked }
        guard http.mimeType?.lowercased() == "text/html", http.expectedContentLength <= 3_000_000 else { throw Failure.content }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 3_000_000 else { throw Failure.content }
            data.append(byte)
        }
        try Task.checkCancellation()
        guard let html = String(data: data, encoding: .utf8) else { throw Failure.content }
        return try parse(html, source: source)
    }

    /// Read only the page heading, public description and visible knowledge paragraphs.
    /// Ignore embedded app state, recommendations, integrations and action definitions.
    static func parse(_ html: String, source: URL) throws -> GrokTemplateReceipt {
        guard url(source.absoluteString) == source, html.utf8.count <= 3_000_000 else { throw Failure.content }
        let page = html as NSString
        let tags = try NSRegularExpression(pattern: #"(?is)<!--.*?-->|<(/?)([a-z][a-z0-9:-]*)\b[^>]{0,8192}>"#)
        let attrs = try NSRegularExpression(pattern: #"(?i)\s([a-z0-9:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#)
        var name = "", summary = "", label = "", body = "", capture = "", skip = ""
        var titleInArticle = false, inArticle = false, knows = false, heading = false, canonical = false
        var paragraphs: [String] = []
        var previous = 0
        for token in tags.matches(in: html, range: NSRange(location: 0, length: page.length)) {
            defer { previous = NSMaxRange(token.range) }
            if !capture.isEmpty && skip.isEmpty && body.utf8.count < 8_192 {
                body += page.substring(with: NSRange(location: previous, length: min(8_192, token.range.location - previous)))
            }
            guard token.range(at: 2).location != NSNotFound else { continue }
            let tag = page.substring(with: token.range(at: 2)).lowercased()
            let end = token.range(at: 1).length == 1
            if !skip.isEmpty {
                if end && tag == skip { skip = "" }
                continue
            }
            if end {
                if tag == "article" { inArticle = false }
                if tag == capture {
                    let text = decoded(body)
                    if tag == "h1" { name = text }
                    else if heading { label = String(text.prefix(80)) }
                    else if !text.isEmpty && paragraphs.count < 40 {
                        paragraphs.append(label.isEmpty ? text : label + ": " + text)
                        label = ""
                    }
                    capture = ""
                }
                continue
            }
            if ["script", "style", "noscript", "template"].contains(tag) { skip = tag; continue }
            if tag == "article" { inArticle = true }
            if tag == "br" && !capture.isEmpty { body += " " }
            guard ["link", "meta", "h1", "h2", "p"].contains(tag) else { continue }
            var values: [String: String] = [:]
            for attr in attrs.matches(in: html, range: token.range) {
                let key = page.substring(with: attr.range(at: 1)).lowercased()
                let value = attr.range(at: 2).location == NSNotFound ? attr.range(at: 3) : attr.range(at: 2)
                values[key] = page.substring(with: value)
            }
            if tag == "link" && values["rel"] == "canonical" {
                guard url(values["href"] ?? "") == source else { throw Failure.content }
                canonical = true
            } else if tag == "meta" && values["property"] == "og:description" && summary.isEmpty {
                summary = decoded(values["content"] ?? "")
            } else if tag == "h2" {
                knows = values["id"] == "knows"
                label = ""
            } else if tag == "h1" && name.isEmpty {
                capture = tag; body = ""; titleInArticle = inArticle
            } else if tag == "p" && capture.isEmpty {
                let classes = (values["class"] ?? "").split(whereSeparator: \.isWhitespace)
                heading = knows && classes.contains("font-medium")
                if heading || (knows && classes.contains("whitespace-pre-line")) ||
                    (inArticle && classes.contains("whitespace-pre-wrap")) {
                    capture = tag; body = ""
                }
            }
        }
        guard canonical || titleInArticle, !name.isEmpty, !summary.isEmpty else { throw Failure.content }
        var instructions = "Rolle: " + bounded(summary, 550)
        var details = false
        for paragraph in paragraphs {
            let text = bounded(paragraph, min(1_800, 3_998 - instructions.utf8.count))
            guard !text.isEmpty else { break }
            instructions += "\n\n" + text
            details = true
            if instructions.utf8.count >= 3_960 { break }
        }
        return GrokTemplateReceipt(name: String(name.prefix(80)), instructions: instructions, source: source, hasDetails: details)
    }

    private static func bounded(_ text: String, _ count: Int) -> String {
        var bytes = text.utf8.prefix(max(0, count))
        while !bytes.isEmpty {
            if let value = String(bytes: bytes, encoding: .utf8) { return value.trimmingCharacters(in: .whitespacesAndNewlines) }
            bytes = bytes.dropLast()
        }
        return ""
    }

    private static func decoded(_ input: String) -> String {
        let names = ["amp":"&", "quot":"\"", "apos":"'", "lt":"<", "gt":">", "nbsp":" "]
        var text = ""
        var remainder = input[...]
        while let amp = remainder.firstIndex(of: "&") {
            text += remainder[..<amp]
            remainder = remainder[remainder.index(after: amp)...]
            guard let semi = remainder.prefix(12).firstIndex(of: ";") else { text += "&"; continue }
            let token = String(remainder[..<semi])
            if let replacement = names[token] { text += replacement }
            else if token.hasPrefix("#") {
                let hex = token.lowercased().hasPrefix("#x")
                if let code = UInt32(token.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                   let scalar = UnicodeScalar(code), code >= 32 { text.unicodeScalars.append(scalar) }
                else { text += " " }
            } else { text += "&"; continue }
            remainder = remainder[remainder.index(after: semi)...]
        }
        text += remainder
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
