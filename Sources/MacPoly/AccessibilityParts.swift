import AppKit

/// One thing in a canvas that VoiceOver and interface tests can find: a key, a strip, a marker.
final class AccessibilityPart: NSAccessibilityElement {
    var press: () -> Void = {}
    override func accessibilityPerformPress() -> Bool { press(); return true }
}

/// Keeps the parts of a canvas alive and gives each thing the same one every time. Other programs hold weak references,
/// so a part that is made anew for each request is gone before they can read it.
@MainActor
struct AccessibilityParts<ID: Hashable> {
    private var kept = [ID: AccessibilityPart]()
    private var next = [ID: AccessibilityPart]()
    private(set) var shown = [AccessibilityPart]()

    mutating func start() { (next, shown) = ([:], []) }

    mutating func part(_ id: ID, of view: NSView, role: NSAccessibility.Role, label: String) -> AccessibilityPart {
        let part = next[id] ?? kept[id] ?? AccessibilityPart()
        if next[id] == nil { shown.append(part) }
        next[id] = part
        part.setAccessibilityParent(view)
        part.setAccessibilityRole(role)
        part.setAccessibilityLabel(label)
        return part
    }

    /// Lets go of what is no longer there.
    mutating func finish() -> [AccessibilityPart] {
        (kept, next) = (next, [:])
        return shown
    }
}
