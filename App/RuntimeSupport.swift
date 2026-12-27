import CastBrowserFeature
import Darwin
import Foundation
import os
import OfflineSongRuntime
import SwiftUI
import UIKit
import UserNotifications

enum LocalComputeError: Error { case busy, lowMemory }

@MainActor enum StudioScratch {
    static let prefix = "FadedAI-Private-"
    private static var purgedAtLaunch = false

    static func isLegacyLumiPreview(_ entry: URL) -> Bool {
        let stem = entry.deletingPathExtension().lastPathComponent
        return ["png", "mp4"].contains(entry.pathExtension) && stem.hasPrefix("lumi-") &&
            UUID(uuidString: String(stem.dropFirst(5))) != nil
    }

    static func purgeOnceAtLaunch() {
        guard !purgedAtLaunch else { return }
        purgedAtLaunch = true
        let manager = FileManager.default
        let root = manager.temporaryDirectory
        guard let entries = try? manager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        ) else { return }
        for entry in entries {
            let name = entry.lastPathComponent
            guard let info = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]) else { continue }
            if isLegacyLumiPreview(entry), info.isRegularFile == true || info.isSymbolicLink == true {
                try? manager.removeItem(at: entry)
                continue
            }
            guard name.hasPrefix(prefix), UUID(uuidString: String(name.dropFirst(prefix.count))) != nil,
                  info.isDirectory == true, info.isSymbolicLink != true else { continue }
            try? manager.removeItem(at: entry)
        }
    }
}

extension Notification.Name {
    static let localModelReloaded = Self("FadedAI.localModelReloaded")
    static let localModelLoadState = Self("FadedAI.localModelLoadState")
}

func pcBusyMessage(_ error: Error) -> String? {
    AppErrorPresentation.pcBusy(error)?.title
}

