import Foundation

/// The next free name, numbered the way the app does it: Camera, Camera.001, Camera.002.
public func freeName(_ base: String, among taken: some Sequence<String>) -> String {
    var isTaken = false, numbers = Set<Int>()
    for name in taken {
        if name == base { isTaken = true }
        if name.hasPrefix(base + "."), let number = Int(name.dropFirst(base.count + 1)) { numbers.insert(number) }
    }
    guard isTaken else { return base }
    var number = 1
    while numbers.contains(number) { number += 1 }
    return String(format: "%@.%03d", base, number)
}
