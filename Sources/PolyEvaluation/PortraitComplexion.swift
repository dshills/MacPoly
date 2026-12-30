import Foundation
import PolyCore

/// Relative to the fitted portrait. Zero is the artist's original skin.
public struct PortraitComplexion: Equatable, Sendable {
    public var age: Double
    public var skinTone: Double

    private static let prefix = "Studio.Complexion."
    private static let range = -1.0...1.0

    /// The fitted study owns just this corrective. Its sculpt and performance keys stay independent.
    public static func isManaged(_ key: ShapeKeyID, on owner: ObjectID) -> Bool {
        key == StudioPortraitAppearance.reliefID(owner)
    }

    public init?(in scene: DocumentSnapshot, portrait: ObjectID) {
        guard let object = scene.objects[portrait], let head = object.kind.meshData,
              let rig = head.skinBinding?.skeletonID, let body = object.parentID,
              let actor = scene.objects[body], actor.figure != nil,
              actor.kind.meshData?.skinBinding?.skeletonID == rig,
              !StudioPortraitFoundation.studyControls(in: head.shapeKeys).isEmpty,
              !head.shapeKeys.contains(where: { $0.name == "Portrait age" && !Self.isManaged($0.id, on: portrait) }),
              let slot = head.materialSlots.first, let id = slot, let skin = scene.materials[id],
              skin.skinProfile != nil, skin.baseColorTexture != nil, skin.normalTexture != nil else { return nil }
        func read(_ key: String) -> Double {
            let path = AnimatedPath(portrait.rawValue, .custom, key: Self.prefix + key)
            return scene.propertyAnimation?.custom.first { $0.path == path }?.value ?? 0
        }
        age = read("Age")
        skinTone = read("Tone")
        guard Self.range.contains(age), Self.range.contains(skinTone) else { return nil }
    }

