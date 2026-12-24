import AppKit

/// One thing in a canvas that VoiceOver and interface tests can find: a key, a strip, a marker.
final class AccessibilityPart: NSAccessibilityElement {
    var press: () -> Void = {}
    /// Where the thing is now, in the view it belongs to. Asked for each time, so the answer stays right when the view scrolls,
    /// changes its size or moves with its window.
    var place: () -> CGRect? = { nil }

    override func accessibilityFrame() -> NSRect {
        guard let view = accessibilityParent() as? NSView, view.window != nil, let whole = place() else { return .zero }
        // Not visibleRect alone. A view that does not clip counts everything around it as visible.
        let seen = whole.intersection(view.bounds).intersection(view.visibleRect)
        return NSAccessibility.screenRect(fromView: view, rect: seen.isEmpty ? whole : seen)
    }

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

    mutating func part(_ id: ID, of view: NSView, role: NSAccessibility.Role, label: String, place: @escaping () -> CGRect?) -> AccessibilityPart {
        let part = next[id] ?? kept[id] ?? AccessibilityPart()
        if next[id] == nil { shown.append(part) }
        next[id] = part
        part.setAccessibilityParent(view)
        part.setAccessibilityRole(role)
        part.setAccessibilityLabel(label)
        part.place = place
        return part
    }

    /// Lets go of what is no longer there.
    mutating func finish() -> [AccessibilityPart] {
        (kept, next) = (next, [:])
        return shown
    }
}
