import Foundation

public enum AgentNotificationDelivery {
    /// A failed enqueue is pending, never accepted. Stable ids reconcile a restart.
    public static func deliver(id: String, known: Set<String>, enqueue: () async throws -> Void) async -> Bool {
        if known.contains(id) { return true }
        do { try await enqueue(); return true } catch { return false }
    }
}
