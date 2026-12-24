import BackgroundTasks
import UIKit

/// Drains the existing durable chat outbox using the paired identity and its normal claim/retry rules.
/// The registration, rescheduling and expiration flow follows SwiftResilience's background drainer.
@MainActor enum PCChatBackgroundDelivery {
    static let identifier = "dk.fadedai.pc-chat-outbox"
    private static let suspendedKey = "fadedai.pc-chat-outbox.private-session"
    private static var registered = false
    private static var running: Task<Void, Never>?

    static func register() {
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            Task { @MainActor in
                guard let processing = task as? BGProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                deliver(processing)
            }
        }
    }

    static func setPrivateSession(_ active: Bool) {
        UserDefaults.standard.set(active, forKey: suspendedKey)
        if active {
            running?.cancel()
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
    }

    static func schedule(using api: LiveAPI?) {
        guard !isSuspended else { return }
        let queued = api.map { PCChatOutbox().pendingCount(for: $0.server.address, targetID: $0.queueTargetID, handoffsOnly: true) > 0 } ?? false
        guard queued || AssistantWatches.shared.hasPending else { return }
        submit()
    }

    static var isSuspended: Bool { UserDefaults.standard.bool(forKey: suspendedKey) }

    private static func submit() {
        guard registered, !isSuspended else { return }
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = Date.now.addingTimeInterval(300)
        do { try BGTaskScheduler.shared.submit(request) }
        catch { AppDiagnostics.record(error) }
    }

    private static func deliver(_ processing: BGProcessingTask) {
        guard running == nil, !isSuspended else {
            processing.setTaskCompleted(success: false)
            return
        }
        let work = Task { @MainActor in
            var completed = false
            defer {
                running = nil
                processing.setTaskCompleted(success: completed && !Task.isCancelled)
            }
            guard UIApplication.shared.isProtectedDataAvailable else {
                submit()
                return
            }
            var api: LiveAPI?
            if let address = UserDefaults.standard.string(forKey: Pairing.addressKey),
               let server = try? Server(address), let key = try? Pairing.load(address) {
                api = try? LiveAPI(server: server, token: key)
            }
            if !Task.isCancelled, let api { await PCChatOutbox().deliverReady(using: api) }
            if !Task.isCancelled { await AssistantWatches.shared.check(api: api) }
            // Expiration can leave work waiting. Schedule a new run without marking this run successful.
            guard UIApplication.shared.isProtectedDataAvailable else {
                submit()
                return
            }
            let pending = api.map { PCChatOutbox().pendingCount(for: $0.server.address, targetID: $0.queueTargetID, handoffsOnly: true) } ?? 0
            if pending > 0 || AssistantWatches.shared.hasPending { submit() }
            completed = pending == 0
        }
        running = work
        processing.expirationHandler = { work.cancel() }
    }
}
