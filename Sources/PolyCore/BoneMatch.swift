import Foundation
import simd

/// The parts of a body that a move is about.
public enum BodyPart: String, Sendable, Codable, CaseIterable, Identifiable {
    case hips, spine, chest, neck, head
    case leftShoulder, leftUpperArm, leftForearm, leftHand, leftThigh, leftShin, leftFoot, leftToes
    case rightShoulder, rightUpperArm, rightForearm, rightHand, rightThigh, rightShin, rightFoot, rightToes

    public var id: String { rawValue }
    /// "leftUpperArm" reads as "Left Upper Arm".
    public var title: String {
        rawValue.reduce(into: "") { $0 += $1.isUppercase || $0.isEmpty ? ($0.isEmpty ? "" : " ") + $1.uppercased() : String($1) }
    }

    static let leftArm: [BodyPart] = [.leftUpperArm, .leftForearm, .leftHand], rightArm: [BodyPart] = [.rightUpperArm, .rightForearm, .rightHand]
    static let leftLeg: [BodyPart] = [.leftThigh, .leftShin, .leftFoot], rightLeg: [BodyPart] = [.rightThigh, .rightShin, .rightFoot]

    /// The name of Add Human Rig, by which `HumanBones` knows the part.
    fileprivate var plainName: String {
        switch self {
        case .hips, .spine, .chest, .neck, .head: title
        default: (title.split(separator: " ").dropFirst().joined(separator: " ")) + (rawValue.hasPrefix("left") ? ".L" : ".R")
        }
    }
}

/// Which bone of an armature plays which part. Names help, and where they do not, the shape of the skeleton decides.
public struct BodyParts: Sendable, Equatable {
    public private(set) var bones: [BodyPart: JointID] = [:]
    public subscript(_ part: BodyPart) -> JointID? { bones[part] }
    public func part(of bone: JointID) -> BodyPart? { bones.first { $0.value == bone }?.key }

    /// Both legs are known down to the feet, so feet can be planted.
    public var hasLegs: Bool { ([.hips] + BodyPart.leftLeg + BodyPart.rightLeg).allSatisfy { bones[$0] != nil } }

    public init(_ rig: SkeletonResource) {
        let shape = RigShape(rig)
        guard shape.count > 0 else { return }
        let words = rig.joints.map { BoneWords($0.name) }

        // Hands and feet are the bones whose names differ least between tools. Everything above follows from the chain.
        func named(_ wanted: Set<String>, _ side: BoneWords.Side) -> Int? {
            shape.order.filter { words[$0].side == side && wanted.contains(words[$0].word) && !words[$0].isHelper && shape.ancestors($0).count > 2 }
                .max { shape.reach[$0] < shape.reach[$1] }
        }
        var legs: [[Int]?] = [.left, .right].map { side in named(["foot", "ankle"], side).flatMap { shape.limb(endingAt: $0, words) } }
        var arms: [[Int]?] = [.left, .right].map { side in named(["hand", "wrist"], side).flatMap { shape.limb(endingAt: $0, words) } }
        if legs.contains(where: { $0 == nil }) { legs = shape.legs() }
        var hips: Int?
        if let l = legs[0], let r = legs[1] { hips = shape.common(l[0], r[0]) }
        if arms.contains(where: { $0 == nil }), let hips { arms = shape.arms(above: hips, legs: legs.compactMap { $0?.first }) }
        if let l = legs[0], let r = legs[1], !shape.namesTellSides(words, l[2], r[2]), shape.isMirrored(left: l, right: r) { legs.swapAt(0, 1) }
        if let l = arms[0], let r = arms[1], !shape.namesTellSides(words, l[2], r[2]), let side = shape.leftward(legs) ?? shape.side(of: legs),
           simd_dot(shape.places[l[1]] - shape.places[r[1]], side) < 0 { arms.swapAt(0, 1) }

        func set(_ part: BodyPart, _ index: Int?) { if let index, !bones.values.contains(rig.joints[index].id) { bones[part] = rig.joints[index].id } }
        if let hips { set(.hips, hips) } else { set(.hips, shape.order.first { ["hips", "pelvis", "hip"].contains(words[$0].word) && words[$0].side == .none }) }
        for (limb, parts) in zip(legs + arms, [BodyPart.leftLeg, BodyPart.rightLeg, BodyPart.leftArm, BodyPart.rightArm]) {
            for (index, part) in zip(limb ?? [], parts) { set(part, index) }
        }
        for (limb, part) in zip(legs, [BodyPart.leftToes, .rightToes]) {
            // The first bone below the foot that goes on forward. A tail of the foot is a toe, too.
            guard let foot = limb?[2] else { continue }
            let below = shape.children[foot].filter { !words[$0].isHelper }
            set(part, below.first { ["toe", "toes", "toebase", "ball"].contains(words[$0].word) } ?? below.first { !words[$0].isTwist && !["heel", "foottwist"].contains(words[$0].word) })
        }
        // Between hips and arms runs the spine.
        let body = bones[.hips].flatMap { shape.index[$0] }
        var top = body
        if let l = arms[0], let r = arms[1], let body {
            let fork = shape.common(l[0], r[0])
            if let fork, fork != body, shape.ancestors(fork).contains(body) || shape.ancestors(body).allSatisfy({ $0 != fork }) { set(.chest, fork); top = fork }
            for (limb, part) in zip([l, r], [BodyPart.leftShoulder, .rightShoulder]) {
                let above = shape.ancestors(limb[0]).prefix { $0 != fork }
                set(part, above.first { !words[$0].isTwist })
            }
        }
        let head = shape.order.filter { words[$0].word == "head" && !words[$0].isHelper }.min { shape.ancestors($0).count < shape.ancestors($1).count }
            ?? top.flatMap { shape.head(above: $0, without: Set((arms + legs).compactMap { $0 }.joined())) }
        if let head {
            set(.head, head)
            let neck = shape.ancestors(head).prefix { $0 != top && $0 != body }.last { !words[$0].isTwist }
            set(.neck, neck)
        }
        if bones[.chest] == nil, let head, let body {
            // No arms. The bone below the neck carries the chest.
            let between = Array(shape.ancestors(head).prefix { $0 != body })
            if let last = between.last(where: { rig.joints[$0].id != bones[.neck] }) { set(.chest, last) }
        }
        if let chest = bones[.chest].flatMap({ shape.index[$0] }), let body {
            let between = Array(shape.ancestors(chest).prefix { $0 != body })
            set(.spine, between.isEmpty ? nil : between[between.count / 2])
        }
    }

