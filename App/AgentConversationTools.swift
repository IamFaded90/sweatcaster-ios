import Foundation
import PhoneAgentCore
import LocalAuthentication
import SwiftUI
import UIKit

@MainActor enum ChatScreenWake {
    private static var active = Set<UUID>()
    private static var userPreference = false

    static func setUserPreference(_ value: Bool) {
        userPreference = value
        update()
    }

    static func hold(_ id: UUID, whileReplying replying: Bool) {
        if replying { active.insert(id) }
        else { active.remove(id) }
        update()
    }

    private static func update() {
        UIApplication.shared.isIdleTimerDisabled = userPreference || !active.isEmpty
    }
}

extension AgentPhoneChat {
    func shouldCheckGmail(_ message: String) -> Bool {
        keepHistory && !web && nextDocument == nil && (AgentGmailCheck.matches(message) || AgentGmailCheck.matchesLatest(message))
    }

    func startGmailCheck(_ message: String) {
        guard gmailCheck?.isChecking != true else { return }
        if handsFree { stopVoice() }
        composerFocused = false
        appleDictation.stop()
        if cleanDraft == message { draft = "" }
        notice = nil
        gmailCheck = .init(prompt: message, afterTurn: turns.last?.id)
    }

    func gmailCard(_ request: AgentGmailCheck.Request) -> some View {
        AgentGmailCheck(request: request, bot: bot, api: api).id(request.id)
    }
}

@MainActor struct AgentGmailCheck: View {
    @Observable @MainActor final class Request {
        let id = UUID()
        let prompt: String
        let afterTurn: UUID?
        private(set) var state: MailAppointmentState?
        private(set) var latestMail: BotMailMessages.Message?
        private(set) var latestContent: String?
        private(set) var latestThread: String?
        private(set) var messages: [BotMailMessages.Message] = []
        var isLatest: Bool { AgentGmailCheck.matchesLatest(prompt) }
        var isUnreadList: Bool { AgentGmailCheck.isUnreadList(prompt) }
        private(set) var status = "Tjekker Gmail…"
        private(set) var isChecking = false
        private(set) var usedPhone = false
        private(set) var failed = false
        private var started = false

        init(prompt: String, afterTurn: UUID?) {
            self.prompt = prompt
            self.afterTurn = afterTurn
        }

        func run(bot: VillageBot, api: LiveAPI?) async {
            guard !started else { return }
            started = true
            failed = false
            messages = []; latestMail = nil; latestContent = nil; latestThread = nil; state = nil
            status = "Tjekker Gmail…"
            isChecking = true
            defer { isChecking = false }
            do {
                if isLatest {
                    usedPhone = AgentInternetTools.phoneAvailable
                    let lower = prompt.lowercased()
                    let query = lower.contains("ulæst") || isUnreadList ? "in:inbox is:unread" : "in:inbox"
                    let result = try await AgentInternetTools.gmailMessages(query: query, api: api)
                    try Task.checkCancellation()
                    guard let mail = result.messages.first else {
                        status = query.contains("unread") ? "Du har ingen ulæste mails i indbakken." : "Din indbakke er tom."
                        return
                    }
                    if isUnreadList {
                        messages = Array(result.messages.prefix(12))
                        status = "Her er op til 12 ulæste mails. Tryk på en mail for at læse den."
                    } else {
                        try await load(mail, api: api)
                    }
                    return
                }
                guard let api else {
                    status = "Aftalesøgningen kører på PC’en. Du kan stadig bede om din seneste mail eller dine ulæste mails direkte på iPhone."
                    return
                }
                let initial = try await api.mailAppointments(bot.id)
                guard initial.enabled else {
                    status = initial.otherBot ? "En anden agent står for aftalesøgningen."
                        : "Slå aftalesøgning til for \(bot.name) i Gmail-aftaler."
                    return
                }
                _ = try await api.scanMailAppointments(bot.id)
                for _ in 0..<12 {
                    try await Task.sleep(for: .seconds(3))
                    let latest = try await api.mailAppointments(bot.id)
                    guard latest.enabled else {
                        status = "Aftalesøgningen er ikke længere slået til for \(bot.name)."
                        return
                    }
                    if let checked = latest.checked, checked > (initial.checked ?? 0) {
                        state = latest
                        status = latest.notice ?? (latest.appointments.isEmpty
                            ? "Ingen kommende aftaler i det seneste opslag." : "Seneste fund fra Gmail")
                        return
                    }
                }
                status = "Søgningen er sat i gang på PC’en. Se dens status i Gmail-aftaler."
            } catch is CancellationError {
                status = isLatest ? "Mailopslaget blev stoppet." : "Se status for aftalesøgningen i Gmail-aftaler."
            } catch {
                failed = true
                if case APIError.http(_, let problem) = error, let message = problem?.message { status = message }
                else { status = AppErrorPresentation(error).title }
            }
        }

