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
                    Spacer(minLength: 4)
                    progressLabel(context).foregroundStyle(context.isStale ? Color.secondary : Color.cyan)
                }
                status(context)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding().foregroundStyle(.white).tint(.cyan)
            .background {
                FadedVideoSurface.screenGradient
            }
            .widgetURL(link(context))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { portrait(context, size: 44).accessibilityHidden(true) }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.surface?.label ?? (context.attributes.kind == .code ? "Code Bot" : "Video"))
                        .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.85)
                        .accessibilityLabel(title(context))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    progressLabel(context).foregroundStyle(context.isStale ? Color.secondary : Color.cyan).tint(.cyan)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        status(context).tint(.cyan)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                portrait(context, size: 28)
            } compactTrailing: {
                compactStatus(context).font(.caption.bold())
                    .foregroundStyle(context.isStale ? Color.secondary : Color.cyan).tint(.cyan)
            } minimal: {
                if context.state.surface == .song, context.state.songJobID != nil {
                    portrait(context, size: 19)
                        .accessibilityLabel(context.isStale ? "Afventer opdatering" : context.state.phase)
                } else if context.isStale {
                    portrait(context, size: 19)
                } else if context.state.surface == .assistant, let count = context.state.approvalsPending, count > 0 {
                    Image(systemName: "hand.raised.fill").foregroundStyle(.cyan)
                        .accessibilityLabel("Afventer godkendelse, \(count)")
                } else if let fraction = measuredProgress(context) {
                    portrait(context, size: 17)
                        .padding(3)
                        .overlay {
                            Circle().trim(from: 0, to: CGFloat(fraction))
                                .stroke(Color.cyan, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
                } else {
                    portrait(context, size: 19)
                }
            }
            .widgetURL(link(context))
            .keylineTint(context.isStale ? Color.gray : Color.cyan)
        }
    }

    @ViewBuilder private func portrait(_ context: ActivityViewContext<RenderActivityAttributes>, size: CGFloat) -> some View {
        if context.isStale {
            Image(systemName: "clock").accessibilityLabel("Afventer opdatering")
        } else if let data = context.state.portraitJPEG, let image = UIImage(data: data) {
            Image(uiImage: image).renderingMode(.original).resizable().scaledToFit()
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay { Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6) }
                .accessibilityLabel(title(context))
        } else {
            Image(systemName: icon(context)).foregroundStyle(.cyan).accessibilityLabel(title(context))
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
        if context.state.surface == .song, let id = context.state.songJobID {
            return URL(string: "fadedai://song/" + id.uuidString)
        }
        if context.state.surface == .cast, let raw = context.state.castToken, let token = UUID(uuidString: raw) {
            return URL(string: "fadedai://cast/" + token.uuidString)
        }
        if let local = context.state.surface { return URL(string: "fadedai://" + local.destination) }
        return URL(string: context.attributes.kind == .code ? "fadedai://code" : "fadedai://video")
    }

    @ViewBuilder private func status(_ context: ActivityViewContext<RenderActivityAttributes>) -> some View {
        if let film = context.state.filmTitle, context.state.surface == .cast, !context.isStale {
            Text(film).lineLimit(1).font(.headline).privacySensitive()
        }
        if !context.isStale {
            HStack(spacing: 7) {
                if context.state.portraitJPEG != nil {
                    Image(systemName: icon(context)).foregroundStyle(.cyan).accessibilityHidden(true)
                }
                Text(context.state.phase).font(.subheadline.weight(.medium))
            }
        }
        if let detail = context.state.detail, !context.isStale {
            Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        if context.state.surface == .song, context.state.songJobID != nil {
            if context.isStale {
                Text("Afventer opdatering").font(.subheadline.weight(.medium))
                Text("Senest bekræftet · " + context.state.phase).font(.caption)
            }
        } else if !context.isStale {
            progress(context)
        }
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

    // Older PC activities stored the fraction without progressIsKnown.
    private func measuredProgress(_ context: ActivityViewContext<RenderActivityAttributes>) -> Double? {
        let value = context.state.progress
        guard !context.isStale, context.state.progressIsKnown != false,
              value.isFinite, (0...1).contains(value) else { return nil }
        return value
    }

    @ViewBuilder private func progress(_ context: ActivityViewContext<RenderActivityAttributes>) -> some View {
        if let fraction = measuredProgress(context) {
            ProgressView(value: fraction).tint(.cyan).accessibilityLabel("Fremdrift")
        }
    }

    @ViewBuilder private func compactStatus(_ context: ActivityViewContext<RenderActivityAttributes>) -> some View {
        let state = context.state
        if context.isStale {
            Image(systemName: "clock").accessibilityLabel("Afventer opdatering")
        } else if state.surface == .song, state.songJobID != nil {
            progressLabel(context)
        } else if state.surface == .assistant && (state.approvalsPending ?? 0) > 0 {
            progressLabel(context)
        } else if state.surface == .assistant && state.isRunning == true && state.progressIsKnown != true {
            ViewThatFits(in: .horizontal) {
                if state.phase == "Skriver svar" {
                    Text("Skriver").font(.caption2.weight(.medium)).fixedSize().foregroundStyle(.white)
                }
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.cyan).frame(width: 4, height: 4) }
                }
            }.accessibilityElement(children: .ignore).accessibilityLabel(state.phase)
        } else if state.surface != .cast && state.isRunning == true,
                  state.progressIsKnown == true, let fraction = measuredProgress(context) {
            ZStack {
                Circle().stroke(Color.cyan.opacity(0.22), lineWidth: 2)
                Circle().trim(from: 0, to: CGFloat(fraction))
                    .stroke(Color.cyan, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 16, height: 16)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state.phase)
            .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
        } else {
            progressLabel(context)
        }
    }

    @ViewBuilder private func progressLabel(_ context: ActivityViewContext<RenderActivityAttributes>) -> some View {
        if context.state.surface == .song, context.state.songJobID != nil {
            if context.isStale {
                Image(systemName: "clock").accessibilityLabel("Afventer opdatering")
            } else if context.state.isRunning == false, context.state.progressIsKnown == true,
                      measuredProgress(context) == 1 {
                Image(systemName: "checkmark.circle.fill").accessibilityLabel("Sangen er klar")
            } else {
                Image(systemName: "music.note").accessibilityLabel(context.state.phase)
            }
        } else if context.isStale {
            Text("…").accessibilityLabel("Afventer opdatering")
        } else if context.state.surface == .assistant, let count = context.state.approvalsPending, count > 0 {
            HStack(spacing: 3) {
                Image(systemName: "hand.raised.fill")
                Text(String(count)).monospacedDigit()
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Afventer godkendelse, \(count)")
        } else if context.state.surface == .assistant && context.state.isRunning == true {
            Image(systemName: "ellipsis").font(.headline).shadow(color: .cyan.opacity(0.65), radius: 3)
                .accessibilityLabel(context.state.phase)
        } else if context.state.surface == .cast, context.state.progressIsKnown == false, let playing = context.state.playing {
            Image(systemName: playing ? "play.fill" : "pause.fill").accessibilityLabel(context.state.phase)
        } else if let fraction = measuredProgress(context) {
            Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        } else {
            Image(systemName: context.state.isRunning == true ? "ellipsis" : "info.circle")
                .accessibilityLabel(context.state.phase)
        }
    }
}

