import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

#if canImport(UIKit)
final class LabReplyHandler: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = LabReplyHandler()
    @MainActor weak var chat: LabChat?
    @MainActor static func install() {
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        let reply = UNTextInputNotificationAction(identifier: "lab.reply", title: "Læg svar i trådens kø",
            options: [.authenticationRequired, .foreground], textInputButtonTitle: "Gem i kø", textInputPlaceholder: "Svar")
        center.setNotificationCategories([UNNotificationCategory(identifier: "lab.plan", actions: [reply],
            intentIdentifiers: [], options: [])])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard response.actionIdentifier == "lab.reply", let reply = response as? UNTextInputNotificationResponse,
              let raw = request.content.userInfo["origin"] as? String, let thread = UUID(uuidString: raw) else { return }
        let key = request.identifier
        let message = reply.userText.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<50 {
            let recipient = await self.chat
            if let chat = recipient {
                await chat.queueReply(key: key, thread: thread, text: message)
                return
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
#endif

enum LabReminders {
    static func nextTime(_ clock: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let pair = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard pair.count == 2, pair.allSatisfy({ $0.count == 2 && $0.allSatisfy { $0.isNumber } }),
              let hour = Int(pair[0]), let minute = Int(pair[1]), (0..<24).contains(hour), (0..<60).contains(minute),
              let date = calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0),
                  matchingPolicy: .strict), date.timeIntervalSince(now) < 26 * 3600 else { return nil }
        return date
    }

    static func remove(_ plans:[LabPlan],owner:UUID) {
        #if canImport(UserNotifications)
        let keys = plans.map { $0.key(owner) }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers:keys)
        center.removeDeliveredNotifications(withIdentifiers:keys)
        #endif
    }
    #if canImport(UserNotifications)
    static func schedule(_ plan:LabPlan, owner:UUID) async throws -> Bool {
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options:[.alert,.sound]) else { return false }
        let content = UNMutableNotificationContent()
        content.title = "FadedAI Test"
        content.body = "En planlagt opgave er klar til gennemgang i botprofilen."
        content.sound = .default
        if let origin = plan.origin {
            content.categoryIdentifier = "lab.plan"
            content.userInfo = ["origin": origin.uuidString]
        }
        let fields: Set<Calendar.Component> = plan.daily ? [.hour,.minute] : [.year,.month,.day,.hour,.minute]
        let trigger = UNCalendarNotificationTrigger(dateMatching:Calendar.current.dateComponents(fields,from:plan.date),repeats:plan.daily)
        guard trigger.nextTriggerDate() != nil else { return false }
        try await center.add(UNNotificationRequest(identifier:plan.key(owner),content:content,trigger:trigger))
        return true
    }
    #endif
}
