// Viser forsiden, forbindelsesstatus, cache og global søgning.

import SwiftUI
import UIKit
import AVFoundation
import EventKit
import CoreLocation
import PhoneAgentCore

@MainActor final class FadedSkyLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Status { case waiting, denied, unavailable, ready }
    @Published private(set) var status: Status = .waiting
    @Published private(set) var point: CLLocationCoordinate2D?
    private let manager = CLLocationManager()
    private var active = false

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.delegate = self
    }

    func setActive(_ enabled: Bool) {
        active = enabled
        guard enabled else { manager.stopUpdatingLocation(); point = nil; status = .waiting; return }
        switch manager.authorizationStatus {
        case .notDetermined:
            point = nil
            status = .waiting
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            if point == nil { status = .waiting }
            manager.requestLocation()
        default:
            point = nil
            status = .denied
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in if active { setActive(true) } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last.flatMap { $0.horizontalAccuracy >= 0 && abs($0.timestamp.timeIntervalSinceNow) < 900 ? $0.coordinate : nil }
        Task { @MainActor in
            guard active, self.manager.authorizationStatus == .authorizedAlways ||
                self.manager.authorizationStatus == .authorizedWhenInUse else { return }
            point = coordinate
            status = coordinate == nil ? .unavailable : .ready
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            guard active else { return }
            point = nil
            let access = self.manager.authorizationStatus
            status = access == .denied || access == .restricted ? .denied : .unavailable
        }
    }
}


enum FadedRain: Equatable, Sendable {
    case dry, rain, snow

    init(code: Int) {
        switch code {
        case 71...77, 85, 86: self = .snow
        case 51...67, 80...82, 95...99: self = .rain
        default: self = .dry
        }
    }

    struct Report: Decodable, Sendable {
        struct Current: Decodable, Sendable {
            let weather_code: Int
            let temperature_2m: Double
            let time: Double
            let is_day: Int
            let wind_speed_10m: Double?
            let relative_humidity_2m: Double?
            let apparent_temperature: Double?
        }
        struct Hourly: Decodable, Sendable {
            let time: [Double]
            let temperature_2m: [Double?]
            let weather_code: [Int?]
            let is_day: [Int?]
        }
        struct Daily: Decodable, Sendable {
            let sunset: [Double?]
            let time: [Double]?
            let temperature_2m_max: [Double?]?
            let weather_code: [Int?]?
        }
        var days: [Hour] {
            guard let dates = daily?.time, let highs = daily?.temperature_2m_max,
                  let codes = daily?.weather_code else { return [] }
            return dates.indices.prefix(5).compactMap { i in
                guard highs.indices.contains(i), codes.indices.contains(i),
                      let high = highs[i], let code = codes[i] else { return nil }
                return Hour(id: Date(timeIntervalSince1970: dates[i]), temperature: high, code: code, daylight: true)
            }
        }
        struct Hour: Identifiable, Sendable {
            let id: Date
            let temperature: Double
            let code: Int
            let daylight: Bool
        }
        let current: Current
        let daily: Daily?
        let hourly: Hourly?
        var upcoming: [Hour] {
            guard let hourly else { return [] }
            let now = max(Date.now.timeIntervalSince1970, current.time)
            var result: [Hour] = []
            for i in hourly.time.indices where hourly.time[i] > now {
                guard hourly.temperature_2m.indices.contains(i), let degrees = hourly.temperature_2m[i],
                      hourly.weather_code.indices.contains(i), let code = hourly.weather_code[i],
                      hourly.is_day.indices.contains(i), let daylight = hourly.is_day[i] else { continue }
                result.append(Hour(id: Date(timeIntervalSince1970: hourly.time[i]),
                                   temperature: degrees, code: code, daylight: daylight == 1))
                if result.count == 5 { break }
            }
            return result
        }
    }

    static func fetch(grid: String, detailed: Bool, session: URLSession = .shared) async throws -> Report {
        let parts = grid.split(separator: ",")
        let extra = detailed
            ? ",wind_speed_10m,relative_humidity_2m,apparent_temperature&wind_speed_unit=ms&hourly=weather_code,temperature_2m,is_day&forecast_hours=7&daily=sunset,temperature_2m_max,weather_code&forecast_days=5&timezone=auto"
            : ""
        guard parts.count == 2,
              let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(parts[0])&longitude=\(parts[1])&current=weather_code,temperature_2m,is_day\(extra)&timeformat=unixtime")
        else { throw URLError(.badURL) }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let value = try JSONDecoder().decode(Report.self, from: data)
        guard abs(Date(timeIntervalSince1970: value.current.time).timeIntervalSinceNow) < 1800 else { throw URLError(.badServerResponse) }
        return value
    }
}

#if canImport(SwiftUI)
struct FadedWeatherVeil: View {
    let condition: FadedRain
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.fadedPalette) private var palette
    @Environment(\.scenePhase) private var phase
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    var body: some View {
        let paused = reduced || calm || phase != .active
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: paused)) { frame in
            Canvas { canvas, size in
                let snow = condition == .snow
                let time = paused ? 0 : frame.date.timeIntervalSinceReferenceDate
                let ink = palette.isDark ? Color.white : palette.cyan
                for index in 0..<32 {
                    let layer = 0.65 + Double(index % 4) * 0.15
                    let speed = layer * (snow ? 12.0 : 55.0)
                    let y = (Double(index * 19) + time * speed).truncatingRemainder(dividingBy: max(1, Double(size.height)))
                    let drift = snow ? sin(time * 0.65 + Double(index)) * 7 : -y * 0.065
                    let x = Double(index * 47 % 101) / 101 * Double(size.width) + drift
                    let opacity = (palette.isDark ? 0.48 : 0.29) * layer
                    if snow {
                        let rect = CGRect(x: x, y: y, width: 3.2 * layer, height: 3.2 * layer)
                        canvas.fill(Path(ellipseIn: rect), with: .color(ink.opacity(opacity)))
                    } else {
                        var line = Path()
                        line.move(to: CGPoint(x: x, y: y))
                        line.addLine(to: CGPoint(x: x - 0.6, y: y + 8 * layer))
                        canvas.stroke(line, with: .color(ink.opacity(opacity)), lineWidth: 1)
                    }
                }
            }
        }
        .mask(LinearGradient(colors: [.clear, .white, .white, .clear], startPoint: .top, endPoint: .bottom))
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}
#endif


private struct HomeWeatherReading: View {
    @State private var showDetails = false
    @StateObject private var location = FadedSkyLocation()
    @State private var report: FadedRain.Report?
    @State private var failed = false
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    private var detailed: Bool { palette.theme == .faded }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    private var grid: String? {
        guard let p = location.point else { return nil }
        return "\((p.latitude * 10).rounded() / 10),\((p.longitude * 10).rounded() / 10)"
    }
    private func sky(_ code: Int, daylight: Bool) -> (symbol: String, title: String) {
        switch FadedRain(code: code) {
        case .snow: return ("cloud.snow.fill", "Sne")
        case .rain: return code >= 95 ? ("cloud.bolt.rain.fill", "Torden") : ("cloud.rain.fill", "Regn")
        case .dry:
            if code >= 45 { return ("cloud.fog.fill", "Tåge") }
            if code == 3 { return ("cloud.fill", "Overskyet") }
            if code > 0 { return (daylight ? "cloud.sun.fill" : "cloud.moon.fill", "Let skyet") }
            return daylight ? ("sun.max.fill", "Solskin") : ("moon.stars.fill", "Klart")
        }
    }

