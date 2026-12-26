import Foundation

public enum NumberedName {
    /// "Hero" becomes "Hero.001" when that name is taken, and a copy of "Hero.001" becomes "Hero.002" instead of "Hero.001.001".
    public static func unused(_ name: String, among taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let base = stem(of: name)
        var number = 1
        while taken.contains(base + String(format: ".%03d", number)) { number += 1 }
        return base + String(format: ".%03d", number)
    }

    /// For figures, which people call by name: "Hero", then "Hero 2" and "Hero 3". Upper and lower case count as the same.
    public static func counted(_ name: String, among taken: Set<String>) -> String {
        let taken = Set(taken.map { $0.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        var base = stem(of: name), number = 2
        if let space = base.lastIndex(of: " "), space != base.startIndex, let last = Int(base[base.index(after: space)...]), last >= 2, last < 10_000 {
            base = String(base[..<space])
            number = last + 1
        }
        while taken.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    /// The name without the number that a copy gets.
    static func stem(of name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return name }
        let digits = name[name.index(after: dot)...]
        return digits.count >= 3 && digits.allSatisfy { $0.isASCII && $0.isNumber } ? String(name[..<dot]) : name
    }
}
