import Foundation

/// Smart Formatting: a suggestion for the text right before the cursor.
/// `delete` characters are removed from the end, then `insert` is typed.
struct SmartSuggestion: Equatable {
    enum Kind: Equatable { case math, unit, phone, date }
    let kind: Kind
    let display: String      // what the bar shows
    let delete: Int
    let insert: String
}

enum SmartFormat {
    struct Options: Equatable {
        var math = true, units = true, phone = true, dates = true
        init(math: Bool = true, units: Bool = true, phone: Bool = true, dates: Bool = true) {
            self.math = math; self.units = units; self.phone = phone; self.dates = dates
        }
    }

    static func suggest(_ before: String, options: Options = Options()) -> SmartSuggestion? {
        let tail = String(before.suffix(60))
        if options.math, let s = math(tail) { return s }
        if options.dates, let s = date(tail) { return s }
        if options.phone, let s = phone(tail) { return s }
        if options.units, let s = unit(tail) { return s }
        return nil
    }

    // MARK: Math ("12*3=" -> 36)

    static func math(_ text: String) -> SmartSuggestion? {
        var t = Substring(text)
        var trailingSpace = false
        if t.hasSuffix(" ") { t = t.dropLast(); trailingSpace = true }
        guard t.hasSuffix("=") else { return nil }
        t = t.dropLast()
        // the expression: digits, operators, brackets, spaces going back from "="
        let allowed = Set("0123456789.,+-*/×÷xX()% ^−")
        var start = t.endIndex
        while start > t.startIndex {
            let p = t.index(before: start)
            if !allowed.contains(t[p]) { break }
            start = p
        }
        var expr = String(t[start...]).trimmingCharacters(in: .whitespaces)
        // a leading "x" belongs to a word ("max 3+4=") only if it was glued to letters; keep it simple
        while let f = expr.first, f == "x" || f == "X" { expr.removeFirst() }
        expr = expr.trimmingCharacters(in: .whitespaces)
        guard expr.contains(where: { $0.isNumber }),
              expr.dropFirst().contains(where: { "+-*/×÷xX%^−".contains($0) }) else { return nil }
        guard let v = evaluate(expr), v.isFinite else { return nil }
        let r = format(v)
        let ins = trailingSpace ? r : " " + r
        return SmartSuggestion(kind: .math, display: "= " + r, delete: 0, insert: ins)
    }

