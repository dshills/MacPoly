import Foundation

/// What Record may key while another set than the usual one is picked. Everything else that changes is stored without a key.
public struct RecordedKeys: Sendable, Equatable {
    public let targets: Set<TrackTarget>
    /// Whether a goal that is a plain point may get an object, so that its place can have keys.
    public let newGoals: Bool
    public let name: String
    public init(targets: Set<TrackTarget>, newGoals: Bool, name: String) { (self.targets, self.newGoals, self.name) = (targets, newGoals, name) }

    /// A change of a value that has keys would jump back at once.
    func refusal(_ thing: String) -> PolyCoreError {
        .invalidOperation("“\(thing)” has keys that this would change, and the set ‘\(name)’ does not record them. Pick another set beside Add Key.")
    }
}

/// What Insert Keyframe records.
public enum KeyChoice: Sendable, Hashable {
    /// Position, rotation and scale of the selected objects, or the selected bones as they stand.
    case standard
    case position, rotation, scale
    /// Every bone of the character, whatever is selected.
    case wholePose
    /// Every shape key of the selected faces.
    case face
    /// Only what has keys in this animation already.
    case onlyKeyed
    case own(UUID)

    public static let readyMade: [KeyChoice] = [.standard, .position, .rotation, .scale, .wholePose, .face, .onlyKeyed]

    /// The name in menus. Nil for an own set, which has its own.
    public var title: String? {
        switch self {
        case .standard: "Whole Selection"
        case .position: "Position"
        case .rotation: "Rotation"
        case .scale: "Scale"
        case .wholePose: "Whole Pose"
        case .face: "Face"
        case .onlyKeyed: "Only What Has Keys"
        case .own: nil
        }
    }

    public var explanation: String {
        switch self {
        case .standard: "Position, rotation and scale of the selected objects, or the selected bones as they stand."
        case .position: "Only where the selected objects or bones are."
        case .rotation: "Only how the selected objects or bones are turned."
        case .scale: "Only how large the selected objects or bones are."
        case .wholePose: "Every bone of the character, whichever is selected."
        case .face: "Every shape key of the selected face."
        case .onlyKeyed: "What the selection already has keys for in this animation, and nothing new."
        case .own: "The same values every time, whatever is selected."
        }
    }

    /// The word that tools and scripts use. Own sets go by their name.
    public var word: String? {
        switch self {
        case .standard: "selection"
        case .position: "position"
        case .rotation: "rotation"
        case .scale: "scale"
        case .wholePose: "whole_pose"
        case .face: "face"
        case .onlyKeyed: "only_keyed"
        case .own: nil
        }
    }
}

/// A set that somebody made: these values, by name, whatever is selected.
public struct KeySet: Sendable, Hashable, Codable, Identifiable {
    public static let maximumSets = 64, maximumTargets = 4096
    public let id: UUID
    public var name: String
    public var targets: [TrackTarget]
    public init(id: UUID = UUID(), name: String, targets: [TrackTarget]) { (self.id, self.name, self.targets) = (id, name, targets) }

    public static func validate(_ sets: [KeySet]) throws {
        guard sets.count <= maximumSets else { throw PolyCoreError.invalidOperation("A project holds up to \(maximumSets) key sets.") }
        guard Set(sets.map(\.id)).count == sets.count else { throw PolyCoreError.invalidOperation("Two key sets have the same identity.") }
        var names = Set<String>()
        for set in sets {
            let name = set.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name == set.name, name.count <= 100 else { throw PolyCoreError.invalidOperation("Give the key set a name of up to 100 characters.") }
            guard !KeyChoice.readyMade.contains(where: { $0.title?.lowercased() == name.lowercased() || $0.word == name.lowercased() }) else {
                throw PolyCoreError.invalidOperation("‘\(name)’ is a set that comes with MacPoly. Choose another name.")
            }
            guard names.insert(name.lowercased()).inserted else { throw PolyCoreError.invalidOperation("There is a key set named ‘\(name)’ already.") }
            guard !set.targets.isEmpty else { throw PolyCoreError.invalidOperation("‘\(name)’ holds nothing. Select what it should key.") }
            guard set.targets.count <= maximumTargets, Set(set.targets).count == set.targets.count else {
                throw PolyCoreError.invalidOperation("‘\(name)’ holds a value twice or more than \(maximumTargets).")
            }
        }
    }
}

extension KeySet {
    /// How a value is written in a project, in the words that animation files use.
    private struct Stored: Codable {
        let object: UUID, property: String, part: UUID?

