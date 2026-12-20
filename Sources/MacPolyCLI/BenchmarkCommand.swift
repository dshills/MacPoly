import Foundation
import Darwin
import Metal
import os
import simd
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyMetal
import PolyJobs

// MARK: - Benchmark Report JSON Structures (T20 / PERF-01 / ACCEPTANCE.md §3)

internal struct BenchmarkSampleSummary: Sendable, Codable {
    let count: Int
    let unit: String
    let samples: [Double]
    let median: Double?
    let p95: Double?
    let min: Double?
    let max: Double?

    init(samples: [Double], unit: String = "ms") {
        self.count = samples.count
        self.unit = unit
        let rounded = samples.map { Self.round4($0) }
        self.samples = rounded
        if samples.isEmpty {
            self.median = nil
            self.p95 = nil
            self.min = nil
            self.max = nil
        } else {
            let sorted = samples.sorted()
            let mid = sorted.count / 2
            let med: Double
            if sorted.count % 2 == 1 {
                med = sorted[mid]
            } else {
                med = 0.5 * (sorted[mid - 1] + sorted[mid])
            }
            let p95Idx = Swift.max(0, Swift.min(sorted.count - 1, Int(ceil(0.95 * Double(sorted.count))) - 1))
            self.median = Self.round4(med)
            self.p95 = Self.round4(sorted[p95Idx])
            self.min = Self.round4(sorted.first ?? 0.0)
            self.max = Self.round4(sorted.last ?? 0.0)
        }
    }

    private static func round4(_ v: Double) -> Double {
        guard v.isFinite else { return 0.0 }
        return (v * 10_000.0).rounded() / 10_000.0
    }
}

internal struct BenchmarkWorkloadReport: Sendable, Codable {
    let description: String
    let measurementKind: String
    let status: String
    let targetP95Ms: Double?
    let targetMedianMs: Double?
    let targetPeakFootprintGiB: Double?
    let targetCleanupMaxMs: Double?
    let triangleCount: Int?
    let payloadBytes: Int64?
    let latencyMs: BenchmarkSampleSummary?
    let secondaryLatencyMs: BenchmarkSampleSummary?
    let peakFootprintBytes: UInt64?
    let notes: String?
}

internal struct BenchmarkReport: Sendable, Codable {
    let productVersion: String
    let productBuild: String
    let schemaVersion: String
    let status: String
    let timestamp: String
    let seed: UInt32
    let quickMode: Bool
    let metalDeviceName: String?
    let peakFootprintBytes: UInt64
    let fixtureDigestsSHA256: [String: String]
    let solid250kTriangles1080p: BenchmarkWorkloadReport
    let material1MTriangles1080p: BenchmarkWorkloadReport
    let pickFeedback250k: BenchmarkWorkloadReport
    let localEdit50kTriangles: BenchmarkWorkloadReport
    let package100MiBStorage: BenchmarkWorkloadReport
    let renderCancellation: BenchmarkWorkloadReport
}

// MARK: - `macpoly benchmark` (T20)

