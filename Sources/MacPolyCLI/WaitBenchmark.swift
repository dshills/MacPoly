import AppKit
import Foundation
import MetalKit
import simd
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyMetal

/// Times what a person waits for in one scene, through the same canvas and path tracer as the app.
/// Run each part in its own process, so the first open is a first open and memory peaks stay apart.
/// `Scripts/Performance/speed.py` runs all scenes and compares them with the targets.
@MainActor
enum WaitBenchmark {
    enum Part: String, CaseIterable, Sendable { case live, traced, reference, final }

    struct Picture: Codable, Sendable {
        let samples: Int
        let denoised: Bool
        let milliseconds: Double
        let similarity: Double?
    }

    struct Report: Codable, Sendable {
        let scene: String
        let part: String
        let device: String
        var triangles = 0
        var instances = 0
        /// Times in milliseconds, each until the graphics chip has finished.
        var timings: [String: BenchmarkSampleSummary] = [:]
        /// Time from the start of a picture until it had this many samples, and how close it then was.
        var pictures: [Picture] = []
        var peakFootprintBytes: UInt64 = 0
        /// The most seen after a step. Short peaks within a step are missed.
        var graphicsBytes: UInt64 = 0
        var thermalState = 0
        var notes: [String] = []
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static let livePixels = (width: 2560, height: 1440)
    static let finalPixels = (width: 1920, height: 1080)
    static let referenceSamples = 4096
    static let bounces = 6

