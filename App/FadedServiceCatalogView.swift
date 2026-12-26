import SwiftUI

@MainActor final class CatalogSession: ObservableObject {
    struct Check {
        let date = Date()
        let message: String
        let error: Bool
        var readAccountID: String? = nil
    }
    @Published var checks: [String: Check] = [:]
}

extension FadedServiceCatalog {
    var toolkit: String? {
        if id.hasPrefix("composio:") { return String(id.dropFirst("composio:".count)) }
        if id == "onedrive" { return "one_drive" }
        if ["composio", "apple", "cloud", "pc", "mcp"].contains(id) { return nil }
        return ComposioDirectory.toolkit(for: id)
    }

    static var directoryEntries: [Self] { services + suggestions }

    static func resolve(_ id: String) -> Self? {
        if let local = directoryEntries.first(where: { $0.id == id || $0.toolkit == id }) { return local }
        guard ComposioDirectory.valid(id),
              ComposioDirectory.readableToolkits.contains(id) || ComposioDirectory.additionalToolkits.contains(id) else { return nil }
        return .extra(toolkit: id, name: ComposioDirectory.name(for: id))
    }

    var hasPhoneRoute: Bool {
        directID != nil || toolkit != nil || ["apple", "cloud", "huggingface", "composio", "exa", "tavily"].contains(id)
    }

    var connectionLabel: String {
        if hasPhoneRoute && usesPC { return "iPhone og PC" }
        if directID != nil { return "Direkte på iPhone" }
        if id == "exa" || id == "tavily" { return "Websøgning på iPhone" }
        if toolkit != nil { return "iPhone · tjek hos Composio" }
        if let route { return route.label }
        return server == nil ? "Ingen indbygget forbindelse" : "MCP · kræver kontrol"
    }
}

struct ServiceBadge: View {
    let entry: FadedServiceCatalog
    @Environment(\.fadedPalette) private var palette
    private var color: Color {
        switch entry.category {
        case .productivity, .coding: palette.cyan
        case .design, .research: palette.iris
        case .documents, .data: palette.green
        case .automation, .other: palette.purple
        }
    }

    var body: some View {
        let slug = UIImage(named: "Composio-" + entry.id) != nil ? entry.id : (entry.toolkit ?? entry.id)
        if UIImage(named: "Composio-" + slug) != nil {
            ComposioLogo(slug: slug, size: 42, fallback: entry.category.symbol)
        } else {
            Image(systemName: entry.category.symbol)
                .font(.title3.weight(.medium)).foregroundStyle(color)
                .frame(width: 42, height: 42)
                .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
        }
    }
}

struct FadedServiceCatalogView<Destination: View>: View {
    private typealias Entry = FadedServiceCatalog
    private enum Filter: String, CaseIterable {
        case all = "Alle", favorites = "Favoritter", phone = "iPhone uden PC", pc = "Via PC"
        case tested = "Læst på iPhone", account = "Konti via Composio", issues = "Fejl ved kontrol"
        case mcp = "MCP-servere", missing = "Uden forbindelse i appen"
    }

    private let destination: (FadedCatalogRoute) -> Destination
    private let pcAPI: LiveAPI?
    private let providers: [ComposioProviders.Provider]
    private let pcConnected: Bool?
    @Environment(\.fadedPalette) private var palette
    @ObservedObject private var cloud = ComposioCloudAccount.shared
    @ObservedObject private var direct = PhoneDirectStore.shared
    @StateObject private var session = CatalogSession()
    @AppStorage("fadedai.catalog.favorites.v1") private var saved = ""
    @State private var query: String
    @State private var category: Entry.Category?
    @State private var filter = Filter.all
    @State private var found: [String] = []
    @State private var searchNotice: String?
    @State private var searchID: UUID?

    init(initialQuery: String = "", pcAPI: LiveAPI? = nil, providers: [ComposioProviders.Provider] = [],
         pcConnected: Bool? = nil, @ViewBuilder destination: @escaping (FadedCatalogRoute) -> Destination) {
        self.destination = destination
        self.pcAPI = pcAPI
        self.providers = providers
        self.pcConnected = pcConnected
        _query = State(initialValue: initialQuery)
    }

    private var favorites: Set<String> { Set(saved.split(separator: ",").map(String.init)) }
    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func favorite(_ entry: Entry) -> Binding<Bool> {
        Binding(get: { favorites.contains(entry.id) }, set: { value in
            var current = favorites
            if value { current.insert(entry.id) } else { current.remove(entry.id) }
            saved = current.sorted().joined(separator: ",")
        })
    }