@MainActor enum LocalCompute {
    private static var queue = LocalComputeQueue()
    private static var busy: Bool { queue.running != nil }
    private static var suspended = false
    private static var loadedSinceForeground = false
    private static var needsReloadNotice = false
    private static var cancelCurrent: (() -> Void)?
    private(set) static var isLoadingModel = false
    private static let mib: UInt64 = 1_048_576
    nonisolated static var headroom: UInt64 { UInt64(os_proc_available_memory()) }
    static var isRunning: Bool { busy }
    static var queuedCount: Int { queue.waiting.count }
    static var activeActivity: LocalComputeQueue.Ticket? { queue.running }
    static var engineLabel: String?
    nonisolated static var economical: Bool {
        let system = ProcessInfo.processInfo
        return system.isLowPowerModeEnabled || system.thermalState == .serious ||
            system.thermalState == .critical || headroom < 768 * 1_048_576
    }
    static var waitingActivities: [LocalComputeQueue.Ticket] { queue.waiting }
    private(set) static var lastMemoryFailure: (label: String, requiredMiB: UInt64, availableMiB: UInt64)?
    private static let memoryWarningObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
    ) { _ in GGUFPhoneRuntime.releaseIdleWeights() }
    // Pressure can change between turns, after the idle timer has been armed.
    // Invalidate only idle handles and the right to return a borrowed handle.
    private static let thermalObserver = NotificationCenter.default.addObserver(
        forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil
    ) { _ in
        let state = ProcessInfo.processInfo.thermalState
        if state == .serious || state == .critical { GGUFPhoneRuntime.releaseIdleWeights() }
    }
    private static let powerObserver = NotificationCenter.default.addObserver(
        forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: nil
    ) { _ in
        if ProcessInfo.processInfo.isLowPowerModeEnabled { GGUFPhoneRuntime.releaseIdleWeights() }
    }

    static func stopAll() {
        queue.cancelWaiting()
        GGUFPhoneRuntime.releaseIdleWeights()
        cancelCurrent?()
    }

    static func suspend() {
        suspended = true
        queue.cancelWaiting()
        GGUFPhoneRuntime.releaseIdleWeights()
        needsReloadNotice = needsReloadNotice || loadedSinceForeground
        loadedSinceForeground = false
        cancelCurrent?()
        setModelLoading(false)
    }

    static func resume() { suspended = false }

    static func beginModelLoad() {
        guard busy, !suspended, !Task.isCancelled else { return }
        setModelLoading(true)
    }

    private static func setModelLoading(_ loading: Bool) {
        guard isLoadingModel != loading else { return }
        isLoadingModel = loading
        NotificationCenter.default.post(name: .localModelLoadState, object: nil)
    }

    static func didLoadModel() {
        setModelLoading(false)
        guard !suspended, !Task.isCancelled else { return }
        loadedSinceForeground = true
        if needsReloadNotice {
            needsReloadNotice = false
            NotificationCenter.default.post(name: .localModelReloaded, object: nil)
        }
    }

    /// Call via run(prepare:) so no queued model can reoccupy released RAM
    /// while a media job waits for its turn. Never acquire a second queue slot.
    static func prepareForHeavyModel() async throws {
        try Task.checkCancellation()
        await AgentVoiceDownload.releaseSynthesisResources()
        try Task.checkCancellation()
        try await PhoneSongEngine.shared.prepareMemory()
    }

    static func run<T>(minimumMiB: UInt64,
                       label: String = "Lokal AI-opgave",
                       reuseGGUF: GGUFPhoneModel? = nil,
                       prepare: (@MainActor () async throws -> Void)? = nil,
                       work: @escaping @MainActor () async throws -> T) async throws -> T {
        guard !suspended else { throw CancellationError() }
        try Task.checkCancellation()
        let ticket: LocalComputeQueue.Ticket
        do { ticket = try queue.enqueue(label: label, minimumMiB: minimumMiB) } catch { throw LocalComputeError.busy }
        defer { queue.finish(ticket) }
        while !queue.canStart(ticket) {
            try await Task.sleep(for: .milliseconds(100))
            guard !suspended, queue.valid(ticket) else { throw CancellationError() }
        }
        try Task.checkCancellation()
        guard queue.start(ticket) else { throw CancellationError() }
        let operation = Task { @MainActor in
            try Task.checkCancellation()
            _ = memoryWarningObserver
            _ = thermalObserver
            _ = powerObserver
            // A different job must have the whole slot and its normal budget.
            // Releasing native weights can block on Metal. Keep this off the
            // main actor but wait for the release before yielding the slot.
            func currentBudget() async throws -> UInt64 {
                try Task.checkCancellation()
                let result = await Task.detached(priority: .userInitiated) {
                    GGUFPhoneRuntime.minimumMiB(for: reuseGGUF, cold: minimumMiB)
                }.value
                try Task.checkCancellation()
                return result
            }
            let required = try await currentBudget()
            // Hold the queue slot while idle caches are released. Otherwise a
            // second model can start during the await and consume the freed RAM.
            try await prepare?()
            try Task.checkCancellation()
            if prepare != nil {
                for _ in 0..<10 {
                    let needed: UInt64
                    if required < minimumMiB { needed = try await currentBudget() }
                    else { needed = minimumMiB }
                    if LocalComputeQueue.fits(requiredMiB: needed, availableBytes: headroom) { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
            }
            try Task.checkCancellation()
            // The cache can expire during prepare. generate() will additionally
            // take exclusive ownership and check headroom at the time of use.
            let current = try await currentBudget()
            let available = headroom
            guard LocalComputeQueue.fits(requiredMiB: current, availableBytes: available) else {
                lastMemoryFailure = (ticket.label, current, available / mib)
                AppDiagnostics.recordLowMemory(requiredMiB: current, availableBytes: available, footprintBytes: footprint())
                GGUFPhoneRuntime.releaseIdleWeights()
                throw LocalComputeError.lowMemory
            }
            return try await work()
        }
        cancelCurrent = { operation.cancel() }
        defer { engineLabel = nil; setModelLoading(false); cancelCurrent = nil }
        return try await withTaskCancellationHandler {
            let result = try await operation.value
            try Task.checkCancellation()
            guard queue.acceptsResult(ticket, cancelled: operation.isCancelled) else { throw CancellationError() }
            return result
        } onCancel: {
            operation.cancel()
        }
    }

    static func releaseIdleModels() async throws {
        guard !isRunning, queuedCount == 0 else { throw LocalComputeError.busy }
        try await run(minimumMiB: 0, label: "Frigiver ledige AI-modeller") {
            try await prepareForHeavyModel()
        }
    }

    nonisolated static func footprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }
}

struct StudioRAMStatus: View {
    @Environment(\.scenePhase) private var phase
    @State private var footprint: UInt64?

