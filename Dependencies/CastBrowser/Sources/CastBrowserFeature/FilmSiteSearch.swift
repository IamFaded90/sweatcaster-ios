import Foundation
#if canImport(WebKit)
import WebKit
#endif

enum FilmSiteSearch {
    static func host(_ url: URL) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, var host = url.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }
    static func query(_ value: String) -> String { String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }
    // Cinejoy publishes /search/[query] in its public route manifest.
    static func directURL(_ text: String, on site: URL) -> URL? {
        guard host(site) == "cinejoy.pk", !query(text).isEmpty,
              let segment = query(text).addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              var parts = URLComponents(url: site, resolvingAgainstBaseURL: false) else { return nil }
        parts.percentEncodedPath = "/search/" + segment
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }
}

#if canImport(WebKit)
extension BrowserController {
    @MainActor func searchFilm(_ text: String, on site: URL) {
        guard let expected = FilmSiteSearch.host(site) else { return }
        let query = FilmSiteSearch.query(text)
        guard !query.isEmpty else { return }
        if let direct = FilmSiteSearch.directURL(query, on: site) {
            load(direct.absoluteString)
            siteSearchNotice = "Søger på Cinejoy. Resultaterne vises her i Film."
            return
        }
        load(site.absoluteString)
        siteSearchNotice = "Søger efter “" + query + "” på " + expected + "…"
        siteSearchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let scriptURL = Bundle.module.url(forResource: "FilmSiteSearch", withExtension: "js"),
                  let script = try? String(contentsOf: scriptURL, encoding: .utf8) else {
                self.siteSearchNotice = "Søgehjælpen kunne ikke åbnes. Brug sidens søgefelt."; return
            }
            for _ in 0..<20 {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard !Task.isCancelled else { return }
                guard !self.isLoading else { continue }
                guard let url = self.webView.url, FilmSiteSearch.host(url) == expected else { continue }
                let value = try? await self.webView.callAsyncJavaScript(script,
                    arguments: ["query": query, "expectedHost": expected], in: nil, contentWorld: .page)
                guard !Task.isCancelled else { return }
                switch value as? String {
                case "submitted":
                    self.siteSearchNotice = "Søgningen er sendt til " + expected + ". Resultaterne åbner her."
                    return
                case "filled":
                    self.siteSearchNotice = "“" + query + "” er sat ind i sidens søgefelt. Tryk på sidens søgeknap, hvis resultaterne ikke vises."
                    return
                default: continue
                }
            }
            self.siteSearchNotice = "Sidens søgefelt kunne ikke findes. Brug søgningen på siden, eller vælg en anden favoritside."
        }
    }
}
#endif

