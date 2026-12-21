import AppIntents
import SwiftUI

@MainActor final class LabShortcutInbox: ObservableObject {
    struct Draft: Identifiable {
        let id = UUID()
        let text: String
        var fromExtension = false
    }

    static let shared = LabShortcutInbox()
    @Published var drafts: [Draft] = []
    @Published var review: Draft?
}

struct LabOpenDraft: AppIntent {
    static var title: LocalizedStringResource = "Åbn kladde i FadedAI Test"
    static var description = IntentDescription("Åbn chatten med valgfri tekst. Brug genvejsinput som tekst for at dele fra andre apps.")
    static var openAppWhenRun = true
    @Parameter(title: "Tekst") var text: String?

    @MainActor func perform() async throws -> some IntentResult {
        let inbox = LabShortcutInbox.shared
        if let text, !text.isEmpty {
            guard text.utf8.count <= 64_000 else { throw LabShareIssue.tooLarge }
            guard inbox.review == nil else { throw LabShareIssue.awaitingChoice }
            inbox.review = .init(text: text)
        } else {
            inbox.drafts.append(.init(text: ""))
        }
        return .result()
    }
}

struct LabChatShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LabOpenDraft(), phrases: ["Åbn chatten i \(.applicationName)"],
                    shortTitle: "Åbn chat", systemImageName: "bubble.left")
    }
}
private enum LabShareIssue: LocalizedError {
    case awaitingChoice, tooLarge
    var errorDescription: String? {
        switch self {
        case .awaitingChoice: return "Afslut først den åbne deling i FadedAI Test."
        case .tooLarge: return "Vælg et kortere uddrag på højst 64 KB."
        }
    }
}

struct LabShareReview: View {
    private func finish(_ action: () -> Void) {
        #if LAB_SHARE_EXTENSION
        if item.fromExtension {
            do {
                let slot = try LabSharedSlot.location()
                guard try LabSharedSlot.read(slot).utf8.elementsEqual(item.text.utf8) else {
                    cleanupFailed = true
                    return
                }
                try FileManager.default.removeItem(at: slot)
            } catch { cleanupFailed = true; return }
        }
        #endif
        action()
    }

    let item: LabShortcutInbox.Draft
    let botName: String
    let busy: Bool
    let accept: () -> Void
    @State private var cleanupFailed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Delt tekst") {
                    Text(verbatim: item.text).privacySensitive()
                }
                Section("Kladde hos " + botName) {
                    Text("Teksten tilføjes efter din nuværende kladde. Du bestemmer selv, hvornår beskeden sendes.")
                    if busy { Text("Vent, til samtalen er ledig.") }
                    Button("Føj til kladde") { finish(accept) }.disabled(busy)
                    Button("Slet delt tekst", role: .destructive) { finish { dismiss() } }
                    if cleanupFailed { Text("Delingen kunne ikke fjernes fra delt lager. Prøv igen.") }
                }
            }
            .navigationTitle("Gennemse deling")
            .interactiveDismissDisabled(item.fromExtension)
        }
    }
}

extension View {
    @ViewBuilder func labShareInbox(_ inbox: LabShortcutInbox, phase: ScenePhase) -> some View {
        #if LAB_SHARE_EXTENSION
        self.onChange(of: phase, initial: true) { _, state in
            if state == .active { inbox.checkSharedSlot() }
        }
        .onChange(of: inbox.review?.id) { _, id in
            if id == nil && phase == .active { inbox.checkSharedSlot() }
        }
        #else
        self
        #endif
    }
}

#if LAB_SHARE_EXTENSION
extension LabShortcutInbox {
    func checkSharedSlot() {
        guard review == nil, let slot = try? LabSharedSlot.location(),
              let text = try? LabSharedSlot.read(slot) else { return }
        review = .init(text: text, fromExtension: true)
    }
}
#endif

import PDFKit

private enum SharedDocument {
    static func extract(_ url: URL) throws -> String {
        guard url.isFileURL, ["pdf","txt","md"].contains(url.pathExtension.lowercased()) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              size > 0, size <= 8_000_000 else { throw LabShareIssue.tooLarge }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: 8_000_001), data.count == size else { throw CocoaError(.fileReadCorruptFile) }
        var text = ""
        if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.allowsCopying,
                  (1...40).contains(pdf.pageCount) else { throw CocoaError(.fileReadCorruptFile) }
            for i in 0..<pdf.pageCount {
                guard let part = pdf.page(at:i)?.string else { throw CocoaError(.fileReadCorruptFile) }
                if i > 0 { text += "\n" }
                text += part
                guard text.utf8.count <= 64_000 else { throw LabShareIssue.tooLarge }
            }
        } else {
            guard let raw = String(data:data,encoding:.utf8), !raw.contains("\0") else { throw CocoaError(.fileReadCorruptFile) }
            text = raw
        }
        guard text.utf8.count <= 64_000 else { throw LabShareIssue.tooLarge }
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return text
    }
}

struct LabDocumentReceiver: ViewModifier {
    @ObservedObject var inbox: LabShortcutInbox
    @State private var reading = false
    @State private var issue: String?
    func body(content: Content) -> some View {
        content.onOpenURL { url in
            guard url.isFileURL else { return }
            guard !reading, inbox.review == nil else { issue = "Gennemse den første deling, og del derefter den næste igen."; return }
            reading = true
            Task { @MainActor in
                defer { reading = false }
                do {
                    let text = try await Task.detached(priority:.userInitiated) { try SharedDocument.extract(url) }.value
                    guard inbox.review == nil else { throw LabShareIssue.awaitingChoice }
                    inbox.review = .init(text:text)
                } catch {
                    issue = "Vælg en tekstfil eller en ulåst PDF med kopierbar tekst. Højst 8 MB, 40 sider og 64 KB tekst. Ingen tekst blev sendt."
                }
            }
        }.alert("Deling", isPresented: Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
            Button("OK") { issue = nil }
        } message: { Text(issue ?? "") }
    }
}