    private func metric(_ title: String, _ reading: Text) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.caption).foregroundStyle(palette.secondary)
            reading.font(.subheadline.weight(.semibold).monospacedDigit())
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private func columns(_ count: Int) -> [GridItem] {
        let visible = typeSize.isAccessibilitySize ? (typeSize >= .accessibility3 ? 1 : 2) : count
        return Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4), count: max(1, visible))
    }

    private func forecast(_ report: FadedRain.Report) -> some View {
        let current = report.current
        let condition = sky(current.weather_code, daylight: current.is_day == 1)
        let hours = report.upcoming
        let days = report.days
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(spacing: 10) {
            layout {
                HStack(spacing: 12) {
                    Image(systemName: condition.symbol).symbolRenderingMode(.multicolor)
                        .font(.largeTitle).shadow(color: palette.cyan.opacity(0.35), radius: 8)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(current.temperature_2m, specifier: "%.0f")°")
                            .font(.largeTitle.weight(.medium)).monospacedDigit()
                            Text(condition.title).font(.subheadline)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                Link(destination: URL(string: "https://open-meteo.com/")!) {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("Open-Meteo").foregroundStyle(palette.cyan)
                        Text(Date(timeIntervalSince1970: current.time), style: .time).foregroundStyle(palette.secondary)
                    }.font(.caption).frame(minHeight: 44)
                }
            }
            Divider().overlay(palette.border)
            if !days.isEmpty {
                Button { showDetails.toggle() } label: {
                    LazyVGrid(columns: columns(days.count), spacing: 8) {
                        ForEach(days) { day in
                            let outlook = sky(day.code, daylight: true)
                            VStack(spacing: 4) {
                                Text(Calendar.current.isDateInToday(day.id) ? "I dag" :
                                    day.id.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "da_DK"))))
                                    .font(.caption)
                                Image(systemName: outlook.symbol).symbolRenderingMode(.multicolor)
                                    .font(.title3).accessibilityLabel(outlook.title)
                                Text("\(day.temperature, specifier: "%.0f")°").font(.subheadline.bold())
                            }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(MusePress())
                    .accessibilityHint(showDetails ? "Skjul timeudsigten" : "Vis timeudsigt, vind og luftfugtighed")
            }
            if showDetails && (current.temperature_2m <= 0 || current.temperature_2m >= 25) {
                NavigationLink {
                    YNExpressionGallery(initial: current.temperature_2m <= 0 ? "kold" : "varm")
                } label: {
                    Label(current.temperature_2m <= 0 ? "Se YN i kulden" : "Se YN i varmen", systemImage: "play.circle")
                        .frame(minHeight: 44)
                }
            }
            if showDetails || days.isEmpty {
            LazyVGrid(columns: columns(typeSize >= .xxLarge ? 2 : 4), spacing: 9) {
                if let wind = current.wind_speed_10m { metric("Vind", Text("\(wind, specifier: "%.0f") m/s")) }
                if let humidity = current.relative_humidity_2m { metric("Fugtighed", Text("\(humidity, specifier: "%.0f") %")) }
                if let apparent = current.apparent_temperature { metric("Føles som", Text("\(apparent, specifier: "%.0f")°")) }
                if let sunset = report.daily?.sunset.first ?? nil, sunset > 0 {
                    metric("Solnedgang", Text(Date(timeIntervalSince1970: sunset), style: .time))
                }
            }
            if !hours.isEmpty {
                LazyVGrid(columns: columns(hours.count), spacing: 9) {
                    ForEach(hours) { hour in
                        let skyNow = sky(hour.code, daylight: hour.daylight)
                        VStack(spacing: 4) {
                            Image(systemName: skyNow.symbol).symbolRenderingMode(.multicolor)
                                .font(.title3).accessibilityLabel(skyNow.title)
                            Text(hour.id, style: .time).font(.caption).foregroundStyle(palette.secondary)
                            Text("\(hour.temperature, specifier: "%.0f")°").font(.subheadline.bold())
                        }.monospacedDigit().frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                    }
                }
            }
            }
        }.foregroundStyle(palette.text).privacySensitive()
            .animation(reduced || calm ? nil : .easeInOut(duration: 0.18), value: showDetails)
    }

    var body: some View {
        HStack {
            if let report, grid != nil, detailed {
                forecast(report)
            } else if let value = report?.current, grid != nil {
                Image(systemName: sky(value.weather_code, daylight: value.is_day == 1).symbol).symbolRenderingMode(.multicolor).font(.title)
                Text("\(value.temperature_2m, specifier: "%.0f")°C")
                Spacer()
                Link("Open-Meteo", destination: URL(string: "https://open-meteo.com/")!).font(.caption)
                Text(Date(timeIntervalSince1970: value.time), style: .time).font(.caption)
            } else {
                switch location.status {
                case .waiting: ProgressView("Finder din placering …")
                case .denied: Text("Lokalt vejr kræver adgang til placering.").font(.subheadline)
                case .unavailable:
                    Button("Placering ikke fundet. Prøv igen") { location.setActive(true) }
                        .frame(minHeight: 44)
                case .ready:
                    Text(failed ? "Vejret kan ikke hentes lige nu." : "Henter vejret …").font(.subheadline)
                }
            }
        }
        .padding(12).fadedGlassSurface(radius: 16)
        .overlay {
            if let value = report?.current, grid != nil, !reduced, !calm {
                let condition = FadedRain(code: value.weather_code)
                if condition != .dry {
                    FadedWeatherVeil(condition: condition)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                location.setActive(true)
                do { try await Task.sleep(for: .seconds(900)) } catch { return }
            }
        }
        .task(id: "\(grid ?? "")-\(detailed)") {
            report = nil
            failed = false
            guard let area = grid else { return }
            while !Task.isCancelled && grid == area {
                let current = try? await FadedRain.fetch(grid: area, detailed: detailed)
                guard !Task.isCancelled, grid == area else { return }
                withAnimation(reduced || calm || !detailed ? nil : .easeOut(duration: 0.22)) { report = current }
                failed = current == nil
                do { try await Task.sleep(for: .seconds(failed ? 120 : 900)) } catch { return }
            }
        }
        .onDisappear { location.setActive(false); report = nil }
    }
}

struct DashboardVideoCard: View {
    let file: URL
    @Environment(\.fadedPalette) private var palette
    @State private var preview: UIImage?
    @Environment(\.mediaCardLoadingVisible) private var previewVisible
    @State private var previewRequest: UUID?
    @State private var duration: String?

    var body: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    Rectangle().fill(palette.raised)
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFill()
                    } else {
                        Image(systemName: "film").font(.title2).foregroundStyle(palette.secondary)
                        if previewVisible, let previewRequest { MediaCardGlint().id(previewRequest) }
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit).clipped()
                .clipShape(RoundedRectangle(cornerRadius: FadedRadius.media))
                .accessibilityHidden(true)
                Text(SavedVideoLabel.title(file)).font(FadedTypography.action).lineLimit(2)
                if let duration { Text(duration).font(FadedTypography.number).foregroundStyle(palette.secondary) }
            }
        }
        .task(id: file) { await loadPreview() }
    }

    private func loadPreview() async {
        guard (try? LocalFileStore.checkedFileSize(file, maximumBytes: Int.max)) != nil else { return }
        let asset = AVURLAsset(url: file)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 420, height: 320)
        let request = UUID()
        previewRequest = request
        let result = try? await generator.image(at: .zero)
        guard previewRequest == request else { return }
        previewRequest = nil
        if let result, !Task.isCancelled {
            preview = UIImage(cgImage: result.image)
        }
        if let value = try? await asset.load(.duration), value.seconds.isFinite, !Task.isCancelled,
           let seconds = Int(exactly: max(0, value.seconds.rounded())) {
            duration = String(format: "%02d:%02d", seconds / 60, seconds % 60)
        }
    }
}

