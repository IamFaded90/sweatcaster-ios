import Foundation

/// A correct numerical evaluation proves only the proposed expression. Keep
/// source binding and presentation checks independent of the calculator.
enum AgentArithmeticEvidence {
    /// Reconcile a complete, single-currency ledger independently of the
    /// proposed expression. Only accept explicitly classified positive entries.
    /// Unrecognised categories, split documents and mixed units need ordinary
    /// review. Never turn arbitrary source text into a calculation or a tool.
    struct Balance {
        let income: [Int]
        let expenses: [Int]
        var net: Int { income.reduce(0,+) - expenses.reduce(0,+) }
        var hint: String {
            "Regn netto. Indtægter: " + income.map(String.init).joined(separator: ", ") +
            ". Udgifter: " + expenses.map(String.init).joined(separator: ", ") +
            ". Læg indtægterne sammen og træk hver udgift fra én gang. Kontrollér med calculator."
        }

        private func amounts(_ expression: String) -> [Int]? {
            let raw = (try? JSONDecoder().decode([String:String].self, from:Data(expression.utf8)))?["expression"] ?? expression
            guard raw.range(of: #"^[0-9+()\s-]+$"#, options:.regularExpression) != nil else { return nil }
            return raw.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.sorted()
        }

        /// Intermediate subtotals are permitted. A complete expression has
        /// to agree with the roles of the amounts as well as their magnitude.
        func rejects(_ expression: String) -> Bool {
            guard let result = AgentCalculator.calculate(expression),
                  amounts(expression) == (income + expenses).sorted() else { return false }
            return result != Double(net)
        }

        func verified(in task: AgentRecord) -> Bool {
            task.currentReceipts.contains { receipt in
                guard receipt.tool == "calculator", receipt.verified, !receipt.changesData,
                      !task.deletedResults.contains(receipt.id),
                      let call = task.calls.first(where: { $0.id == receipt.id && $0.tool == receipt.tool }),
                      amounts(call.input) == (income + expenses).sorted() else { return false }
                return AgentCalculator.calculate(call.input) == Double(net) && Double(receipt.output) == Double(net)
            }
        }

        func supports(_ text: String) -> Bool {
            let plain = text.replacingOccurrences(of: "−", with: "-")
                .replacingOccurrences(of: #"(?<=\d)\.(?=\d{3}\b)"#, with: "", options: .regularExpression)
            let expected = #"(?<![\d.,-])"# + String(net) + #"(?!\d|[.,]\d*[1-9])"#
            guard plain.range(of: expected, options: .regularExpression) != nil else { return false }
            let claim = #"(?i)\b(?:overskud(?:det)?|netto(?:resultat(?:et)?)?|profit(?:ten)?|balance(?:n)?)\b\s*(?:er|på)?\s*[:=]?\s*(?:DKK\s*)?(-?\d+)\b(?!\s*[-+*/])"#
            guard let regex = try? NSRegularExpression(pattern: claim) else { return false }
            return regex.matches(in: plain, range: NSRange(plain.startIndex..., in:plain)).allSatisfy {
                guard let range = Range($0.range(at:1),in:plain) else { return false }
                return Int(plain[range]) == net
            }
        }
    }

    static func balance(in task: AgentRecord) -> Balance? {
        guard task.hasSharedFile == true, task.filePassageIndex?.count == 1, task.context.count <= 2_000,
              task.clarifications.isEmpty, (task.revision ?? 0) == 0, task.photoInput == nil,
              !AgentTaskShape.quotedWriting(task.userRequest),
              task.goal.range(of: #"(?i)\b(?:overskud(?:det)?|netto(?:resultat(?:et)?)?|profit(?:ten)?|surplus)\b"#,options:.regularExpression) != nil,
              task.goal.range(of: #"(?i)\b(?:procent|margin|ratio|skat|moms|andel|fordel|månedlig|årlig|ikke\s+(?:regn|beregn)\w*)\b|[\d%]"#,options:.regularExpression) == nil,
              task.currentReceipts.contains(where: {
                  $0.tool == "source_read" && $0.verified && !$0.changesData && !task.deletedResults.contains($0.id)
              }), let source = task.readSharedFiles.first?.text else { return nil }
        let row = #"(?i)\s*([\p{L} -]{1,36}?)\s*:?\s+([0-9]{1,9})\s*(?:kr\.?|dkk)\b[\s;.,]*"#
        guard let regex = try? NSRegularExpression(pattern:row) else { return nil }
        var income = [Int](), expenses = [Int](), offset = 0
        for item in regex.matches(in:source,range:NSRange(source.startIndex...,in:source)) {
            guard item.range.location == offset, let name = Range(item.range(at:1),in:source),
                  let amount = Range(item.range(at:2),in:source), let value = Int(source[amount]), value > 0 else { return nil }
            let label = source[name].lowercased()
            switch label {
            case "indtægt", "indtægter", "indbetaling", "indkomst", "omsætning", "salg", "billetsalg", "revenue", "income":
                income.append(value)
            case "udgift", "udgifter", "omkostning", "omkostninger", "leje", "husleje", "løn", "gebyr", "gebyrer",
                 "varer", "materialer", "transport", "porto", "fragt", "tryk", "trykning", "drift", "forsikring", "rent", "cost", "expenses":
                expenses.append(value)
            default: return nil
            }
            offset = NSMaxRange(item.range)
        }
        guard offset == source.utf16.count, income.count == 1, !expenses.isEmpty,
              expenses.count <= 10 else { return nil }
        return .init(income:income,expenses:expenses)
    }

    /// A planned calculation is not evidence that the number in a deliverable
    /// was checked. The operands may have arrived in a file after planning.
    // A user-requested calculation on a read file still needs a receipt
    // when the generated plan omitted it. Never treat a file as an instruction.
    static func fileCalculationPending(_ task: AgentRecord) -> Bool {
        guard task.clarifications.isEmpty, task.editKind == nil,
              task.readOnlyTurn != true, task.contextOnlyTurn != true,
              !AgentTaskShape.quotedWriting(task.userRequest),
              task.userRequest.range(of: #"(?i)\b(?:beregn|regn ud|udregn|omregn|calculate|compute)\b"#, options: .regularExpression) != nil,
              task.userRequest.range(of: #"(?i)\b(?:(?:beregn|regn|udregn|omregn)\s+ikke|(?:uden at|ikke|do not|don't)\s+(?:beregne?|regne?|udregne?|omregne?|calculate|compute))\b"#, options: .regularExpression) == nil
        else { return false }
        let current = task.currentReceipts.filter { $0.verified && !task.deletedResults.contains($0.id) }
        guard let last = current.lastIndex(where: { ["workspace_read", "source_read"].contains($0.tool) }),
              current[last].output.rangeOfCharacter(from: .decimalDigits) != nil else { return false }
        return !hasProof(current.dropFirst(last + 1), in: task)
    }

    static func needsPlannedCalculation(_ task: AgentRecord, draft: String) -> Bool {
        guard let plan = task.workPlan, plan.displayOnly != true,
              let calculate = plan.tools.firstIndex(of: "calculator"),
              let save = plan.tools.firstIndex(of: "document_create"), calculate < save,
              draft.rangeOfCharacter(from: .decimalDigits) != nil,
              !AgentTaskShape.quotedWriting(task.userRequest),
              task.userRequest.range(of: #"(?i)\b(?:beregn|regn|udregn|omregn|calculate|compute)\b"#, options: .regularExpression) != nil,
              task.userRequest.range(of: #"(?i)\b(?:(?:beregn|regn|udregn|omregn)\s+ikke|(?:uden at|ikke|do not|don't)\s+(?:beregne?|regne?|udregne?|omregne?|calculate|compute))\b"#, options: .regularExpression) == nil
        else { return false }
        let current = task.currentReceipts.filter { $0.verified && !task.deletedResults.contains($0.id) }
        let source = current.lastIndex { ["source_read", "workspace_read"].contains($0.tool) && $0.output.rangeOfCharacter(from: .decimalDigits) != nil }
        guard source != nil || AgentIntent.calculation(task.userRequest) else { return false }
        let first = source.map { $0 + 1 } ?? 0
        return !hasProof(current.dropFirst(first), in: task)
    }

    private static func hasProof(_ receipts: ArraySlice<AgentReceipt>, in task: AgentRecord) -> Bool {
        receipts.contains { receipt in
            guard receipt.tool == "calculator", !receipt.changesData,
                  let call = task.calls.last(where: { $0.tool == receipt.tool && $0.id == receipt.id }),
                  let value = AgentCalculator.calculate(call.input), value.isFinite else { return false }
            return Double(receipt.output.trimmingCharacters(in: .whitespacesAndNewlines)) == value
        }
    }

    private static func direct(_ task: AgentRecord) -> Bool {
        guard task.clarifications.isEmpty, task.hasSharedFile != true, task.photoInput == nil,
              task.isSharedExcerpt != true, task.readOnlyTurn != true, task.contextOnlyTurn != true,
              task.goal.utf8.count <= 2_000, AgentIntent.calculation(task.goal) else { return false }
        return task.currentReceipts.allSatisfy { ["calculator", "tool_help"].contains($0.tool) }
    }

    /// The request explicitly binds a count to one per-unit quantity. If the
    /// model spreads that count to other quantities, ask it to check the scope
    /// before executing. Never manufacture an expression or assume a quantity.
    static func scopeIssue(_ expression: String, task: AgentRecord) -> String? {
        guard direct(task), expression.contains("*"), AgentCalculator.calculate(expression) != nil,
              !task.currentReceipts.contains(where: { $0.tool == "calculator" }),
              let numbers = try? NSRegularExpression(pattern: #"\d+(?:[.,]\d+)?"#),
              let perItem = try? NSRegularExpression(pattern: #"(?i)\b(?:hver|hvert|hver især|à|á|each|per|pr)\b"#)
        else { return nil }
        let request = task.goal
        let range = NSRange(request.startIndex..., in: request)
        let markers = perItem.matches(in: request, range: range)
        let values = numbers.matches(in: request, range: range)
        guard markers.count == 1, let marker = markers.first, values.count >= 3,
              let count = values.last(where: { NSMaxRange($0.range) <= marker.range.location }),
              let unit = values.first(where: { $0.range.location >= NSMaxRange(marker.range) }),
              unit.range.location - NSMaxRange(marker.range) <= 2,
              count.range.location < unit.range.location, unit.range.location < (values.last?.range.location ?? 0),
              let countRange = Range(count.range, in: request), let unitRange = Range(unit.range, in: request),
              let multiplier = Double(request[countRange].replacingOccurrences(of: ",", with: ".")), multiplier > 1 else { return nil }
        func occurrences(in text: String) -> Int {
            numbers.matches(in: text, range: NSRange(text.startIndex..., in: text)).filter { match in
                guard let range = Range(match.range, in: text) else { return false }
                return Double(text[range].replacingOccurrences(of: ",", with: ".")) == multiplier
            }.count
        }
        let value = request[countRange]
        let factor = NSRegularExpression.escapedPattern(for: String(value))
        let grouped = #"(?<![\d.,])"# + factor + #"\s*\*\s*\([^()]*[+-][^()]*\)|\([^()]*[+-][^()]*\)\s*\*\s*"# + factor + #"(?![\d.,])"#
        guard occurrences(in: request) == 1,
              occurrences(in: expression) > 1 || expression.range(of: grouped, options: .regularExpression) != nil else { return nil }
        return "Du bruger antallet \(value) på flere størrelser. Kontrollér hvad der gælder pr. enhed (\(request[unitRange])) og hvad der lægges til eller trækkes fra én gang. Vælg et nyt udtryk, eller spørg hvis fordelingen er uklar."
    }

    struct Calculation {
        let id: UUID
        let expression: String
        let total: Int64

        func contradicts(_ candidate: String) -> Bool {
            // Compare a sole plain integer or an unambiguous total. Keep a
            // multi-line derivation, a range, rounding or conversion for review.
            var plain = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            // A short prose sentence with one exact price has the same
            // contract as a bare total. Ignore estimates, ranges and conversions.
            if plain.range(of: #"(?i)^(?!.*\b(?:ca|cirka|omkring|anslået|knap|mindst|maks|op til|afrundet|mellem|approximately|about)\b)[\p{L} ,’'-]{1,110}\b(?:er|bliver|udgør|koster|is|costs)\s+-?\d+(?:\.\d{3})*(?:,00)?\s+(?:kr|dkk|kroner)[.!]?$"#,options:.regularExpression) != nil,
               let at = plain.firstIndex(where: \.isNumber) {
                let sign = plain[..<at].last == "-" ? "-" : ""
                plain = sign + plain[at...].replacingOccurrences(of: #"(?<=\d)\.(?=\d)|,00(?=\s)"#, with:"", options:.regularExpression)
            }
            if let label = plain.range(of: #"(?i)^(?:i alt|samlet pris|total(?:en)?|resultat(?:et)?|sum(?:men)?)\b(?:\h+er\b)?\h*[:=]?\h*"#, options: .regularExpression) {
                plain = String(plain[label.upperBound...])
                if plain.range(of: #"(?i)^-?\d{1,3}(?:\.\d{3})+(?:,00)?\h+(?:kr|dkk)[.!]?$"#, options: .regularExpression) != nil {
                    plain = plain.replacingOccurrences(of: #"(?<=\d)\.(?=\d)"#, with:"", options:.regularExpression)
                        .replacingOccurrences(of:",00", with:"")
                }
            }
            guard let match = plain.range(of: #"^-?\d+"#, options: .regularExpression),
                  let value = Int64(plain[match]) else { return false }
            let suffix = plain[match.upperBound...]
            guard suffix.isEmpty || suffix.range(of: #"^(?:\s+[\p{L}]+)?[.!]?$"#, options: .regularExpression) != nil else { return false }
            return value != total
        }
    }

    /// Catch a single decimal answer that cannot be reproduced from the
    /// calculator. A verified intermediate step does not verify a new total.
    /// Leave ranges, conversions and ambiguous grouping to the reviewer.
    static func conflictsWithDecimal(_ candidate: String, task: AgentRecord) -> Bool {
        guard candidate.utf8.count <= 400, direct(task),
              candidate.range(of:#"(?i)\b(?:ca|cirka|omkring|anslået|omregnet|approximately|about)\b"#,options:.regularExpression) == nil,
              let pattern = try? NSRegularExpression(pattern: #"^[\p{L} \t]*(-?\d{1,12})([.,])(\d{1,6})(?:[ \t]+[\p{L} ]+)?[.!]?$"#),
              let hit = pattern.firstMatch(in:candidate, range:NSRange(candidate.startIndex...,in:candidate)),
              let whole = Range(hit.range(at:1),in:candidate),
              let separator = Range(hit.range(at:2),in:candidate),
              let fraction = Range(hit.range(at:3),in:candidate),
              !(candidate[separator] == "." && candidate[fraction].count == 3),
              let offered = Double(String(candidate[whole]) + "." + String(candidate[fraction])) else { return false }
        let proof = task.currentReceipts.filter { $0.tool == "calculator" && $0.verified && !$0.changesData && !task.deletedResults.contains($0.id) }
        guard proof.count == 1, let receipt = proof.first,
              let call = task.calls.first(where: { $0.id == receipt.id && $0.tool == receipt.tool }),
              let checked = AgentCalculator.calculate(call.input), checked.isFinite,
              Double(receipt.output) == checked else { return false }
        let tolerance = 0.5 * pow(10.0, -Double(candidate[fraction].count))
        return abs(checked - offered) > tolerance + 1e-10
    }

    // The expression and the unit printed in a reply are separate claims.
    // Audit only unambiguous single-result answers. A quoted erroneous
    // equation in an attachment, a conversion table or an estimate is valid.
    static func presentationIssue(_ candidate: String, task: AgentRecord) -> String? {
        guard direct(task), candidate.utf8.count <= 800,
              task.currentReceipts.contains(where: {
                  $0.tool == "calculator" && $0.verified && !$0.changesData && !task.deletedResults.contains($0.id)
              }) else { return nil }
        let line = candidate.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of:"×",with:"*").replacingOccurrences(of:"÷",with:"/")
            .replacingOccurrences(of:"−",with:"-")
        let units = #"kg|kilogram|g|gram|mg|cm|m|meter|km|kilometer|ml|liter|l|kr|kroner|dkk|euro|eur|usd|minutter|min|timer|sekunder|m²|cm²|km²|m³|%"#
        let pattern = #"^(?:(?:svar|i alt|resultatet er)[: ]+)?(?:([0-9+*/()., \-]{3,110})=\s*)?(-?[0-9]{1,12}(?:[.,][0-9]{1,6})?)\s*("# + units + #")?[.!]?$"#
        guard let regex = try? NSRegularExpression(pattern:pattern),
              let match = regex.firstMatch(in:line,range:NSRange(line.startIndex...,in:line)),
              let numeric = Range(match.range(at:2),in:line) else { return nil }
        func unit(_ key: String) -> String {
            ["kilogram":"kg","gram":"g","meter":"m","kilometer":"km","liter":"l",
             "kr":"dkk","kroner":"dkk","euro":"eur","minutter":"min"][key] ?? key
        }
        if let requested = task.goal.lowercased().range(of: #"(?<=\bi )(?:"# + units + #")(?=[.?! ]*$)"#,options:.regularExpression),
           let shown = Range(match.range(at:3),in:line),
           unit(String(task.goal.lowercased()[requested])) != unit(String(line[shown])) {
            return "Svar i den ønskede enhed. Kontrollér omregningen, før du ændrer enheden."
        }
        guard let lhs = Range(match.range(at:1),in:line) else { return nil }
        let expression = String(line[lhs]), number = String(line[numeric])
        guard expression.contains(where: { "+-*/".contains($0) }),
              line.range(of:#"\d\.\d{3}(?!\d)"#,options:.regularExpression) == nil,
              let value = AgentCalculator.calculate(expression),
              let offered = AgentCalculator.calculate(number) else { return nil }
        let digits = number.split(whereSeparator:{ $0 == "." || $0 == "," })
        let tolerance = digits.count == 2 ? 0.5 * pow(10.0,-Double(digits[1].count)) : 0
        if abs(value-offered) > tolerance + 1e-9 {
            return "Lighedstegnet forbinder to forskellige værdier. Kontrollér udtryk og resultat med calculator."
        }
        return nil
    }

    /// Attribute only the arithmetic to the tool. A checked expression is not
    /// proof that the model picked the right line items or interpreted units.
    static func partial(_ task: AgentRecord) -> String? {
        guard let receipt = task.confirmedWork.last(where:{ $0.tool == "calculator" && !$0.changesData }),
              let call = task.calls.last(where:{ $0.id == receipt.id && $0.tool == receipt.tool }),
              call.input.range(of: #"^[0-9+*/.,() \-]{1,120}$"#,options:.regularExpression) != nil,
              let actual = AgentCalculator.calculate(call.input), let claimed = Double(receipt.output),
              actual == claimed, actual.isFinite else { return nil }
        return "Kontrolleret delberegning: " + call.input + " = " + receipt.output +
            ". Jeg kunne ikke verificere hele konklusionen. Se de anvendte kilder og trin."
    }

    static func calculation(in task: AgentRecord) -> Calculation? {
        guard direct(task) else { return nil }
        let calculations = task.currentReceipts.filter { $0.tool == "calculator" }
        guard calculations.count == 1, let receipt = calculations.first,
              receipt.verified, !receipt.changesData, !task.deletedResults.contains(receipt.id),
              let call = task.calls.first(where: { $0.id == receipt.id && $0.tool == receipt.tool }),
              let value = AgentCalculator.calculate(call.input), let total = Int64(exactly: value),
              Double(receipt.output) == value else { return nil }
        return .init(id: receipt.id, expression: call.input, total: total)
    }
}
