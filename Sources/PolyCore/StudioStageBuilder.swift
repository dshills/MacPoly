import CryptoKit
import Foundation
import simd

// MARK: - V2.2 One-Click Auto Studio Stage (Cyclorama + 3-Point Softboxes + Hero Camera + Cinema Post-FX)

public enum StudioStageStyle: String, CaseIterable, Codable, Sendable, Hashable {
    case brightProduct   // Clean Apple-style white/light-gray seamless sweep + crisp softboxes
    case darkDramatic    // Deep charcoal cyclorama + high-contrast warm key & cool cyan rim
    case warmGallery     // Warm limestone cyclorama + golden gallery key/fill
}

public struct StudioStagePlan: Sendable {
    public let subjectCenter: SIMD3<Double>
    public let subjectRadius: Double
    public let focusDistance: Double
    public let cycloramaObject: SceneObject
    public let cycloramaMesh: MeshHandle
    public let cycloramaMaterial: MaterialResource
    public let lights: [SceneObject]
    public let heroCamera: SceneObject
    public let environment: EnvironmentSettings
    public let replacedObjectIDs: [ObjectID]
}

public enum StudioStageBuilder {
    public static let objectNamePrefix = "StudioStage_"

    /// Computes exact subject bounds and generates a complete museum-grade photography stage:
    /// seamless cyclorama backdrop, 3-point Rect Area Softboxes (Key/Fill/Rim), hero 3/4 camera, and Cinema Post-FX.
    public static func buildPlan(
        for snapshot: DocumentSnapshot,
        style: StudioStageStyle = .brightProduct,
        includeCyclorama: Bool = true
    ) throws -> StudioStagePlan {
        // 1. Compute combined world bounds of all non-StudioStage visible mesh objects
        var bMin = SIMD3<Double>(repeating: Double.greatestFiniteMagnitude)
        var bMax = SIMD3<Double>(repeating: -Double.greatestFiniteMagnitude)
        var foundSubject = false
        let previousStageIDs = try owned(snapshot)

        for oid in snapshot.objectOrder {
            guard let obj = snapshot.objects[oid] else { continue }
            if previousStageIDs.contains(oid) {
                continue
            }
            guard obj.viewportVisible,
                  case .mesh(let mData) = obj.kind,
                  let mesh = snapshot.meshes[mData.meshID],
                  mesh.bounds.isValid else { continue }
            let wm = snapshot.worldMatrix(objectID: oid)
            let lo = mesh.bounds.min
            let hi = mesh.bounds.max
            let corners = [
                SIMD3<Double>(lo.x, lo.y, lo.z), SIMD3<Double>(hi.x, lo.y, lo.z),
                SIMD3<Double>(lo.x, hi.y, lo.z), SIMD3<Double>(hi.x, hi.y, lo.z),
                SIMD3<Double>(lo.x, lo.y, hi.z), SIMD3<Double>(hi.x, lo.y, hi.z),
                SIMD3<Double>(lo.x, hi.y, hi.z), SIMD3<Double>(hi.x, hi.y, hi.z)
            ]
            for c in corners {
                let wp4 = wm * SIMD4<Double>(c.x, c.y, c.z, 1.0)
                let wp = SIMD3<Double>(wp4.x, wp4.y, wp4.z)
                bMin = simd_min(bMin, wp)
                bMax = simd_max(bMax, wp)
            }
            foundSubject = true
        }

        if !foundSubject {
            bMin = SIMD3<Double>(-1, 0, -1)
            bMax = SIMD3<Double>(1, 2, 1)
        }

        let center = (bMin + bMax) * 0.5
        let extent = bMax - bMin
        let radius = max(0.75, simd_length(extent) * 0.5)
        let floorY = bMin.y - 0.002

        // 2. Style palette
        let cycColor: SIMD4<Double>
        let bgColor: SIMD3<Double>
        let keyColor: SIMD3<Double>
        let fillColor: SIMD3<Double>
        let rimColor: SIMD3<Double>
        let keyScale: Double
        let fillScale: Double
        let rimScale: Double
        let ambient: Double

        switch style {
        case .brightProduct:
            cycColor = SIMD4<Double>(0.78, 0.80, 0.83, 1.0)
            bgColor = SIMD3<Double>(0.76, 0.78, 0.82)
            keyColor = SIMD3<Double>(1.0, 0.98, 0.95)
            fillColor = SIMD3<Double>(0.86, 0.92, 1.0)
            rimColor = SIMD3<Double>(1.0, 0.99, 0.97)
            keyScale = 1.0
            fillScale = 0.42
            rimScale = 0.58
            ambient = 0.28
        case .darkDramatic:
            cycColor = SIMD4<Double>(0.025, 0.028, 0.036, 1.0)
            bgColor = SIMD3<Double>(0.012, 0.015, 0.022)
            keyColor = SIMD3<Double>(1.0, 0.90, 0.76)
            fillColor = SIMD3<Double>(0.32, 0.62, 1.0)
            rimColor = SIMD3<Double>(0.82, 0.94, 1.0)
            keyScale = 0.95
            fillScale = 0.22
            rimScale = 0.85
            ambient = 0.07
        case .warmGallery:
            cycColor = SIMD4<Double>(0.68, 0.64, 0.58, 1.0)
            bgColor = SIMD3<Double>(0.58, 0.54, 0.48)
            keyColor = SIMD3<Double>(1.0, 0.92, 0.80)
            fillColor = SIMD3<Double>(0.90, 0.94, 1.0)
            rimColor = SIMD3<Double>(1.0, 0.95, 0.86)
            keyScale = 1.0
            fillScale = 0.36
            rimScale = 0.62
            ambient = 0.22
        }

        // 3. Cyclorama backdrop scaled generously to the subject
        let cycMeshID = MeshID()
        let cycMesh = try ParametricMeshGenerators.studioCyclorama(
            id: cycMeshID,
            width: radius * 14.0,
            depth: radius * 12.0,
            height: radius * 8.0,
            curveRadius: radius * 2.2,
            curveSegments: 12
        )
        let cycMat = MaterialResource(
            name: "\(objectNamePrefix)CycloramaMat",
            baseColorFactor: cycColor,
            metallicFactor: 0.0,
            roughnessFactor: 0.88,
            doubleSided: true
        )
        let cycObj = SceneObject(
            id: stageID(snapshot, .backdrop),
            name: "\(objectNamePrefix)Cyclorama",
            collectionID: snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(center.x, floorY, center.z)),
            viewportVisible: includeCyclorama,
            renderVisible: includeCyclorama,
            kind: .mesh(MeshObjectData(meshID: cycMeshID, materialSlots: [cycMat.id]))
        )

