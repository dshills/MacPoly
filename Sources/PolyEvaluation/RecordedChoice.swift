import Foundation
import PolyCore

/// Record and Auto Key with a picked key set: they key what Add Key would key right after the change.
public extension DocumentSnapshot {
    /// What may get keys while `choice` is picked and `selection` changes. Nil for the usual set, which keys all that changes.
    func recordedKeys(for choice: KeyChoice, selection: KeySelection, clipID: ClipID, slot: ActionSlot? = nil) -> RecordedKeys? {
        guard choice != .standard else { return nil }
        let targets = (try? keyTargets(for: choice, selection: selection, clipID: clipID, slot: slot)) ?? []
        return RecordedKeys(targets: Set(targets), newGoals: choice == .position || choice == .wholePose, name: name(of: choice))
    }

    /// Adds the rest of a set to a change that has keys for a part of it. A change that the set does not hold brings no keys along.
    func completing(_ command: DocumentCommand, for choice: KeyChoice, selection: KeySelection, clipID: ClipID, tick: Int64, pose: EvaluatedPose, slot: ActionSlot? = nil) -> DocumentCommand {
        switch choice {
        case .standard, .position, .rotation, .scale: return command
        case .wholePose, .face, .onlyKeyed, .own: break
        }
        var written = Set<TrackTarget>()
        func look(_ command: DocumentCommand) {
            switch command {
            case .batch(let parts, _): parts.forEach(look)
            case .insertKeyframe(_, let target, _, _): written.insert(target)
            default: break
            }
        }
        look(command)
        guard !written.isEmpty, let rest = try? keyCommand(for: choice, selection: selection, clipID: clipID, tick: tick, pose: pose, slot: slot, except: written) else { return command }
        return .batch(commands: [command, rest.command], label: command.undoLabel)
    }

    /// The sliders and other properties of the selection that have keys in this animation. One that a driver sets would not show its keys.
    internal func keyedProperties(for selection: KeySelection, clipID: ClipID) -> [AnimatedPath] {
        guard let animation = propertyAnimation else { return [] }
        let driven = Set(animation.drivers.map(\.target)), things = Set(selection.objects.map(\.rawValue))
        let figure = selection.rig ?? selection.objects.lazy.compactMap { self.objects[$0]?.kind.meshData?.skinBinding?.skeletonID }.first
        let bones = selection.rig == nil || selection.bones.isEmpty ? nil : Set(selection.bones.map(\.rawValue))
        var seen = Set<AnimatedPath>()
        return animation.curves.filter { $0.clipID == clipID && !$0.keys.isEmpty }.map(\.target).filter { path in
            guard !driven.contains(path), seen.insert(path).inserted else { return false }
            if path.owner == figure?.rawValue { return path.element.map { bones?.contains($0) ?? true } ?? true }
            return things.contains(path.owner)
        }
    }

    /// Keys these properties as they are in `pose`. A key that is there already keeps its easing and handles.
    internal func keying(_ paths: [AnimatedPath], clipID: ClipID, tick: Int64, pose: EvaluatedPose) throws -> DocumentCommand? {
        guard var animation = propertyAnimation, !paths.isEmpty else { return nil }
        for path in paths {
            guard let index = animation.curves.firstIndex(where: { $0.clipID == clipID && $0.target == path }) else { continue }
            let value = KeyframeValue.scalar(try pose.propertyValues[path] ?? path.defaultValue(in: self, custom: animation.custom))
            if let at = animation.curves[index].keys.firstIndex(where: { $0.tick == tick }) { animation.curves[index].keys[at].value = value } else {
                animation.curves[index].keys.append(Keyframe(tick: tick, value: value, interpolation: .linear))
                animation.curves[index].keys.sort { $0.tick < $1.tick }
            }
        }
        return .setPropertyAnimation(animation)
    }
}

extension AnimatedChannel {
    var isPlace: Bool {
        switch self {
        case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ, .jointX, .jointY, .jointZ, .jointAngle: true
        default: false
        }
    }
}