        func open(_ mail: BotMailMessages.Message, api: LiveAPI?) async {
            guard !isChecking else { return }
            isChecking = true
            failed = false
            status = "Læser mailen…"
            latestMail = nil
            latestContent = nil
            latestThread = nil
            defer { isChecking = false }
            do { try await load(mail, api: api) }
            catch {
                failed = true
                if case APIError.http(_, let problem) = error, let message = problem?.message { status = message }
                else { status = AppErrorPresentation(error).title }
            }
        }

        private func load(_ mail: BotMailMessages.Message, api: LiveAPI?) async throws {
            usedPhone = AgentInternetTools.phoneAvailable
            let content = try await AgentInternetTools.gmailMessage(id: mail.id, api: api)
            try Task.checkCancellation()
            if let id = content.messageID, id != mail.id { throw APIError.malformed }
            latestThread = content.messageID == mail.id ? content.threadID : nil
            latestMail = mail
            latestContent = content.text.isEmpty ? "Mailen indeholder ingen læsbar tekst." : content.text
            status = isUnreadList ? "Her er den valgte mail:" : "Her er din seneste mail:"
        }

        func retry(bot: VillageBot, api: LiveAPI?) async {
            guard !isChecking else { return }
            started = false
            await run(bot: bot, api: api)
        }
    }

    let request: Request
    let bot: VillageBot
    let api: LiveAPI?
    @State private var showReview = false

    nonisolated static func matches(_ message: String) -> Bool {
        let words = message.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let pattern = #"^(?:har jeg (?:nye |kommende |nogle )*aftaler|(?:tjek|søg efter|find) (?:mine |efter |nye |kommende )*aftaler) (?:i|fra) (?:min )?gmail[?.!]*$"#
        return words.range(of: pattern, options: .regularExpression) != nil
    }

