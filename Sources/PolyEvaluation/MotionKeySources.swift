import Foundation
import PolyCore
import simd

/// Turns motion that something else makes into plain keys: constraints, bone attachments, drivers, bone rules and physics.
public enum MotionKeys {
    /// One thing that moves objects or bones. The rules of one object belong together, because each builds on the one before.
    public enum Source: Hashable, Sendable {
        /// Every constraint and bone attachment of an object.
        case rules(ObjectID)
        /// Goals and rules of a figure's bones.
        case bones(SkeletonID)
        case driver(AnimatedPath)
        /// The eyes of a face that blinks by itself.
        case blinking(ObjectID)
        /// Every solid object of the last physics run.
        case physics
    }

    public struct Item: Hashable, Sendable, Identifiable {
        public let source: Source
        /// A plain sentence, such as “Constraint on ‘Crate’: Carried By”.
        public let title: String
        public var id: Source { source }
        /// Blinking goes on by itself in every animation, so it becomes keys only when somebody asks for it.
        public var isChosenAtFirst: Bool { if case .blinking = source { false } else { true } }
    }

    public enum Afterwards: String, Sendable, CaseIterable { case switchOff, remove }

    public struct Options: Hashable, Sendable {
        /// Nil uses the active clip.
        public var clipID: ClipID?
        /// Nil is the whole animation. Outside the frames only the object's own keys play.
        public var frames: ClosedRange<Int>?
        /// How far anything may be from where it was, in metres. Nil sets a key on every frame.
        public var tolerance: Double?
        public var afterwards: Afterwards
        /// Also writes keys into the other animations that change when the sources go.
        public var otherClips: Bool

        public init(clipID: ClipID? = nil, frames: ClosedRange<Int>? = nil, tolerance: Double? = 0.001,
                    afterwards: Afterwards = .switchOff, otherClips: Bool = true) {
            self.clipID = clipID
            self.frames = frames
            self.tolerance = tolerance
            self.afterwards = afterwards
            self.otherClips = otherClips
        }
    }

    public struct ClipReport: Hashable, Sendable {
        public let clipID: ClipID
        public let name: String
        /// Keys with one on every frame, and the keys that were kept.
        public let sampled: Int, keys: Int
        /// The largest distance from where something was, in metres, and where it happens.
        public let error: Double, frame: Int
    }

    public struct Result: Sendable {
        /// One undo step. Commit it to the same document it was made from.
        public let command: DocumentCommand
        public let clips: [ClipReport]
        public let driversRemoved: Int
        public let notes: [String]
        public var keys: Int { clips.reduce(0) { $0 + $1.keys } }
        public var sampled: Int { clips.reduce(0) { $0 + $1.sampled } }
        public var worst: ClipReport? { clips.max { $0.error < $1.error } }
    }

    /// Why nothing was done, and what else has to come along for it to work.
    public struct Refusal: Error, LocalizedError, Hashable, Sendable {
        public let message: String
        public let alsoNeeds: ObjectID?
        public init(_ message: String, alsoNeeds: ObjectID? = nil) { (self.message, self.alsoNeeds) = (message, alsoNeeds) }
        public var errorDescription: String? { message }
    }

    // MARK: - What moves something

