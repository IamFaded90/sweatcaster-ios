import SwiftUI

/// A sized stage shared by Profile, Work and the interactive studio. No identity,
/// conversation, or engine state is changed by trying a pose.
struct LabCharacterPreview: View {
    let bot: LabBot
    let mood: LabHumanMood
    let portrait: Bool
    var animate = true
    var wake = false
    var mouthOpen: Double?

    var body: some View {
        let expression = bot.reaction(mood)
        GeometryReader { proxy in
            if bot.mascotID == "classic" {
                LabCompanion(look: bot.look, mood: expression, animate: animate,
                             appearance: bot.appearance, mouthOpen: mouthOpen,
                             variant: "classic", motion: animate ? bot.motionLevel : 0)
                    .scaleEffect(min(proxy.size.width, proxy.size.height) / 68)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            } else {
                YoungYNView(mood: expression, portrait: portrait, animate: animate, mouthOpen: mouthOpen,
                            motion: animate ? bot.motionLevel : 0, variant: bot.mascotID, wake: wake)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

struct LabCharacterStudio: View {
    @ObservedObject var chat: LabChat
    private let owner: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var name: String
    @State private var role: String
    @State private var look: LabLook
    @State private var appearance: LabHumanStyle?
    @State private var variant: String
    @State private var motion: Double
    @State private var reactions: [String: String]
    @State private var editingReactions = false
    @State private var pose = LabHumanMood.idle
    @State private var wake = false
    @State private var playID = 0

    init(chat: LabChat, bot: LabBot) {
        self.chat = chat
        owner = bot.id
        _name = State(initialValue: bot.name)
        _role = State(initialValue: bot.role)
        _look = State(initialValue: bot.look)
        _appearance = State(initialValue: bot.appearance)
        _variant = State(initialValue: bot.mascotID)
        _motion = State(initialValue: bot.motionLevel)
        _reactions = State(initialValue: bot.reactions ?? [:])
    }

    private var draft: LabBot {
        var next = chat.bot
        next.mascot = variant
        next.motion = motion
        next.look = look
        next.appearance = appearance
        // The studio shows the actual source pose. Applying saved remaps here
        // would hide poses and could apply one remap twice.
        next.reactions = nil
        return next
    }

    private var validFields: Bool {
        (1...40).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count) && role.count <= 400
    }

    private func save() {
        guard owner == chat.bot.id, validFields, !chat.busy else { return }
        if chat.navigate({ directory in
            try directory.profile(owner, name: name, role: role, look: look)
            try directory.editBot(owner) { bot in
                bot.mascot = variant
                bot.motion = motion
                bot.appearance = appearance
                bot.reactions = reactions.isEmpty ? nil : reactions
            }
        }) { dismiss() }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Karakterstudie").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                gallery
                preview
                movement
                LabWallpaperControls(compact: true)
                Text("Baggrund og farve skifter med det samme i hele appen.")
                    .font(.footnote).foregroundStyle(.secondary)
                identity
                reactionControls
                library
            }
            .padding(.horizontal, 22).padding(.bottom)
        }
        .background(LabPalette.dusk.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if chat.busy {
                    Text("Vent med at gemme, til botten er færdig.").font(.footnote)
                } else if owner != chat.bot.id {
                    Text("Botten er skiftet. Åbn profilen igen.").font(.footnote)
                } else if !validFields {
                    Text("Brug 1–40 tegn til navnet og højst 400 til rollen.").font(.footnote)
                }
                Button(action: save) {
                    Text("Gem").font(.headline).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(LinearGradient(colors: [Color(red: 1, green: 0.72, blue: 0.44),
                                                            Color(red: 1, green: 0.60, blue: 0.25)],
                                                   startPoint: .top, endPoint: .bottom),
                                    in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Gem denne bots navn, rolle, figur, reaktioner og bevægelse.")
                .disabled(!validFields || chat.busy || owner != chat.bot.id)
            }
            .padding(.horizontal, 22).padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
    }

    private var preview: some View {
        VStack(spacing: 12) {
            GeometryReader { proxy in
                let side = max(80, (proxy.size.width - 12) * 0.47)
                HStack(spacing: 12) {
                    Button { play(.idle) } label: {
                        LabCharacterPreview(bot: draft, mood: pose, portrait: false, wake: wake)
                            .id(playID)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(RadialGradient(colors: [.orange.opacity(0.13), .clear],
                                                       center: .center, startRadius: 0, endRadius: 140))
                            .labGlass(in: RoundedRectangle(cornerRadius: 20))
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Vis hvilestilling")
                    .accessibilityValue(wake ? "Vågner" : poseLabel(pose))
                    VStack(spacing: 9) {
                        shortcut(.working)
                        shortcut(.typing)
                        shortcut(.finished)
                    }.frame(width: side)
                }
                .buttonStyle(.plain)
            }.frame(height: 285)
            HStack(spacing: 8) {
                Text(variantLabel).fontWeight(.semibold)
                Spacer(minLength: 4)
                Menu {
                    ForEach(LabHumanMood.allCases, id: \.self) { state in
                        Button(poseLabel(state)) { play(state) }
                    }
                    if variant == "youngYN" || MuseLook.matches(variant) {
                        Button("Vågner") { play(.idle, waking: true) }
                    }
                } label: {
                    Label("Prøv udtryk", systemImage: "play.circle").frame(minHeight: 44)
                }
            }.font(.subheadline)
        }.foregroundStyle(.primary)
    }

    private var gallery: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Maskotgalleri").font(.headline)
            Text("Vælg figur til \(name)").font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 8)], spacing: 8) {
                mascotTile("youngYN", "Young YN")
                mascotTile("standard", "Muse · Sort")
                mascotTile("classic", "Klassisk")
            }
        }
    }

    private func mascotTile(_ id: String, _ title: String) -> some View {
        var sample = draft
        sample.mascot = id
        let selected = variant == id || (id == "standard" && MuseLook.matches(variant))
        return Button { if !selected { choose(id) } } label: {
            VStack(spacing: 5) {
                LabCharacterPreview(bot: sample, mood: .idle, portrait: true, animate: false)
                    .frame(height: 76)
                Text(title).font(.caption.weight(.medium)).multilineTextAlignment(.center)
            }
            .padding(8).frame(maxWidth: .infinity)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(selected ? Color.orange : Color.clear, lineWidth: 2) }
            .overlay(alignment: .topTrailing) {
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.orange).padding(5) }
            }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choose(_ character: String) {
        variant = character
        play(.idle)
    }

    private var variantLabel: String {
        switch variant {
        case "youngYN": "Young YN"
        case "standard": "Muse · Sort"
        case "classic": "Klassisk"
        default: MuseLook.find(variant)?.title ?? "Importeret"
        }
    }

    private func play(_ value: LabHumanMood, waking: Bool = false) {
        pose = value
        wake = waking
        playID += 1
    }

    private func poseLabel(_ state: LabHumanMood) -> String {
        switch state {
        case .idle: "Hviler"
        case .typing: "Skaber"
        case .working: "Arbejder"
        case .answering: "Svarer"
        case .waiting: "Venter på dig"
        case .finished: "Fejrer"
        case .paused: "På pause"
        case .speaking: "Taler"
        case .listening: "Lytter"
        case .failed: "Behøver hjælp"
        }
    }

    private func shortcut(_ value: LabHumanMood) -> some View {
        Button { play(value) } label: {
            LabCharacterPreview(bot: draft, mood: value, portrait: false, animate: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .labGlass(in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    if pose == value { RoundedRectangle(cornerRadius: 16).strokeBorder(.mint, lineWidth: 2) }
                }
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Vis udtryk · " + poseLabel(value))
        .accessibilityAddTraits(pose == value ? .isSelected : [])
    }

    private var movement: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Bevægelse").font(.headline)
                Spacer()
                Text(motion == 0 ? "Fra" : motion.formatted(.percent.precision(.fractionLength(0))))
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: $motion, in: 0...1, step: 0.01) { Text("Bevægelse") }.tint(.mint)
            if reduced {
                Text("Reducer bevægelse er slået til på din iPhone. Du ser stillbilleder.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Navn og personlighed", systemImage: "person.crop.circle").font(.headline)
            TextField("Bottens navn", text: $name)
                .textInputAutocapitalization(.words).accessibilityLabel("Bottens navn")
            Divider()
            TextField("Rolle og svarstil", text: $role, axis: .vertical)
                .lineLimit(2...7).accessibilityLabel("Rolle og svarstil")
            Text("\(name.count)/40 tegn i navn · \(role.count)/400 tegn i rolle")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(16).labGlass(in: RoundedRectangle(cornerRadius: 20))
    }

    private let events: [LabHumanMood] = [.typing, .working, .answering, .waiting, .finished, .failed]

    private func selection(for event: LabHumanMood) -> Binding<LabHumanMood> {
        Binding(get: {
            var sample = draft
            sample.reactions = reactions
            return sample.reaction(event)
        }, set: { chosen in
            reactions[event.rawValue] = chosen == event ? nil : chosen.rawValue
            play(chosen)
        })
    }

    private var reactionControls: some View {
        DisclosureGroup(isExpanded: $editingReactions) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Vælg figurens udtryk ved hver aktivitet. Du ændrer kun denne bots udseende.")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(events, id: \.self) { event in
                    Divider()
                    HStack(spacing: 10) {
                        LabCharacterPreview(bot: draft, mood: selection(for: event).wrappedValue,
                                            portrait: true, animate: false)
                            .frame(width: 44, height: 44).clipShape(Circle())
                        Text(poseLabel(event))
                        Spacer(minLength: 0)
                        Picker(poseLabel(event), selection: selection(for: event)) {
                            ForEach([LabHumanMood.idle] + events, id: \.self) { expression in
                                Text(poseLabel(expression)).tag(expression)
                            }
                        }.labelsHidden().pickerStyle(.menu)
                    }
                }
                Button("Gendan reaktioner", systemImage: "arrow.counterclockwise") {
                    reactions.removeAll()
                    play(.idle)
                }.disabled(reactions.isEmpty).frame(minHeight: 44)
            }.padding(.top, 8)
        } label: {
            Label("Reaktioner", systemImage: "face.smiling").font(.headline)
        }
        .padding(16).labGlass(in: RoundedRectangle(cornerRadius: 20))
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 12) {
            if variant == "classic" {
                NavigationLink {
                    Form {
                        Section("Grundfigur") {
                            Picker("Stil", selection: $look) {
                                ForEach(LabLook.allCases, id: \.self) { style in
                                    Text(style.rawValue).tag(style)
                                }
                            }
                            if appearance != nil {
                                Text("Gendan figurens udseende for at bruge grundfigurens stil.")
                            }
                        }
                        LabHumanEditor(look: look, appearance: $appearance, motion: motion)
                    }.navigationTitle("Klassisk figur")
                } label: {
                    Label("Tilpas klassisk figur", systemImage: "slider.horizontal.3")
                }
                Divider()
            }
            Label("Mine figurer", systemImage: "person.2").font(.headline)
            YNPackPicker(selection: Binding(get: { variant }, set: { choose($0) }), motion: motion)
            Text("Figurfiler importeres og slettes straks. Tryk på Gem for at bruge den valgte figur til denne bot.")
                .font(.footnote).foregroundStyle(.secondary)
        }.padding(16).labGlass(in: RoundedRectangle(cornerRadius: 20))
    }
}
