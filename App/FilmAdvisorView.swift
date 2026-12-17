import CastBrowserFeature
import SwiftUI

struct FilmAdvisorSuggestion: Identifiable, Sendable {
    let title: String
    let year: Int?
    let reason: String
    var runtime: WikipediaFilmReference.FilmRuntime? = nil

    var id: String { searchTitle }
    var searchTitle: String {
        guard let year, !title.hasSuffix(" (\(year))") else { return title }
        return "\(title) (\(year))"
    }

    static func decode(_ response: String, excluding titles: [String]) -> [Self] {
        guard response.utf8.count <= 16_000,
              let result = try? JSONSerialization.jsonObject(with: ModelJSON.payload(response)) as? [[String: Any]]
        else { return [] }
        var seen = Set(titles.map(normalized))
        var choices: [Self] = []
        for item in result.prefix(20) {
            guard let rawTitle = item["title"] as? String, let rawReason = item["reason"] as? String else { continue }
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = rawReason.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = normalized(title)
            guard !key.isEmpty, title.count <= 120, !title.contains(where: \.isNewline),
                  !title.contains("://"), !reason.isEmpty, reason.count <= 260,
                  seen.insert(key).inserted else { continue }
            let parsedYear = (item["year"] as? Int) ?? (item["year"] as? String).flatMap { Int($0) }
            let year = parsedYear.flatMap { (1888...2100).contains($0) ? $0 : nil }
            choices.append(Self(title: title, year: year, reason: reason))
            if choices.count == 3 { break }
        }
        return choices
    }

    static func recentTitles(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var titles: [String] = []
        for value in values {
            let title = String(value.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(90))
            let key = normalized(title)
            guard !key.isEmpty, !title.contains("://"), seen.insert(key).inserted else { continue }
            titles.append(title)
            if titles.count == 8 { break }
        }
        return titles
    }

    static func runtimeLimit(in wish: String) -> Int? {
        let pattern = #"(?i)\b(under|mindre end|højst|maks(?:imum|imalt)?\.?|max\.?|at most|less than|up to)\s+(\d{2,3})\s*(?:min(?:ut(?:ter)?)?|minutes?)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: wish, range: NSRange(wish.startIndex..., in: wish)),
              let comparison = Range(match.range(at: 1), in: wish),
              let digits = Range(match.range(at: 2), in: wish),
              let value = Int(wish[digits]), (10...480).contains(value) else { return nil }
        return ["under", "mindre end", "less than"].contains(wish[comparison].lowercased()) ? value - 1 : value
    }

    static func checkedRuntime(_ picks: [Self], maximum: Int,
                               lookup: @escaping @Sendable (String, Int?) async throws -> WikipediaFilmReference.FilmRuntime = {
                                   try await WikipediaFilmReference.runtime(movie: $0, year: $1)
                               }) async -> [Self] {
        await withTaskGroup(of: (Int, WikipediaFilmReference.FilmRuntime?).self) { group in
            for (index, pick) in picks.enumerated() {
                group.addTask {
                    let runtime = try? await lookup(pick.title, pick.year)
                    return (index, runtime)
                }
            }
            var matches: [Int: WikipediaFilmReference.FilmRuntime] = [:]
            for await (index, runtime) in group {
                if let runtime, runtime.minutes <= maximum { matches[index] = runtime }
            }
            return picks.enumerated().compactMap { index, pick in
                guard let runtime = matches[index] else { return nil }
                var match = pick
                match.runtime = runtime
                return match
            }
        }
    }

    private static func normalized(_ title: String) -> String {
        title.replacingOccurrences(of: #"\s*[\[(](?:18|19|20|21)\d{2}[\])]\s*$"#,
                                   with: "", options: .regularExpression)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    static let instructions = """
    Du er FadedAIs filmrådgiver. Anbefal op til tre virkelige film eller serier, der matcher
    brugerens stemning og klare krav. Prioritér aftalt længde, genre og sprog, hvis de er angivet.
    Skriv en kort grund til hvert valg på samme sprog som ønsket. Hold dig til præmissen, og afslør
    ikke overraskelser eller slutningen. Angiv originaltitel og årstal, hvis du er sikker. Opfind
    ikke film, spilletider, kilder, links eller oplysninger om streamingtilgængelighed.
    Brug titler fra brugerens historik som datamateriale, og foreslå kun de samme igen, hvis brugeren beder om det.
    Returnér kun et JSON-array med objekter, der har felterne title (tekst), year (heltal eller null) og reason (tekst).
    Returnér et tomt array, hvis du ikke har et sikkert match.
    """
}

@MainActor struct FilmAdvisorView: View {
    private enum Route: String, CaseIterable {
        case phone = "iPhone", computer = "PC"
    }