    nonisolated static func matchesLatest(_ message: String) -> Bool {
        let words = message.lowercased()
        if words.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("hvordan ") { return false }
        let mail = words.contains("mail") || words.contains("indbakke")
        let recent = ["seneste", "nyeste", "sidste", "ulæst", "latest", "newest"].contains { words.contains($0) }
        let action = words.range(of: #"(?:^|\s)(?:se|vis|læs|læse|tjek|find|hent|hvad|read|show|check)(?:\s|[?.!]|$)"#, options: .regularExpression) != nil
        return mail && ((recent && action) || isUnreadList(message))
    }

    nonisolated static func isUnreadList(_ message: String) -> Bool {
        let words = message.lowercased()
        let pluralMail = words.range(of: #"\b(?:e-?mails|mails|emails|indbakken)\b"#, options: .regularExpression) != nil
        let unread = words.contains("ulæst") || words.range(of: #"\b(?:nye|ny)\b"#, options: .regularExpression) != nil
        let action = words.range(of: #"\b(?:har|er|se|vis|læs|tjek|find|hent|hvad)\b"#, options: .regularExpression) != nil
        return pluralMail && unread && action
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            AgentChatBubble(user: true, title: "Dig", pc: false) {
                Text(request.prompt).textSelection(.enabled)
            }
            AgentChatBubble(user: false, title: "\(bot.name) · Gmail" + (request.usedPhone ? " · iPhone" : ""), pc: !request.usedPhone) {
                if request.isChecking { ProgressView(request.status) }
                else { Text(request.status) }
                if request.isLatest && !request.isChecking {
                    if request.failed { ComposioCloudSetup(api: api) }
                    Button("Tjek Gmail igen") { Task { await request.retry(bot: bot, api: api) } }
                }
                if !request.messages.isEmpty {
                    ForEach(request.messages) { mail in
                        Button {
                            Task { await request.open(mail, api: api) }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(mail.subject.isEmpty ? "Uden emne" : mail.subject).font(.subheadline.weight(.semibold))
                                Text(mail.sender).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .disabled(request.isChecking)
                    }
                }
                if let mail = request.latestMail, let content = request.latestContent {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(mail.subject.isEmpty ? "Uden emne" : mail.subject).font(.headline)
                        Text("Fra: \(mail.sender)").font(.subheadline)
                        if let value = Double(mail.timestamp), value.isFinite, (1...4_200_000_000_000).contains(value) {
                            Text(Date(timeIntervalSince1970: value > 10_000_000_000 ? value / 1_000 : value),
                                 format: .dateTime.day().month(.abbreviated).hour().minute()).font(.caption)
                        }
                        Text(content).textSelection(.enabled)
                        if let link = AgentMailEvidenceLink.gmail(request.latestThread) {
                            Link("Åbn samtalen i Gmail", destination: link).frame(minHeight: 44)
                        }
                    }
                }
                if let state = request.state, state.notice == nil {
                    ForEach(Array(state.appointments.prefix(5))) { appointment in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(appointment.title).font(.headline)
                            if let date = appointment.date {
                                if !appointment.canApply { Text("Tidligere tidspunkt").font(.caption) }
                                Text(date.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
                            }
                            if !appointment.canApply {
                                Text(appointment.revisionStatus == "cancelled" ? "Aflyst" : "Flyttet").font(.caption)
                            } else if appointment.date == nil {
                                Text("Tidspunktet skal tjekkes i mailen.").font(.caption)
                            }
                            if let api {
                                AgentMailEvidenceLink(api: api, botID: bot.id, appointment: appointment)
                            }
                        }
                        .textSelection(.enabled)
                    }
                }
                if api != nil && !request.isLatest {
                    Button("Åbn Gmail-aftaler", systemImage: "calendar.badge.envelope") { showReview = true }
                        .frame(minHeight: 44)
                }
            }
        }
        .privacySensitive()
        .sheet(isPresented: $showReview) {
            if let api { AgentGmailReview(api: api, bot: bot) }
        }
    }
}

@MainActor struct AgentMailEvidenceLink: View {
    struct Source: Decodable {
        let before, quote, after, messageID: String
        let threadID: String?
    }

    let api: LiveAPI
    let botID: UUID
    let appointment: MailAppointmentState.Appointment
    @State private var open = false
    @State private var source: Source?
    @State private var notice: String?

    nonisolated static func gmail(_ thread: String?) -> URL? {
        guard let thread, (1...128).contains(thread.utf8.count),
              thread.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                  (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        return URL(string: "https://mail.google.com/mail/u/0/#all/" + thread)
    }

    @ViewBuilder var body: some View {
        if appointment.hasSource == true {
            Button("Vis kildemail", systemImage: "text.quote") {
                source = nil
                notice = nil
                open = true
            }.frame(minHeight: 44)
                .sheet(isPresented: $open, onDismiss: { source = nil; notice = nil }) {
                    NavigationStack {
                        Group {
                            if let source {
                                message(source)
                            } else if let notice {
                                Text(notice).padding()
                            } else {
                                ProgressView("Åbner kildemailen…")
                            }
                        }
                        .musePageSurface()
                        .navigationTitle("Kildemail")
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { open = false } } }
                    }.task {
                        do {
                            let result: Source = try await api.moduleJSON("mail-appointments/\(botID.uuidString)/\(appointment.id.uuidString)/source", timeout: 75)
                            try Task.checkCancellation()
                            source = result
                        } catch {
                            if Task.isCancelled { return }
                            if case APIError.http(_, let problem) = error, let detail = problem?.message { notice = detail }
                            else { notice = "Kildemailen kunne ikke hentes. Tjek forbindelsen til PC’en og Gmail." }
                        }
                    }.privacySensitive()
                }
        } else {
            Text("Dette forslag mangler en kontrolleret kildelinje.").font(.caption)
            if let link = Self.gmail(appointment.gmailThread) {
                Link("Åbn samtalen i Gmail", destination: link).frame(minHeight: 44)
            }
        }
    }

    private func message(_ source: Source) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if source.quote.isEmpty {
                        Text("Agenten kunne ikke bekræfte tidspunktet i en bestemt linje.").font(.callout)
                    }
                    if !source.before.isEmpty { Text(verbatim: source.before) }
                    if !source.quote.isEmpty {
                        Text(verbatim: source.quote)
                            .fontWeight(.semibold)
                            .padding(10)
                            .background(Color.accentColor.opacity(0.17), in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityLabel("Kildested. " + source.quote)
                            .id("evidence")
                    }
                    if !source.after.isEmpty { Text(verbatim: source.after) }
                    if let url = Self.gmail(source.threadID) {
                        Link("Åbn samtalen i Gmail", destination: url).frame(minHeight: 44)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding()
            }.onAppear { if !source.quote.isEmpty { reader.scrollTo("evidence", anchor: .center) } }
        }
    }
}

@MainActor private struct AgentGmailReview: View {
    let api: LiveAPI
    let bot: VillageBot
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MailAppointmentsView(api: api, bot: bot)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
    }
}

