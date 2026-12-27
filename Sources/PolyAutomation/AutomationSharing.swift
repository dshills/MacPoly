import Foundation
import PolyCore

/// Commands of `AutomationRegistry` that set the same values on many objects, and that arrange the scene list.
/// Objects without the setting are left alone and named in `skipped`.
enum AutomationSharing {
    typealias Action = AutomationRegistry.Action
    typealias Outcome = AutomationAuthoring.Outcome

    static let fields: [String: Set<String>] = [
        "objects.set": ["ids", "visible", "renderVisible", "locked", "part", "settings"],
        "objects.material": ["ids", "slot", "materialID", "settings"],
        "objects.modifier": ["ids", "kind", "index", "enabled", "settings"],
        "scene.arrange": ["ids", "collectionIDs", "place", "toObjectID", "toCollectionID"]
    ]

    /// Nil when the command belongs to someone else.
    static func perform(_ a: Action, scene: DocumentSnapshot) throws -> Outcome? {
        func fail(_ message: String) -> AutomationError { AutomationError("\(a.op): \(message)") }
        func objects() throws -> [ObjectID] {
            guard let ids = a.ids, (1...65536).contains(ids.count), Set(ids).count == ids.count, ids.allSatisfy({ scene.objects[$0] != nil }) else {
                throw fail("'ids' must name existing objects, each one once.")
            }
            return ids
        }
        /// One command for each object that has the setting. `free` objects get unlocked first.
        func each(_ ids: [ObjectID], missing: String, free: Bool = false, _ edit: (ObjectID, SceneObject) throws -> [DocumentCommand]?) throws -> (edits: [DocumentCommand], output: [String: Any]) {
            var edits: [DocumentCommand] = [], changed: [ObjectID] = [], skipped: [ObjectID] = [], locked = false
            for id in ids {
                guard let object = scene.objects[id] else { continue }
                if scene.effectiveLocked(objectID: id), !(free && !scene.collectionChainLocked(object.collectionID)) { skipped.append(id); locked = true; continue }
                guard let more = try edit(id, object) else { skipped.append(id); continue }
                edits += more
                changed.append(id)
            }
            guard !changed.isEmpty else { throw fail(locked ? "every object that has this is locked. Unlock it first." : missing) }
            return (edits, ["ids": changed.map(\.uuidString), "skipped": skipped.map(\.uuidString)])
        }
        func count(_ ids: [ObjectID]) -> String { ids.count == 1 ? "1 Object" : "\(ids.count) Objects" }

        switch a.op {
        case "objects.set":
            let ids = try objects()
            guard a.visible != nil || a.renderVisible != nil || a.locked != nil || a.part != nil else {
                throw fail("name at least one thing to change: 'visible', 'renderVisible', 'locked', or 'part' with 'settings'.")
            }
            guard (a.part == nil) == (a.settings?.isEmpty ?? true) else { throw fail("'part' and 'settings' belong together.") }
            var edits: [DocumentCommand] = [], output: [String: Any] = ["ids": ids.map(\.uuidString), "skipped": [String]()]
            // Unlock before the other changes, and lock after them.
            if a.locked == false { edits.append(.setLocked(objectIDs: ids, locked: false)) }
            if let visible = a.visible { edits.append(.setVisibility(objectIDs: ids, viewportVisible: visible)) }
            if let included = a.renderVisible { edits.append(.setRenderIncluded(objectIDs: ids, renderVisible: included)) }
            if let part = a.part {
                let free = a.locked == false, more: (edits: [DocumentCommand], output: [String: Any])
                switch part {
                case "place":
                    var places: [ObjectID: Transform] = [:]
                    more = try each(ids, missing: "", free: free) { id, _ in places[id] = try place(a.settings, id: id, scene: scene, context: a.op); return [] }
                    edits.append(.transformObjects(transforms: places, label: "Place \(count(ids))"))
                case "light":
                    more = try each(ids, missing: "none of these objects is a light.", free: free) { id, object in
                        guard case .light(let light) = object.kind else { return nil }
                        return [.updateLight(objectID: id, light: try Self.light(light, a.settings, context: a.op))]
                    }
                case "camera":
                    more = try each(ids, missing: "none of these objects is a camera.", free: free) { id, object in
                        guard let camera = object.kind.cameraData else { return nil }
                        return [.updateCamera(objectID: id, camera: try Self.camera(camera, a.settings, context: a.op))]
                    }
                default: throw fail("'part' must be place, light or camera.")
                }
                edits += more.edits
                output = more.output
            }
            if a.locked == true { edits.append(.setLocked(objectIDs: ids, locked: true)) }
            return Outcome(output: output, command: .batch(commands: edits, label: "Change \(count(ids))"))

        case "objects.material":
            let ids = try objects(), slot = a.slot ?? 0
            guard slot >= 0 else { throw fail("'slot' counts from 0.") }
            guard a.materialID != nil || a.settings?.isEmpty == false else { throw fail("give 'materialID', 'settings' or both.") }
            if let id = a.materialID, scene.materials[id] == nil { throw fail("'materialID' must name an existing material.") }
            var done = Set<MaterialID>()
            let result = try each(ids, missing: "none of these objects has \(a.materialID == nil ? "a material in slot \(slot)" : "a material slot \(slot)").") { id, object in
                guard let mesh = object.kind.meshData, slot < max(1, mesh.materialSlots.count) else { return nil }
                var edits: [DocumentCommand] = []
                if let material = a.materialID { edits.append(.assignMaterial(objectID: id, slotIndex: slot, materialID: material)) }
                if let settings = a.settings, !settings.isEmpty {
                    guard let own = a.materialID ?? (mesh.materialSlots.indices.contains(slot) ? mesh.materialSlots[slot] : nil), var material = scene.materials[own] else { return nil }
                    if done.insert(own).inserted {
                        try AutomationAuthoring.configure(&material, settings: settings, context: a.op)
                        edits.append(.updateMaterial(material: material))
                    }
                }
                return edits
            }
            return Outcome(output: result.output, command: .batch(commands: result.edits, label: "Change Material on \(count(ids))"))

        case "objects.modifier":
            let ids = try objects(), place = a.index ?? 0
            guard let kind = a.kind else { throw fail("'kind' must name a modifier, such as bevel.") }
            guard a.enabled != nil || a.settings?.isEmpty == false else { throw fail("give 'enabled', 'settings' or both.") }
            let result = try each(ids, missing: "none of these objects has a \(kind.prefix(64)) modifier\(place == 0 ? "" : " number \(place)").") { id, object in
                let own = (object.kind.meshData?.modifiers ?? []).filter { AutomationModifiers.describe($0.kind).kind == kind }
                guard own.indices.contains(place) else { return nil }
                return [.updateModifier(objectID: id, modifier: try AutomationAuthoring.changed(own[place], enabled: a.enabled, settings: a.settings, host: object, scene: scene, op: a.op))]
            }
            return Outcome(output: result.output, command: .batch(commands: result.edits, label: "Change Modifier on \(count(ids))"))

        case "scene.arrange":
            let ids = try a.ids.map { _ in try objects() } ?? [], folders = a.collectionIDs ?? []
            guard Set(folders).count == folders.count, folders.allSatisfy({ scene.collections[$0] != nil }) else { throw fail("'collectionIDs' must name existing collections, each one once.") }
            guard !ids.isEmpty || !folders.isEmpty else { throw fail("name what to move in 'ids' or 'collectionIDs'.") }
            let target: SceneListItem
            switch (a.toObjectID, a.toCollectionID) {
            case (let id?, nil):
                guard scene.objects[id] != nil else { throw fail("'toObjectID' must name an existing object.") }
                target = .object(id)
            case (nil, let id?):
                guard scene.collections[id] != nil else { throw fail("'toCollectionID' must name an existing collection.") }
                target = .collection(id)
            default: throw fail("give either 'toObjectID' or 'toCollectionID'.")
            }
            let place: SceneListPlace
            switch a.place {
            case "before": place = .before(target)
            case "after": place = .after(target)
            case "inside": place = .inside(target)
            default: throw fail("'place' must be before, after or inside.")
            }
            return Outcome(command: .arrangeScene(items: folders.map { .collection($0) } + ids.map { .object($0) }, place: place))

        default: return nil
        }
    }

