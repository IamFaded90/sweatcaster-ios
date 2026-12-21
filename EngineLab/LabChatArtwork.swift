import SwiftUI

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
                .accessibilityHint("Åbn PC-modeller eller par en computer")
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
                        primary("Læs én gang") { chat.confirmMail(grant, question: question) }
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