/// Persist only a list of shortcut identifiers. Counts are read from the agent's current journal.
private enum HeadquartersCard: String, CaseIterable, Identifiable {
    case journal, pages, overview, projects, camera, search, models, code, clips, activity
    var id: String { rawValue }
    static let initial = "journal,pages,overview,projects"

    static func decode(_ value: String) -> [Self] {
        var seen = Set<String>()
        return value.split(separator: ",").compactMap {
            let key = String($0)
            return seen.insert(key).inserted ? Self(rawValue: key) : nil
        }
    }

    var title: String {
        switch self {
        case .journal: "Mine opgaver"
        case .pages: "Pages"
        case .overview: "Dagens overblik"
        case .projects: "Projekter"
        case .camera: "Kamera"
        case .search: "Søg i FadedAI"
        case .models: "Modeller"
        case .code: "Code Bot"
        case .clips: "Klip"
        case .activity: "Seneste aktivitet"
        }
    }

    var icon: String {
        switch self {
        case .journal: "checklist"
        case .pages: "chart.xyaxis.line"
        case .overview: "sunrise"
        case .projects: "folder"
        case .camera: "camera"
        case .search: "magnifyingglass"
        case .models: "cpu"
        case .code: "terminal"
        case .clips: "film"
        case .activity: "clock"
        }
    }
}