    // MARK: Settings

    private static let axes = ["X", "Y", "Z"]

    private static func place(_ settings: [String: AutomationValue]?, id: ObjectID, scene: DocumentSnapshot, context: String) throws -> Transform {
        var s = AutomationSettings(settings, context: context)
        let world = try s.flag("world", false)
        if world, let object = scene.objects[id], object.isAttachedToBone {
            throw AutomationError("\(context): a bone holds “\(object.name)”, so where it is in the world depends on the frame. Leave 'world' out to place it on its bone, or take it off the bone first.")
        }
        var cells = try SharedTransformFields(scene: scene, objects: [id], world: world)
        for (part, name, unit) in [(SharedTransformFields.Part.position, "position", " m"), (.rotation, "rotation", ""), (.scale, "scale", "")] {
            for axis in 0..<3 {
                if let value = try s.optionalNumber(name + axes[axis], in: -1e9...1e9) { cells[part, axis] = "\(value)\(unit)" }
            }
        }
        try s.finish()
        do { return try cells.transforms(in: scene)[id] ?? scene.objects[id]!.transform } catch let error as TransformError {
            throw AutomationError("\(context): \(PolyCoreError.invalidTransform(error).localizedDescription)")
        }
    }

    static func light(_ light: LightData, _ settings: [String: AutomationValue]?, context: String) throws -> LightData {
        var s = AutomationSettings(settings, context: context), next = light
        next.color = try s.vector3("color", light.color, in: 0...1)
        next.intensity = try s.number("intensity", light.intensity, in: 0...1e9)
        next.castsShadows = try s.flag("castsShadows", light.castsShadows)
        // Zero takes the limit away.
        if let range = try s.optionalNumber("range", in: 0...1e6) { next.range = range == 0 ? nil : range }
        let inner = try s.optionalNumber("innerCone", in: 0...90), outer = try s.optionalNumber("outerCone", in: 0.1...90)
        let width = try s.optionalNumber("width", in: 0.001...1e4), height = try s.optionalNumber("height", in: 0.001...1e4)
        try s.finish()
        if inner != nil || outer != nil, case .spot(let a, let b) = light.kind {
            let cone = outer ?? b
            next.kind = .spot(innerConeDegrees: min(inner ?? a, cone), outerConeDegrees: cone)
        }
        if width != nil || height != nil, case .area(let a, let b) = light.kind { next.kind = .area(width: width ?? a, height: height ?? b) }
        return next
    }

