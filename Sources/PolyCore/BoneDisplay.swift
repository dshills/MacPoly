import Foundation

/// Bone names for people. Files, tools and answers always use the exact name.
public enum BoneDisplayName {
    private static let parts: [String: String] = [
        "hand": "Hand", "wrist": "Wrist", "arm": "Arm", "upper arm": "Upper Arm", "up arm": "Upper Arm", "upperarm": "Upper Arm",
        "lower arm": "Lower Arm", "low arm": "Lower Arm", "lowerarm": "Lower Arm", "forearm": "Forearm", "fore arm": "Forearm", "elbow": "Elbow",
        "shoulder": "Shoulder", "clavicle": "Clavicle", "foot": "Foot", "ankle": "Ankle", "toe": "Toe", "toes": "Toes", "leg": "Leg",
        "upper leg": "Upper Leg", "up leg": "Upper Leg", "upleg": "Upper Leg", "upperleg": "Upper Leg", "lower leg": "Lower Leg", "low leg": "Lower Leg",
        "lowerleg": "Lower Leg", "thigh": "Thigh", "calf": "Calf", "shin": "Shin", "knee": "Knee", "eye": "Eye", "ear": "Ear"
    ]
    private static let middle: Set<String> = ["head", "neck", "hips", "pelvis", "spine", "chest", "jaw", "tail"]

    /// "Left Hand" for Hand.L, hand_l, LeftHand and mixamorig:LeftHand. Nil when the name leaves any doubt.
    public static func readable(_ exact: String) -> String? {
        let own = exact.split(whereSeparator: { $0 == ":" || $0 == "|" }).last.map(String.init) ?? exact
        var words = [String](), word = "", last: Character?
        for letter in own {
            if " ._-".contains(letter) {
                if !word.isEmpty { words.append(word); word = "" }
            } else {
                if letter.isUppercase, last?.isLowercase == true { words.append(word); word = "" }
                word.append(letter)
            }
            last = letter
        }
        if !word.isEmpty { words.append(word) }
        words = words.map { $0.lowercased() }
        func side(_ i: Int) -> String? {
            switch words[i] {
            case "left": "Left"
            case "right": "Right"
            // A single letter means a side only at an end of the name.
            case "l" where i == 0 || i == words.count - 1: "Left"
            case "r" where i == 0 || i == words.count - 1: "Right"
            default: nil
            }
        }
        let sides = words.indices.filter { side($0) != nil }
        guard sides.count < 2, words.count > sides.count else { return nil }
        let rest = words.indices.filter { !sides.contains($0) }.map { words[$0] }.joined(separator: " ")
        guard let at = sides.first, let name = side(at) else { return middle.contains(rest) ? rest.capitalized : nil }
        return parts[rest].map { "\(name) \($0)" }
    }

    /// What to call every bone of one skeleton. Two bones never share a name.
    public static func names(of rig: SkeletonResource) -> [JointID: String] {
        let found = rig.joints.map { ($0.id, $0.name, readable($0.name)) }
        var uses = [String: Int]()
        for (_, exact, name) in found { for text in Set([exact, name ?? exact]) { uses[text, default: 0] += 1 } }
        return Dictionary(found.map { id, exact, name in (id, name.flatMap { uses[$0] == 1 ? $0 : nil } ?? exact) }) { first, _ in first }
    }
}

/// Finds a free place for the name of a bone: beside it, away from the other bones and the object it is chosen for.
public struct BoneLabelPlacement {
    public typealias Segment = (a: SIMD2<Double>, b: SIMD2<Double>)
    public var bone: Segment
    public var others: [Segment]
    /// Rectangles to keep free, as their smallest and largest corner.
    public var objects: [Segment]
    public var canvas: SIMD2<Double>

    public init(bone: Segment, others: [Segment], objects: [Segment], canvas: SIMD2<Double>) {
        (self.bone, self.others, self.objects, self.canvas) = (bone, others, objects, canvas)
    }

    /// The middle of a label of this size.
    public func center(for size: SIMD2<Double>) -> SIMD2<Double> {
        let half = size / 2, middle = (bone.a + bone.b) / 2, low = half + 6, high = pointwiseMax(low, canvas - half - 6)
        let ends = others.flatMap { [$0.a, $0.b] }
        let body = ends.isEmpty ? middle : ends.reduce(.zero, +) / Double(ends.count)
        let inward = Self.unit(body - middle)
        var best = (cost: Double.infinity, at: middle)
        for step in 0..<16 {
            let angle = Double(step) * .pi / 8, way = SIMD2(cos(angle), sin(angle)), reach = abs(way.x) * half.x + abs(way.y) * half.y
            for gap in [16.0, 34, 56, 84, 120] {
                let wanted = middle + way * (reach + gap)
                let at = SIMD2(min(max(wanted.x, low.x), high.x), min(max(wanted.y, low.y), high.y)), box: Segment = (at - half - 4, at + half + 4)
                var cost = gap * 0.6 + 14 * (way * inward).sum()
                cost += 60 * Self.length(of: bone, in: box)
                for other in others { cost += 6 * Self.length(of: other, in: box) }
                for object in objects {
                    let wide = min(object.b.x, box.b.x) - max(object.a.x, box.a.x), tall = min(object.b.y, box.b.y) - max(object.a.y, box.a.y)
                    if wide > 0, tall > 0 { cost += 40 + wide * tall * 0.2 }
                }
                if cost < best.cost { best = (cost, at) }
            }
        }
        return best.at
    }

    private static func unit(_ v: SIMD2<Double>) -> SIMD2<Double> {
        let length = (v * v).sum().squareRoot()
        return length > 1e-6 ? v / length : .zero
    }

    /// How much of a line lies inside a rectangle.
    static func length(of line: Segment, in box: Segment) -> Double {
        let d = line.b - line.a
        var from = 0.0, to = 1.0
        for axis in 0..<2 {
            if abs(d[axis]) < 1e-9 {
                if line.a[axis] < box.a[axis] || line.a[axis] > box.b[axis] { return 0 }
                continue
            }
            let t = [(box.a[axis] - line.a[axis]) / d[axis], (box.b[axis] - line.a[axis]) / d[axis]]
            from = max(from, min(t[0], t[1]))
            to = min(to, max(t[0], t[1]))
        }
        return from < to ? (to - from) * (d * d).sum().squareRoot() : 0
    }
}
