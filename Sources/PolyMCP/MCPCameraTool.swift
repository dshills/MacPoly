import Foundation
import PolyCore
import PolyEvaluation
import simd

extension MCPToolRegistry {
    static let cameraSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "camera_edit",
                description: "Change one camera's lens, sensor, focus or guides, or inspect it. Use it to frame a shot or blur a background. Only what you pass changes.",
                inputSchema: S.object(properties: [
                    "action": S.string("set changes the camera. inspect only reports it.", enumValues: ["set", "inspect"]),
                    "camera": S.string("Camera name or UUID."),
                    "focalLength": S.number("Lens in millimeters. Switches a camera without perspective to one with perspective."),
                    "sensorWidth": S.number("Sensor width in millimeters, 1 to 1000. Full frame is 36."),
                    "sensorHeight": S.number("Sensor height in millimeters, 1 to 1000. Full frame is 24."),
                    "sensorFit": S.string("The side of the picture that the sensor spans. automatic is the longer side.", enumValues: SensorFit.allCases.map(\.rawValue)),
                    "shiftRight": S.number("Lens shift, as a part of the side that the sensor spans. -10 to 10."),
                    "shiftUp": S.number("Lens shift upward. Keeps tall buildings upright. -10 to 10."),
                    "squeeze": S.number("Squeeze of a wide-screen (anamorphic) lens, 0.1 to 10. 2 shows twice the width of the sensor. 1 is an ordinary lens."),
                    "blur": S.boolean("Blur what is out of focus. Shows in Realistic pictures."),
                    "focusObject": .object(["type": .array([.string("string"), .string("null")]),
                                            "description": .string("Object name or UUID that stays sharp as it moves. null keeps the present distance.")]),
                    "focusPoint": S.vec3("A world position to keep sharp. With focusObject the point moves with that object."),
                    "focusDistance": S.number("Meters in front of the camera, at least 0.05. Do not combine with focusObject or focusPoint."),
                    "fStop": S.number("0.1 to 1024. Smaller blurs more. Portraits use about 1.8."),
                    "guides": S.array(items: S.string("Guide", enumValues: CameraGuide.allCases.map(\.rawValue)),
                                      description: "Lines in the camera view. Replaces the present ones. They never show in renders."),
                    "moveWithView": S.boolean("The camera follows orbiting and panning while the app looks through it.")
                ], required: ["action", "camera"]))
        ]
    }()
}