private struct MusicIslandWidget: Widget {
    typealias State = MusicIslandAttributes.ContentState
    @ViewBuilder private func face(_ state: State, _ size: CGFloat) -> some View {
        if let data = state.portrait, let image = UIImage(data: data) {
            Image(uiImage: image).renderingMode(.original).resizable().scaledToFill()
                .frame(width: size, height: size).clipShape(Circle())
        } else { Image(systemName: "headphones").foregroundStyle(.cyan) }
    }
    private func symbol(_ context: ActivityViewContext<MusicIslandAttributes>) -> String {
        context.isStale ? "clock" : (context.state.playing ? "waveform" : "pause.fill")
    }
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MusicIslandAttributes.self) { context in
            HStack {
                face(context.state, 42)
                VStack(alignment: .leading) {
                    Text(context.state.title).font(.headline)
                    Text(context.state.artist).font(.subheadline).foregroundStyle(.secondary)
                }.lineLimit(1).privacySensitive()
                Spacer()
                Image(systemName: symbol(context)).foregroundStyle(.cyan)
            }.padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { face(context.state, 40) }
                DynamicIslandExpandedRegion(.center) { Text(context.state.title).lineLimit(1).privacySensitive() }
                DynamicIslandExpandedRegion(.trailing) { Image(systemName: symbol(context)).foregroundStyle(.cyan) }
                DynamicIslandExpandedRegion(.bottom) { Text(context.state.artist).lineLimit(1).privacySensitive() }
            } compactLeading: { face(context.state, 26) }
              compactTrailing: { Image(systemName: symbol(context)).foregroundStyle(.cyan) }
              minimal: { face(context.state, 18) }
        }
    }
}

@main struct FadedAIWidgets: WidgetBundle {
    var body: some Widget {
        RenderingWidget()
        MusicIslandWidget()
        FadedHomeWidget()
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
