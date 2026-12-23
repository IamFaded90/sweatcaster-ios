import SwiftUI
import PhoneAgentCore

/// Adapted from Kilde/SwiftUI/ChatStyle and ChatMessageRow. Keep rich responses
/// and voice actions in LabView; these modifiers only arrange the conversation.
private struct LabChatBubble: ViewModifier {
    let own: Bool
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        content
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(.white.opacity(own ? 0.095 : 0.055), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(own ? 0.20 : 0.12)).allowsHitTesting(false) }
            .padding(own ? .leading : .trailing, size.isAccessibilitySize ? 0 : 20)
            .frame(maxWidth: .infinity, alignment: own ? .trailing : .leading)
    }
}

extension View {
    func labBubble(own: Bool) -> some View { modifier(LabChatBubble(own: own)) }
}

struct LabChatRoute: View {
    let remote: Bool
    let computerOpen: Bool
    let phone: () -> Void
    let pc: () -> Void
    let cloud: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            action("iPhone", selected: !remote && !computerOpen, perform: phone)
            action("PC", selected: computerOpen, perform: pc)
                .accessibilityHint("Vælg en enkelt opgave på PC’en")
            action("Cloud", selected: remote && !computerOpen, perform: cloud)
        }.padding(4).labGlass(in: Capsule())
            .frame(maxWidth: 288)
    }
    private func action(_ label: String, selected: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(label).font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(.white.opacity(selected ? 1 : 0.82))
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(.white.opacity(selected ? 0.2 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Keep consent local to the specific bot, thread, account and unsent question.
/// Signing in stores a connection only. Reading still requires confirmMail.
struct LabGmailPrompt: View {
    @ObservedObject var chat: LabChat
    let question: String
    let edit: () -> Void
    let setup: () -> Void
    let chooseModel: () -> Void
    @State private var flow: Task<Void, Never>?
    @State private var notice = ""
    @State private var accountCount: Int?
    @State private var client: String?

    private var hasModel: Bool { chat.current != nil || chat.cloudLabel != nil }
    private var valid: Bool {
        !chat.busy && chat.mailRequest == question && chat.bot.access.services &&
            chat.draft.trimmingCharacters(in: .whitespacesAndNewlines) == question &&
            chat.connection == nil && !chat.web && chat.attachment == nil && chat.revise == nil
    }
    private var title: String {
        if let grant = chat.quickMail { return grant.label }
        if accountCount == 0 { return "Forbind din Gmail-konto" }
        return "Vælg en konto til denne besked"
    }
    private func refresh() {
        guard valid else { return }
        guard let rows = try? LabServices.accounts(chat.bot.id) else {
            notice = "Lås iPhone op og kontrollér dine forbindelser."
            accountCount = nil
            return
        }
        accountCount = rows.filter { $0.service == .gmail }.count
        client = LabConnections.googleClient(rows)
        chat.quickMail = LabServices.quickGmail(owner: chat.bot.id)
    }
    private func login() {
        guard valid, flow == nil else { return }
        guard let client else { setup(); return }
        let owner = chat.bot.id
        let thread = chat.bot.selected
        notice = ""
        flow = Task { @MainActor in
            defer { flow = nil }
            do {
                let row = try await LabServiceOAuth.signIn(.gmail, client: client)
                try Task.checkCancellation()
                guard valid, owner == chat.bot.id, thread == chat.bot.selected else { return }
                try LabServices.install(row, owner: owner)
                refresh()
            } catch {
                if !Task.isCancelled { notice = "Login blev ikke gennemført. Din besked er bevaret." }
            }
        }
    }
    private func clear() {
        flow?.cancel()
        chat.mailRequest = nil
        chat.quickMail = nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(question).labBubble(own: true)
            HStack(alignment: .top, spacing: 9) {
                LabCharacterPreview(bot: chat.bot, mood: .waiting, portrait: true, animate: false)
                    .frame(width: 36, height: 36).clipShape(Circle())
                Text(chat.quickMail == nil ? "Vælg en konto, så tjekker jeg." : "Må jeg læse mail til denne opgave?")
                    .labBubble(own: false)
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Image("PluginGmail").renderingMode(.original).resizable().scaledToFit()
                        .frame(width: 46, height: 46).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Gmail").font(.title3.bold())
                        Text(title).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                if !notice.isEmpty { Text(notice).font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("gmail.login.notice") }
                if flow != nil {
                    ProgressView("Venter på Google…")
                } else if let grant = chat.quickMail {
                    if hasModel {
                        if chat.pcModelID == nil && chat.cloudLabel == nil {
                            primary("Brug Gmail i denne chat") { chat.confirmMail(grant, question:question,remember:true) }
                            Text("Kun læsning ved mailspørgsmål på iPhone. Adgangen stopper, når du skifter samtale.").font(.footnote)
                            Button("Læs kun denne gang") { chat.confirmMail(grant, question:question) }
                        } else {
                            primary("Læs én gang") { chat.confirmMail(grant, question: question) }
                        }
                    } else { primary("Vælg en model") { chooseModel() } }
                    Button("Vælg en anden konto") { chat.showAccess(gmail: true) }
                } else if accountCount == 0 {
                    primary("Forbind Gmail", action: login)
                    Text("Gemmer kontoen til denne bot. Du godkender hvert opslag separat.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    primary("Vælg Gmail-konto") { chat.showAccess(gmail: true) }
                }
            }.padding(18).labGlass(in: RoundedRectangle(cornerRadius: 23, style: .continuous))
            HStack {
                Button("Ret besked") { clear(); edit() }
                Spacer()
                Button("Annuller", role: .cancel) { clear() }
            }.font(.subheadline)
        }
        .onAppear { refresh() }
        .onDisappear { flow?.cancel() }
    }

    private func primary(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.headline).foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(LabPalette.apricot.gradient, in: RoundedRectangle(cornerRadius: 15))
        }.buttonStyle(.plain).disabled(!valid)
    }
}


enum ChatDestination: String, Identifiable, CaseIterable {
    case phone = "iPhone", pc = "PC", cloud = "Cloud"
    var id: String { rawValue }
}

enum ChatDestinationAction {
    case downloads, profile, cloud, pc(Bool)
}

struct ChatDestinationPicker: View {
    @ObservedObject var chat: LabChat
    @State var destination: ChatDestination
    let finish: (ChatDestinationAction?) -> Void
    @State private var problem = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Vælg sted", selection: $destination) {
                        ForEach(ChatDestination.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    Label("Chatten bruger " + (chat.engineLabel ?? (chat.current == nil ? "ingen model endnu" : chat.autoPick ? "iPhone · Auto" : chat.current?.chatName ?? "iPhone")), systemImage: chat.engineLabel == nil ? "iphone" : "cloud")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                switch destination {
                case .phone: phoneOptions
                case .pc: pcOptions
                case .cloud: cloudOptions
                }
                if !problem.isEmpty { Text(problem).foregroundStyle(.orange) }
            }
            .disabled(checkingPC)
            .onDisappear { checkingPC = false }
            .navigationTitle("Hvor skal AI’en arbejde?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { checkingPC = false; finish(nil) } } }
            .onChange(of: destination) { problem = "" }
            .onChange(of: chat.bot.id) { finish(nil) }
            .onChange(of: chat.bot.selected) { finish(nil) }
        }
    }

    private func choose(_ model: GGUFPhoneModel?) {
        guard !chat.busy, chat.mailRequest == nil else { return }
        chat.useLocal()
        guard chat.engineLabel == nil else { problem = "Kunne ikke skifte til iPhone."; return }
        chat.autoPick = model == nil
        if let model { chat.choose(model) }
        else if chat.current == nil, let first = chat.models.first { chat.choose(first) }
        chat.saveModel()
        finish(nil)
    }

    private var phoneOptions: some View {
        Section("Modellen kører på din iPhone") {
            if chat.models.isEmpty {
                Text("Hent en model for at komme i gang.")
            } else {
                Button("Automatisk", systemImage: chat.engineLabel == nil && chat.autoPick ? "checkmark.circle.fill" : "wand.and.stars") { choose(nil) }
                ForEach(chat.models) { model in
                    Button { choose(model) } label: {
                        Label {
                            VStack(alignment:.leading) {
                                Text(model.chatName)
                                if model.chatName != model.name { Text(model.name).font(.caption).foregroundStyle(.secondary) }
                            }
                        } icon: {
                            Image(systemName:chat.engineLabel == nil && !chat.autoPick && chat.selected == model.id ? "checkmark.circle.fill" : "iphone")
                        }
                    }
                }
            }
            Button("Hent modeller", systemImage: "arrow.down.circle") { finish(.downloads) }
        }
    }

    private var pcOptions: some View {
        Section("PC · LocalAI") {
            if chat.bot.access.services && chat.bot.access.cloud {
                Text("Som fast valg får PC’en nye beskeder, nyere PC-historik i tråden, bilag og værktøjsresultater for denne bot.").font(.footnote)
                Button(chat.usesPC ? "Tjek PC igen" : "Brug PC som fast chatmotor", systemImage: "desktopcomputer") {
                    confirmPC = true
                }
                .alert("Brug PC i alle denne bots tråde?", isPresented: $confirmPC) {
                    Button("Brug PC") { checkPC() }
                    Button("Annuller", role:.cancel) {}
                } message: {
                    Text("Oplysninger fra fx Gmail kan indgå i svar på din PC. Dine værktøjstilladelser gælder stadig.")
                }
                if checkingPC { ProgressView("Tjekker LocalAI…") }
                Button("Par eller administrér PC", systemImage: "qrcode.viewfinder") { finish(.pc(true)) }
                Button("Enkelt kodeopgave · Cloudroom", systemImage: "chevron.left.forwardslash.chevron.right") { finish(.pc(false)) }
            } else {
                Text("Giv botten adgang til tjenester og Cloud i profilen for at bruge PC’en.")
                Button("Åbn botprofil") { finish(.profile) }
            }
        }
    }

    @State private var checkingPC = false
    @State private var confirmPC = false
    private func checkPC() {
        let owner = chat.bot.id
        guard !checkingPC else { return }
        checkingPC = true
        problem = ""
        Task { @MainActor in
            defer { checkingPC = false }
            do {
                guard let link = try LabComputerPairing.load(owner: owner, bridge: true) else {
                    problem = "Vælg Par eller administrér PC, og scan koden først."
                    return
                }
                let reply = try await LabComputerPairing.request(link, owner:owner, action:"agentStatus", bridge:true)
                guard checkingPC, chat.bot.id == owner else { return }
                guard reply["model"] as? String == "faded-xxs" else {
                    problem = "Start LocalAI og modellen faded-xxs på PC’en."
                    return
                }
                try chat.activatePC(link, owner:owner)
                finish(nil)
            } catch { problem = "PC’en svarer ikke. Tjek Tailscale, PC-parringen og PC-tjenesten." }
        }
    }

    private var cloudOptions: some View {
        Section("Via internet · uden PC") {
            if chat.bot.access.cloud {
                Text("Auto vælger model for denne bot og fjerner en eventuel reservemodel. Du godkender hver opgave før deling.").font(.footnote)
                ForEach(LabCloudProvider.allCases, id: \.self) { provider in
                    if LabCloud.hasKey(chat.bot.id, provider), LabCloud.catalog(chat.bot.id, provider)?.models.isEmpty == false {
                        Button(provider.title + " · Auto", systemImage: "cloud") {
                            guard !chat.busy, chat.mailRequest == nil else { return }
                            var config = LabCloud.settings(owner: chat.bot.id)
                            guard !config.freeOnly || provider == .openrouter else {
                                problem = "Kun gratis modeller er slået til. Se dine valg under Cloud-indstillinger."
                                return
                            }
                            config.select(provider)
                            do {
                                try LabCloud.configure(owner: chat.bot.id, settings: config)
                                chat.clearPC()
                                finish(nil)
                            } catch { problem = "Tjek adgangen i Cloud-indstillinger." }
                        }
                    }
                }
                Button("Cloud-indstillinger og modeller", systemImage: "gearshape") { finish(.cloud) }
            } else {
                Text("Cloud er slået fra for denne bot.")
                Button("Åbn botprofil") { finish(.profile) }
            }
        }
    }
}

extension GGUFPhoneModel {
    var chatName: String {
        if format == .swiftletHeretic35 { return "Intelligent · MoE 35B" }
        if name.range(of:#"(?i)qwen[^/]*?(?<!\d)9b(?![a-z0-9])"#,options:.regularExpression) != nil {
            return "Hurtig · Qwen 9B"
        }
        return name
    }
}