internal enum BenchmarkCommand {
    static func run(_ options: BenchmarkOptions) -> CLIExitCode {
        let seed = options.seed
        let quick = options.quick

        CLIIO.writeStderr("MacPoly benchmark driver (seed=\(seed), quick=\(quick))...\n")

        // 1. Generate deterministic seed-421 meshes per ACCEPTANCE.md §3
        CLIIO.writeStderr("  [1/6] Generating seed-\(seed) geometry fixtures (50k, 250k, 1M triangles)...\n")
        let grid50k = MeshHandle.sinusoidGrid(
            quadsX: 250,
            quadsZ: 100,
            sizeX: 20.0,
            sizeZ: 10.0,
            amplitude: 0.15,
            seed: seed
        )
        let grid250k = MeshHandle.sinusoidGrid(
            quadsX: 500,
            quadsZ: 250,
            sizeX: 20.0,
            sizeZ: 10.0,
            amplitude: 0.15,
            seed: seed
        )
        let fixtureDigests: [String: String] = [
            "grid_50k_seed\(seed)": grid50k.contentHashHex,
            "grid_250k_seed\(seed)": grid250k.contentHashHex
        ]

        // Initialize Metal offscreen renderer if available
        let metalDevice: (any MTLDevice)? = RenderCommand.isForceNoMetalEnabled() ? nil : MTLCreateSystemDefaultDevice()
        let renderer: OffscreenRenderer? = metalDevice.flatMap { try? OffscreenRenderer(device: $0) }
        let deviceName = metalDevice?.name

        // 2. Benchmark: 250,000 visible triangles in solid mode at 1920x1080
        CLIIO.writeStderr("  [2/6] Benchmarking 250k-triangle solid render @ 1920x1080...\n")
        let solid250kReport = runSolid250kBenchmark(
            grid250k: grid250k,
            renderer: renderer,
            quick: quick
        )

        // 3. Benchmark: 1,000,000 visible triangles (4 tiled grids) in material preview @ 1920x1080 + 8x 2048^2 textures
        CLIIO.writeStderr("  [3/6] Benchmarking 1M-triangle material preview @ 1920x1080 (8x 2048^2 textures)...\n")
        let textures8x2048 = generateDeterministicTextures(count: 8, width: 2048, height: 2048, seed: seed)
        let material1MReport = runMaterial1MBenchmark(
            seed: seed,
            textures: textures8x2048,
            renderer: renderer,
            quick: quick
        )

        // 4. Benchmark: Pick feedback on 250k scene
        CLIIO.writeStderr("  [4/6] Benchmarking GPU pick pass on 250k-triangle scene...\n")
        let pick250kReport = runPick250kBenchmark(
            grid250k: grid250k,
            renderer: renderer,
            quick: quick
        )

        // 5. Benchmark: Local edit preview on 50,000 triangles (2% falloff proportional move + evaluation)
        CLIIO.writeStderr("  [5/6] Benchmarking 50k-triangle local edit preview (2% falloff)...\n")
        let localEditReport = runLocalEdit50kBenchmark(
            grid50k: grid50k,
            quick: quick
        )

        // 6. Benchmark: 100 MiB .macpoly package save & open + render cancellation latency
        CLIIO.writeStderr("  [6/6] Benchmarking ~100 MiB package storage & render cancellation latency...\n")
        let storageReport = runPackageStorageBenchmark(
            grid250k: grid250k,
            textures: textures8x2048,
            seed: seed,
            quick: quick
        )
        let cancelReport = runRenderCancellationBenchmark(
            grid50k: grid50k,
            renderer: renderer,
            quick: quick
        )

        let peakFootprint = currentPeakFootprintBytes()
        let report = BenchmarkReport(
            productVersion: PolyCoreModule.version,
            productBuild: PolyCoreModule.build,
            schemaVersion: MacPolyCLIVersion.schemaVersion,
            status: "ok",
            timestamp: RenderSequenceManifest.utcRFC3339Now(),
            seed: seed,
            quickMode: quick,
            metalDeviceName: deviceName,
            peakFootprintBytes: peakFootprint,
            fixtureDigestsSHA256: fixtureDigests,
            solid250kTriangles1080p: solid250kReport,
            material1MTriangles1080p: material1MReport,
            pickFeedback250k: pick250kReport,
            localEdit50kTriangles: localEditReport,
            package100MiBStorage: storageReport,
            renderCancellation: cancelReport
        )

        let jsonString = CLIIO.encodeJSON(report)
        if let outPath = options.outputPath {
            let outURL = URL(fileURLWithPath: outPath)
            do {
                try FileManager.default.createDirectory(
                    at: outURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try ExportCommand.atomicWriteFile(data: Data(jsonString.utf8), to: outURL, overwrite: true)
            } catch {
                CLIIO.writeStderr("error [io.write_failed]: Failed to write benchmark JSON to '\(outPath)': \(error.localizedDescription)\n")
                return .ioOrPermission
            }
        }

        if options.json || options.outputPath == nil {
            CLIIO.writeStdout(jsonString)
        } else {
            CLIIO.writeStdout("Benchmark complete (seed=\(seed), quick=\(quick)); wrote \(options.outputPath!)\n")
        }
        return .ok
    }

    // MARK: - Individual Workloads

    private static func runSolid250kBenchmark(
        grid250k: MeshHandle,
        renderer: OffscreenRenderer?,
        quick: Bool
    ) -> BenchmarkWorkloadReport {
        let desc = "250,000 visible triangles in solid mode at 1920x1080 (headless Metal offscreen)"
        guard let renderer else {
            return BenchmarkWorkloadReport(
                description: desc,
                measurementKind: "headless_offscreen_metal",
                status: "unverified",
                targetP95Ms: 20.0,
                targetMedianMs: nil,
                targetPeakFootprintGiB: nil,
                targetCleanupMaxMs: nil,
                triangleCount: 250_000,
                payloadBytes: nil,
                latencyMs: nil,
                secondaryLatencyMs: nil,
                peakFootprintBytes: nil,
                notes: "Metal GPU device unavailable."
            )
        }

        let snapshot = buildGridSnapshot(
            meshes: [(grid250k, Transform.identity, nil)],
            materials: [:],
            images: [:]
        )
        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: snapshot, clipID: nil, frame: 0, quality: .full)

        let warmupCount = quick ? 1 : 3
        let sampleCount = quick ? 5 : 20
        var samples: [Double] = []
        samples.reserveCapacity(sampleCount)

        do {
            for _ in 0..<warmupCount {
                _ = try renderer.renderRGBA8SRGB(
                    packet: packet,
                    width: 1920,
                    height: 1080,
                    samplesPerPixel: 1,
                    transparentBackground: false,
                    shadingMode: .solid,
                    forRender: true
                )
            }
            for step in 0..<sampleCount {
                let angle = Double(step) * (2.0 * .pi / Double(max(1, sampleCount)))
                let eye = SIMD3<Double>(sin(angle) * 20.0, 14.0, cos(angle) * 20.0)
                let camOverride = CameraOverride.lookAt(eye: eye, target: .zero)
                let t0 = CFAbsoluteTimeGetCurrent()
                let orbitPacket = evaluator.evaluate(
                    snapshot: snapshot,
                    clipID: nil,
                    frame: 0,
                    quality: .full,
                    cameraOverride: camOverride
                )
                _ = try renderer.renderRGBA8SRGB(
                    packet: orbitPacket,
                    width: 1920,
                    height: 1080,
                    samplesPerPixel: 1,
                    transparentBackground: false,
                    shadingMode: .solid,
                    forRender: true
                )
                let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
                samples.append(elapsedMs)
            }
        } catch {
            return BenchmarkWorkloadReport(
                description: desc,
                measurementKind: "headless_offscreen_metal",
                status: "fail",
                targetP95Ms: 20.0,
                targetMedianMs: nil,
                targetPeakFootprintGiB: nil,
                targetCleanupMaxMs: nil,
                triangleCount: packet.stats.visibleTriangleCount,
                payloadBytes: nil,
                latencyMs: BenchmarkSampleSummary(samples: samples),
                secondaryLatencyMs: nil,
                peakFootprintBytes: currentPeakFootprintBytes(),
                notes: "Metal render failed: \(error.localizedDescription)"
            )
        }

        let summary = BenchmarkSampleSummary(samples: samples)
        let passed = (summary.p95 ?? Double.infinity) <= 20.0
        return BenchmarkWorkloadReport(
            description: desc,
            measurementKind: "headless_offscreen_metal",
            status: passed ? "pass" : "fail",
            targetP95Ms: 20.0,
            targetMedianMs: nil,
            targetPeakFootprintGiB: nil,
            targetCleanupMaxMs: nil,
            triangleCount: packet.stats.visibleTriangleCount,
            payloadBytes: nil,
            latencyMs: summary,
            secondaryLatencyMs: nil,
            peakFootprintBytes: currentPeakFootprintBytes(),
            notes: "Measured via headless OffscreenRenderer at 1920x1080 (includes GPU readback)."
        )
    }

