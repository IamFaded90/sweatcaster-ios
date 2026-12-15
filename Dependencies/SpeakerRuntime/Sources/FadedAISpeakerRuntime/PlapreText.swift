import Foundation

/// Byte-level BPE for the pinned syvai/plapre-pico tokenizer (NFC, no prefix space).
/// Keep UTF-8 bytes as IDs until the merges to avoid grapheme folding in Swift.
struct PlapreText {
    private struct Pair: Hashable { let a: Int; let b: Int }
    private struct File: Decodable {
        struct Model: Decodable { let vocab: [String: Int]; let merges: [[String]] }
        let model: Model
    }
    private let bytes: [UInt8: Int]
    private let rules: [Pair: (rank: Int, id: Int)]
    private let pattern: NSRegularExpression
    init(_ data: Data) throws {
        let model = try JSONDecoder().decode(File.self, from: data).model
        var bytes = [UInt8: Int]()
        var extra = 256
        for b in 0...255 {
            let plain = (33...126).contains(b) || (161...172).contains(b) || (174...255).contains(b)
            // The vocabulary intentionally omits bytes outside the training alphabet.
            if let scalar = UnicodeScalar(plain ? b : extra), let id = model.vocab[String(scalar)] {
                bytes[UInt8(b)] = id
            }
            if !plain { extra += 1 }
        }
        self.bytes = bytes
        var rules = [Pair: (Int, Int)]()
        for (rank, merge) in model.merges.enumerated() {
            guard merge.count == 2, let a = model.vocab[merge[0]], let b = model.vocab[merge[1]],
                  let id = model.vocab[merge.joined()] else { throw CocoaError(.fileReadCorruptFile) }
            rules[Pair(a: a, b: b)] = (rank, id)
        }
        self.rules = rules
        pattern = try NSRegularExpression(pattern: #"'s|'t|'re|'ve|'m|'ll|'d| ?\p{L}+| ?\p{N}+| ?[^\s\p{L}\p{N}]+|\s+(?!\S)|\s+"#)
    }
    func encode(_ text: String) throws -> [Int] {
        let input = text.precomposedStringWithCanonicalMapping
        var result = [0, 8000]
        for found in pattern.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            guard let range = Range(found.range, in: input) else { throw CocoaError(.fileReadCorruptFile) }
            var tokens = input[range].utf8.compactMap { bytes[$0] }
            while tokens.count > 1 {
                var best: (pair: Pair, rank: Int, id: Int)?
                for i in 1..<tokens.count {
                    let pair = Pair(a: tokens[i-1], b: tokens[i])
                    if let rule = rules[pair], rule.rank < (best?.rank ?? Int.max) {
                        best = (pair, rule.rank, rule.id)
                    }
                }
                guard let best else { break }
                var merged: [Int] = []
                var i = 0
                while i < tokens.count {
                    if i + 1 < tokens.count && tokens[i] == best.pair.a && tokens[i+1] == best.pair.b {
                        merged.append(best.id); i += 2
                    } else { merged.append(tokens[i]); i += 1 }
                }
                tokens = merged
            }
            result += tokens
        }
        guard result.count > 2, result.count < 380 else { throw CocoaError(.fileReadCorruptFile) }
        return result + [8001]
    }
}
