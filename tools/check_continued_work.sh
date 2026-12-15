#!/bin/sh
# Linux smoke test. Only the Apple services are faked. No iOS project or network.
# docker run --rm --pull=never --network none -v "${PWD}:/src:ro" -w /src swift:6.2.1-bookworm bash -c 'tr -d "\r" < tools/check_continued_work.sh | sh'
set -eu
cd "${1:-/src}"
source=Dependencies/CastBrowser/Sources/CastBrowserFeature/FadedBackgroundWork.swift
tmp=$(mktemp -d /tmp/continued-work.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/check.swift" <<'SWIFT'
import Foundation

struct Bundle {
    static let main = Self()
    let bundleIdentifier: String? = "org.example.tests"
    func object(forInfoDictionaryKey key: String) -> Any? {
        let data = try! Data(contentsOf: URL(fileURLWithPath: "App/Info.plist"))
        let plist = try! PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        return (plist[key] as! [String]).map {
            $0.replacingOccurrences(of: "$(PRODUCT_BUNDLE_IDENTIFIER)", with: bundleIdentifier!)
        }
    }
}
final class UserDefaults {
    static let standard = UserDefaults()
    var values: [String: Bool] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func bool(forKey key: String) -> Bool { values[key] ?? false }
}
final class ProcessInfo {
    static let processInfo = ProcessInfo()
    var isLowPowerModeEnabled = false
}
@MainActor final class UIApplication {
    enum State { case active, background }
    static let shared = UIApplication()
    var applicationState = State.active
}
class BGTask {
    var completions = [Bool]()
    func setTaskCompleted(success: Bool) { completions.append(success) }
}
final class BGContinuedProcessingTask: BGTask {
    let progress = Progress(totalUnitCount: 0)
    var expirationHandler: (@Sendable () -> Void)?
}
final class BGContinuedProcessingTaskRequest {
    enum Strategy { case fail, queue }
    var strategy = Strategy.queue
    let identifier: String
    init(identifier: String, title: String, subtitle: String) {
        precondition(!title.isEmpty && !subtitle.isEmpty)
        self.identifier = identifier
    }
}
@MainActor final class BGTaskScheduler {
    static let shared = BGTaskScheduler()
    var handlers = [String: (BGTask) -> Void]()
    var submitted = [String](), cancelled = [String]()
    var deny = false
    func register(forTaskWithIdentifier key: String, using queue: DispatchQueue,
                  launchHandler: @escaping (BGTask) -> Void) -> Bool {
        precondition(handlers[key] == nil)
        handlers[key] = launchHandler
        return true
    }
    func submit(_ request: BGContinuedProcessingTaskRequest) throws {
        precondition(request.strategy == .fail && handlers[request.identifier] != nil)
        if deny { throw CocoaError(.userCancelled) }
        submitted.append(request.identifier)
    }
    func cancel(taskRequestWithIdentifier key: String) { cancelled.append(key) }
    func launch(_ kind: FadedBackgroundWork.Kind) -> BGContinuedProcessingTask {
        let task = BGContinuedProcessingTask()
        handlers[kind.identifier]!(task)
        return task
    }
}
SWIFT

# Expose the iOS branches to Linux without copying or rewriting the controller logic.
tr -d '\r' < "$source" > "$tmp/source.swift"
sed -e 's/^ *#if canImport(BackgroundTasks) && os(iOS)$/#if os(Linux)/' \
    -e '/^import BackgroundTasks$/d' -e '/^import UIKit$/d' "$tmp/source.swift" >> "$tmp/check.swift"
cat >> "$tmp/check.swift" <<'SWIFT'

@MainActor func check() async throws {
    typealias Work = FadedBackgroundWork
    let scheduler = BGTaskScheduler.shared
    var events = [Work.State]()
    func record(_ event: Work.State) { events.append(event) }
    let first = UUID(), second = UUID()
    Work.start(.film, id: first, changed: record)
    precondition(events == [.unavailable])
    Work.register()
    Work.register()
    precondition(Set(scheduler.handlers.keys) == Set(Work.Kind.allCases.map(\.identifier)))
    print("ok 1 - registration matches Info.plist and is idempotent")

    events.removeAll()
    UserDefaults.standard.values["faded.bg.clips"] = false
    Work.start(.clip, id: first, changed: record)
    Work.start(.montage, id: first, changed: record)
    UserDefaults.standard.values.removeAll()
    UIApplication.shared.applicationState = .background
    Work.start(.film, id: first, changed: record)
    UIApplication.shared.applicationState = .active
    precondition(events == Array(repeating: .unavailable, count: 3) && scheduler.submitted.isEmpty)
    print("ok 2 - disabled clips and inactive starts do not submit")

    events.removeAll()
    UserDefaults.standard.values["faded.bg.respectLowPower"] = true
    ProcessInfo.processInfo.isLowPowerModeEnabled = true
    Work.start(.mix, id: first, changed: record)
    precondition(events == [.unavailable] && scheduler.submitted.isEmpty)
    ProcessInfo.processInfo.isLowPowerModeEnabled = false
    print("ok 3 - optional low power policy")

    events.removeAll()
    scheduler.deny = true
    Work.start(.film, id: first, changed: record)
    precondition(events == [.requesting, .unavailable] && !Work.isRunning(.film, id: first))
    scheduler.deny = false
    print("ok 4 - rejected request frees the slot")

    events.removeAll()
    Work.start(.film, id: first, changed: record)
    Work.start(.film, id: second, changed: record)
    precondition(events == [.requesting, .unavailable] && !Work.isRunning(.film, id: first))
    Work.update(.film, id: first, fraction: 0.25)
    let old = scheduler.launch(.film)
    precondition(events.last == .running && Work.isRunning(.film, id: first))
    precondition(old.progress.totalUnitCount == WorkProgress.scale && old.progress.fractionCompleted == 0.25)
    precondition(scheduler.launch(.film).completions == [false])
    print("ok 5 - running only after launch, duplicate launch rejected")

    for f in [0.1, 0, -.infinity, .nan, 2, -1] as [Double] { Work.update(.film, id: first, fraction: f) }
    precondition(old.progress.fractionCompleted == 0.25)
    Work.update(.film, id: first, fraction: 1)
    precondition(old.progress.completedUnitCount == WorkProgress.scale - 1)
    let oldExpiry = old.expirationHandler!
    Work.finish(.film, id: first, success: true)
    Work.finish(.film, id: first, success: false)
    precondition(old.completions == [true] && old.progress.fractionCompleted == 1 && events.last == .finished)
    print("ok 6 - monotonic progress and exactly one successful finish")

    events.removeAll()
    Work.start(.film, id: second, changed: record)
    let current = scheduler.launch(.film)
    Work.update(.film, id: first, fraction: 1)
    Work.finish(.film, id: first, success: false)
    oldExpiry()
    await Task.yield()
    precondition(current.completions.isEmpty && current.progress.completedUnitCount == 0)
    precondition(Work.isRunning(.film, id: second) && events == [.requesting, .running])
    print("ok 7 - stale progress, stop and expiry cannot touch replacement")

    current.expirationHandler!()
    for _ in 0..<100 where current.completions.isEmpty { await Task.yield() }
    Work.finish(.film, id: second, success: true)
    precondition(current.completions == [false] && events == [.requesting, .running, .expired])
    precondition(!Work.isRunning(.film, id: second) && current.expirationHandler == nil)
    print("ok 8 - system expiry closes the current job exactly once")

    events.removeAll()
    Work.start(.clip, id: first, changed: record)
    Work.finish(.clip, id: first, success: false)
    precondition(scheduler.cancelled.last == Work.Kind.clip.identifier)
    precondition(scheduler.launch(.clip).completions == [false] && events == [.requesting, .finished])
    print("ok 9 - stop before launch cancels the request")

    Work.start(.montage, id: first, changed: record)
    Work.start(.mix, id: second, changed: record)
    let montage = scheduler.launch(.montage), mix = scheduler.launch(.mix)
    Work.disable(.montage)
    precondition(montage.completions == [false] && events.last == .expired && mix.completions.isEmpty)
    Work.finish(.mix, id: second, success: false)
    precondition(mix.completions == [false] && mix.progress.completedUnitCount == 0)
    print("ok 10 - manual disable affects only the selected kind")
}
try await check()
SWIFT
swift -swift-version 5 "$tmp/check.swift"
