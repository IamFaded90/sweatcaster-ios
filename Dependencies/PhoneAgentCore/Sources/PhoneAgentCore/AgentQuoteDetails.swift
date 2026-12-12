import Foundation

/// A verified invoice fragment, not a general invoice parser. Every nonblank
/// row must be accounted for. Exchange rates refer to one unit in THIS file.
struct AgentQuoteDetails {
    let net: Decimal
    let delivery: Decimal?
    let trace: String
    let discountApplied: Bool

    static func parse(_ body: String, suppliedRate: String? = nil) -> Self? {
        let evidence = body + (suppliedRate.map { "\n" + $0 } ?? "")
        let lines = evidence.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard (2...40).contains(lines.count) else { return nil }
        var currency: String?
        var exchange: (code: String, rate: Decimal)?
        var goods: [Decimal] = []
        var fees: [Decimal] = []
        var discount: Decimal?
        var percent: Decimal?
        var shipping: Decimal?
        var hasShipping = false
        var control: Decimal?
        var seen = Set<String>()

        func amount(_ value: String) -> Decimal? {
            guard let match = value.firstMatch(of: #/^([0-9]{1,3}(?:[. ][0-9]{3})+|[0-9]{1,10})(,[0-9]{1,2})?\s*(dkk|kr\.?|kroner|eur|usd|gbp)$/#) else { return nil }
            let unit = String(match.3)
            let code = unit.hasPrefix("kr") ? "dkk" : unit
            guard currency == nil || currency == code else { return nil }
            currency = code
            let digits = match.1.filter(\.isNumber)
            guard digits.count <= 10 else { return nil }
            return number(digits + (match.2.map(String.init) ?? ""))
        }
        for line in lines {
            let pair = line.lowercased().split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, seen.insert(pair[0]).inserted else { return nil }
            let key = pair[0], value = pair[1]
            switch key {
            case "valutakurs", "kurs":
                guard exchange == nil, let rate = value.firstMatch(of: #/^([0-9]{1,5}(?:,[0-9]{1,6})?)\s*dkk\s*(?:pr\.?|\/)\s*(eur|usd|gbp)$/#),
                      let factor = number(String(rate.1)), factor > 0 else { return nil }
                exchange = (String(rate.2), factor)
            case "fragt", "levering", "porto":
                guard !hasShipping else { return nil }
                hasShipping = true
                if ["ukendt", "mangler", "ikke oplyst", "oplyses senere"].contains(value) { continue }
                if ["fri", "gratis"].contains(value) { shipping = 0; continue }
                guard let price = amount(value) else { return nil }
                shipping = price
            case "varerabat", "rabat", "rabat på varer":
                guard discount == nil, percent == nil else { return nil }
                if let p = value.firstMatch(of: #/^([0-9]{1,3}(?:,[0-9]{1,2})?)\s*%$/#) {
                    // A plain percentage alongside delivery or fees is ambiguous.
                    guard key != "rabat", let n = number(String(p.1)), n <= 100 else { return nil }
                    percent = n
                } else {
                    guard let n = amount(value) else { return nil }
                    discount = n
                }
            case "i alt", "total", "totalpris":
                guard control == nil, let n = amount(value) else { return nil }
                control = n
            default:
                guard let n = amount(value) else { return nil }
                if key.wholeMatch(of: #/(?:vare|varepris|varelinje|post|linje|pris)(?: [0-9]{1,3})?/#) != nil {
                    goods.append(n)
                } else if key.wholeMatch(of: #/(?:gebyr|miljøgebyr|servicegebyr|betalingsgebyr|ekspeditionsgebyr)(?: [0-9]{1,3})?/#) != nil {
                    fees.append(n)
                } else { return nil }
            }
        }
        guard let currency, !goods.isEmpty,
              (currency == "dkk" ? exchange == nil : exchange?.code == currency) else { return nil }
        if goods.count > 1 {
            // Do not count a subtotal alongside its constituent rows.
            let labels = seen.filter { $0.wholeMatch(of: #/(?:vare|varepris|varelinje|post|linje|pris) [0-9]{1,3}/#) != nil }
            guard labels.count == goods.count, Set(labels.compactMap { Int($0.split(separator: " ").last!) }).count == goods.count else { return nil }
        }
        let gross = goods.reduce(0, +)
        let rebate = percent.map { cents(gross * $0 / 100) } ?? discount ?? 0
        guard rebate <= gross else { return nil }
        let beforeDelivery = gross - rebate + fees.reduce(0, +)
        if let control {
            guard let shipping, beforeDelivery + shipping == control else { return nil }
        }
        let factor = exchange?.rate ?? 1
        let net = cents(beforeDelivery * factor)
        // Convert once on the final sum, then allocate any rounding øre to freight.
        let delivery = shipping.map { cents((beforeDelivery + $0) * factor) - net }
        var detail = "Varer " + goods.map(display).joined(separator: " + ")
        if percent != nil || discount != nil {
            detail += " − " + display(rebate) + " rabat"
            if let percent { detail += " (" + display(percent) + " % af varerne)" }
        }
        if !fees.isEmpty { detail += " + " + fees.map(display).joined(separator: " + ") + " i gebyrer" }
        detail += " = " + display(beforeDelivery) + " " + currency.uppercased()
        if let exchange {
            if let shipping { detail += " · fragt i bilag " + display(shipping) + " " + currency.uppercased() }
            detail += (suppliedRate == nil ? " · bilagets kurs " : " · din oplyste kurs ") + display(exchange.rate) + " DKK pr. " + currency.uppercased() + " (afrundet på totalen)"
        }
        return Self(net: net, delivery: delivery, trace: detail, discountApplied: discount != nil || percent != nil)
    }

    private static func cents(_ n: Decimal) -> Decimal {
        var input = n, result = Decimal()
        NSDecimalRound(&result, &input, 2, .plain)
        return result
    }

    private static func number(_ value: String) -> Decimal? {
        Decimal(string: value.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func display(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue.replacingOccurrences(of: ".", with: ",")
    }
}
