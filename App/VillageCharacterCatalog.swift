import SwiftUI

/// A figure is a saved choice, independent of name, voice and profile photograph.
enum VillageCharacterCatalog {
    struct Character: Identifiable {
        let id: String
        let name: String
        let detail: String
        let female: Bool
    }

    static let all: [Character] = [
        .init(id: "adam", name: "Adam", detail: "Briller · petroljakke", female: false),
        .init(id: "atlas", name: "Atlas", detail: "Blond · værktøjsbælte", female: false),
        .init(id: "milo", name: "Milo", detail: "Hue · grøn skjorte", female: false),
        .init(id: "noah", name: "Noah", detail: "Hovedtelefoner · lys frakke", female: false),
        .init(id: "theo", name: "Theo", detail: "Hestehale · kamera", female: false),
        .init(id: "eva", name: "Eva", detail: "Krøller · gul jakke", female: true),
        .init(id: "luna", name: "Luna", detail: "Sølvhår · mørk hættetrøje", female: true),
        .init(id: "iris", name: "Iris", detail: "Fletning · grøn blazer", female: true),
        .init(id: "nova", name: "Nova", detail: "Pink hår · limejakke", female: true),
        .init(id: "saga", name: "Saga", detail: "Lys fletning · strik", female: true)
    ]
    static let lumi = Character(id: "lumi", name: "Lumi", detail: "Lys fletning · lilla tøj", female: true)
    // Keep the original ordering for legacy UUID assignments.
    private static let legacy = ["adam", "eva", "atlas", "luna", "milo", "iris", "noah", "nova", "saga", "theo"]

    /// Maskotintegration (FadedAI 1.0): de tre nye figurer fra mediepakken.
    /// Nøglen er mappenavnet i pakken og i app-bundlens Mascots-mappe.
    /// De står bevidst UDEN for `all`: `initial` og `availableDefault`
    /// tildeler dem derfor aldrig automatisk til en bot — en maskotfigur
    /// findes kun på en bot, når brugeren selv har valgt den i galleriet.
    static let mascots: [Character] = [
        .init(id: "twists-mand", name: "Twists-manden", detail: "Snoede lokker · hue · cowboyjakke", female: false),
        .init(id: "hestehale-dame", name: "Hestehale-damen", detail: "Høj hestehale · grå hættetrøje", female: true),
        .init(id: "space-buns-dame", name: "Space buns-damen", detail: "To knolde i håret · hvide striber · camojakke", female: true)
    ]

    static func isMascot(_ value: String) -> Bool { mascots.contains(where: { $0.id == value }) }

    /// Vist navn for en figur-nøgle. Slutgennemgang punkt 1 (P1-4/P1-5):
    /// profil- og redigeringstekster slog før den rå nøgle op med
    /// `.capitalized`, så maskotterne stod som "Twists-mand" i stedet for
    /// "Twists-manden". Slå altid navnet op her i stedet.
    static func displayName(forID id: String) -> String? {
        (all + mascots + [lumi]).first(where: { $0.id == id })?.name
    }

    static func valid(_ value: String?, for id: UUID? = nil) -> String? {
        if id == VillageBot.lumiID, value == lumi.id { return value }
        guard let value, all.contains(where: { $0.id == value }) || isMascot(value) else { return nil }
        return value
    }

    static func initial(name: String, id: String) -> String {
        if UUID(uuidString: id) == VillageBot.lumiID { return lumi.id }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if legacy.contains(name) { return name }
        let hash = id.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return legacy[Int(hash % UInt64(legacy.count))]
    }

    static func availableDefault(preferred: String, among profiles: [VillageBot]) -> String {
        availableDefault(preferred: preferred, occupied: Set(profiles.map(\.villageFigure)))
    }

    private static func availableDefault(preferred: String, occupied: Set<String>) -> String {
        guard occupied.contains(preferred), let character = all.first(where: { $0.id == preferred }) else {
            return preferred
        }
        let free = all.filter { !occupied.contains($0.id) }
        return free.first(where: { $0.female == character.female })?.id ?? free.first?.id ?? preferred
    }

