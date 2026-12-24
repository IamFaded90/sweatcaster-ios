import Foundation
import SwiftUI

// MARK: - Startside til Landsbyen (Muse, 22. december 2026)
//
// Ny, additiv indgangsvisning bygget ud fra funktionslisten (zip-pakkens
// 01-Funktioner / 02-Skærmkort, området "Landsbyen": besøg agenterne, følg
// deres aktiviteter, skift mellem bygninger, rum og kontor; landsby dag/nat).
//
// Landsbyens egne visninger er IKKE ændret: VillageMapView,
// VillageOfficeView, PixelOfficeView og VillageBuildingRoomView er urørte.
// De fire indgange er injicérbare lukninger, og de ER bundet ét sted —
// i AgentHub (bruger-godkendt 22. december 2026, NY-C34 løst i kopien):
// hubben viser startsiden først ved indgangen via Landsbyen
// (villageOnly, sat fra HomeView: space == .village), og lukningerne
// sætter hubbens egne tilstande — kortet afsløres, en zone åbnes med
// selectedBuilding + showBuilding (samme vej som kortets bygningstryk),
// og kontoret med showOffice (samme vej som kortets "Kontor"-knap).
// Lukningerne er påkrævede (PRIORITET 2): de har ingen tomme
// standardhandlinger (= {} / { _ in }), så et kaldested, der ikke binder
// alle fire, kan ikke kompileres — ingen knap på startsiden kan stå uden
// virkning. Eneste kaldested i kopien er AgentHub.villageStartPage, som
// binder alle fire (gennemgået 22. december 2026: hovedknappen, alle
// VillageZoneID-bygningskort og kontorknappen; Runde B tilføjede
// beboerrækkerne som fjerde binding, onOpenBot, der åbner bottens
// eksisterende localBot-ark i hubben).
//
// Datakilderne er landsbyens egne, læst præcis som de eksisterende flader
// gør det — intet er opfundet:
// - Beboerlisten: VillageBot.list(from: MigratedAppData.shared.villageBots),
//   samme kilde som HomeNavigation og AgentHub (localBotsData), læst som
//   beregnet værdi i body — samme mønster som VillageBotProfile og
//   VillageBotLibrary (savedBots -> VillageBot.list). MigratedAppData er
//   @Observable, og saveVillageBots opdaterer dens cachedBots, så listen
//   genlæses, når en bot oprettes, ændres eller slettes; der er bevidst
//   intet @State-øjebliksbillede og ingen onAppear-læsning.
// - Portrætter: VillageBotAvatar (landsbyens egen avatarvisning).
// - Bygninger: VillageZoneID.allCases med zonens title og buildingAsset,
//   hentet gennem VillageProductionArt — samme asset-pipeline som kortet.
// - Dag/nat: samme regel som AgentHubs villageMap — AppStorage
//   villageLightMode ("night", eller "auto" og klokken < 7 eller >= 22).
//   Hubben bruger sin virtuelle simulatorklokke; startsiden har ingen
//   simulator og bruger derfor enhedens klokke med samme tærskler.
// Levende aktiviteter (hvem der arbejder, sover eller er på café lige nu)
// findes kun i simulatoren inde i landsbyen; startsiden viser derfor
// beboernes roller og ingen opfundne statusser.

@MainActor
struct VillageStartView: View {
    /// Åbn landsbyen gennem den eksisterende indgang (hubbens kort).
    /// Påkrævet: ingen tom standardhandling — kaldestedet skal binde den.
    let onEnterVillage: () -> Void
    /// Åbn et bestemt rum gennem hubbens eksisterende showBuilding-indgang.
    /// Påkrævet: ingen tom standardhandling — kaldestedet skal binde den.
    let onOpenZone: (VillageZoneID) -> Void
    /// Åbn kontoret gennem hubbens eksisterende showOffice-indgang.
    /// Påkrævet: ingen tom standardhandling — kaldestedet skal binde den.
    let onOpenOffice: () -> Void

    /// Åbn den valgte bots præcise flade inde i landsbyen (hubbens
    /// eksisterende localBot-ark). Påkrævet som de øvrige lukninger:
    /// ingen tom standardhandling — kaldestedet skal binde den.
    let onOpenBot: (VillageBot) -> Void

    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    private var boardStyle: Bool { palette.theme == .faded && !opaque && contrast != .increased }
    private var accent: Color { boardStyle ? FadedBoardTheme.accent : palette.lime }

