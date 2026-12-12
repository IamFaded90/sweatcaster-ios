import ActivityKit
import SwiftUI
import WidgetKit

private struct RenderingWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RenderActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                Label(context.attributes.kind == .code ? "FadedAI · Code Bot" : "FadedAI · Video", systemImage: icon(context))
                    .font(.headline)
                status(context)
            }
            .padding().widgetURL(link(context))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: icon(context)) }
                DynamicIslandExpandedRegion(.trailing) {
                    progressLabel(context)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading) {
                        status(context)
                    }
                }
            } compactLeading: {
                Image(systemName: icon(context)).accessibilityLabel("FadedAI")
            } compactTrailing: {
                progressLabel(context)
            } minimal: {
                Image(systemName: icon(context)).accessibilityLabel("FadedAI")
            }
            .widgetURL(link(context))
        }
    }

    private func icon(_ context: ActivityViewContext<RenderActivityAttributes>) -> String {
        context.attributes.kind == .code ? "terminal" : "film"
    }

    private func link(_ context: ActivityViewContext<RenderActivityAttributes>) -> URL? {
        URL(string: context.attributes.kind == .code ? "fadedai://code" : "fadedai://video")
    }

    @ViewBuilder private func status(_ context: ActivityViewContext<RenderActivityAttributes>) -> some View {
        Text(context.state.phase).font(.subheadline)
        progress(context)
        if let updated = context.state.lastUpdatedAt {
            Text("Senest opdateret \(updated, format: .dateTime.day().month().hour().minute())")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        if context.isStale {
            Text("Afventer ny status fra PC’en").font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func progress(_ context: ActivityViewContext<RenderActivityAttributes>) -> some View {
        if context.state.progressIsKnown != false { ProgressView(value: context.state.progress) }
        else if context.state.isRunning == true && !context.isStale { ProgressView().accessibilityLabel(context.state.phase) }
    }

    @ViewBuilder private func progressLabel(_ context: ActivityViewContext<RenderActivityAttributes>) -> some View {
        if context.isStale {
            Text("…").accessibilityLabel("Afventer opdatering")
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