@MainActor private struct FadedTodayPanel: View {
    @AppStorage("faded.home.weather.v1") private var weather = false
    let entry: HomeChatEntry
    let openGuide: () -> Void
    let openAttention: () -> Void
    let unreadGuide: Bool
    let demo: Bool
    let activeTab: Bool
    let pcOnline: Bool?
    let openWork: () -> Void
    let openChat: () -> Void
    let openVillage: () -> Void
    let openMusic: () -> Void
    let openPlan: () -> Void
    let openCamera: () -> Void
    @ObservedObject private var journal = PhoneAgentCoordinator.shared
    @State private var showPlan = false
    @State private var plan: DayPlan.Draft?
    @AppStorage("fadedai.home.nextEvent") private var includeCalendar = false
    @AppStorage("fadedai.home.reminders") private var includeReminders = false
    @State private var reminder: String?
    @State private var clock = Date()
    @State private var appointment: String?
    @AppStorage(PhoneResultPin.key) private var pinnedResults = "{}"
    @Environment(\.scenePhase) private var phase
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let pin = PhoneResultPin.id(for: ChatView.mainPreferenceOwnerID, in: pinnedResults)
        let spotlight = activeTab && !demo && phase == .active
            ? HomeWork.focus(journal.records, owner: ChatView.mainPreferenceOwnerID, pin: pin, now: clock) : nil
        let today = activeTab && !demo && phase == .active && !showPlan
            ? Calendar.current.startOfDay(for: clock) : nil
        let tasks = today.flatMap { date in
            plan.flatMap { Calendar.current.isDate($0.day, inSameDayAs: date) ? $0.tasks : nil }
        }?.filter { !$0.skip && $0.receipt == nil } ?? []
        FadedDashboardHero(entry: entry, demo: demo, openChat: openChat, openCamera: openCamera,
                           openPlan: { if demo { openPlan() } else { showPlan = true } },
                           openVillage: openVillage, openGuide: openGuide, openAttention: openAttention,
                           awaitingApproval: spotlight?.state == .awaitingApproval ? spotlight?.id : nil, unread: unreadGuide,
                           planSummary: summary(tasks), pcOnline: pcOnline, now: clock)
            .task(id: today) {
                guard let today else { plan = nil; return }
                let owner = ChatView.mainPreferenceOwnerID
                let draft = await Task.detached(priority: .utility) { () -> DayPlan.Draft? in
                    let saved = try? DayPlan.Store(botID: owner).load()
                    return saved?.first { Calendar.current.isDate($0.day, inSameDayAs: today) }
                }.value
                if !Task.isCancelled { plan = draft }
            }
            .sheet(isPresented: $showPlan) { DayPlanDestination(owner: ChatView.mainPreferenceOwnerID) }
            .task(id: activeTab && !showPlan && !demo && phase == .active) {
                guard activeTab, !showPlan, !demo, phase == .active else { return }
                while !Task.isCancelled {
                    clock = Date()
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
        if weather && activeTab && !demo && phase == .active && !showPlan {
            HomeWeatherReading()
                .padding(.top, palette.theme == .faded ? -FadedSpacing.section - 24 : 0)
        }
        if activeTab && !demo && phase == .active && (palette.theme == .faded || !tasks.isEmpty || includeCalendar || includeReminders) {
            if palette.theme == .faded { darkAgenda(tasks) }
            else { agenda(tasks) }
        }
        if palette.theme == .faded {
            let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                darkShortcut("Musik", icon: "headphones", picture: MuseHomeScenes.record, open: openMusic)
                darkShortcut("Landsbyen", icon: "house", picture: MuseHomeScenes.balcony, open: openVillage)
            }
            HomeComposer(entry: entry, demo: demo, openChat: openChat, openCamera: openCamera)
        }
        if let item = spotlight {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Dit arbejde").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Vis alle", action: openWork).foregroundStyle(palette.iris).frame(minHeight: 44)
                }
                NavigationLink {
                    PhoneAgentTaskDetail(id: item.id, owner: ChatView.mainPreferenceOwnerID)
                } label: {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: focusSymbol(item)).foregroundStyle(palette.iris)
                            .frame(width: 38, height: 38)
                            .background(palette.iris.opacity(0.13), in: Circle()).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(item.goal.prefix(140))).font(.headline).lineLimit(2)
                            Text(status(item)).font(.footnote).foregroundStyle(palette.secondary)
                            Text(PhoneServiceAccess.waitingForMailbox(item) ? "Tjek Gmail-adgang" : actionTitle(item))
                                .font(.subheadline.bold()).foregroundStyle(palette.iris)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(palette.secondary)
                    }.multilineTextAlignment(.leading).padding(14).fadedGlassSurface(radius: 22, interactive: true)
                }.buttonStyle(.plain).privacySensitive()
            }.foregroundStyle(palette.text)
        }
        if !demo { PinnedPhoneResult(owner: ChatView.mainPreferenceOwnerID) }
    }

    private func darkShortcut(_ title: String, icon: String, picture: Image?, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: icon).accessibilityHidden(true)
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
            }
            .padding(.horizontal, 10).padding(.vertical, 11).foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: typeSize >= .xxLarge ? 148 : 170, alignment: .bottom)
            .background {
                if let picture { picture.resizable().scaledToFill().accessibilityHidden(true) }
                else { palette.card }
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.08), location: 0.38),
                    .init(color: .black.opacity(0.68), location: 0.77),
                    .init(color: .black.opacity(0.85), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            }
            .clipShape(.rect(cornerRadius: 18))
            .contentShape(Rectangle())
        }.buttonStyle(MusePress())
    }

    private func summary(_ tasks: [DayPlan.Task]) -> String? {
        guard !tasks.isEmpty else { return nil }
        let minutes = tasks.reduce(0) { $0 + min(240, max(0, $1.minutes)) }
        let count = tasks.count == 1 ? "1 opgave" : "\(tasks.count) opgaver"
        return "\(count) · \(minutes) min."
    }

    private func darkAgenda(_ tasks: [DayPlan.Task]) -> some View {
        let visible = Array(tasks.prefix(3))
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("I dag").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                if !visible.isEmpty { Text("Kladde").font(.caption).foregroundStyle(palette.secondary) }
                Spacer()
                Button(tasks.count > visible.count ? "Se alle" : "Se planen") { showPlan = true }
                    .font(.subheadline.bold()).foregroundStyle(palette.cyan)
                    .frame(minHeight: 44)
            }
            if visible.isEmpty && !includeCalendar && !includeReminders {
                Button { showPlan = true } label: {
                    Label("Planlæg din dag", systemImage: "calendar.badge.plus")
                        .foregroundStyle(palette.cyan).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(MusePress())
            }
            ForEach(visible) { task in
                Button { showPlan = true } label: {
                    darkAgendaRow(task, first: task.id == visible.first?.id, last: task.id == visible.last?.id)
                }.buttonStyle(FadedPressStyle())
            }
            scheduleLinks
        }
        .multilineTextAlignment(.leading).foregroundStyle(palette.text).privacySensitive()
        .padding(.horizontal, 6)
    }

    private func darkAgendaRow(_ task: DayPlan.Task, first: Bool, last: Bool) -> some View {
        let accent = first ? palette.cyan : palette.purple
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 10))
        return HStack(spacing: 11) {
            VStack(spacing: 0) {
                Rectangle().fill(first ? Color.clear : palette.purple.opacity(0.65)).frame(width: 1.5)
                Circle().fill(accent).frame(width: 11, height: 11)
                    .overlay { Circle().stroke(accent.opacity(0.34), lineWidth: 2).padding(-3) }
                    .shadow(color: accent.opacity(0.5), radius: 5)
                Rectangle().fill(last ? Color.clear : palette.purple.opacity(0.65)).frame(width: 1.5)
            }.frame(width: 18).accessibilityHidden(true)
            layout {
                if let time = task.notBefore {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Tidligst").font(.caption2).foregroundStyle(palette.secondary)
                        Text(time, style: .time).font(.subheadline.monospacedDigit())
                        if !Calendar.current.isDate(time, inSameDayAs: clock) {
                            Text(time, style: .date).font(.caption2)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.title).font(.subheadline.weight(.semibold))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text("\(task.minutes) min.").font(.subheadline.monospacedDigit())
                    .foregroundStyle(first ? palette.cyan : palette.secondary)
            }.padding(.vertical, 6)
        }.frame(minHeight: 44).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Åbner dagens plan")
    }

    private func agenda(_ tasks: [DayPlan.Task]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("I dag")
                    .font(palette.theme == .day ? .system(.title3, design: .serif, weight: .semibold) : .headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Se planen") { showPlan = true }
                    .font(.subheadline.bold()).foregroundStyle(palette.iris).frame(minHeight: 44)
            }
            ForEach(tasks.prefix(3)) { task in
                Button { showPlan = true } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            Rectangle().fill(palette.border).frame(width: 1)
                            Circle().fill(palette.theme == .day ? palette.notebookAction : palette.isDark ? palette.iris : palette.actionFill)
                                .frame(width: 10, height: 10)
                                .overlay { Circle().strokeBorder(palette.text.opacity(0.35)) }
                        }
                        .frame(width: 12).accessibilityHidden(true)
                        let layout = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                            : AnyLayout(HStackLayout(spacing: 8))
                        layout {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.title).font(.subheadline.weight(.semibold))
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                if let earliest = task.notBefore {
                                    Text("Kladde · tidligst \(earliest, style: .time)")
                                        .font(.caption).foregroundStyle(palette.secondary)
                                } else {
                                    Text("Kladde").font(.caption).foregroundStyle(palette.secondary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(task.minutes) min.").font(.caption.monospacedDigit())
                                .foregroundStyle(palette.secondary)
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.iris)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 50).contentShape(Rectangle())
                }.buttonStyle(FadedPressStyle())
                if palette.theme == .day && task.id != tasks.prefix(3).last?.id {
                    Divider().overlay(palette.border).padding(.leading, 22)
                }
            }
            scheduleLinks
        }
        .multilineTextAlignment(.leading).foregroundStyle(palette.text).privacySensitive()
        .padding(.horizontal, 14).padding(.bottom, 8)
        .fadedGlassSurface(radius: 17, tint: palette.card, border: palette.border)
    }

    @ViewBuilder private var scheduleLinks: some View {
        if activeTab && !demo && includeReminders && phase == .active {
            NavigationLink {
                AppleScheduleView(kind: .reminders, onChooseNote: nil)
            } label: {
                label("Påmindelser", reminder ?? "Åbn Påmindelser", "checklist")
            }.buttonStyle(.plain).privacySensitive()
                .task(id: Calendar.current.dateInterval(of: .hour, for: clock)?.start) {
                    await refreshReminders()
                }
                .onDisappear { reminder = nil }
        }
        if activeTab && !demo && includeCalendar && phase == .active {
            NavigationLink {
                AppleScheduleView(kind: .calendar, onChooseNote: nil)
            } label: {
                label("Næste aftale", appointment ?? "Åbn Kalender", "clock")
            }.buttonStyle(.plain).privacySensitive()
                .task(id: Calendar.current.dateInterval(of: .minute, for: clock)?.start) { await refreshNextEvent() }
                .onDisappear { appointment = nil }
        }
    }

    private func refreshReminders() async {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            reminder = "Tjek adgang til Påmindelser"; return
        }
        let store = EKEventStore()
        let now = Date()
        let until = now.addingTimeInterval(86400)
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: until, calendars: nil)
        let result: String = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { [store] items in
                defer { withExtendedLifetime(store) {} }
                guard let items else { continuation.resume(returning: "Kunne ikke hente påmindelser"); return }
                let dated = items.compactMap { item -> (Date, String)? in
                    guard let due = item.dueDateComponents?.date, due < until else { return nil }
                    return (due, item.title ?? "Påmindelse")
                }
                guard let first = dated.min(by: { $0.0 < $1.0 }) else {
                    continuation.resume(returning: "Ingen frister det næste døgn"); return
                }
                let when = Calendar.current.isDateInToday(first.0) ? "I dag" : (first.0 < now ? "Overskredet" : "I morgen")
                continuation.resume(returning: when + " · " + first.1 + (dated.count > 1 ? "  +\(dated.count - 1)" : ""))
            }
        }
        guard !Task.isCancelled, includeReminders, phase == .active else { return }
        reminder = result
    }

    private func refreshNextEvent() async {
        let next = await Task.detached(priority: .utility) { () -> String in
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return "Tjek kalenderadgang" }
            let store = EKEventStore()
            let now = Date()
            let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(86400), calendars: nil)
            guard let event = store.events(matching: predicate)
                .filter({ !$0.isAllDay && $0.status != .canceled && $0.startDate >= now })
                .min(by: { $0.startDate < $1.startDate }) else { return "Ingen planlagte tider det næste døgn" }
            let day = Calendar.current.isDateInToday(event.startDate) ? "" : "I morgen "
            return day + event.startDate.formatted(date: .omitted, time: .shortened) + " · " + (event.title ?? "Aftale")
        }.value
        if !Task.isCancelled, includeCalendar, phase == .active { appointment = next }
    }

    private func actionTitle(_ item: AgentRecord) -> String {
        switch item.state {
        case .awaitingApproval: "Gennemse"
        case .completed: "Se resultat"
        case .paused, .needsHelp: "Se næste trin"
        case .queued, .running: "Følg opgaven"
        }
    }

    private func focusSymbol(_ item: AgentRecord) -> String {
        if PhoneServiceAccess.waitingForMailbox(item) { return "envelope" }
        switch item.state {
        case .awaitingApproval: return "hand.raised"
        case .paused: return "pause"
        case .needsHelp: return "questionmark"
        case .running: return "waveform"
        case .completed: return "checkmark"
        case .queued: return "clock"
        }
    }

    private func label(_ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(palette.iris).frame(width: 30, height: 30)
                .background(palette.iris.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).lineLimit(2)
                Text(detail).font(.footnote).foregroundStyle(palette.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(palette.secondary)
        }.multilineTextAlignment(.leading).padding(.vertical, 5).frame(minHeight: 48).contentShape(Rectangle())
    }

    private func status(_ item: AgentRecord) -> String {
        let name: String = switch item.state {
        case .completed: "Færdig"
        case .awaitingApproval: "Afventer dig"
        case .needsHelp: "Kræver hjælp"
        case .paused: "På pause"
        case .queued: "I kø"
        case .running: "I gang"
        }
        return name + " · " + item.updated.formatted(.relative(presentation: .named))
    }
}