    static func run(_ part: Part, options: BenchmarkOptions) -> CLIExitCode {
        guard let path = options.scenePath else { return .invalidInput }
        let url = URL(fileURLWithPath: path)
        do {
            guard !RenderCommand.isForceNoMetalEnabled(), let device = MTLCreateSystemDefaultDevice() else { throw Failure("No Metal device.") }
            let folder = URL(fileURLWithPath: options.referencePath ?? ".build/speed/references", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var report = Report(scene: url.deletingPathExtension().lastPathComponent, part: part.rawValue, device: device.name)
            switch part {
            case .live: try live(url, device, options.quick, folder, &report)
            case .traced: try traced(url, device, options.quick, folder, &report)
            case .reference: try reference(url, device, options.quick, folder, &report)
            case .final: try final(url, device, options.quick, folder, &report)
            }
            report.peakFootprintBytes = BenchmarkFixtures.currentPeakFootprintBytes()
            report.graphicsBytes = max(report.graphicsBytes, UInt64(device.currentAllocatedSize))
            report.thermalState = ProcessInfo.processInfo.thermalState.rawValue
            let json = CLIIO.encodeJSON(report)
            if let output = options.outputPath {
                try ExportCommand.atomicWriteFile(data: Data(json.utf8), to: URL(fileURLWithPath: output), overwrite: true)
            }
            if options.json || options.outputPath == nil { CLIIO.writeStdout(json) }
            return .ok
        } catch {
            CLIIO.writeStderr("error [benchmark.\(part.rawValue)]: \(error.localizedDescription)\n")
            return .invalidInput
        }
    }

    // MARK: - Shared pieces

    private static func milliseconds(_ body: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    /// The canvas without a window. The time a display takes to show a finished frame is not included.
    @MainActor
    private final class Canvas {
        final class View: MTKView {
            var shown: (any CAMetalDrawable)?
            override var currentDrawable: (any CAMetalDrawable)? {
                let next = super.currentDrawable
                if let next { shown = next }
                return next
            }
        }
        let renderer: MetalViewportRenderer
        let view: View
        let queue: any MTLCommandQueue

        init(_ device: any MTLDevice, width: Int, height: Int) throws {
            NSApplication.shared.setActivationPolicy(.prohibited)
            renderer = MetalViewportRenderer(device: device)
            guard let queue = renderer.commandQueue else { throw Failure("The canvas has no graphics queue.") }
            self.queue = queue
            view = View(frame: NSRect(x: 0, y: 0, width: width / 2, height: height / 2), device: device)
            renderer.attach(to: view)
            view.autoResizeDrawable = false
            view.drawableSize = CGSize(width: width, height: height)
            renderer.shadingMode = .sceneLit
        }

        /// Shows a project without its own light on the stage, as the app does.
        func dress(for packet: RenderPacket) {
            guard ViewStage.suits(packet) else { return }
            renderer.shadingMode = .materialPreview
            renderer.stage = ViewStage(look: .goldenHour, isDark: false)
        }

        /// Draws one frame and waits for the graphics chip. Returns the part of the time spent on the processor.
        @discardableResult
        func draw(_ packet: RenderPacket) throws -> Double {
            view.shown = nil
            let before = renderer.diagnostics().renderedFrameCount
            let encoding = WaitBenchmark.milliseconds {
                renderer.currentPacket = packet
                view.draw()
            }
            guard let fence = queue.makeCommandBuffer() else { throw Failure("Could not make a fence.") }
            fence.commit()
            fence.waitUntilCompleted()
            guard fence.status == .completed, renderer.diagnostics().renderedFrameCount == before + 1 else {
                throw Failure("The canvas did not draw a frame.")
            }
            return encoding
        }

        /// Waits until the ray traced view has counted its picture, which it does on the main thread after the graphics chip has
        /// finished. Call it outside the measured time. The view asks for more pictures meanwhile, and none may be drawn.
        func settle(_ samples: Int) throws {
            let delegate = view.delegate, limit = Date(timeIntervalSinceNow: 5)
            view.delegate = nil
            defer { view.delegate = delegate }
            while renderer.pathTraceSampleCount < samples, Date() < limit {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
            let count = renderer.pathTraceSampleCount
            guard count == samples else { throw Failure("The ray traced view has \(count) samples and not \(samples). It fell back to the plain view or started again.") }
        }

        /// The last frame as RGBA.
        func pixels() throws -> [UInt8] {
            guard let texture = view.shown?.texture, let command = queue.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder(),
                  let buffer = queue.device.makeBuffer(length: texture.width * texture.height * 4, options: .storageModeShared) else {
                throw Failure("Could not read the canvas.")
            }
            let size = MTLSize(width: texture.width, height: texture.height, depth: 1)
            blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: size, to: buffer,
                      destinationOffset: 0, destinationBytesPerRow: texture.width * 4, destinationBytesPerImage: buffer.length)
            blit.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            guard command.status == .completed else { throw Failure("Could not read the canvas.") }
            var out = [UInt8](UnsafeRawBufferPointer(start: buffer.contents(), count: buffer.length))
            for i in stride(from: 0, to: out.count, by: 4) { out.swapAt(i, i + 2) }
            return out
        }
    }

    /// Turns 15 degrees to either side, around the middle distance of what the scene's own camera sees.
    /// The middle of the whole scene can lie far behind the subject when there is sea or sky around it.
    private static func orbit(_ packet: RenderPacket) -> (Double) -> CameraOverride {
        let camera = packet.activeCamera
        let depths = seen(packet, camera.viewProjMatrix, within: 0.6).sorted()
        let pivot = camera.position + camera.forward * (depths.isEmpty ? 5 : depths[depths.count / 2])
        let offset = camera.position - pivot
        return { t in
            let a = sin(t * 2 * .pi) * .pi / 12
            let turned = SIMD3(offset.x * cos(a) + offset.z * sin(a), offset.y, offset.z * cos(a) - offset.x * sin(a))
            return .lookAt(eye: pivot + turned, target: pivot, projection: camera.projection, near: camera.near,
                           far: camera.far, aspectRatio: camera.aspectRatio)
        }
    }

    /// Distances to the objects whose middle lies inside the given part of the picture.
    private static func seen(_ packet: RenderPacket, _ matrix: simd_double4x4, within part: Double) -> [Double] {
        packet.instances.filter { $0.viewportVisible && $0.worldBounds.isValid }.compactMap { instance in
            let clip = matrix * SIMD4(instance.worldBounds.center, 1)
            return clip.w > 0 && abs(clip.x) < part * clip.w && abs(clip.y) < part * clip.w ? clip.w : nil
        }
    }

    private static func load(_ url: URL) throws -> DocumentSnapshot { try PackageReader().read(at: url).snapshot }

    private static func aspect(_ pixels: (width: Int, height: Int)) -> Double { Double(pixels.width) / Double(pixels.height) }

    // MARK: - Live view

    private static func live(_ url: URL, _ device: any MTLDevice, _ quick: Bool, _ folder: URL, _ report: inout Report) throws {
        let size = livePixels
        var canvas: Canvas!
        report.timings["canvasSetup"] = .init(samples: [try milliseconds { canvas = try Canvas(device, width: size.width, height: size.height) }])
        let evaluator = SceneEvaluator()
        var scene: DocumentSnapshot!, packet: RenderPacket!
        let read = try milliseconds { scene = try load(url) }
        let solve = milliseconds { packet = evaluator.evaluate(snapshot: scene, frame: 0, quality: .viewport, aspectRatio: aspect(size)) }
        guard !packet.hasBlockingErrors else { throw Failure("The scene could not be evaluated.") }
        canvas.dress(for: packet)
        let first = try milliseconds { try canvas.draw(packet) }
        report.timings["open"] = .init(samples: [read + solve + first])
        report.timings["openRead"] = .init(samples: [read])
        report.timings["openEvaluate"] = .init(samples: [solve])
        report.timings["openFirstFrame"] = .init(samples: [first])
        report.triangles = packet.stats.visibleTriangleCount
        report.instances = packet.instances.count + packet.instanceBatches.count
        // The first run keeps its opening picture, and later runs are compared with it to notice a changed look.
        let opening = try canvas.pixels(), kept = folder.appendingPathComponent("\(report.scene)-live.rgba")
        if let earlier = try? Data(contentsOf: kept) {
            report.pictures = [.init(samples: 1, denoised: false, milliseconds: read + solve + first,
                                     similarity: ImageSimilarity.score(opening, [UInt8](earlier), width: size.width, height: size.height))]
        } else {
            try ExportCommand.atomicWriteFile(data: Data(opening), to: kept, overwrite: true)
            try save(opening, size, folder.appendingPathComponent("\(report.scene)-live.png"))
        }

        // A turn that loses its subject would look fast.
        let whole = seen(packet, packet.activeCamera.viewProjMatrix, within: 1).count
        for t in [0.25, 0.75] {
            let turned = evaluator.reproject(packet, cameraOverride: orbit(packet)(t))
            let left = seen(turned, turned.activeCamera.viewProjMatrix, within: 1).count
            guard left * 2 >= whole else { throw Failure("The turn loses sight of the scene: \(left) of \(whole) objects stay in view.") }
            report.notes.append("\(left) of \(whole) objects in view at one end of the turn.")
        }
        let count = quick ? 20 : 100
        /// Turns the view, and splits each frame into processor work and the wait for the graphics chip.
        func turn(_ name: String, _ canvas: Canvas, _ start: RenderPacket) throws {
            let path = orbit(start)
            var total: [Double] = [], processor: [Double] = [], current = start
            for i in -5..<count {
                try autoreleasepool {
                    var encoding = 0.0, moving = 0.0
                    let all = try milliseconds {
                        moving = milliseconds { current = evaluator.reproject(current, cameraOverride: path(Double(i) / Double(count))) }
                        encoding = try canvas.draw(current)
                    }
                    if i >= 0 { total.append(all); processor.append(moving + encoding) }
                }
            }
            report.timings[name] = .init(samples: total)
            report.timings[name + "Processor"] = .init(samples: processor)
        }
        try turn("turn", canvas, packet)
        report.notes.append("The turn was drawn at \(Int((canvas.renderer.lastSceneScale * 100).rounded())) percent of the width and height.")
        try save(canvas.pixels(), size, folder.appendingPathComponent("\(report.scene)-moving.png"))
        canvas.renderer.adaptsToMotion = false
        try turn("turnAllPixels", canvas, packet)
        try canvas.draw(evaluator.reproject(packet, cameraOverride: orbit(packet)(0.25)))
        try save(canvas.pixels(), size, folder.appendingPathComponent("\(report.scene)-turned.png"))

        // Each change gets a new value every time, like dragging a slider.
        func change(_ name: String, _ edit: (inout DocumentSnapshot, Int) -> Void) throws {
            var total: [Double] = [], solving: [Double] = []
            for i in -3..<(quick ? 10 : 40) {
                try autoreleasepool {
                    var next = scene!
                    edit(&next, i + 4)
                    next.revision &+= UInt64(i + 4)
                    var evaluation = 0.0
                    let all = try milliseconds {
                        evaluation = milliseconds {
                            packet = evaluator.evaluate(snapshot: next, frame: 0, quality: .viewport, aspectRatio: aspect(size))
                        }
                        try canvas.draw(packet)
                    }
                    if i >= 0 { total.append(all); solving.append(evaluation) }
                }
            }
            report.timings[name] = .init(samples: total)
            report.timings[name + "Evaluate"] = .init(samples: solving)
        }
        let visible = packet.instances.filter(\.viewportVisible).compactMap { instance -> SceneObject? in scene.objects[instance.objectID] }
        if let id = visible.flatMap({ $0.kind.meshData?.materialSlots ?? [] }).compactMap({ $0 }).first(where: { scene.materials[$0] != nil }) {
            try change("changeMaterial") { $0.materials[id]!.roughnessFactor = 0.2 + 0.015 * Double($1) }
        } else { report.notes.append("No material to change.") }
        if let light = scene.objects.values.filter({ $0.kind.lightData != nil }).min(by: { $0.name < $1.name }),
           let data = light.kind.lightData {
            try change("changeLight") {
                var brighter = data
                brighter.intensity = max(data.intensity, 0.1) * (1 + 0.01 * Double($1))
                $0.objects[light.id]!.kind = .light(brighter)
            }
        } else { report.notes.append("No light to change.") }
        if let object = visible.first(where: { $0.kind.meshData != nil }) {
            try change("changePosition") { $0.objects[object.id]!.transform.translation.y += 0.001 * Double($1) }
        }

        // Where the time goes: the same turn with one thing taken away.
        var plain = scene!
        plain.environment.postProcess = PostProcessSettings()
        plain.environment.postProcess.fxaaEnabled = false
        plain.revision &+= 1_000
        try turn("turnWithoutEffects", canvas, evaluator.evaluate(snapshot: plain, frame: 0, quality: .viewport, aspectRatio: aspect(size)))
        report.graphicsBytes = UInt64(device.currentAllocatedSize)
        let small = try Canvas(device, width: size.width / 2, height: size.height / 2)
        small.dress(for: packet)
        small.renderer.adaptsToMotion = false
        try turn("turnQuarterPixels", small, evaluator.evaluate(snapshot: scene, frame: 0, quality: .viewport, aspectRatio: aspect(size)))
    }

    // MARK: - Ray traced view

    private static func traced(_ url: URL, _ device: any MTLDevice, _ quick: Bool, _ folder: URL, _ report: inout Report) throws {
        guard MetalPathTracer.isSupported(device: device) else { throw Failure("This Mac cannot trace rays.") }
        let size = livePixels, scene = try load(url), evaluator = SceneEvaluator()
        let canvas = try Canvas(device, width: size.width, height: size.height)
        var packet = evaluator.evaluate(snapshot: scene, frame: 0, quality: .viewport, aspectRatio: aspect(size))
        guard !packet.hasBlockingErrors else { throw Failure("The scene could not be evaluated.") }
        report.triangles = packet.stats.visibleTriangleCount
        report.instances = packet.instances.count + packet.instanceBatches.count
        try canvas.draw(packet)
        canvas.renderer.shadingMode = .pathTraced
        canvas.renderer.adaptsToMotion = false
        report.timings["tracedSwitchOn"] = .init(samples: [try milliseconds { try canvas.draw(packet) }])
        try canvas.settle(1)

        // Turning the view starts the picture again, so this is the usual wait for a first picture.
        let path = orbit(packet)
        var first: [Double] = []
        for i in 1...(quick ? 3 : 10) {
            first.append(try milliseconds {
                packet = evaluator.reproject(packet, cameraOverride: path(Double(i) / 40))
                try canvas.draw(packet)
            })
            try canvas.settle(1)
        }
        report.timings["tracedFirstPicture"] = .init(samples: first)

        // What a person sees first after a single change: the picture at half size.
        canvas.renderer.adaptsToMotion = true
        var looks: [Double] = []
        for i in 1...(quick ? 3 : 10) {
            Thread.sleep(forTimeInterval: 0.3)
            looks.append(try milliseconds {
                packet = evaluator.reproject(packet, cameraOverride: path(Double(i) / 40 + 0.005))
                try canvas.draw(packet)
            })
            try canvas.settle(1)
        }
        report.timings["tracedFirstLook"] = .init(samples: looks)

        // A hand on the mouse changes the camera more often than this view can draw.
        canvas.renderer.adaptsToMotion = true
        var moving: [Double] = []
        for i in 1...(quick ? 5 : 13) {
            let ahead = evaluator.reproject(packet, cameraOverride: path(Double(i) / 40 + 0.01))
            packet = evaluator.reproject(packet, cameraOverride: path(Double(i) / 40 + 0.02))
            let time = try milliseconds {
                canvas.renderer.currentPacket = ahead
                try canvas.draw(packet)
            }
            try canvas.settle(1)
            if i > 3 { moving.append(time) }
        }
        report.timings["tracedTurn"] = .init(samples: moving)
        canvas.renderer.adaptsToMotion = false

        let last = quick ? 64 : 256, shown = canvas.renderer.maxViewportPathTraceSamples
        packet = evaluator.reproject(packet, cameraOverride: path(0))
        var elapsed = 0.0, kept: [(samples: Int, time: Double, pixels: [UInt8])] = [], steps: [Double] = []
        for i in 1...last {
            try autoreleasepool {
                let step = try milliseconds { try canvas.draw(packet) }
                elapsed += step
                steps.append(step)
                try canvas.settle(i)
                if i <= shown, i & (i - 1) == 0 { kept.append((i, elapsed, try canvas.pixels())) }
            }
        }
        report.timings["tracedStep"] = .init(samples: steps)
        let settled = try canvas.pixels()
        for picture in kept {
            // Light and shape are judged at a quarter of the size, where leftover grain matters less.
            let score = ImageSimilarity.score(picture.pixels, settled, width: size.width, height: size.height, reduction: 4)
            report.pictures.append(.init(samples: picture.samples, denoised: true, milliseconds: picture.time, similarity: score))
        }
        report.notes.append("Similarity is against the same view after \(last) samples, both reduced to a quarter of the width and height.")
        try save(settled, size, folder.appendingPathComponent("\(report.scene)-view.png"))
    }

    // MARK: - Final pictures

    private static func save(_ pixels: [UInt8], _ size: (width: Int, height: Int), _ url: URL) throws {
        let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: pixels, width: size.width, height: size.height, transparentBackground: false)
        try ExportCommand.atomicWriteFile(data: png, to: url, overwrite: true)
    }

    private static func finalPacket(_ scene: DocumentSnapshot, _ evaluator: SceneEvaluator, frame: Int = 0) throws -> RenderPacket {
        let packet = evaluator.evaluate(snapshot: scene, frame: frame, quality: .full, aspectRatio: aspect(finalPixels))
        guard !packet.hasBlockingErrors else { throw Failure("The scene could not be evaluated.") }
        return packet
    }

    private static func settings(_ samples: Int, denoise: Bool, bounces: Int = bounces) -> PathTracerSettings {
        PathTracerSettings(samplesPerPixel: samples, maxBounces: bounces, enableDenoiser: denoise)
    }

    /// Raw pixels, so that a later run compares exactly what was rendered.
    private static func referenceFile(_ folder: URL, _ scene: String) -> URL { folder.appendingPathComponent("\(scene)-1080p.rgba") }

    private static func reference(_ url: URL, _ device: any MTLDevice, _ quick: Bool, _ folder: URL, _ report: inout Report) throws {
        let packet = try finalPacket(load(url), SceneEvaluator()), size = finalPixels
        let samples = quick ? 256 : referenceSamples, tracer = try MetalPathTracer(device: device)
        // A shared Mac cannot wait an hour for one picture. Each run adds a few minutes, and the next goes on from there.
        let unfinished = folder.appendingPathComponent("\(report.scene)-1080p.parts")
        var parts = (try? Data(contentsOf: unfinished)).flatMap { PathTraceParts(width: size.width, height: size.height, data: $0) }
            ?? PathTraceParts(width: size.width, height: size.height)
        let start = parts.samples
        var elapsed = 0.0
        while parts.samples < samples, elapsed < 180_000 {
            try autoreleasepool {
                elapsed += try milliseconds {
                    try parts.add(min(64, samples - parts.samples), packet: packet, tracer: tracer, settings: settings(1, denoise: false))
                }
                try ExportCommand.atomicWriteFile(data: parts.data, to: unfinished, overwrite: true)
            }
        }
        report.pictures = [.init(samples: parts.samples - start, denoised: false, milliseconds: elapsed, similarity: nil)]
        report.notes.append("\(parts.samples) of \(samples) samples.")
        guard parts.samples >= samples else { return }
        let picture = try tracer.develop(parts, packet: packet)
        try save(picture, size, folder.appendingPathComponent("\(report.scene)-1080p.png"))
        try ExportCommand.atomicWriteFile(data: Data(picture), to: referenceFile(folder, report.scene), overwrite: true)
        try FileManager.default.removeItem(at: unfinished)
    }

    private static func final(_ url: URL, _ device: any MTLDevice, _ quick: Bool, _ folder: URL, _ report: inout Report) throws {
        let truth = [UInt8](try Data(contentsOf: referenceFile(folder, report.scene)))
        let scene = try load(url), evaluator = SceneEvaluator(), size = finalPixels
        var packet: RenderPacket!
        let solve = try milliseconds { packet = try finalPacket(scene, evaluator) }
        report.triangles = packet.stats.visibleTriangleCount
        report.instances = packet.instances.count + packet.instanceBatches.count
        let tracer = try MetalPathTracer(device: device)
        func render(_ packet: RenderPacket, _ samples: Int, denoise: Bool, bounces: Int = bounces,
                    width: Int = size.width, height: Int = size.height) throws -> PathTraceOutput {
            try autoreleasepool {
                try tracer.renderFrame(packet: packet, width: width, height: height, settings: settings(samples, denoise: denoise, bounces: bounces))
            }
        }
        let cold = try render(packet, 1, denoise: false).renderTimeMilliseconds
        let warm = try render(packet, 1, denoise: false).renderTimeMilliseconds
        // Everything a picture needs before its first ray, including work a second picture can skip.
        let start = solve + max(0, cold - warm)
        report.timings["finalStart"] = .init(samples: [start])
        report.timings["finalOneSample"] = .init(samples: [warm])

        // The denoised picture and the plain one each go up until they are clean. The quicker one counts.
        var found: [Picture] = []
        for denoise in [true, false] {
            var samples = 16, last: Double?, step = 0
            while samples <= (quick ? 64 : 2048) {
                let output = try render(packet, samples, denoise: denoise)
                guard let score = ImageSimilarity.score(output.rgba8SRGBBytes, truth, width: size.width, height: size.height) else {
                    throw Failure("The reference picture has another size.")
                }
                let picture = Picture(samples: samples, denoised: denoise, milliseconds: start + output.renderTimeMilliseconds, similarity: score)
                report.pictures.append(picture)
                let name = "\(report.scene)-\(samples)\(denoise ? "-denoised" : "").png"
                try ExportCommand.atomicWriteFile(data: output.pngData, to: folder.appendingPathComponent(name), overwrite: true)
                if score >= ImageSimilarity.clean { found.append(picture); break }
                step += 1
                if denoise, let last, score - last < 0.005 { break } // More samples no longer help this denoiser.
                last = score
                samples *= 2
                // Grain falls evenly with more samples, so after three pictures go straight to the first size that can be clean.
                if !denoise, step == 3, score > 0 {
                    let needed = Double(samples / 2) * (1 / score - 1) / (1 / ImageSimilarity.clean - 1)
                    while Double(samples) < needed { samples *= 2 }
                }
            }
        }
        let clean = found.min { $0.milliseconds < $1.milliseconds }
        for bounces in [1, 6] {
            report.timings["final16Samples\(bounces)Bounces"] = .init(samples: [try render(packet, 16, denoise: false, bounces: bounces).renderTimeMilliseconds])
        }
        report.graphicsBytes = UInt64(device.currentAllocatedSize)
        guard let clean else {
            report.notes.append("No picture was clean, so 4K and animation were not timed.")
            return
        }
        report.timings["finalClean"] = .init(samples: [clean.milliseconds])
        let large = try render(packet, clean.samples, denoise: clean.denoised, width: 3840, height: 2160)
        report.timings["finalClean4K"] = .init(samples: [start + large.renderTimeMilliseconds])
        var frames: [Double] = []
        for frame in 1...3 {
            frames.append(try milliseconds { _ = try render(finalPacket(scene, evaluator, frame: frame), clean.samples, denoise: clean.denoised) })
        }
        report.timings["animationFrame"] = .init(samples: frames)
        report.notes.append("4K and animation use the \(clean.samples) samples that were clean at 1080p. Their similarity and flicker were not measured.")
    }
}
