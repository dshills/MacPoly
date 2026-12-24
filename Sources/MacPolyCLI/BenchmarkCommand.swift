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

/// Storage-only reopen observations. MeshHandle is the reference type owned
/// by the value-typed snapshot. App window and document lifetimes are separate.
internal struct StorageReopenReport: Sendable, Codable {
    let repeatedDecodeMs: BenchmarkSampleSummary
    let footprintBeforeBytes: UInt64
    let footprintAfterEachCloseBytes: [UInt64]
    let retainedDecodedMeshCount: Int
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
    var encodedPackageBytes: Int64? = nil
    var reopen: StorageReopenReport? = nil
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
        if let part = options.waits { return MainActor.assumeIsolated { WaitBenchmark.run(part, options: options) } }
        if let scene = options.scenePath { return SceneBenchmark.run(scene, options) }
        let seed = options.seed
        let quick = options.quick

        CLIIO.writeStderr("MacPoly benchmark driver (seed=\(seed), quick=\(quick))...\n")

        // 1. Generate deterministic seed-421 meshes per ACCEPTANCE.md §3
        CLIIO.writeStderr("  [1/6] Generating seed-\(seed) geometry fixtures (50k, 250k, 1M triangles)...\n")
        // The canonical mesh digest includes its UUID. Give the two reported
        // fixtures stable, distinct identities so repeated runs can be compared.
        let grid50k = MeshHandle.sinusoidGrid(
            id: MeshID(uuidString: "45f46853-f1c6-4a4c-b858-000000050000")!,
            quadsX: 250,
            quadsZ: 100,
            sizeX: 20.0,
            sizeZ: 10.0,
            amplitude: 0.15,
            seed: seed
        )
        let grid250k = MeshHandle.sinusoidGrid(
            id: MeshID(uuidString: "45f46853-f1c6-4a4c-b858-000000250000")!,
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
        let textures8x2048 = BenchmarkFixtures.generateDeterministicTextures(count: 8, width: 2048, height: 2048, seed: seed)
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

        let peakFootprint = BenchmarkFixtures.currentPeakFootprintBytes()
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

        let snapshot = BenchmarkFixtures.buildGridSnapshot(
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
                peakFootprintBytes: BenchmarkFixtures.currentPeakFootprintBytes(),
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
            peakFootprintBytes: BenchmarkFixtures.currentPeakFootprintBytes(),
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

        let snapshot = BenchmarkFixtures.buildMaterialSnapshot(seed: seed, textures: textures)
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
                peakFootprintBytes: BenchmarkFixtures.currentPeakFootprintBytes(),
                notes: "Metal render failed: \(error.localizedDescription)"
            )
        }

        let summary = BenchmarkSampleSummary(samples: samples)
        let peakBytes = BenchmarkFixtures.currentPeakFootprintBytes()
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

