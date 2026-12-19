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
        var previousStageIDs: [ObjectID] = []

        for oid in snapshot.objectOrder {
            guard let obj = snapshot.objects[oid] else { continue }
            if obj.name.hasPrefix(objectNamePrefix) {
                previousStageIDs.append(oid)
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
    /// (replacing any previous `StudioStage_*` objects, adding cyclorama, 3-point Rect Area Softboxes,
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
        return (.batch(commands: cmds, label: "Auto Studio Stage (\(style.rawValue))"), plan)
    }
}
