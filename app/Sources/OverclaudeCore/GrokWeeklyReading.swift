import Foundation

/// Read only an explicitly labelled weekly pool. Product shares, spending
/// limits and percentages for unrelated time windows cannot establish quota.
public enum GrokWeeklyReading {
    public static func percent(in text: String) -> Double? {
        let labels = #"(?:weekly (?:usage(?: limit)?|(?:supergrok |grok bot )?limit|allowance)|week(?:ly)? usage pool)"#
        let value = #"([0-9]{1,3}(?:\.[0-9]{1,2})?)\s*%"#
        let pattern = #"(?im)^\s*"# + labels + #"\s*[:·–-]?\s*"# + value
            + #"(?:\s*(used|consumed|remaining|left))?\s*(?:$|[·|])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        var readings = Set<Double>()
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let n = Double(ns.substring(with: match.range(at: 1))), (0...100).contains(n) else { continue }
            let direction = match.range(at: 2)
            let remaining = direction.location != NSNotFound && ["remaining","left"].contains(ns.substring(with: direction).lowercased())
            readings.insert(remaining ? 100 - n : n)
        }
        return readings.count == 1 ? readings.first : nil
    }
}