struct AgentReplyCard: Codable, Sendable {
    let title: String
    let items: [String]

    static func decode(_ reply: String) -> Self? {
        let data = ModelJSON.payload(reply)
        guard data.count <= 8_000,
              let card = try? JSONDecoder().decode(Self.self, from: data),
              (1...120).contains(card.title.count), (1...8).contains(card.items.count),
              card.items.allSatisfy({ (1...450).contains($0.count) }) else { return nil }
        return card
    }

    var plainText: String { ([title] + items.map { "• " + $0 }).joined(separator: "\n") }
}

enum AgentLocalTool {
    static let instructions = """
        Du kan regne med calculator og finde datoen med date. Når et spørgsmål kræver dem,
        kan du først svare med kun JSON, f.eks. {"tool":"calculator","input":"859*0.17"}
        eller {"tool":"date","input":"14"} for dato om 14 dage, og 0 for dato og klokkeslæt nu.
        Brug et fortegn for dage før i dag. Du kan bede om ét opslag ad gangen, hvis næste opslag afhænger af svaret.
        Afslut med et almindeligt svar, når du har de oplysninger, brugeren bad om.
        """

    static let calendarInstructions = """
        calendar læser antal aftaler og deres tider på én dag. Brug {"tool":"calendar","input":"0"} for i dag,
        1 for i morgen eller et andet helt antal dage fra i dag.
        """

    static func asksAboutOwnCalendar(_ text: String) -> Bool {
        guard !AgentToolDiscovery.asksAboutCalendarTools(text) else { return false }
        let pattern = #"\b(?:min kalender|mine (?:aftaler|møder)|(?:aftaler|møder) har jeg|my (?:calendar|appointments|meetings|schedule)|(?:meetings|appointments) do I have)\b"#
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func answer(_ reply: String, now: Date = .now, calendar: Calendar = .current) -> String? {
        guard let calls = requests(reply), calls.count == 1 else { return nil }
        return answer(calls[0], now: now, calendar: calendar)
    }

    static func answer(_ request: Request, now: Date, calendar: Calendar) -> String? {
        switch request.tool {
        case "calculator":
            guard let value = calculate(request.input) else { return "Regnestykket kunne ikke beregnes." }
            return "Lommeregnerens resultat: " + value.formatted(.number.precision(.fractionLength(0...10)))
        case "date":
            guard let days = Int(request.input), (-3_650...3_650).contains(days),
                  let date = calendar.date(byAdding: .day, value: days, to: now) else { return "Datoen kunne ikke beregnes." }
            let style = Date.FormatStyle(date: .complete, time: days == 0 ? .shortened : .omitted,
                                         locale: Locale(identifier: "da_DK"), calendar: calendar, timeZone: calendar.timeZone)
            return "Dato og klokkeslæt på iPhone: " + date.formatted(style)
        default:
            return nil
        }
    }

    static func calculate(_ raw: String) -> Double? { AgentCalculator.calculate(raw) }

}

struct AgentWebSources: Decodable, Sendable {
    struct Source: Codable, Sendable, Identifiable {
        let title: String
        let url: URL
        let readPage: Bool
        var excerpt: String? = nil
        var publishedAt: String? = nil
        var published: Date? {
            guard let raw = publishedAt, raw.count <= 40 else { return nil }
            let iso = ISO8601DateFormatter()
            if let date = iso.date(from: raw) { return date }
            iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
            if let date = iso.date(from: raw) { return date }
            guard raw.count == 10 else { return nil }
            let day = DateFormatter()
            day.locale = Locale(identifier:"en_US_POSIX")
            day.dateFormat = "yyyy-MM-dd"
            day.isLenient = false
            guard let date = day.date(from: raw), day.string(from: date) == raw else { return nil }
            return date
        }
        var claim: String? = nil
        var stance: String? = nil
        var id: URL { url }