    public func command(in scene: DocumentSnapshot, portrait: ObjectID) throws -> DocumentCommand {
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard let old = Self(in: scene, portrait: portrait), let object = scene.objects[portrait],
              let head = object.kind.meshData, let body = object.parentID,
              Self.range.contains(age), Self.range.contains(skinTone) else {
            throw PolyCoreError.invalidOperation("Choose a mapped study portrait and use Age and Skin Tone from −1 to 1.")
        }
        var animation = scene.propertyAnimation ?? .init()
        var edits = [DocumentCommand]()
        let relief = StudioPortraitAppearance.reliefID(portrait)
        func usesControl(_ path: AnimatedPath) -> Bool {
            guard path.owner == portrait.rawValue else { return false }
            if path.channel == .custom { return path.key?.hasPrefix(Self.prefix) == true }
            return path.channel == .shapeWeight && path.element == relief.rawValue
        }
        guard !animation.curves.contains(where: { usesControl($0.target) }),
              !animation.drivers.contains(where: { usesControl($0.target) || $0.variables.values.contains(where: usesControl) }) else {
            throw PolyCoreError.invalidOperation("Disconnect the keyed or driven complexion before adjusting it.")
        }
        func store(_ name: String, _ value: Double?) {
            let property = CustomProperty(objectID: portrait, key: Self.prefix + name, value: value ?? 0)
            animation.custom.removeAll { $0.path == property.path }
            if value != nil { animation.custom.append(property) }
        }
        // Recompute from the original factors to avoid cumulative rounding. If a
        // factor was painted over, treat the current value as the new starting
        // point at the old slider position. Never replace a texture or artist map.
        func scaled(_ name: String, _ current: Double, from prior: Double, to next: Double, cap: Double = .infinity) -> Double {
            let path = AnimatedPath(portrait.rawValue, .custom, key: Self.prefix + name)
            let saved = animation.custom.first { $0.path == path }?.value
            let base = saved.flatMap { min(cap, $0 * prior) == current ? $0 : nil } ?? (current / prior)
            store(name, next == 1 ? nil : base)
            return min(cap, base * next)
        }
        for owner in [portrait, body] {
            if scene.effectiveLocked(objectID: owner) { throw PolyCoreError.objectLocked(owner) }
            guard let mesh = scene.objects[owner]?.kind.meshData, scene.objectsUsingMesh(mesh.meshID) == [owner],
                  let slot = mesh.materialSlots.first, let id = slot, var skin = scene.materials[id],
                  mesh.materialSlots.filter({ $0 == id }).count == 1, scene.objectsUsingMaterial(id) == [owner],
                  skin.shaderGraph == nil, skin.colorLink == nil,
                  !scene.materials.values.contains(where: { $0.colorLink?.material == id }) else {
                throw PolyCoreError.invalidOperation("Use an independent skin mesh and material without shared or linked colors.")
            }
            let face = owner == portrait
            func driven(_ path: AnimatedPath) -> Bool {
                guard path.owner == id.rawValue else { return false }
                return [.baseRed, .baseGreen, .baseBlue].contains(path.channel) && skinTone != old.skinTone
                    || !face && path.channel == .roughness && age != old.age
            }
            guard !animation.curves.contains(where: { driven($0.target) }),
                  !animation.drivers.contains(where: { driven($0.target) }) else {
                throw PolyCoreError.invalidOperation("Disconnect animated skin values before changing the complexion.")
            }
            if skinTone != old.skinTone {
                // Same linear-light gain on the head atlas and sampled neck.
                // Darkening absorbs a little more blue than red.
                for c in 0..<3 {
                    func gain(_ tone: Double) -> Double {
                        1 + tone * (tone < 0 ? [0.55, 0.63, 0.67] : [0.29, 0.39, 0.44])[c]
                    }
                    let start = skin.baseColorFactor[c]
                    let end = scaled((face ? "Head" : "Body") + String(c), start, from: gain(old.skinTone), to: gain(skinTone))
                    skin.baseColorFactor[c] = end
                    if !face && skin.subsurfaceColor[c] == start { skin.subsurfaceColor[c] = end }
                }
            }
            if age != old.age {
                if face {
                    skin.normalScale = scaled("Detail", skin.normalScale, from: 1 + 0.57 * old.age, to: 1 + 0.57 * age)
                } else {
                    skin.roughnessFactor = scaled("BodyFinish", skin.roughnessFactor,
                                                  from: 1 + 0.14 * old.age, to: 1 + 0.14 * age, cap: 1)
                }
            }
            guard skin.baseColorFactor.isFinite, skin.normalScale.isFinite, skin.subsurfaceColor.isFinite else {
                throw PolyCoreError.invalidOperation("The edited skin factors must be finite.")
            }
            if skin != scene.materials[id] { edits.append(.updateMaterial(material: skin)) }
        }
        if age != old.age {
            let existing = head.shapeKeys.first { $0.id == relief }
            guard !head.shapeKeys.contains(where: { $0.isSolo || $0.basis == relief }),
                  head.blinking?.keys.contains(relief) != true,
                  !scene.skeletons.values.contains(where: { $0.rigAuthoring?.correctives.contains { $0.shapeKeyID == relief } == true }),
                  !head.faceControls.contains(where: { $0.links.contains { $0.shapeKeyID == relief } }),
                  !scene.clips.values.contains(where: { $0.tracks.contains { $0.target == .shapeKeyWeight(portrait, relief) } }) else {
                throw PolyCoreError.invalidOperation("Disconnect animated portrait age and turn off shape Solo before adjusting Age.")
            }
            let deltas = Self.creases(head)
            let shape = ShapeKey(id: relief, name: "Portrait age", weight: old.age, vertexDeltas: deltas, range: Self.range)
            guard !deltas.isEmpty, existing == (old.age == 0 ? nil : shape) else {
                throw PolyCoreError.invalidOperation("Restore the portrait's original skin detail and age shape before changing Age.")
            }
            if age == 0 {
                edits.append(.removeShapeKey(objectID: portrait, shapeKeyID: relief))
            } else if existing != nil {
                edits.append(.setShapeKeyWeight(objectID: portrait, shapeKeyID: relief, weight: age))
            } else {
                guard head.shapeKeys.count < 1024, !head.shapeKeys.contains(where: { $0.name == shape.name }) else {
                    throw PolyCoreError.invalidOperation("Make room for an additional shape and reserve the name Portrait age for this control.")
                }
                var added = shape
                added.weight = age
                edits.append(.addShapeKey(objectID: portrait, shapeKey: added))
            }
            store("Age", age == 0 ? nil : age)
        }
        if skinTone != old.skinTone { store("Tone", skinTone == 0 ? nil : skinTone) }
        if animation != (scene.propertyAnimation ?? .init()) {
            // The same two edits in either order should produce the same saved take.
            let owned = animation.custom.filter { usesControl($0.path) }
            animation.custom.removeAll { usesControl($0.path) }
            animation.custom += owned.sorted { ($0.path.key ?? "") < ($1.path.key ?? "") }
            try animation.validate(in: scene)
            edits.append(.setPropertyAnimation(animation.isEmpty ? nil : animation))
        }
        return .batch(commands: edits, label: "Edit portrait complexion")
    }

