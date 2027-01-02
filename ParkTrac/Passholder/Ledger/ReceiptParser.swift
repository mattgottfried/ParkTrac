import Foundation

/// Amounts read off a receipt, to fill in the purchase form. Always shown for checking before
/// anything is saved. Pure: takes the lines Vision read and returns what it's sure of.
struct ReceiptFigures: Equatable {
    var total: Decimal?
    var tax: Decimal?
    var tip: Decimal?
    /// The pass discount, as a positive amount
    var discount: Decimal?

    var isEmpty: Bool { total == nil && tax == nil && tip == nil && discount == nil }
}

enum ReceiptParser {
    /// Each line is one row of the receipt, left to right ("TAX 1.63").
    static func parse(_ lines: [String]) -> ReceiptFigures {
        var figures = ReceiptFigures()
        for (index, line) in lines.enumerated() {
            let text = " " + line.lowercased() + " "
            // The amount is on the same row, or alone on the next one
            guard let amount = lastAmount(line) ?? (index + 1 < lines.count && isOnlyAmount(lines[index + 1]) ? lastAmount(lines[index + 1]) : nil)
            else { continue }
            if has(text, ["discount", "passholder", "annual pass", "ap disc", "pass member", "passmember"]) {
                // Several discounted items are listed one by one
                figures.discount = (figures.discount ?? 0) + abs(amount)
            } else if has(text, ["subtotal", "sub total", "sub-total"]) {
                continue
            } else if has(text, ["tip ", "gratuity"]), !has(text, ["suggested", "%"]) {
                figures.tip = abs(amount)
            } else if has(text, [" tax", "sales tax"]), !has(text, ["total"]) {
                figures.tax = (figures.tax ?? 0) + abs(amount)
            } else if has(text, ["grand total", "amount due", "amount paid", "balance due", " total"]) {
                // The largest of them is the bottom line
                figures.total = max(figures.total ?? 0, abs(amount))
            }
        }
        return figures
    }

    private static func has(_ text: String, _ words: [String]) -> Bool { words.contains(where: text.contains) }

    /// The last thing that looks like money: 12.50, $1,204.00, 4.41-
    static func lastAmount(_ line: String) -> Decimal? {
        guard let match = line.matches(of: #/-?\$?\s?(\d{1,3}(?:,\d{3})+|\d+)\.(\d{2})(?!\d)/#).last else { return nil }
        return Decimal(string: match.1.replacing(",", with: "") + "." + match.2, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func isOnlyAmount(_ line: String) -> Bool {
        line.trimmingCharacters(in: CharacterSet(charactersIn: " -$0123456789.,()")).isEmpty && lastAmount(line) != nil
    }
}