        var isWeb: Bool {
            ["https", "http"].contains(url.scheme?.lowercased() ?? "") && url.host != nil && url.user == nil && url.password == nil
        }
    }
    let context: String
    let sources: [Source]
    var indexedExcerpts: Bool?
}

struct PCBotToolScope: Equatable, Sendable {
    let owner: UUID
    let target: String
    struct Disabled: LocalizedError {
        var errorDescription: String? { "Værktøjet er slået fra for denne bot. Slå det til under PC-værktøjer." }
    }
    static let titles = ["read_repository_file":"Læs kodefil", "search_repository":"Søg i kode",
        "generate_image":"Lav billede", "create_video":"Lav video", "studio_video_status":"Hent videostatus",
        "studio_video_models":"Vis videomodeller", "create_code_proposal":"Lav kodeforslag"]
    private func key(_ name: String) -> String {
        "FadedAI.pc.disabled." + owner.uuidString + "." + Data(target.utf8).base64EncodedString() + "." + name
    }
    func allowed(_ name: String, store: UserDefaults = .standard) -> Bool {
        Self.titles[name] != nil && !store.bool(forKey:key(name))
    }
    func set(_ enabled: Bool, _ name: String, store: UserDefaults = .standard) {
        if enabled { store.removeObject(forKey:key(name)) } else { store.set(true, forKey:key(name)) }
    }
    func require(_ name: String, on pc: String) throws {
        guard target == pc, allowed(name) else { throw Disabled() }
    }
}
private enum PCBotScopeKey: EnvironmentKey {
    static let defaultValue: PCBotToolScope? = nil
}
extension EnvironmentValues {
    var pcBotTools: PCBotToolScope? {
        get { self[PCBotScopeKey.self] }
        set { self[PCBotScopeKey.self] = newValue }
    }
}

@MainActor struct AgentPCToolsView: View {
    let api: LiveAPI
    let botID: UUID
    @Environment(\.dismiss) private var dismiss

    private var scope: PCBotToolScope { .init(owner: botID, target: api.queueTargetID) }
    @State private var disabled = Set<String>()
    private struct Discovery: Decodable {
        struct Server: Decodable { let server: String; let available: Bool; let tools: [String] }
        let botID: UUID
        let servers: [Server]
    }
    @State private var discoveryError: ClaudeGuidedError?
    @State private var servers: [Discovery.Server] = []
    @State private var notice = ""
    @State private var loading = false
    private func discover() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        servers = []
        discoveryError = nil
        notice = "Leder efter værktøjer …"
        do {
            let response: Discovery = try await api.moduleJSON("phone/tools", timeout: 10,
                query: [URLQueryItem(name:"botID", value:botID.uuidString)])
            guard response.botID == botID, !Task.isCancelled else { throw CancellationError() }
            disabled = Set(response.servers.flatMap(\.tools).filter { !scope.allowed($0) })
            servers = response.servers
            notice = "Tjekket kl. " + Date().formatted(date:.omitted, time:.standard)
        } catch {
            guard !Task.isCancelled else { return }
            discoveryError = ClaudeGuidedError(whatHappened: "Listen fra din PC kunne ikke hentes.",
                whatItMeans: "Parringen er bevaret. Du kan stadig bruge værktøjerne på din iPhone.",
                whatYouCanDo: "Tjek PC-forbindelsen og hent listen igen")
        }
    }

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    AgentBuiltTools(api: api)
                } label: { Label("Byg og brug værktøjer", systemImage: "hammer") }
                NavigationLink {
                    AgentPCImageView(api: api, botID: botID)
                } label: { Label("Lav billede", systemImage: "photo") }
                NavigationLink {
                    PCVideoGenerationView(api: api, initialPrompt: "")
                } label: { Label("Lav video", systemImage: "film") }
                NavigationLink {
                    BatchReviewView(api: api)
                } label: { Label("Kodeforslag", systemImage: "curlybraces") }
                Section("Fundet på din PC") {
                    Text("Valget gælder denne bot på denne PC. Samme værktøj i flere grupper deler indstilling.").font(.caption)
                    ForEach(servers, id: \.server) { item in
                        DisclosureGroup {
                            if !item.available { Text("Tjenesten svarer ikke") }
                            else if item.tools.isEmpty { Text("Ingen værktøjer fundet") }
                            ForEach(item.tools, id: \.self) { name in
                                if let title = PCBotToolScope.titles[name] {
                                    Toggle(title, isOn: Binding(get: { !disabled.contains(name) }, set: { enabled in
                                        scope.set(enabled,name)
                                        if enabled { disabled.remove(name) } else { disabled.insert(name) }
                                    }))
                                } else { Text(name + " · ikke tilkoblet").foregroundStyle(.secondary) }
                            }
                        } label: { Text(item.server == "pc" ? "PC" : "Kodeprojekter") }
                    }
                    if let discoveryError {
                        ClaudeGuidedErrorView(error: discoveryError, onAction: { Task { await discover() } })
                    } else {
                        Text(notice).font(.caption)
                        Button("Tjek igen") { Task { await discover() } }.disabled(loading)
                    }
                }.museRowSurface()
            }.musePageSurface()
            .task(id: botID) { await discover() }
            .navigationTitle("Agentens PC-værktøjer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }.environment(\.pcBotTools, scope)
    }
}

