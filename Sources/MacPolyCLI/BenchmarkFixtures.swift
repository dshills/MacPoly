import Foundation
import Darwin
import simd
import PolyCore
import PolyEvaluation

/// Shared geometry, textures, camera, lighting and process memory sampling for
/// the CLI diagnostics and the presentation benchmark.
enum BenchmarkFixtures {
    static func buildMaterialSnapshot(seed: UInt32, textures: [ImageResource]) -> DocumentSnapshot {
        var imagesDict: [ImageID: ImageResource] = [:]
        for img in textures { imagesDict[img.id] = img }

        var materialsDict: [MaterialID: MaterialResource] = [:]
        var materialIDs: [MaterialID] = []
        for idx in 0..<4 {
            let baseTex = textures.count > idx * 2 ? TextureBinding(imageID: textures[idx * 2].id) : nil
            let mrTex = textures.count > idx * 2 + 1 ? TextureBinding(imageID: textures[idx * 2 + 1].id) : nil
            let mat = MaterialResource(
                name: "BenchMaterial_\(idx)",
                baseColorFactor: SIMD4<Double>(0.85, 0.85, 0.85, 1.0),
                metallicFactor: 0.2,
                roughnessFactor: 0.45,
                baseColorTexture: baseTex,
                metallicRoughnessTexture: mrTex
            )
            materialsDict[mat.id] = mat
            materialIDs.append(mat.id)
        }

        // Four independently seeded 250k-triangle grids tiled in XZ (total 1,000,000 triangles)
        let offsets: [SIMD3<Double>] = [
            SIMD3<Double>(-10.5, 0.0, -5.5),
            SIMD3<Double>( 10.5, 0.0, -5.5),
            SIMD3<Double>(-10.5, 0.0,  5.5),
            SIMD3<Double>( 10.5, 0.0,  5.5)
        ]
        var meshEntries: [(MeshHandle, Transform, MaterialID?)] = []
        for idx in 0..<4 {
            let m = MeshHandle.sinusoidGrid(
                quadsX: 500,
                quadsZ: 250,
                sizeX: 20.0,
                sizeZ: 10.0,
                amplitude: 0.15,
                seed: seed &+ UInt32(idx * 31)
            )
            meshEntries.append((m, Transform(translation: offsets[idx]), materialIDs[idx]))
        }

        return buildGridSnapshot(
            meshes: meshEntries,
            materials: materialsDict,
            images: imagesDict
        )
    }

    static func buildStorageSnapshot(
        grid250k: MeshHandle,
        textures: [ImageResource],
        seed: UInt32,
        targetMiB: Int = 100
    ) -> DocumentSnapshot {
        // Build a ~100 MiB valid .macpoly package using real meshes and embedded PNGs
        var imagesDict: [ImageID: ImageResource] = [:]
        var materialsDict: [MaterialID: MaterialResource] = [:]
        var primary: MaterialID?
        for (idx, img) in textures.enumerated() {
            imagesDict[img.id] = img
            let mat = MaterialResource(
                name: "StorageMat_\(idx)",
                baseColorTexture: TextureBinding(imageID: img.id)
            )
            materialsDict[mat.id] = mat
            if idx == 0 { primary = mat.id }
        }

        // Whole 250k-triangle copies overshoot the original 100 ± 1 MiB
        // fixture by ~19 MiB. Add a real residual grid, sized from the current
        // binary codec and measured PNG bytes. Never pad with unused members.
        let mib: Int64 = 1_024 * 1_024
        let targetBytes = Int64(targetMiB) * mib
        let imageBytes = textures.reduce(Int64.zero) { $0 + Int64($1.encodedBytes.count) }
        var meshEntries: [(MeshHandle, Transform, MaterialID?)] = []
        if case .success(let gridData) = grid250k.encodeMPMesh() {
            var remaining = targetBytes - imageBytes
            if remaining >= gridData.count {
                meshEntries.append((grid250k, .identity, primary))
                remaining -= Int64(gridData.count)
            }
            if remaining > mib / 2 {
                let rows = max(1, Int((Double(remaining) * 250 / Double(gridData.count)).rounded()))
                let residual = MeshHandle.sinusoidGrid(quadsX: 500, quadsZ: UInt32(rows),
                    sizeX: 20, sizeZ: Double(rows) / 25, amplitude: 0.15, seed: seed &+ 1)
                let transform = Transform(translation: SIMD3<Double>(Double(meshEntries.count) * 20, 0, 0))
                meshEntries.append((residual, transform, meshEntries.isEmpty ? primary : nil))
            }
        }
        return buildGridSnapshot(meshes: meshEntries, materials: materialsDict, images: imagesDict)
    }