    private static func runMaterial1MBenchmark(
        seed: UInt32,
        textures: [ImageResource],
        renderer: OffscreenRenderer?,
        quick: Bool
    ) -> BenchmarkWorkloadReport {
        let desc = "1,000,000 visible triangles (4 tiled grids) in material preview @ 1920x1080 with 8x 2048^2 textures"
        guard let renderer else {
            return BenchmarkWorkloadReport(
                description: desc,
                measurementKind: "headless_offscreen_metal",
                status: "unverified",
                targetP95Ms: 40.0,
                targetMedianMs: nil,
                targetPeakFootprintGiB: 4.0,
                targetCleanupMaxMs: nil,
                triangleCount: 1_000_000,
                payloadBytes: nil,
                latencyMs: nil,
                secondaryLatencyMs: nil,
                peakFootprintBytes: nil,
                notes: "Metal GPU device unavailable."
            )
        }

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

        let snapshot = buildGridSnapshot(
            meshes: meshEntries,
            materials: materialsDict,
            images: imagesDict
        )
        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: snapshot, clipID: nil, frame: 0, quality: .full)

        let warmupCount = quick ? 1 : 2
        let sampleCount = quick ? 4 : 15
        var samples: [Double] = []
        samples.reserveCapacity(sampleCount)

        do {
            for _ in 0..<warmupCount {
                _ = try renderer.renderRGBA8SRGB(
                    packet: packet,
                    width: 1920,
                    height: 1080,
                    samplesPerPixel: 1,
                    transparentBackground: false,
                    shadingMode: .materialPreview,
                    forRender: true
                )
            }
            for step in 0..<sampleCount {
                let angle = Double(step) * (2.0 * .pi / Double(max(1, sampleCount)))
                let eye = SIMD3<Double>(sin(angle) * 34.0, 22.0, cos(angle) * 34.0)
                let camOverride = CameraOverride.lookAt(eye: eye, target: .zero)
                let t0 = CFAbsoluteTimeGetCurrent()
                let orbitPacket = evaluator.evaluate(
                    snapshot: snapshot,
                    clipID: nil,
                    frame: 0,
                    quality: .full,
                    cameraOverride: camOverride
                )
                _ = try renderer.renderRGBA8SRGB(
                    packet: orbitPacket,
                    width: 1920,
                    height: 1080,
                    samplesPerPixel: 1,
                    transparentBackground: false,
                    shadingMode: .materialPreview,
                    forRender: true
                )
                let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
                samples.append(elapsedMs)
            }
        } catch {
            return BenchmarkWorkloadReport(
                description: desc,
                measurementKind: "headless_offscreen_metal",
                status: "fail",
                targetP95Ms: 40.0,
                targetMedianMs: nil,
                targetPeakFootprintGiB: 4.0,
                targetCleanupMaxMs: nil,
                triangleCount: packet.stats.visibleTriangleCount,
                payloadBytes: nil,
                latencyMs: BenchmarkSampleSummary(samples: samples),
                secondaryLatencyMs: nil,
                peakFootprintBytes: currentPeakFootprintBytes(),
                notes: "Metal render failed: \(error.localizedDescription)"
            )
        }