    /// The studies encode the actual fold pattern as local depth. Feather
    /// weaker displacements to zero at the cutoff and keep the fine texture
    /// in the normal map. At most 4,000 vertices need extra deltas.
    private static func creases(_ mesh: MeshObjectData) -> [UInt64: SIMD3<Double>] {
        var result = [UInt64: SIMD3<Double>]()
        for (name, count, scale) in [("Cheek compression lines", 3_000, 0.62), ("Skin relief", 1_000, 0.80)] {
            guard let source = mesh.shapeKeys.first(where: { $0.name == name }) else { continue }
            let depths = source.vertexDeltas.values.map { abs($0.z) }.sorted(by: >)
            let floor = depths.count > count ? depths[count] : 0
            for (id, delta) in source.vertexDeltas where abs(delta.z) > floor {
                let t = min(1, (abs(delta.z) - floor) / max(0.00002, floor * 0.6))
                let z = delta.z * scale * t * t * (3 - 2 * t)
                result[id, default: .zero].z += z
            }
        }
        return result
    }
}

public extension DocumentSnapshot {
    /// These values are only one component of a coordinated edit. Changing the
    /// shirt alone, for example, would invalidate its relationship to the body.
    func portraitWeightRestriction(_ id: ShapeKeyID, on owner: ObjectID) -> String? {
        if PortraitCut.breathID(on: owner) == id {
            return "Use Scene portrait → Acting to animate the figure and its clothing together."
        }
        if PortraitProportions.isManaged(id, on: owner) {
            return "Use Scene portrait → Body to adjust the figure and its clothing together."
        }
        if PortraitComplexion.isManaged(id, on: owner),
           let data = objects[owner]?.kind.meshData,
           !StudioPortraitFoundation.studyControls(in: data.shapeKeys).isEmpty {
            return "Use Scene portrait → Skin → Age to adjust the relief and complexion together."
        }
        return nil
    }
}

/// Quick portrait review on a disposable scene. Keep the artist's lights,
/// exposure and grade, including when the same command is used for Apply.
public enum StudioPortraitFilm {
    public static func preview(in scene: DocumentSnapshot, portrait: ObjectID) throws -> DocumentSnapshot {
        guard PortraitProportions(in: scene, portrait: portrait) != nil else {
            throw PolyCoreError.invalidOperation("Choose a fitted portrait on its Studio body for Film preview.")
        }
        var copy = scene
        copy.environment.postProcess.toneMapper = .agx
        copy.environment.postProcess.fxaaEnabled = true
        return copy
    }
}
