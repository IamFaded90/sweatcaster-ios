import Foundation
import Observation
import SwiftUI
import CastBrowserFeature

@MainActor @Observable final class AssistantContextStore {
    static let shared = AssistantContextStore()
    private var ledger = AssistantContextLedger()
    var current: AssistantWorkingContext? {
        current(selectedAfter: nil)
    }
    func current(selectedAfter taskTurn: Date?) -> AssistantWorkingContext? {
        guard let value = ledger.current(selectedAfter: taskTurn) else { return nil }
        if value.kind == .film {
            let playback = CastLibraryBridge.nowPlaying
            guard value.appliesToFilm(id: playback?.id, position: playback?.position) else { return nil }
        }
        return value
    }
    func publish(_ value: AssistantWorkingContext, refreshing: Bool = false) { ledger.publish(value, refreshing: refreshing) }
    func dismiss() { ledger.dismiss() }
    func clear() { ledger.clear() }
    func append(to question: String) -> String { current?.append(to: question) ?? question }
}

struct AssistantContextBadge: View {
    let context: AssistantWorkingContext?
    var body: some View {
        if let context {
            HStack(spacing: 8) {
                Label(context.label + " · " + context.title, systemImage: "link")
                    .font(.caption).lineLimit(1)
                Spacer(minLength: 0)
                Button("Fjern arbejdsvalg", systemImage: "xmark.circle") { AssistantContextStore.shared.dismiss() }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }.padding(.horizontal, 10).fadedGlassSurface(radius: 14)
                .accessibilityElement(children: .contain)
        }
    }
}