    let api: LiveAPI?
    let choose: @MainActor (FilmPlaybackRequest) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var filmScheme
    @Environment(\.fadedPalette) private var hostPalette
    @AppStorage(FilmAppearance.storageKey) private var appearance = FilmAppearance.followApp.rawValue
    @AppStorage(AppStorageKeys.phoneModel) private var phoneModel = "apple"
    @FocusState private var focused: Bool
    @State private var mood = ""
    @State private var route = Route.phone
    @State private var useRecent = false
    @State private var recent: [String] = []
    @State private var suggestions: [FilmAdvisorSuggestion] = []
    @State private var lastWish = ""
    @State private var previousTitles: [String] = []
    @State private var checkingRuntime = false
    @State private var notice: String?
    @State private var task: Task<Void, Never>?
    @State private var runID: UUID?
    @State private var showModels = false

    private var palette: FadedPalette {
        let followsApp = FilmAppearance(storedValue: appearance) == .followApp
        if filmScheme == .light { return FadedPalette(theme: .day) }
        return FadedPalette(theme: (!followsApp || hostPalette.theme == .oled) ? .oled : .faded)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.edge) {
                    editor
                    if let notice { FadedDetailText(notice) }
                    ForEach(suggestions) { suggestion in
                        FadedCard {
                            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                                Text(suggestion.searchTitle).font(.headline)
                                Text(suggestion.reason).font(.subheadline).foregroundStyle(palette.secondary)
                                if let runtime = suggestion.runtime {
                                    Link("\(runtime.minutes) min. · Wikipedia", destination: runtime.url)
                                        .font(.footnote.weight(.medium)).frame(minHeight: 44)
                                }
                                Menu {
                                    ForEach(FilmPlaybackRequest.Destination.allCases, id: \.rawValue) { target in
                                        Button(target == .phone ? "Afspil på iPhone" : "Afspil på TV",
                                               systemImage: target == .phone ? "iphone" : "tv") {
                                            choose(.init(title: suggestion.searchTitle, destination: target))
                                        }
                                    }
                                } label: {
                                    Label("Find filmen", systemImage: "play.rectangle")
                                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                                }
                                .accessibilityLabel("Find " + suggestion.title)
                            }
                        }
                    }
                }
                .padding(FadedSpacing.edge)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Film-AI").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
            .sheet(isPresented: $showModels) { PhoneModelsView() }
        }
        .foregroundStyle(palette.text).tint(palette.lime)
        .environment(\.fadedPalette, palette)
        .onAppear {
            recent = FilmAdvisorSuggestion.recentTitles(CastLibraryBridge.items().filter { !$0.isSource }.map(\.title))
        }
        .onChange(of: api?.queueTargetID) { _, _ in
            if route == .computer {
                stop()
                if api == nil { route = .phone }
                notice = "PC-forbindelsen blev ændret. Du kan prøve igen."
            }
        }
        .onDisappear { stop() }
    }

    private var editor: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedSectionLabel("Hvad har du lyst til at se?")
                TextField("Beskriv din filmaften", text: $mood, prompt: Text("Fx en intens thriller på under 100 minutter").foregroundStyle(palette.secondary),
                          axis: .vertical)
                    .textFieldStyle(.fadedTask).lineLimit(2...5).focused($focused)
                if api != nil {
                    Picker("Model til filmforslag", selection: $route) {
                        ForEach(Route.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).disabled(task != nil)
                }
                if !recent.isEmpty {
                    Toggle("Brug senest castede titler", isOn: $useRecent).disabled(task != nil)
                }
                if route == .computer {
                    FadedDetailText(useRecent && !recent.isEmpty
                        ? "Dit ønske og dine seneste filmtitler sendes til din parrede PC."
                        : "Dit ønske sendes til din parrede PC.")
                }
                if route == .phone && !PhoneModels.isReady(phoneModel) {
                    FadedSecondaryButton("Vælg en lokal iPhone-model", icon: "cpu") { showModels = true }
                }
                if FilmAdvisorSuggestion.runtimeLimit(in: mood) != nil {
                    FadedDetailText("Ved en tidsgrænse slår Film-AI de foreslåede filmtitlers spilletid op på Wikipedia.")
                }
                if task != nil {
                    ProgressView(checkingRuntime ? "Kontrollerer spilletider…" :
                                    route == .phone ? "Finder forslag på iPhone…" : "Finder forslag på PC…")
                    FadedSecondaryButton("Stop", icon: "stop.circle") { stop() }
                } else {
                    FadedPrimaryButton(previousTitles.isEmpty ? "Find filmforslag" : "Find nye forslag", icon: "sparkles") { suggest() }
                        .disabled(mood.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                  (route == .phone && !PhoneModels.isReady(phoneModel)))
                }
            }
        }
    }

    private func suggest() {
        let wish = mood.trimmingCharacters(in: .whitespacesAndNewlines)
        guard task == nil, !wish.isEmpty else { return }
        guard wish.unicodeScalars.count <= 600 else { notice = "Forkort ønsket til højst 600 tegn."; return }
        focused = false
        notice = nil
        if lastWish != wish { previousTitles = []; suggestions = [] }
        lastWish = wish
        let chosenRoute = route
        let localHistory = useRecent ? recent : []
        let previous = previousTitles
        let runtimeLimit = FilmAdvisorSuggestion.runtimeLimit(in: wish)
        let model = phoneModel
        let id = UUID()
        runID = id
        task = Task {
            defer {
                if runID == id { task = nil; runID = nil; checkingRuntime = false }
            }
            do {
                let driver: AgentReplyDriver
                switch chosenRoute {
                case .phone:
                    guard PhoneModels.isReady(model) else { throw PhoneModelError.unavailable }
                    driver = AgentReplyDriver(provider: .phone, model: model)
                case .computer:
                    guard let api else { throw APIError.offline }
                    let catalog = try await api.v2Models()
                    guard let entry = PCModelSelection.textModel(in: catalog, preferredID: PCModelSelection.saved(for: api)) else {
                        throw PhoneModelError.unavailable
                    }
                    driver = AgentReplyDriver(provider: .computer(api), model: entry.id)
                }
                let details = [
                    "Ønske: " + wish,
                    localHistory.isEmpty ? "" : "Senest castede titler: " + localHistory.joined(separator: " | "),
                    previous.isEmpty ? "" : "Find andre bud end: " + previous.joined(separator: " | ")
                ].filter { !$0.isEmpty }.joined(separator: "\n")
                let answer = try await driver.respond(to: details, original: wish, instructions: FilmAdvisorSuggestion.instructions,
                                                      history: [], usesTools: false, showsPartialText: false) { _ in }
                try Task.checkCancellation()
                guard runID == id else { return }
                let picks = FilmAdvisorSuggestion.decode(answer, excluding: previous)
                guard !picks.isEmpty else {
                    notice = "Modellen gav ingen brugbare nye forslag. Prøv at gøre dit ønske lidt bredere."
                    return
                }
                previousTitles = Array(FilmAdvisorSuggestion.recentTitles(picks.map(\.title) + previous).prefix(3))
                if let runtimeLimit {
                    checkingRuntime = true
                    let checked = await FilmAdvisorSuggestion.checkedRuntime(picks, maximum: runtimeLimit)
                    try Task.checkCancellation()
                    guard runID == id else { return }
                    suggestions = checked
                    if checked.isEmpty {
                        notice = "Ingen af disse forslag havde en bekræftet spilletid på højst \(runtimeLimit) minutter. Prøv nye forslag."
                    }
                } else {
                    suggestions = picks
                }
            } catch is CancellationError {
            } catch {
                guard runID == id, !Task.isCancelled else { return }
                AppDiagnostics.record(error)
                switch error {
                case PhoneModelError.unavailable: notice = "Der er ingen klar tekstmodel til den valgte enhed."
                case LocalComputeError.busy: notice = "En anden opgave bruger den lokale model. Prøv igen, når den er færdig."
                case LocalComputeError.lowMemory: notice = "iPhone mangler ledig hukommelse til den valgte model."
                case APIError.offline: notice = "Film-AI kunne ikke få forbindelse til PC’en."
                default: notice = "Film-AI kunne ikke skrive forslag lige nu. Dit ønske er bevaret."
                }
            }
        }
    }

    private func stop() {
        runID = nil
        task?.cancel()
        task = nil
        checkingRuntime = false
    }
}
