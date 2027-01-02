import Foundation

/// Currency arithmetic in `Decimal`, rounded to cents. Saved records keep their `Double` fields
/// (CloudKit schema), so amounts pass through `from(_:)` on the way in and `double(_:)` on the
/// way out. Rounding is half away from zero, applied once per transaction — totals are sums of
/// already-rounded amounts, so a list always adds up to the total shown above it.
enum Money {
    static func from(_ value: Double) -> Decimal {
        guard value.isFinite, abs(value) < 1e12 else { return 0 }
        return Decimal(Int((value * 100).rounded(.toNearestOrAwayFromZero))) / 100
    }

    static func round(_ value: Decimal) -> Decimal {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, 2, .plain)
        return result
    }

    static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }

    /// "1,234.5" / "$12" / "12,50" (comma-decimal locales) → amount. nil when it isn't a number.
    static func parse(_ text: String, decimalSeparator: String = Locale.current.decimalSeparator ?? ".") -> Decimal? {
        var cleaned = text.filter { $0.isNumber || $0 == "." || $0 == "," || $0 == "-" }
        let grouping = decimalSeparator == "," ? "." : ","
        cleaned = cleaned.replacingOccurrences(of: grouping, with: "")
        cleaned = cleaned.replacingOccurrences(of: decimalSeparator, with: ".")
        guard cleaned.contains(where: \.isNumber),
              cleaned.filter({ $0 == "." }).count <= 1,
              let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return round(value)
    }

    /// Text for an amount field ("" for zero, no grouping or symbol, so it can be edited).
    static func fieldText(_ value: Decimal, decimalSeparator: String = Locale.current.decimalSeparator ?? ".") -> String {
        guard value != 0 else { return "" }
        let rounded = round(value)
        var text = NSDecimalNumber(decimal: rounded).stringValue
        if let dot = text.firstIndex(of: ".") {
            if text.distance(from: dot, to: text.endIndex) == 2 { text += "0" }
        }
        return text.replacingOccurrences(of: ".", with: decimalSeparator)
    }
}

extension Sequence {
    func sum(_ value: (Element) -> Decimal) -> Decimal {
        reduce(Decimal(0)) { $0 + value($1) }
    }
}