    private func lastRead(_ entry: Entry) -> Date? {
        let directCheck: Date? = entry.directID.flatMap { $0 == "mcp" ? nil : direct.checkedAt($0) }
        guard let key = entry.toolkit, cloud.enabled, let check = session.checks[key],
              let id = check.readAccountID,
              cloud.accounts[key]?.contains(where: { $0.id == id && $0.active }) == true else { return directCheck }
        return max(directCheck ?? check.date, check.date)
    }

    private func hasAccount(_ entry: Entry) -> Bool {
        guard let key = entry.toolkit, cloud.enabled else { return false }
        return cloud.accounts[key]?.contains(where: { $0.active }) ?? cloud.toolkits.contains(key)
    }

    private func accepts(_ entry: Entry) -> Bool {
        switch filter {
        case .all: true
        case .phone: entry.hasPhoneRoute
        case .pc: entry.usesPC
        case .favorites: favorites.contains(entry.id)
        case .tested: lastRead(entry) != nil
        case .account: hasAccount(entry)
        case .issues: entry.toolkit.flatMap { session.checks[$0] }?.error == true
        case .mcp: entry.server != nil || entry.id == "mcp"
        case .missing: !entry.hasPhoneRoute && !entry.usesPC && entry.server == nil
        }
    }

    private var matches: [Entry] {
        let base = Entry.directoryEntries
        let baseKeys = Set(base.compactMap(\.toolkit))
        let pinned = favorites.filter { $0.hasPrefix("composio:") }.map { String($0.dropFirst("composio:".count)) }
        let otherKeys = Set(ComposioDirectory.additionalToolkits).union(ComposioDirectory.readableToolkits)
            .union(pinned).union(cloud.accounts.keys).union(cloud.toolkits).union(found).subtracting(baseKeys)
        let extras = otherKeys.filter { $0 != "composio" && ComposioDirectory.valid($0) }
            .map { Entry.extra(toolkit: $0, name: ComposioDirectory.name(for: $0)) }
        let all = base + extras
        let local = Entry.results(query, category: category, in: all)
        let localIDs = Set(local.map(\.id))
        let remote = Set(found)
        let extraMatches = all.filter { row in
            guard !remote.isEmpty, !localIDs.contains(row.id), category == nil || category == row.category,
                  let key = row.toolkit else { return false }
            return remote.contains(key)
        }
        let stars = favorites
        return (local + extraMatches).filter(accepts).sorted { lhs, rhs in
            if stars.contains(lhs.id) != stars.contains(rhs.id) { return stars.contains(lhs.id) }
            if lhs.hasPhoneRoute != rhs.hasPhoneRoute { return lhs.hasPhoneRoute }
            if (lhs.server != nil) != (rhs.server != nil) { return lhs.server != nil }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    var body: some View {
        let rows = matches
        VStack(spacing: FadedSpacing.xs) {
            filters
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FadedSpacing.s) {
                    if searchTerm.isEmpty && category == nil && filter == .all {
                        shortcuts
                    }
                    if (2...100).contains(searchTerm.count) && cloud.enabled { searchMore }
                    HStack {
                        Text(rows.count == 1 ? "1 tjeneste" : "\(rows.count) tjenester")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if filter != .all || category != nil || !query.isEmpty {
                            Button("Nulstil") { reset() }.font(.subheadline)
                        }
                    }.frame(minHeight: 44)
                    if rows.isEmpty { empty }
                    ForEach(rows) { entry in row(entry) }
                }
                .padding(.bottom, FadedSpacing.edge)
            }
            .scrollDismissesKeyboard(.immediately)
            .id(filter.rawValue + (category?.rawValue ?? ""))
        }
        .padding(.horizontal, FadedSpacing.edge)
        .frame(maxWidth: 640).frame(maxWidth: .infinity)
        .background { FadedBackground() }
        .navigationTitle("Tjenestebibliotek")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Søg på navn eller opgave")
        .onChange(of: query) { _, _ in clearSearch() }
        .onDisappear { searchID = nil }
        .onChange(of: cloud.generation) { _, _ in
            clearSearch()
            session.checks = [:]
        }
        .task(id: searchID) {
            guard let current = searchID else { return }
            do {
                let hits = try await cloud.search(searchTerm)
                guard !Task.isCancelled, searchID == current else { return }
                found = hits
                searchNotice = hits.isEmpty ? "Ingen forslag fra Composio." : "Forslag fra Composio er med i listen."
            } catch {
                guard !Task.isCancelled, searchID == current else { return }
                searchNotice = "Composio kunne ikke søge. Prøv igen, eller tjek din nøgle."
            }
            searchID = nil
        }
    }