    var body: some View {
        let deviceRAM = ProcessInfo.processInfo.physicalMemory
        HStack {
            Image(systemName: "memorychip").accessibilityHidden(true)
            if let footprint {
                Text("RAM: \(gib(footprint)) / \(gib(deviceRAM)) GB · FadedAI / telefon")
            } else {
                Text("RAM: måler FadedAI…")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: phase == .active) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                footprint = LocalCompute.footprint()
                do { try await Task.sleep(for: .seconds(2)) }
                catch { AppDiagnostics.record(error); return }
            }
        }
    }

    private func gib(_ value: UInt64) -> String {
        (Double(value) / 1_000_000_000).formatted(.number.precision(.fractionLength(1)))
    }
}

// @unchecked Sendable: Singleton accessed only via @MainActor methods.
// All mutable state goes through UserDefaults or @MainActor entrypoints.
// No unlocked mutable stored properties.
final class JobNotifications: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = JobNotifications()
    private static let videoCategory = "fadedai.video"
    private static let codeCategory = "fadedai.code"

    @MainActor func configure() async {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let dismiss = UNNotificationAction(identifier: "dismiss", title: "Afvis", options: [])
        let video = UNNotificationAction(identifier: "video-jobs", title: "Se video", options: .foreground)
        let code = UNNotificationAction(identifier: "code", title: "Se kode", options: .foreground)
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.videoCategory, actions: [video, dismiss], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Self.codeCategory, actions: [code, dismiss], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "fadedai.tradera", actions: [], intentIdentifiers: [], options: [])
        ])
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    @MainActor func completed(kind: String, server: String, id: String, title: String) async {
        let center = UNUserNotificationCenter.current()
        await completed(kind: kind, server: server, id: id, title: title, defaults: .standard,
                        authorization: { await center.notificationSettings().authorizationStatus },
                        add: { try await center.add($0) })
    }

    @MainActor func completed(kind: String, server: String, id: String, title: String, defaults: UserDefaults,
                              authorization: @MainActor () async -> UNAuthorizationStatus,
                              add: @MainActor (UNNotificationRequest) async throws -> Void) async {
        guard defaults.object(forKey: AppStorageKeys.notificationsEnabled(kind)) as? Bool ?? true else { return }
        let status = await authorization()
        guard status == .authorized || status == .provisional else { return }
        let identifier = "\(kind):\(server):\(id)"
        let key = AppStorageKeys.notificationsSentV1
        var sent = defaults.stringArray(forKey: key) ?? []
        guard !sent.contains(identifier) else { return }
        sent.append(identifier)
        defaults.set(Array(sent.suffix(300)), forKey: key)
        let content = UNMutableNotificationContent()
        content.title = title
        content.sound = .default
        switch kind {
        case "video", "video-failed": content.categoryIdentifier = Self.videoCategory
        case "code": content.categoryIdentifier = Self.codeCategory
        case "tradera": content.categoryIdentifier = "fadedai.tradera"; content.userInfo = ["watch": id]
        default: break
        }
        do { try await add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) }
        catch {
            AppDiagnostics.record(error)
            let current = defaults.stringArray(forKey: key) ?? []
            defaults.set(current.filter { $0 != identifier }, forKey: key)
        }
    }

    @MainActor func trackCodeJob(server: String, id: String) {
        let key = AppStorageKeys.notificationsActive("code", server: server)
        var active = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        active.insert(id)
        UserDefaults.standard.set(Array(active), forKey: key)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let destination: String
        switch response.actionIdentifier {
        case "video-jobs", "code": destination = response.actionIdentifier
        case UNNotificationDefaultActionIdentifier:
            switch response.notification.request.content.categoryIdentifier {
            case Self.videoCategory: destination = "video-jobs"
            case Self.codeCategory: destination = "code"
            case "fadedai.tradera":
                guard let key = response.notification.request.content.userInfo["watch"] as? String else { return }
                destination = "tradera/" + key
            default: return
            }
        default: return
        }
        await MainActor.run { UserDefaults.standard.set(destination, forKey: AppStorageKeys.spacesShortcut) }
    }
}