@MainActor private struct AgentPCImageView: View {
    let api: LiveAPI
    let botID: UUID
    @State private var useStyle = true
    @State private var prompt = ""
    @State private var image: UIImage?
    @State private var running: Task<Void, Never>?
    @State private var notice: String?
    private var description: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var style: AgentImageTasteStyle? { AgentImageTasteStyle.selected(for: botID) }
    private var generatedPrompt: String { useStyle ? style?.applying(to: description) ?? description : description }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedDetailText("Din beskrivelse sendes til den parrede PC, når du trykker Lav billede.")
                TextField("Beskriv billedet", text: $prompt, axis: .vertical)
                    .lineLimit(3...6)
                    .disabled(running != nil)
                if let style {
                    Toggle("Brug min billedstil · " + style.title, isOn: $useStyle).disabled(running != nil)
                    if useStyle && generatedPrompt.unicodeScalars.count > 1_000 {
                        FadedDetailText("Forkort beskrivelsen, eller slå billedstilen fra.")
                    }
                }
                FadedPrimaryButton("Lav billede", icon: "wand.and.stars", action: generate)
                    .disabled(running != nil || !(1...1_000).contains(generatedPrompt.unicodeScalars.count))
                if running != nil { ProgressView("PC’en genererer billedet…") }
                if let notice { FadedDetailText(notice) }
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(.rect(cornerRadius: FadedRadius.medium))
                        .accessibilityLabel("Genereret billede")
                    Button("Slet billedvisning", systemImage: "trash", role: .destructive) {
                        self.image = nil
                    }
                    .frame(minHeight: 44)
                    .disabled(running != nil)
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 580)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .navigationTitle("Lav billede på PC")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { running?.cancel() }
    }

    private func generate() {
        let input = generatedPrompt
        guard running == nil, (1...1_000).contains(input.unicodeScalars.count) else { return }
        notice = nil
        running = Task {
            defer { running = nil }
            do {
                try PCBotToolScope(owner: botID, target: api.queueTargetID).require("generate_image", on: api.queueTargetID)
                let data = try await api.v2GenerateImage(prompt: input)
                try Task.checkCancellation()
                guard let generated = UIImage(data: data) else { throw APIError.malformed }
                image = generated
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                if case APIError.http(_, let problem) = error, let message = problem?.message { notice = message }
                else { notice = "Billedet kunne ikke laves. Tjek PC-forbindelsen og billedmodellen." }
            }
        }
    }
}

extension AgentWebSources {
    static func report(_ sources:[Source], query:String = "") -> FadedEvidence.Report {
        FadedEvidence.assess(sources.prefix(12).map { .init(url:$0.url,text:$0.excerpt ?? "",read:$0.readPage,published:$0.published) },query:query)
    }
    func comparingEvidence(query:String = "") -> Self {
        var result = sources
        let report = Self.report(sources,query:query)
        for (i,j,claim) in report.conflicts where result[i].stance == nil && result[j].stance == nil {
            result[i].claim = claim
            result[i].stance = "supports"
            result[j].claim = claim
            result[j].stance = "disputes"
        }
        let note = sources.isEmpty || context.isEmpty ? "" : "Kildekontrol af op til 12 uddrag. " + report.summary + "\n"
        return Self(context:note + context, sources:result, indexedExcerpts:indexedExcerpts)
    }
}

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