    /// The parts that clothes and hair need and that no bone was found for.
    fileprivate var missing: [BodyPart] { HumanBones.needed.filter { bones[$0] == nil } }

    /// `HumanBones` finds parts by name only, so it is given a copy that carries the names it knows. IDs stay.
    public func human(_ rig: SkeletonResource) -> HumanBones? {
        var copy = rig
        for i in copy.joints.indices { copy.joints[i].name = part(of: copy.joints[i].id)?.plainName ?? "Other \(i)" }
        return try? HumanBones(copy)
    }
}

public extension HumanBones {
    /// The bones of a person for clothes and hair. Names decide, and where they say nothing, such as “leg_joint_L_1”, the shape of the skeleton does.
    static func found(in rig: SkeletonResource) throws -> HumanBones {
        if let named = try? HumanBones(rig) { return named }
        let parts = BodyParts(rig)
        if let person = parts.human(rig), person.isErect { return person }
        throw PolyCoreError.invalidOperation(whyNot(rig, parts))
    }

    /// What keeps clothes and hair from a skeleton that is almost one of a person. Nil for a person, and for anything that is far from one.
    static func problem(of rig: SkeletonResource) -> String? {
        if (try? HumanBones(rig)) != nil { return nil }
        let parts = BodyParts(rig)
        // One that has all parts and does not stand is an animal.
        if parts.human(rig) != nil { return nil }
        return parts.missing.count <= needed.count / 2 ? whyNot(rig, parts) : nil
    }

    fileprivate static let needed: [BodyPart] = [.hips, .chest, .head] + BodyPart.leftArm + BodyPart.rightArm + BodyPart.leftLeg + BodyPart.rightLeg

    /// The head is over the hips and not in front of them, as on an animal.
    private var isErect: Bool {
        let rest = skeleton.restWorldMatrices()
        guard let top = rest[head]?.transformPoint(.zero), let base = rest[hips]?.transformPoint(.zero), let way = (top - base).normalized() else { return false }
        return simd_dot(way, up) > 0.7
    }