    /// Small recursive-descent calculator: + - * / × ÷ x % ^ and brackets. Never throws/crashes.
    static func evaluate(_ s: String) -> Double? {
        var p = Parser(Array(s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "")))
        guard let v = p.expr(), p.i == p.c.count else { return nil }
        return v
    }

    private struct Parser {
        let c: [Character]
        var i = 0
        init(_ c: [Character]) { self.c = c }
        mutating func peek() -> Character? { i < c.count ? c[i] : nil }
        mutating func expr() -> Double? {
            guard var v = term() else { return nil }
            while let ch = peek(), ch == "+" || ch == "-" || ch == "−" {
                i += 1
                guard let r = term() else { return nil }
                v = ch == "+" ? v + r : v - r
            }
            return v
        }
        mutating func term() -> Double? {
            guard var v = power() else { return nil }
            while let ch = peek(), "*/×÷xX".contains(ch) {
                i += 1
                guard let r = power() else { return nil }
                if ch == "/" || ch == "÷" {
                    guard r != 0 else { return nil }
                    v /= r
                } else {
                    v *= r
                }
            }
            return v
        }
        mutating func power() -> Double? {
            guard let b = unary() else { return nil }
            if peek() == "^" {
                i += 1
                guard let e = power() else { return nil }
                return pow(b, e)
            }
            return b
        }
        mutating func unary() -> Double? {
            if let ch = peek(), ch == "-" || ch == "−" { i += 1; return unary().map { -$0 } }
            if peek() == "+" { i += 1; return unary() }
            guard var v = primary() else { return nil }
            if peek() == "%" { i += 1; v /= 100 }
            return v
        }
        mutating func primary() -> Double? {
            if peek() == "(" {
                i += 1
                guard let v = expr(), peek() == ")" else { return nil }
                i += 1
                return v
            }
            let start = i
            while let ch = peek(), ch.isNumber || ch == "." { i += 1 }
            guard i > start else { return nil }
            return Double(String(c[start..<i]))
        }
    }

    static func format(_ v: Double, maxDecimals: Int = 4) -> String {
        if abs(v - v.rounded()) < 1e-9, abs(v) < 1e15 {
            let n = NumberFormatter()
            n.numberStyle = .decimal
            n.locale = Locale(identifier: "en_US")
            n.maximumFractionDigits = 0
            return n.string(from: NSNumber(value: v.rounded())) ?? String(Int(v.rounded()))
        }
        let n = NumberFormatter()
        n.numberStyle = .decimal
        n.locale = Locale(identifier: "en_US")
        n.maximumFractionDigits = maxDecimals
        n.minimumFractionDigits = 0
        return n.string(from: NSNumber(value: v)) ?? String(v)
    }

    // MARK: Units ("5 km" -> "3.11 mi")

    private struct Conv { let names: [String]; let to: String; let f: (Double) -> Double }
    private static let convs: [Conv] = [
        Conv(names: ["km", "kms", "kilometer", "kilometers", "kilometre", "kilometres"], to: "mi", f: { $0 * 0.621371 }),
        Conv(names: ["mi", "mile", "miles"], to: "km", f: { $0 * 1.609344 }),
        Conv(names: ["m", "meter", "meters", "metre", "metres"], to: "ft", f: { $0 * 3.28084 }),
        Conv(names: ["ft", "foot", "feet"], to: "m", f: { $0 * 0.3048 }),
        Conv(names: ["cm", "centimeter", "centimeters"], to: "in", f: { $0 / 2.54 }),
        Conv(names: ["in", "inch", "inches"], to: "cm", f: { $0 * 2.54 }),
        Conv(names: ["kg", "kgs", "kilo", "kilos", "kilogram", "kilograms"], to: "lb", f: { $0 * 2.20462 }),
        Conv(names: ["lb", "lbs", "pound", "pounds"], to: "kg", f: { $0 * 0.453592 }),
        Conv(names: ["g", "gram", "grams"], to: "oz", f: { $0 * 0.035274 }),
        Conv(names: ["oz", "ounce", "ounces"], to: "g", f: { $0 * 28.3495 }),
        Conv(names: ["l", "liter", "liters", "litre", "litres"], to: "gal", f: { $0 * 0.264172 }),
        Conv(names: ["gal", "gallon", "gallons"], to: "L", f: { $0 * 3.78541 }),
        Conv(names: ["ml", "milliliter", "milliliters"], to: "fl oz", f: { $0 * 0.033814 }),
        Conv(names: ["mph"], to: "km/h", f: { $0 * 1.609344 }),
        Conv(names: ["km/h", "kph", "kmh"], to: "mph", f: { $0 * 0.621371 }),
        Conv(names: ["°c", "c", "celsius"], to: "°F", f: { $0 * 9 / 5 + 32 }),
        Conv(names: ["°f", "f", "fahrenheit"], to: "°C", f: { ($0 - 32) * 5 / 9 }),
    ]

    static func unit(_ text: String) -> SmartSuggestion? {
        var t = Substring(text)
        var trailing = ""
        if t.hasSuffix(" ") { t = t.dropLast(); trailing = " " }
        // unit token = trailing letters / ° / "/"
        var u = t.endIndex
        while u > t.startIndex {
            let p = t.index(before: u)
            let ch = t[p]
            if ch.isLetter || ch == "°" || ch == "/" { u = p } else { break }
        }
        let unitText = String(t[u...])
        guard !unitText.isEmpty else { return nil }
        var numEnd = u
        var gap = ""
        if numEnd > t.startIndex, t[t.index(before: numEnd)] == " " { numEnd = t.index(before: numEnd); gap = " " }
        var n = numEnd
        while n > t.startIndex {
            let p = t.index(before: n)
            let ch = t[p]
            if ch.isNumber || ch == "." || ch == "," || (ch == "-" && (p == t.startIndex || t[t.index(before: p)] == " ")) { n = p } else { break }
        }
        let numText = String(t[n..<numEnd])
        guard !numText.isEmpty, numText.contains(where: { $0.isNumber }) else { return nil }
        // the number must start a token ("A4 m" no)
        if n > t.startIndex, t[t.index(before: n)].isLetter { return nil }
        // single-letter units only right after the number ("30c", "30 °C"), not "5 c" in a sentence
        let lu = unitText.lowercased()
        // ("5 in the box", "plan c") are words, so one-letter units and "in" must touch the number: "30c", "5in"
        if ["c", "f", "m", "g", "l", "in"].contains(lu) && !gap.isEmpty { return nil }
        guard let conv = convs.first(where: { $0.names.contains(lu) }),
              let v = Double(numText.replacingOccurrences(of: ",", with: "")) else { return nil }
        let r = conv.f(v)
        let shown = format(r, maxDecimals: abs(r) >= 100 ? 0 : 2) + " " + conv.to
        let original = numText + gap + unitText
        return SmartSuggestion(kind: .unit, display: "≈ " + shown, delete: original.count + trailing.count,
                               insert: original + " (" + shown + ")" + trailing)
    }

    // MARK: Phone numbers ("5551234567" -> "(555) 123-4567")

    static func phone(_ text: String) -> SmartSuggestion? {
        var t = Substring(text)
        var trailing = ""
        if t.hasSuffix(" ") { t = t.dropLast(); trailing = " " }
        var s = t.endIndex
        while s > t.startIndex, t[t.index(before: s)].isNumber || t[t.index(before: s)] == "+" { s = t.index(before: s) }
        if s > t.startIndex, let prev = t[..<s].last, prev.isLetter || prev == "." || prev == "," || prev == "/" || prev == "-" { return nil }
        let raw = String(t[s...])
        var digits = raw.filter { $0.isNumber }
        guard raw.filter({ $0 == "+" }).count <= 1, raw.firstIndex(of: "+").map({ $0 == raw.startIndex }) ?? true else { return nil }
        var prefix = ""
        if digits.count == 11, digits.first == "1" { prefix = "+1 "; digits.removeFirst() }
        else if raw.hasPrefix("+") { return nil }
        guard digits.count == 10 else { return nil }
        let d = Array(digits)
        guard d[0] != "0", d[0] != "1" else { return nil }        // NANP area codes start 2-9
        let f = prefix + "(" + String(d[0..<3]) + ") " + String(d[3..<6]) + "-" + String(d[6..<10])
        return SmartSuggestion(kind: .phone, display: f, delete: raw.count + trailing.count, insert: f + trailing)
    }

    // MARK: Dates ("11/28/2026" -> "November 28, 2026")

    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                         "October", "November", "December"]

    static func date(_ text: String) -> SmartSuggestion? {
        var t = Substring(text)
        var trailing = ""
        if t.hasSuffix(" ") { t = t.dropLast(); trailing = " " }
        var s = t.endIndex
        while s > t.startIndex, t[t.index(before: s)].isNumber || "/-".contains(t[t.index(before: s)]) { s = t.index(before: s) }
        if s > t.startIndex, let prev = t[..<s].last, prev.isLetter || prev.isNumber || prev == "." { return nil }
        let raw = String(t[s...])
        var m = 0, d = 0, y: Int?
        let slash = raw.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let dash = raw.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        if slash.count >= 2, slash.count <= 3, !raw.contains("-") {
            guard let mm = Int(slash[0]), let dd = Int(slash[1]), slash[0].count <= 2, slash[1].count <= 2 else { return nil }
            m = mm; d = dd
            if slash.count == 3 {
                guard let yy = Int(slash[2]), slash[2].count == 2 || slash[2].count == 4 else { return nil }
                y = slash[2].count == 2 ? 2000 + yy : yy
            }
        } else if dash.count == 3, dash[0].count == 4, !raw.contains("/") {
            guard let yy = Int(dash[0]), let mm = Int(dash[1]), let dd = Int(dash[2]) else { return nil }
            y = yy; m = mm; d = dd
        } else {
            return nil
        }
        let days = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...12).contains(m), d >= 1, d <= days[m - 1] else { return nil }
        if let yy = y, m == 2, d == 29, !(yy % 4 == 0 && (yy % 100 != 0 || yy % 400 == 0)) { return nil }
        var f = months[m - 1] + " \(d)"
        if let yy = y { f += ", \(yy)" }
        return SmartSuggestion(kind: .date, display: f, delete: raw.count + trailing.count, insert: f + trailing)
    }
}