private struct HeadquartersCounts {
    private(set) var waiting = 0
    private(set) var running = 0
    private(set) var queued = 0
    private(set) var paused = 0

    init(_ records: [AgentRecord], owner: UUID) {
        for task in records where task.owner == owner {
            switch task.state {
            case .awaitingApproval: waiting += 1
            case .needsHelp, .paused: paused += 1
            case .running: running += 1
            case .queued: queued += 1
            case .completed: break
            }
        }
    }

    var summary: String {
        var pieces: [String] = []
        if waiting > 0 { pieces.append("\(waiting) afventer godkendelse") }
        if paused > 0 { pieces.append("\(paused) kræver opfølgning") }
        if running > 0 { pieces.append("\(running) i gang") }
        if queued > 0 { pieces.append("\(queued) i kø") }
        return pieces.isEmpty ? "Opgaver og resultater" : pieces.joined(separator: " · ")
    }
}

@MainActor private struct PhoneHeadquarters: View {
    private enum Panel: String, Identifiable {
        case edit, journal
        var id: String { rawValue }
    }
    let api: LiveAPI?
    let open: (HeadquartersCard) -> Void
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var phase
    @AppStorage("fadedai.home.shortcuts.v1") private var order = HeadquartersCard.initial
    @ObservedObject private var coordinator = PhoneAgentCoordinator.shared
    @State private var panel: Panel?
    private var cards: [HeadquartersCard] { HeadquartersCard.decode(order) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Genveje").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button { panel = .edit } label: {
                    Label("Tilpas", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }.accessibilityLabel("Tilpas genveje på Hjem")
            }
            if cards.isEmpty {
                Button("Vælg genveje") { panel = .edit }.frame(minHeight: 44)
            } else {
                let columns = textSize.isAccessibilitySize ? [GridItem(.flexible())]
                    : [GridItem(.adaptive(minimum: 142), spacing: 10)]
                LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                    ForEach(cards) { card in shortcut(card) }
                }
            }
        }
        .foregroundStyle(palette.text)
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
        .allowsHitTesting(phase == .active)
        .sheet(item: $panel) { item in
            NavigationStack {
                Group {
                    switch item {
                    case .edit: editor
                    case .journal: PhoneAgentTasksView(owner: ChatView.mainPreferenceOwnerID, api: api)
                    }
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Færdig") { panel = nil } } }
            }
            .opacity(phase == .active ? 1 : 0)
            .accessibilityHidden(phase != .active)
        }
    }

    private func picture(_ card: HeadquartersCard) -> Image? {
        let subject: MusePlace
        switch card {
        case .camera: return MuseTool.camera.artwork
        case .overview: return MuseTool.dawn.artwork
        case .pages: return MuseTool.feather.artwork
        case .journal: return MuseTool.office.artwork
        case .projects: subject = .studio
        case .code: subject = .code
        case .clips: subject = .video
        case .models: subject = .models
        case .activity, .search: return nil
        }
        return palette.isDark ? subject.darkArtwork : subject.artwork
    }

    private func shortcut(_ card: HeadquartersCard) -> some View {
        Button {
            if card == .journal { panel = .journal }
            else { open(card) }
        } label: {
            FadedCard(size: .compact) {
                VStack(alignment: .leading, spacing: 5) {
                    if let image = picture(card) {
                        MuseThumbnail(image: image, height: palette.isDark ? 92 : 72, radius: 11)
                    }
                    HStack(spacing: 5) {
                        Image(systemName: card.icon).font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.iris).accessibilityHidden(true)
                        Text(card.title).font(FadedTypography.action).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    if card == .journal, phase == .active {
                        Text(HeadquartersCounts(coordinator.records, owner: ChatView.mainPreferenceOwnerID).summary)
                            .font(.caption).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .privacySensitive()
                    }
                }.frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading)
            }
        }
        .buttonStyle(FadedPressStyle())
        .accessibilityElement(children: .combine)
    }

    private func save(_ items: [HeadquartersCard]) {
        order = items.map(\.rawValue).joined(separator: ",")
    }
    private var editor: some View {
        List {
            Section {
                ForEach(cards) { card in
                    Label(card.title, systemImage: card.icon)
                }
                .onMove { offsets, destination in
                    var items = cards
                    items.move(fromOffsets: offsets, toOffset: destination)
                    save(items)
                }
                .onDelete { offsets in
                    var items = cards
                    items.remove(atOffsets: offsets)
                    save(items)
                }
            } header: { Text("Synlige kort") } footer: {
                Text("Træk for at flytte et kort. Fjerner du det her, bevarer du funktionen og alle dine data.")
            }.museRowSurface()
            Section("Tilføj et kort") {
                ForEach(HeadquartersCard.allCases.filter { !cards.contains($0) }) { card in
                    Button { save(cards + [card]) } label: {
                        Label(card.title, systemImage: "plus.circle").frame(minHeight: 44)
                    }
                }
            }.museRowSurface()
            Button("Gendan standardkort") { order = HeadquartersCard.initial }
        }.musePageSurface()
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Tilpas genveje")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension Home {
    // Calendar titles stay on this device.
    @ViewBuilder var header: some View {
        FadedTodayPanel(entry: model.isDemo ? demoEntry : homeEntry,
                        openGuide: { showHomeGuide = true }, openAttention: { showAttentionQueue = true },
                        unreadGuide: !model.isDemo && !hasSeenHomeGuide,
                        demo: model.isDemo, activeTab: selectedHomeTab == Space.brain.rawValue,
                        pcOnline: model.isDemo || !showConnectionBanner ? nil : model.connected, openWork: { selectSpace(.resume) },
                        openChat: { homeChatFocus = true; selectSpace(.notes) }, openVillage: openDashboardVillage,
                        openMusic: { selectSpace(.music) },
                        openPlan: { showMorningOverview = true }, openCamera: { showFadedCamera = true })
        if !model.isDemo && !privateStudioPresented {
            dashboardConnection
            PhoneHeadquarters(api: studioAPI) { card in
                switch card {
                case .journal: break // Presented in the card's own navigation stack.
                case .pages: showPages = true
                case .overview: showMorningOverview = true
                case .projects: showProjects = true
                case .camera: showFadedCamera = true
                case .search: openSearch()
                case .models: showPhoneModels = true
                case .code: selectSpace(.library)
                case .clips: selectSpace(.clips)
                case .activity: openDashboardActivity()
                }
            }
        }
        MusePanel("Tilpas Hjem", icon: "house.lodge") {
            if !model.isDemo {
                Toggle(isOn: $dashboardWeather) {
                    MuseControlLabel(title: "Vis lokalt vejr", icon: "cloud.sun.rain")
                }
                Text("Ved brug deles din omtrentlige placering med Open-Meteo.")
                    .font(.footnote).foregroundStyle(palette.secondary)
            }
            if !model.isDemo { Toggle("Vis næste aftale på Hjem", isOn: $includeNextEventOnHome) }
            if !model.isDemo { Toggle("Vis påmindelser på Hjem", isOn: $includeHomeReminders) }
            FadedSecondaryButton("Assistent og opgaver", icon: "sparkles") { showAgentAssistant = true }
            FadedSecondaryButton("Planlæg min aften", icon: "moon.stars") { showEvening = true }
            if !model.isDemo {
                PhoneAIHomeCard(openChat: openPhoneChat, openModels: { showPhoneModels = true },
                                openPrivate: { openStudio(.chat) })
            }
            FadedSecondaryButton("Skab noget med dit kreative hold", icon: "paintbrush.pointed") { showCreativeHub = true }
        }
        MusePanel("Flere værktøjer", icon: "dial.medium") {
            dashboardMainActions
            quickActions
        }
        if model.isDemo {
            FadedBadge("Demo · Kun testdata", tone: .info)
        }
        dashboardStatus
        VillageLiveRow(work: experimentalVillageWork, open: openDashboardVillage)
        dashboardActivity
        if !onboarded {
            FadedCard {
                VStack(alignment: .leading, spacing: 8) {
                    heading("Kom godt i gang")
                    Label("1. Vælg en agent eller en oplevelse", systemImage: "sparkles")
                    Label("2. Hent en model til brug uden internet", systemImage: "iphone")
                    Label("3. Fortsæt under Arbejde", systemImage: "tray.full")
                    FadedSecondaryButton("Klar") { onboarded = true }
                }
            }
        }
    }

    private func openDashboardVillage() {
        UserDefaults.standard.set(false, forKey: AppStorageKeys.villageShowOffice)
        selectSpace(.village)
    }

    var experimentalVillageWork: ExperimentalVillageWork {
        guard ExperimentalVillageGate.available, let api = studioAPI else { return .init() }
        let jobs = model.jobs
        let code = model.observedCodeJobs
        let target = api.queueTargetID
        let videoIDs = jobs.filter { $0.status == .completed && validWireID($0.id) }.map { "\(target):video:\($0.id)" }
        let codeIDs = code.filter { $0.status == "applied" && validWireID($0.id) }.map { "\(target):code:\($0.id)" }
        return .init(online: true, video: jobs.filter { $0.status.active }.count,
                     code: code.filter { $0.status == "queued" || $0.status == "running" }.count,
                     approvals: code.filter { $0.status == "review" }.count,
                     completedIDs: videoIDs + codeIDs)
    }

    func openExperimentalVillageWork(_ action: ExperimentalVillageAction) {
        switch action {
        case .code: selectSpace(.library)
        case .video: openVideoClips()
        case .library: showPhoneModels = true
        case .approvals:
            if let job = dashboardApprovalJob, let api = studioAPI {
                dashboardApproval = DashboardApproval(id: job.id, api: api)
            }
        }
    }

    @ViewBuilder private var dashboardStatus: some View {
        if model.requiresVideoReview {
            dashboardStatusRow("Tjek dit videojob", detail: "PC’en har ikke bekræftet afsendelsen.",
                               icon: "exclamationmark.circle", accent: palette.coral, actionTitle: "Se videojob") {
                openVideoJobs()
            }
        } else if chatReviewCount > 0 {
            dashboardStatusRow("Chat venter på gennemgang", detail: "Beskeder til gennemgang · \(chatReviewCount)",
                               icon: "exclamationmark.circle", accent: palette.coral, actionTitle: "Se udbakken", action: openChat)
        } else if let approval = dashboardApprovalCard {
            approval
        } else if let job = dashboardActiveVideo {
            dashboardActiveJob(job)
        } else if queuedChatCount > 0 {
            dashboardStatusRow("Chat i kø", detail: "Venter på PC’en · \(queuedChatCount)",
                               icon: "bubble.left", accent: palette.cyan, actionTitle: "Se udbakken", action: openChat)
        } else if !model.videoOutbox.isEmpty {
            dashboardStatusRow("Video i kø", detail: "Venter på PC’en · \(model.videoOutbox.count)",
                               icon: "film", accent: palette.cyan, actionTitle: "Se videokø", action: openVideoJobs)
        } else {
            dashboardConnectionStatus
            if model.connected { loadingStatus }
        }
    }

    private var dashboardConnectionStatus: DashboardConnectionStatus {
        DashboardConnectionStatus(model: model, errorDetails: $errorDetails, errorFocus: $errorFocus,
                                  switchDisabled: { switchDisabled }, fixError: fixDashboardError,
                                  openPhoneChat: openPhoneChat)
    }

    private func fixDashboardError(_ action: AppErrorPresentation.FixAction) {
        switch action {
        case .connect: showLogin = true
        case .reviseInput:
            videoPage = .recipe
            selectSpace(.gallery)
        case .review:
            openVideoJobs()
        case .usePhone: openPhoneChat()
        case .retry: Task { await model.refresh() }
        }
    }

    func refreshQueueBadge() {
        let queue = PCChatOutbox()
        let targetID = (model.api as? LiveAPI)?.queueTargetID
        queuedChatCount = queue.pendingCount(for: model.address, targetID: targetID)
        chatReviewCount = queue.reviewCount(for: model.address, targetID: targetID)
    }

    @ViewBuilder var dashboardConnection: some View {
        if !model.isDemo {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { connectionButtons }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) { connectionButtons }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var connectionButtons: some View {
        Button { showConnections = true } label: {
            Label("Forbindelser", systemImage: "link")
                .font(.subheadline.bold()).frame(minHeight: 44)
        }.buttonStyle(.plain).foregroundStyle(palette.text)
        Button { showHomeCheck = true } label: {
            HStack(spacing: 6) {
                if showConnectionBanner {
                    Circle().fill(latencyColor(model.connected ? model.latencyMs : nil))
                        .frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(model.connected ? "PC tilsluttet" : "PC offline")
                        .foregroundStyle(palette.secondary)
                }
                Text("Tjek").foregroundStyle(palette.iris)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(palette.iris)
            }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
        }.buttonStyle(.plain).accessibilityHint("Åbn selvdiagnose og tjek dine forbindelser")
    }

    private var dashboardActiveVideo: DashboardJob? {
        (model.connected || model.isDemo)
            ? model.jobs.first(where: { $0.status.active }).map(DashboardJob.init)
            : (cachedJobAddress == model.address ? cachedJobs.first : nil)
    }

    private func dashboardActiveJob(_ job: DashboardJob) -> DashboardActiveJobCard {
        DashboardActiveJobCard(job: job, isCurrent: model.connected || model.isDemo) {
            searchVideoJobID = job.id
            openVideoJobs()
        }
    }

    private var dashboardApprovalJob: CodeBatchList.Job? {
        guard studioAPI != nil else { return nil }
        return model.observedCodeJobs.first { $0.status == "review" }
    }

    private var dashboardApprovalCard: DashboardStatusCard? {
        guard let job = dashboardApprovalJob, let api = studioAPI else { return nil }
        return dashboardStatusRow("Kodeforslag klar", detail: job.goal, icon: "checkmark.circle",
                                  accent: palette.lime, actionTitle: "Se forslag") {
            dashboardApproval = DashboardApproval(id: job.id, api: api)
        }
    }

    private func dashboardStatusRow(_ title: String, detail: String, icon: String, accent: Color,
                                    actionTitle: String, action: @escaping () -> Void) -> DashboardStatusCard {
        DashboardStatusCard(title: title, detail: detail, icon: icon, accent: accent,
                            actionTitle: actionTitle, action: action)
    }

    private var dashboardMainActions: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: FadedSpacing.s),
                            count: videoTypeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: FadedSpacing.s) {
            quickAction("Start en samtale", icon: "bubble.left", accent: palette.lime,
                        eyebrow: "Bare en tanke?", action: openNewChat)
            quickAction("Mød din Code Bot", icon: "terminal", accent: palette.green,
                        eyebrow: "Noget at bygge?") { selectSpace(.library) }
        }
    }

    private var quickActions: some View {
        let columns = videoTypeSize.isAccessibilitySize ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 130), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            quickAction("Video Studio", icon: "video", accent: palette.cyan, action: openVideoClips)
            quickAction("Billeder", icon: "photo", accent: palette.cyan) { openStudio(.images) }
            quickAction("Ny bot", icon: "person.crop.circle.badge.plus", accent: palette.purple) { showNewBot = true }
            if model.isDemo {
                quickAction("Privat chat", icon: "lock.shield", accent: palette.purple) { openStudio(.chat) }
            }
        }
    }

    private func quickAction(_ title: String, icon: String, accent: Color,
                             eyebrow: String? = nil,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            FadedCard(size: .compact) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: icon).foregroundStyle(palette.isDark ? FadedColors.deep : .white).frame(width: 32, height: 32)
                        .background(accent, in: Circle()).accessibilityHidden(true)
                    if let eyebrow { Text(eyebrow).font(.caption).foregroundStyle(palette.secondary) }
                    Text(title).font(FadedTypography.action)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }.buttonStyle(.plain)
    }

    private var dashboardQueueNeedsAttention: Bool {
        DashboardActivityQueue.needsAttention(model: model, chatReviewCount: chatReviewCount)
    }

    private var dashboardActivitySummary: String {
        guard !model.isDemo else { return "" }
        let waiting = queuedChatCount + model.videoOutbox.filter { $0.state == .waiting }.count
        let statuses: [String?] = [
            dashboardQueueNeedsAttention ? "Afsendelse til gennemgang" : nil,
            dashboardApprovalJob != nil ? "Kodeforslag klar" : nil,
            model.connected && dashboardActiveVideo != nil ? "Video i gang" : nil,
            waiting > 0 ? "\(waiting) i kø" : nil
        ]
        return statuses.compactMap { $0 }.joined(separator: " · ")
    }

    private var dashboardActivity: some View {
        let summary = dashboardActivitySummary
        return Button(action: openDashboardActivity) {
            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                Label("Seneste aktivitet", systemImage: summary.isEmpty ? "clock" : "tray")
                if !summary.isEmpty {
                    Text(summary).font(.caption).foregroundStyle(palette.secondary)
                }
            }
            .padding(.vertical, summary.isEmpty ? 0 : FadedSpacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(FadedButtonStyle(kind: .secondary))
    }

    func openDashboardActivity() {
        showDashboardActivity = true
    }

    var dashboardActivityScreen: some View {
        DashboardActivityScreen(
            connection: dashboardConnectionStatus,
            queue: DashboardActivityQueue(model: model, queuedChatCount: $queuedChatCount, chatReviewCount: $chatReviewCount,
                                          openChat: openChat, openVideoJobs: openVideoJobs),
            approval: { dashboardApprovalCard },
            activeJob: { dashboardActiveVideo.map { dashboardActiveJob($0) } },
            recentChats: $recentChats,
            savedVideos: $savedVideos,
            openRecentChat: { turn in
                searchChatQuery = ""
                recentChatTurnID = turn.id
                openChat()
            },
            playVideo: { media = Media(url: $0, demo: false) },
            openVideoLibrary: {
                reloadSavedVideos()
                showSavedVideos = true
            },
            refresh: refreshDashboard,
            api: studioAPI
        )
        .environment(\.mediaCardLoadingVisible, showDashboardActivity && media == nil && !showSavedVideos)
    }

    func refreshDashboard() {
        reloadSavedVideos()
        if recentChats.isEmpty { recentChats = (try? JSONDecoder().decode([ChatTurn].self, from: dashboardChatPreviews)) ?? [] }
        dashboardRefresh?.cancel()
        dashboardRefresh = Task {
            let archive = MigratedAppData.shared.chatArchive()
            let previews = await Task.detached(priority: .utility) {
                ChatArchive.turns(archived: archive).prefix(3).map { turn in
                    ChatTurn(id: turn.id, prompt: String(turn.prompt.prefix(240)), source: turn.source, createdAt: turn.createdAt)
                }
            }.value
            guard !Task.isCancelled else { return }
            recentChats = previews
            if let data = try? JSONEncoder().encode(previews), dashboardChatPreviews != data {
                do { try MigratedAppData.shared.saveDashboardPreviews(data) }
                catch { AppDiagnostics.record(error) }
            }
        }
    }

    func readJobCache() {
        let address = model.address
        cachedJobAddress = address
        let data = UserDefaults.standard.data(forKey: AppStorageKeys.dashboardJobs(address)) ?? Data()
        cachedJobs = (try? JSONDecoder().decode([DashboardJob].self, from: data)) ?? []
    }

    func cacheJobs() {
        guard model.connected, !model.isDemo, !model.address.isEmpty else { return }
        let jobs = Array(model.jobs.lazy.filter { $0.status.active }.prefix(8).map(DashboardJob.init))
        cachedJobs = jobs
        cachedJobAddress = model.address
        if let data = try? JSONEncoder().encode(jobs) { UserDefaults.standard.set(data, forKey: AppStorageKeys.dashboardJobs(model.address)) }
    }

    func openSearch() {
        searchLoad?.cancel()
        reloadSavedVideos()
        searchRecords = dashboardSearchRecords
        showSearch = true
        searchLoad = Task {
            let archive = MigratedAppData.shared.chatArchive()
            let worker = Task.detached(priority: .userInitiated) {
                ChatArchive.turns(archived: archive).prefix(1_500).map { turn in
                    let source: FadedSearchSource = turn.source == GrokAPI.sourceLabel ? .cloud : turn.source == "PC" ? .pc : .phone
                    return FadedSearchRecord(id: "chat:\(turn.id)", category: .chat, title: turn.prompt,
                                             detail: String(turn.reply.prefix(160)), source: source,
                                             destination: .chat(query: "", turnID: turn.id))
                }
            }
            let chats = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            if !Task.isCancelled && showSearch { searchRecords += chats }
        }
    }

    private var dashboardSearchRecords: [FadedSearchRecord] {
        let data = MigratedAppData.shared
        let bots = VillageBot.list(from: data.villageBots)
        var records = bots.map { bot in
            FadedSearchRecord(id: "bot:\(bot.id)", category: .bot, title: bot.name, detail: bot.specialtyTitle,
                              keywords: bot.responsibility ?? "",
                              source: .phone, destination: .bot(id: bot.id))
        }
        records += savedVideos.prefix(80).map { file in
            FadedSearchRecord(id: "saved:\(file.lastPathComponent)", category: .video,
                              title: SavedVideoLabel.title(file),
                              detail: "Gemt video", source: .phone, destination: .savedVideo(file))
        }
        records += model.jobs.sorted { $0.created_at > $1.created_at }.prefix(80).map { job in
            let clipName = model.clips.first(where: { $0.id == job.clip_id })?.name ?? job.mood.title
            return FadedSearchRecord(id: "job:\(job.id)", category: .video, title: clipName,
                                     detail: job.status.title, source: .pc, destination: .video(jobID: job.id))
        }
        records += data.codeContext().prefix(100).map { path in
            FadedSearchRecord(id: "file:\(path)", category: .file, title: path, detail: "Valgt i Agent Workspace",
                              source: .pc, destination: .file(path: path))
        }
        records += ConnectionProfile.allCases.map { profile in
            FadedSearchRecord(id: "connection:\(profile.rawValue)", category: .connection, title: profile.route,
                              detail: model.savedAddresses[profile] ?? "PC-forbindelse", source: .pc, destination: .connection)
        }
        records.append(FadedSearchRecord(id: "connection:providers", category: .connection, title: "Forbindelser",
                                        keywords: "Apple Fotos iCloud Filer Google Photos Picker Dropbox Spotify",
                                        destination: .connections))
        if !data.notes.isEmpty {
            records += data.notes.split(whereSeparator: \.isNewline).prefix(80).enumerated().map { line in
                FadedSearchRecord(id: "note:\(line.offset)", category: .note, title: String(line.element),
                                  source: .phone, destination: .note)
            }
        }
        records.append(FadedSearchRecord(id: "note:editor", category: .note, title: "Noter", source: .phone, destination: .note))
        records += SettingsCategory.allCases.map { category in
            FadedSearchRecord(id: "settings:\(category.rawValue)", category: .settings, title: category.rawValue,
                              detail: category.detail, keywords: category.searchKeywords, destination: .settingsCategory(category))
        }
        records.append(FadedSearchRecord(id: "settings:private-studio", category: .settings, title: "Privat Studio",
                                        keywords: "Offline Studio NSFW privat chat", source: .phone,
                                        destination: .privateStudio))
        return records
    }

    func followSearchResult() {
        searchLoad?.cancel()
        searchLoad = nil
        guard let destination = searchDestination else { return }
        searchDestination = nil
        switch destination {
        case .chat(let query, let id):
            recentChatTurnID = id
            searchChatQuery = query
            openChat()
        case .bot(let id): searchBot = SearchBot(id: id)
        case .video(let jobID):
            searchVideoJobID = jobID
            openVideoJobs()
        case .savedVideo(let file):
            if savedVideos.contains(file) { media = Media(url: file, demo: false) }
        case .file(let path):
            searchCodePath = path
            showCodeWorkspace = true
        case .connection: showLogin = true
        case .connections: showConnections = true
        case .note: showNotes = true
        case .settings: showSettings = true
        case .settingsCategory(let category):
            settingsPath = [category]
            showSettings = true
        case .privateStudio: openStudio(.chat)
        }
    }

    @ViewBuilder var loadingStatus: some View {
        if model.busy || model.refreshing || model.mediaLoading {
            LoadingSkeleton(label: model.mediaLoading ? "Henter video…" : "Henter klip og job…")
        }
    }

    func openShortcut() {
        guard !shortcut.isEmpty else { return }
        if shortcut == OpenFadedAIMorningOverview.destination && showOfflineStudio { return }
        let destination = shortcut
        shortcut = ""
        switch destination {
        case "private-chat":
            nsfwSessionUnlocked = false
            openStudio(.chat)
        case "chat": showChat = true
        case "images": openStudio(.images)
        case "connection": showLogin = true
        case "video": openVideoClips()
        case "video-jobs": openVideoJobs()
        case "code": selectSpace(.library)
        case let value where value.hasPrefix("tradera/"):
            let ids = value.split(separator: "/")
            guard !privateStudioPresented, ids.count == 3, let botID = UUID(uuidString: String(ids[1])),
                  let actionID = UUID(uuidString: String(ids[2])), case .success(let bots) = MigratedAppData.shared.loadBots(),
                  let bot = bots.first(where: { $0.id == botID && $0.id != VillageBot.lumiID }) else { return }
            searchBot = SearchBot(id: UUID(), entry: .chat(bot), opensAction: actionID)
        case OpenFadedAIHarperChat.destination: openHarperChat()
        case OpenFadedAIMorningOverview.destination:
            showMorningOverview = true
        case OpenFadedAICamera.destination:
            guard !privateStudioPresented else { return }
            showFadedCamera = true
        case OpenFadedAIAssistantDraft.destination:
            guard !privateStudioPresented, !model.isDemo else { return }
            do { try AssistantDraftEntry.request() }
            catch { studioToast = StudioToast(text: "FadedAI kunne ikke åbne kladden. Prøv igen.") }
        case OpenFadedAIVillage.destination:
            guard !privateStudioPresented else { return }
            selectSpace(.village)
            if model.needsPairing { enteredWithoutPC = true }
        case OpenFadedAIVideoBrief.destination:
            guard !privateStudioPresented else { return }
            selectSpace(.brain)
            if model.needsPairing { enteredWithoutPC = true }
            showCreativeStudioShortcut = true
            showMoreDestinations = true
        case OpenFadedAISongStudio.destination:
            guard !privateStudioPresented else { return }
            UserDefaults.standard.set(UUID().uuidString, forKey: "fadedai.songStudio.request")
            selectSpace(.music)
        default: break
        }
    }

    @ViewBuilder func presentSearchBot(_ selection: SearchBot) -> some View {
        switch selection.entry {
        case .profile:
            NavigationStack {
                VillageBotProfile(botID: selection.id, api: studioAPI, studioUnlocked: $nsfwSessionUnlocked,
                                  onPrivateSessionEnded: showPrivateSessionNotice)
                    .toolbar { Button("Luk") { searchBot = nil } }
            }
        case .chat(let bot):
            AgentPhoneChat(bot: bot, api: studioAPI, opensAction: selection.opensAction)
        case .harperSetup:
            HarperShortcutSetup(api: studioAPI)
        }
    }

    private func openHarperChat() {
        guard !privateStudioPresented else { return }
        guard case .success(let bots) = MigratedAppData.shared.loadBots() else {
            studioToast = StudioToast(text: "Agentlisten kunne ikke læses. Åbn Agenter for at prøve igen.")
            return
        }
        let matches = OpenFadedAIHarperChat.matchingProfiles(in: bots)
        guard matches.count <= 1 else {
            studioToast = StudioToast(text: "Flere agenter hedder Harper. Giv dem forskellige navne under Agenter.")
            return
        }
        if model.needsPairing && !enteredWithoutPC {
            selectSpace(.tasks)
            enteredWithoutPC = true
        }
        if let bot = matches.first {
            if case .chat(let current)? = searchBot?.entry, current.id == bot.id { return }
            searchBot = SearchBot(id: UUID(), entry: .chat(bot))
        } else {
            searchBot = SearchBot(id: UUID(), entry: .harperSetup)
        }
    }
}