    @AppStorage(AppStorageKeys.villageLightMode) private var villageLightMode = "auto"
    // QoL 10.1: de samme gemte kortindstillinger som hubben bruger
    // (AppStorageKeys.villageMapNames / villageMapZoom), så de kan
    // rettes direkte her på startsiden med de samme nøgler.
    @AppStorage(AppStorageKeys.villageMapNames) private var villageShowNames = false
    @AppStorage(AppStorageKeys.villageMapZoom) private var villageZoom = 1.0
    /// 10A: Frivilligt, lokalt vejr. Brugeren skriver selv en kort note
    /// (fx "Regn i dag"), som kun gemmes på denne telefon via AppStorage.
    /// Der bruges ingen placering, intet netkald og ingen vejrtjeneste —
    /// uden brugerens eget valg vises der intet vejr overhovedet.
    @AppStorage("village.start.localWeatherEnabled") private var localWeatherEnabled = false
    @AppStorage("village.start.localWeatherNote") private var localWeatherNote = ""
    /// Samme reaktive mønster som VillageBotProfile/VillageBotLibrary:
    /// rå data fra den eksisterende kilde, listen afledt i body. Når
    /// MigratedAppData.shared (en @Observable) får nye bots via
    /// saveVillageBots, genlæses listen ved næste body-gennemløb.
    private var savedBots: Data { MigratedAppData.shared.villageBots }
    private var bots: [VillageBot] { VillageBot.list(from: savedBots) }

    /// Samme dag/nat-regel som AgentHub.villageMap, på enhedens klokke.
    private var isNight: Bool {
        let hour = Calendar.current.component(.hour, from: Date())
        return villageLightMode == "night"
            || (villageLightMode == "auto" && (hour < 7 || hour >= 22))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                weatherCard
                mapSettingsCard
                agentsSection
                buildingsSection
                officeCard
                footnote
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background { FadedBackground(variant: .village) }
        .foregroundStyle(palette.text)
        .navigationTitle("Landsbyen")
    }

