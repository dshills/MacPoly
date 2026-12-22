// Native on-screen timing probe. Build alongside the same fixture helpers as macpoly benchmark.
import AppKit
import MetalKit
import QuartzCore
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import PolyJobs

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

@main @MainActor
final class PresentationProbe {
    private let renderer = MetalViewportRenderer()
    private let evaluator = SceneEvaluator()
    private let view = MTKView(frame: .zero)
    private var window: NSWindow!
    private var serial: UInt64 = 0
    private var rows: [[String: Any]] = []
    private var outstanding: [(input: UInt64, packet: RenderPacket, step: Int)] = []
    private var orbit: Bool { mode == "solid" || mode == "material" }
    private var retries = 0
    private var stale = 0
    private var mode = ""
    private var step = -3
    private let count: Int
    private let target: CGSize
    private let display: NSScreen
    private let supersampled: Bool
    private let output: URL
    private let seed: UInt32 = 421
    private var base = DocumentSnapshot.makeDefault()
    private var mesh: MeshHandle?
    private var expectedCount = 0
    private var modes = ["solid", "material", "pick", "edit", "stack"]
    private var lastTime = 0.0
    private var openTime: Double?
    private var package: URL?
    private let queue = RenderJobQueue()
    private var job: RenderJobID?
    private var cancelMs: Double?
    private var jobURL: URL { output.appendingPathExtension("background.png") }