    private var shortcuts: some View {
        FadedCard(accent: palette.iris) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                NavigationLink { PhoneDirectConnectionsView() } label: {
                    MuseChoice(title: "Google, Microsoft og egen server", icon: "network", height: 75)
                }
                .buttonStyle(MusePress())
                Divider()
                NavigationLink { AgentConnectionPermissionsView() } label: {
                    MuseControlLabel(title: "Vælg konto og AI-adgang", icon: "lock.shield")
                }.buttonStyle(MusePress())
            }
        }
        .tint(palette.iris)
    }

    private var searchMore: some View {
        VStack(alignment: .leading, spacing: 4) {
            if searchID != nil {
                Button("Stop søgning hos Composio") { clearSearch() }.frame(minHeight: 44)
            } else {
                Button { searchID = UUID() } label: {
                    MuseControlLabel(title: "Send søgeord til Composio", icon: "globe")
                }.buttonStyle(MusePress())
            }
            if let searchNotice { FadedDetailText(searchNotice) }
        }
    }

    private func clearSearch() { found = []; searchNotice = nil; searchID = nil }
    private func reset() { filter = .all; category = nil; query = ""; clearSearch() }

    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            HStack { filterControls }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 0) { filterControls }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.subheadline.weight(.semibold))
        .tint(palette.cyan)
    }

    @ViewBuilder private var filterControls: some View {
        Menu {
            Picker("Filtrér", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        } label: {
            Label(filter.rawValue, systemImage: "line.3.horizontal.decrease.circle")
                .frame(minHeight: 44).padding(.horizontal, 10)
                .background(palette.cyan.opacity(0.11), in: Capsule())
        }
        Menu {
            Picker("Kategori", selection: $category) {
                Text("Alle kategorier").tag(Entry.Category?.none)
                ForEach(Entry.Category.allCases, id: \.self) { option in
                    Label(option.title, systemImage: option.symbol).tag(Optional(option))
                }
            }
        } label: {
            Label(category?.title ?? "Alle kategorier", systemImage: category?.symbol ?? "square.grid.2x2")
                .frame(minHeight: 44).padding(.horizontal, 10)
                .background(palette.cyan.opacity(0.11), in: Capsule())
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Ingen tjenester her", systemImage: "magnifyingglass")
        } description: {
            Text(filter == .favorites ? "Tryk på stjernen ved en tjeneste for at gemme den her."
                 : "Prøv et andet søgeord, eller fjern filtrene.")
        } actions: {
            Button("Vis alle tjenester") { reset() }.frame(minHeight: 44)
        }
    }

    private func row(_ entry: Entry) -> some View {
        let star = favorite(entry)
        let provider = providers.first { $0.id == entry.id }
        return FadedCard {
            HStack(spacing: FadedSpacing.s) {
                NavigationLink {
                    ServiceConnectionDetail(entry: entry, pcAPI: pcAPI, pcConnected: pcConnected,
                                            provider: provider, session: session, favorite: star,
                                            destination: destination)
                } label: {
                    HStack(alignment: .top, spacing: FadedSpacing.m) {
                        ServiceBadge(entry: entry)
                        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                            Text(entry.name).font(.headline)
                            Text(entry.summary).font(.subheadline).foregroundStyle(palette.secondary)
                            Text(entry.connectionLabel).font(.caption.weight(.medium)).foregroundStyle(palette.cyan)
                            status(entry, provider: provider)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Åbn adgang og indstillinger")
                Button { star.wrappedValue.toggle() } label: {
                    Image(systemName: star.wrappedValue ? "star.fill" : "star")
                        .foregroundStyle(star.wrappedValue ? palette.iris : palette.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(star.wrappedValue ? "Fjern \(entry.name) fra favoritter" : "Gem \(entry.name) som favorit")
            }
        }
    }

    @ViewBuilder private func status(_ entry: Entry, provider: ComposioProviders.Provider?) -> some View {
        if let server = entry.server,
           let checked = direct.accounts.first(where: { $0.service == "mcp" && $0.endpoint == server.url })?.checked {
            Label("Server tjekket \(checked.formatted(date: .abbreviated, time: .shortened))", systemImage: "server.rack")
                .foregroundStyle(palette.cyan).font(.caption)
        }
        if let check = entry.toolkit.flatMap({ session.checks[$0] }), check.error {
            Label("Fejl hos Composio", systemImage: "exclamationmark.triangle")
                .foregroundStyle(palette.coralText).font(.caption)
        }
        if let date = lastRead(entry) {
            Label("Læst \(date.formatted(date: .abbreviated, time: .shortened))", systemImage: "checkmark.circle.fill")
                .foregroundStyle(palette.green).font(.caption)
        } else if hasAccount(entry) {
            Text("Tidligere registreret hos Composio").font(.caption).foregroundStyle(palette.secondary)
        } else if pcConnected != false && provider?.availability == "ready" && provider?.connected == true {
            Text("Kontrolleret på PC").font(.caption).foregroundStyle(palette.cyan)
        }
    }
}
