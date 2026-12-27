import Foundation
import PolyCore
import simd

/// Commands of `AutomationRegistry` for lights and cameras. Both are objects like any other: they can be moved, renamed and put under a parent.
enum AutomationStage {
    typealias Action = AutomationRegistry.Action
    typealias Outcome = AutomationAuthoring.Outcome

    static let fields: [String: Set<String>] = [
        "light.add": ["id", "name", "kind", "translation", "lookAt", "settings"], "light.set": ["id", "settings"],
        "camera.add": ["id", "name", "translation", "lookAt", "active", "settings"], "camera.set": ["id", "active", "settings"],
        "object.lookAt": ["id", "lookAt"]
    ]

    static let lightKinds = ["directional", "point", "spot", "area"]

    /// A light with the strength the light tool starts with.
    static func light(_ kind: String) -> LightData? {
        switch kind {
        case "directional": LightData(kind: .directional, intensity: 5, castsShadows: true)
        case "point": LightData(kind: .point, intensity: 50, castsShadows: false)
        case "spot": LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 35), intensity: 80, castsShadows: false)
        case "area": LightData(kind: .area(width: 2, height: 1.5), intensity: 18, castsShadows: true)
        default: nil
        }
    }

    /// Nil when the command belongs to someone else.
    static func perform(_ a: Action, scene: DocumentSnapshot) throws -> Outcome? {
        func fail(_ message: String) -> AutomationError { AutomationError("\(a.op): \(message)") }
        func point(_ values: [Double]?, _ field: String) throws -> SIMD3<Double>? {
            try values.map {
                guard $0.count == 3, $0.allSatisfy(\.isFinite) else { throw fail("'\(field)' must be 3 numbers: x, y, z.") }
                return SIMD3($0[0], $0[1], $0[2])
            }
        }
        func object() throws -> SceneObject {
            guard let id = a.id, let object = scene.objects[id] else { throw fail("'id' must name an existing object.") }
            return object
        }
        /// Without a point to look at, it looks at the middle of the scene.
        func made(_ kind: ObjectKind, from start: SIMD3<Double>) throws -> SceneObject {
            guard let id = a.id, scene.objects[id] == nil else { throw fail("'id' must be a new UUID.") }
            let place = try point(a.translation, "translation") ?? start, name = freeName(try AutomationRegistry.name(a.name), among: scene.objects.values.lazy.map(\.name))
            return SceneObject(id: id, name: name, collectionID: scene.rootCollectionID, childOrder: scene.objectOrder.count,
                               transform: CameraMath.cameraWorldTransform(eye: place, target: try point(a.lookAt, "lookAt") ?? .zero), kind: kind)
        }

        switch a.op {
        case "light.add":
            guard let start = a.kind.flatMap(Self.light) else { throw fail("'kind' must be \(lightKinds.dropLast().joined(separator: ", ")) or \(lightKinds.last!).") }
            let light = try made(.light(AutomationSharing.light(scene.asNewLight(start), a.settings, context: a.op)), from: [4, 6, 4])
            return Outcome(output: ["id": light.id.uuidString, "name": light.name], command: .addObject(object: light))

        case "light.set":
            let object = try object()
            guard case .light(let light) = object.kind else { throw fail("“\(object.name)” is not a light.") }
            guard a.settings?.isEmpty == false else { throw fail("name at least one setting to change.") }
            return Outcome(command: .updateLight(objectID: object.id, light: try AutomationSharing.light(light, a.settings, context: a.op)))

        case "camera.add":
            let camera = try made(.camera(AutomationSharing.camera(CameraData(), a.settings, context: a.op)), from: [4, 3, 6])
            var edits = [DocumentCommand.addObject(object: camera)]
            if a.active ?? true { edits.append(.setActiveCamera(camera.id)) }
            return Outcome(output: ["id": camera.id.uuidString, "name": camera.name], command: .batch(commands: edits, label: "Add Camera"))

        case "camera.set":
            let object = try object()
            guard let camera = object.kind.cameraData else { throw fail("“\(object.name)” is not a camera.") }
            guard a.settings?.isEmpty == false || a.active != nil else { throw fail("name at least one setting to change, or 'active'.") }
            var edits = [DocumentCommand]()
            if a.settings?.isEmpty == false { edits.append(.updateCamera(objectID: object.id, camera: try AutomationSharing.camera(camera, a.settings, context: a.op))) }
            if a.active == true { edits.append(.setActiveCamera(object.id)) }
            if a.active == false, scene.renderSettings.activeCameraID == object.id { edits.append(.setActiveCamera(nil)) }
            return Outcome(command: edits.isEmpty ? nil : .batch(commands: edits, label: "Change Camera"))

        case "object.lookAt":
            let object = try object()
            guard var target = try point(a.lookAt, "lookAt") else { throw fail("'lookAt' is missing.") }
            var transform = object.transform, up = SIMD3<Double>(0, 1, 0)
            // Turning happens inside the parent.
            if let parent = object.parentID {
                let inside = scene.worldMatrix(objectID: parent).inverse
                func moved(_ v: SIMD3<Double>, _ w: Double) -> SIMD3<Double> { let v = inside * SIMD4(v, w); return [v.x, v.y, v.z] }
                (target, up) = (moved(target, 1), moved(up, 0))
            }
            guard target.isFinite, up.isFinite, simd_distance(target, transform.translation) > 1e-9 else { throw fail("'lookAt' must be away from the object itself.") }
            transform.rotation = CameraMath.cameraWorldTransform(eye: transform.translation, target: target, up: up).rotation
            return Outcome(command: .setTransform(objectID: object.id, transform: try transform.normalized()))

        default: return nil
        }
    }
}
