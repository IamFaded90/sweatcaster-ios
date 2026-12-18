import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

enum LabReminders {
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
        let fields: Set<Calendar.Component> = plan.daily ? [.hour,.minute] : [.year,.month,.day,.hour,.minute]
        let trigger = UNCalendarNotificationTrigger(dateMatching:Calendar.current.dateComponents(fields,from:plan.date),repeats:plan.daily)
        guard trigger.nextTriggerDate() != nil else { return false }
        try await center.add(UNNotificationRequest(identifier:plan.key(owner),content:content,trigger:trigger))
        return true
    }
    #endif
}
