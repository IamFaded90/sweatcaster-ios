import SwiftUI

struct VillageCreatorVisit: Identifiable {
    let residentID: String?
    let id = UUID()
}

/// One presentation of the same invitation in the project book and the room.
struct VillageTraditionStatus: View {
    let custom: VillageChronicle.Tradition
    let elapsed: TimeInterval
    let paused: Bool
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(custom.title, systemImage: custom.activity == .community ? "person.2" : "graduationcap")
                .font(.subheadline.bold())
            Text(paused ? "På pause" : custom.countdown(at: elapsed)).font(.caption.monospacedDigit())
            Text(custom.description).font(.caption).foregroundStyle(palette.secondary)
            if custom.celebrations > 0 {
                Text("Gennemførte traditioner her · \(custom.celebrations)").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The small chronicle entry is accessible without leaving cinematic mode.
@MainActor struct VillageCreatorBar: View {
    @ObservedObject var life: VillageLifeSimulator
    var open: () -> Void
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "crown.fill")
                    .font(.title3).foregroundStyle(Color(red: 0.26, green: 0.17, blue: 0.08))
                    .frame(width: 44, height: 44)
                    .background(LinearGradient(colors: [Color(red: 1, green: 0.93, blue: 0.71), .orange],
                                               startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Skaberens gaver").font(.headline)
                    Text(life.chronicle.moments.first?.description(in: life.bots) ?? "Se ønsker, venskaber og fælles projekter")
                        .font(.caption).foregroundStyle(palette.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .padding(12)
            .foregroundStyle(palette.text).fadedGlassSurface(tint: palette.card)
        }
        .buttonStyle(MusePress())
        .accessibilityHint("Åbn landsbybogen og giv en beboer en gave")
    }
}

@MainActor struct VillageCreatorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @ObservedObject var life: VillageLifeSimulator
    let focus: String?
    let onGive: (VillageChronicle.Gift, String) -> Bool
    let onReset: () -> Void
    let onCommunity: (VillageLifeSimulator.CommunityAction, VillageZoneID) -> Bool
    let onOpenPlace: (VillageZoneID) -> Void

    @State private var selected: String?
    @State private var reset = false
    @State private var notice: String?
    @State private var section = 0
    @State private var milestonesOnly = false
    @State private var projectNotice: String?

    private var book: VillageChronicle { life.chronicle }
    private var giftRecipients: [VillageLifeBot] { life.bots.filter { !$0.isVillageOnly } }

    private var chosen: VillageLifeBot? {
        if let id = selected ?? focus { return giftRecipients.first { $0.id == id } }
        return giftRecipients.first
    }
    private func name(_ bot: VillageLifeBot) -> String {
        VillageChronicle.name(bot, among: life.bots)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(life.isDemoClock ? "Demo · alder i hurtigt tempo" : "Min landsby · simuleret liv",
                          systemImage: life.isDemoClock ? "forward.fill" : "leaf.fill")
                        .font(.subheadline.bold()).foregroundStyle(palette.secondary)
                    if let season = book.season {
                        Label(season.rawValue + " · " + season.effect, systemImage: season.symbol)
                            .font(.subheadline)
                    }
                    Picker("Landsbybog", selection: $section) {
                        Text("Beboere").tag(0)
                        Text("Projekter").tag(1)
                        Text("Historie").tag(2)
                    }.pickerStyle(.segmented)
                    switch section {
                    case 0: residents
                    case 1: projects
                    default: journal
                    }
                }
                .padding(FadedSpacing.edge).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .id(section)
            .background { FadedBackground(variant: .village) }
            .foregroundStyle(palette.text)
            .navigationTitle("Skaberens gaver").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
            .confirmationDialog(life.isDemoClock ? "Start demoen forfra?" : "Nulstil landsbybogen?", isPresented: $reset) {
                Button(life.isDemoClock ? "Nulstil demo" : "Slet landsbybog", role: .destructive) {
                    onReset()
                    notice = nil
                    projectNotice = nil
                    selected = nil
                }
                Button("Annuller", role: .cancel) {}
            } message: {
                Text(life.isDemoClock ? "Din gemte landsby berøres ikke." :
                    "Sletter simulerede venskaber, gaver, projekter, historik og fremskridt. Dine AI’er, fødselsdatoer, behov, filer og rigtige opgaver bevares.")
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder private var residents: some View {
        if giftRecipients.isEmpty {
            Text("Tilføj en bot på Kontoret for at give gaver. Andre beboere kan få hjælp i Den levende landsby.")
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(giftRecipients) { bot in
                        Button {
                            selected = bot.id
                            notice = nil
                        } label: {
                            VStack(spacing: 4) {
                                VillageBotSprite(bot: bot, size: 46)
                                Text(name(bot)).font(.caption.bold()).lineLimit(1)
                            }
                            .frame(minWidth: 72).padding(8)
                            .background(palette.card, in: RoundedRectangle(cornerRadius: 16))
                            .overlay { RoundedRectangle(cornerRadius: 16).stroke(chosen?.id == bot.id ? palette.text : .clear, lineWidth: 2) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(name(bot))
                        .accessibilityAddTraits(chosen?.id == bot.id ? .isSelected : [])
                    }
                }.padding(2)
            }
            if let bot = chosen, let person = book.residents[bot.id] {
                biography(bot, person: person)
                gifts(bot, person: person)
                Text(life.isDemoClock ? "Her ældes de en dag for hvert 15. sekund, mens demoen kører. Intet bliver gemt." :
                     "Alder følger kalenderen. Aktiviteter og gavetid står stille, når du går. Gaver ændrer kun spillet.")
                    .font(.caption).foregroundStyle(palette.secondary)
            } else {
                Text("Vælg en beboer fra listen.")
            }
        }
    }

    private func biography(_ bot: VillageLifeBot, person: VillageChronicle.Resident) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(name(bot)).font(.title2.bold())
                Label(life.planDescription(for: bot), systemImage: "figure.walk")
                    .font(.subheadline)
                Label(person.age, systemImage: "birthday.cake")
                Text(person.stage.talent).font(.subheadline)
                if let day = person.stage.nextDay {
                    Text(day - person.days == 1 ? "Næste livsfase om 1 dag" : "Næste livsfase om \(day - person.days) dage")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                Divider()
                need("Energi", bot.needs.energy)
                need("Fællesskab", bot.needs.social)
                need("Arbejdsglæde", bot.needs.fulfillment)
                relationships(bot, person: person)
                if let hosted = person.hosted, hosted > 0 {
                    Label(person.isHost ? "Vært · inviterer oftere på kaffe" : "På vej til vært · \(hosted) af 3 besøg",
                          systemImage: "cup.and.saucer.fill").font(.subheadline)
                }
                if let workshops = person.workshops, workshops > 0 {
                    Label(person.isBuilder ? "Bygmester · hjælper med to trin ad gangen" : "På vej til bygmester · \(workshops) af 3 besøg",
                          systemImage: "hammer.fill").font(.subheadline)
                }
                Text("Erfaring \(person.craft)  ·  Cafébesøg \(person.visits)  ·  Gaver \(person.giftCount)")
                    .font(.caption).foregroundStyle(palette.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @ViewBuilder private func relationships(_ bot: VillageLifeBot, person: VillageChronicle.Resident) -> some View {
        if let favorite = person.favorite {
            Button {
                onOpenPlace(favorite)
            } label: {
                Label("Favorit · \(favorite.title) · \(person.visits(to: favorite)) besøg", systemImage: "heart.fill")
                    .font(.subheadline).frame(minHeight: 44)
            }.accessibilityHint("Åbn stedet")
        }
        if let teacher = life.bots.first(where: { $0.id == person.mentorID }) {
            Label("Mentor · \(name(teacher))", systemImage: "graduationcap.fill")
            Text(person.canTeach ? "Kan selv lære fra sig ved cafébordet." :
                    "\(person.lessons ?? 0) af 3 møder med mentoren · lærer derefter selv fra sig.")
                .font(.caption).foregroundStyle(palette.secondary)
        }
        ForEach(life.bots) { other in
            if let bond = book.bonds.first(where: { $0.other(bot.id) == other.id }) {
                Button {
                    selected = other.id
                    notice = nil
                } label: {
                    HStack {
                        Text(name(other)).font(.subheadline.bold())
                        Spacer()
                        Text("\(bond.name) · \(bond.times)").font(.caption)
                        Image(systemName: "chevron.right").font(.caption)
                    }.frame(minHeight: 44)
                }.accessibilityHint("Besøg denne beboer")
            }
        }
    }

    private func need(_ title: String, _ amount: Double) -> some View {
        ProgressView(value: amount, total: 1) {
            Text(title).font(.caption)
        } currentValueLabel: { Text(amount, format: .percent.precision(.fractionLength(0))).font(.caption.monospacedDigit()) }
    }

    @ViewBuilder private func gifts(_ bot: VillageLifeBot, person: VillageChronicle.Resident) -> some View {
        let delay = book.waitForGift(bot.id)
        let wish = person.wish(bot.needs)
        if life.paused {
            Label("Landsbyen er på pause", systemImage: "pause.circle")
        } else if delay > 0 {
            Label("Næste gave om \(delay) sek.", systemImage: "clock")
        } else {
            Label("Ønsker sig \(wish.title.lowercased())", systemImage: "gift.fill").font(.headline)
        }
        if let notice { Text(notice).font(.callout).accessibilityAddTraits(.updatesFrequently) }
        ForEach(VillageChronicle.Gift.allCases) { gift in
            Button {
                notice = onGive(gift, bot.id) ? "\(name(bot)) fik \(gift.title.lowercased())." : "Gaven kunne ikke gives lige nu."
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: gift.symbol).font(.title3).frame(width: 32)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(gift.title).font(.headline)
                        Text(gift.benefit).font(.caption).foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: person.activeGift == gift ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title3)
                }.padding(14).fadedGlassSurface(tint: palette.card)
            }.buttonStyle(.plain)
                .disabled(life.paused || delay > 0)
                .accessibilityLabel("Giv \(gift.title) til \(name(bot))")
                .accessibilityHint(gift.benefit)
        }
    }

    @ViewBuilder private var projects: some View {
        Text("Beboerne bygger selv. Et opfyldt ønske tæller dobbelt.")
            .font(.callout).foregroundStyle(palette.secondary)
        if life.paused { Label("Landsbyen er på pause", systemImage: "pause.circle") }
        if let projectNotice { Text(projectNotice).font(.callout) }
        if let gathering = book.gathering {
            let helped = life.bots.filter { gathering.helped.contains($0.id) }.map { name($0) }
            let left = max(0, Int(ceil(gathering.until - book.elapsed)))
            FadedCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label(VillageChronicle.Gathering.title(gathering.place), systemImage: "gift.fill")
                        .font(.headline)
                    Text("\(left) sek. tilbage · " + benefit(gathering.place)).font(.callout)
                    Text(helped.isEmpty ? "Afventer første gennemførte besøg." :
                            "Har fået glæde af gaven · " + helped.joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(palette.secondary)
                }
            }
        }
        if let place = book.nextOpening {
            Label("Beboerne vil fejre " + VillageChronicle.project(place) + ", når to har tid til at mødes på caféen i dagtimerne.", systemImage: "party.popper")
                .font(.subheadline)
        }
        ForEach(VillageZoneID.allCases, id: \.self) { zone in
            FadedCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label(VillageChronicle.project(zone), systemImage: book.complete(zone) ? "checkmark.seal.fill" : "hammer.fill")
                        .font(.headline)
                    Text(projectHelp(zone)).font(.subheadline)
                    ProgressView(value: Double(book.steps(zone)), total: Double(VillageChronicle.projectSteps))
                    Text("\(book.steps(zone)) af \(VillageChronicle.projectSteps) · \(zone.title)").font(.caption)
                    if let custom = book.tradition(at: zone) {
                        Divider()
                        VillageTraditionStatus(custom: custom, elapsed: book.elapsed, paused: life.paused)
                        Button { onOpenPlace(zone) } label: {
                            MuseChoice(title: "Besøg " + zone.title, icon: placeIcon(zone), height: 75)
                        }.buttonStyle(MusePress())
                    }
                    proposals(zone)
                    if book.gathering == nil {
                        Button {
                            projectNotice = onCommunity(.invite, zone) ? nil : "Invitationen kunne ikke startes lige nu."
                        } label: {
                            Label(VillageChronicle.Gathering.title(zone), systemImage: "gift")
                                .font(.subheadline.bold()).frame(minHeight: 44)
                        }.disabled(life.paused || giftRecipients.isEmpty)
                        Text("90 sek. · " + benefit(zone)).font(.caption).foregroundStyle(palette.secondary)
                    }
                }
            }
        }
    }
    private func placeIcon(_ zone: VillageZoneID) -> String {
        switch zone {
        case .cafe: "person.3.fill"
        case .sleep: "leaf"
        case .research: "globe"
        case .video: "video"
        }
    }

    private func benefit(_ zone: VillageZoneID) -> String {
        switch zone {
        case .cafe: "En fælles snak giver ekstra fællesskab."
        case .sleep: "Et hvil i haven giver ekstra energi."
        case .research, .video: "En afsluttet øvelse giver ekstra arbejdsglæde."
        }
    }

    @ViewBuilder private func proposals(_ zone: VillageZoneID) -> some View {
        let active = book.improvements(zone)
        let vote = book.ballot(zone)
        if let vote {
            let seconds = max(0, Int(ceil(vote.closes - book.elapsed)))
            Divider()
            Label("Afstemning · \(seconds) sek. tilbage", systemImage: "person.3")
                .font(.subheadline.bold())
            Text("Om lidt vælger landsbyen selv. Du kan også vælge et forslag nu.")
                .font(.caption)
            if vote.classroom == vote.community {
                Text("Ved stemmelighed vælges " + vote.tieBreak.rawValue.lowercased() + ".").font(.caption)
            }
        }
        if vote != nil || !active.isEmpty {
            ForEach(VillageChronicle.Proposal.allCases, id: \.rawValue) { idea in
                if active.contains(idea) {
                    Label(idea.rawValue, systemImage: "checkmark.seal.fill").font(.subheadline.bold())
                } else {
                    Button {
                        decide(idea, at: zone)
                    } label: {
                        Label(vote.map { "\(idea.rawValue) · \($0.count(idea)) stemmer" } ??
                              "Tilføj også " + idea.rawValue.lowercased(), systemImage: "plus.circle")
                            .font(.subheadline.bold()).frame(minHeight: 44)
                    }.disabled(life.paused)
                }
                Text(idea.effect).font(.caption).foregroundStyle(palette.secondary)
            }
            if vote != nil {
                Button { decide(nil, at: zone) } label: {
                    MuseControlLabel(title: "Lad landsbyen vælge nu", icon: "person.3.fill")
                }.buttonStyle(MusePress()).disabled(life.paused)
            }
        }
    }

    private func decide(_ idea: VillageChronicle.Proposal?, at place: VillageZoneID) {
        projectNotice = onCommunity(.choose(idea), place) ? nil : "Afstemningen kunne ikke ændres lige nu."
    }

    private func projectHelp(_ zone: VillageZoneID) -> String {
        switch zone {
        case .research: "Beboerne øver sig i værkstedet. Læselunden giver mere glæde ved hver øvelse."
        case .video: "Øvelser i studiet bygger biografen og giver derefter ekstra arbejdsglæde."
        case .sleep: "Hvilepauser får haven til at gro. En færdig have giver mere energi."
        case .cafe: "Hvert møde bidrager til langbordet, der styrker fællesskabet."
        }
    }

    @ViewBuilder private var journal: some View {
        let entries = book.journal(milestones: milestonesOnly)
        if !book.moments.isEmpty {
            let count = book.moments.filter(\.important).count
            FadedCard {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Livet i landsbyen", systemImage: "book.closed").font(.headline)
                    Text("\(book.moments.count) gemte oplevelser · \(count) milepæle")
                        .font(.subheadline)
                    if let latest = book.moments.first(where: { $0.outcome != nil }) {
                        Text(latest.description(in: life.bots)).font(.subheadline)
                        if let outcome = latest.outcome {
                            Text(outcome).font(.caption).foregroundStyle(palette.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        Toggle("Kun milepæle", isOn: $milestonesOnly)
        if entries.isEmpty {
            Text(milestonesOnly ? "Ingen milepæle blandt de seneste begivenheder." : "Her kommer de første minder fra Landsbyen.")
        }
        ForEach(entries) { entry in
            let event = entry.event
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: event.symbol).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    if let cause = event.cause { Text(cause).font(.caption.bold()).foregroundStyle(palette.secondary) }
                    Text(event.description(in: life.bots)).font(.callout)
                    if let outcome = event.outcome { Text(outcome).font(.subheadline) }
                    if entry.count > 1 { Text("\(entry.count) besøg i træk").font(.caption.bold()) }
                    Text(event.date, style: .relative).font(.caption).foregroundStyle(palette.secondary)
                    ForEach(event.people, id: \.self) { id in
                        if let person = life.bots.first(where: { $0.id == id }) {
                            Button {
                                selected = id
                                notice = nil
                                section = 0
                            } label: {
                                Label(name(person), systemImage: "person.crop.circle")
                                    .font(.subheadline).frame(minHeight: 44)
                            }.accessibilityHint("Åbn beboeren i landsbybogen")
                        }
                    }
                    if let zone = event.place {
                        Button {
                            onOpenPlace(zone)
                        } label: {
                            Label("Besøg " + zone.title, systemImage: "map").font(.subheadline).frame(minHeight: 44)
                        }
                    }
                }
            }
            Divider()
        }
        Button(life.isDemoClock ? "Nulstil demo" : "Slet landsbybog", systemImage: "trash", role: .destructive) {
            reset = true
        }.frame(minHeight: 44)
        Text("Kun de seneste 40 begivenheder vises. Samtaler og rigtige opgaver ligger for sig selv.")
            .font(.caption).foregroundStyle(palette.secondary)
    }
}
