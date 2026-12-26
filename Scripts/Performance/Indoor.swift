// Compare two macOS builds at equal sampling budgets. See indoor.sh.
import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

struct Study {
    typealias V = SIMD3<Double>
    var scene = DocumentSnapshot.makeEmpty()
    mutating func add(_ object: SceneObject) {
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[object.collectionID]?.objectIDs.append(object.id)
    }
    mutating func mesh(_ shape: MeshHandle, _ point: V, _ surface: MaterialResource) {
        scene.meshes[shape.meshID] = shape
        scene.materials[surface.id] = surface
        add(SceneObject(name: surface.name, collectionID: scene.rootCollectionID,
                        transform: Transform(translation: point), kind: .mesh(.init(meshID: shape.meshID, materialSlots: [surface.id]))))
    }
    mutating func block(_ size: V, _ point: V, _ surface: MaterialResource) { mesh(.cube(size: size), point, surface) }
    mutating func camera(_ eye: V, _ target: V, _ mm: Double) {
        let camera = SceneObject(name: "Camera", collectionID: scene.rootCollectionID,
                                  transform: CameraMath.cameraWorldTransform(eye: eye, target: target),
                                  kind: .camera(CameraData(projection: .perspective(focalLengthMM: mm))))
        add(camera)
        scene.renderSettings.activeCameraID = camera.id
    }
    mutating func window() {
        scene.calibratedLighting = true
        scene.environment = EnvironmentSettings(preset: .studio, exposureStops: 1.5, ambientIntensity: 3,
                                                hdriVisibleInBackground: true, fullSkyLight: true)
        let plaster = MaterialResource(name: "Chalk", baseColorFactor: [0.65, 0.6, 0.52, 1], metallicFactor: 0, roughnessFactor: 0.85)
        let wood = MaterialResource(name: "Walnut", baseColorFactor: [0.22, 0.095, 0.042, 1], metallicFactor: 0, roughnessFactor: 0.55)
        let glaze = MaterialResource(name: "Celadon", baseColorFactor: [0.11, 0.44, 0.43, 1], metallicFactor: 0, roughnessFactor: 0.2)
        var pane = MaterialResource(name: "Window", baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 0.02)
        pane.transmissionFactor = 1
        // Sealed room, single glazed opening between X -2.2 and -0.8, Y 1 and 2.6.
        for y in [-0.05, 3.15] { block([6.2, 0.1, 6.2], [0,y,0], plaster) }
        for x in [-3.05, 3.05] { block([0.1, 3.1, 6.2], [x,1.55,0], plaster) }
        block([6, 3.1, 0.1], [0,1.55,3.05], plaster)
        block([0.8, 3.1, 0.1], [-2.6,1.55,-3.05], plaster)
        block([3.8, 3.1, 0.1], [1.1,1.55,-3.05], plaster)
        block([1.4, 1, 0.1], [-1.5,0.5,-3.05], plaster)
        block([1.4, 0.5, 0.1], [-1.5,2.85,-3.05], plaster)
        block([1.4, 1.6, 0.012], [-1.5,1.8,-3.05], pane)
        for y in [1.0, 1.8, 2.6] { block([1.5, 0.05, 0.07], [-1.5,y,-2.99], wood) }
        for x in [-2.2, -1.5, -0.8] { block([0.05, 1.6, 0.07], [x,1.8,-2.995], wood) }
        block([1.6,0.055,0.25], [-1.5,0.97,-2.9], plaster)
        block([2.1,0.1,1], [0,0.8,-1.5], wood)
        for x in [-0.93, 0.93] { for z in [-1.85, -1.15] { block([0.09,0.75,0.09], [x,0.375,z], wood) } }
        mesh(.uvSphere(radius: 0.32, segments: 56, rings: 32), [0.33,1.17,-1.52], glaze)
        mesh(.cylinder(radius: 0.145, height: 0.28, segments: 64), [0.33,1.52,-1.52], glaze)
        mesh(.uvSphere(radius: 0.21, segments: 56, rings: 32), [-0.29,1.06,-1.38], plaster)
        camera([1.7,1.64,2.85], [-0.47,1.21,-1.8], 38)
    }
    mutating func fire() throws {
        scene.environment = EnvironmentSettings(preset: .studio, backgroundColor: [0.005,0.007,0.012], ambientIntensity: 0)
        let coal = MaterialResource(name: "Hearth", baseColorFactor: [0.16,0.13,0.115,1], metallicFactor: 0, roughnessFactor: 0.48)
        block([8,0.1,8], [0,-0.05,0], coal)
        func plume(_ frame: Int, _ q: V) -> (Double, Double, Double) {
            let t = Double(frame) * 0.33
            let x = q.x - 0.5 - 0.09 * sin(q.y * 14 - t), z = q.z - 0.5 - 0.06 * cos(q.y * 11 + t)
            let wide = 0.18 + 0.17 * q.y
            let core = max(0, 1 - (x*x + z*z) / (wide*wide)) * min(1, (1-q.y)*5) * min(1, q.y*22)
            let lumps = 0.6 + 0.4 * sin(q.x * 31 + q.y * 17 - t) * cos(q.z * 27 - q.y * 23)
            return (core * lumps, max(0, 1 - q.y) * core, core * max(0, 1 - q.y / 0.78))
        }
        let bake = try VolumeBake.synthetic(dimensions: [32,48,32], frameCount: 5, cell: plume)
        var fire = SceneObject(name: "Fire", collectionID: scene.rootCollectionID, transform: Transform(translation: [0,1.2,0]), kind: .empty)
        fire.volume = SceneVolume(kind: .smoke, size: [1.6,2.4,1.6], look: VolumeLook(density: 3, color: [0.7,0.7,0.7], glow: 80))
        add(fire)
        scene.volumeBakes[fire.id] = bake
        camera([0.25,1.48,4.5], [0,0.81,0], 52)
    }
}

let save = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let w = Int(CommandLine.arguments[2])!, h = w * 9 / 16
let tracer = try MetalPathTracer(device: MTLCreateSystemDefaultDevice()!)
for kind in CommandLine.arguments.dropFirst(3) {
    var study = Study()
    if kind == "fire" { try study.fire() }
    else if kind.hasPrefix("window") { study.window() }
    else { study.scene = try PackageReader().read(at: URL(fileURLWithPath: "Examples/" + kind + ".macpoly")).snapshot }
    let frames = kind == "fire" ? 5 : 1
    let packets = (0..<frames).map { SceneEvaluator().evaluate(snapshot: study.scene, frame: $0, quality: .full, aspectRatio: Double(w) / Double(h)) }
    let clean = kind != "fire" && kind != "windowRaw" && kind != "windowTruth"
    let spp = kind == "windowTruth" ? 512 : (kind == "fire" ? 32 : 16)
    let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 6, enableDenoiser: clean)
    let rounds = kind == "windowTruth" ? 1 : 5
    var times = [Double]()
    for i in 0...rounds {
        if i == 0 && rounds == 1 { continue }
        let start = DispatchTime.now().uptimeNanoseconds
        let image = try tracer.renderFrame(packet: packets[max(0,i-1) % frames], width: w, height: h, settings: settings)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        if i > 0 { times.append(elapsed) }
        if i == rounds || (frames > 1 && i > 0) {
            let file = kind + (i == rounds ? "" : "-\(i)")
            try image.pngData.write(to: save.appendingPathComponent(file + ".png"))
            try Data(image.rgba8SRGBBytes).write(to: save.appendingPathComponent(file + ".rgba"))
        }
    }
    print(kind, w, h, spp, "spp, median", times.sorted()[rounds / 2], "ms", times)
}