    /// Everything that moves the chosen objects and the bones of the figures among them.
    public static func sources(of objects: [ObjectID], in scene: DocumentSnapshot) -> [Item] {
        let chosen = Set(objects), rigs = scene.skeletons.values.filter { rig in
            rig.carrier.map { chosen.contains($0.objectID) } == true
                || objects.contains { scene.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig.id }
        }.sorted { $0.id < $1.id }
        var found = [Item]()
        for id in objects {
            guard let object = scene.objects[id] else { continue }
            let rules = object.constraints.filter { isAtWork($0, on: id, in: scene) }
            if !rules.isEmpty { found.append(Item(source: .rules(id), title: "Constraint\(rules.count == 1 ? "" : "s") on ‘\(object.name)’: \(list(rules.map(\.shownName)))")) }
        }
        for rig in rigs {
            let rules = rig.ikConstraints.filter { $0.weight > 0 }.map(\.name) + (rig.rigAuthoring?.relations ?? []).filter { $0.enabled && $0.influence > 0 }.map(\.shownName)
                + (rig.rigAuthoring?.constraints.contains { $0.influence > 0 } == true ? ["fixed bone rules"] : [])
            if !rules.isEmpty { found.append(Item(source: .bones(rig.id), title: "The bones of ‘\(rig.name)’ are moved by \(list(rules))")) }
        }
        let owners = Set(objects.map(\.rawValue) + rigs.map(\.id.rawValue))
        for driver in scene.propertyAnimation?.drivers ?? [] where owners.contains(driver.target.owner) {
            // The influence of a rule goes along with the rule.
            let rules = Source.rules(ObjectID(rawValue: driver.target.owner))
            if driver.target.channel == .constraintInfluence, found.contains(where: { $0.source == rules }) { continue }
            found.append(Item(source: .driver(driver.target), title: "A driver changes \(words(driver.target, in: scene))"))
        }
        for id in objects where scene.objects[id]?.kind.meshData?.blinking != nil {
            found.append(Item(source: .blinking(id), title: "‘\(scene.objects[id]?.name ?? "")’ blinks by itself"))
        }
        let solid = bodies(in: scene)
        if !chosen.isDisjoint(with: solid), scene.physics?.result != nil {
            found.append(Item(source: .physics, title: solid.count == 1 ? "Physics moves ‘\(scene.objects[solid[0]]?.name ?? "")’"
                                                                        : "Physics moves \(solid.count) solid objects, which can only change together"))
        }
        return found
    }

    /// Solid objects that physics moves.
    static func bodies(in scene: DocumentSnapshot) -> [ObjectID] {
        scene.objects.keys.filter { scene.objects[$0]?.physics.map { $0.isEnabled && $0.kind == .rigid } == true }.sorted()
    }

    /// Whether a rule moves its object. One that still waits for something to follow does not.
    public static func isAtWork(_ rule: ObjectConstraint, on id: ObjectID, in scene: DocumentSnapshot) -> Bool {
        guard rule.enabled, rule.kind.rule?.waits != true || rule.targetBone != nil else { return false }
        if rule.influence > 0 { return true }
        let path = AnimatedPath(id.rawValue, .constraintInfluence, element: rule.id)
        return scene.propertyAnimation.map { $0.curves.contains { $0.target == path } || $0.drivers.contains { $0.target == path } } == true
    }

    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    /// A property in words. Nobody should read an identifier.
    static func words(_ path: AnimatedPath, in scene: DocumentSnapshot) -> String {
        let rig = scene.skeletons[SkeletonID(rawValue: path.owner)], object = scene.objects[ObjectID(rawValue: path.owner)]
        let owner = object?.name ?? rig?.name ?? scene.materials[MaterialID(rawValue: path.owner)]?.name ?? "the scene"
        let axis = ["X", "Y", "Z"][min(path.channel.component, 2)]
        switch path.channel {
        case .locationX, .locationY, .locationZ: return "the \(axis) position of ‘\(owner)’"
        case .scaleX, .scaleY, .scaleZ: return "the \(axis) size of ‘\(owner)’"
        case .jointX, .jointY, .jointZ:
            let bone = path.element.flatMap { id in rig?.joints.first { $0.id.rawValue == id }?.name }
            return "the \(axis) position of the bone ‘\(bone ?? "?")’ of ‘\(owner)’"
        case .shapeWeight:
            let key = path.element.flatMap { id in object?.kind.meshData?.shapeKeys.first { $0.id.rawValue == id }?.name }
            return "the shape ‘\(key ?? "?")’ of ‘\(owner)’"
        case .faceControlX, .faceControlY:
            let slider = path.element.flatMap { id in object?.kind.meshData?.faceControls.first { $0.id == id }?.name }
            return "the face slider ‘\(slider ?? "?")’ of ‘\(owner)’"
        case .lightIntensity: return "the brightness of ‘\(owner)’"
        case .cameraFocalLength: return "the focal length of ‘\(owner)’"
        case .custom: return "‘\(path.key ?? "?")’ of ‘\(owner)’"
        default: return "a setting of ‘\(owner)’"
        }
    }
}

public extension MotionKeys {
    /// `make` away from the main thread. Cancelling the caller stops the work, and then nothing comes back.
    static func work(_ chosen: Set<Source>, in scene: DocumentSnapshot, options: Options = .init(),
                     progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Result {
        let task = Task.detached(priority: .userInitiated) { try make(chosen, in: scene, options: options, progress: progress) }
        return try await withTaskCancellationHandler {
            let result = try await task.value
            try Task.checkCancellation()
            return result
        } onCancel: { task.cancel() }
    }
}