        // 4. Calibrated 3-Point Physical Rect Area Softbox Rig
        // Because softbox dimensions (softW, softH) and distance (distKey) both scale linearly with subject radius,
        // the solid angle (softW * softH / distKey²) is scale-invariant! Thus a constant physical intensity
        // delivers identical, properly exposed lighting from 2cm jewelry up to 50m architectural pavilions.
        let distKey = radius * 3.1
        let baseIntensity = 10.5
        let softW = radius * 1.9
        let softH = radius * 1.35

        let keyPos = center + SIMD3<Double>(distKey * 0.72, distKey * 0.76, distKey * 0.68)
        let fillPos = center + SIMD3<Double>(-distKey * 0.85, distKey * 0.42, distKey * 0.55)
        let rimPos = center + SIMD3<Double>(-distKey * 0.28, distKey * 0.90, -distKey * 0.82)

        let keyLight = SceneObject(
            id: stageID(snapshot, .key),
            name: "\(objectNamePrefix)KeySoftbox",
            collectionID: snapshot.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: keyPos, target: center),
            kind: .light(LightData(
                kind: .area(width: softW, height: softH),
                color: keyColor,
                intensity: baseIntensity * keyScale,
                castsShadows: true
            ))
        )
        let fillLight = SceneObject(
            id: stageID(snapshot, .fill),
            name: "\(objectNamePrefix)FillSoftbox",
            collectionID: snapshot.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: fillPos, target: center),
            kind: .light(LightData(
                kind: .area(width: softW * 1.2, height: softH * 1.1),
                color: fillColor,
                intensity: baseIntensity * fillScale,
                castsShadows: false
            ))
        )
        let rimLight = SceneObject(
            id: stageID(snapshot, .rim),
            name: "\(objectNamePrefix)RimSoftbox",
            collectionID: snapshot.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: rimPos, target: center),
            kind: .light(LightData(
                kind: .area(width: softW * 1.4, height: softH * 0.65),
                color: rimColor,
                intensity: baseIntensity * rimScale,
                castsShadows: false
            ))
        )

        // 5. Auto-framed 50mm Hero 3/4 Camera
        let camDist = radius * 3.25
        let camEye = center + SIMD3<Double>(camDist * 0.52, camDist * 0.34, camDist * 0.88)
        let focusDist = simd_length(center - camEye)
        let heroCam = SceneObject(
            id: stageID(snapshot, .camera),
            name: "\(objectNamePrefix)HeroCamera",
            collectionID: snapshot.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: camEye, target: center),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 50.0), nearClip: max(0.02, radius * 0.01), farClip: max(500.0, radius * 120.0)))
        )

        var env = snapshot.environment
        env.preset = (style == .darkDramatic) ? .keyFillRim : .studio
        env.backgroundColor = bgColor
        env.ambientIntensity = ambient
        env.exposureStops = 0.0
        env.postProcess = .studioCinema

        return StudioStagePlan(
            subjectCenter: center,
            subjectRadius: radius,
            focusDistance: focusDist,
            cycloramaObject: cycObj,
            cycloramaMesh: cycMesh,
            cycloramaMaterial: cycMat,
            lights: [keyLight, fillLight, rimLight],
            heroCamera: heroCam,
            environment: env,
            replacedObjectIDs: previousStageIDs
        )
    }

    /// Builds a single atomic, undoable `DocumentCommand.batch` that installs the complete Studio Stage
    /// (replacing its own objects, adding cyclorama, 3-point Rect Area Softboxes,
    /// Hero Camera, environment + Cinema Post-FX, and Path Tracer focus distance).
    public static func makeAtomicCommand(
        for snapshot: DocumentSnapshot,
        style: StudioStageStyle = .brightProduct,
        includeCyclorama: Bool = true
    ) throws -> (command: DocumentCommand, plan: StudioStagePlan) {
        let plan = try buildPlan(for: snapshot, style: style, includeCyclorama: includeCyclorama)
        var cmds: [DocumentCommand] = []
        if !plan.replacedObjectIDs.isEmpty {
            cmds.append(.deleteObjects(objectIDs: plan.replacedObjectIDs, keepChildren: true))
        }
        cmds.append(.createMaterial(material: plan.cycloramaMaterial))
        cmds.append(.addObject(object: plan.cycloramaObject, mesh: plan.cycloramaMesh, meshName: "\(objectNamePrefix)CycloramaMesh"))
        for light in plan.lights {
            cmds.append(.addObject(object: light, mesh: nil, meshName: nil))
        }
        cmds.append(.addObject(object: plan.heroCamera, mesh: nil, meshName: nil))
        cmds.append(.setActiveCamera(plan.heroCamera.id))
        cmds.append(.updateEnvironment(plan.environment))
        return (.batch(commands: cmds, label: "Set Up Photo Studio"), plan)
    }
}