        init(_ target: TrackTarget) {
            object = target.objectID.rawValue
            switch target {
            case .objectTranslation: (property, part) = ("translation", nil)
            case .objectRotation: (property, part) = ("rotation", nil)
            case .objectScale: (property, part) = ("scale", nil)
            case .lightIntensity: (property, part) = ("lightIntensity", nil)
            case .cameraFocalLength: (property, part) = ("cameraFocalLength", nil)
            case .jointTranslation(_, let bone): (property, part) = ("jointTranslation", bone.rawValue)
            case .jointRotation(_, let bone): (property, part) = ("jointRotation", bone.rawValue)
            case .jointScale(_, let bone): (property, part) = ("jointScale", bone.rawValue)
            case .shapeKeyWeight(_, let key): (property, part) = ("shapeKeyWeight", key.rawValue)
            }
        }

        var target: TrackTarget? {
            let id = ObjectID(rawValue: object), rig = SkeletonID(rawValue: object)
            switch (property, part) {
            case ("translation", nil): return .objectTranslation(id)
            case ("rotation", nil): return .objectRotation(id)
            case ("scale", nil): return .objectScale(id)
            case ("lightIntensity", nil): return .lightIntensity(id)
            case ("cameraFocalLength", nil): return .cameraFocalLength(id)
            case ("jointTranslation", let bone?): return .jointTranslation(rig, JointID(rawValue: bone))
            case ("jointRotation", let bone?): return .jointRotation(rig, JointID(rawValue: bone))
            case ("jointScale", let bone?): return .jointScale(rig, JointID(rawValue: bone))
            case ("shapeKeyWeight", let key?): return .shapeKeyWeight(id, ShapeKeyID(rawValue: key))
            default: return nil
            }
        }
    }

    private enum Keys: String, CodingKey { case id, name, values }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        let targets = try box.decode([Stored].self, forKey: .values).map { stored in
            guard let target = stored.target else {
                throw DecodingError.dataCorruptedError(forKey: .values, in: box, debugDescription: "A key set names a value that MacPoly does not know.")
            }
            return target
        }
        self.init(id: try box.decode(UUID.self, forKey: .id), name: try box.decode(String.self, forKey: .name), targets: targets)
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Keys.self)
        try box.encode(id, forKey: .id)
        try box.encode(name, forKey: .name)
        try box.encode(targets.map(Stored.init), forKey: .values)
    }
}

public extension DocumentSnapshot {
    /// True while what the target names is in the project.
    func holds(_ target: TrackTarget) -> Bool {
        switch target {
        case .objectTranslation(let id), .objectRotation(let id), .objectScale(let id): objects[id] != nil
        case .lightIntensity(let id): objects[id]?.kind.lightData != nil
        case .cameraFocalLength(let id): objects[id]?.kind.cameraData != nil
        case .jointTranslation(let rig, let bone), .jointRotation(let rig, let bone), .jointScale(let rig, let bone):
            skeletons[rig]?.joints.contains { $0.id == bone } == true
        case .shapeKeyWeight(let id, let key): objects[id]?.kind.meshData?.shapeKeys.contains { $0.id == key } == true
        }
    }

    /// Adds an own key set, or replaces the one with the same identity, in one undo step.
    func keySetCommand(saving set: KeySet) throws -> DocumentCommand {
        var set = set
        set.name = set.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = keySets
        let index = next.firstIndex { $0.id == set.id }
        if let index { next[index] = set } else { next.append(set) }
        guard set.targets.allSatisfy(holds) else { throw PolyCoreError.invalidOperation("‘\(set.name)’ names something that is not in the project.") }
        return try replacingKeySets(next, label: index == nil ? "Save Key Set" : "Edit Key Set")
    }

    func keySetCommand(removing id: UUID) throws -> DocumentCommand {
        guard keySets.contains(where: { $0.id == id }) else { throw PolyCoreError.invalidOperation("There is no such key set.") }
        return try replacingKeySets(keySets.filter { $0.id != id }, label: "Remove Key Set")
    }

    private func replacingKeySets(_ sets: [KeySet], label: String) throws -> DocumentCommand {
        guard !isReadOnly else { throw PolyCoreError.readOnlyDocument }
        try KeySet.validate(sets)
        guard sets != keySets else { throw PolyCoreError.invalidOperation("The key set is already like this.") }
        var next = self
        next.keySets = sets
        return .applyLibrary(LibraryTransition(before: self, after: next, label: label))
    }

    /// Deleted objects, bones and shape keys leave the sets. A set that held nothing else goes with them.
    internal mutating func pruneKeySets() {
        guard !keySets.isEmpty else { return }
        let bones = Dictionary(uniqueKeysWithValues: skeletons.map { ($0.key, Set($0.value.joints.map(\.id))) })
        let kept = keySets.compactMap { set -> KeySet? in
            var set = set
            set.targets.removeAll { target in
                switch target {
                case .jointTranslation(let rig, let bone), .jointRotation(let rig, let bone), .jointScale(let rig, let bone): bones[rig]?.contains(bone) != true
                default: !holds(target)
                }
            }
            return set.targets.isEmpty ? nil : set
        }
        if kept != keySets { keySets = kept }
    }
}