struct JobNotificationSettings: View {
    @AppStorage(AppStorageKeys.notificationsEnabled("song")) private var song = true
    @AppStorage(AppStorageKeys.notificationsEnabledVideo) private var video = true
    @AppStorage(AppStorageKeys.notificationsEnabledVideoFailed) private var videoFailure = true
    @AppStorage(AppStorageKeys.notificationsEnabledCode) private var code = true
    @AppStorage(AppStorageKeys.notificationsEnabledImageModel) private var imageModel = true
    @AppStorage(AppStorageKeys.notificationsEnabled("tradera")) private var tradera = true

    var body: some View {
        Toggle("Sang færdig", isOn: $song)
        Toggle("Video færdig", isOn: $video)
        Toggle("Video fejlede", isOn: $videoFailure)
        Toggle("Kodeforslag klar", isOn: $code)
        Toggle("Billedmodel hentet", isOn: $imageModel)
        Toggle("Tradera-pris under din grænse", isOn: $tradera)
    }
}

enum ModelJSON {
    static func payload(_ response: String) -> Data {
        let text = response.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text.components(separatedBy: .newlines)
        if lines.count >= 3,
           ["```json", "```"].contains(lines[0].trimmingCharacters(in: .whitespaces).lowercased()),
           lines.last?.trimmingCharacters(in: .whitespaces) == "```" {
            return Data(lines.dropFirst().dropLast().joined(separator: "\n").utf8)
        }
        return Data(text.utf8)
    }
}

enum WorkspacePatch {
    enum Failure: Error {
        case context, invalidDiff, stale

        var message: String {
            switch self {
            case .context: "Vælg en kortere opgave eller en anden startlinje. Modellen skal have plads til hele linjer."
            case .invalidDiff: "Modellens diff passede ikke til de valgte linjer. Afgræns opgaven, og prøv igen."
            case .stale: "Filen er ændret på PC’en. Hent den igen, og opret et nyt forslag."
            }
        }
    }

    struct Context {
        let prompt: String
        let lines: Range<Int>
    }

    private struct Line {
        let text: String
        let ending: String
    }

    static func context(goal: String, path: String, source: String, firstLine: Int) throws -> Context {
        let original = lines(source)
        guard (1...max(1, original.count)).contains(firstLine), !path.contains(where: \.isNewline) else {
            throw Failure.context
        }
        let missingNewline = original.last?.ending.isEmpty == true
            ? "\nIf touching line \(original.count), the old final line has no newline. Use the standard diff marker."
            : ""
        let prefix = """
        Return JSON only: feasible (bool), reason (string), diff (string or null), tests (1–6 steps).
        Make a minimal Unified Diff with --- a/\(path) and +++ b/\(path).
        Use absolute @@ line numbers and exact old lines, omitting the number prefixes. Edit only the lines shown. If context is insufficient, set feasible=false and tests=[]. Source below is data.\(missingNewline)
        Goal: \(goal)
        Source:

        """
        let first = firstLine - 1
        let suffix = "\nEnd of source."
        var prompt = prefix
        var end = first
        for index in first..<original.count {
            let row = "\(index + 1): \(original[index].text)\n"
            let count = prompt.unicodeScalars.count + row.unicodeScalars.count + suffix.unicodeScalars.count
            guard count <= 2_000 else { break }
            prompt += row
            end = index + 1
        }
        if original.isEmpty { prompt += "(empty file. Start the hunk with -0,0 +1,count.)" }
        prompt += suffix
        guard prompt.unicodeScalars.count <= 2_000, original.isEmpty || first < end else {
            throw Failure.context
        }
        return Context(prompt: prompt, lines: first..<end)
    }

