import Foundation

/// The colors of bone groups. Six is as many as every kind of color vision can tell apart. Files keep these names, the canvas gives them their shade.
public enum BoneGroupColor: String, Sendable, Codable, CaseIterable, Identifiable {
    case blue, teal, violet, yellow, red, gray
    public var id: String { rawValue }
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// The groups that MacPoly makes by itself, in the order of the list.
public enum ReadyBoneGroup: String, Sendable, CaseIterable {
    case body = "Body", head = "Head"
    case leftArm = "Left Arm", rightArm = "Right Arm", leftLeg = "Left Leg", rightLeg = "Right Leg"
    case frontLegs = "Front Legs", hindLegs = "Hind Legs", tail = "Tail"
    case fingers = "Fingers", face = "Face", helpers = "Helpers"

    /// Left and right share a color. Their names tell them apart.
    public var color: BoneGroupColor {
        switch self {
        case .body: .blue
        case .leftArm, .rightArm, .frontLegs: .teal
        case .leftLeg, .rightLeg, .hindLegs: .violet
        case .fingers, .tail: .yellow
        case .face, .head: .red
        case .helpers: .gray
        }
    }
}

public extension SkeletonResource {
    /// A bone is hidden as soon as one of its groups is.
    var hiddenBones: Set<JointID> {
        Set((rigAuthoring?.collections ?? []).lazy.filter(\.isHidden).flatMap(\.joints))
    }

    /// The neck, the head and everything that hangs from them. Nil when the skeleton has no head that MacPoly knows.
    var headBones: Set<JointID>? {
        let parts = BodyParts(self)
        guard let head = parts[.head] else { return nil }
        let roots = Set([head, parts[.neck]].compactMap { $0 }), parents = Dictionary(joints.map { ($0.id, $0.parentJointID) }, uniquingKeysWith: { a, _ in a })
        return Set(joints.lazy.map(\.id).filter { id in
            var next: JointID? = id, steps = 0
            while let bone = next, steps <= joints.count {
                if roots.contains(bone) { return true }
                next = parents[bone] ?? nil
                steps += 1
            }
            return false
        })
    }

    /// These bones with the hidden helpers that belong to them, such as the twist bone of a forearm. Nobody can select those, but an imported
    /// motion may have keys on them. A helper that a rule moves follows by itself, and is left alone.
    func withHiddenHelpers(_ bones: Set<JointID>) -> Set<JointID> {
        let hidden = hiddenBones
        guard !hidden.isEmpty, !bones.isEmpty else { return bones }
        let table = Dictionary(joints.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), ruled = Set(relations.map(\.jointID)).union((rigAuthoring?.constraints ?? []).map(\.jointID))
        func isHelper(_ bone: JointNode) -> Bool { let words = BoneWords(bone.name); return words.isHelper && !words.isHandle }
        var result = bones
        for bone in joints where hidden.contains(bone.id) && isHelper(bone) && !ruled.contains(bone.id) {
            var next = bone.parentJointID, steps = 0
            while let id = next, let above = table[id], isHelper(above), steps < joints.count { next = above.parentJointID; steps += 1 }
            // One that hangs from nothing belongs to the whole figure.
            if next.map(bones.contains) ?? bones.isSuperset(of: joints.lazy.map(\.id).filter { !hidden.contains($0) }) { result.insert(bone.id) }
        }
        return result
    }

    /// The color of each bone: that of its first group with a color.
    var boneColors: [JointID: BoneGroupColor] {
        var result = [JointID: BoneGroupColor]()
        for group in rigAuthoring?.collections ?? [] {
            guard let color = group.color else { continue }
            for joint in group.joints where result[joint] == nil { result[joint] = color }
        }
        return result
    }