    private static func whyNot(_ rig: SkeletonResource, _ parts: BodyParts) -> String {
        let missing = parts.missing
        guard !missing.isEmpty else { return "Clothes and hair fit a person who stands upright, and “\(rig.name)” does not. If it is a person, stand it up at rest first." }
        let shown = missing.prefix(missing.count > 3 ? 2 : 3).map { "the \($0.title.lowercased())" }, more = missing.count - shown.count
        let list = more > 0 ? "\(shown.joined(separator: ", ")) and \(more) more" : shown.count > 1 ? "\(shown.dropLast().joined(separator: ", ")) and \(shown.last!)" : shown[0]
        let names = missing.prefix(2).map { "“\($0.plainName)”" }.joined(separator: " and ")
        return "Clothes and hair fit a person with a head, two arms and two legs. In “\(rig.name)”, MacPoly does not know the bones for \(list). If they are there, name them as Add Human Rig does, such as \(names)."
    }
}

/// A bone name taken apart: "mixamorig:LeftUpLeg", "Bip01 L Thigh", "thigh.L" and "J_Bip_L_UpperLeg" all name a left upper leg.
struct BoneWords: Equatable {
    enum Side { case none, left, right }
    var side = Side.none
    /// Words without side, prefix and number, written together.
    var word = ""
    var number: Int?
    var isTwist: Bool { word.contains("twist") || word.contains("roll") }
    /// Goals, poles and controls are no part of the body.
    var isHelper: Bool { isTwist || parts.contains { ["ik", "ctrl", "control", "target", "pole", "mch", "org", "goal", "end", "nub", "site"].contains($0) } }
    /// A goal, pole or control that a person moves. Its mechanism moves by itself.
    var isHandle: Bool { parts.contains { ["ik", "ctrl", "control", "target", "pole", "goal"].contains($0) } && !parts.contains { ["mch", "org"].contains($0) } }
    private var parts = [String]()

    private static let prefixes: Set<String> = ["bip", "bip01", "bip001", "biped", "j", "def", "cc", "base", "jnt", "joint", "bone", "bind", "mixamorig", "character", "rig", "sk", "b", "valvebiped"]

    init(_ name: String) {
        let bare = name.split(whereSeparator: { ":|".contains($0) }).last.map(String.init) ?? name
        var pieces = [String](), current = ""
        let letters = Array(bare)
        func close() { if !current.isEmpty { pieces.append(current); current = "" } }
        for (i, c) in letters.enumerated() {
            guard c.isLetter || c.isNumber else { close(); continue }
            if let last = current.last {
                let next = i + 1 < letters.count ? letters[i + 1] : " "
                if last.isNumber != c.isNumber || last.isLowercase && c.isUppercase || last.isUppercase && c.isUppercase && next.isLowercase { close() }
            }
            current.append(c)
        }
        close()
        var words = pieces.map { $0.lowercased() }
        if let last = words.last, let value = Int(last) { number = value }
        words.removeAll { Int($0) != nil }
        for (i, word) in words.enumerated() {
            if ["l", "left", "lft"].contains(word) { side = .left; words.remove(at: i); break }
            if ["r", "right", "rgt"].contains(word) { side = .right; words.remove(at: i); break }
        }
        if side == .none {
            // Names without any capitals: "leftupleg".
            for (i, word) in words.enumerated() {
                for (start, mark) in [("left", Side.left), ("right", Side.right)] where word.hasPrefix(start) && word.count > start.count {
                    side = mark
                    words[i] = String(word.dropFirst(start.count))
                }
            }
        }
        while words.count > 1, Self.prefixes.contains(words[0]) { words.removeFirst() }
        parts = words
        word = words.joined()
    }

    /// Two bones with equal keys carry the same name in different spellings.
    var key: String { "\(side)|\(word)|\(number ?? 0)" }

    /// Thumb, index, middle, ring and little finger.
    var finger: Int? {
        for (i, names) in [["thumb"], ["index", "point"], ["middle"], ["ring"], ["pinky", "little"]].enumerated() where names.contains(where: word.contains) { return i }
        return nil
    }
}

/// The hierarchy of a skeleton with the places of its bones at rest.
struct RigShape {
    let places: [SIMD3<Double>], children: [[Int]], order: [Int], index: [JointID: Int]
    /// How many bones hang below each bone.
    let reach: [Int]
    private let parents: [Int?]
    var count: Int { places.count }

