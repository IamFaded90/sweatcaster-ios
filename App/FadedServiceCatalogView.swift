import SwiftUI

struct FadedServiceCatalogView<Destination: View>: View {
    private typealias Entry = FadedServiceCatalog
    private let destination: (FadedCatalogRoute) -> Destination
    @Environment(\.fadedPalette) private var palette
    @State private var query = ""
    @State private var category: Entry.Category?
    @State private var integrated = true

    init(initialQuery: String = "", @ViewBuilder destination: @escaping (FadedCatalogRoute) -> Destination) {
        self.destination = destination
        _query = State(initialValue: initialQuery)
    }

    var body: some View {
        let matches = Entry.results(query, category: category, integrated: integrated)
        VStack(spacing: FadedSpacing.s) {
            filters
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FadedSpacing.s) {
                    FadedDetailText(integrated
                        ? "Åbn en tjeneste for at tjekke adgang og konto."
                        : "Idéer fra kataloget. De kan ikke tilsluttes her og har ingen adgang til dine data.")
                    if matches.isEmpty {
                        empty
                    } else {
                        ForEach(matches) { entry in row(entry) }
                    }
                }
                .padding(.bottom, FadedSpacing.edge)
            }
            .scrollDismissesKeyboard(.immediately)
            .id("\(integrated)-\(category?.rawValue ?? "")")
        }
        .padding(.horizontal, FadedSpacing.edge)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background { FadedBackground() }
        .navigationTitle("Tjenestebibliotek")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Søg på navn eller opgave")
    }

    private var filters: some View {
        VStack(spacing: FadedSpacing.xs) {
            Picker("Vis tjenester", selection: $integrated) {
                Text("I FadedAI").tag(true)
                Text("Idéer").tag(false)
            }
            .pickerStyle(.segmented)
            HStack {
                Menu {
                    Picker("Kategori", selection: $category) {
                        Text("Alle kategorier").tag(Entry.Category?.none)
                        ForEach(Entry.Category.allCases, id: \.self) { option in
                            Label(option.title, systemImage: option.symbol).tag(Optional(option))
                        }
                    }
                } label: {
                    Label(category?.title ?? "Alle kategorier", systemImage: "line.3.horizontal.decrease.circle")
                        .font(FadedTypography.action)
                        .frame(minHeight: 44)
                }
                Spacer()
                if category != nil || !query.isEmpty {
                    Button("Nulstil") { category = nil; query = "" }
                        .font(FadedTypography.action)
                        .frame(minHeight: 44)
                }
            }
        }
        .tint(palette.cyan)
    }

    private var empty: some View {
        let other = Entry.results(query, category: category, integrated: !integrated)
        return FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                Text("Ingen match her").font(.headline)
                if other.isEmpty {
                    FadedDetailText("Prøv et andet søgeord, eller nulstil dit filter.")
                } else {
                    Button(integrated ? "Se match under Idéer" : "Se match i FadedAI") {
                        integrated.toggle()
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }

    @ViewBuilder private func row(_ entry: Entry) -> some View {
        if let route = entry.route {
            NavigationLink {
                destination(route)
            } label: {
                FadedCard {
                    HStack(spacing: FadedSpacing.m) {
                        icon(entry)
                        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                            Text(entry.name).font(.headline)
                            Text(route.label).font(.caption.weight(.medium)).foregroundStyle(palette.cyan)
                            FadedDetailText(entry.summary)
                            if let example = entry.example {
                                Text(example).font(.footnote).foregroundStyle(palette.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(palette.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Åbner indstillinger eller adgang for tjenesten")
        } else {
            FadedCard {
                HStack(spacing: FadedSpacing.m) {
                    icon(entry)
                    VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                        Text(entry.name).font(.headline)
                        Text(entry.summary).font(.subheadline)
                        Text(entry.connection).font(.footnote).foregroundStyle(palette.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityHint("Kun en idé fra kataloget")
        }
    }

    @ViewBuilder private func icon(_ entry: Entry) -> some View {
        if case .composio(let slug)? = entry.route, !slug.isEmpty {
            ComposioLogo(slug: slug, size: 38, fallback: entry.category.symbol)
        } else {
            Image(systemName: entry.category.symbol)
            .foregroundStyle(palette.cyan)
            .frame(width: 38, height: 38)
            .background(palette.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: FadedRadius.small))
            .accessibilityHidden(true)
        }
    }
}
