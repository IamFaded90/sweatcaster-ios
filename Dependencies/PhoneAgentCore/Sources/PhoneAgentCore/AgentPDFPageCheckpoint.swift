import Foundation

/// Page checkpoints for the explicitly shared PDF, inspired by OpenIntelligence's
/// fingerprinted streaming import. This FadedAI implementation uses its own
/// storage and validation and does not import the upstream runtime.
public struct AgentPDFPageCheckpoint: Codable, Equatable, Sendable {
    public struct Page: Codable, Equatable, Sendable {
        public let number: Int
        public let text: String
        let attemptedOCR: Bool
        let incomplete: Bool
    }

    public enum Extraction {
        case text(String, attemptedOCR: Bool)
        case unavailable
    }

    public static let storedByteLimit = 200_000
    private static let maximumPages = 30
    private static let maximumText = 24_000

    private let format: Int
    public let sourceID: UUID
    public let fingerprint: String
    public let pageCount: Int
    public private(set) var pages: [Page]
    private var ocrLimit: Int?

    public var supportedPages: Int { min(pageCount, Self.maximumPages) }
    public var truncated: Bool { pages.count < pageCount || pages.contains(where: \.incomplete) }

    public var coverageNotice: String? {
        guard truncated else { return nil }
        let missing = pages.filter { $0.incomplete && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map(\.number)
        let partial = pages.filter { $0.incomplete && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map(\.number)
        var unread = Self.pageRanges(missing)
        if pages.count < pageCount {
            let start = pages.count + 1
            unread.append(start == pageCount ? String(start) : "\(start)–\(pageCount)")
        }
        let messages = [unread.isEmpty ? nil : "Ingen læsbar tekst fra side: " + unread.joined(separator: ", ") + ".",
                        partial.isEmpty ? nil : "Kun delvist læst: side " + Self.pageRanges(partial).joined(separator: ", ") + "."]
        return messages.compactMap { $0 }.joined(separator: " ")
    }

    private static func pageRanges(_ numbers: [Int]) -> [String] {
        var ranges: [ClosedRange<Int>] = []
        for number in numbers {
            if let last = ranges.last, last.upperBound + 1 == number {
                ranges[ranges.count - 1] = last.lowerBound...number
            } else { ranges.append(number...number) }
        }
        return ranges.map { $0.lowerBound == $0.upperBound ? String($0.lowerBound) : "\($0.lowerBound)–\($0.upperBound)" }
    }

    public static func restore(_ data: Data?, sourceID: UUID, fingerprint: String, pageCount: Int, ocrPageLimit: Int = 3) -> Self {
        let boundedOCR = min(max(ocrPageLimit, 0), maximumPages)
        let fresh = Self(format: 1, sourceID: sourceID, fingerprint: fingerprint, pageCount: pageCount, pages: [], ocrLimit: boundedOCR)
        guard let data, data.count <= storedByteLimit,
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.format == 1, value.sourceID == sourceID,
              value.fingerprint == fingerprint, value.pageCount == pageCount,
              value.pages.count <= max(0, fresh.supportedPages),
              value.pages.enumerated().allSatisfy({ $0.offset + 1 == $0.element.number }),
              (value.ocrLimit ?? 3) == boundedOCR,
              value.pages.filter(\.attemptedOCR).count <= boundedOCR,
              value.pages.reduce(0, { $0 + $1.text.unicodeScalars.count }) <= maximumText else { return fresh }
        return value
    }

    public mutating func process(
        continueAtTextLimit: Bool = false,
        read: (Int, Bool) throws -> Extraction,
        persist: (Self) throws -> Void
    ) throws {
        var remainingText = Self.maximumText - pages.reduce(0) { $0 + $1.text.unicodeScalars.count }
        var remainingOCR = (ocrLimit ?? 3) - pages.filter(\.attemptedOCR).count
        while pages.count < supportedPages, remainingText > 0 || continueAtTextLimit {
            try Task.checkCancellation()
            let number = pages.count + 1
            let extraction = try read(number, remainingOCR > 0)
            try Task.checkCancellation()
            let next: Page
            switch extraction {
            case .unavailable:
                next = .init(number: number, text: "", attemptedOCR: false, incomplete: true)
            case let .text(text, attemptedOCR):
                guard !attemptedOCR || remainingOCR > 0 else { throw PhoneAgentError.invalid("OCR-grænsen er nået.") }
                let prefix = text.unicodeScalars.prefix(remainingText)
                next = .init(number: number, text: String(prefix), attemptedOCR: attemptedOCR,
                             incomplete: prefix.count < text.unicodeScalars.count || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            var completed = self
            completed.pages.append(next)
            // Progress advances only after the new page has been saved successfully.
            try persist(completed)
            self = completed
            remainingText -= next.text.unicodeScalars.count
            if next.attemptedOCR { remainingOCR -= 1 }
        }
    }

    public func serialized() throws -> Data {
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.storedByteLimit else { throw PhoneAgentError.tooLarge }
        return data
    }
}
