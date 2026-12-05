import Foundation

enum AssistantToolLoop {
    static func run<Call: Hashable>(first: String, isolation: isolated (any Actor)? = #isolation,
                                   parse: (String) -> [Call]?,
                                   resolve: (Call) async throws -> String?,
                                   followUp: ([String], Bool) async throws -> String,
                                   display: (String) -> String) async throws -> String {
        var reply = first, seen = Set<Call>(), results: [String] = []
        while true {
            try Task.checkCancellation()
            guard let calls = parse(reply) else {
                let shown = display(reply)
                return !results.isEmpty && shown != reply ? results.joined(separator: "\n") : shown
            }
            for call in calls {
                try Task.checkCancellation()
                guard seen.count < 3, seen.insert(call).inserted else {
                    return results.isEmpty ? display(reply) : results.joined(separator: "\n")
                }
                do {
                    guard let result = try await resolve(call) else {
                        return results.isEmpty ? display(reply) : results.joined(separator: "\n")
                    }
                    results.append(result)
                } catch is CancellationError { throw CancellationError() }
                catch {
                    try Task.checkCancellation()
                    return (results + ["Værktøjet stoppede. Ingen automatisk genkørsel er foretaget."]).joined(separator: "\n")
                }
            }
            do { reply = try await followUp(results, seen.count == 3) }
            catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation(); return results.joined(separator: "\n") }
        }
    }
}