    init(_ rig: SkeletonResource) {
        let worlds = rig.restWorldMatrices()
        order = (try? rig.jointOrder()) ?? []
        let table = Dictionary(rig.joints.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        index = table
        places = order.isEmpty ? [] : rig.joints.map { worlds[$0.id]?.transformPoint(.zero) ?? .zero }
        parents = rig.joints.map { $0.parentJointID.flatMap { table[$0] } }
        var below = [[Int]](repeating: [], count: rig.joints.count), sums = [Int](repeating: 0, count: rig.joints.count)
        for i in order { if let p = parents[i] { below[p].append(i) } }
        for i in order.reversed() { if let p = parents[i] { sums[p] += sums[i] + 1 } }
        children = below
        reach = sums
    }

    /// From the parent up to the root.
    func ancestors(_ index: Int) -> [Int] {
        var result = [Int](), at = parents[index]
        while let i = at { result.append(i); at = parents[i] }
        return result
    }

    /// The nearest bone above both.
    func common(_ a: Int, _ b: Int) -> Int? {
        let above = Set(ancestors(a))
        return ancestors(b).first(where: above.contains)
    }

    /// Upper bone, lower bone and end of a limb. Twist bones in between are passed over.
    func limb(endingAt end: Int, _ words: [BoneWords]) -> [Int]? {
        let above = ancestors(end).filter { !words[$0].isTwist && simd_distance(places[$0], places[end]) > 1e-6 }
        return above.count > 1 ? [above[1], above[0], end] : nil
    }

    func namesTellSides(_ words: [BoneWords], _ left: Int, _ right: Int) -> Bool { words[left].side == .left && words[right].side == .right }

    private var tall: Double { (places.map(\.y).max() ?? 0) - (places.map(\.y).min() ?? 0) }
    private func leaves(_ top: Int) -> [Int] {
        var result = [Int](), open = [top]
        while let i = open.popLast() { if children[i].isEmpty { result.append(i) } else { open += children[i] } }
        return result
    }

    /// The two longest bones in a row between `top` and `leaf`, and the joint at their end.
    private func longPair(from top: Int, to leaf: Int) -> [Int]? {
        let path = Array(([leaf] + ancestors(leaf).prefix { $0 != top }).reversed())
        guard path.count > 2 else { return nil }
        let best = (0..<path.count - 2).max { a, b in
            func long(_ i: Int) -> Double { simd_distance(places[path[i]], places[path[i + 1]]) + simd_distance(places[path[i + 1]], places[path[i + 2]]) }
            return long(a) < long(b)
        }!
        return Array(path[best...best + 2])
    }

    /// Two chains side by side that go down from one bone.
    func legs() -> [[Int]?] {
        for top in order where children[top].count > 1 {
            let down = children[top].compactMap { child -> (leaf: Int, limb: [Int])? in
                guard let leaf = leaves(child).min(by: { places[$0].y < places[$1].y }), places[top].y - places[leaf].y > tall * 0.25, let limb = longPair(from: top, to: leaf) else { return nil }
                return (leaf, limb)
            }.sorted { places[$0.leaf].y < places[$1.leaf].y }
            guard down.count > 1 else { continue }
            let a = down[0].limb, b = down[1].limb
            var apart = places[a[0]] - places[b[0]]
            apart.y = 0
            guard simd_length(apart) > tall * 0.01, abs(places[a[2]].y - places[b[2]].y) < tall * 0.1 else { continue }
            return [a, b]
        }
        return [nil, nil]
    }

    /// Two chains that leave the body to both sides, above the hips.
    func arms(above hips: Int, legs: [Int]) -> [[Int]?] {
        var open = children[hips].filter { child in !legs.contains { $0 == child || ancestors($0).contains(child) } }
        guard legs.count == 2 else { return [nil, nil] }
        var across = places[legs[0]] - places[legs[1]]
        across.y = 0
        guard let side = across.normalized() else { return [nil, nil] }
        while !open.isEmpty {
            let top = open.removeFirst()
            func out(_ i: Int) -> Double { simd_dot(places[i] - places[top], side) }
            let ends = children[top].compactMap { child in leaves(child).max { abs(out($0)) < abs(out($1)) } }
            if let a = ends.max(by: { out($0) < out($1) }), let b = ends.min(by: { out($0) < out($1) }), out(a) > tall * 0.05, out(b) < -tall * 0.05,
               let first = longPair(from: top, to: a), let second = longPair(from: top, to: b) { return [first, second] }
            open += children[top]
        }
        return [nil, nil]
    }

    func head(above top: Int, without limbs: Set<Int>) -> Int? {
        let ways = children[top].filter { child in !limbs.contains(child) && !limbs.contains { ancestors($0).contains(child) } }
        guard let way = ways.max(by: { a, b in (leaves(a).map { places[$0].y }.max() ?? 0) < (leaves(b).map { places[$0].y }.max() ?? 0) }), places[way].y > places[top].y else { return nil }
        return children[way].first { places[$0].y > places[way].y } ?? way
    }

    /// The left of the body as its toes tell it.
    func leftward(_ legs: [[Int]?]) -> SIMD3<Double>? {
        var ahead = SIMD3<Double>.zero
        for foot in legs.compactMap({ $0?[2] }) { if let toe = children[foot].first { ahead += places[toe] - places[foot] } }
        ahead.y = 0
        return simd_length(ahead) > tall * 0.01 ? simd_cross([0, 1, 0], simd_normalize(ahead)) : nil
    }

    func side(of legs: [[Int]?]) -> SIMD3<Double>? {
        guard let l = legs[0], let r = legs[1] else { return nil }
        var way = places[l[0]] - places[r[0]]
        way.y = 0
        return way.normalized()
    }

    /// Without toes, a figure is taken to face +Z.
    func isMirrored(left: [Int], right: [Int]) -> Bool {
        simd_dot(places[left[0]] - places[right[0]], leftward([left, right]) ?? [1, 0, 0]) < 0
    }
}

/// Which bone of a source drives each bone of a target.
public struct BoneMatch: Sendable, Equatable {
    /// Source bone by target bone.
    public private(set) var sources: [JointID: JointID]
    /// Target bones whose source the user chose, or which the user left out.
    public private(set) var corrected: Set<JointID> = []
    public let sourceParts, targetParts: BodyParts

