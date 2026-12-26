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
    private func tool(_ kind: AssistantWorkingContext.Kind) -> MuseTool {
        switch kind {
        case .song: .vinyl
        case .film, .clip: .camera
        case .image: .photo
        case .document: .feather
        case .project: .office
        }
    }
    var body: some View {
        if let context {
            HStack(spacing: 8) {
                if let image = tool(context.kind).artwork {
                    MuseThumbnail(image: image, height: 34, radius: 8)
                        .frame(width: 46).accessibilityHidden(true)
                }
                Text(context.label + " · " + context.title)
                    .font(.caption).lineLimit(2)
                Spacer(minLength: 0)
                Button("Fjern arbejdsvalg", systemImage: "xmark.circle") { AssistantContextStore.shared.dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(MusePress()).frame(minWidth: 44, minHeight: 44)
            }.padding(.horizontal, 10).fadedGlassSurface(radius: 14)
                .accessibilityElement(children: .contain)
        }
    }
}
