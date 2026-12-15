import Foundation

/// Deterministic checks of actual outputs. Passing does not imply factual or artistic correctness.
enum AssistantResultCheck {
    struct Finding: Equatable {
        let title: String
        let passed: Bool
        let evidence: String
    }
    /// End time is exclusive. Seek just inside the last frame when playback finished.
    static func frameTime(_ seconds: Double, duration: Double) -> Double? {
        guard duration.isFinite, duration > 0, seconds.isFinite else { return nil }
        return max(0, min(seconds, duration - min(duration * 0.5, 1.0 / 600)))
    }
    struct Report: Equatable {
        let findings: [Finding]
        var accepted: Bool { !findings.isEmpty && findings.allSatisfy(\.passed) }
        var issues: String { findings.filter { !$0.passed }.map { $0.title + ": " + $0.evidence }.joined(separator: "; ") }
        var receipt: String { findings.filter(\.passed).map(\.evidence).joined(separator: " · ") }
    }
    struct Failure: LocalizedError {
        let report: Report
        var errorDescription: String? { "Resultatkontrollen stoppede forsøget: " + report.issues + ". Originalen er bevaret." }
    }
    static func text(_ output: String, source: String? = nil, instruction: String = "") -> Report {
        let clean = output.trimmingCharacters(in: .whitespacesAndNewlines)
        var findings = [Finding(title: "Læsbar tekst", passed: !clean.isEmpty && clean.utf8.count <= 80_000,
                                evidence: "\(clean.count) tegn i resultatet")]
        let rawTool = clean.range(of: #"^\s*(?:```(?:json)?\s*)?\{\s*"tool"\s*:"#, options: .regularExpression) != nil
        findings.append(.init(title: "Færdig tekst", passed: !rawTool, evidence: rawTool ? "Svaret indeholder en kommando i stedet for færdig tekst" : "Teksten kan vises"))
        let request = instruction.lowercased()
        if let source, request.range(of: #"\b(kortere|forkort|kort den|shorter|shorten)\b"#, options: .regularExpression) != nil {
            findings.append(.init(title: "Kortere tekst", passed: clean.count < source.trimmingCharacters(in: .whitespacesAndNewlines).count,
                                  evidence: "Før \(source.count) tegn, nu \(clean.count) tegn"))
        }
        if let regex = try? NSRegularExpression(pattern: #"(?:højst|max(?:imalt)?\.?|at most)\s+(\d{1,4})\s+(?:ord|words)\b"#),
           let match = regex.firstMatch(in: request, range: NSRange(request.startIndex..., in: request)),
           let range = Range(match.range(at: 1), in: request), let limit = Int(request[range]), limit > 0 {
            let words = clean.split(whereSeparator: \.isWhitespace).count
            findings.append(.init(title: "Ordgrænse", passed: words <= limit, evidence: "\(words) ord, højst \(limit)"))
        }
        return .init(findings: findings)
    }
    // Same overflow-safe pixel budget as AgentImage in Kilde/SelectedResources.
    // For generated results, check the actual decoded thumbnail as well as the header.
    static func image(width: Int, height: Int, complete: Bool, preview: Bool) -> Report {
        let safe = height >= 16 && width >= 16 && width <= 120_000_000 / height
        return Report(findings: [
            Finding(title: "Billedstørrelse", passed: safe, evidence: "\(width) × \(height) pixel"),
            Finding(title: "Billedfil", passed: complete, evidence: complete ? "Hele filen er modtaget" : "Filen er ufuldstændig"),
            Finding(title: "Forhåndsvisning", passed: preview, evidence: preview ? "Billedet kan vises" : "Billedet kunne ikke åbnes")
        ])
    }

    static func media(bytes: Int, duration: Double, expectedDuration: Double? = nil, hasTrack: Bool) -> Report {
        var findings = [Finding(title: "Gemt fil", passed: bytes > 0, evidence: "\(bytes) byte"),
                        Finding(title: "Afspilning", passed: hasTrack && duration.isFinite && duration > 0,
                                evidence: hasTrack && duration.isFinite ? String(format: "Læsbar mediekanal · %.1f sek.", duration) : "Ingen læsbar mediekanal/varighed")]
        if let expectedDuration {
            let tolerance = max(1, expectedDuration * 0.05)
            findings.append(.init(title: "Ønsket længde", passed: expectedDuration.isFinite && expectedDuration > 0 && abs(duration - expectedDuration) <= tolerance,
                                  evidence: "Ønsket \(expectedDuration) sek., faktisk \(duration) sek."))
        }
        return .init(findings: findings)
    }
    struct TextResult { let text: String; let report: Report; let repaired: Bool }
    static func checkedText(source: String? = nil, instruction: String,
                            generate: (String?) async throws -> String) async throws -> TextResult {
        try Task.checkCancellation()
        let first = try await generate(nil)
        try Task.checkCancellation()
        let report = text(first, source: source, instruction: instruction)
        if report.accepted { return .init(text: first, report: report, repaired: false) }
        // Only pure text generation is retried. A timeout or uncertain external action is never retried here.
        let repaired = try await generate(String(report.issues.prefix(350)))
        try Task.checkCancellation()
        let second = text(repaired, source: source, instruction: instruction)
        guard second.accepted else { throw Failure(report: second) }
        return .init(text: repaired, report: second, repaired: true)
    }
}
