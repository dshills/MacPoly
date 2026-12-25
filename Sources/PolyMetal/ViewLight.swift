import Foundation
import os
import PolyCore
import simd

/// The light of the working canvas for finished pictures: its sky all around, and its sun or lamp.
public enum ViewLight {
    /// The lights by the names that the command line and agents use, such as goldenHour and goldenHourNight.
    public static let names = StageLook.allCases.flatMap { [$0.rawValue, $0.rawValue + "Night"] }

    /// The scene in the light with this name. Nil if there is no such light.
    public static func lit(_ scene: DocumentSnapshot, named name: String) -> DocumentSnapshot? {
        guard let look = StageLook.allCases.first(where: { name == $0.rawValue || name == $0.rawValue + "Night" }) else { return nil }
        return lit(scene, by: look, dark: name.hasSuffix("Night"))
    }

    // Always the same, so that the same scene keeps the same fingerprint and a stopped render can go on.
    private static let skyID = ImageID(UUID(uuidString: "5B1F0C52-7E0B-4C8E-9A5D-2D0E7C1A61A1")!)
    private static let lampID = ObjectID(UUID(uuidString: "5B1F0C52-7E0B-4C8E-9A5D-2D0E7C1A61A2")!)

    /// Light the artist made stays in charge: a sky, a picture of one, a calculated sun and sky, fog, a lamp with settings of its own, or any
    /// lamp besides a new project's "Key Light". A calculated sky counts even while it is hidden, because it lights the scene all the same.
    public static func suits(_ scene: DocumentSnapshot) -> Bool {
        let environment = scene.environment
        guard environment.sunSky == nil, environment.hdriImageID == nil, !environment.hdriVisibleInBackground, environment.atmosphere.fogDensity <= 0,
              environment.preset == .studio || environment.preset == .transparent else { return false }
        let lamps = lamps(in: scene)
        return lamps.count <= 1 && lamps.allSatisfy { $0.kind.lightData.map { $0.kind == .directional && $0.shaping.isUntouchedSun } ?? false }
    }

    private static func lamps(in scene: DocumentSnapshot) -> [SceneObject] {
        scene.objects.values.filter { $0.renderVisible && $0.kind.lightData != nil && scene.belongsToSelectedScene($0.id) }
    }

    private static let skies = OSAllocatedUnfairLock(initialState: [String: ImageResource]())

    /// Drawn once for each light, because previews ask for it again and again.
    private static func sky(_ light: StageLight, key: String) -> ImageResource {
        if let known = skies.withLock({ $0[key] }) { return known }
        let width = 512, height = 256
        // Fails only for sizes that do not match.
        let bytes = try! HDRILoader.encodeRadianceHDR(width: width, height: height, float32RGBA: light.panorama(width: width, height: height))
        let sky = ImageResource(id: skyID, name: "Light of the View", format: .hdr, width: width, height: height, encodedBytes: bytes)
        skies.withLock { $0[key] = sky }
        return sky
    }

    /// A copy of the scene in the light of `look`, or the scene itself if it brings its own light. The copy is only for drawing.
    public static func lit(_ scene: DocumentSnapshot, by look: StageLook, dark: Bool) -> DocumentSnapshot {
        guard suits(scene) else { return scene }
        let light = StageLight.values(look, dark: dark)
        var scene = scene
        // The sun of the view casts shadows as soft as those of the light it replaces.
        let shaping = lamps(in: scene).first?.kind.lightData?.shaping ?? .standard
        for lamp in lamps(in: scene) { scene.objects[lamp.id]?.renderVisible = false; scene.objects[lamp.id]?.viewportVisible = false }
        scene.images[skyID] = sky(light, key: "\(look.rawValue) \(dark)")
        scene.environment.hdriImageID = skyID
        scene.environment.hdriRotationDegrees = 0
        scene.environment.hdriBackgroundBlur = 0
        scene.environment.hdriVisibleInBackground = true
        scene.environment.ambientIntensity = Double(light.ambient)
        scene.environment.studioPreviewOverride = false
        // Lamps shine along their own -Z, like cameras look.
        let lamp = SceneObject(id: lampID, name: "Light of the View", collectionID: scene.rootCollectionID, childOrder: scene.objectOrder.count,
                               transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(light.toKey) * 10, target: .zero),
                               kind: .light(LightData(kind: .directional, color: SIMD3<Double>(light.keyColor), intensity: Double(light.keyIntensity), shaping: shaping)))
        scene.objects[lampID] = lamp
        scene.objectOrder.append(lampID)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(lampID)
        return scene
    }
}