    /// Keep chosen figures and the first occurrence of every other figure before filling gaps in older rosters.
    static func resolveRoster(_ profiles: [VillageBot]) -> [VillageBot] {
        var result = profiles
        var occupied = Set(profiles.filter { $0.villageFigureWasPicked || $0.id == VillageBot.lumiID }.map(\.villageFigure))
        var collisions: [Int] = []
        for index in profiles.indices {
            let profile = profiles[index]
            guard !profile.villageFigureWasPicked, profile.id != VillageBot.lumiID else { continue }
            if !occupied.insert(profile.villageFigure).inserted { collisions.append(index) }
        }
        for index in collisions {
            let figure = availableDefault(preferred: result[index].villageFigure, occupied: occupied)
            result[index].villageFigure = figure
            occupied.insert(figure)
        }
        return result
    }

    static func resolved(name: String, id: String, defaults: UserDefaults = .standard) -> String {
        valid(defaults.string(forKey: key(id)), for: UUID(uuidString: id)) ?? initial(name: name, id: id)
    }

    /// Læs kun en kendt figur til låseskærmen. Slå aldrig en bots egne billeder op.
    static func indexedFigure(for id: UUID, defaults: UserDefaults = .standard) -> String? {
        valid(defaults.string(forKey: key(id.uuidString)), for: id)
    }

    /// Derived render index. The profile JSON remains the authoritative source and travels in backups.
    static func index(_ profiles: [VillageBot], defaults: UserDefaults = .standard) {
        for profile in profiles {
            defaults.set(profile.villageFigure, forKey: key(profile.id.uuidString))
        }
    }

    private static func key(_ id: String) -> String { "village.figure.v2." + id.lowercased() }
}

struct VillageFigurePicker: View {
    @Binding var selection: String
    var occupied: Set<String> = []
    var includeLumi = false
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Din bot, din figur").font(.largeTitle.bold())
                Text("Vælg mellem landsbyens 10 figurer eller de tre nye maskotter. Figuren bliver den samme, når du skifter navn eller profilbillede.")
                    .foregroundStyle(palette.secondary)
                if includeLumi { choice(VillageCharacterCatalog.lumi) }
                group("Mænd", female: false)
                group("Kvinder", female: true)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Maskotter").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 240 : 145))], spacing: 12) {
                        ForEach(VillageCharacterCatalog.mascots) { character in
                            choice(character)
                        }
                    }
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background { FadedBackground(variant: .village) }
        .navigationTitle("Landsbyfigur")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func group(_ title: String, female: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 240 : 145))], spacing: 12) {
                ForEach(VillageCharacterCatalog.all.filter { $0.female == female }) { character in
                    choice(character)
                }
            }
        }
    }

    /// Maskotfigurer vises med deres eget portræt fra Mascots-mappen i
    /// bundlen; landsbyfigurer som hidtil med produktionskunstens still.
    /// Mangler en fil, viser kortet ingen figur — aldrig en anden figur.
    @ViewBuilder private func figureImage(_ character: VillageCharacterCatalog.Character) -> some View {
        if VillageCharacterCatalog.isMascot(character.id) {
            if let image = FadedMascotFigure.portraitImage(character.id) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(height: 112).frame(maxWidth: .infinity).clipped()
            }
        } else if let image = VillageProductionArt.still(character: character.id) {
            Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                .frame(height: 112)
        }
    }

    private func choice(_ character: VillageCharacterCatalog.Character) -> some View {
        let selected = selection == character.id
        let used = occupied.contains(character.id)
        let selectionInk = palette.isDark ? palette.lime : Color(red: 0.04, green: 0.39, blue: 0.31)
        return Button { selection = character.id } label: {
            VStack(spacing: 8) {
                figureImage(character)
                HStack(spacing: 6) {
                    Text(character.name).font(.headline)
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(selectionInk) }
                }
                Text(character.detail).font(.caption).foregroundStyle(palette.secondary)
                    .multilineTextAlignment(.center)
                if used { Text("I brug").font(.caption2.bold()).foregroundStyle(palette.secondary) }
            }
            .frame(maxWidth: .infinity, minHeight: 172)
            .padding(12)
            .fadedGlassSurface(radius: 20)
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(selected ? selectionInk : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .disabled(used && !selected)
        .foregroundStyle(palette.text)
        .accessibilityLabel("\(character.name), \(character.detail)")
        .accessibilityValue(used ? "Bruges af en anden agent" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
