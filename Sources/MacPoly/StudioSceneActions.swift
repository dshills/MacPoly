import AppKit
import simd
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation

/// One-step scene changes offered by the Add, Lighting, Effects and Camera panels. Each one is a single undo step.
extension DocumentEditorState {
    func applyMaterialPreset(_ preset: StudioMaterialPreset) {
        let mat = preset.apply(to: MaterialResource(name: preset.rawValue))
        var cmds: [DocumentCommand] = [.createMaterial(material: mat)]
        var targets = Array(selection.selectedObjectIDs)
        if targets.isEmpty, let activeID = selection.activeObjectID {
            targets = [activeID]
        }
        for id in targets {
            if let object = snapshot.objects[id], case .mesh = object.kind {
                cmds.append(.assignMaterial(objectID: id, slotIndex: 0, materialID: mat.id))
            }
        }
        _ = commit(.batch(commands: cmds, label: "Apply \(preset.rawValue)"))
    }

    func removeUnusedMaterials() {
        let snap = snapshot
        var used = Set<MaterialID>()
        for obj in snap.objects.values {
            if case .mesh(let m) = obj.kind {
                for slot in m.materialSlots {
                    if let mid = slot { used.insert(mid) }
                }
            }
        }
        let cmds: [DocumentCommand] = snap.materials.values
            .filter { !used.contains($0.id) }
            .map { .deleteMaterial(materialID: $0.id) }
        guard !cmds.isEmpty else { return }
        _ = commit(.batch(commands: cmds, label: "Purge Unused Materials"))
    }

    func applyHeroShot() {
        frameVisibleScene()
        editorCamera.activeSceneCameraID = nil
        editorCamera.yaw = 0.48
        editorCamera.pitch = 0.28
        editorCamera.focalLengthMM = 35.0
        var env = snapshot.environment
        env.postProcess.toneMapper = .agx
        env.postProcess.ssaoEnabled = true
        env.postProcess.bloomEnabled = true
        env.postProcess.fxaaEnabled = true
        env.postProcess.colorLook = .kodak2383
        _ = commit(.updateEnvironment(env))
        reevaluateScene()
    }