    // Build separately so encoding, allocation and fixture ownership do not
    // enter the process used to measure open and peak memory.
    static func makeFixture(at url: URL) throws {
        let grid = MeshHandle.sinusoidGrid(quadsX: 500, quadsZ: 250, sizeX: 20, sizeZ: 10, amplitude: 0.15, seed: 421)
        let textures = BenchmarkFixtures.generateDeterministicTextures(count: 8, width: 2048, height: 2048, seed: 421)
        let snapshot = BenchmarkFixtures.buildStorageSnapshot(grid250k: grid, textures: textures, seed: 421)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw Failure("Fixture already exists") }
        let saved = try PackageWriter().write(snapshot: snapshot, to: url)
        let manifest = try Data(contentsOf: url.appendingPathComponent("manifest.json"))
        let bytes = saved.manifest.inventory.reduce(UInt64(manifest.count)) { $0 + $1.bytes }
        guard (99 << 20 ... 101 << 20).contains(Int(bytes)) else { throw Failure("Invalid package size") }
        print(bytes)
    }

    func startBackground() async throws {
        let scene = DocumentSnapshot.makeDefault()
        let backend = try PathTracedFrameRenderBackend(settings: .init(samplesPerPixel: 4096, maxBounces: 6))
        let request = RenderJobRequest(snapshot: scene, settings: .init(width: 960, height: 540),
            target: .singleFrame(frame: 0, outputURL: jobURL), rendererBuild: backend.rendererBuild)
        let id = try await queue.submit(request, backend: backend)
        for _ in 0..<200 {
            if let progress = await queue.progress(for: id) {
                if progress.state == .running { job = id; return }
                if progress.state.isTerminal { throw Failure("Background job terminated before measurement") }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw Failure("Background render never started")
    }

    func cancelBackground(_ id: RenderJobID) async throws {
        let before = await queue.progress(for: id)
        guard before?.state == .running else {
            throw Failure("No overlapping job. State \(String(describing: before?.state)), \(before?.errorMessage ?? "no message")")
        }
        let start = CACurrentMediaTime()
        await queue.cancel(jobID: id)
        let result = await queue.waitForJob(id)
        guard result.state == .cancelled, !FileManager.default.fileExists(atPath: jobURL.path) else {
            throw Failure("Background output was published or cancellation failed")
        }
        cancelMs = 1000 * (CACurrentMediaTime() - start)
    }

    init(path: String, count: Int, package: String?, index: Int, double: Bool) throws {
        self.count = count
        self.output = URL(fileURLWithPath: path)
        guard NSScreen.screens.indices.contains(index), renderer.isDeviceAvailable else {
            throw Failure("Requested Metal display unavailable")
        }
        let screen = NSScreen.screens[index]
        display = screen
        supersampled = double
        target = double ? CGSize(width: 3840, height: 2160) : CGSize(width: 1920, height: 1080)
        let scale = screen.backingScaleFactor
        let rect = NSRect(x: 0, y: 0, width: double ? 1920 : 1920 / scale, height: double ? 1080 : 1080 / scale)
        guard rect.width <= screen.visibleFrame.width, rect.height <= screen.visibleFrame.height else {
            throw Failure("A display with at least 1920 × 1080 visible pixels is required")
        }
        window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "MacPoly viewport measurement"
        view.frame = rect
        window.contentView = view
        window.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - rect.width / 2,
                                      y: screen.visibleFrame.midY - rect.height / 2))
        renderer.attach(to: view)
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 120
        renderer.onPresentation = { [weak self] frame in
            guard let self else { return }
            do { try self.receive(frame) } catch { self.fail(error) }
        }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        if double {
            view.autoResizeDrawable = false
            view.drawableSize = target
            renderer.backingPropertiesChanged()
        }
        if let package {
            self.package = URL(fileURLWithPath: package)
            modes.insert("open", at: 0)
        }
    }

    func begin() throws {
        guard !modes.isEmpty else { try finish(); return }
        mode = modes.removeFirst()
        step = mode == "open" ? 0 : -3
        lastTime = 0
        renderer.shadingMode = mode == "material" ? .materialPreview : .solid
        renderer.overlayContext = .init()
        evaluator.clearCaches()
        if mode == "open", let package {
            openTime = CACurrentMediaTime()
            base = try PackageReader().read(at: package).snapshot
            guard !base.isReadOnly, !base.meshes.isEmpty else { throw Failure("Document is not editable") }
        } else if mode == "material" {
            let textures = BenchmarkFixtures.generateDeterministicTextures(count: 8, width: 2048, height: 2048, seed: seed)
            guard Set(textures.map(\.sha256)).count == 8 else { throw Failure("Requires eight distinct textures") }
            base = BenchmarkFixtures.buildMaterialSnapshot(seed: seed, textures: textures)
            expectedCount = 1_000_000
        } else if mode != "open" {
            let small = mode == "edit" || mode == "stack"
            let grid = MeshHandle.sinusoidGrid(quadsX: small ? 250 : 500, quadsZ: small ? 100 : 250,
                sizeX: 20, sizeZ: 10, amplitude: 0.15, seed: seed)
            mesh = grid
            base = BenchmarkFixtures.buildGridSnapshot(meshes: [(grid, .identity, nil)], materials: [:], images: [:])
            expectedCount = small ? 50_000 : 250_000
        }
        try submit()
    }

    func submit() throws {
        guard window.screen == display, view.drawableSize == target else {
            throw Failure("Unexpected display or drawable size: \(view.drawableSize)")
        }
        if mode == "solid", step == 0, let job {
            Task {
                do { try await cancelBackground(job) } catch { fail(error) }
            }
        }
        serial = renderer.recordInput()
        var scene = base
        var selection = SelectionState()
        let angle = mode == "solid" || mode == "material" ? Double(step) * 2 * .pi / Double(count) : 0
        let r = mode == "material" ? 34.0 : 20.0
        let camera = CameraOverride.lookAt(eye: SIMD3(sin(angle)*r, mode == "material" ? 22 : 14, cos(angle)*r), target: .zero)
        if mode == "pick" && step > -3 {
            let center = SIMD2(Double(view.bounds.midX), Double(view.bounds.midY))
            guard case .hit(let pickedID) = renderer.pickObjectID(at: center, expectedContext: renderer.currentPickContextToken()),
                  base.objects[pickedID]?.kind.meshData != nil else { throw Failure("Missing visible center hit") }
            if step.isMultiple(of: 2) {
                selection = SelectionState(selectedObjectIDs: [pickedID], activeObjectID: pickedID)
            }
            renderer.overlayContext = ViewportOverlayContext(selection: selection)
        } else if mode == "edit", let mesh {
            let v = mesh.vertices[mesh.vertexCount / 2]
            let delta = Transform(translation: SIMD3(0, Double((step + 3) % 5 + 1) * 0.01, 0))
            let result = try mesh.transformVertices(vertexIDs: [v.id], transform: delta.matrix,
                pivot: SIMD3<Double>(pgVec3d: v.position), proportional: true,
                proportionalRadius: mesh.bounds.diagonal * 0.02, falloff: .smooth).get()
            scene.meshes[mesh.meshID] = result.mesh
            scene.revision += UInt64(step + 4)
        } else if mode == "stack", let obj = scene.objects.values.first(where: { $0.kind.meshData != nil }),
                  var data = obj.kind.meshData {
            data.modifiers = [ModifierSpec(kind: .simpleDeform(mode: .twist, axis: .x,
                angleDegrees: Double(step + 4) * 0.5, factor: 0.1))]
            scene.objects[obj.id]?.kind = .mesh(data)
            scene.revision += UInt64(step + 4)
        }
        let packet = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full, selection: selection,
            cameraOverride: mode == "open" ? nil : camera, aspectRatio: 16.0 / 9)
        guard !packet.hasBlockingErrors, mode == "open" || packet.stats.visibleTriangleCount == expectedCount,
              packet.instances.filter(\.isSelected).count == selection.selectedObjectIDs.count else {
            throw Failure("Incorrect packet for \(mode) with \(packet.stats.visibleTriangleCount) visible triangles")
        }
        renderer.currentPacket = packet
        outstanding.append((serial, packet, step))
        let id = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            if let self, self.outstanding.contains(where: { $0.input == id }) {
                self.fail(Failure("No verified presentation for \(self.mode) input \(id) after \(self.stale) stale frames. " +
                             "\(self.renderer.diagnostics()) \(String(describing: self.renderer.lastPresentation))"))
            }
        }
        if view.isPaused { view.draw() }
        redrawIfDropped(serial)
        step += 1
        // Keep two poses in flight for throughput. Interactions remain serialized.
        if orbit, outstanding.count == 1, step > -2, step < count, view.isPaused {
            // Give WindowServer a chance to latch the initial pose before
            // ramping up. Later submissions follow presentation callbacks.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) { [weak self] in
                guard let self, self.serial == id, self.outstanding.count == 1 else { return }
                do { try self.submit() } catch { self.fail(error) }
            }
        }
    }

    func redrawIfDropped(_ expected: UInt64) {
        // A screen transition can discard a drawable. Preserve the original
        // input timestamp and report the additional work rather than resampling.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.outstanding.contains(where: { $0.input == expected }) else { return }
            if !self.window.occlusionState.contains(.visible), self.lastTime > 0 || self.mode != "open" {
                self.fail(Failure("Window occluded while waiting for \(self.mode) input \(expected)"))
            }
            guard self.outstanding.count == 1, self.serial == expected else { return }
            self.retries += 1
            self.view.draw()
            self.redrawIfDropped(expected)
        }
    }

    func receive(_ sample: ViewportPresentation) throws {
        guard let first = outstanding.first, first.input == sample.inputSerial else { stale += 1; return }
        guard window.occlusionState.contains(.visible) else {
            throw Failure("Window occluded at presentation of \(mode) input \(first.input)")
        }
        let packet = first.packet
        guard sample.isCurrent || (orbit && outstanding.count == 2),
              sample.packetIdentity == packet.packetIdentity, sample.revision == packet.documentRevision,
              sample.documentID == packet.documentID, sample.quality == .full,
              sample.cameraSignature == PickContextToken.hashCamera(packet.activeCamera),
              let inputTime = sample.inputTime, inputTime <= sample.drawTime else { stale += 1; return }
        let latency = (sample.presentedTime - inputTime) * 1000
        guard sample.drawableWidth == Int(target.width), sample.drawableHeight == Int(target.height) else { throw Failure("Drawable size changed") }
        outstanding.removeFirst()
        view.isPaused = true
        var row: [String: Any] = [
            "workload": mode, "step": first.step, "current": sample.isCurrent, "packet": sample.packetIdentity.uuidString,
            "input": first.input, "revision": sample.revision, "frame": sample.frameSerial,
            "drawTime": sample.drawTime, "presentedTime": sample.presentedTime,
            "inputTime": inputTime, "latencyMs": latency,
            "camera": String(sample.cameraSignature), "triangles": packet.stats.visibleTriangleCount,
            "meshBlit": sample.meshBlitBytes, "meshUpload": sample.meshUploadBytes, "instanceUpload": sample.instanceUploadBytes,
            "overlayUpload": sample.overlayUploadBytes, "textureUpload": sample.textureUploadBytes, "footprint": BenchmarkFixtures.footprintBytes().current
        ]
        if lastTime > 0 { row["intervalMs"] = (sample.presentedTime - lastTime) * 1000 }
        if mode == "open", let start = openTime { row["openToPresentMs"] = (sample.presentedTime - start) * 1000 }
        rows.append(row)
        lastTime = sample.presentedTime
        if mode == "open" || (step == count && outstanding.isEmpty) { try begin() }
        else if step < count { try submit() }
    }

    func finish() throws {
        guard job == nil || cancelMs != nil else { throw Failure("Cancellation was not observed") }
        var data: [String: Any] = [
            "clock": "CAMetalDrawable.presentedTime", "seed": seed, "width": view.drawableSize.width, "height": view.drawableSize.height,
            "points": [view.bounds.width, view.bounds.height], "display": display.localizedName,
            "maxHz": display.maximumFramesPerSecond, "requested2x": supersampled,
            "simulated2x": supersampled && window.backingScaleFactor != 2,
            "device": renderer.device?.name ?? "", "scale": window.backingScaleFactor,
            "retries": retries, "stale": stale, "samples": rows, "peakBytes": BenchmarkFixtures.currentPeakFootprintBytes()
        ]
        if let cancelMs { data["cancelMs"] = cancelMs }
        try JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys])
            .write(to: output, options: .withoutOverwriting)
        window.orderOut(nil)
        exit(0)
    }

    func fail(_ error: Error) -> Never {
        FileHandle.standardError.write(Data("Presentation unverified: \(error)\n".utf8))
        exit(3)
    }

    static func main() throws {
        let args = CommandLine.arguments
        if args.count == 3 && args[1] == "--make-fixture" {
            try makeFixture(at: URL(fileURLWithPath: args[2]))
            return
        }
        let contended = args.contains("--contended")
        let env = ProcessInfo.processInfo.environment
        let index = Int(env["MACPOLY_PROBE_SCREEN"] ?? "0") ?? -1
        guard args.count == 3 || args.count == 4 || contended, let n = Int(args[2]), (3...240).contains(n) else {
            throw Failure("Usage: presentation output.json sampleCount [package]")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let probe = try PresentationProbe(path: args[1], count: n, package: args.count > 3 ? args[3] : nil,
                                          index: index, double: env["MACPOLY_PROBE_2X"] == "1")
        Task { @MainActor in
            do {
                if contended { try await probe.startBackground() }
                try probe.begin()
            } catch { probe.fail(error) }
        }
        app.run()
    }
}