public enum PortraitView: String, CaseIterable, Sendable {
    case front, threeQuarter, profile

    public var title: String {
        switch self {
        case .front: "Front"
        case .threeQuarter: "Three-quarter"
        case .profile: "Profile"
        }
    }

    var angle: Double {
        switch self {
        case .front: 0
        case .threeQuarter: -37
        case .profile: -90
        }
    }
}

public struct PortraitStagePlan: Sendable {
    public let command: DocumentCommand
    public let camera: SceneObject
    public let lights: [SceneObject]
    public let focusTarget: ObjectID
    public let distance: Double
    public let muted: [ObjectID]
    public let replaced: [ObjectID]
    public static let lensNote =
        "85 mm · f/5.6 · 4:5. A render override takes priority over the camera aperture or focus."
}

extension StudioStageBuilder {
    // A root collection persists across package round trips. Names can change,
    // and copies made by the user acquire fresh IDs. Never claim legacy names.
    private enum Role: String, CaseIterable { case backdrop, key, fill, rim, camera }
    private static func stageID(_ doc: DocumentSnapshot, _ role: Role) -> ObjectID {
        let label = "MacPoly.StudioStage.1." + role.rawValue
        let digest = SHA256.hash(data: Data(doc.rootCollectionID.bytes16 + Array(label.utf8)))
        return ObjectID(bytes16: Array(digest.prefix(16)))
    }

    private static func owned(_ doc: DocumentSnapshot) throws -> [ObjectID] {
        guard !doc.collectionChainLocked(doc.rootCollectionID) else {
            throw PolyCoreError.invalidOperation("Unlock the root collection before staging.")
        }
        var found: [ObjectID] = []
        for role in Role.allCases {
            let id = stageID(doc, role)
            guard let obj = doc.objects[id] else { continue }
            switch (role, obj.kind) {
            case (.backdrop, .mesh), (.camera, .camera), (.key, .light), (.fill, .light), (.rim, .light): break
            default:
                throw PolyCoreError.invalidOperation(
                    "A studio object has been converted. Move it to a copy before restaging.")
            }
            guard !doc.effectiveLocked(objectID: id) else {
                throw PolyCoreError.invalidOperation("Unlock \(obj.name) before restaging.")
            }
            found.append(id)
        }
        return found
    }