    func addCycloramaBackdrop() {
        let pkt = currentPacket
        let bounds = pkt?.sceneBounds
        let diag = (bounds?.isValid == true) ? max(2.5, simd_length(bounds!.extents)) : 4.0
        let cx = (bounds?.isValid == true) ? bounds!.center.x : 0.0
        let cz = (bounds?.isValid == true) ? bounds!.center.z : 0.0
        let w = max(10.0, diag * 3.2), d = max(10.0, diag * 2.8), h = max(6.0, diag * 2.2)
        guard let mesh = try? RoyalPavilionGenerators.studioCycloramaBackdrop(width: w, depth: d, height: h, coveRadius: min(w, min(d, h)) * 0.28) else { return }
        let matID = MaterialID()
        let mat = MaterialResource(id: matID, name: "StudioCycloramaMat", baseColorFactor: SIMD4(0.10, 0.11, 0.13, 1.0), metallicFactor: 0.0, roughnessFactor: 0.72)
        let obj = SceneObject(id: ObjectID(), name: "StudioCyclorama", collectionID: snapshot.rootCollectionID, transform: Transform(translation: SIMD3(cx, 0.0, cz)), kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [matID])))
        _ = commit(.batch(commands: [.createMaterial(material: mat), .addObject(object: obj, mesh: mesh, meshName: "StudioCycloramaMesh")], label: "Add Studio Cyclorama"))
    }

    func dropMeshesToGround() {
        guard let pkt = currentPacket else { return }
        var cmds: [DocumentCommand] = []
        for inst in pkt.instances {
            guard let obj = snapshot.objects[inst.objectID],
                  inst.worldBounds.isValid, inst.worldBounds.extents.y >= 1e-3 else { continue }
            let dy = -inst.worldBounds.min.y
            if abs(dy) < 1e-5 { continue }
            var t = obj.transform
            t.translation.y += dy
            cmds.append(.setTransform(objectID: obj.id, transform: t))
        }
        if !cmds.isEmpty {
            _ = commit(.batch(commands: cmds, label: "Drop Meshes to Ground (Y=0)"))
        }
    }

    func scaleLights(multiplier: Double) {
        var cmds: [DocumentCommand] = []
        for obj in snapshot.objects.values {
            if case .light(var ld) = obj.kind {
                ld.intensity = max(0.01, ld.intensity * multiplier)
                cmds.append(.updateLight(objectID: obj.id, light: ld))
            }
        }
        if !cmds.isEmpty {
            _ = commit(.batch(commands: cmds, label: String(format: "Scale All Lights ×%.2f", multiplier)))
        }
    }

    func applyLook(_ look: String) {
        var env = snapshot.environment
        var pp = env.postProcess
        var atm = env.atmosphere
        pp.toneMapper = .agx
        pp.ssaoEnabled = true
        pp.bloomEnabled = true
        pp.fxaaEnabled = true
        switch look {
        case "mediterraneanSunset":
            env.preset = .sunset; env.exposureStops = -0.25; env.ambientIntensity = 0.36; env.hdriVisibleInBackground = true
            pp.colorLook = .goldenHour; pp.filmGrain = 0.10; pp.anamorphicGlare = 0.44; pp.chromaticAberration = 0.08; pp.vignetteIntensity = 0.22
            atm = AtmosphereSettings(fogDensity: 0.008, fogColor: SIMD3(0.86, 0.56, 0.34), fogHeightFalloff: 0.09, fogBaseHeight: 2.0, fogStartDistance: 12.0, fogMaxOpacity: 0.46)
        case "cyberNoir":
            env.preset = .cosmicNebula; env.exposureStops = -0.50; env.ambientIntensity = 0.08; env.hdriVisibleInBackground = true
            pp.colorLook = .cyberNoir; pp.filmGrain = 0.14; pp.anamorphicGlare = 0.52; pp.chromaticAberration = 0.14; pp.vignetteIntensity = 0.30
            atm = AtmosphereSettings(fogDensity: 0.014, fogColor: SIMD3(0.05, 0.09, 0.18), fogHeightFalloff: 0.10, fogBaseHeight: 1.8, fogStartDistance: 8.0, fogMaxOpacity: 0.58)
        case "nordicForest":
            env.preset = .emeraldForest; env.exposureStops = -0.28; env.ambientIntensity = 0.36; env.hdriVisibleInBackground = true
            pp.colorLook = .fujiVelvia; pp.filmGrain = 0.10; pp.anamorphicGlare = 0.34; pp.chromaticAberration = 0.08; pp.vignetteIntensity = 0.22
            atm = AtmosphereSettings(fogDensity: 0.010, fogColor: SIMD3(0.30, 0.42, 0.38), fogHeightFalloff: 0.09, fogBaseHeight: 2.2, fogStartDistance: 12.0, fogMaxOpacity: 0.48)
        case "marsFrontier":
            env.preset = .marsDustSky; env.exposureStops = -0.45; env.ambientIntensity = 0.30; env.hdriVisibleInBackground = true
            pp.colorLook = .kodak2383; pp.filmGrain = 0.12; pp.anamorphicGlare = 0.38; pp.chromaticAberration = 0.10; pp.vignetteIntensity = 0.26
            atm = AtmosphereSettings(fogDensity: 0.011, fogColor: SIMD3(0.58, 0.24, 0.11), fogHeightFalloff: 0.08, fogBaseHeight: 2.4, fogStartDistance: 9.5, fogMaxOpacity: 0.54)
        case "palaceCandlelight":
            env.preset = .studio; env.exposureStops = -0.22; env.ambientIntensity = 0.10; env.hdriVisibleInBackground = false
            pp.colorLook = .kodak2383; pp.filmGrain = 0.12; pp.anamorphicGlare = 0.48; pp.chromaticAberration = 0.10; pp.vignetteIntensity = 0.28
            atm = AtmosphereSettings()
        default:
            env.preset = .studio; env.exposureStops = 0.0; env.ambientIntensity = 0.45; env.hdriVisibleInBackground = false
            pp.toneMapper = .neutral; pp.colorLook = .neutral; pp.filmGrain = 0.0; pp.anamorphicGlare = 0.0; pp.chromaticAberration = 0.0; pp.vignetteIntensity = 0.12
            atm = AtmosphereSettings()
        }
        env.postProcess = pp
        env.atmosphere = atm
        _ = commit(.updateEnvironment(env))
    }

    func exportCameraList() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(snapshot.name)_Cameras.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snap = snapshot
        let activeID = snap.renderSettings.activeCameraID
        var camArr: [[String: Any]] = []
        for obj in snap.objects.values.sorted(by: { $0.name < $1.name }) {
            guard case .camera(let cam) = obj.kind else { continue }
            let pos = obj.transform.translation
            let q = obj.transform.rotation.xyzw
            var proj = "perspective"
            var fl = 36.0
            if case .perspective(let f) = cam.projection { fl = f }
            else if case .orthographic = cam.projection { proj = "orthographic"; fl = 0.0 }
            camArr.append([
                "objectID": obj.id.uuidString,
                "name": obj.name,
                "isActive": obj.id == activeID,
                "translation": [pos.x, pos.y, pos.z],
                "rotationXYZW": [q.x, q.y, q.z, q.w],
                "projection": proj,
                "focalLengthMM": fl,
                "nearClip": cam.nearClip,
                "farClip": cam.farClip
            ])
        }
        let manifest: [String: Any] = ["sceneName": snap.name, "cameraCount": camArr.count, "cameras": camArr]
        do {
            let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
        } catch {
            reportTransientError("The camera list could not be saved: \(error.localizedDescription)")
        }
    }

    func uniqueObjectName(_ base: String) -> String {
        let existing = Set(snapshot.objects.values.map(\.name))
        if !existing.contains(base) { return base }
        var idx = 1
        while existing.contains("\(base).\(String(format: "%03d", idx))") { idx += 1 }
        return "\(base).\(String(format: "%03d", idx))"
    }

    func addMesh(name: String, mesh: MeshHandle, liftY: Double) {
        let unique = uniqueObjectName(name)
        let obj = SceneObject(
            id: ObjectID(),
            name: unique,
            collectionID: snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(0, liftY, 0)),
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: []))
        )
        _ = commit(.addObject(object: obj, mesh: mesh, meshName: "\(unique)Mesh"))
    }
}