        let summary = BenchmarkSampleSummary(samples: samples)
        let peakBytes = currentPeakFootprintBytes()
        let fourGiB: UInt64 = 4 * 1024 * 1024 * 1024
        let passed = (summary.p95 ?? Double.infinity) <= 40.0 && peakBytes <= fourGiB
        return BenchmarkWorkloadReport(
            description: desc,
            measurementKind: "headless_offscreen_metal",
            status: passed ? "pass" : "fail",
            targetP95Ms: 40.0,
            targetMedianMs: nil,
            targetPeakFootprintGiB: 4.0,
            targetCleanupMaxMs: nil,
            triangleCount: packet.stats.visibleTriangleCount,
            payloadBytes: nil,
            latencyMs: summary,
            secondaryLatencyMs: nil,
            peakFootprintBytes: peakBytes,
            notes: "Measured via headless OffscreenRenderer at 1920x1080 with 8x 2048^2 textures."
        )
    }

    private static func runPick250kBenchmark(
        grid250k: MeshHandle,
        renderer: OffscreenRenderer?,
        quick: Bool
    ) -> BenchmarkWorkloadReport {
        let desc = "GPU object pick pass on 250,000-triangle scene @ 1920x1080"
        guard let renderer else {
            return BenchmarkWorkloadReport(
                description: desc,
                measurementKind: "headless_offscreen_metal",
                status: "unverified",
                targetP95Ms: 50.0,
                targetMedianMs: nil,
                targetPeakFootprintGiB: nil,
                targetCleanupMaxMs: nil,
                triangleCount: 250_000,
                payloadBytes: nil,
                latencyMs: nil,
                secondaryLatencyMs: nil,
                peakFootprintBytes: nil,
                notes: "Metal GPU device unavailable."
            )
        }

        let snapshot = buildGridSnapshot(
            meshes: [(grid250k, Transform.identity, nil)],
            materials: [:],
            images: [:]
        )
        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: snapshot, clipID: nil, frame: 0, quality: .full)
        let viewport = ViewportMetrics(boundsWidth: 960, boundsHeight: 540, drawableWidth: 1920, drawableHeight: 1080)

        let trials = quick ? 5 : 30
        var samples: [Double] = []
        samples.reserveCapacity(trials)

        do {
            // Warmup
            _ = try renderer.renderObjectPickIDBuffer(packet: packet, viewport: viewport)
            for _ in 0..<trials {
                let t0 = CFAbsoluteTimeGetCurrent()
                _ = try renderer.renderObjectPickIDBuffer(packet: packet, viewport: viewport)
                samples.append((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
            }
        } catch {
            return BenchmarkWorkloadReport(
                description: desc,
                measurementKind: "headless_offscreen_metal",
                status: "fail",
                targetP95Ms: 50.0,
                targetMedianMs: nil,
                targetPeakFootprintGiB: nil,
                targetCleanupMaxMs: nil,
                triangleCount: packet.stats.visibleTriangleCount,
                payloadBytes: nil,
                latencyMs: BenchmarkSampleSummary(samples: samples),
                secondaryLatencyMs: nil,
                peakFootprintBytes: currentPeakFootprintBytes(),
                notes: "Pick pass failed: \(error.localizedDescription)"
            )
        }

        let summary = BenchmarkSampleSummary(samples: samples)
        let passed = (summary.p95 ?? Double.infinity) <= 50.0
        return BenchmarkWorkloadReport(
            description: desc,
            measurementKind: "headless_offscreen_metal",
            status: passed ? "pass" : "fail",
            targetP95Ms: 50.0,
            targetMedianMs: nil,
            targetPeakFootprintGiB: nil,
            targetCleanupMaxMs: nil,
            triangleCount: packet.stats.visibleTriangleCount,
            payloadBytes: nil,
            latencyMs: summary,
            secondaryLatencyMs: nil,
            peakFootprintBytes: currentPeakFootprintBytes(),
            notes: "Headless R32Uint pick buffer render & readback on 250k-triangle scene."
        )
    }

    private static func runLocalEdit50kBenchmark(
        grid50k: MeshHandle,
        quick: Bool
    ) -> BenchmarkWorkloadReport {
        let desc = "Local proportional vertex edit (2% falloff) + evaluation on 50,000-triangle grid"
        let verts = grid50k.vertices
        guard !verts.isEmpty else {
            return BenchmarkWorkloadReport(
                description: desc,
                measurementKind: "headless_cpu_evaluation",
                status: "fail",
                targetP95Ms: 75.0,
                targetMedianMs: nil,
                targetPeakFootprintGiB: nil,
                targetCleanupMaxMs: nil,
                triangleCount: 0,
                payloadBytes: nil,
                latencyMs: nil,
                secondaryLatencyMs: nil,
                peakFootprintBytes: nil,
                notes: "Empty 50k fixture mesh."
            )
        }

        let centerRec = verts[verts.count / 2]
        let centerID = centerRec.id
        let centerPos = SIMD3<Double>(pgVec3d: centerRec.position)
        let falloffRadius = max(0.05, grid50k.bounds.diagonal * 0.02)
        let baseSnapshot = buildGridSnapshot(meshes: [(grid50k, Transform.identity, nil)], materials: [:], images: [:])
        guard let meshID = baseSnapshot.meshes.keys.first else {
            return BenchmarkWorkloadReport(
                description: desc,
                measurementKind: "headless_cpu_evaluation",
                status: "fail",
                targetP95Ms: 75.0,
                targetMedianMs: nil,
                targetPeakFootprintGiB: nil,
                targetCleanupMaxMs: nil,
                triangleCount: 0,
                payloadBytes: nil,
                latencyMs: nil,
                secondaryLatencyMs: nil,
                peakFootprintBytes: nil,
                notes: "Missing mesh in snapshot."
            )
        }

        let evaluator = SceneEvaluator()
        let trials = quick ? 5 : 30
        var samples: [Double] = []
        samples.reserveCapacity(trials)

        for i in 0..<trials {
            let dy = 0.01 * Double((i % 5) + 1)
            let xform = Transform(translation: SIMD3<Double>(0, dy, 0)).matrix
            let t0 = CFAbsoluteTimeGetCurrent()
            let res = grid50k.transformVertices(
                vertexIDs: [centerID],
                transform: xform,
                pivot: centerPos,
                proportional: true,
                proportionalRadius: falloffRadius,
                falloff: .smooth
            )
            if case .success(let edited) = res {
                var updated = baseSnapshot
                updated.meshes[meshID] = edited.mesh
                updated.revision &+= 1
                _ = evaluator.evaluate(snapshot: updated, clipID: nil, frame: 0, quality: .viewport)
            }
            samples.append((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
        }

        let summary = BenchmarkSampleSummary(samples: samples)
        let passed = (summary.p95 ?? Double.infinity) <= 75.0
        return BenchmarkWorkloadReport(
            description: desc,
            measurementKind: "headless_cpu_evaluation",
            status: passed ? "pass" : "fail",
            targetP95Ms: 75.0,
            targetMedianMs: nil,
            targetPeakFootprintGiB: nil,
            targetCleanupMaxMs: nil,
            triangleCount: 50_000,
            payloadBytes: nil,
            latencyMs: summary,
            secondaryLatencyMs: nil,
            peakFootprintBytes: currentPeakFootprintBytes(),
            notes: "Measures proportional vertex transform + display triangulation on 50k-triangle grid."
        )
    }

    private static func runPackageStorageBenchmark(
        grid250k: MeshHandle,
        textures: [ImageResource],
        seed: UInt32,
        quick: Bool
    ) -> BenchmarkWorkloadReport {
        let desc = "100 MiB .macpoly package save & open latency (PackageWriter + PackageReader)"
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpoly-bench-storage-\(UUID().uuidString.lowercased())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        do {
            try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        } catch {
            return BenchmarkWorkloadReport(
                description: desc,
                measurementKind: "local_ssd_package_io",
                status: "fail",
                targetP95Ms: nil,
                targetMedianMs: 5000.0,
                targetPeakFootprintGiB: nil,
                targetCleanupMaxMs: nil,
                triangleCount: nil,
                payloadBytes: nil,
                latencyMs: nil,
                secondaryLatencyMs: nil,
                peakFootprintBytes: nil,
                notes: "Failed to create temporary benchmark directory."
            )
        }

        // Build a ~100 MiB valid .macpoly package using real meshes and embedded PNGs
        var imagesDict: [ImageID: ImageResource] = [:]
        var materialsDict: [MaterialID: MaterialResource] = [:]
        for (idx, img) in textures.enumerated() {
            imagesDict[img.id] = img
            let mat = MaterialResource(
                name: "StorageMat_\(idx)",
                baseColorTexture: TextureBinding(imageID: img.id)
            )
            materialsDict[mat.id] = mat
        }

        let targetBytes: Int64 = quick ? (32 * 1024 * 1024) : (100 * 1024 * 1024)
        var currentBytes: Int64 = textures.reduce(0) { $0 + Int64($1.encodedBytes.count) }
        var meshEntries: [(MeshHandle, Transform, MaterialID?)] = [(grid250k, .identity, materialsDict.keys.sorted().first)]
        if case .success(let encodedGrid) = grid250k.encodeMPMesh() {
            currentBytes += Int64(encodedGrid.count)
            // Clone distinct-ID mesh copies as needed to reach the target package payload size
            var copyIndex = 1
            while currentBytes < targetBytes && copyIndex < 24 {
                let clone = grid250k.clone(withNewID: MeshID())
                meshEntries.append((clone, Transform(translation: SIMD3<Double>(Double(copyIndex) * 2.0, 0, 0)), nil))
                currentBytes += Int64(encodedGrid.count)
                copyIndex += 1
            }
        }

        let snapshot = buildGridSnapshot(meshes: meshEntries, materials: materialsDict, images: imagesDict)
        let fs = BenchmarkLocalFileSystem()
        let writer = PackageWriter(fileSystem: fs)
        let reader = PackageReader(fileSystem: fs)
        let trials = quick ? 2 : 5
        var saveMs: [Double] = []
        var openMs: [Double] = []
        var measuredPayloadBytes: Int64 = 0

        for idx in 0..<trials {
            let pkgURL = tempRoot.appendingPathComponent("bench_\(idx).macpoly", isDirectory: true)
            do {
                let tSave = CFAbsoluteTimeGetCurrent()
                let writeRes = try writer.write(snapshot: snapshot, to: pkgURL, options: PackageWriteOptions(isSaveCopy: true))
                saveMs.append((CFAbsoluteTimeGetCurrent() - tSave) * 1000.0)
                measuredPayloadBytes = writeRes.manifest.inventory.reduce(0) { $0 + Int64($1.bytes) }

                let tOpen = CFAbsoluteTimeGetCurrent()
                _ = try reader.read(at: pkgURL)
                openMs.append((CFAbsoluteTimeGetCurrent() - tOpen) * 1000.0)

                try? FileManager.default.removeItem(at: pkgURL)
            } catch {
                return BenchmarkWorkloadReport(
                    description: desc,
                    measurementKind: "local_ssd_package_io",
                    status: "fail",
                    targetP95Ms: nil,
                    targetMedianMs: 5000.0,
                    targetPeakFootprintGiB: nil,
                    targetCleanupMaxMs: nil,
                    triangleCount: nil,
                    payloadBytes: measuredPayloadBytes,
                    latencyMs: BenchmarkSampleSummary(samples: openMs),
                    secondaryLatencyMs: BenchmarkSampleSummary(samples: saveMs),
                    peakFootprintBytes: currentPeakFootprintBytes(),
                    notes: "Package I/O failed: \(error.localizedDescription)"
                )
            }
        }

        let openSummary = BenchmarkSampleSummary(samples: openMs)
        let saveSummary = BenchmarkSampleSummary(samples: saveMs)
        let passed = (openSummary.median ?? Double.infinity) <= 5000.0 && (saveSummary.median ?? Double.infinity) <= 5000.0
        return BenchmarkWorkloadReport(
            description: desc,
            measurementKind: "local_ssd_package_io",
            status: passed ? "pass" : "fail",
            targetP95Ms: nil,
            targetMedianMs: 5000.0,
            targetPeakFootprintGiB: nil,
            targetCleanupMaxMs: nil,
            triangleCount: nil,
            payloadBytes: measuredPayloadBytes,
            latencyMs: openSummary,
            secondaryLatencyMs: saveSummary,
            peakFootprintBytes: currentPeakFootprintBytes(),
            notes: "latencyMs = verified PackageReader.read (open); secondaryLatencyMs = durable PackageWriter.write (save). seed=\(seed)."
        )
    }

    private static func runRenderCancellationBenchmark(
        grid50k: MeshHandle,
        renderer: OffscreenRenderer?,
        quick: Bool
    ) -> BenchmarkWorkloadReport {
        let desc = "Render cancellation acknowledgement and temporary file cleanup latency"
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpoly-bench-cancel-\(UUID().uuidString.lowercased())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let snapshot = buildGridSnapshot(meshes: [(grid50k, .identity, nil)], materials: [:], images: [:])
        let backend: any FrameRenderBackend
        if let renderer, let metalBackend = try? MetalFrameRenderBackend(renderer: renderer) {
            backend = metalBackend
        } else {
            backend = MockFrameRenderBackend(perFrameDelayMilliseconds: 25)
        }

        let trials = quick ? 2 : 5
        var cleanupSamples: [Double] = []
        cleanupSamples.reserveCapacity(trials)

        for idx in 0..<trials {
            let outDir = tempRoot.appendingPathComponent("trial_\(idx)", isDirectory: true)
            let settings = RenderSettings(
                width: quick ? 640 : 1920,
                height: quick ? 360 : 1080,
                samplesPerPixel: 1,
                transparentBackground: false,
                activeCameraID: snapshot.renderSettings.activeCameraID
            )
            let target = RenderOutputTarget.sequence(
                startFrame: 0,
                endFrame: 47,
                outputDirectory: outDir,
                filenamePrefix: "BenchCancel"
            )
            let req = RenderJobRequest(
                snapshot: snapshot,
                cameraID: snapshot.renderSettings.activeCameraID,
                clipID: nil,
                settings: settings,
                target: target,
                collisionPolicy: .overwrite,
                rendererBuild: backend.rendererBuild,
                documentName: "BenchCancel"
            )

            guard let preflight = try? RenderJobRunner.preflight(request: req) else {
                continue
            }
            let token = RenderCancellationToken()
            let cancelTriggerLock = OSAllocatedUnfairLock<CFAbsoluteTime>(initialState: 0.0)
            let cancelQueue = DispatchQueue(label: "com.macpoly.bench.cancel.\(idx)")
            cancelQueue.asyncAfter(deadline: .now() + .milliseconds(40)) {
                let now = CFAbsoluteTimeGetCurrent()
                cancelTriggerLock.withLock { $0 = now }
                token.cancel()
            }

            _ = RenderJobRunner.execute(
                jobID: RenderJobID(),
                request: req,
                preflight: preflight,
                backend: backend,
                cancellationToken: token
            )
            let doneTime = CFAbsoluteTimeGetCurrent()
            RenderCommand.cleanupTemporaryRenderFiles(in: outDir)
            let cancelTriggerTime = cancelTriggerLock.withLock { $0 }
            if cancelTriggerTime > 0 {
                cleanupSamples.append(max(0.0, (doneTime - cancelTriggerTime) * 1000.0))
            }
            try? FileManager.default.removeItem(at: outDir)
        }

        let summary = BenchmarkSampleSummary(samples: cleanupSamples)
        let worst = summary.max ?? Double.infinity
        let passed = !cleanupSamples.isEmpty && worst <= 5000.0
        return BenchmarkWorkloadReport(
            description: desc,
            measurementKind: renderer != nil ? "headless_offscreen_metal" : "headless_mock_backend",
            status: passed ? "pass" : "fail",
            targetP95Ms: nil,
            targetMedianMs: nil,
            targetPeakFootprintGiB: nil,
            targetCleanupMaxMs: 5000.0,
            triangleCount: 50_000,
            payloadBytes: nil,
            latencyMs: summary,
            secondaryLatencyMs: nil,
            peakFootprintBytes: currentPeakFootprintBytes(),
            notes: "Measures time from RenderCancellationToken.cancel() to clean termination and temp-file cleanup."
        )
    }

    // MARK: - Deterministic Fixture Helpers

    private static func generateDeterministicTextures(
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
            if let png = try? OffscreenRenderer.encodeSRGBPNG(
                rgba8Bytes: rgba,
                width: width,
                height: height,
                transparentBackground: false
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

    private static func buildGridSnapshot(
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

    private static func currentPeakFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let currentBytes = UInt64(info.phys_footprint)
        let peakBytes: UInt64 = info.ledger_phys_footprint_peak > 0 ? UInt64(info.ledger_phys_footprint_peak) : 0
        return max(currentBytes, peakBytes)
    }
}

private final class BenchmarkLocalFileSystem: StorageFileSystem {
    private let base = LocalFileSystem()

    func readData(at url: URL) throws -> Data { try base.readData(at: url) }
    func writeData(_ data: Data, to url: URL) throws { try base.writeData(data, to: url) }
    func createDirectory(at url: URL, withIntermediateDirectories: Bool) throws {
        try base.createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories)
    }
    func removeItem(at url: URL) throws { try base.removeItem(at: url) }
    func replaceItem(at destinationURL: URL, withItemAt sourceURL: URL) throws {
        try base.replaceItem(at: destinationURL, withItemAt: sourceURL)
    }
    func itemExists(at url: URL) -> Bool { base.itemExists(at: url) }
    func attributes(at url: URL) throws -> FileAttributes { try base.attributes(at: url) }
    func fileIdentity(at url: URL) throws -> FileIdentity { try base.fileIdentity(at: url) }
    func fsync(at url: URL) throws { try base.fsync(at: url) }
    func isSymlink(at url: URL) throws -> Bool { try base.isSymlink(at: url) }
    func contentsOfDirectory(at url: URL) throws -> [URL] { try base.contentsOfDirectory(at: url) }

    func availableSpaceBytes(at url: URL) throws -> UInt64 {
        let reported = try base.availableSpaceBytes(at: url)
        if reported > 0 { return reported }
        var probe = url
        let fm = FileManager.default
        while !fm.fileExists(atPath: probe.path) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        if let attrs = try? fm.attributesOfFileSystem(forPath: probe.path),
           let freeNum = attrs[.systemFreeSize] as? NSNumber,
           freeNum.int64Value > 0 {
            return freeNum.uint64Value
        }
        return reported
    }
}
