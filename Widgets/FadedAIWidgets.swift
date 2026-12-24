import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit
import UIKit

private struct RenderingWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RenderActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    portrait(context, size: 26).accessibilityHidden(true)
                    Text(title(context)).font(.headline)
                }
                status(context)
            }
            .padding().widgetURL(link(context))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { portrait(context, size: 28) }
                DynamicIslandExpandedRegion(.trailing) {
                    progressLabel(context)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading) {
                        status(context)
                    }
                }
            } compactLeading: {
                portrait(context, size: 19)
            } compactTrailing: {
                progressLabel(context)
            } minimal: {
                portrait(context, size: 19)
            }
            .widgetURL(link(context))
        }
    }

    @ViewBuilder private func portrait(_ context: ActivityViewContext<RenderActivityAttributes>, size: CGFloat) -> some View {
        if context.isStale {
            Image(systemName: "clock").accessibilityLabel("Afventer opdatering")
        } else if let data = context.state.portraitJPEG, let image = UIImage(data: data) {
            Image(uiImage: image).renderingMode(.original).resizable().scaledToFit()
                .frame(width: size, height: size)
                .clipShape(Circle())
                .accessibilityLabel(title(context))
        } else {
            Image(systemName: icon(context)).accessibilityLabel(title(context))
        }
    }

    private func title(_ context: ActivityViewContext<RenderActivityAttributes>) -> String {
        if let local = context.state.surface { return "FadedAI · " + local.label }
        return context.attributes.kind == .code ? "FadedAI · Code Bot" : "FadedAI · Video"
    }

    private func icon(_ context: ActivityViewContext<RenderActivityAttributes>) -> String {
        if context.state.surface == .assistant && !context.isStale {
            if (context.state.approvalsPending ?? 0) > 0 { return "hand.raised.fill" }
            return context.state.isRunning == true ? "brain.head.profile" : "clock"
        }
        return context.state.surface?.symbol ?? (context.attributes.kind == .code ? "terminal" : "film")
    }

    private func link(_ context: ActivityViewContext<RenderActivityAttributes>) -> URL? {
        if let local = context.state.surface { return URL(string: "fadedai://" + local.destination) }
        return URL(string: context.attributes.kind == .code ? "fadedai://code" : "fadedai://video")
    }

    @ViewBuilder private func status(_ context: ActivityViewContext<RenderActivityAttributes>) -> some View {
        if let film = context.state.filmTitle, context.state.surface == .cast, !context.isStale {
            Text(film).lineLimit(1).font(.headline).privacySensitive()
        }
        if !context.isStale { Text(context.state.phase).font(.subheadline) }
        if let detail = context.state.detail, !context.isStale {
            Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        if !context.isStale { progress(context) }
        if context.state.surface == .cast, !context.isStale, let token = context.state.castToken,
           let playing = context.state.playing {
            HStack {
                Button(intent: FadedCastControl(token: token, play: !playing)) {
                    Label(playing ? "Pause" : "Fortsæt", systemImage: playing ? "pause.fill" : "play.fill")
                }.buttonStyle(.bordered)
                Spacer()
                Label("Tryk for TV", systemImage: "tv").font(.caption)
            }
        }
        if let updated = context.state.lastUpdatedAt {
            Text("Senest opdateret \(updated, format: .dateTime.day().month().hour().minute())")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        if context.isStale {
            if context.state.surface == .cast {
                Text("Åbn TV for at tjekke Chromecast").font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(context.attributes.pairingKey != nil ? "Afventer ny status fra PC’en" : "Åbn FadedAI for ny status").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func progress(_ context: ActivityViewContext<RenderActivityAttributes>) -> some View {
        if context.state.progressIsKnown != false { ProgressView(value: context.state.progress) }
        else if context.state.isRunning == true && !context.isStale { ProgressView().accessibilityLabel(context.state.phase) }
    }

    @ViewBuilder private func progressLabel(_ context: ActivityViewContext<RenderActivityAttributes>) -> some View {
        if context.isStale {
            Text("…").accessibilityLabel("Afventer opdatering")
        } else if context.state.surface == .assistant, let count = context.state.approvalsPending, count > 0 {
            Text(String(count)).monospacedDigit().accessibilityLabel("Afventer godkendelse")
        } else if context.state.surface == .assistant && context.state.isRunning == true {
            ProgressView().controlSize(.small).accessibilityLabel("Arbejder")
        } else if context.state.surface == .cast, context.state.progressIsKnown == false, let playing = context.state.playing {
            Image(systemName: playing ? "play.fill" : "pause.fill").accessibilityLabel(context.state.phase)
        } else if context.state.progressIsKnown == false {
            Image(systemName: context.state.isRunning == true ? "ellipsis" : "info.circle")
                .accessibilityLabel(context.state.phase)
        } else {
            Text(context.state.progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        }
    }
}

@main struct FadedAIWidgets: WidgetBundle {
    var body: some Widget {
        RenderingWidget()
        AssistantDraftControl()
        FadedCameraControl()
    }
}

private struct AssistantDraftControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dk.fadedai.assistant-draft") {
            ControlWidgetButton(action: OpenFadedAIAssistantDraft()) {
                Label("Giv FadedAI en opgave", systemImage: "square.and.pencil")
            }
        }
        .displayName("Opgave til FadedAI")
        .description("Åbn en kladde til assistenten på din iPhone.")
    }
}

private struct FadedCameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dk.fadedai.camera") {
            ControlWidgetButton(action: OpenFadedAICamera()) {
                Label("Kamera", systemImage: "video")
            }
        }
        .displayName("FadedAI Kamera")
        .description("Åbn kameraet i FadedAI.")
    }
}