    public init(from source: SkeletonResource, to target: SkeletonResource) {
        let s = BodyParts(source), t = BodyParts(target)
        var pairs = [JointID: JointID]()
        for (part, bone) in t.bones { if let other = s[part] { pairs[bone] = other } }
        // The rest by name: fingers in their order along the hand, and any bone with the same name.
        func fingers(_ rig: SkeletonResource, _ parts: BodyParts) -> [String: JointID] {
            let shape = RigShape(rig)
            var result = [String: JointID]()
            for (side, part) in [("l", BodyPart.leftHand), ("r", .rightHand)] {
                guard let hand = parts[part].flatMap({ shape.index[$0] }) else { continue }
                for i in shape.order {
                    let above = shape.ancestors(i)
                    guard above.contains(hand), let finger = BoneWords(rig.joints[i].name).finger else { continue }
                    let step = above.prefix { $0 != hand }.count { BoneWords(rig.joints[$0].name).finger == finger }
                    let key = "\(side)\(finger).\(step)"
                    if result[key] == nil { result[key] = rig.joints[i].id }
                }
            }
            return result
        }
        let theirs = fingers(source, s)
        for (key, bone) in fingers(target, t) where pairs[bone] == nil { pairs[bone] = theirs[key] }
        let used = Set(s.bones.values)
        let names = Dictionary(source.joints.filter { !used.contains($0.id) }.map { (BoneWords($0.name).key, $0.id) }, uniquingKeysWith: { a, _ in a })
        let exact = Dictionary(source.joints.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        /// Some programs add ".001" to a name that is taken.
        func bare(_ name: String) -> String { name.range(of: #"\.\d{3}$"#, options: .regularExpression).map { String(name[..<$0.lowerBound]) } ?? name }
        let plain = Dictionary(source.joints.map { (bare($0.name), $0.id) }, uniquingKeysWith: { a, _ in a })
        for bone in target.joints where pairs[bone.id] == nil && t.part(of: bone.id) == nil {
            if let same = exact[bone.name] ?? plain[bone.name] ?? exact[bare(bone.name)], !used.contains(same) { pairs[bone.id] = same }
            else if BoneWords(bone.name).finger == nil { pairs[bone.id] = names[BoneWords(bone.name).key] }
        }
        // Armatures of no known build still share a root.
        if pairs.isEmpty || t[.hips] == nil, let a = source.joints.first(where: { $0.parentJointID == nil }), let b = target.joints.first(where: { $0.parentJointID == nil }), pairs[b.id] == nil { pairs[b.id] = a.id }
        sources = pairs
        sourceParts = s
        targetParts = t
    }

    /// Lets `source` drive `target`. Nil leaves the target bone out, so it goes along with its parent.
    public mutating func set(_ source: JointID?, for target: JointID) {
        sources[target] = source
        corrected.insert(target)
    }

    /// The source bone that drives a part of the target.
    public func source(of part: BodyPart) -> JointID? { targetParts[part].flatMap { sources[$0] } }

    /// The parts a body needs before its feet can be planted and that still have no source.
    public var missing: [BodyPart] {
        ([.hips, .chest, .head] + BodyPart.leftArm + BodyPart.rightArm + BodyPart.leftLeg + BodyPart.rightLeg).filter { targetParts[$0] != nil && source(of: $0) == nil }
    }
}
