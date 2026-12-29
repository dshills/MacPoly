import XCTest
import Metal
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class PlacementMetalTests: XCTestCase {
    private let viewport = ViewportMetrics(boundsWidth: 128, boundsHeight: 128, drawableWidth: 128, drawableHeight: 128)

    private func packet(locked: Bool = false, selected: Bool = false, count: Int = 2,
                        overlap: (firstMirrored: Bool, secondMirrored: Bool, secondZ: Float)? = nil) throws -> RenderPacket {
        let root = CollectionID()
        let cube = MeshHandle.cube(size: .one)
        let host = SceneObject(name: "Host", collectionID: root, transform: Transform(translation: SIMD3(0.5, 0, 0)),
                               locked: locked, kind: .mesh(.init(meshID: cube.meshID)))
        let cam = SceneObject(name: "Camera", collectionID: root,
                              transform: CameraMath.cameraWorldTransform(eye: SIMD3(0, 0, 6), target: .zero),
                              kind: .camera(CameraData(projection: .orthographic(width: 4))))
        let doc = DocumentSnapshot(
            rootCollectionID: root,
            collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [host.id, cam.id])],
            objects: [host.id: host, cam.id: cam], objectOrder: [host.id, cam.id], meshes: [cube.meshID: cube])
        let packet = SceneEvaluator().evaluate(snapshot: doc, aspectRatio: 1)
        let proto = try XCTUnwrap(packet.instances.first)
        var placements = [RenderPlacement]()
        placements.reserveCapacity(count)
        for i in 0..<count {
            var m = matrix_identity_float4x4
            let mirrored = overlap.map { i == 0 ? $0.firstMirrored : $0.secondMirrored } ?? !i.isMultiple(of: 2)
            if mirrored { m.columns.0.x = -1 }
            if let overlap {
                m.columns.3.x = -0.5
                if i == 1 { m.columns.3.z = overlap.secondZ }
            } else if count == 2 {
                // Centers project to (32,64) and (96,64).
                m.columns.3.x = Float(i * 2) - 1.5
            } else {
                // Every placement covers exactly one pixel center on a
                // 1000² target. Adjacent columns alternate winding.
                let step = Float(4) / 1000
                let size = step * 0.9
                m.columns.0.x *= size
                m.columns.1.y = size
                m.columns.2.z = size
                m.columns.3.x = (Float(i % 1000) + 0.5) * step - 2.5
                m.columns.3.y = 2 - (Float(i / 1000) + 0.5) * step
            }
            let color: SIMD4<Float> = mirrored ? SIMD4(0, 1, 0, 1) : SIMD4(1, 0, 0, 1)
            placements.append(RenderPlacement(localMatrix: m, stableID: 1001 + UInt64(i),
                                              color: color, isSelected: selected && i == 1,
                                              pickID: UInt32(i + 7)))
        }
        let batch = RenderInstanceBatch(prototype: proto, placements: placements, generation: UInt64(count))
        return RenderPacket(
            documentID: packet.documentID, documentRevision: packet.documentRevision, packetSerial: packet.packetSerial,
            evaluatedTick: packet.evaluatedTick, clipID: packet.clipID, quality: packet.quality,
            cameraPositionWorld: packet.cameraPositionWorld, activeCamera: packet.activeCamera, lights: packet.lights,
            environment: packet.environment, meshes: packet.meshes, instances: [], pickIDToObjectID: [:],
            materials: packet.materials, images: packet.images, sceneBounds: packet.sceneBounds,
            hasBlockingErrors: false, diagnostics: [], stats: packet.stats, evaluatedPose: packet.evaluatedPose,
            worldMatrices: packet.worldMatrices, instanceBatches: [batch])
    }

    private func assertPicks(_ packet: RenderPacket, buffer: GPUPickBufferSnapshot? = nil) throws {
        let host = try XCTUnwrap(packet.instanceBatches.first?.prototype.objectID)
        for i in 0..<2 {
            let point = SIMD2(Double(32 + 64 * i), 64)
            guard case .hit(let hit) = PickService.pickObject(at: point, viewport: viewport, packet: packet,
                                                            gpuPickBuffer: buffer) else { return XCTFail("Missed placement") }
            XCTAssertEqual(hit.pickID, UInt32(7 + i))
            XCTAssertEqual(hit.objectID, host)
            XCTAssertEqual(hit.stableID, 1001 + UInt64(i))
            XCTAssertEqual(hit.worldPoint.x, Double(i * 2 - 1), accuracy: 1e-4)
            XCTAssertEqual(hit.worldNormal.z, 1, accuracy: 1e-5)
            XCTAssertNotNil(hit.faceID)
            if let buffer {
                guard case .hit(let fast) = PickService.visibleObjectSelection(at: point, viewport: viewport,
                        packet: packet, buffer: buffer) else { return XCTFail("Missing GPU selection") }
                XCTAssertEqual(fast.stableID, hit.stableID)
                XCTAssertEqual(fast.objectID, host)
            }
        }
        let box = CGRect(x: 5, y: 5, width: 118, height: 118)
        guard case .hit(let selection) = PickService.boxSelectObjects(rect: box, viewport: viewport, packet: packet,
                                                                      gpuPickBuffer: buffer) else { return XCTFail("Missing box selection") }
        XCTAssertEqual(selection, [host])
    }

    /// Red illuminates the outward normal. Blue illuminates its reverse.
    /// Four grazing green lights expose a normal tilted in either tangent direction.
    private func faceLights(_ root: CollectionID, outward: SIMD3<Double>, edge: SIMD3<Double>,
                            oblique: Bool) -> [SceneObject] {
        func sun(_ direction: SIMD3<Double>, _ color: SIMD3<Double>) -> SceneObject {
            SceneObject(name: "Sun", collectionID: root,
                        transform: CameraMath.cameraWorldTransform(eye: direction, target: .zero),
                        kind: .light(LightData(kind: .directional, color: color, intensity: 3, castsShadows: false)))
        }
        let u = simd_normalize(edge), v = simd_cross(outward, u)
        let key = oblique ? 3 * outward + 4 * u : outward
        return [sun(key, [1,0,0]), sun(-key, [0,0,1])] + [u, -u, v, -v].map { sun($0, [0,1,0]) }
    }

    /// Read the scene-lit viewport before display conversion. No pick IDs or
    /// debug color outputs enter this measurement.
    private func assertFaceLighting(_ packet: RenderPacket, renderer: OffscreenRenderer,
                                    visible: Bool, outside: Bool, expectedLight: Double?, label: String) throws {
        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: 128, height: 128, mipmapped: false)
            d.storageMode = format == .depth32Float ? .private : .shared
            d.usage = [.renderTarget, .shaderRead]
            return try XCTUnwrap(renderer.device.makeTexture(descriptor: d))
        }
        let color = try texture(.rgba16Float), depth = try texture(.depth32Float)
        let encoder = renderer.sceneEncoder
        let setup = encoder.buildLightingAndFrame(packet: packet, width: 128, height: 128,
                                                   shadingMode: .sceneLit, transparentBackground: true)
        XCTAssertEqual(setup.frame.lightCount, 6)
        let table = ViewportDrawTable.prepare(packet: packet, xRay: false, previous: nil, cache: renderer.cache)
        let command = try XCTUnwrap(renderer.commandQueue.makeCommandBuffer())
        let metrics = encoder.encodeScenePass(commandBuffer: command, packet: packet, frameUniforms: setup.frame,
            lights: setup.lights, colorTarget: color, depthTarget: depth, shadowMap: nil, shadingMode: .sceneLit,
            xRay: false, forRender: false, includeSelectionTint: false, viewportTable: table)
        XCTAssertEqual(metrics.triangleCount, 4, label)
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed, label)

        var patch = Array(repeating: SIMD4<Float16>.zero, count: 16)
        patch.withUnsafeMutableBytes {
            color.getBytes($0.baseAddress!, bytesPerRow: 4 * MemoryLayout<SIMD4<Float16>>.stride,
                           from: MTLRegionMake2D(62, 62, 4, 4), mipmapLevel: 0)
        }
        for pixel in patch {
            if visible {
                let lit = outside ? pixel.x : pixel.z
                let reverse = outside ? pixel.z : pixel.x
                guard pixel.w == 1, lit.isFinite, lit > 0.1, abs(reverse) < 0.001, abs(pixel.y) < 0.001 else {
                    return XCTFail("Unexpected light in \(label): \(pixel)")
                }
                if let expectedLight {
                    XCTAssertEqual(Double(lit), expectedLight, accuracy: 0.001, label)
                }
            } else if pixel != .zero {
                return XCTFail("Culled face shaded in \(label): \(pixel)")
            }
        }
    }

    /// Aim at face centroids, independently of the mesh evaluator. A retained
    /// normal follows the inverse transpose. Realization also bakes the sign
    /// of the source-to-host determinant into the face winding.
    func testObjectInfoMirrorsPickTheSameFacesBeforeAndAfterRealization() throws {
        try checkObjectInfoMirrors(rotated: false)
    }

    func testRotatedObjectInfoMirrorsMatchAnalyticNormalsAndDiffuseLight() throws {
        try checkObjectInfoMirrors(rotated: true)
    }

    private func checkObjectInfoMirrors(rotated: Bool) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        let points: [SIMD3<Double>] = [[0,0,0], [1,0,0], [0,2,0], [0.25,0.25,3]]
        let faces = [[0,2,1], [0,1,3], [0,3,2], [1,2,3]]
        let tetra = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [3,3,3,3],
                                                faceVertexIndices: faces.flatMap { $0 }.map(UInt32.init)).get().mesh
        let cube = MeshHandle.cube()
        // At IOR 1 there is no Fresnel reflection. The oblique key has
        // cosine 3/5, so the linear Lambertian response is view independent.
        let matte = MaterialResource(name: "Matte", baseColorFactor: [0.5,0.5,0.5,1],
                                     metallicFactor: 0, roughnessFactor: 1, ior: 1)
        let slots: [MaterialID?] = [rotated ? matte.id : nil]
        let expectedLight = rotated ? 3.0 * 0.5 * (3.0 / 5.0) / Double.pi : nil
        // Closed-form rotation for the source quaternion (1,2,2,4)/5.
        // Keep this independent of the evaluator's Transform and normal matrices.
        func turn(_ p: SIMD3<Double>) -> SIMD3<Double> {
            guard rotated else { return p }
            let x = SIMD3<Double>(9,20,-12), y = SIMD3<Double>(-12,15,16), z = SIMD3<Double>(20,0,15)
            return (p.x * x + p.y * y + p.z * z) / 25
        }
        for (sx, hx) in [(1.5, 1.0), (-1.5, 1.0), (1.5, -1.0), (-1.5, -1.0)] {
            let scale = SIMD3(sx, 0.75, 2)
            let offset: SIMD3<Double> = rotated ? [1.25,-2,0.5] : .zero
            let sourceTransform = Transform(translation: offset,
                rotation: rotated ? Quatd(x: 0.2, y: 0.4, z: 0.4, w: 0.8) : .identity, scale: scale)
            // Different axes and unequal host scales introduce shear in H⁻¹S.
            let hostTransform = rotated
                ? Transform(translation: [-1,0.25,1.5], rotation: Quatd(x: -0.4, y: 0.2, z: 0.8, w: 0.4),
                            scale: [hx * 0.8,1.75,1.25])
                : Transform(scale: [hx,1,1])
            let world = points.map { offset + turn($0 * scale) }
            let center = world.reduce(.zero, +) / 4
            for realize in [false, true] {
                var scene = DocumentSnapshot.makeEmpty()
                let root = scene.rootCollectionID
                if rotated { scene.materials[matte.id] = matte }
                let source = SceneObject(name: "Source", collectionID: root, transform: sourceTransform,
                    viewportVisible: false, renderVisible: false, kind: .mesh(.init(meshID: tetra.meshID, materialSlots: slots)))
                let read = GeometryNode(name: "Read", kind: .objectInfo, parameters: [
                    "object": .string(source.id.uuidString), "space": .string("relative"), "asInstance": .bool(true)])
                let output = GeometryNode(name: "Output", kind: .groupOutput)
                let nodes = realize ? [read, GeometryNode(name: "Realize", kind: .realizeInstances), output] : [read, output]
                let links = zip(nodes, nodes.dropFirst()).map {
                    NodeLink(fromNodeID: $0.id, fromSocket: "Geometry", toNodeID: $1.id, toSocket: "Geometry")
                }
                let graph = GeometryNodeGraph(nodes: nodes, links: links, formatVersion: 2)
                let host = SceneObject(name: "Host", collectionID: root, transform: hostTransform,
                    kind: .mesh(.init(meshID: cube.meshID, materialSlots: slots, geometryGraph: graph)))
                scene.meshes = [cube.meshID: cube, tetra.meshID: tetra]
                scene.environment.ambientIntensity = 0
                scene.calibratedLighting = false
                scene.realisticSurfaces = false
                let evaluator = SceneEvaluator()
                for (index, face) in faces.enumerated() {
                    let a = world[face[0]], b = world[face[1]], c = world[face[2]]
                    let target = (a+b+c)/3
                    let cross = simd_normalize(simd_cross(b-a,c-a))
                    let outward = simd_dot(cross, target-center) < 0 ? -cross : cross
                    let origin = points[face[0]]
                    let local = simd_cross(points[face[1]] - origin, points[face[2]] - origin)
                    let inverseTranspose = simd_normalize(turn(local / scale))
                    XCTAssertLessThan(simd_distance(inverseTranspose, outward), 1e-12)
                    if index == 3 {
                        // A direction transformed like a position must fail on this slanted face.
                        XCTAssertGreaterThan(simd_distance(simd_normalize(turn(local * scale)), outward), 0.3)
                    }
                    let lamps = faceLights(root, outward: outward, edge: b-a, oblique: rotated)
                    let normal = realize && sx * hx < 0 ? -outward : outward
                    for outside in [true, false] {
                        let eye = outside ? target + 0.4 * outward : center
                        let camera = SceneObject(name: "Camera", collectionID: root,
                            transform: CameraMath.cameraWorldTransform(eye: eye, target: target, up: [0.2,1,0.1]),
                            kind: .camera(CameraData(projection: .orthographic(width: 0.5), nearClip: 0.05, farClip: outside ? 0.41 : 20)))
                        let objects = [host, source, camera] + lamps
                        scene.objects = Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0) })
                        scene.objectOrder = objects.map(\.id)
                        scene.collections[root]?.objectIDs = scene.objectOrder
                        scene.renderSettings.activeCameraID = camera.id
                        scene.revision += 1
                        let packet = evaluator.evaluate(snapshot: scene, aspectRatio: 1)
                        XCTAssertFalse(packet.hasBlockingErrors)
                        XCTAssertEqual(packet.instanceBatches.contains { $0.prototype.objectID == host.id }, !realize)
                        guard case .hit(let hit) = PickService.pickObject(at: [64,64], viewport: viewport,
                                packet: packet) else { return XCTFail("Missed face \(face)") }
                        XCTAssertEqual(hit.objectID, host.id)
                        XCTAssertEqual(hit.faceID, tetra.faces[index].id)
                        XCTAssertEqual(hit.distance, simd_distance(eye,target) - 0.05, accuracy: 1e-5)
                        XCTAssertLessThan(simd_distance(hit.worldPoint, target), 1e-5)
                        XCTAssertLessThan(simd_distance(hit.worldNormal, normal), 1e-5)

                        // The far clip excludes the opposite side. Test the
                        // visible ID directly, without CPU raycast fallback.
                        let buffer = try renderer.renderObjectPickIDBuffer(packet: packet, viewport: viewport)
                        let visible = PickService.visibleObjectSelection(at: [64,64], viewport: viewport,
                                                                        packet: packet, buffer: buffer)
                        let facesCamera = simd_dot(normal, eye-target) > 0
                        let label = "source=\(sx) host=\(hx) realized=\(realize) face=\(index) outside=\(outside)"
                        try assertFaceLighting(packet, renderer: renderer, visible: facesCamera, outside: outside,
                                               expectedLight: expectedLight, label: label)
                        if outside != (realize && sx * hx < 0) {
                            guard case .hit(let pick) = visible else { return XCTFail("Culled a front face \(face)") }
                            XCTAssertEqual(pick.objectID, host.id)
                        } else {
                            guard case .empty = visible else { return XCTFail("Drew a back face \(face)") }
                        }
                    }
                }
            }
        }
    }

    func testPlacementRaySelectionAndLockedExclusion() throws {
        XCTAssertEqual(MemoryLayout<GPUPlacement>.stride, 80)
        try assertPicks(packet())
        let locked = try packet(locked: true)
        guard case .empty = PickService.pickObject(at: SIMD2(32, 64), viewport: viewport, packet: locked) else {
            return XCTFail("Hit a locked placement")
        }
    }

    func testCoincidentPlacementRayPicksRespectWindingOrderOnlyAtEqualDepth() throws {
        let point = SIMD2<Double>(60.5, 64.5)
        // Moving the ordinary copy farther by less than the existing distance
        // tolerance must not let its draw order override the closer mirror.
        for (offset, index) in [(Float.zero, 1), (-0.0000005, 0), (-0.01, 0), (0.01, 1)] {
            let p = try packet(overlap: (true, false, offset))
            guard case .hit(let hit) = PickService.pickObject(at: point, viewport: viewport, packet: p)
            else { return XCTFail("No geometric pick") }
            XCTAssertEqual(hit.pickID, UInt32(7 + index), "Offset \(offset)")
            XCTAssertEqual(hit.stableID, UInt64(1001 + index))
            XCTAssertEqual(hit.worldNormal.z, 1, accuracy: 1e-6)
        }
    }

    func testCoincidentPlacementRayPicksMatchVisibleIDsForBothWindings() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        for first in [false, true] {
            for second in [false, true] {
                for offset: Float in [-0.01, 0, 0.01] {
                    let p = try packet(overlap: (first, second, offset))
                    let buffer = try renderer.renderObjectPickIDBuffer(packet: p, viewport: viewport)
                    // Strict less-depth and the ordinary draw before the mirrored draw.
                    let index = offset > 0 || (offset == 0 && first && !second) ? 1 : 0
                    let label = "Reflections \(first), \(second), offset \(offset)"
                    for point: SIMD2<Double> in [[60.5, 64.5], [70.5, 55.5]] {
                        guard case .hit(let visible) = PickService.visibleObjectSelection(
                            at: point, viewport: viewport, packet: p, buffer: buffer) else { return XCTFail(label) }
                        XCTAssertEqual(visible.pickID, UInt32(7 + index), label)
                        XCTAssertEqual(visible.stableID, UInt64(1001 + index), label)
                        for snapshot in [nil, buffer] {
                            guard case .hit(let hit) = PickService.pickObject(
                                at: point, viewport: viewport, packet: p, gpuPickBuffer: snapshot) else { return XCTFail(label) }
                            XCTAssertEqual(hit.pickID, visible.pickID, label)
                            XCTAssertEqual(hit.stableID, visible.stableID, label)
                            XCTAssertEqual(hit.worldPoint.z, 0.5 + max(0, Double(offset)), accuracy: 1e-6, label)
                            XCTAssertEqual(hit.worldNormal.z, 1, accuracy: 1e-6, label)
                        }
                    }
                }
            }
        }
    }

    func testVisiblePlacementIDsColorsAndResidentReuse() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let p = try packet()
        let renderer = try OffscreenRenderer(device: device)
        let buffer = try renderer.renderObjectPickIDBuffer(packet: p, viewport: viewport)
        try assertPicks(p, buffer: buffer)
        let stats = renderer.cache.stats()
        XCTAssertEqual(stats.cachedMeshCount, 1)
        XCTAssertEqual(stats.instanceUploadBytes, 160)
        XCTAssertEqual(stats.residentPlacementBytes, 160)
        let bytes = try renderer.renderRGBA8SRGB(packet: p, width: 128, height: 128, shadingMode: .solid)
        let left = 4 * (64 * 128 + 32), right = left + 4 * 64
        XCTAssertGreaterThan(Int(bytes[left]), Int(bytes[left+1]) + 40)
        XCTAssertGreaterThan(Int(bytes[right+1]), Int(bytes[right]) + 40)
        _ = try renderer.renderRGBA8SRGB(packet: p, width: 128, height: 128, shadingMode: .wireframe)
        XCTAssertEqual(renderer.cache.stats().meshUploadBytes, stats.meshUploadBytes)
        XCTAssertEqual(renderer.cache.stats().instanceUploadBytes, stats.instanceUploadBytes)
        XCTAssertEqual(renderer.cache.stats().uploadFailures, 0)
        renderer.cache.clearAll()
        XCTAssertEqual(renderer.cache.stats().residentPlacementBytes, 0)
    }

    private func highlightRenderer(_ renderer: OffscreenRenderer) throws -> (RenderPacket) throws -> [Float16] {
        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: 128,
                                                              height: 128, mipmapped: false)
            d.storageMode = format == .depth32Float ? .private : .shared
            d.usage = [.renderTarget, .shaderRead]
            return try XCTUnwrap(renderer.device.makeTexture(descriptor: d))
        }
        let target = try texture(.rgba16Float)
        let depth = try texture(.depth32Float)
        let overlay = try texture(.bgra8Unorm)
        let encoder = renderer.sceneEncoder
        return { p in
            let setup = encoder.buildLightingAndFrame(packet: p, width: 128, height: 128, shadingMode: .solid)
            let table = ViewportDrawTable.prepare(packet: p, xRay: false, previous: nil, cache: renderer.cache)
            let command = try XCTUnwrap(renderer.commandQueue.makeCommandBuffer())
            let metrics = encoder.encodeScenePass(commandBuffer: command, packet: p, frameUniforms: setup.frame,
                lights: setup.lights, colorTarget: target, depthTarget: depth, shadowMap: nil, shadingMode: .solid,
                xRay: false, forRender: false, includeSelectionTint: true, viewportTable: table)
            XCTAssertEqual(metrics.drawCalls, 2)
            XCTAssertEqual(metrics.triangleCount, 24)
            encoder.encodeOverlaysPass(commandBuffer: command, packet: p, frameUniforms: setup.frame,
                colorTarget: overlay, depthTarget: depth, overlayContext: ViewportOverlayContext(),
                xRay: false, viewportTable: table)
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
            var row = Array(repeating: Float16(0), count: 128 * 4)
            row.withUnsafeMutableBytes { data in
                target.getBytes(data.baseAddress!, bytesPerRow: data.count, from: MTLRegionMake2D(0, 64, 128, 1), mipmapLevel: 0)
            }
            return row
        }
    }

    func testViewportHighlightsOnlyTheChosenPlacement() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let draw = try highlightRenderer(OffscreenRenderer(device: device))
        let base = try draw(packet(selected: false))
        let focused = try draw(packet(selected: true))
        let left = 4 * 32, right = 4 * 96
        XCTAssertEqual(base[left..<(left + 4)], focused[left..<(left + 4)])
        XCTAssertGreaterThan(focused[right], base[right] + 0.1)
    }

    /// Two copies of a real graph. The left one is reflected, so it is
    /// submitted second even though its pick ID and placement index come first.
    private struct Pair {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(size: .one)
        let host = ObjectID()
        var cube = GeometryNode.fresh(.primitiveCube)
        var line = GeometryNode.fresh(.curveLine)
        var points = GeometryNode.fresh(.curveToPoints)
        var copies = GeometryNode.fresh(.instanceOnPoints)
        let out = GeometryNode.fresh(.groupOutput)
        let graphID = NodeGraphID()
        var tint: SIMD4<Double> = [0.1, 0.2, 0.7, 1]
        let evaluator = SceneEvaluator()
        let camera = CameraOverride.lookAt(eye: [0, 0, 6], target: .zero, projection: .orthographic(width: 4))

        init() {
            doc.meshes[mesh.meshID] = mesh
            doc.objectOrder = [host]
            doc.collections[doc.rootCollectionID]?.objectIDs = [host]
            cube.parameters["size"] = .float(1)
            line.parameters["start"] = .vec3([-1, 0, 0])
            line.parameters["end"] = .vec3([1, 0, 0])
            points.parameters["count"] = .int(2)
            copies.parameters["alignNormal"] = .bool(false)
            update()
        }

        mutating func update() {
            copies.fields = GeometryFieldProgram(nodes: [
                .init("i", .index), .init("one", .constant, value: .float(1)),
                .init("double", .add, inputs: ["a": "i", "b": "i"]),
                .init("sign", .subtract, inputs: ["a": "double", "b": "one"]),
                .init("axes", .combine, inputs: ["x": "sign", "y": "one", "z": "one"]),
                .init("paint", .constant, value: .color(tint))
            ], outputs: ["axes": "axes", "color": "paint"])
            let graph = GeometryNodeGraph(id: graphID, nodes: [cube, line, points, copies, out], links: [
                .init(fromNodeID: line.id, fromSocket: "Curve", toNodeID: points.id, toSocket: "Curve"),
                .init(fromNodeID: points.id, fromSocket: "Points", toNodeID: copies.id, toSocket: "Points"),
                .init(fromNodeID: cube.id, fromSocket: "Geometry", toNodeID: copies.id, toSocket: "Instance"),
                .init(fromNodeID: copies.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")
            ])
            doc.objects[host] = SceneObject(id: host, name: "Pair", collectionID: doc.rootCollectionID,
                kind: .mesh(.init(meshID: mesh.meshID, geometryGraph: graph)))
            doc.revision += 1
        }

        func evaluate(_ active: UInt64? = nil, wholeHost: Bool = false) -> RenderPacket {
            let selection = active != nil || wholeHost
                ? SelectionState(selectedObjectIDs: [host], activeObjectID: host, activePlacementID: active)
                : SelectionState()
            return evaluator.evaluate(snapshot: doc, selection: selection, cameraOverride: camera)
        }
    }

    func testSharedPageFocusIsPerDrawIncludingFirstUploadAndReprojection() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        let pair = Pair()
        let plain = pair.evaluate()
        let copies = try XCTUnwrap(plain.instanceBatches.first?.placements)
        guard copies.count == 2 else { return XCTFail("Missing pair") }
        let left = pair.evaluate(copies[0].stableID)
        let right = pair.evaluate(copies[1].stableID)
        let draw = try highlightRenderer(renderer)
        let first = try draw(left)
        let bytes = renderer.cache.stats().instanceUploadBytes
        XCTAssertEqual(bytes, 160)
        let second = try draw(right)
        let baseline = try draw(plain)
        let both = try draw(pair.evaluate(wholeHost: true))
        let lhs = (32 * 4)..<(33 * 4), rhs = (96 * 4)..<(97 * 4)
        XCTAssertNotEqual(first[lhs], baseline[lhs])
        XCTAssertEqual(first[rhs], baseline[rhs])
        XCTAssertEqual(second[lhs], baseline[lhs])
        XCTAssertNotEqual(second[rhs], baseline[rhs])
        XCTAssertNotEqual(both[lhs], baseline[lhs])
        XCTAssertNotEqual(both[rhs], baseline[rhs])
        XCTAssertEqual(try draw(left), first)
        let moved = pair.evaluator.reproject(right, cameraOverride: .lookAt(
            eye: [0.25, 0, 6], target: [0.25, 0, 0], projection: .orthographic(width: 4)))
        let batch = try XCTUnwrap(moved.instanceBatches.first)
        let page = try XCTUnwrap(renderer.cache.placementPage(batch, documentID: moved.documentID))
        XCTAssertEqual(page.selectedPlacement, copies[1].localMatrix)
        XCTAssertEqual(try draw(moved)[(88 * 4)..<(89 * 4)], second[rhs])
        XCTAssertEqual(renderer.cache.stats().instanceUploadBytes, bytes)
    }

    func testSharedPageTracksGeometryAndPickRangeButRespectsVisibility() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        var pair = Pair()
        func page(_ packet: RenderPacket) throws -> GPUResourceCache.PlacementPage {
            let batch = try XCTUnwrap(packet.instanceBatches.first)
            XCTAssertEqual(batch.placements.count, 2)
            return try XCTUnwrap(renderer.cache.placementPage(batch, documentID: packet.documentID))
        }
        let plain = pair.evaluate()
        let initial = try page(plain)
        XCTAssertEqual(initial.negativeCount, 1)
        XCTAssertEqual(initial.positiveCount, 1)
        let picks = try renderer.renderObjectPickIDBuffer(packet: plain, viewport: viewport)
        let stable = try XCTUnwrap(plain.instanceBatches.first?.placements.first?.stableID)
        pair.doc.objects[pair.host]?.viewportVisible = false
        pair.doc.revision += 1
        let hidden = pair.evaluate(stable)
        let empty = try renderer.renderObjectPickIDBuffer(packet: hidden, viewport: viewport)
        XCTAssertTrue(empty.ids.allSatisfy { $0 == 0 })
        pair.doc.objects[pair.host]?.viewportVisible = true
        pair.doc.revision += 1
        let visible = pair.evaluate(stable)
        XCTAssertTrue(try page(visible).buffer === initial.buffer)
        XCTAssertEqual(try renderer.renderObjectPickIDBuffer(packet: visible, viewport: viewport).ids, picks.ids)
        let other = SceneObject(name: "Earlier", collectionID: pair.doc.rootCollectionID,
            transform: Transform(translation: [8, 0, 0]), kind: .mesh(.init(meshID: pair.mesh.meshID)))
        pair.doc.objects[other.id] = other
        pair.doc.objectOrder.insert(other.id, at: 0)
        pair.doc.collections[pair.doc.rootCollectionID]?.objectIDs = pair.doc.objectOrder
        pair.doc.revision += 1
        let shifted = pair.evaluate(stable)
        let shiftedPage = try page(shifted)
        XCTAssertFalse(shiftedPage.buffer === initial.buffer)
        let updated = try renderer.renderObjectPickIDBuffer(packet: shifted, viewport: viewport)
        XCTAssertEqual(updated.readID(pixelX: 32, pixelY: 64), picks.readID(pixelX: 32, pixelY: 64) + 1)
        XCTAssertEqual(shifted.placement(forPickID: updated.readID(pixelX: 32, pixelY: 64))?.stableID, stable)

        pair.tint = [0.7, 0.3, 0.1, 0.625]
        pair.update()
        let colored = try page(pair.evaluate(stable))
        XCTAssertFalse(colored.buffer === shiftedPage.buffer)
        let data = colored.buffer.contents().bindMemory(to: GPUPlacement.self, capacity: 2)
        XCTAssertEqual(data[0].matrix.columns.0.w, Float(pair.tint.x))
        XCTAssertEqual(data[1].matrix.columns.3.w, Float(pair.tint.w))
        pair.line.parameters["end"] = .vec3([1.5, 0, 0])
        pair.update()
        let translated = try page(pair.evaluate(stable))
        XCTAssertFalse(translated.buffer === colored.buffer)
        XCTAssertEqual(translated.buffer.contents().assumingMemoryBound(to: GPUPlacement.self).pointee.matrix.columns.3.x, 1.5)
        pair.cube.parameters["size"] = .float(0.5)
        pair.update()
        XCTAssertFalse(try page(pair.evaluate(stable)).buffer === translated.buffer)
    }

    func testPlacementLeaseOutlivesCacheAndRefusalCannotPublish() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let p = try packet()
        let batch = try XCTUnwrap(p.instanceBatches.first)
        let broker = ResourceBroker()
        let cache = try GPUResourceCache(device: device, resourceBroker: broker)
        try autoreleasepool {
            let page = try XCTUnwrap(cache.placementPage(batch, documentID: p.documentID))
            XCTAssertEqual(page.positiveCount, 1)
            XCTAssertEqual(page.negativeCount, 1)
            cache.clearAll()
            withExtendedLifetime(page.buffer) {
                XCTAssertEqual(cache.stats().residentPlacementBytes, 0)
                XCTAssertEqual(broker.snapshot.activeLeases, 1)
                XCTAssertGreaterThanOrEqual(broker.snapshot.usage.gpuResidencyBytes, 160)
            }
        }
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        let refused = ResourceBroker(limits: ResourceRequest(gpuResidencyBytes: 1))
        let limited = try GPUResourceCache(device: device, resourceBroker: refused)
        XCTAssertNil(limited.placementPage(batch, documentID: p.documentID))
        XCTAssertGreaterThan(limited.stats().uploadFailures, 0)
        XCTAssertEqual(limited.stats().residentPlacementBytes, 0)
        XCTAssertEqual(limited.stats().instanceUploadBytes, 0)
        XCTAssertEqual(refused.snapshot.activeLeases, 0)
    }

    func testMixedForestViewportStableSelectionAndPrototypeReuse() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        var doc = DocumentSnapshot.makeEmpty()
        let root = doc.rootCollectionID
        let terrain = MeshHandle.plane(width: 4, depth: 4, segX: 4, segZ: 4)
        let data = MeshObjectData(meshID: terrain.meshID,
                                  geometryGraph: .makeForestPreset(seed: 421, count: 32, coverage: 1, density: 1))
        let host = SceneObject(name: "Forest", collectionID: root, kind: .mesh(data))
        let cam = SceneObject(name: "Camera", collectionID: root,
                              transform: CameraMath.cameraWorldTransform(eye: SIMD3(0, 7, 2), target: .zero),
                              kind: .camera(CameraData(projection: .orthographic(width: 5))))
        doc.objects = [host.id: host, cam.id: cam]
        doc.objectOrder = [host.id, cam.id]
        doc.collections[root]?.objectIDs = doc.objectOrder
        doc.meshes[terrain.meshID] = terrain
        let evaluator = SceneEvaluator()
        let p = evaluator.evaluate(snapshot: doc, aspectRatio: 1)
        let ordinary = try XCTUnwrap(p.instances.first)
        let pick = try renderer.renderObjectPickIDBuffer(packet: p, viewport: viewport)
        let initial = renderer.cache.stats()
        XCTAssertEqual(initial.cachedMeshCount, 2)
        XCTAssertTrue(pick.ids.contains(ordinary.pickID))
        let i = try XCTUnwrap(pick.ids.firstIndex { p.placement(forPickID: $0) != nil })
        let point = SIMD2(Double(i % 128) + 0.5, Double(i / 128) + 0.5)
        guard case .hit(let hit) = PickService.visibleObjectSelection(at: point, viewport: viewport,
                                                                       packet: p, buffer: pick) else {
            return XCTFail("No visible forest instance")
        }
        let stable = try XCTUnwrap(hit.stableID)
        XCTAssertEqual(hit.objectID, host.id)
        let selection = SelectionState(selectedObjectIDs: [host.id], activeObjectID: host.id, activePlacementID: stable)
        let selected = evaluator.evaluate(snapshot: doc, selection: selection, aspectRatio: 1)
        guard case .stale = PickService.visibleObjectSelection(at: point, viewport: viewport, packet: selected,
                                                              buffer: pick) else { return XCTFail("Reused stale IDs") }
        let batch = try XCTUnwrap(selected.instanceBatches.first)
        let active = try XCTUnwrap(batch.placements.first { $0.stableID == stable })
        let page = try XCTUnwrap(renderer.cache.placementPage(batch, documentID: doc.documentID))
        XCTAssertEqual(page.selectedPlacement, active.localMatrix)
        let pickedAgain = try renderer.renderObjectPickIDBuffer(packet: selected, viewport: viewport)
        XCTAssertEqual(pickedAgain.ids, pick.ids)
        XCTAssertEqual(renderer.cache.stats().meshUploadBytes, initial.meshUploadBytes)
        XCTAssertEqual(renderer.cache.stats().instanceUploadBytes, initial.instanceUploadBytes)
    }

    func testRayTracingUsesBothPlacementsAndPerHitColor() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Hardware ray tracing unavailable")
        }
        let tracer = try MetalPathTracer(device: device)
        let p = try packet()
        let settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: false)
        let frame = try tracer.renderFrame(packet: p, width: 64, height: 64, settings: settings, transparentBackground: true)
        let bytes = frame.rgba8SRGBBytes
        func dominant(x: Int, channel: Int) -> Int {
            (28..<36).reduce(0) { accum, row in
                accum + Int(bytes[4 * (64 * row + x) + channel])
            }
        }
        XCTAssertGreaterThan(dominant(x: 16, channel: 0), dominant(x: 16, channel: 1))
        XCTAssertGreaterThan(dominant(x: 48, channel: 1), dominant(x: 48, channel: 0))
    }

    /// Nested rows of mirrored cubes, one per pixel. Use the evaluated graph so
    /// selection, pick IDs and cache generations follow the same path as an edit.
    func testPlacementSelectionChangesAndReturns() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let large = ProcessInfo.processInfo.environment["MACPOLY_W05_SELECTION"] == "1"
        for rows in large ? [100, 1000] : [10] {
            try checkSelectionPages(device, rows: rows)
        }
    }

    private func checkSelectionPages(_ device: any MTLDevice, rows: Int) throws {
        let count = rows * 1000
        var graph = GeometryNodeGraph()
        func add(_ kind: GeometryNodeKind, _ settings: [String: NodeValue] = [:]) -> NodeID {
            var node = GeometryNode.fresh(kind)
            node.parameters.merge(settings) { $1 }
            graph.nodes.append(node)
            return node.id
        }
        func link(_ source: NodeID, _ output: String, _ target: NodeID, _ input: String) {
            graph.links.append(.init(fromNodeID: source, fromSocket: output, toNodeID: target, toSocket: input))
        }
        func repeatAlong(_ prototype: NodeID, _ count: Int, end: SIMD3<Double>) -> NodeID {
            let line = add(.curveLine, ["end": .vec3(end)])
            let points = add(.curveToPoints, ["count": .int(count), "upright": .bool(false)])
            let copies = add(.instanceOnPoints, ["alignNormal": .bool(false)])
            link(line, "Curve", points, "Curve")
            link(points, "Points", copies, "Points")
            link(prototype, "Geometry", copies, "Instance")
            return copies
        }
        let cube = add(.primitiveCube, ["size": .float(0.8)])
        let row = repeatAlong(cube, 1000, end: [999, 0, 0])
        let mirror = add(.transform, ["scale": .vec3([1, 1, -1])])
        link(row, "Geometry", mirror, "Geometry")
        let grid = repeatAlong(mirror, rows, end: [0, -Double(rows - 1), 0])
        link(grid, "Geometry", add(.groupOutput), "Geometry")

        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(size: .one)
        let host = SceneObject(name: "Grid", collectionID: doc.rootCollectionID,
                               kind: .mesh(.init(meshID: mesh.meshID, geometryGraph: graph)))
        doc.objects[host.id] = host
        doc.objectOrder = [host.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        doc.meshes[mesh.meshID] = mesh
        let camera = CameraOverride.lookAt(eye: [499.5, -499.5, 10], target: [499.5, -499.5, 0],
                                           projection: .orthographic(width: 1000), aspectRatio: 1)
        let viewport = ViewportMetrics(boundsWidth: 1000, boundsHeight: 1000, drawableWidth: 1000, drawableHeight: 1000)
        let evaluator = SceneEvaluator()
        let renderer = try OffscreenRenderer(device: device)
        let pageBytes = count * MemoryLayout<GPUPlacement>.stride
        var original: GPUPickBufferSnapshot?
        var meshBytes: UInt64 = 0
        let a = 0, b = count - 1, c = count / 2 - 1, d = count / 2
        // Four distinct selections used to evict earlier placement pages at 1M.
        let steps: [Int?] = [nil, a, b, a, c, d, b, b, nil]
        var selection = SelectionState()
        var knownIDs: [Int: UInt64] = [:]
        for (step, index) in steps.enumerated() {
            let before = renderer.cache.stats()
            let start = DispatchTime.now().uptimeNanoseconds
            let packet = evaluator.evaluate(snapshot: doc, selection: selection, cameraOverride: camera)
            let evaluated = DispatchTime.now().uptimeNanoseconds
            guard packet.instanceBatches.count == 1, let batch = packet.instanceBatches.first,
                  batch.placements.count == count else { return XCTFail("Unexpected grid: \(packet.diagnostics.prefix(3))") }
            let page = try XCTUnwrap(renderer.cache.placementPage(batch, documentID: doc.documentID))
            let uploaded = DispatchTime.now().uptimeNanoseconds
            let picks = try renderer.renderObjectPickIDBuffer(packet: packet, viewport: viewport)
            let drawn = DispatchTime.now().uptimeNanoseconds
            let after = renderer.cache.stats()
            let delta = after.instanceUploadBytes - before.instanceUploadBytes
            print("W05 count=\(count) step=\(step) packetUs=\((evaluated - start) / 1000)",
                  "pageUs=\((uploaded - evaluated) / 1000) pickUs=\((drawn - uploaded) / 1000)",
                  "uploaded=\(delta) resident=\(after.residentPlacementBytes)")
            XCTAssertEqual(delta, step == 0 ? UInt64(pageBytes) : 0)
            XCTAssertEqual(after.residentPlacementBytes, pageBytes)
            XCTAssertEqual(after.uploadFailures, 0)
            XCTAssertEqual(page.negativeCount, count)
            if let original {
                XCTAssertEqual(packet.stats.meshEvaluations, 0)
                XCTAssertEqual(packet.stats.displayTriangulations, 0)
                XCTAssertEqual(after.meshUploadBytes, meshBytes)
                XCTAssertTrue(picks.ids == original.ids)
                guard case .stale = PickService.visibleObjectSelection(at: [0.5, 0.5], viewport: viewport,
                    packet: packet, buffer: original) else { return XCTFail("Accepted stale pick buffer") }
            } else {
                original = picks
                meshBytes = after.meshUploadBytes
            }
            XCTAssertEqual(batch.sharedPlacements?.selectedIndex, index)
            XCTAssertEqual(page.selectedPlacement, index.map { batch.placements[$0].localMatrix })
            guard page.buffer.length >= pageBytes, picks.ids.count >= count else { return XCTFail("Short placement or ID buffer") }
            let gpu = page.buffer.contents().bindMemory(to: GPUPlacement.self, capacity: count)
            for i in 0..<count {
                let placed = batch.placements[i]
                let selected = i == index
                guard placed.isSelected == selected, gpu[i].selected == 0,
                      gpu[i].pickID == placed.pickID, picks.ids[i] == placed.pickID else {
                    return XCTFail("Placement \(i) disagrees with pick or selection state at step \(step)")
                }
            }
            if step + 1 < steps.count, let next = steps[step + 1] {
                let point = SIMD2(Double(next % 1000) + 0.5, Double(next / 1000) + 0.5)
                guard case .hit(let hit) = PickService.visibleObjectSelection(at: point, viewport: viewport,
                    packet: packet, buffer: picks), let stable = hit.stableID else { return XCTFail("Missing selection") }
                XCTAssertEqual(hit.objectID, host.id)
                XCTAssertEqual(stable, batch.placements[next].stableID)
                if let prior = knownIDs[next] { XCTAssertEqual(stable, prior) }
                knownIDs[next] = stable
                selection = SelectionState(selectedObjectIDs: [host.id], activeObjectID: host.id, activePlacementID: stable)
            } else {
                selection = SelectionState()
            }
        }
        XCTAssertEqual(Set(knownIDs.values).count, 4)
    }

    func testLargePlacementPageResidency() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let viewport = ViewportMetrics(boundsWidth: 1000, boundsHeight: 1000, drawableWidth: 1000, drawableHeight: 1000)
        for count in [100_000, 1_000_000] {
            let p = try packet(count: count)
            let renderer = try OffscreenRenderer(device: device)
            let result = try renderer.renderObjectPickIDBuffer(packet: p, viewport: viewport)
            for i in 0..<1_000_000 {
                let expected = i < count ? UInt32(i + 7) : 0
                let actual = result.readID(pixelX: i % 1000, pixelY: i / 1000)
                guard actual == expected else {
                    return XCTFail("Placement pixel \(i) expected \(expected), found \(actual)")
                }
            }
            let stats = renderer.cache.stats()
            XCTAssertTrue(p.instances.isEmpty)
            XCTAssertEqual(stats.cachedMeshCount, 1)
            XCTAssertEqual(stats.residentPlacementBytes, count * 80)
            XCTAssertEqual(stats.instanceUploadBytes, UInt64(count * 80))
            let repeated = try renderer.renderObjectPickIDBuffer(packet: p, viewport: viewport)
            XCTAssertEqual(repeated.ids, result.ids)
            XCTAssertEqual(renderer.cache.stats().instanceUploadBytes, stats.instanceUploadBytes)
            XCTAssertEqual(renderer.cache.stats().meshUploadBytes, stats.meshUploadBytes)
            print("Q14 placementCount=\(count) prototypeBytes=\(stats.meshUploadBytes) placementBytes=\(stats.residentPlacementBytes)")
        }
    }
}