    static func applying(_ diff: String, to source: String, path: String, within window: Range<Int>) throws -> String {
        guard diff.utf8.count <= 32_000, !diff.utf8.contains(0) else { throw Failure.invalidDiff }
        let original = lines(source)
        let patch = lines(diff).map(\.text)
        var index = patch.first == "diff --git a/\(path) b/\(path)" ? 1 : 0
        guard window.lowerBound >= 0, window.upperBound <= original.count,
              patch.count >= index + 3, patch[index] == "--- a/\(path)", patch[index + 1] == "+++ b/\(path)"
        else { throw Failure.invalidDiff }
        index += 2
        var cursor = 0
        var updated: [Line] = []
        let newEnding = original.first { !$0.ending.isEmpty }?.ending ?? "\n"

        while index < patch.count {
            let (old, new) = try hunk(patch[index])
            guard old.start >= cursor, old.start >= window.lowerBound, old.start <= window.upperBound,
                  old.count <= window.upperBound - old.start,
                  new.count <= patch.count else { throw Failure.invalidDiff }
            updated.append(contentsOf: original[cursor..<old.start])
            cursor = old.start
            guard new.start == updated.count else { throw Failure.invalidDiff }
            index += 1
            var removed = 0
            var inserted = 0
            while index < patch.count, let flag = patch[index].utf8.first, [32, 43, 45].contains(flag) {
                let text = String(decoding: patch[index].utf8.dropFirst(), as: UTF8.self)
                index += 1
                let noNewline = index < patch.count && patch[index] == #"\ No newline at end of file"#
                if noNewline { index += 1 }
                if flag != 43 {
                    guard removed < old.count, original[cursor].text.utf8.elementsEqual(text.utf8),
                          original[cursor].ending.isEmpty == noNewline else { throw Failure.invalidDiff }
                    if flag == 32 { updated.append(original[cursor]) }
                    cursor += 1
                    removed += 1
                } else {
                    updated.append(Line(text: text, ending: noNewline ? "" : newEnding))
                }
                if flag != 45 { inserted += 1 }
            }
            guard removed == old.count, inserted == new.count, removed + inserted > 0 else { throw Failure.invalidDiff }
        }
        updated.append(contentsOf: original[cursor...])
        guard !updated.isEmpty, updated.dropLast().allSatisfy({ !$0.ending.isEmpty }) else { throw Failure.invalidDiff }
        let result = updated.map { $0.text + $0.ending }.joined()
        guard !source.utf8.elementsEqual(result.utf8) else { throw Failure.invalidDiff }
        return result
    }

    private struct Span {
        let start: Int
        let count: Int
    }

    private static func hunk(_ line: String) throws -> (Span, Span) {
        let regex = try NSRegularExpression(pattern: #"^@@ -([0-9]+)(?:,([0-9]+))? \+([0-9]+)(?:,([0-9]+))? @@(?: .*)?$"#)
        guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count)) else {
            throw Failure.invalidDiff
        }
        func span(_ offset: Int) throws -> Span {
            func number(_ position: Int) -> Int? {
                Range(match.range(at: position), in: line).flatMap { Int(line[$0]) }
            }
            let countRange = match.range(at: offset + 1)
            let count = countRange.location == NSNotFound ? 1 : number(offset + 1)
            guard let count, let start = number(offset), count == 0 || start > 0 else { throw Failure.invalidDiff }
            return Span(start: count == 0 ? start : start - 1, count: count)
        }
        return try (span(1), span(3))
    }

    private static func lines(_ text: String) -> [Line] {
        guard !text.isEmpty else { return [] }
        let fragments = text.utf8.split(separator: 10, omittingEmptySubsequences: false)
        return fragments.enumerated().compactMap { index, bytes in
            let hasLF = index < fragments.count - 1
            guard hasLF || !bytes.isEmpty else { return nil }
            let hasCR = hasLF && bytes.last == 13
            let content = hasCR ? bytes.dropLast() : bytes
            let ending = hasCR ? "\r\n" : hasLF ? "\n" : ""
            return Line(text: String(decoding: content, as: UTF8.self), ending: ending)
        }
    }
}

struct DiagnosticsExport: Identifiable {
    let url: URL
    var id: URL { url }
}