    // MARK: - Overskrift med dag/nat og hovedindgang

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: isNight ? "moon.fill" : "sun.max.fill")
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text(isNight ? "Nat i landsbyen" : "Dag i landsbyen")
                    .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .fadedGlassSurface(radius: 20, tint: boardStyle ? FadedBoardTheme.glassTint : nil)

            Button(action: onEnterVillage) {
                MuseIllustratedHeader("Terrassen", pose: .terrace, night: isNight)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Terrassen, åbn landsbykortet")
            Text("Besøg dine AI’er, rummene eller kontoret.")
                .font(.subheadline)
                .foregroundStyle(palette.secondary)

            FadedPrimaryButton("Gå ind i landsbyen", icon: "house.lodge", action: onEnterVillage)
            // QoL 10.2: knappen åbner landsbyen med de kortindstillinger,
            // der allerede er gemt på denne telefon (samme nøgler som
            // hubben og kortindstillingerne nedenfor bruger).
            Text("Åbner med dine gemte kortindstillinger.")
                .font(.caption)
                .foregroundStyle(palette.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: FadedRadius.medium)
            if boardStyle {
                shape.fill(FadedBoardTheme.screenGradient)
            } else {
                shape.fill(palette.card)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: FadedRadius.medium)
                .strokeBorder(contrast == .increased ? palette.text : accent.opacity(0.35), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Frivilligt lokalt vejr (10A)

    /// Vises kun, når brugeren selv har slået det til og skrevet en note.
    /// Noten forlader aldrig telefonen: ingen placering, ingen tjeneste.
    private var weatherCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Vis mit eget vejr her", isOn: $localWeatherEnabled)
                .font(.subheadline.weight(.semibold))
            if localWeatherEnabled {
                TextField("Skriv vejret, fx: Sol og stille vejr", text: $localWeatherNote)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Dit eget vejr, kun på denne telefon")
                if !localWeatherNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Label(localWeatherNote, systemImage: "cloud.sun")
                        .font(.subheadline)
                }
                Text("Vejret er kun skrevet af dig og gemt på denne telefon. Ingen placering sendes, og der hentes intet fra en vejrtjeneste.")
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fadedGlassSurface(radius: FadedRadius.medium)
    }

    // MARK: - Kortindstillinger (QoL 10.1, samme nøgler som hubben)

    /// De tre valg, hubben allerede persisterer, vist direkte på
    /// startsiden: lys (samme auto/day/night-værdier som
    /// VillageSettingsView), navne på kortet og zoom (samme
    /// VillageZoomSlider som hubbens panel). Ingen nye nøgler.
    private var mapSettingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            FadedSectionHeader("Kortindstillinger",
                               detail: "Lyset på kortet kan vælges uafhængigt af appens tema.")
            Picker("Lys i landsbyen", selection: $villageLightMode) {
                Text("Følg tiden").tag("auto")
                Text("Daglys").tag("day")
                Text("Aftenlys").tag("night")
            }
            .pickerStyle(.segmented)
            Toggle("Vis botternes navne på kortet", isOn: $villageShowNames)
                .font(.subheadline)
            VillageZoomSlider(zoom: $villageZoom)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fadedGlassSurface(radius: FadedRadius.medium)
    }

    // MARK: - Beboere (landsbyens egen liste og portrætter)

    @ViewBuilder
    private var agentsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            FadedSectionHeader("Dine agenter",
                               detail: "Tryk på en agent for at åbne dens profil i landsbyen.")
            if bots.isEmpty {
                FadedEmptyState(icon: "house.lodge",
                                title: "Ingen agenter endnu",
                                detail: "Åbn Landsbyen for at oprette en agent.")
            } else {
                ForEach(bots) { bot in
                    // 10C: Et tryk på figuren åbner præcis denne bots
                    // profil inde i landsbyen. Luk-knappen i arket fører
                    // tilbage til kortet med samme rumvalg, fordi hubbens
                    // tilstande (selectedBuilding/showOffice) ikke nulstilles.
                    Button { onOpenBot(bot) } label: {
                        HStack(spacing: 12) {
                            VillageBotAvatar(bot: bot, size: 44, radius: 12)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bot.name).font(.headline)
                                if let role = bot.specialty ?? bot.responsibility {
                                    Text(role)
                                        .font(.footnote)
                                        .foregroundStyle(palette.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.secondary)
                                .accessibilityHidden(true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fadedGlassSurface(radius: FadedRadius.medium)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Åbn \(bot.name) i landsbyen")
                }
            }
        }
    }

    // MARK: - Bygninger og rum (VillageZoneID med egne assets)

    private var buildingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            FadedSectionHeader("Bygninger og rum",
                               detail: "Åbner rummet inde i landsbyen.")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(VillageZoneID.allCases, id: \.self) { zone in
                    Button { onOpenZone(zone) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            buildingImage(zone)
                                .frame(height: 72)
                                .frame(maxWidth: .infinity)
                                .clipped()
                            Text(zone.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.text)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fadedGlassSurface(radius: FadedRadius.medium)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Åbn \(zone.title)")
                }
            }
        }
    }

    @ViewBuilder
    private func buildingImage(_ zone: VillageZoneID) -> some View {
        if let image = VillageProductionArt.image(zone.buildingAsset) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .accessibilityHidden(true)
        } else {
            Image(systemName: fallbackSymbol(zone))
                .font(.system(size: 30))
                .foregroundStyle(accent)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
    }

    /// Kun en reserve, hvis en bygnings asset ikke findes i bundlet.
    private func fallbackSymbol(_ zone: VillageZoneID) -> String {
        switch zone {
        case .research: "flask"
        case .video: "video"
        case .cafe: "cup.and.saucer"
        case .sleep: "moon.zzz"
        }
    }

    // MARK: - Kontoret

    private var officeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            FadedSectionHeader("Kontoret",
                               detail: "Se agenterne ved deres skriveborde og åbn deres computere.")
            Button(action: onOpenOffice) {
                Label("Åbn kontoret", systemImage: "desktopcomputer")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .fadedGlassSurface(radius: FadedRadius.medium)
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.text)
        }
    }

    private var footnote: some View {
        Text("Aktiviteter lige nu — hvem der arbejder, hviler eller er på café — ses inde i landsbyen.")
            .font(.footnote)
            .foregroundStyle(palette.secondary)
    }
}