        let snapshot = BenchmarkFixtures.buildGridSnapshot(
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
                peakFootprintBytes: BenchmarkFixtures.currentPeakFootprintBytes(),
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
            peakFootprintBytes: BenchmarkFixtures.currentPeakFootprintBytes(),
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
        let baseSnapshot = BenchmarkFixtures.buildGridSnapshot(meshes: [(grid50k, Transform.identity, nil)], materials: [:], images: [:])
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
            peakFootprintBytes: BenchmarkFixtures.currentPeakFootprintBytes(),
            notes: "Measures proportional vertex transform + display triangulation on 50k-triangle grid."
        )
    }

    private static func runPackageStorageBenchmark(
        grid250k: MeshHandle,
        textures: [ImageResource],
        seed: UInt32,
        quick: Bool
    ) -> BenchmarkWorkloadReport {
        let targetMiB = quick ? 32 : 100
        let desc = "\(targetMiB) MiB package decode and verified atomic replacement (storage only)"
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

        let mib: Int64 = 1_024 * 1_024
        let targetBytes = Int64(targetMiB) * mib
        var snapshot = BenchmarkFixtures.buildStorageSnapshot(grid250k: grid250k, textures: textures,
                                                              seed: seed, targetMiB: targetMiB)
        let fs = BenchmarkLocalFileSystem()
        let writer = PackageWriter(fileSystem: fs)
        let reader = PackageReader(fileSystem: fs)
        let trials = quick ? 2 : 5
        var saveMs: [Double] = []
        var openMs: [Double] = []
        var measuredPayloadBytes: Int64 = 0
        var encodedPackageBytes: Int64 = 0
        var reopen: StorageReopenReport?
        do {
            let seedURL = tempRoot.appendingPathComponent("fixture.macpoly", isDirectory: true)
            let initial = try writer.write(snapshot: snapshot, to: seedURL)
            snapshot.generation = initial.generation
            let expected = snapshot.semanticHash()
            for idx in 0..<trials {
                let pkgURL = tempRoot.appendingPathComponent("bench_\(idx).macpoly", isDirectory: true)
                try FileManager.default.copyItem(at: seedURL, to: pkgURL)
                defer { try? FileManager.default.removeItem(at: pkgURL) }
                let manifestURL = pkgURL.appendingPathComponent("manifest.json")
                let options = PackageWriteOptions(expectedGeneration: initial.generation,
                                                  expectedFileIdentity: try fs.fileIdentity(at: manifestURL))
                let start = DispatchTime.now().uptimeNanoseconds
                let writeRes = try writer.write(snapshot: snapshot, to: pkgURL, options: options)
                let saved = DispatchTime.now().uptimeNanoseconds
                let loaded = try reader.read(at: pkgURL)
                let opened = DispatchTime.now().uptimeNanoseconds
                saveMs.append(Double(saved - start) / 1_000_000)
                openMs.append(Double(opened - saved) / 1_000_000)
                measuredPayloadBytes = writeRes.manifest.inventory.reduce(0) { $0 + Int64($1.bytes) }
                encodedPackageBytes = measuredPayloadBytes + Int64(try fs.attributes(at: manifestURL).size)
                guard abs(encodedPackageBytes - targetBytes) <= mib, textures.count == 8, !snapshot.meshes.isEmpty,
                      loaded.manifest.generation == initial.generation + 1,
                      loaded.fileIdentity == writeRes.fileIdentity,
                      loaded.snapshot.documentID == snapshot.documentID, !loaded.requiresRepair,
                      !loaded.snapshot.isReadOnly, loaded.snapshot.semanticHash() == expected else {
                    throw StorageError.inventoryMismatch(member: "benchmark",
                        detail: "Unexpected encoded size (\(encodedPackageBytes) bytes), fixture, generation or reopened contents.")
                }
            }
            if !quick {
                reopen = try repeatedStorageReads(url: seedURL, reader: reader, expected: snapshot)
            }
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
                peakFootprintBytes: BenchmarkFixtures.currentPeakFootprintBytes(),
                notes: "Package I/O failed: \(error.localizedDescription)"
            )
        }

        let openSummary = BenchmarkSampleSummary(samples: openMs)
        let saveSummary = BenchmarkSampleSummary(samples: saveMs)
        let passed = (openSummary.median ?? .infinity) <= 5000 && (saveSummary.median ?? .infinity) <= 5000
            && (quick || reopen?.retainedDecodedMeshCount == 0)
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
            peakFootprintBytes: BenchmarkFixtures.currentPeakFootprintBytes(),
            notes: "latencyMs measures verified decode through snapshot creation. secondaryLatencyMs measures existing package replacement with staged readback and flushes. Reopen validation is outside both clocks. No usable viewport or cold-launch measurement. seed=\(seed).",
            encodedPackageBytes: encodedPackageBytes,
            reopen: reopen
        )
    }

    private static func repeatedStorageReads(url: URL, reader: PackageReader, expected: DocumentSnapshot) throws -> StorageReopenReport {
        final class MeshReference {
            weak var value: MeshHandle?
            init(_ mesh: MeshHandle) { value = mesh }
        }
        var decodeMs: [Double] = []
        var footprints: [UInt64] = []
        var retained = 0
        let baseline = BenchmarkFixtures.footprintBytes().current
        let expectedHash = expected.semanticHash()
        for _ in 0..<50 {
            let handles = try autoreleasepool {
                let start = DispatchTime.now().uptimeNanoseconds
                let loaded = try reader.read(at: url)
                decodeMs.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                guard loaded.snapshot.documentID == expected.documentID, !loaded.requiresRepair,
                      loaded.snapshot.generation == expected.generation,
                      loaded.snapshot.semanticHash() == expectedHash else {
                    throw StorageError.inventoryMismatch(member: "benchmark", detail: "Repeated open changed the document.")
                }
                return loaded.snapshot.meshes.values.map(MeshReference.init)
            }
            retained += handles.filter { $0.value != nil }.count
            footprints.append(BenchmarkFixtures.footprintBytes().current)
        }
        return StorageReopenReport(repeatedDecodeMs: BenchmarkSampleSummary(samples: decodeMs),
            footprintBeforeBytes: baseline, footprintAfterEachCloseBytes: footprints, retainedDecodedMeshCount: retained)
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

        let snapshot = BenchmarkFixtures.buildGridSnapshot(meshes: [(grid50k, .identity, nil)], materials: [:], images: [:])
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
            peakFootprintBytes: BenchmarkFixtures.currentPeakFootprintBytes(),
            notes: "Measures time from RenderCancellationToken.cancel() to clean termination and temp-file cleanup."
        )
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
