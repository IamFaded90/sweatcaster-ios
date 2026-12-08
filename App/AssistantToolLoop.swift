import Foundation

enum AssistantToolLoop {
    enum Budget: Int {
        case standard = 3
        case localWorkspace = 5
    }

    /// The trace contains no input arguments, file contents, or provider responses.
    enum Step: Equatable {
        case started(Int)
        case returned(Int)
        case unavailable(Int)
        case interrupted(Int)
    }

    static func run<Call: Hashable>(first: String, isolation: isolated (any Actor)? = #isolation,
                                   budget: Budget = .standard, onStep: (Step) -> Void = { _ in },
                                   repair: (() async throws -> String)? = nil,
                                   failureMessage: (Error) -> String = { _ in "Værktøjet stoppede. Ingen automatisk genkørsel er foretaget." },
                                   parse: (String) -> [Call]?,
                                   resolve: (Call) async throws -> String?,
                                   followUp: ([String], Bool) async throws -> String,
                                   display: (String) -> String) async throws -> String {
        var reply = first, seen = Set<Call>(), results: [String] = []
        var repaired = false
        rounds: while true {
            try Task.checkCancellation()
            guard let calls = parse(reply) else {
                let shown = display(reply)
                if shown != reply, results.isEmpty, !repaired, let repair {
                    repaired = true
                    reply = try await repair()
                    continue
                }
                return !results.isEmpty && shown != reply ? results.joined(separator: "\n") : shown
            }
            for call in calls {
                try Task.checkCancellation()
                guard seen.count < budget.rawValue, seen.insert(call).inserted else {
                    return results.isEmpty ? display(reply) : results.joined(separator: "\n")
                }
                let step = seen.count
                onStep(.started(step))
                do {
                    guard let result = try await resolve(call) else {
                        try Task.checkCancellation()
                        onStep(.unavailable(step))
                        // Only an unexecuted/unknown call can be repaired. Never
                        // repeat an executed action or an uncertain network request.
                        if results.isEmpty, !repaired, let repair {
                            repaired = true
                            reply = try await repair()
                            continue rounds
                        }
                        return results.isEmpty ? display(reply) : results.joined(separator: "\n")
                    }
                    try Task.checkCancellation()
                    results.append(result)
                    // A tool response can be a refusal; only the tool's verified receipt proves a write.
                    onStep(.returned(step))
                } catch is CancellationError {
                    onStep(.interrupted(step))
                    throw CancellationError()
                } catch {
                    onStep(.interrupted(step))
                    try Task.checkCancellation()
                    return (results + [failureMessage(error)]).joined(separator: "\n")
                }
            }
            do { reply = try await followUp(results, seen.count == budget.rawValue) }
            catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation(); return results.joined(separator: "\n") }
        }
    }
}
