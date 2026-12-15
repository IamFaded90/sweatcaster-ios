import Foundation
import NaturalLanguage

enum LocalTextRanking {
    private static func terms(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "da_DK"))
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// BM25 and reciprocal rank fusion, as in SQLiteVecKit's hybrid search.
    static func lexicalOrder(query: String, texts: [String], completingLastWord: Bool = false) throws -> [Int] {
        let wordsInQuery = terms(in: query).prefix(64)
        let queryTerms = Set(wordsInQuery)
        let prefix = completingLastWord ? wordsInQuery.last.flatMap { $0.count >= 3 ? $0 : nil } : nil
        guard !queryTerms.isEmpty, !texts.isEmpty else { return [] }
        var documentCounts: [String: Int] = [:]
        var counts: [(length: Int, hits: [String: Int])] = []
        for text in texts {
            try Task.checkCancellation()
            let words = terms(in: text)
            var hits: [String: Int] = [:]
            for (offset, word) in words.enumerated() {
                if offset.isMultiple(of: 256) { try Task.checkCancellation() }
                if queryTerms.contains(word) { hits[word, default: 0] += 1 }
                else if let prefix, word.hasPrefix(prefix) { hits[prefix, default: 0] += 1 }
            }
            for word in hits.keys { documentCounts[word, default: 0] += 1 }
            counts.append((words.count, hits))
        }
        let meanLength = max(1, Double(counts.reduce(0) { $0 + $1.length }) / Double(counts.count))
        let total = Double(counts.count)
        let scores: [(index: Int, score: Double)] = counts.enumerated().compactMap { index, item in
            let lengthPenalty = 1.2 * (0.25 + 0.75 * Double(item.length) / meanLength)
            let score = item.hits.reduce(0.0) { sum, pair in
                let occurrences = Double(documentCounts[pair.key, default: 0])
                let frequency = Double(pair.value)
                let idf = log(1 + (total - occurrences + 0.5) / (occurrences + 0.5))
                return sum + idf * (frequency * 2.2 / (frequency + lengthPenalty))
            }
            return score > 0 ? (index, score) : nil
        }
        return scores.sorted { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }.map(\.index)
    }

    /// Keep a source's opening and ending, plus a relevant passage from the middle.
    /// Each omission is visible and the text budget includes the omission markers.
    static func evidenceExcerpt(_ text: String, query: String, limit: Int) throws -> String {
        guard limit >= 32 else { return String(text.prefix(max(0, limit))) }
        let characters = Array(text)
        guard characters.count > limit else { return text }

        let omission = "\n[…]\n"
        let edge = (limit - 2 * omission.count) / 3
        let middleSize = limit - 2 * (edge + omission.count)
        let middle = edge..<(characters.count - edge)
        let keywords = Set(terms(in: query).filter { $0.count >= 3 }.prefix(64))
        var spans: [Range<Int>] = []
        var seen = Set<Range<Int>>()
        var wordStart: Int?
        if !keywords.isEmpty {
            for offset in middle.lowerBound...middle.upperBound {
                if offset.isMultiple(of: 256) { try Task.checkCancellation() }
                if offset < middle.upperBound, characters[offset].isLetter || characters[offset].isNumber {
                    if wordStart == nil { wordStart = offset }
                } else if let start = wordStart {
                    wordStart = nil
                    let word = String(characters[start..<offset])
                    if let term = terms(in: word).first, keywords.contains(term) {
                        let span = matchedExcerptRange(start, within: middle, length: middleSize)
                        if seen.insert(span).inserted { spans.append(span) }
                    }
                }
            }
        }

        let windows = spans.map { String(characters[$0]) }
        if let index = try lexicalOrder(query: query, texts: windows).first {
            return renderEvidence([0..<edge, spans[index], middle.upperBound..<characters.count],
                                  from: characters, omission: omission)
        }
        let remaining = limit - omission.count
        let openingSize = remaining / 2
        let endingSize = remaining - openingSize
        return renderEvidence([0..<openingSize, (characters.count - endingSize)..<characters.count],
                              from: characters, omission: omission)
    }

    // Adapted from OpenBot v0.80.0 history-tools.ts (PolyForm Noncommercial 1.0.0).
    // Keep the source's matched offset and look-behind window, using Swift character
    // positions and the caller's budget instead of JS code units and a fixed 400.
    private static func matchedExcerptRange(_ match: Int, within bounds: Range<Int>, length: Int) -> Range<Int> {
        let lookBehind = min(100, length / 4)
        let offset = max(bounds.lowerBound, min(match - lookBehind, bounds.upperBound - length))
        return offset..<(offset + length)
    }

    // Adapted from FadedAI's Windows _trim_edges/comparison_excerpt, derived from
    // OpenAI Codex truncate.rs (Apache-2.0). See FadedAI-GitHub-Notices.txt.
    private static func renderEvidence(_ spans: [Range<Int>], from characters: [Character], omission: String) -> String {
        var merged: [Range<Int>] = []
        for span in spans {
            if let last = merged.last, span.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else {
                merged.append(span)
            }
        }

        func safeCut(_ offset: Int) -> Bool {
            guard offset > 0, offset < characters.count else { return true }
            guard characters[offset - 1].isWhitespace || characters[offset].isWhitespace else { return false }
            let left = characters[..<offset].reversed().first { !$0.isWhitespace }
            let right = characters[offset...].first { !$0.isWhitespace }
            // A space, including narrow or non-breaking spaces, can group thousands.
            return left?.isNumber != true || right?.isNumber != true
        }

        let safeSpans: [Range<Int>] = merged.compactMap { span in
            var start = span.lowerBound
            var end = span.upperBound
            while start < end, !safeCut(start) { start += 1 }
            while start < end, !safeCut(end) { end -= 1 }
            return start < end ? start..<end : nil
        }
        guard let first = safeSpans.first, let last = safeSpans.last else { return omission }
        let excerpt = safeSpans.map { String(characters[$0]) }.joined(separator: omission)
        return (first.lowerBound == 0 ? "" : omission) + excerpt + (last.upperBound == characters.count ? "" : omission)
    }

    static func fusedOrder(_ rankings: [[Int]], limit: Int) -> [Int] {
        var scores: [Int: Double] = [:]
        for order in rankings {
            for (rank, index) in order.enumerated() { scores[index, default: 0] += 1 / Double(61 + rank) }
        }
        return Array(scores.keys.sorted {
            let left = scores[$0, default: 0]
            let right = scores[$1, default: 0]
            return left == right ? $0 < $1 : left > right
        }.prefix(limit))
    }

    /// Work with the installed Latin language model. Callers run this off the UI thread.
    static func hybridOrder(query: String, texts: [String], limit: Int, completingLastWord: Bool = false,
                            excerpts: ((Int) -> [String])? = nil) throws -> [Int] {
        guard !texts.isEmpty, !query.isEmpty else { return [] }
        let lexical = try lexicalOrder(query: query, texts: texts, completingLastWord: completingLastWord)
        guard let model = installedEmbedding() else { return Array(lexical.prefix(limit)) }
        defer { model.unload() }
        guard let queryVector = vector(for: query, using: model) else { return Array(lexical.prefix(limit)) }
        let shortlist = fusedOrder([Array(lexical.prefix(28)), Array(texts.indices.prefix(64))], limit: 64)
        var semantic: [(index: Int, score: Float)] = []
        for index in shortlist {
            try Task.checkCancellation()
            let samples = excerpts?(index) ?? [String(texts[index].prefix(2_000))]
            var best: Float?
            for sample in samples {
                try Task.checkCancellation()
                guard let candidate = vector(for: sample, using: model),
                      let score = similarity(queryVector, candidate), score >= 0.76 else { continue }
                best = max(best ?? score, score)
            }
            if let best { semantic.append((index, best)) }
        }
        let byMeaning = semantic.sorted { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }.map(\.index)
        let depth = max(16, limit)
        return fusedOrder([Array(lexical.prefix(depth)), Array(byMeaning.prefix(depth))], limit: limit)
    }

    static func installedEmbedding() -> NLContextualEmbedding? {
        guard let model = NLContextualEmbedding(language: .danish), model.hasAvailableAssets else { return nil }
        do { try model.load() } catch { return nil }
        return model
    }

    /// VecturaKit uses normalized vectors so relevance is a dot product.
    static func vector(for text: String, using model: NLContextualEmbedding) -> [Float]? {
        guard let result = try? model.embeddingResult(for: text, language: nil) else { return nil }
        var sum = Array(repeating: 0.0, count: model.dimension)
        result.enumerateTokenVectors(in: result.string.startIndex..<result.string.endIndex) { vector, _ in
            guard vector.count == sum.count, !Task.isCancelled else { return false }
            for index in sum.indices { sum[index] += vector[index] }
            return true
        }
        let norm = sqrt(sum.reduce(0) { $0 + $1 * $1 })
        guard norm.isFinite, norm > 1e-10 else { return nil }
        return sum.map { Float($0 / norm) }
    }

    static func similarity(_ left: [Float], _ right: [Float]) -> Float? {
        guard left.count == right.count, !left.isEmpty else { return nil }
        let dot = zip(left, right).reduce(Float.zero) { $0 + $1.0 * $1.1 }
        return dot.isFinite ? dot : nil
    }
}