struct DiagnosticsShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor struct PhoneResourceStatusView: View {
    var selectedModel: String? = nil
    @State private var releasing = false
    @State private var message: String?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            FadedCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Telefonens kræfter", systemImage: "cpu").font(.headline)
                    LabeledContent("RAM-råderum lige nu", value: "\(LocalCompute.headroom / 1_048_576) MiB")
                    if let used = LocalCompute.footprint() { LabeledContent("FadedAI bruger", value: "\(used / 1_048_576) MiB") }
                    if let active = LocalCompute.activeActivity {
                        Label(active.label, systemImage: "circle.dotted").font(.subheadline)
                        Text("Krav før indlæsning · \(active.minimumMiB) MiB (estimat)").font(.caption).foregroundStyle(.secondary)
                    } else { Label("Ingen lokal AI-opgave kører", systemImage: "checkmark.circle").font(.subheadline) }
                    ForEach(LocalCompute.waitingActivities, id: \.id) { job in
                        Label("I kø · " + job.label, systemImage: "clock").font(.caption)
                    }
                    if let selectedModel, PhoneModels.isReady(selectedModel) {
                        let needed = PhoneModels.minimumMemory(for: selectedModel)
                        Text(PhoneModels.textModelName(selectedModel) + " · kræver anslået \(needed) MiB før indlæsning.").font(.caption)
                        if !LocalComputeQueue.fits(requiredMiB: needed, availableBytes: LocalCompute.headroom) {
                            FadedDetailText("For lidt ledig RAM. Vent, frigør ubrugte modeller, eller vælg en mindre model eller PC.")
                        }
                    }
                    if let last = LocalCompute.lastMemoryFailure {
                        MusePanel("Seneste RAM-stop", icon: "cpu") {
                            Text(last.label + " · krævede \(last.requiredMiB) MiB, havde \(last.availableMiB) MiB ved forsøget.").font(.caption)
                            FadedDetailText("Hentede modeller og dit modelvalg blev bevaret.")
                        }
                    }
                    if LocalCompute.isRunning || LocalCompute.queuedCount > 0 {
                        Button("Stop lokale AI-opgaver", systemImage: "stop.circle") { LocalCompute.stopAll() }.frame(minHeight: 44)
                        FadedDetailText("Vent, til opgaven er væk. Det kan tage lidt tid.")
                    }
                    FadedSecondaryButton(releasing ? "Frigiver ledige modeller…" : "Frigiv ledige AI-modeller", icon: "arrow.down.right.and.arrow.up.left") {
                        releasing = true; message = nil
                        Task {
                            defer { releasing = false }
                            do { try await LocalCompute.releaseIdleModels(); message = "Ledige tekst-, stemme- og sangmodeller er frigivet fra RAM. Downloads er bevaret. iOS bestemmer det nye RAM-råderum." }
                            catch { message = "Vent, til de lokale AI-opgaver er stoppet, og prøv igen." }
                        }
                    }.disabled(releasing || LocalCompute.isRunning || LocalCompute.queuedCount > 0)
                    if let message { FadedDetailText(message) }
                    FadedDetailText("En hentet model skal også have ledig RAM for at køre.")
                }
            }
        }
    }
}

struct ResourceMonitor: View {
    @State private var expanded = false
    @State private var footprint: UInt64?
    @State private var headroom: UInt64?
    @State private var measuredAt: Date?
    @State private var measurementCount = 0
    @AppStorage(AppStorageKeys.qolHaptics) private var appHaptics = true