extension MCPToolRegistry {
    func handleCameraEdit(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_CAMERA", message: message) }
        let known = MCPToolRegistry.cameraSchemas[0].inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        if let stray = args.keys.sorted().first(where: { known[$0] == nil }) {
            throw fail("camera_edit has no setting '\(stray)'. Its settings are \(known.keys.sorted().joined(separator: ", ")).")
        }
        func number(_ key: String) throws -> Double? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.doubleValue, value.isFinite else { throw fail("Give '\(key)' as a number.") }
            return value
        }
        func flag(_ key: String) throws -> Bool? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.boolValue else { throw fail("Give '\(key)' as true or false.") }
            return value
        }
        let snapshot = await host.readSnapshot()
        let object = try resolveObject(try requireString("camera", in: args), in: snapshot)
        guard case .camera(var camera) = object.kind else { throw fail("“\(object.name)” is not a camera. Choose a camera from the scene.") }
        switch try requireString("action", in: args) {
        case "inspect": return .json(Self.cameraReport(object, camera))
        case "set": break
        default: throw fail("Choose set or inspect as the action.")
        }
        guard args.count > 2 else { throw fail("Pass at least one setting to change, such as focalLength or focusObject.") }

        if let value = try number("focalLength") { camera.projection = .perspective(focalLengthMM: value) }
        if let value = try number("sensorWidth") { camera.optics.sensorWidthMM = value }
        if let value = try number("sensorHeight") { camera.optics.sensorHeightMM = value }
        if let raw = args["sensorFit"] {
            guard let fit = raw.stringValue.flatMap(SensorFit.init(rawValue:)) else { throw fail("Choose automatic, horizontal or vertical as sensorFit.") }
            camera.optics.fit = fit
        }
        if let value = try number("shiftRight") { camera.optics.shiftX = value }
        if let value = try number("shiftUp") { camera.optics.shiftY = value }
        if let value = try number("squeeze") { camera.optics.squeeze = value }
        if let value = try flag("moveWithView") { camera.lockedToView = value }
        if let raw = args["guides"] {
            let guides = raw.arrayValue?.map { $0.stringValue.flatMap(CameraGuide.init(rawValue:)) }
            guard let guides, !guides.contains(nil) else {
                throw fail("Give 'guides' as a list of \(CameraGuide.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            camera.viewfinder.guides = Set(guides.compactMap { $0 })
        }

        let packet = renderEngine.evaluator.evaluate(snapshot: snapshot, tick: 0, quality: .viewport)
        let world = packet.worldMatrices
        func distance(to point: SIMD3<Double>) throws -> Double {
            guard let eye = world[object.id] else { throw fail("The camera has no position. Check that it belongs to the current scene.") }
            let back = simd_normalize(SIMD3(eye.columns.2.x, eye.columns.2.y, eye.columns.2.z))
            let value = simd_dot(SIMD3(eye.columns.3.x, eye.columns.3.y, eye.columns.3.z) - point, back)
            guard value >= CameraFocus.distanceRange.lowerBound else { throw fail("That is behind the camera. Turn the camera toward it first.") }
            return value
        }
        let setsFocus = ["blur", "focusObject", "focusPoint", "focusDistance", "fStop"].contains { args[$0] != nil }
        if setsFocus {
            guard args["focusDistance"] == nil || (args["focusPoint"] == nil && (args["focusObject"] == nil || args["focusObject"] == .null)) else {
                throw fail("Use focusDistance on its own, or focusObject and focusPoint.")
            }
            var focus = camera.optics.focus ?? CameraFocus()
            focus.isEnabled = try flag("blur") ?? true
            let now = CameraOptics.evaluated(camera.optics, of: object.id, pose: packet.evaluatedPose, worldMatrices: world).focus?.distance
            if let value = try number("focusDistance") {
                (focus.distance, focus.objectID, focus.localPoint) = (value, nil, .zero)
            }
            if args["focusObject"] == .null { (focus.objectID, focus.localPoint, focus.distance) = (nil, .zero, now ?? focus.distance) }
            var point: SIMD3<Double>?
            if let raw = args["focusPoint"] {
                guard let value = raw.vec3Value, value.isFinite else { throw fail("Give 'focusPoint' as [x, y, z].") }
                point = value
                (focus.objectID, focus.localPoint) = (nil, .zero)
                focus.distance = try distance(to: value)
            }
            if let raw = args["focusObject"], raw != .null {
                guard let name = raw.stringValue else { throw fail("Give 'focusObject' as a name.") }
                let target = try resolveObject(name, in: snapshot)
                guard target.id != object.id else { throw fail("Choose another object to focus on.") }
                guard let matrix = world[target.id] else { throw fail("“\(target.name)” is not in the current scene.") }
                focus.objectID = target.id
                if let point, abs(matrix.determinant) > 1e-12 {
                    let local = matrix.inverse * SIMD4(point, 1)
                    focus.localPoint = SIMD3(local.x, local.y, local.z)
                } else {
                    focus.localPoint = .zero
                    focus.distance = try distance(to: SIMD3(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z))
                }
            }
            if let value = try number("fStop") { focus.fStop = value }
            camera.optics.focus = focus
        }
        _ = try await host.applyCommand(.updateCamera(objectID: object.id, camera: camera), label: "Edit Camera")
        return .json(Self.cameraReport(object, camera))
    }

    private static func cameraReport(_ object: SceneObject, _ camera: CameraData) -> JSONValue {
        let optics = camera.optics
        var value: [String: JSONValue] = [
            "camera": .string(object.name), "id": .string(object.id.uuidString),
            "sensor": .array([.double(optics.sensorWidthMM), .double(optics.sensorHeightMM)]), "sensorFit": .string(optics.fit.rawValue),
            "shift": .array([.double(optics.shiftX), .double(optics.shiftY)]), "squeeze": .double(optics.squeeze), "moveWithView": .bool(camera.lockedToView),
            "guides": .array(CameraGuide.allCases.filter(camera.viewfinder.guides.contains).map { .string($0.rawValue) }),
            "backgrounds": .int(Int64(camera.viewfinder.backdrops.count))
        ]
        switch camera.projection {
        case .perspective(let length): value["focalLength"] = .double(length)
        case .orthographic(let width): value["width"] = .double(width)
        }
        if let focus = optics.focus {
            value["blur"] = .bool(focus.isEnabled)
            value["fStop"] = .double(focus.fStop)
            value["focusDistance"] = .double(focus.distance)
            if let id = focus.objectID { value["focusObject"] = .string(id.uuidString) }
        }
        return .object(value)
    }
}
