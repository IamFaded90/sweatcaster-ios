import Foundation
@main enum LabTextWorkflowChecks {
    static func main() throws {
        let a = LabTextWorkflow(steps: [.trim,.unique])
        let b = LabTextWorkflow(steps: [.trim,.sort])
        let input = " B\nA\nB "
        precondition(a.divergence(from: b, input: input) == 1)
        precondition(a.trace(input).last == "B\nA")
        let restored = try JSONDecoder().decode(LabTextWorkflow.self, from: JSONEncoder().encode(a))
        precondition(a.divergence(from: restored, input: input) == nil)
        precondition(a.divergence(from: LabTextWorkflow(steps: [.trim]), input: input) == 1)
        let automation = LabTextWorkflow(steps: [.unique], purpose: "Fjern dubletter", trigger: .text)
        precondition(automation.preview(event: .manual, sample: "A\nA") == nil)
        precondition(automation.preview(event: .text, sample: "A\nA") == ["A"])
        precondition(restored.preview(event: .manual, sample: input) == a.trace(input))
        print("PASS workflow version persistence, identical input, divergence and removed steps")
    }
}