@MainActor private struct HarperShortcutSetup: View {
    let api: LiveAPI?
    @Environment(\.dismiss) private var dismiss
    @State private var created: VillageBot?
    @State private var notice: String?

    var body: some View {
        if let created {
            AgentPhoneChat(bot: created, api: api, startsOnPhone: true)
        } else {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: FadedSpacing.m) {
                        FadedEmptyState(icon: "person.crop.circle.badge.plus",
                                        title: "Tilføj Harper",
                                        detail: "Harper er en dansk researchagent til spørgsmål, idéer og overblik.",
                                        actionTitle: "Opret Harper og åbn chatten", action: createHarper)
                        if let notice { FadedDetailText(notice) }
                    }
                    .padding(FadedSpacing.edge)
                }
                .background { FadedBackground() }
                .navigationTitle("Tal med Harper")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Luk") { dismiss() } }
            }
        }
    }

    private func createHarper() {
        guard case .success(var bots) = MigratedAppData.shared.loadBots() else {
            notice = "Agentlisten kunne ikke læses."
            return
        }
        let matches = OpenFadedAIHarperChat.matchingProfiles(in: bots)
        guard matches.isEmpty else {
            if matches.count == 1 { created = matches.first }
            else { notice = "Flere agenter hedder Harper. Åbn Agenter for at vælge den rigtige." }
            return
        }
        guard bots.count < 10 else {
            notice = "Du har plads til 10 agenter. Frigør en plads under Agenter for at tilføje Harper."
            return
        }
        let bot = VillageBot(name: "Harper", color: "Grøn",
                             prompt: "Svar på naturligt dansk. Hjælp med research og overblik, og skeln mellem fakta og antagelser.",
                             personality: "Nysgerrig", specialty: "Research")
        bots.append(bot)
        do {
            try MigratedAppData.shared.saveBots(bots)
            VillageHistory.shared.created(bot)
            created = bot
        } catch {
            AppDiagnostics.record(error)
            notice = "Harper kunne ikke gemmes. Prøv igen."
        }
    }
}