    static func generateDeterministicTextures(
        count: Int,
        width: Int,
        height: Int,
        seed: UInt32
    ) -> [ImageResource] {
        var result: [ImageResource] = []
        result.reserveCapacity(count)

        for idx in 0..<count {
            var rgba = [UInt8](repeating: 255, count: width * height * 4)
            var state = UInt64(seed) ^ (UInt64(idx + 1) &* 0x9E3779B97F4A7C15)
            // Generate deterministic tiled high-frequency strip repeated across rows for fast PNG encoding
            var rowPattern = [UInt8](repeating: 255, count: width * 4)
            for x in 0..<width {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let r = UInt8((state >> 56) & 0xFF)
                let g = UInt8((state >> 48) & 0xFF)
                let b = UInt8((state >> 40) & 0xFF)
                let base = x * 4
                rowPattern[base] = r
                rowPattern[base + 1] = g
                rowPattern[base + 2] = b
                rowPattern[base + 3] = 255
            }
            let rowBytes = width * 4
            rgba.withUnsafeMutableBytes { dstRaw in
                rowPattern.withUnsafeBytes { srcRaw in
                    guard let dstBase = dstRaw.baseAddress, let srcBase = srcRaw.baseAddress else { return }
                    for y in 0..<height {
                        let shift = ((y * 7 + idx * 13) % width) * 4
                        let firstPart = rowBytes - shift
                        memcpy(dstBase.advanced(by: y * rowBytes), srcBase.advanced(by: shift), firstPart)
                        if shift > 0 {
                            memcpy(dstBase.advanced(by: y * rowBytes + firstPart), srcBase, shift)
                        }
                    }
                }
            }
            // Keep the fixture on ImageIO. Storage chooses a residual mesh
            // size from the encoded bytes, so tuning the renderer's PNG
            // compression would otherwise change the geometry under test.
            if case .success(let png) = MeshHandle.encodeRGBA8ToPNG(
                rgba8: Data(rgba),
                width: width,
                height: height,
                preserveAlpha: false
            ) {
                let img = ImageResource(
                    name: String(format: "bench_tex_%02d.png", idx),
                    format: .png,
                    width: width,
                    height: height,
                    encodedBytes: png
                )
                result.append(img)
            }
        }
        return result
    }

    static func buildGridSnapshot(
        meshes: [(mesh: MeshHandle, transform: Transform, materialID: MaterialID?)],
        materials: [MaterialID: MaterialResource],
        images: [ImageID: ImageResource]
    ) -> DocumentSnapshot {
        let rootColID = CollectionID()
        var objects: [ObjectID: SceneObject] = [:]
        var objectOrder: [ObjectID] = []
        var meshDict: [MeshID: MeshHandle] = [:]
        var meshNames: [MeshID: String] = [:]

        for (idx, entry) in meshes.enumerated() {
            let mid = entry.mesh.meshID
            meshDict[mid] = entry.mesh
            meshNames[mid] = "Grid_\(idx)"
            let oid = ObjectID()
            objects[oid] = SceneObject(
                id: oid,
                name: "Grid_\(idx)",
                collectionID: rootColID,
                parentID: nil,
                childOrder: idx,
                transform: entry.transform,
                kind: .mesh(MeshObjectData(meshID: mid, materialSlots: [entry.materialID], modifiers: []))
            )
            objectOrder.append(oid)
        }

        let camID = ObjectID()
        objects[camID] = SceneObject(
            id: camID,
            name: "BenchCamera",
            collectionID: rootColID,
            parentID: nil,
            childOrder: meshes.count,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 14, 20), target: .zero),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 35.0), nearClip: 0.1, farClip: 500.0))
        )
        objectOrder.append(camID)

        let lightID = ObjectID()
        objects[lightID] = SceneObject(
            id: lightID,
            name: "BenchSun",
            collectionID: rootColID,
            parentID: nil,
            childOrder: meshes.count + 1,
            transform: Transform(
                translation: SIMD3<Double>(10, 20, 10),
                rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(-45, 30, 0)),
                scale: SIMD3<Double>(1, 1, 1)
            ),
            kind: .light(LightData(kind: .directional, color: SIMD3<Double>(1, 0.98, 0.95), intensity: 4.0, castsShadows: true))
        )
        objectOrder.append(lightID)

        let rootCol = CollectionNode(id: rootColID, name: "Scene", objectIDs: objectOrder)
        var renderSettings = RenderSettings(width: 1920, height: 1080, samplesPerPixel: 1)
        renderSettings.activeCameraID = camID

        return DocumentSnapshot(
            name: "BenchmarkScene",
            rootCollectionID: rootColID,
            collections: [rootColID: rootCol],
            objects: objects,
            objectOrder: objectOrder,
            meshes: meshDict,
            meshNames: meshNames,
            materials: materials,
            images: images,
            clips: [:],
            environment: EnvironmentSettings(),
            renderSettings: renderSettings
        )
    }

    static func currentPeakFootprintBytes() -> UInt64 { footprintBytes().peak }

    static func footprintBytes() -> (current: UInt64, peak: UInt64) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, 0) }
        let currentBytes = UInt64(info.phys_footprint)
        let peakBytes: UInt64 = info.ledger_phys_footprint_peak > 0 ? UInt64(info.ledger_phys_footprint_peak) : 0
        return (currentBytes, max(currentBytes, peakBytes))
    }
}
