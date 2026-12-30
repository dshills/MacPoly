import Foundation
import PolyCore
import simd

/// Rest-shape controls shared by a portrait carrier and the garments tailored
/// to it. They leave the skeleton, facial animation and original cut editable.
public struct PortraitProportions: Equatable, Sendable {
    public var shoulders = 0.0
    public var chest = 0.0
    public var waist = 0.0
    public var hips = 0.0

    private typealias Control = PortraitCut.Control

    /// Editing one of these through a single-mesh control leaves clothing behind.
    public static func isManaged(_ key: ShapeKeyID, on owner: ObjectID) -> Bool {
        Control.allCases.contains { $0.key(on: owner) == key }
    }

    private subscript(control: Control) -> Double {
        get {
            switch control {
            case .shoulders: shoulders
            case .chest: chest
            case .waist: waist
            case .hips: hips
            }
        }
        set {
            switch control {
            case .shoulders: shoulders = newValue
            case .chest: chest = newValue
            case .waist: waist = newValue
            case .hips: hips = newValue
            }
        }
    }

    /// Read the carrier only. Preparing an edit also verifies the matching cut
    /// on each garment, which can be much more expensive than drawing a slider.
    public init?(in scene: DocumentSnapshot, portrait: ObjectID) {
        guard let head = scene.objects[portrait], let face = head.kind.meshData,
              !StudioPortraitFoundation.studyControls(in: face.shapeKeys).isEmpty,
              let body = head.parentID, let object = scene.objects[body],
              let figure = object.figure, figure.problem == nil, figure.detail != .lowPoly, figure.face.style == .natural,
              let data = object.kind.meshData, let rig = data.skinBinding?.skeletonID,
              face.skinBinding?.skeletonID == rig, scene.skeletons[rig] != nil,
              let seam = data.vertexGroups.first(where: { $0.name == "Portrait neckline" }),
              data.modifiers.contains(where: {
                  guard case .hide? = $0.kind.shaping else { return false }
                  return $0.enabled && $0.hiddenIn?.isEmpty != false && $0.reach == .init(.group(seam.id))
              }) else { return nil }
        guard !data.shapeKeys.contains(where: { key in
            Control.allCases.contains { $0.name == key.name && $0.key(on: body) != key.id }
        }) else { return nil }
        var found = 0
        for control in Control.allCases {
            let id = control.key(on: body)
            guard let key = data.shapeKeys.first(where: { $0.id == id }) else { continue }
            guard key.range == -1...1, key.range.contains(key.weight) else { return nil }
            self[control] = key.weight
            found += 1
        }
        guard found == 0 || found == Control.allCases.count else { return nil }
    }

    public func command(in scene: DocumentSnapshot, portrait: ObjectID) throws -> DocumentCommand {
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard Control.allCases.allSatisfy({ (-1...1).contains(self[$0]) }) else {
            throw PolyCoreError.invalidOperation("Set each body proportion between −1 and 1.")
        }
        guard let start = Self(in: scene, portrait: portrait),
              let body = scene.objects[portrait]?.parentID else {
            throw PolyCoreError.invalidOperation("Choose a portrait attached to its original Studio body.")
        }
        if scene.effectiveLocked(objectID: portrait) { throw PolyCoreError.objectLocked(portrait) }
        let cut = try PortraitCut(in: scene, wearer: body)
        var edits = [DocumentCommand]()
        for owner in [body] + scene.garments(on: body) {
            try Task.checkCancellation()
            let keys = try cut.checkedShapes(on: owner, in: scene)
            guard !keys.isEmpty else { continue }
            if scene.effectiveLocked(objectID: owner) { throw PolyCoreError.objectLocked(owner) }
            for control in Control.allCases {
                guard var key = keys[control] else { continue }
                if cut.installed {
                    if self[control] != key.weight {
                        edits.append(.setShapeKeyWeight(objectID: owner, shapeKeyID: key.id, weight: self[control]))
                    }
                } else if self != start {
                    key.weight = self[control]
                    edits.append(.addShapeKey(objectID: owner, shapeKey: key))
                }
            }
        }
        return .batch(commands: edits, label: "Adjust portrait proportions")
    }
}