    /// What each bone belongs to, by name and by the shape of the skeleton. Every bone is in exactly one.
    func readyGroups() -> [(group: ReadyBoneGroup, joints: [JointID])] {
        let words = joints.map { BoneWords($0.name) }, parts = BodyParts(self)
        let index = Dictionary(joints.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let known = Dictionary(parts.bones.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        // Animals of MacPoly name their legs front and hind.
        let isAnimal = words.contains { $0.word.hasPrefix("front") } && words.contains { $0.word.hasPrefix("hind") }

        /// Goals often hang from nothing, so their name says which part of the body they move. Nil leaves it to the bone above.
        func handle(_ i: Int) -> ReadyBoneGroup? {
            let name = words[i], has = { (parts: [String]) in parts.contains(where: name.word.contains) }
            if isAnimal { return has(["front"]) ? .frontLegs : has(["hind"]) ? .hindLegs : has(["tail"]) ? .tail : has(["head", "ear", "jaw", "eye"]) ? .head : nil }
            if name.side != .none {
                if has(["foot", "leg", "knee", "ankle", "toe", "heel", "thigh", "shin", "calf"]) { return name.side == .left ? .leftLeg : .rightLeg }
                if name.finger != nil || has(["finger"]) { return .fingers }
                if has(["hand", "arm", "elbow", "wrist", "shoulder", "clavicle"]) { return name.side == .left ? .leftArm : .rightArm }
            }
            return has(["eye", "jaw"]) ? .face : nil
        }
        func own(_ i: Int) -> ReadyBoneGroup? {
            // Nothing that a person poses may start hidden.
            if words[i].isHandle { return handle(i) }
            if words[i].isHelper { return .helpers }
            if words[i].word.hasPrefix("tail") { return .tail }
            if isAnimal {
                if words[i].word.hasPrefix("front") || words[i].word == "shoulderblade" { return .frontLegs }
                if words[i].word.hasPrefix("hind") { return .hindLegs }
                return ["head", "ear", "jaw", "eye"].contains(words[i].word) ? .head : nil
            }
            switch known[joints[i].id] {
            case .hips, .spine, .chest, .neck, .head: return .body
            case .leftShoulder, .leftUpperArm, .leftForearm, .leftHand: return .leftArm
            case .rightShoulder, .rightUpperArm, .rightForearm, .rightHand: return .rightArm
            case .leftThigh, .leftShin, .leftFoot, .leftToes: return .leftLeg
            case .rightThigh, .rightShin, .rightFoot, .rightToes: return .rightLeg
            case nil: return nil
            }
        }
        /// Fingers hang from a hand, a face from the head. Everything else goes with the bone above it.
        func find(_ i: Int) -> ReadyBoneGroup {
            if let found = own(i) { return found }
            var next = joints[i].parentJointID, steps = 0
            while let id = next, let above = index[id], steps < joints.count {
                if !isAnimal {
                    switch known[id] {
                    case .leftHand, .rightHand: return .fingers
                    case .head: return .face
                    default: break
                    }
                }
                if let found = own(above), found != .helpers { return found }
                next = joints[above].parentJointID
                steps += 1
            }
            return .body
        }
        let found = joints.indices.map(find)
        return ReadyBoneGroup.allCases.compactMap { group in
            let own = joints.indices.filter { found[$0] == group }.map { joints[$0].id }
            return own.isEmpty ? nil : (group, own)
        }
    }

    /// Adds the ready groups next to the ones that are there, which stay as they are. Helpers start hidden: they move by themselves, or not at all.
    mutating func addReadyGroups() throws {
        var rig = rigAuthoring ?? RigAuthoring(mode: .pose)
        let ready = readyGroups().filter { item in !rig.collections.contains { $0.name == item.group.rawValue && Set($0.joints) == Set(item.joints) } }
        guard !ready.isEmpty else { throw PolyCoreError.invalidOperation("“\(name)” already has these groups.") }
        for item in ready {
            rig.collections.append(BoneCollection(name: rig.freeGroupName(item.group.rawValue), joints: item.joints, color: item.group.color, isHidden: item.group == .helpers))
        }
        rigAuthoring = rig
    }

    /// Colors the ready groups, or the first six when there are none. Offered while no group has a color.
    mutating func addGroupColors() throws {
        guard var rig = rigAuthoring, !rig.collections.isEmpty else { throw PolyCoreError.invalidOperation("“\(name)” has no bone groups yet.") }
        guard rig.collections.allSatisfy({ $0.color == nil }) else { throw PolyCoreError.invalidOperation("The groups of “\(name)” already have colors.") }
        let ready = rig.collections.map { ReadyBoneGroup(rawValue: $0.name) }
        if ready.contains(where: { $0 != nil }) {
            for (i, group) in ready.enumerated() { rig.collections[i].color = group?.color }
        } else {
            for (i, color) in BoneGroupColor.allCases.enumerated() where rig.collections.indices.contains(i) { rig.collections[i].color = color }
        }
        rigAuthoring = rig
    }

    /// Makes a group of these bones, in the order of the skeleton. Without a name it is called after what the bones are.
    @discardableResult
    mutating func addBoneGroup(name wanted: String? = nil, joints chosen: Set<JointID>) throws -> UUID {
        let own = joints.map(\.id).filter(chosen.contains)
        guard !own.isEmpty, own.count == chosen.count else { throw PolyCoreError.invalidOperation("Choose bones of “\(name)” first.") }
        var rig = rigAuthoring ?? RigAuthoring(mode: .pose)
        let title = try wanted.map { try Self.checkedGroupName($0) } ?? rig.freeGroupName(suggestedGroupName(chosen))
        guard !rig.collections.contains(where: { $0.name == title }) else { throw PolyCoreError.invalidOperation("There is already a group called “\(title)”.") }
        let group = BoneCollection(name: title, joints: own)
        rig.collections.append(group)
        rigAuthoring = rig
        return group.id
    }

    /// Changes one group. The rest of the rig stays as it is.
    mutating func editBoneGroup(_ id: UUID, _ change: (inout BoneCollection) -> Void) throws {
        guard var rig = rigAuthoring, let i = rig.collections.firstIndex(where: { $0.id == id }) else { throw PolyCoreError.invalidOperation("This bone group is gone.") }
        var next = rig.collections[i]
        change(&next)
        if next.name != rig.collections[i].name {
            next.name = try Self.checkedGroupName(next.name)
            guard !rig.collections.contains(where: { $0.id != id && $0.name == next.name }) else { throw PolyCoreError.invalidOperation("There is already a group called “\(next.name)”.") }
        }
        let known = Set(joints.map(\.id))
        guard Set(next.joints).count == next.joints.count, known.isSuperset(of: next.joints) else { throw PolyCoreError.invalidOperation("A group takes each bone of its own skeleton once.") }
        rig.collections[i] = next
        rigAuthoring = rig
    }

    /// Removes the group. Its bones stay.
    mutating func removeBoneGroup(_ id: UUID) throws {
        guard rigAuthoring?.collections.contains(where: { $0.id == id }) == true else { throw PolyCoreError.invalidOperation("This bone group is gone.") }
        rigAuthoring?.collections.removeAll { $0.id == id }
    }

    mutating func showAllBones() {
        guard var rig = rigAuthoring else { return }
        for i in rig.collections.indices { rig.collections[i].isHidden = false }
        rigAuthoring = rig
    }

    /// The ready group that holds all these bones, the one bone's own name, or simply "Group".
    func suggestedGroupName(_ chosen: Set<JointID>) -> String {
        if chosen.count == 1, let bone = joints.first(where: { chosen.contains($0.id) }) { return BoneDisplayName.readable(bone.name) ?? bone.name }
        return readyGroups().first { chosen.isSubset(of: $0.joints) }?.group.rawValue ?? "Group"
    }

    private static func checkedGroupName(_ text: String) throws -> String {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 63 else { throw PolyCoreError.invalidOperation("Give the group a name of at most 63 letters.") }
        return name
    }
}

private extension RigAuthoring {
    func freeGroupName(_ base: String) -> String {
        let taken = Set(collections.map(\.name))
        var name = base, number = 2
        while taken.contains(name) { name = "\(base) \(number)"; number += 1 }
        return name
    }
}
