import Foundation
import simd

/// Where a dragged selection comes to rest.
public struct UVSnap: Sendable, Equatable {
    public enum Target: String, CaseIterable, Sendable { case pixels, points, grid }
    public var target: Target
    /// Distance between two stops for pixels or the grid, in UV units.
    public var step: Float
    /// How near a point has to be, in UV units.
    public var reach: Float
    public var radians: Float
    public var scale: Float

    public init(target: Target, step: Float, reach: Float, radians: Float = .pi / 36, scale: Float = 0.1) {
        self.target = target
        self.step = step
        self.reach = reach
        self.radians = radians
        self.scale = scale
    }
}

/// One move, turn or scale of UV points under the pointer. It only computes places. The caller previews and commits them.
public struct UVDrag: Sendable {
    public enum Kind: Sendable { case move, turn, scale }
    public let kind: Kind
    public let points: [SIMD2<Float>]
    public let marks: [Bool]
    public let pivot: SIMD2<Float>
    public let start: SIMD2<Float>
    /// Keeps the change to one direction.
    public var axis: UVAxis?
    /// A value typed during the drag wins over the pointer.
    public private(set) var typed = ""
    private let low: SIMD2<Float>, grabbed: SIMD2<Float>

    public init?(_ kind: Kind, points: [SIMD2<Float>], marks: [Bool], start: SIMD2<Float>, axis: UVAxis? = nil) {
        guard let box = UVLayout.bounds(of: points, marks: marks) else { return nil }
        self.kind = kind
        self.points = points
        self.marks = marks
        self.start = start
        self.axis = axis
        pivot = (box.min + box.max) * 0.5
        low = box.min
        var nearest = Float.infinity, at = box.min
        for i in points.indices where marks[i] {
            let d = simd_distance_squared(points[i], start)
            if d < nearest { nearest = d; at = points[i] }
        }
        grabbed = at
    }

    /// Digits, a decimal point and a minus sign. Delete removes the last one. Returns false for anything else.
    public mutating func type(_ character: Character) -> Bool {
        switch character {
        case "\u{7F}": _ = typed.popLast()
        case "-": typed = typed.hasPrefix("-") ? String(typed.dropFirst()) : "-" + typed
        case ".": if !typed.contains(".") { typed.append(character) }
        case "0"..."9": if typed.count < 12 { typed.append(character) }
        default: return false
        }
        return true
    }

    public struct Change: Sendable, Equatable {
        public var move = SIMD2<Float>.zero
        public var radians: Float = 0
        public var scale = SIMD2<Float>.one
    }

    public func change(at pointer: SIMD2<Float>, snap: UVSnap?) -> Change {
        var result = Change()
        let value = Float(typed)
        switch kind {
        case .move:
            if let value {
                result.move = axis == .v ? SIMD2(0, value) : SIMD2(value, 0)
                return result
            }
            result.move = constrain(pointer - start)
            guard let snap else { return result }
            if snap.target == .points {
                let goal = grabbed + result.move
                var best = snap.reach * snap.reach, found: SIMD2<Float>?
                for i in points.indices where !marks[i] {
                    let d = simd_distance_squared(points[i], goal)
                    if d < best { best = d; found = points[i] }
                }
                if let found { result.move = constrain(found - grabbed) }
            } else if snap.step > 0 {
                // The upper left corner of the selection comes to rest on a stop.
                for i in 0..<2 where axis == nil || axis == (i == 0 ? .u : .v) {
                    result.move[i] = ((low[i] + result.move[i]) / snap.step).rounded() * snap.step - low[i]
                }
            }
        case .turn:
            if let value { result.radians = value * .pi / 180; return result }
            let a = start - pivot, b = pointer - pivot
            guard simd_length_squared(a) > 1e-14, simd_length_squared(b) > 1e-14 else { return result }
            result.radians = atan2(a.x * b.y - a.y * b.x, simd_dot(a, b))
            if let snap, snap.radians > 0 { result.radians = (result.radians / snap.radians).rounded() * snap.radians }
        case .scale:
            var factor = value ?? 1
            if value == nil {
                let from = simd_length(start - pivot)
                guard from > 1e-7 else { return result }
                factor = simd_dot(pointer - pivot, start - pivot) / (from * from)
                if let snap, snap.scale > 0 { factor = (factor / snap.scale).rounded() * snap.scale }
            }
            // A selection scaled to nothing could never be scaled back.
            if abs(factor) < 1e-4 { factor = 1e-4 }
            result.scale = SIMD2(axis == .v ? 1 : factor, axis == .u ? 1 : factor)
        }
        return result
    }

    private func constrain(_ d: SIMD2<Float>) -> SIMD2<Float> { SIMD2(axis == .v ? 0 : d.x, axis == .u ? 0 : d.y) }

    public func places(at pointer: SIMD2<Float>, snap: UVSnap?) -> [SIMD2<Float>] {
        let c = change(at: pointer, snap: snap)
        return UVEdit.transform(points, marks: marks, move: c.move, radians: c.radians, scale: c.scale, pivot: pivot)
    }
}