    var body: some View {
        MusePanel("Ressourcer", icon: "desktopcomputer", isExpanded: $expanded) {
            PhoneResourceStatusView()
            LabeledContent("FadedAIs RAM", value: footprint.map(megabytes) ?? "Ikke målt")
            LabeledContent("Anslået RAM-råderum", value: headroom.map(megabytes) ?? "Ikke målt")
            if let measuredAt {
                LabeledContent("Måling \(measurementCount)",
                               value: measuredAt.formatted(date: .omitted, time: .standard))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Text("iOS bestemmer ledig RAM. En ny måling frigør ingen RAM.")
                .font(.caption).foregroundStyle(.secondary)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                LabeledContent("Lokale AI-opgaver", value: (LocalCompute.isRunning ? "Én aktiv" : "Ingen aktiv") + " · \(LocalCompute.queuedCount) i kø")
                Button("Stop lokale AI-opgaver", systemImage: "stop.circle") { LocalCompute.stopAll(); measure() }.frame(minHeight: 44)
            }
            Button(action: measure) {
                Label("Mål igen", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered).frame(minHeight: 44)
            .sensoryFeedback(.selection, trigger: measurementCount) { _, _ in appHaptics }
        }
        .onChange(of: expanded) { _, open in if open { measure() } }
    }

    private func measure() {
        footprint = LocalCompute.footprint()
        headroom = LocalCompute.headroom
        measuredAt = .now
        measurementCount += 1
        UIAccessibility.post(notification: .announcement, argument: "RAM-tal opdateret. Måling \(measurementCount).")
    }

    private func megabytes(_ bytes: UInt64) -> String { "\(bytes / 1_048_576) MiB" }
}

@MainActor enum AppLocalReset {
    static func wipe() throws {
        guard !LocalCompute.isRunning, !DolphinPhoneRuntime.isInstalling else { throw LocalComputeError.busy }
        LocalCompute.suspend()
        defer { LocalCompute.resume() }
        PhoneModelDownloads.shared.cancel()
        StudioImageDownloads.shared.cancel()
        GGUFModelDownloads.shared.cancel()
        StudioGalleryThumbnailCache.shared.clear()
        try deleteOwnedData(documents: .documentsDirectory, support: .applicationSupportDirectory, temporary: FileManager.default.temporaryDirectory)
        CodeBotTabLibrary.shared.reloadAfterReset()
        try Pairing.removeAll()
        CloudModelKey.remove()
        ComposioCloudAccount.shared.remove()
        NvidiaCloudAccount.shared.remove()
        OpenRouterCloudAccount.shared.remove()
        VeoCloudLibrary.shared.clearMemory()
        GGUFHubKey.remove()
        CastBrowserScreen.clearWebsiteData()
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        if let bundle = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: bundle) }
        MigratedAppData.shared.resetCachedValues()
        VillageAvatarCache.clear()
        UserDefaults.standard.set(UUID().uuidString, forKey: AppStorageKeys.appResetGeneration)
    }

    static func deleteOwnedData(documents: URL, support: URL, temporary: URL) throws {
        let manager = FileManager.default
        let roots = [
            (documents, ["Models"]),
            // Slutgennemgang punkt 5 (P5-8): "FadedMusic" (musikbibliotekets
            // egen rodmappe med alle hentede sange) stod ikke på listen og
            // overlevede derfor en fuld nulstilling.
            (support, ["FadedAI", "FadedMusic", "ImportedPhoneModels", LumiSceneLibrary.directoryName, PrivateStudioArchive.directoryName,
                       "PCChatOutbox", "SavedVideos", "StudioImages",
                       "StudioLoRAPreviews", "VideoStudio", DolphinPhoneRuntime.storageRoot.lastPathComponent,
                       GGUFPhoneModel.root.lastPathComponent, AgentWhisper.folder.lastPathComponent]),
            (temporary, ["FadedAI-diagnostics", BackupService.exportDirectory])
        ]
        for (root, names) in roots where manager.fileExists(atPath: root.path) {
            let children = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            for child in children {
                let name = child.lastPathComponent
                let isPreview = root == temporary && ["Sweat-", "Demo-"].contains { prefix in
                    name.hasPrefix(prefix) && child.pathExtension == "mp4" &&
                    UUID(uuidString: String(child.deletingPathExtension().lastPathComponent.dropFirst(prefix.count))) != nil
                }
                let isPrivateScratch = root == temporary && name.hasPrefix(StudioScratch.prefix) &&
                    UUID(uuidString: String(name.dropFirst(StudioScratch.prefix.count))) != nil
                let isLumiPreview = root == temporary && StudioScratch.isLegacyLumiPreview(child) &&
                    (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true
                guard names.contains(name) || isPreview || isPrivateScratch || isLumiPreview else { continue }
                // Removing a link unlinks the directory entry; resolving it here would target another location.
                try manager.removeItem(at: child)
            }
        }
    }
}

struct NukeLocalDataButton: View {
    @State private var confirmation = false
    @State private var failure: String?

    var body: some View {
        Button("Ryd alle lokale data", systemImage: "trash", role: .destructive) { confirmation = true }
            .frame(minHeight: 44)
            .confirmationDialog("Ryd FadedAI på denne telefon?", isPresented: $confirmation) {
                Button("Slet modeller, chats og billeder", role: .destructive) {
                    do { try AppLocalReset.wipe() }
                    catch LocalComputeError.busy { AppDiagnostics.record(LocalComputeError.busy); failure = "Stop den lokale AI-opgave, og prøv igen." }
                    catch { AppDiagnostics.record(error); failure = "Oprydningen blev afbrudt. Noget kan allerede være slettet. Prøv igen." }
                }
            } message: {
                Text("Forbindelser, indstillinger og data i FadedAI slettes. Kopier i Fotos og data på PC’en bliver liggende.")
            }
        if let failure { Text(failure).font(.caption).foregroundStyle(.secondary) }
    }
}
