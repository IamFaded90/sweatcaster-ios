import AppIntents
import SwiftUI
import UIKit
import WidgetKit

// Hjemmeskærms-widgetten (lille/mellem/stor) + låseskærms-udgaverne.
// Roligt udtryk efter den godkendte spec: diagonal blå→lilla gradient,
// cyan accent, ingen kasser i kasser — den store bruger kun tynde
// skillelinjer og luft. Alt indhold kommer fra WidgetSnapshot, som
// hovedappen skriver fra sine ægte kilder; uden snapshot vises den
// ærlige tomme tilstand ("Ingen sang kører", "PC offline").

private struct FadedHomeEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

private struct FadedHomeProvider: TimelineProvider {
    func placeholder(in context: Context) -> FadedHomeEntry {
        FadedHomeEntry(date: .now, snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (FadedHomeEntry) -> Void) {
        completion(FadedHomeEntry(date: .now, snapshot: WidgetSnapshotStore.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FadedHomeEntry>) -> Void) {
        let entry = FadedHomeEntry(date: .now, snapshot: WidgetSnapshotStore.read())
        // Appen genindlæser selv tidslinjen ved hver snapshot-skrivning;
        // tidsplanen her er kun et sikkerhedsnet, og "Opdateret kl." på
        // widgetten viser altid snapshotets egen tid.
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? .now
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct FadedHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dk.fadedai.home", provider: FadedHomeProvider()) { entry in
            FadedHomeView(entry: entry)
        }
        .configurationDisplayName("FadedAI")
        .description("Musik, PC-status og det, der afventer dig.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular])
    }
}

private enum FadedHomeStyle {
    static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        Color(.sRGB, red: red / 255, green: green / 255, blue: blue / 255)
    }
    static let cyan = rgb(57, 213, 240)        // #39D5F0
    static let green = rgb(53, 224, 161)       // #35E0A1
    static let background = LinearGradient(
        colors: [rgb(32, 38, 92), rgb(55, 41, 122), rgb(85, 42, 132)],  // #20265C → #37297A → #552A84
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let coverPlaceholder = LinearGradient(
        colors: [rgb(57, 213, 240), rgb(55, 41, 122)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

private struct FadedHomeView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FadedHomeEntry
    private var snapshot: WidgetSnapshot { entry.snapshot }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                circular
            }
        case .accessoryRectangular:
            rectangular
        case .systemSmall:
            small.containerBackground(for: .widget) { FadedHomeStyle.background }
        case .systemLarge:
            large.containerBackground(for: .widget) { FadedHomeStyle.background }
        default:
            medium.containerBackground(for: .widget) { FadedHomeStyle.background }
        }
    }

    // MARK: - Fælles dele

    @ViewBuilder private var pcStatus: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(snapshot.pcOnline ? FadedHomeStyle.green : Color.white.opacity(0.45))
                .frame(width: 7, height: 7)
            if snapshot.pcOnline {
                Text("PC online")
            } else if let seen = snapshot.pcLastSeen {
                Text("PC offline · sidst set \(seen, format: .dateTime.hour().minute())")
            } else {
                Text("PC offline")
            }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.white.opacity(0.75))
        .lineLimit(1)
    }

    @ViewBuilder private func cover(width: CGFloat?, height: CGFloat?, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if snapshot.artworkID != nil, let data = WidgetSnapshotStore.artworkData(),
               let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    FadedHomeStyle.coverPlaceholder
                    Image(systemName: "music.note")
                        .font(.system(size: radius * 1.1, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var progressBar: some View {
        if snapshot.songTitle != nil, snapshot.progressKnown {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule().fill(FadedHomeStyle.cyan)
                        .frame(width: geometry.size.width * CGFloat(min(1, max(0, snapshot.progress))))
                }
            }
            .frame(height: 4)
            .accessibilityLabel("Fremdrift")
        }
    }

    @ViewBuilder private var transport: some View {
        HStack(spacing: 14) {
            Button(intent: FadedMusicControl(.previous)) {
                Image(systemName: "backward.fill").font(.system(size: 15))
            }
            .accessibilityLabel("Forrige sang")
            Button(intent: FadedMusicControl(.toggle)) {
                Image(systemName: snapshot.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color(red: 0.055, green: 0.082, blue: 0.2))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(FadedHomeStyle.cyan))
            }
            .accessibilityLabel(snapshot.isPlaying ? "Pause" : "Afspil")
            Button(intent: FadedMusicControl(.next)) {
                Image(systemName: "forward.fill").font(.system(size: 15))
            }
            .accessibilityLabel("Næste sang")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    private var updatedLine: some View {
        Text("Opdateret \(snapshot.updatedAt, format: .dateTime.hour().minute())")
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.55))
    }

    // MARK: - Mellem

    private var medium: some View {
        HStack(spacing: 14) {
            cover(width: 128, height: nil, radius: 20)
                .frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    pcStatus
                }
                if let title = snapshot.songTitle {
                    Text("KØRER NU")
                        .font(.caption2.weight(.bold))
                        .tracking(1.4)
                        .foregroundStyle(FadedHomeStyle.cyan)
                        .padding(.top, 8)
                    Text(title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.top, 3)
                    Text(snapshot.songArtist ?? "")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                    progressBar
                        .padding(.top, 9)
                } else {
                    Text("Ingen sang kører")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.top, 10)
                    Text("Vælg en sang i FadedAI")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                        .padding(.top, 3)
                }
                Spacer(minLength: 6)
                HStack(alignment: .center) {
                    if snapshot.songTitle != nil { transport }
                    Spacer(minLength: 8)
                    if snapshot.awaitingCount > 0 {
                        Link(destination: URL(string: "fadedai://assistant-work")!) {
                            Text("\(snapshot.awaitingCount) afventer dig")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(FadedHomeStyle.cyan)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(FadedHomeStyle.cyan.opacity(0.14)))
                        }
                        .accessibilityLabel("Åbn opgaver, \(snapshot.awaitingCount) afventer dig")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(12)
    }

    // MARK: - Stor

    private var large: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                cover(width: 58, height: 58, radius: 14)
                VStack(alignment: .leading, spacing: 0) {
                    if let title = snapshot.songTitle {
                        Text("KØRER NU")
                            .font(.caption2.weight(.bold))
                            .tracking(1.4)
                            .foregroundStyle(FadedHomeStyle.cyan)
                        Text(title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.top, 2)
                        Text(snapshot.songArtist ?? "")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                        progressBar
                            .padding(.top, 6)
                    } else {
                        Text("Ingen sang kører")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("Vælg en sang i FadedAI")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if snapshot.songTitle != nil { transport }
            }

            Rectangle().fill(Color.white.opacity(0.13)).frame(height: 1)
                .padding(.vertical, 14)

            if snapshot.awaitingCount > 0 {
                HStack(spacing: 8) {
                    Text("AFVENTER DIG")
                        .font(.caption2.weight(.bold))
                        .tracking(1.4)
                        .foregroundStyle(FadedHomeStyle.cyan)
                    Text("\(snapshot.awaitingCount)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(red: 0.055, green: 0.082, blue: 0.2))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(FadedHomeStyle.cyan))
                }
                // Rækken åbner appen ved godkendelsen. Selve godkendelsen sker
                // i appen gennem den eksisterende godkendelsesvej — en widget
                // må aldrig godkende udenom den (se leveringsnoten).
                Link(destination: URL(string: "fadedai://assistant-work")!) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(snapshot.topAwaitingTitle ?? "En opgave afventer din godkendelse")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .privacySensitive()
                            Text(awaitingDetail)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text("Godkend")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(red: 0.055, green: 0.082, blue: 0.2))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(FadedHomeStyle.cyan))
                    }
                }
                .padding(.top, 10)
                .accessibilityLabel("Åbn godkendelsen i FadedAI")
            } else {
                Text("Ingen opgaver afventer dig")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
            }

            if let activity = snapshot.latestActivityText {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activity)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .privacySensitive()
                        if let at = snapshot.latestActivityAt {
                            Text("\(at, format: .dateTime.hour().minute())")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let songID = snapshot.latestActivitySongID,
                       let url = URL(string: "fadedai://song/" + songID) {
                        Link("Afspil", destination: url)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(FadedHomeStyle.cyan)
                    }
                }
                .padding(.top, 12)
            }

            Rectangle().fill(Color.white.opacity(0.13)).frame(height: 1)
                .padding(.vertical, 14)

            HStack(spacing: 8) {
                quickStart(intent: OpenFadedAISongStudio(), icon: "plus", label: "Ny sang")
                quickStart(intent: OpenFadedAIChatHome(), icon: "bubble.left", label: "Spørg Young YN")
                quickStart(intent: OpenFadedAIMorningHome(), icon: "sunrise", label: "Morgenoverblik")
            }

            Spacer(minLength: 8)
            HStack {
                pcStatus
                Spacer(minLength: 8)
                if snapshot.updatedAt != .distantPast { updatedLine }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var awaitingDetail: String {
        var parts: [String] = []
        if let source = snapshot.topAwaitingSource { parts.append(source) }
        if let at = snapshot.topAwaitingAt {
            parts.append(at.formatted(.dateTime.hour().minute()))
        }
        parts.append("tryk for detaljer")
        return parts.joined(separator: " · ")
    }

    private func quickStart<I: AppIntent>(intent: I, icon: String, label: String) -> some View {
        Button(intent: intent) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 19))
                Text(label).font(.system(size: 11)).lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.9))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Lille

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            pcStatus
            Spacer(minLength: 6)
            if snapshot.awaitingCount > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(snapshot.awaitingCount)")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(FadedHomeStyle.cyan)
                    Text("afventer\ndig")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else {
                Label("Alt er klart", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Spacer(minLength: 6)
            HStack(spacing: 5) {
                Image(systemName: "music.note").font(.system(size: 11))
                Text(snapshot.songTitle ?? "Ingen sang kører")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.8))
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(snapshot.awaitingCount > 0
            ? URL(string: "fadedai://assistant-work")
            : URL(string: "fadedai://song"))
    }

    // MARK: - Låseskærm

    private var circular: some View {
        VStack(spacing: 0) {
            if snapshot.awaitingCount > 0 {
                Text("\(snapshot.awaitingCount)")
                    .font(.title3.weight(.bold))
                Text("afventer")
                    .font(.system(size: 8))
            } else {
                Image(systemName: "checkmark")
                    .font(.body.weight(.bold))
            }
        }
        .widgetURL(URL(string: "fadedai://assistant-work"))
        .accessibilityLabel(snapshot.awaitingCount > 0
            ? "\(snapshot.awaitingCount) afventer dig"
            : "Ingen opgaver afventer dig")
    }

    private var rectangular: some View {
        HStack(spacing: 8) {
            Image(systemName: snapshot.isPlaying ? "waveform" : "music.note")
                .font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text(snapshot.songTitle ?? "Ingen sang kører")
                    .font(.headline)
                    .lineLimit(1)
                    .privacySensitive()
                if snapshot.pcOnline {
                    Text("PC online")
                        .font(.caption)
                        .lineLimit(1)
                } else if let seen = snapshot.pcLastSeen {
                    Text("PC offline · sidst set \(seen, format: .dateTime.hour().minute())")
                        .font(.caption)
                        .lineLimit(1)
                } else {
                    Text("PC offline")
                        .font(.caption)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .widgetURL(URL(string: "fadedai://song"))
    }
}
