import CryptoKit
import Foundation
import Metal
import simd
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class CPUPathTracerTests: XCTestCase {
    func testSkinNoticeRequiresAnActiveProfileAndCPURender() {
        var doc = DocumentSnapshot.makeEmpty()
        let mat = MaterialResource(name: "Wax", subsurfaceFactor: 0.5)
        doc.materials[mat.id] = mat
        XCTAssertNil(CPUPathTracer.skinNotice(in: doc, usedHardwareRayTracing: false))
        doc.materials[mat.id]?.skinProfile = .standard
        XCTAssertNil(CPUPathTracer.skinNotice(in: doc, usedHardwareRayTracing: true))
        XCTAssertNil(CPUPathTracer.skinNotice(in: doc, usedHardwareRayTracing: nil))
        XCTAssertNotNil(CPUPathTracer.skinNotice(in: doc, usedHardwareRayTracing: false))
        doc.materials[mat.id]?.subsurfaceFactor = 0
        XCTAssertNil(CPUPathTracer.skinNotice(in: doc, usedHardwareRayTracing: false))
    }

    func testCutoutsKeepCoincidentOpaqueHits() throws {
        var scene = DocumentSnapshot.makeEmpty()
        scene.environment.ambientIntensity = 0
        scene.realisticSurfaces = false
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[-2,-2,0], [2,-2,0], [2,2,0], [-2,2,0]], faceCornerCounts: [3,3],
            faceVertexIndices: [0,1,2,0,2,3], cornerUVs: [[0,0], [1,0], [1,1], [0,0], [1,1], [0,1]]).get().mesh
        scene.meshes[mesh.meshID] = mesh
        func sheet(_ material: MaterialResource, z: Double = 1) -> SceneObject {
            scene.materials[material.id] = material
            return SceneObject(name: material.name, collectionID: scene.rootCollectionID,
                transform: Transform(translation: [0,0,z]), kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        }
        let amber = sheet(MaterialResource(name: "Backdrop", baseColorFactor: [0,0,0,1], emissiveFactor: [0.62,0.19,0.05]), z: 0)
        let blue = sheet(MaterialResource(name: "Opaque", baseColorFactor: [0,0,0,1], emissiveFactor: [0.04,0.23,0.9]))
        let hole = MaterialResource(name: "Cutout", baseColorFactor: [0,0,0,0.25], emissiveFactor: [0,1,0], alphaMode: .mask(cutoff: 0.5))
        let mask = sheet(hole), second = sheet(hole)
        let plan = PathTraceTilePlan(width: 16, height: 12, transparentBackground: true)
        let settings = PathTracerSettings(samplesPerPixel: 8, maxBounces: 2, enableDenoiser: false, enableAOVExport: true)
        func render(_ sheets: [SceneObject]) throws -> (ids: [ObjectID?], beauty: [SIMD4<Float>]) {
            var doc = scene
            doc.objects = Dictionary(uniqueKeysWithValues: sheets.map { ($0.id, $0) })
            doc.objectOrder = sheets.map(\.id)
            doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
            let packet = SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride:
                .lookAt(eye: [0,0,4], target: .zero, projection: .perspective(focalLengthMM: 49), aspectRatio: 4.0/3))
            var tile: PathTraceTile?
            try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { tile = $0 }
            let image = try XCTUnwrap(tile)
            let ids = try XCTUnwrap(image.passes["ObjectID"])
            XCTAssertEqual(ids.count, plan.width * plan.height)
            XCTAssertEqual(image.beauty.count, ids.count)
            // Reordering the sheets also renumbers their pick IDs.
            let objects = try ids.map { pixel -> ObjectID? in
                let pick = pixel.x.bitPattern
                return pick == 0 ? nil : try XCTUnwrap(packet.pickIDToObjectID[pick])
            }
            return (objects, image.beauty)
        }

        let reference = try render([amber, blue])
        XCTAssertTrue(reference.ids.allSatisfy { $0 == blue.id })
        XCTAssertTrue(reference.beauty.allSatisfy { $0.z > 0.8 && $0.w == 1 })
        let blend = sheet(MaterialResource(name: "Clear blend", baseColorFactor: .zero, alphaMode: .blend), z: 1.5)
        for sheets in [[mask, blue], [blue, mask], [mask, blue, second], [sheet(hole, z: 1.25), blue],
                       [sheet(hole, z: 1.00001), blue], [blue, sheet(hole, z: 1.00001)], [blend, mask, blue]] {
            let actual = try render([amber] + sheets)
            let order = sheets.map(\.name)
            XCTAssertTrue(actual.ids == reference.ids, "First hits for \(order)")
            XCTAssertTrue(actual.beauty == reference.beauty, "Beauty for \(order)")
        }

        let clear = try render([mask, second])
        XCTAssertTrue(clear.ids.allSatisfy { $0 == nil })
        XCTAssertTrue(clear.beauty.allSatisfy { $0 == .zero })
        var hidden = blue
        hidden.renderVisible = false
        let through = try render([amber, mask, hidden, second])
        XCTAssertTrue(through.ids.allSatisfy { $0 == amber.id })
        XCTAssertTrue(through.beauty == (try render([amber])).beauty)

        // A hole on the left and a texel exactly at the cutoff on the right.
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([0,0,0,0, 0,0,0,255]), width: 2, height: 1).get()
        let image = PolyCore.ImageResource(name: "Half", format: .png, width: 2, height: 1, encodedBytes: png)
        scene.images[image.id] = image
        let painted = MaterialResource(name: "Painted", baseColorFactor: [0,0,0,0.5], emissiveFactor: [0,1,0],
                                       alphaMode: .mask(cutoff: 0.5), baseColorTexture: TextureBinding(imageID: image.id))
        let decal = sheet(painted)
        for sheets in [[decal, blue], [blue, decal]] {
            let tied = try render([amber] + sheets)
            for i in tied.ids.indices where i % plan.width < plan.width / 2 {
                XCTAssertEqual(tied.ids[i], blue.id)
                XCTAssertEqual(tied.beauty[i], reference.beauty[i])
            }
        }
        let front = sheet(painted, z: 1.25)
        let split = try render([amber, front, blue])
        for i in split.ids.indices {
            if i % plan.width < plan.width / 2 {
                XCTAssertEqual(split.ids[i], blue.id)
                XCTAssertEqual(split.beauty[i], reference.beauty[i])
            } else {
                XCTAssertEqual(split.ids[i], front.id)
                XCTAssertEqual(split.beauty[i], [0,1,0,1])
            }
        }
    }

    // Looking toward -Z from between the receiver and the sheets keeps the sheets
    // out of camera rays. Only rays toward the light at +Z can reach them.
    private func shadowTile(_ sheets: [MaterialResource], receiver: MaterialResource? = MaterialResource(name: "Wall"),
                            light: LightKind = .directional, image: PolyCore.ImageResource? = nil) throws -> PathTraceTile {
        var doc = DocumentSnapshot.makeEmpty()
        doc.environment = EnvironmentSettings(backgroundColor: .zero, ambientIntensity: 0)
        if let image { doc.images[image.id] = image }
        let quad = try MeshHandle.buildFromRaw(positions: [[-2,-2,0], [2,-2,0], [2,2,0], [-2,2,0]],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3], cornerUVs: [[0,0], [1,0], [1,1], [0,1]]).get().mesh
        doc.meshes[quad.meshID] = quad
        func add(_ object: SceneObject) {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[object.collectionID]?.objectIDs.append(object.id)
        }
        func panel(_ material: MaterialResource, z: Double) {
            doc.materials[material.id] = material
            add(SceneObject(name: material.name, collectionID: doc.rootCollectionID, transform: Transform(translation: [0,0,z]),
                            kind: .mesh(.init(meshID: quad.meshID, materialSlots: [material.id]))))
        }
        if let receiver {
            panel(receiver, z: 0)
        } else {
            var fog = SceneObject(name: "Fog", collectionID: doc.rootCollectionID, kind: .empty)
            fog.volume = SceneVolume(kind: .fog, size: [2,2,2], look: VolumeLook(density: 1.5, color: .one, anisotropy: 0),
                                     fog: FogShape(edge: 0, noise: 0))
            add(fog)
        }
        for sheet in sheets { panel(sheet, z: 2) }
        add(SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, transform: Transform(translation: [0,0,4]),
                        kind: .light(LightData(kind: light, intensity: 4, castsShadows: true))))
        let packet = SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride:
            .lookAt(eye: [0,0,1.5], target: .zero, projection: .orthographic(width: 1), aspectRatio: 1))
        let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        let plan = PathTraceTilePlan(width: 12, height: 12, calibrated: light != .directional)
        var tile: PathTraceTile?
        try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { tile = $0 }
        return try XCTUnwrap(tile)
    }

    func testDirectionalShadowsRespectCutoutsAndCoincidentBlockers() throws {
        let hole = MaterialResource(name: "Hole", baseColorFactor: [1,1,1,0.25], alphaMode: .mask(cutoff: 0.5))
        let opaque = MaterialResource(name: "Opaque")
        let open = try shadowTile([]), masked = try shadowTile([hole]), blocked = try shadowTile([opaque])
        XCTAssertTrue(try XCTUnwrap(open.passes["Direct"]).allSatisfy { $0.x > 0.1 })
        XCTAssertTrue(try XCTUnwrap(open.passes["Shadow"]).allSatisfy { $0.x == 0 })
        XCTAssertTrue(try XCTUnwrap(blocked.passes["Shadow"]).allSatisfy { $0.x == 1 })
        XCTAssertTrue(try XCTUnwrap(blocked.passes["Direct"]).allSatisfy { $0.x == 0 })
        XCTAssertEqual(masked.beauty, open.beauty)
        for pass in ["Direct", "Shadow"] { XCTAssertEqual(masked.passes[pass], open.passes[pass]) }

        let blend = MaterialResource(name: "Blend", baseColorFactor: .zero, alphaMode: .blend)
        let glass = MaterialResource(name: "Glass", transmissionFactor: 1)
        let portal = MaterialResource(name: "Portal", shaderGraph: RayPortal.graph())
        for sheets in [[hole, opaque], [opaque, hole], [hole, blend], [hole, glass], [hole, portal]] {
            let tile = try shadowTile(sheets)
            XCTAssertEqual(tile.beauty, blocked.beauty, "\(sheets.map(\.name))")
            XCTAssertEqual(tile.passes["Shadow"], blocked.passes["Shadow"])
        }

        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([0,0,0,0, 0,0,0,255]), width: 2, height: 1).get()
        let image = PolyCore.ImageResource(name: "Split", format: .png, width: 2, height: 1, encodedBytes: png)
        let split = MaterialResource(name: "Split", baseColorFactor: [1,1,1,0.5], alphaMode: .mask(cutoff: 0.5),
                                     baseColorTexture: TextureBinding(imageID: image.id))
        let projected = try shadowTile([split], image: image)
        let shadow = try XCTUnwrap(projected.passes["Shadow"])
        for i in projected.beauty.indices {
            let left = i % projected.width < projected.width / 2
            XCTAssertEqual(projected.beauty[i], left ? open.beauty[i] : blocked.beauty[i])
            XCTAssertEqual(shadow[i].x, left ? 0 : 1)
        }
    }

    func testLiveGraphCutoutCastsTheSameShadowAsAnImageMask() throws {
        let program = MaterialProgram(nodes: [
            .init("uv", .uv),
            .init("u", .x, inputs: ["vector": "uv"]),
            .init("white", .constant, value: .color(.one)),
            .init("zero", .constant, value: .float(0)),
            .init("out", .principled, inputs: ["color": "white", "metallic": "zero", "roughness": "zero", "opacity": "u"])
        ], output: "out")
        let graph = MaterialResource(name: "Ramp", alphaMode: .mask(cutoff: 0.5), shaderGraph: ShaderNodeGraph(program: program))
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([0,0,0,0, 0,0,0,255]), width: 2, height: 1).get()
        let image = PolyCore.ImageResource(name: "Split", format: .png, width: 2, height: 1, encodedBytes: png)
        let split = MaterialResource(name: "Split", alphaMode: .mask(cutoff: 0.5), baseColorTexture: TextureBinding(imageID: image.id))
        let reference = try shadowTile([split], image: image)
        let projected = try shadowTile([graph])
        let shadow = try XCTUnwrap(projected.passes["Shadow"])
        XCTAssertTrue(shadow.contains { $0.x == 0 })
        XCTAssertTrue(shadow.contains { $0.x == 1 })
        XCTAssertEqual(shadow, reference.passes["Shadow"])
        XCTAssertEqual(projected.beauty, reference.beauty)
    }

    func testCutoutsPassGlossyAreaLightAndVolumeLighting() throws {
        let hole = MaterialResource(name: "Hole", baseColorFactor: .zero, alphaMode: .mask(cutoff: 0.5))
        let opaque = MaterialResource(name: "Opaque")
        // A perfect mirror samples the reflected rectangle independently of the lamp sample.
        let mirror = MaterialResource(name: "Mirror", baseColorFactor: .one, metallicFactor: 1, roughnessFactor: 0)
        let cases: [(MaterialResource?, LightKind, String)] = [(mirror, .area(width: 2, height: 2), "Glossy"), (nil, .directional, "Volume")]
        for (receiver, light, pass) in cases {
            let open = try shadowTile([], receiver: receiver, light: light)
            let masked = try shadowTile([hole], receiver: receiver, light: light)
            let blocked = try shadowTile([opaque], receiver: receiver, light: light)
            XCTAssertTrue(try XCTUnwrap(open.passes[pass]).contains { $0.x > 0.01 }, pass)
            XCTAssertTrue(try XCTUnwrap(blocked.passes[pass]).allSatisfy { $0.x == 0 }, pass)
            XCTAssertEqual(masked.passes[pass], open.passes[pass], pass)
            XCTAssertEqual(masked.beauty, open.beauty, pass)
        }
    }

    func testEmbeddedPanoramaIsUsedForCameraRays() throws {
        var scene = DocumentSnapshot.makeDefault()
        for id in scene.objectOrder where scene.objects[id]?.kind.cameraData == nil { scene.objects[id]?.renderVisible = false }
        let pixels = (0..<32).flatMap { _ in [2, 0.25, 0, 1] as [Float] }
        let data = try HDRILoader.encodeRadianceHDR(width: 8, height: 4, float32RGBA: pixels)
        let sky = PolyCore.ImageResource(name: "Sky", format: .hdr, width: 8, height: 4, encodedBytes: data)
        scene.images[sky.id] = sky
        scene.environment.hdriImageID = sky.id
        scene.environment.backgroundColor = .zero
        for visible in [true, false] {
            scene.environment.hdriVisibleInBackground = visible
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full)
            let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false)
            var pixel: SIMD4<Float>?
            try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: .init(width: 8, height: 8, transparentBackground: false)) {
                pixel = $0.beauty.first
            }
            let color = try XCTUnwrap(pixel)
            XCTAssertEqual(color.x, visible ? 2 : 0, accuracy: 0.025)
            XCTAssertEqual(color.y, visible ? 0.25 : 0, accuracy: 0.025)
        }
    }

    func testRealSizeUsesBothDistancesOnScaledInstances() throws {
        var scene = DocumentSnapshot.makeDefault()
        let image = try finishImage(roughness: 90, metal: 124)
        scene.images[image.id] = image
        var material = painted(image)
        let size = RealSize(meters: 0.5, heightToWidth: 2)
        material.realSize = size
        let record = size.record(extent: .one)
        XCTAssertEqual(Float(bitPattern: record[0].x), 0.5)
        XCTAssertEqual(Float(bitPattern: record[3].y), 1)
        let floor = MeshHandle.plane(width: 8, depth: 8)
        let ground = SceneObject(name: "Floor", collectionID: scene.rootCollectionID,
                                 transform: Transform(translation: [0, 5, 0], scale: [2, 1, 3]),
                                 kind: .mesh(MeshObjectData(meshID: floor.meshID, materialSlots: [material.id])))
        scene = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material), .addObject(object: ground, mesh: floor)],
                                                           label: "Tiles"), to: scene, selection: SelectionState()).get().snapshot
        let rays = try CPURayScene(packet: SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full))
        func sample(_ x: Float, _ z: Float) throws -> SIMD2<Float> {
            try XCTUnwrap(rays.intersect(origin: [x, 8, z], direction: [0, -1, 0], near: 0, far: 4)).uv
        }
        let offset = try sample(0.55, 1.1) - sample(0.05, 0.1)
        XCTAssertEqual(offset.x, 1, accuracy: 0.0001)
        XCTAssertEqual(offset.y, 1, accuracy: 0.0001)
    }

    func testFilmProfileUsesDenoisedDisplayAndKeepsLinearBeauty() throws {
        // A ramp in each LUT axis retains variation and exercises HDR shaping.
        var values = [Float]()
        for b in 0...16 {
            for g in 0...16 {
                for r in 0...16 { values += [Float(r)/16, Float(g)/16, Float(b)/16] }
            }
        }
        let cube = values.withUnsafeBytes { Data($0) }
        let digest = SHA256.hash(data:cube).map { String(format:"%02x",$0) }.joined()
        let profile = try JSONDecoder().decode(FilmColorConfiguration.self, from:JSONSerialization.data(withJSONObject:[
            "version":1, "workingSpace":"Linear Rec.709", "display":"sRGB", "view":"Ramp", "look":"",
            "configDigest":digest, "dependencyDigests":["cube":digest], "dimension":17, "exposure":1,
            "roles":["scene_linear":"Linear Rec.709", "data":"Non-Color"],
            "cubeDigest":digest, "cube":cube.base64EncodedString()] as [String:Any]))
        try profile.validate()
        var scene = DocumentSnapshot.makeDefault()
        scene.filmColor = profile
        let packet = SceneEvaluator().evaluate(snapshot:scene,quality:.full)
        XCTAssertEqual(packet.filmColor,profile)
        let cpu = CPUPathTracer()
        let plan = PathTraceTilePlan(width:61,height:41,tileSize:64,transparentBackground:true)
        func render(_ denoise:Bool) throws -> PathTraceTile {
            var tile: PathTraceTile?
            let settings = PathTracerSettings(samplesPerPixel:3,maxBounces:3,enableDenoiser:denoise,enableAOVExport:true)
            try cpu.renderTiles(packet:packet,settings:settings,plan:plan) { tile = $0 }
            return try XCTUnwrap(tile)
        }
        let raw = try render(false), clean = try render(true)
        XCTAssertEqual(raw.beauty,clean.beauty)
        XCTAssertTrue(raw.film().channels == clean.film().channels, "Denoising changed an EXR channel")
        XCTAssertTrue(clean.beauty.contains { $0.w > 0 && $0.w < 1 })
        XCTAssertEqual(clean.displayRGBA8(using:nil),clean.rgba8)
        let reference = clean.displayRGBA8(using:packet.filmColor)
        let plain = raw.displayRGBA8(using:profile)
        XCTAssertTrue(reference != plain, "The display profile discarded the denoiser")
        XCTAssertTrue(clean.rgba8 != raw.rgba8, "Fixture needs visible filtering")
        // Independently reconstruct the cross filter from the raw guide passes.
        // Its input must still be premultiplied and free of display exposure.
        let ids = try XCTUnwrap(raw.passes["ObjectID"])
        let display = try XCTUnwrap(clean.filteredDisplay)
        XCTAssertNil(raw.filteredDisplay)
        XCTAssertEqual(display.map(\.w),raw.beauty.map(\.w))
        for i in raw.beauty.indices where ids[i].x.bitPattern != 0 {
            let x = i % raw.width, y = i / raw.width
            guard x > 0, x+1 < raw.width, y > 0, y+1 < raw.height else { continue }
            var weighted = raw.beauty[i] * 4
            var total: Float = 4
            for j in [i-raw.width,i-1,i+1,i+raw.width] {
                guard ids[i].x.bitPattern == ids[j].x.bitPattern, raw.beauty[i].w == raw.beauty[j].w else { continue }
                let a = raw.normal[i], b = raw.normal[j]
                let cosine = max(0,a.x*b.x + a.y*b.y + a.z*b.z)
                let weight = powf(cosine,16) / (1 + 8*abs(raw.depth[j]-raw.depth[i]))
                weighted += raw.beauty[j] * weight
                total += weight
            }
            XCTAssertLessThan(simd_distance(display[i],weighted / total),1e-5)
        }
        let dither = FineDither(width:raw.width)
        XCTAssertTrue(reference == profile.displayRGBA8(display,premultiplied:true,dither:dither))
        XCTAssertTrue(plain == profile.displayRGBA8(raw.beauty,premultiplied:true,dither:dither))
        let crop = PathTraceTilePlan(width:61,height:41,tileSize:17,cropX:5,cropY:3,cropWidth:47,cropHeight:31,
                                     transparentBackground:true,sourceIdentity:"same-scene")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let settings = PathTracerSettings(samplesPerPixel:3,maxBounces:3,enableDenoiser:true,enableAOVExport:false)
        // Seed the same source identity with ordinary denoised sRGB tiles.
        // Their checkpoints cannot supply the premultiplied profile input.
        scene.filmColor = nil
        let ordinary = SceneEvaluator().evaluate(snapshot:scene,quality:.full)
        try cpu.renderTiles(packet:ordinary,settings:settings,plan:crop,checkpointDirectory:folder) {
            XCTAssertNil($0.filteredDisplay)
        }
        for resumed in [0,6] {
            var mismatches = 0
            let metrics = try cpu.renderTiles(packet:packet,settings:settings,plan:crop,checkpointDirectory:folder) { tile in
                let bytes = tile.displayRGBA8(using:profile)
                for i in tile.beauty.indices {
                    let j = (tile.y+3+i/tile.width)*61 + tile.x+5+i%tile.width
                    if tile.beauty[i] != raw.beauty[j] || bytes[4*i..<(4*i+4)] != reference[4*j..<(4*j+4)] {
                        mismatches += 1
                    }
                }
            }
            XCTAssertEqual(mismatches,0)
            XCTAssertEqual(metrics.resumedTiles,resumed)
        }

        // 18x18 padded samples plus 16x16 output pixels fit in 80 KiB.
        // Retaining a further 16 bytes per pixel exceeds that limit.
        let limited = PathTraceTilePlan(width:16,height:16,tileSize:16,memoryLimitBytes:80*1024)
        try cpu.renderTiles(packet:ordinary,settings:settings,plan:limited) { XCTAssertNil($0.filteredDisplay) }
        XCTAssertThrowsError(try cpu.renderTiles(packet:packet,settings:settings,plan:limited) { _ in
            XCTFail("Published an over-budget tile")
        }) { XCTAssertTrue($0.localizedDescription.contains("memory budget")) }
    }

    func testPortableCropDeterminismAndAOVs() throws {
        let packet = SceneEvaluator().evaluate(snapshot:.makeDefault(),quality:.full)
        let config = PathTracerSettings(samplesPerPixel:3,maxBounces:3,enableDenoiser:true,enableAOVExport:true)
        let renderer = CPUPathTracer()
        var reference: PathTraceTile?
        try renderer.renderTiles(packet:packet,settings:config,plan:.init(width:61,height:41,tileSize:64)) {
            reference = $0
        }
        let whole = try XCTUnwrap(reference)
        XCTAssertTrue(whole.depth.contains { $0 > 0 })
        XCTAssertTrue(whole.beauty.contains { $0.x > 0 })
        let plan = PathTraceTilePlan(width:61,height:41,tileSize:17,cropX:5,cropY:3,cropWidth:47,cropHeight:31)
        var covered = 0
        try renderer.renderTiles(packet:packet,settings:config,plan:plan) { tile in
            let direct = try XCTUnwrap(tile.passes["Direct"])
            let indirect = try XCTUnwrap(tile.passes["Indirect"])
            let emission = try XCTUnwrap(tile.passes["Emission"])
            let diffuse = try XCTUnwrap(tile.passes["Diffuse"])
            let glossy = try XCTUnwrap(tile.passes["Glossy"])
            let transmission = try XCTUnwrap(tile.passes["Transmission"])
            for i in tile.beauty.indices {
                let j = (tile.y+3+i/tile.width)*61 + tile.x+5+i%tile.width
                XCTAssertEqual(tile.beauty[i],whole.beauty[j])
                XCTAssertEqual(tile.rgba8[i*4..<(i+1)*4],whole.rgba8[j*4..<(j+1)*4])
                let sum = direct[i] + indirect[i] + emission[i]
                let lobes = diffuse[i] + glossy[i] + transmission[i] + emission[i]
                for k in 0..<3 {
                    XCTAssertEqual(sum[k],whole.beauty[j][k],accuracy:1e-5)
                    XCTAssertEqual(lobes[k],whole.beauty[j][k],accuracy:1e-5)
                }
                covered += 1
            }
        }
        XCTAssertEqual(covered,47*31)
        XCTAssertThrowsError(try renderer.renderTiles(packet:packet,settings:config,plan:plan,
            isCancelled:{ true },consume:{ _ in XCTFail("Cancelled tile published") })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    /// A lamp is as bright on the processor as on the graphics chip, whatever its size and with or without physical units.
    func testLampsAreAsBrightAsOnTheGraphicsChip() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let lamps: [(String, LightKind)] = [("large panel", .area(width: 2, height: 1.5)), ("small panel", .area(width: 0.4, height: 0.3)),
                                            ("point", .point), ("spot", .spot(innerConeDegrees: 20, outerConeDegrees: 40))]
        let settings = PathTracerSettings(samplesPerPixel: 32, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        for calibrated in [false, true] {
            for (name, kind) in lamps {
                var scene = DocumentSnapshot.makeDefault()
                for id in scene.objectOrder where scene.objects[id]?.kind.cameraData == nil { scene.objects[id]?.renderVisible = false }
                scene.environment.ambientIntensity = 0
                let floor = MeshHandle.plane(width: 8, depth: 8), chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.7, 0.7, 0.7, 1], roughnessFactor: 1)
                let ground = SceneObject(name: "Floor", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: floor.meshID, materialSlots: [chalk.id])))
                let down = Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2)
                let lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 2, 0], rotation: down),
                                       kind: .light(LightData(kind: kind, intensity: 6)))
                scene = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: chalk), .addObject(object: ground, mesh: floor),
                    .addObject(object: lamp, mesh: nil)], label: "Lamp"), to: scene, selection: SelectionState()).get().snapshot
                let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
                let plan = PathTraceTilePlan(width: 48, height: 48, transparentBackground: true, calibrated: calibrated)
                func mean(_ render: ((PathTraceTile) throws -> Void) throws -> Void) throws -> Double {
                    var sum = 0.0, count = 0.0
                    try render { tile in for pixel in tile.beauty { sum += Double(pixel.y); count += 1 } }
                    return sum / count
                }
                let chip = try mean { _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings, plan: plan, consume: $0) }
                let processor = try mean { _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan, consume: $0) }
                XCTAssertGreaterThan(chip, 0.001, name)
                XCTAssertEqual(processor / chip, 1, accuracy: 0.03, "\(name), \(calibrated ? "with" : "without") physical units: \(processor) against \(chip)")
            }
        }
    }

    /// Clear glass under an even sky all but vanishes, however few bounces are chosen. Light that is cut short inside it would leave it black.
    func testGlassStaysClearWithFewBounces() throws {
        var scene = DocumentSnapshot.makeEmpty(name: "Glass")
        scene.realisticSurfaces = true
        scene.environment.backgroundColor = [0.5, 0.5, 0.5]
        scene.environment.ambientIntensity = 1
        let glass = MaterialResource(name: "Glass", baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 0, transmissionFactor: 1, ior: 1.5)
        let mesh = MeshID()
        scene.materials[glass.id] = glass
        scene.meshes[mesh] = .uvSphere(id: mesh, radius: 1, segments: 48, rings: 24)
        let ball = SceneObject(name: "Ball", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh, materialSlots: [glass.id])))
        scene.objects[ball.id] = ball
        scene.objectOrder.append(ball.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(ball.id)
        let packet = SceneEvaluator().evaluate(snapshot: scene, quality: .full, cameraOverride: .lookAt(eye: SIMD3(0, 0, 6), target: .zero, aspectRatio: 1))
        for bounces in [1, 2, 16] {
            var seen: [Float] = []
            try CPUPathTracer().renderTiles(packet: packet, settings: .init(samplesPerPixel: 64, maxBounces: bounces, enableDenoiser: false),
                                            plan: .init(width: 32, height: 32, tileSize: 64)) { tile in
                for y in 14..<18 { for x in 14..<18 { seen.append(tile.beauty[y * tile.width + x].y) } }
                XCTAssertEqual(tile.beauty[0].y, 0.5, accuracy: 0.01, "the sky")
            }
            XCTAssertEqual(seen.reduce(0, +) / Float(seen.count), 0.5, accuracy: 0.03, "\(bounces) bounces")
        }
    }

    /// Realistic surfaces change how a surface reflects, never how strong a lamp is. Only real-world light units do that.
    func testRealisticSurfacesKeepTheStrengthOfLampsOnTheProcessor() throws {
        let kinds: [(String, LightKind)] = [("panel", .area(width: 1, height: 0.75)), ("point", .point), ("spot", .spot(innerConeDegrees: 20, outerConeDegrees: 40))]
        for (name, kind) in kinds {
            func brightness(realistic: Bool) throws -> Float {
                var scene = DocumentSnapshot.makeEmpty(name: "Lamp")
                scene.realisticSurfaces = realistic
                scene.environment.ambientIntensity = 0
                scene.environment.backgroundColor = [0, 0, 0]
                let chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.7, 0.7, 0.7, 1], metallicFactor: 0, roughnessFactor: 1)
                let floor = MeshHandle.plane(width: 8, depth: 8)
                scene.materials[chalk.id] = chalk
                scene.meshes[floor.meshID] = floor
                for object in [SceneObject(name: "Floor", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: floor.meshID, materialSlots: [chalk.id]))),
                               SceneObject(name: "Lamp", collectionID: scene.rootCollectionID,
                                           transform: Transform(translation: [0, 2, 0], rotation: Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2)),
                                           kind: .light(LightData(kind: kind, intensity: 6)))] {
                    scene.objects[object.id] = object
                    scene.objectOrder.append(object.id)
                    scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
                }
                let packet = SceneEvaluator().evaluate(snapshot: scene, quality: .full, cameraOverride: .lookAt(eye: SIMD3(0, 3, 4), target: .zero, aspectRatio: 1))
                var sum: Float = 0
                try CPUPathTracer().renderTiles(packet: packet, settings: .init(samplesPerPixel: 32, maxBounces: 1, enableDenoiser: false),
                                                plan: .init(width: 32, height: 32, tileSize: 64)) { tile in sum += tile.beauty.reduce(0) { $0 + $1.y } }
                return sum
            }
            let plain = try brightness(realistic: false)
            XCTAssertGreaterThan(plain, 0.1, name)
            XCTAssertEqual(try brightness(realistic: true) / plain, 1, accuracy: 0.1, name)
        }
    }

    // MARK: Metal and roughness images

    /// The same finish everywhere, saved as linear values like the app saves it.
    private func finishImage(roughness: UInt8, metal: UInt8) throws -> PolyCore.ImageResource {
        let bytes = Data((0..<64).flatMap { _ in [255, roughness, metal, 255] as [UInt8] })
        return PolyCore.ImageResource(name: "Finish", format: .png, width: 8, height: 8,
                             encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: bytes, width: 8, height: 8, isSRGB: false).get())
    }

    /// The mean color of a floor under a lamp.
    private func mean(_ material: MaterialResource, _ image: PolyCore.ImageResource, on device: MTLDevice?, samples: Int, calibrated: Bool) throws -> SIMD3<Double> {
        var scene = DocumentSnapshot.makeDefault()
        for id in scene.objectOrder where scene.objects[id]?.kind.cameraData == nil { scene.objects[id]?.renderVisible = false }
        scene.environment.ambientIntensity = 0
        scene.images[image.id] = image
        let floor = MeshHandle.plane(width: 8, depth: 8)
        let ground = SceneObject(name: "Floor", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: floor.meshID, materialSlots: [material.id])))
        let lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, transform: Transform(translation: [1, 3, -1]), kind: .light(LightData(kind: .point, intensity: 20)))
        scene = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material), .addObject(object: ground, mesh: floor),
            .addObject(object: lamp, mesh: nil)], label: "Finish"), to: scene, selection: SelectionState()).get().snapshot
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
        let settings = PathTracerSettings(samplesPerPixel: samples, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        let plan = PathTraceTilePlan(width: 48, height: 48, transparentBackground: true, calibrated: calibrated)
        var sum = SIMD3<Double>.zero, count = 0.0
        let add: (PathTraceTile) -> Void = { tile in
            for pixel in tile.beauty { sum += SIMD3(Double(pixel.x), Double(pixel.y), Double(pixel.z)); count += 1 }
        }
        if let device { _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings, plan: plan, consume: add) }
        else { _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan, consume: add) }
        return sum / count
    }

    private func painted(_ image: PolyCore.ImageResource) -> MaterialResource {
        MaterialResource(name: "From an image", baseColorFactor: [0.8, 0.5, 0.3, 1], metallicFactor: 1, roughnessFactor: 1,
                         metallicRoughnessTexture: TextureBinding(imageID: image.id))
    }

    func testMetalAndRoughnessImagesCountLikeTheNumbers() throws {
        for calibrated in [false, true] {
            for (roughness, metal) in [(UInt8(128), UInt8(0)), (90, 255), (150, 128)] {
                let image = try finishImage(roughness: roughness, metal: metal)
                let number = MaterialResource(name: "By number", baseColorFactor: [0.8, 0.5, 0.3, 1], metallicFactor: Double(metal) / 255, roughnessFactor: Double(roughness) / 255)
                let plain = try mean(number, image, on: nil, samples: 4, calibrated: calibrated), read = try mean(painted(image), image, on: nil, samples: 4, calibrated: calibrated)
                XCTAssertGreaterThan(plain.x, 0.001)
                XCTAssertLessThan(simd_reduce_max(abs(read - plain) / plain), 0.001, "\(roughness), \(metal): \(read) by image, \(plain) by number")
            }
        }
    }

    func testMetalAndRoughnessImagesLookLikeOnTheGraphicsChip() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let image = try finishImage(roughness: 150, metal: 128)
        for calibrated in [false, true] {
            let chip = try mean(painted(image), image, on: device, samples: 32, calibrated: calibrated)
            let processor = try mean(painted(image), image, on: nil, samples: 32, calibrated: calibrated)
            XCTAssertLessThan(simd_reduce_max(abs(processor - chip) / chip), 0.03, "\(processor) on the processor, \(chip) on the chip, physical units \(calibrated)")
        }
    }

    func testFinishValuesStayAsTheyWereSaved() throws {
        let even = try SurfaceDataMap(finishImage(roughness: 128, metal: 64))
        XCTAssertEqual(even.value(at: [0.3, 0.7]).y, 128 / 255, accuracy: 1e-5, "a linear value must not turn into sRGB")
        XCTAssertEqual(even.value(at: [0.3, 0.7]).z, 64 / 255, accuracy: 1e-5)
        // Two points side by side: soft between them, and around the border unless it is a tile.
        let pair = try SurfaceDataMap(PolyCore.ImageResource(name: "Pair", format: .png, width: 2, height: 1, encodedBytes: MeshHandle.encodeRGBA8ToPNG(
            rgba8: Data([255, 0, 0, 255, 255, 255, 0, 255]), width: 2, height: 1, isSRGB: false).get()))
        XCTAssertEqual(pair.value(at: [0.25, 0.5]).y, 0, accuracy: 1e-5)
        XCTAssertEqual(pair.value(at: [0.5, 0.5]).y, 0.5, accuracy: 1e-5)
        XCTAssertEqual(pair.value(at: [1, 0.5]).y, 0.5, accuracy: 1e-5)
        XCTAssertEqual(pair.value(at: [1, 0.5], tile: true).y, 0, accuracy: 1e-5)
        XCTAssertEqual(pair.value(at: [0.999, 0.5], tile: true).y, 1, accuracy: 1e-5)
    }

    /// A material can ask for a UV map by name. The picture then follows that map, on tiles too.
    func testImagesFollowTheUVMapTheyAskFor() throws {
        let quad = try MeshHandle.buildFromRaw(positions: [SIMD3(-1, -1, 0), SIMD3(1, -1, 0), SIMD3(1, 1, 0), SIMD3(-1, 1, 0)], faceCornerCounts: [4],
            faceVertexIndices: [0, 1, 2, 3], cornerUVs: [SIMD2(0.1, 0.1), SIMD2(0.2, 0.1), SIMD2(0.2, 0.2), SIMD2(0.1, 0.2)]).get().mesh
        let mesh = try quad.addingUVLayer(name: "Other", coordinates: [SIMD2(1.1, 0.1), SIMD2(1.9, 0.1), SIMD2(1.9, 0.9), SIMD2(1.1, 0.9)])
        let layer = try XCTUnwrap(mesh.uvLayers.first { $0.name == "Other" }).id
        let red = try finishImage(roughness: 0, metal: 0), white = try finishImage(roughness: 255, metal: 255)
        func albedo(_ binding: TextureBinding) throws -> SIMD3<Float> {
            var scene = DocumentSnapshot.makeDefault()
            for id in scene.objectOrder { scene.objects[id]?.renderVisible = false }
            let material = MaterialResource(name: "Sheet", baseColorFactor: .one, baseColorTexture: binding)
            scene.images = [red.id: red, white.id: white]
            let camera = SceneObject(name: "Camera", collectionID: scene.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: SIMD3(0, 0, 3), target: .zero),
                                     kind: .camera(CameraData(projection: .orthographic(width: 1))))
            let object = SceneObject(name: "Sheet", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
            scene = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material), .addObject(object: object, mesh: mesh),
                .addObject(object: camera, mesh: nil), .setActiveCamera(camera.id)], label: "Sheet"), to: scene, selection: SelectionState()).get().snapshot
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
            var found = SIMD3<Float>.zero
            _ = try CPUPathTracer().renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, enableAOVExport: true),
                                                plan: PathTraceTilePlan(width: 9, height: 9)) { found = SIMD3($0.albedo[40].x, $0.albedo[40].y, $0.albedo[40].z) }
            return found
        }
        let table = [1002: white.id]
        XCTAssertLessThan(try albedo(TextureBinding(imageID: red.id, udimTiles: table)).y, 0.01, "the ordinary map lies on the first tile")
        XCTAssertGreaterThan(try albedo(TextureBinding(imageID: red.id, uvLayerID: layer, udimTiles: table)).y, 0.99, "the other map lies on the second tile")
    }
}
