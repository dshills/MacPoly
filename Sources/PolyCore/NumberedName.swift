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

    /// The name without the number that a copy gets.
    static func stem(of name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return name }
        let digits = name[name.index(after: dot)...]
        return digits.count >= 3 && digits.allSatisfy { $0.isASCII && $0.isNumber } ? String(name[..<dot]) : name
    }
}
