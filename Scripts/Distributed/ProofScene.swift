// Build after the MacPolyCLI target, using its Debug products for both -I and -L.
// Link -lPolyJobs -lPolyStorage -lPolyExchange -lPolyMetal -lPolyEvaluation
// -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz and add -I Sources/PolyGeometry/include.
// ProofScene <existing-parent-directory> [frames-per-shot] [width] [height] [samples]
// Prints the new job.json path after CPU validation of every exported task.
import Foundation
import PolyCore
import PolyJobs
import simd

private struct Options {
    let parent: URL
    let length, width, height, samples: Int

    init(_ args: [String]) throws {
        guard (2...6).contains(args.count) else {
            throw DeliveryError("Usage: ProofScene <existing-parent-directory> [frames-per-shot] [width] [height] [samples]")
        }
        func number(_ i: Int, _ fallback: Int, _ range: ClosedRange<Int>) throws -> Int {
            guard i < args.count else { return fallback }
            guard let value = Int(args[i]), range.contains(value) else { throw DeliveryError("Expected a number in \(range).") }
            return value
        }
        parent = URL(fileURLWithPath: args[1], isDirectory: true).standardizedFileURL
        length = try number(2, 24, 2...240)
        width = try number(3, 640, 16...4096)
        height = try number(4, 360, 16...4096)
        samples = try number(5, 64, 1...4096)
        guard width.isMultiple(of: 2), height.isMultiple(of: 2) else {
            throw DeliveryError("Choose even movie dimensions.")
        }
    }
}

/// Four colored quadrants, a white arrow and one black dot distinguish winding,
/// the top row and handedness without depending on fonts or external images.
private func chart() throws -> ImageResource {
    let colors: [SIMD3<UInt8>] = [[223, 80, 47], [20, 113, 148], [29, 53, 75], [235, 177, 62]]
    var pixels = [UInt8]()
    for y in 0..<64 {
        for x in 0..<96 {
            var rgb = colors[(x / 48) + 2 * (y / 32)]
            if (16...57).contains(x) && (28...35).contains(y) || (53...78).contains(x) && abs(y - 32) <= 78 - x {
                rgb = [248, 244, 222]
            }
            if (x-13)*(x-13) + (y-12)*(y-12) < 36 { rgb = [8, 10, 14] }
            pixels += [rgb.x, rgb.y, rgb.z, 255]
        }
    }
    let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: 96, height: 64).get()
    return ImageResource(name: "Orientation", format: .png, width: 96, height: 64, encodedBytes: bytes)
}

