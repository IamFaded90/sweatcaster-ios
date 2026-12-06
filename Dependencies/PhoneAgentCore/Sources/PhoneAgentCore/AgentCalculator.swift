import Foundation

/// Same bounded arithmetic parser on iPhone and in local agent evaluations.
public enum AgentCalculator {
    public static func calculate(_ raw: String) -> Double? {
        if let fields = try? JSONDecoder().decode([String:String].self, from: Data(raw.utf8)), fields.count == 1, let expression = fields["expression"], expression != raw {
            return calculate(expression)
        }
        let normalized = raw.replacingOccurrences(of: ",", with: ".")
        guard (1...120).contains(normalized.utf8.count) else { return nil }
        var parser = Expression(chars: Array(normalized.filter { !$0.isWhitespace }))
        guard let result = parser.expression(), parser.index == parser.chars.count, result.isFinite else { return nil }
        return result
    }

    private struct Expression {
        let chars: [Character]
        var index = 0
        var next: Character? { index < chars.count ? chars[index] : nil }

        mutating func expression() -> Double? {
            guard var result = term() else { return nil }
            while let op = next, op == "+" || op == "-" {
                index += 1
                guard let value = term() else { return nil }
                result = op == "+" ? result + value : result - value
            }
            return result
        }

        mutating func term() -> Double? {
            guard var result = factor() else { return nil }
            while let op = next, op == "*" || op == "/" {
                index += 1
                guard let value = factor(), op != "/" || value != 0 else { return nil }
                result = op == "*" ? result * value : result / value
            }
            return result
        }

        mutating func factor() -> Double? {
            let sign = next == "-" ? -1.0 : 1.0
            if sign < 0 { index += 1 }
            let value: Double
            if next == "(" {
                index += 1
                guard let contained = expression(), next == ")" else { return nil }
                index += 1
                value = contained
            } else {
                let start = index
                while let char = next, char.isASCII && (char.isNumber || char == ".") { index += 1 }
                guard start < index, let number = Double(String(chars[start..<index])) else { return nil }
                value = number
            }
            if next == "%" { index += 1; return sign * value / 100 }
            return sign * value
        }
    }
}
