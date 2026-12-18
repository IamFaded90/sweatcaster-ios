import Foundation

public struct AgentModelExchange: Sendable {
    public let prompt: String
    public let reply: String
    /// Keep a genuine assistant tool turn in the model's dialogue, not just a user-text summary.
    /// The current prompt contains its checked result. No hidden reasoning is stored or replayed.
    public static func recent(_ task: AgentRecord) -> [Self] {
        // After a no-progress retry, replaying the same assistant call can make a
        // small model echo it again. The verified receipts remain in the prompt;
        // omit only the synthetic dialogue pair until real progress is recorded.
        guard task.editKind == nil, task.needsFreshPlanning != true, let receipt = task.deliveryReceipts.last(where: { !task.deletedResults.contains($0.id) }),
              let call = task.calls.first(where: { $0.id == receipt.id }), call.input.count <= 4_000 else { return [] }
        // The journal stores canonical argument JSON as a String for MCP. Replaying that
        // serialization as another JSON string teaches nested escaping to the model.
        // Restore the original structured arguments without rewriting any document text.
        let object = (try? JSONSerialization.jsonObject(with: Data(call.input.utf8))) as? [String: Any]
        let input: Any = object.map { $0 as Any } ?? call.input
        guard let data = try? JSONSerialization.data(withJSONObject: ["tool": call.tool, "input": input], options: [.sortedKeys]) else { return [] }
        return [.init(prompt: String(task.userRequest.prefix(1_200)), reply: String(decoding: data,as: UTF8.self))]
    }
}