    /// Frame the head and its descendants in their authored pose. The caller
    /// supplies full modifier evaluation so Core does not import PolyEvaluation.
    public static func portrait(
        for doc: DocumentSnapshot, subject: ObjectID, leftEye: ObjectID, rightEye: ObjectID,
        view: PortraitView, rimLit: Bool, muteOtherLights: Bool,
        evaluate: (MeshHandle, [ModifierSpec]) throws -> MeshHandle
    ) throws -> PortraitStagePlan {
        typealias V = SIMD3<Double>
        let old = try owned(doc)
        let targets = [subject, leftEye, rightEye]
        guard Set(targets).count == 3, targets.allSatisfy({ doc.objects[$0] != nil && !old.contains($0) }),
            let head = doc.objects[subject], head.kind.meshData != nil,
            doc.effectiveRenderVisible(objectID: subject)
        else { throw PolyCoreError.invalidOperation("Choose a renderable head mesh and two distinct eye targets.") }
        let a = doc.worldMatrix(objectID: leftEye).transformPoint(.zero)
        let b = doc.worldMatrix(objectID: rightEye).transformPoint(.zero)
        let origin = (a + b) * 0.5
        let span = simd_distance(a, b)
        let basis = doc.worldMatrix(objectID: subject)
        guard span.isFinite, span > 0.001,
            let up = basis.transformDirection([0, 1, 0]).normalized(),
            let lateral = simd_cross(up, basis.transformDirection([0, 0, 1])).normalized()
        else { throw PolyCoreError.invalidOperation("Separate the eye targets and check the head scale.") }
        let forward = simd_cross(lateral, up)
        let angle = view.angle * Double.pi / 180
        let z = forward * cos(angle) + lateral * sin(angle)
        let x = simd_cross(up, z)

        let optics = CameraOptics(fit: .horizontal)
        let aspect = 4.0 / 5
        let slopeX = 0.89 * optics.horizontalSpanMM(aspectRatio: aspect) / 170
        let slopeY = slopeX / aspect
        // Each sample limits both sides of the permitted camera-center interval.
        // The first distance at which the intervals overlap gives a tight
        // perspective fit. Include strand children and their tube radii.
        var support = SIMD4<Double>(repeating: -.infinity)
        var scaleTop = 0.0
        func include(_ p: V, radius: Double) {
            let v = p - origin
            let u = simd_dot(x, v)
            let h = simd_dot(up, v)
            let depth = simd_dot(z, v) + radius
            scaleTop = max(scaleTop, h)
            let bounds = SIMD4(
                (u + radius) / slopeX, (-u + radius) / slopeX, (h + radius) / slopeY, (-h + radius) / slopeY)
            support = simd_max(support, bounds + SIMD4(repeating: depth))
        }
        include(a, radius: 0)
        include(b, radius: 0)
        var count = 0
        for id in [subject] + doc.descendantObjectIDs(of: subject) where doc.effectiveRenderVisible(objectID: id) {
            guard let data = doc.objects[id]?.kind.meshData, let base = doc.meshes[data.meshID] else { continue }
            let mesh = try evaluate(base, data.modifiers)
            let world = doc.worldMatrix(objectID: id)
            for vertex in mesh.vertices {
                let p = world.transformPoint(V(pgVec3d: vertex.position))
                // Exclude shoulders on a bust. Keep all groom tips below the chin.
                if simd_dot(p - origin, up) >= -2.35 * span {
                    include(p, radius: 0)
                    count += 1
                }
            }
            if let groom = doc.grooms[id] {
                let scale = max(
                    simd_length(world.columns.0), simd_length(world.columns.1), simd_length(world.columns.2))
                for strand in try groom.deformed(on: mesh) {
                    for point in strand.points {
                        include(world.transformPoint(point), radius: strand.radius * scale)
                    }
                }
            }
        }
        // Leave space ahead of the face without sacrificing the rear hair margin.
        let lead = view == .front ? 0.0 : span * (view == .profile ? 0.38 : 0.16)
        support.x += lead / slopeX
        let dist = 0.5 * max(support.x + support.y, support.z + support.w)
        let aim =
            origin + x * ((support.x - support.y) * 0.5 * slopeX) + up * ((support.z - support.w) * 0.5 * slopeY)
        let eye = aim + z * dist
        let da = simd_dot(eye - a, z)
        let db = simd_dot(eye - b, z)
        let target = da <= db ? leftEye : rightEye
        let distance = min(da, db)
        guard count > 0, CameraFocus.distanceRange.contains(distance), dist.isFinite else {
            throw PolyCoreError.invalidOperation("The head and eye targets cannot be framed at this scale.")
        }
        var lens = optics
        lens.focus = CameraFocus(distance: distance, objectID: target, fStop: 5.6)
        let camera = SceneObject(
            id: stageID(doc, .camera), name: "Portrait Camera", collectionID: doc.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: eye, target: aim, up: up),
            kind: .camera(
                CameraData(
                    projection: .perspective(focalLengthMM: 85), nearClip: min(0.01, distance / 10),
                    farClip: max(500, dist * 8), optics: lens)))
        let size = span / 0.063
        func softbox(_ role: Role, _ name: String, _ offset: V, _ w: Double, _ h: Double, _ power: Double, _ to: V)
            -> SceneObject
        {
            let pos = to + (x * offset.x + up * offset.y + z * offset.z) * size
            return SceneObject(
                id: stageID(doc, role), name: name, collectionID: doc.rootCollectionID,
                transform: CameraMath.cameraWorldTransform(eye: pos, target: to, up: up),
                kind: .light(
                    LightData(
                        kind: .area(width: w * size, height: h * size), color: .one, intensity: power,
                        castsShadows: true)))
        }
        let face = origin - up * (span * 0.31)
        let crown = origin + up * (scaleTop * 0.78) - forward * span
        // Keep the key on the facial side as the camera turns toward the ear.
        let side = view == .front ? -1.0 : 1.0
        let lights = [
            softbox(.key, "Portrait Key", [side * 0.54, 0.27, 0.54], 0.58, 0.70, 8.0, face),
            softbox(.fill, "Portrait Fill", [-side * 0.54, 0.27, 0.54], 0.58, 0.70, 2.0, face),
            softbox(.rim, "Portrait Rim", [-side * 0.32, 0.40, -0.47], 0.21, 0.51, rimLit ? 9.0 : 1.5, crown),
        ]
        let muted =
            muteOtherLights
            ? doc.objectOrder.filter { id in
                !old.contains(id) && doc.objects[id]?.kind.lightData != nil
                    && doc.effectiveRenderVisible(objectID: id)
            } : []
        guard !muted.contains(where: { doc.effectiveLocked(objectID: $0) }) else {
            throw PolyCoreError.invalidOperation("Unlock the existing lights or keep them in the render.")
        }
        var commands: [DocumentCommand] = []
        let backdrop = stageID(doc, .backdrop)
        if old.contains(backdrop) { commands.append(.deleteObjects(objectIDs: [backdrop], keepChildren: true)) }
        if !muted.isEmpty { commands.append(.setRenderIncluded(objectIDs: muted, renderVisible: false)) }
        // Update the owned lights and camera in place. Deleting them would
        // sever references from other objects, children and camera markers.
        for obj in lights + [camera] {
            guard let existing = doc.objects[obj.id] else {
                commands.append(.addObject(object: obj, mesh: nil, meshName: nil))
                continue
            }
            guard existing.parentID == nil, existing.constraints.isEmpty,
                  existing.collectionID == doc.rootCollectionID, !doc.isPlacedByAnimation(obj.id) else {
                throw PolyCoreError.invalidOperation("Remove parenting, animation or constraints from the studio rig first.")
            }
            commands.append(.setTransform(objectID: obj.id, transform: obj.transform))
            if let data = obj.kind.cameraData { commands.append(.updateCamera(objectID: obj.id, camera: data)) }
            if let data = obj.kind.lightData { commands.append(.updateLight(objectID: obj.id, light: data)) }
            if !existing.renderVisible { commands.append(.setRenderIncluded(objectIDs: [obj.id], renderVisible: true)) }
            if !existing.viewportVisible { commands.append(.setVisibility(objectIDs: [obj.id], viewportVisible: true)) }
        }
        let env = EnvironmentSettings(
            backgroundColor: [0.045, 0.052, 0.063], exposureStops: -0.85, ambientIntensity: 0.10)
        commands.append(.updateEnvironment(env))
        commands.append(.setCalibratedLighting(true))
        var render = doc.renderSettings
        render.width = 1600
        render.height = 2000
        render.activeCameraID = camera.id
        commands.append(.updateRenderSettings(render))
        return PortraitStagePlan(
            command: .batch(commands: commands, label: "Set Up Portrait Studio"), camera: camera,
            lights: lights, focusTarget: target, distance: distance, muted: muted, replaced: old)
    }
}