private func save(_ options: Options) throws -> URL {
    var doc = DocumentSnapshot.makeEmpty(name: "Distributed motion proof")
    doc.environment = .init(backgroundColor: [0.08, 0.10, 0.14], ambientIntensity: 0)
    let root = doc.rootCollectionID
    @discardableResult func add(_ name: String, _ kind: ObjectKind, _ transform: Transform) -> ObjectID {
        let object = SceneObject(name: name, collectionID: root, childOrder: doc.objectOrder.count, transform: transform, kind: kind)
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[root]?.objectIDs.append(object.id)
        return object.id
    }
    func shape(_ name: String, _ mesh: MeshHandle, _ rgb: SIMD3<Double>, image: ImageResource? = nil) -> ObjectKind {
        let material = MaterialResource(name: name, baseColorFactor: SIMD4(rgb, 1),
                                        baseColorTexture: image.map { TextureBinding(imageID: $0.id) })
        doc.meshes[mesh.meshID] = mesh
        doc.meshNames[mesh.meshID] = name
        doc.materials[material.id] = material
        return .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))
    }

    add("Floor", shape("Slate", .cube(size: [16, 0.2, 12]), [0.22, 0.27, 0.32]), .init(translation: [0, -0.1, 0]))
    add("Wall", shape("Plaster", .cube(size: [16, 9, 0.2]), [0.45, 0.47, 0.49]), .init(translation: [0, 4.5, -1.7]))
    let picture = try chart()
    doc.images[picture.id] = picture
    let panel = try MeshHandle.buildFromRaw(positions: [[-1.2, -0.8, 0], [1.2, -0.8, 0], [1.2, 0.8, 0], [-1.2, 0.8, 0]],
                                           faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
                                           cornerUVs: [[0, 1], [1, 1], [1, 0], [0, 0]]).get().mesh
    let artwork = shape("Chart", panel, .one, image: picture)
    add("Chart left", artwork, .init(translation: [-1.38, 1.96, -1.57]))
    add("Chart right", artwork, .init(translation: [1.38, 1.96, -1.57], scale: [-1, 1, 1]))
    add("Track", shape("Track", .cube(size: [5.4, 0.15, 1.08]), [0.48, 0.41, 0.31]), .init(translation: [0, 0.075, 0]))
    let start = SIMD3<Double>(-1.9, 0.55, 0), finish = SIMD3<Double>(1.9, 0.55, 0)
    let block = add("Slider", shape("Orange", .cube(size: [0.8, 0.8, 0.8]), [0.86, 0.14, 0.038]),
                    .init(translation: start, rotation: .fromEulerXYZDegrees([0, -16, 0])))
    add("Warm key", .light(.init(kind: .point, color: [1, 0.87, 0.72], intensity: 45)), .init(translation: [-3, 4, 3]))
    add("Cool fill", .light(.init(kind: .point, color: [0.64, 0.8, 1], intensity: 20)), .init(translation: [3.25, 3.1, 2]))
    let camera = ObjectKind.camera(.init(projection: .perspective(focalLengthMM: 40)))
    let wide = add("Front", camera, CameraMath.cameraWorldTransform(eye: [0, 2.65, 7.4], target: [0, 1.3, -0.5]))
    let side = add("Side", camera, CameraMath.cameraWorldTransform(eye: [3.6, 2.25, 6.4], target: [0, 1.22, -0.4]))
    let count = options.length, last = 2 * count - 1
    let rate = try RationalRate(24)
    let motion = AnimationTrack(target: .objectTranslation(block), keyframes: [
        .init(tick: 0, value: .vec3(start)),
        .init(tick: rate.ticks(at: Int64(count - 1)), value: .vec3(start)),
        .init(tick: rate.ticks(at: Int64(last)), value: .vec3(finish))
    ])
    let clip = AnimationClip(name: "Hold and slide", fps: 24, endFrame: last, tracks: [motion])
    doc.clips[clip.id] = clip
    doc.renderSettings.activeCameraID = wide
    doc.renderSettings.activeClipID = clip.id
    let cut = count + count / 2
    let plan = DeliveryPlan(package: DeliveryPlan.savedPackage, generation: "Proof", width: options.width, height: options.height,
                            shots: [
                                .init(name: "Hold", start: 0, end: count - 1, clip: clip.id, camera: wide, movie: .proRes422),
                                .init(name: "Slide", start: count, end: last, clip: clip.id, camera: wide,
                                      cuts: [.init(frame: cut, camera: side)], movie: .proRes422)
                            ], rate: rate, transparent: false, engine: .pathTracer,
                            tracing: .init(samplesPerPixel: options.samples, maxBounces: 4, enableDenoiser: false, sceneGlow: false),
                            compositing: false)
    let file = try plan.save(doc, in: options.parent)
    let saved = try DeliveryPlan.load(file)
    let exporter = try DistributedExport(plan: saved, root: file.deletingLastPathComponent())
    guard exporter.schedule.tasks.count == 2 * count else { throw DeliveryError("Incomplete proof schedule.") }
    var reference: DistributedScene?
    for task in exporter.schedule.tasks {
        let package = try exporter.frame(task)
        // Rebuild the packet as a worker would. No Metal device or source package is needed here.
        _ = try DistributedMetal.packet(package)
        let scene = package.scene
        if reference == nil { reference = scene }
        guard let base = reference, scene.materials.contains(where: { $0.texture != nil }),
              scene.meshes == base.meshes, scene.materials == base.materials,
              scene.instances.count == 6, scene.meshes.count == 5,
              scene.tick == String(rate.ticks(at: Int64(task.frame))),
              (scene.camera == base.camera) == (task.frame < cut),
              (scene.instances == base.instances) == (task.frame < count) else {
            throw DeliveryError("Fixture motion, camera or asset mismatch at \(task).")
        }
    }
    return file
}

do {
    print(try save(Options(CommandLine.arguments)).path)
} catch {
    FileHandle.standardError.write(Data("ProofScene: \(error.localizedDescription)\n".utf8))
    exit(1)
}