    static func camera(_ camera: CameraData, _ settings: [String: AutomationValue]?, context: String) throws -> CameraData {
        var s = AutomationSettings(settings, context: context), next = camera
        if let lens = try s.optionalNumber("focalLength", in: 1...10_000) { next.projection = .perspective(focalLengthMM: lens) }
        // Without perspective, as wide as this in meters.
        if let width = try s.optionalNumber("orthographicWidth", in: 0.001...1e6) { next.projection = .orthographic(width: width) }
        next.optics.sensorWidthMM = try s.number("sensorWidth", camera.optics.sensorWidthMM, in: CameraOptics.sensorRange)
        next.optics.sensorHeightMM = try s.number("sensorHeight", camera.optics.sensorHeightMM, in: CameraOptics.sensorRange)
        next.optics.shiftX = try s.number("shiftRight", camera.optics.shiftX, in: CameraOptics.shiftRange)
        next.optics.shiftY = try s.number("shiftUp", camera.optics.shiftY, in: CameraOptics.shiftRange)
        next.optics.squeeze = try s.number("squeeze", camera.optics.squeeze, in: CameraOptics.squeezeRange)
        let blur = try s.flag("blur", camera.optics.focus?.isEnabled ?? false), stop = try s.optionalNumber("fStop", in: CameraFocus.fStopRange)
        if stop != nil || blur != (camera.optics.focus?.isEnabled ?? false) {
            var focus = camera.optics.focus ?? CameraFocus()
            focus.isEnabled = blur
            if let stop { focus.fStop = stop }
            next.optics.focus = focus
        }
        try s.finish()
        return next
    }
}
