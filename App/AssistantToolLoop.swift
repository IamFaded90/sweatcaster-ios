import Foundation

enum AssistantToolLoop {
    // Unknown tools and writes never participate in automatic recovery.
    enum Read: Hashable { case web, fileList, fileContent }
    protocol ClassifiedCall {
        var recoveryRead: Read? { get }
    }

    static let refusalPrefix = "Værktøjet blev ikke kørt: "
    static let unconfirmedPrefix = "Handlingen kunne ikke bekræftes. "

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
        var failedRead: Read?
        var endAfterFeedback = false
        rounds: while true {
            try Task.checkCancellation()
            guard let calls = parse(reply) else {
                let shown = display(reply)
                // A prose answer may explain a refusal. It must not replace
                // the app's own visible record of the blocked call.
                if let refusal = results.last, refusal.hasPrefix(refusalPrefix) {
                    guard shown == reply, !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          !shown.contains(refusal) else { return refusal }
                    return refusal + "\n\n" + shown
                }
                if shown != reply, results.isEmpty, !repaired, let repair {
                    repaired = true
                    reply = try await repair()
                    continue
                }
                return !results.isEmpty && shown != reply ? results.joined(separator: "\n") : shown
            }
            guard !endAfterFeedback, !calls.isEmpty else {
                return results.isEmpty ? display(reply) : results.joined(separator: "\n")
            }
            for call in calls {
                try Task.checkCancellation()
                let read = (call as? any ClassifiedCall)?.recoveryRead
                if let failedRead {
                    // Allow one different lookup in the same workspace only. Never
                    // forward private data to a new service or execute a stale batch.
                    guard !endAfterFeedback, let read, read != failedRead,
                          read != .web, failedRead != .web else {
                        return results.joined(separator: "\n")
                    }
                    endAfterFeedback = true
                }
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
                    if result.hasPrefix(unconfirmedPrefix) {
                        onStep(.interrupted(step))
                        return results.joined(separator: "\n")
                    }
                    if result.hasPrefix(refusalPrefix) {
                        onStep(.unavailable(step))
                        endAfterFeedback = true
                        break
                    }
                    // A tool response can be a refusal; only the tool's verified receipt proves a write.
                    onStep(.returned(step))
                    if endAfterFeedback { break }
                } catch is CancellationError {
                    onStep(.interrupted(step))
                    throw CancellationError()
                } catch {
                    onStep(.interrupted(step))
                    try Task.checkCancellation()
                    guard let read else {
                        return (results + [failureMessage(error)]).joined(separator: "\n")
                    }
                    // Do not feed provider errors, file paths or request data into a prompt.
                    endAfterFeedback = failedRead != nil || read == .web || seen.count >= budget.rawValue
                    failedRead = read
                    let reason = read == .web ? "Webopslaget mislykkedes." : "Opslaget i arbejdsrummet mislykkedes."
                    let next = endAfterFeedback
                        ? "Jeg kunne ikke bekræfte indholdet. Kan du dele teksten her?"
                        : "Indholdet er ubekræftet. Et andet lokalt filopslag eller en præcisering er nødvendig."
                    results.append(reason + " " + next)
                    break
                }
            }
            do { reply = try await followUp(results, endAfterFeedback || seen.count == budget.rawValue) }
            catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation(); return results.joined(separator: "\n") }
        }
    }
}
