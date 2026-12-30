import MetalKit
import os
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

final class StageTests: XCTestCase {
    private func packet(_ change: (inout DocumentSnapshot) -> Void = { _ in }) -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        change(&scene)
        return SceneEvaluator().evaluate(snapshot: scene, aspectRatio: 1)
    }

    func testOnlyPackagedCLIInheritsTheAppsRasterResources() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        for id in ["com.macpoly.MacPoly", "example.other"] {
            let app = root.appendingPathComponent(id + ".app")
            let contents = app.appendingPathComponent("Contents")
            let resources = contents.appendingPathComponent("Resources")
            try files.createDirectory(at: resources, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": "MacPoly"]
            try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
            try Data().write(to: resources.appendingPathComponent("MacPolyShaders.metallib"))
            let helper = contents.appendingPathComponent("Helpers/macpoly")
            let found = ShaderLibraryLoader.helperResources(executable: helper)
            XCTAssertEqual(found?.bundleIdentifier, id == "com.macpoly.MacPoly" ? id : nil)
            XCTAssertNil(ShaderLibraryLoader.helperResources(executable: contents.appendingPathComponent("MacOS/macpoly")))
            XCTAssertNil(ShaderLibraryLoader.helperResources(executable: contents.appendingPathComponent("Helpers/unrelated")))
        }
        XCTAssertNil(ShaderLibraryLoader.helperResources(executable: root.appendingPathComponent("macpoly")))
    }

    func testPackagedSurfaceArchiveAndFallback() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        guard let path = ProcessInfo.processInfo.environment["MACPOLY_SURFACE_BUNDLE"] else {
            throw XCTSkip("Set MACPOLY_SURFACE_BUNDLE to a locally staged bundle with a pipeline archive")
        }
        let bundle = try XCTUnwrap(Bundle(path: path))
        let packaged = try PipelineCatalog(device: device, bundle: bundle)
        XCTAssertEqual(packaged.libraryOrigin, .precompiledMetallib)
        let archive = try XCTUnwrap(packaged.surfaceArchive)
        XCTAssertFalse(packaged.stageIsReady)
        let stage = try packaged.stagePipelines()
        XCTAssertTrue(packaged.stageIsReady)
        XCTAssertEqual(stage.opaque.label, "MacPoly.Stage.Opaque")
        let mesh = try packaged.library.makeFunction(name: "mesh_vertex_instanced",
                                                     constantValues: SurfacePipeline.meshConstants())
        for staged in [false, true] {
            for (mask, plain, blend) in [(false, false, false), (false, true, false),
                                         (true, false, false), (true, false, true)] {
                let flags = SurfacePipeline.fragmentConstants(stage: staged, cutout: mask, plain: plain)
                let frag = try packaged.library.makeFunction(name: "pbr_fragment_instanced", constantValues: flags)
                let desc = SurfacePipeline.descriptor(vertex: mesh, fragment: frag, blended: blend, archive: archive)
                _ = try device.makeRenderPipelineState(descriptor: desc, options: .failOnBinaryArchiveMiss, reflection: nil)
            }
        }
        for plain in [false, true] {
            let glass = SurfacePipeline.Glass(plain: plain, mirrors: true, lamps: true)
            let desc = try glass.descriptor(library: packaged.library, archive: archive)
            _ = try device.makeRenderPipelineState(descriptor: desc, options: .failOnBinaryArchiveMiss, reflection: nil)
            let state = try packaged.glass.surface(stage: false, colors: false, plain: plain, mirrors: true, lamps: true)
            XCTAssertEqual(state.label, "MacPoly.PBR.Clear")
        }
        _ = try packaged.glass.surface(stage: true, colors: true, rippled: true)
        // The packaging list deliberately omits this combination. Rendering must still work.
        _ = try packaged.pointColors.pipelines(stage: true, colors: true, wet: true)
        let scene = packet()
        func frame(_ catalog: PipelineCatalog) throws -> [UInt8] {
            try OffscreenRenderer(device: device, pipelines: catalog)
                .renderRGBA8SRGB(packet: scene, width: 128, height: 128)
        }
        let pixels = try frame(packaged)
        let library = try XCTUnwrap(bundle.url(forResource: "MacPolyShaders", withExtension: "metallib"))
        for corrupt in [false, true] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
            let resources = root.appendingPathComponent("Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.copyItem(at: library, to: resources.appendingPathComponent("MacPolyShaders.metallib"))
            if corrupt {
                try Data("invalid archive".utf8).write(to: resources.appendingPathComponent("MacPolySurfaces.metallib"))
            }
            let fallback = try PipelineCatalog(device: device, bundle: XCTUnwrap(Bundle(url: root)))
            XCTAssertEqual(fallback.libraryOrigin, .precompiledMetallib)
            XCTAssertNil(fallback.surfaceArchive)
            XCTAssertEqual(try frame(fallback), pixels)
        }
    }

    func testIncompleteRasterLibraryFallsBackBeforePipelineCreation() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
        let resources = root.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let info = ["CFBundleIdentifier": "local.macpoly.stale." + UUID().uuidString, "CFBundlePackageType": "BNDL"]
        try PropertyListEncoder().encode(info).write(to: root.appendingPathComponent("Contents/Info.plist"))
        let stale = ShaderSources.macPolyShadersMSL.replacingOccurrences(of: "mirror_flat_kernel", with: "old_flat_kernel")
        let options = MTLCompileOptions()
        options.mathMode = .safe
        options.languageVersion = .version2_4
        let old = try device.makeLibrary(source: stale, options: options)
        XCTAssertTrue(old.functionNames.contains("old_flat_kernel"))
        try stale.write(to: resources.appendingPathComponent("MacPolyShaders.metal"), atomically: true, encoding: .utf8)
        let bundle = try XCTUnwrap(Bundle(url: root))
        XCTAssertNotNil(bundle.url(forResource: "MacPolyShaders", withExtension: "metal"))
        let loaded = try ShaderLibraryLoader.loadLibrary(device: device, bundle: bundle)
        XCTAssertNotEqual(loaded.origin, .bundleMetalSource)
        XCTAssertTrue(loaded.library.functionNames.contains("mirror_flat_kernel"))
    }

    func testOrdinaryRenderDefersStageUntilFirstSharedRequest() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let catalog = try PipelineCatalog(device: device)
        let renderer = try OffscreenRenderer(device: device, pipelines: catalog)
        _ = try renderer.renderFrame(packet: packet(), settings: RenderSettings(width: 128, height: 128))
        XCTAssertFalse(catalog.stageIsReady)

        let observed = OSAllocatedUnfairLock(initialState: [[ObjectIdentifier]]())
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            do {
                let stage = try catalog.stagePipelines()
                let ids = [stage.opaque, stage.plain, stage.cutout, stage.blended].map(ObjectIdentifier.init)
                observed.withLock { $0.append(ids) }
            } catch {
                XCTFail("Stage compilation failed: \(error)")
            }
        }
        XCTAssertTrue(catalog.stageIsReady)
        let stage = try catalog.stagePipelines()
        let ids = [stage.opaque, stage.plain, stage.cutout, stage.blended].map(ObjectIdentifier.init)
        XCTAssertEqual(observed.withLock { $0 }, Array(repeating: ids, count: 4))
        XCTAssertEqual(stage.opaque.label, "MacPoly.Stage.Opaque")
        XCTAssertEqual(stage.plain.label, "MacPoly.Stage.Plain")
        XCTAssertEqual(stage.cutout.label, "MacPoly.Stage.Cutout")
        XCTAssertEqual(stage.blended.label, "MacPoly.Stage.Blended")
    }

    func testWarmedCatalogIncludesStageOnReturn() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let catalog = try PipelineCatalog(device: device, warmStage: true)
        XCTAssertTrue(catalog.stageIsReady)
        let stage = try catalog.stagePipelines()
        XCTAssertFalse(stage.opaque === stage.plain)
        XCTAssertFalse(stage.cutout === stage.blended)
    }

    func testEveryLookGivesFiniteLight() {
        for look in StageLook.allCases {
            for dark in [false, true] {
                let light = StageLight.values(look, dark: dark)
                XCTAssertEqual(simd_length(light.toKey), 1, accuracy: 1e-4)
                XCTAssertGreaterThan(light.toKey.y, 0, "The key light stands above the ground")
                XCTAssertTrue(light.panorama(width: 64, height: 32).allSatisfy { $0.isFinite && $0 >= 0 })
            }
        }
    }

    func testEditLinesStandOutFromTheMaterial() throws {
        func cage(_ color: SIMD3<Double>) throws -> CageColors {
            let scene = packet { scene in
                for id in scene.materials.keys { scene.materials[id]?.name = "Paint"; scene.materials[id]?.baseColorFactor = SIMD4(color, 1) }
            }
            return StageFinish.palette(.gallery).cage(on: try XCTUnwrap(scene.instances.first), in: scene)
        }
        XCTAssertEqual(try cage(SIMD3(0.02, 0.05, 0.16)), .onDark)
        XCTAssertEqual(try cage(SIMD3(0.82, 0.82, 0.80)), .onLight)
    }

    func testSwitchComesBackToTheSameView() {
        typealias View = ViewSwitch.View
        var turn = ViewSwitch()
        XCTAssertEqual(turn.turn(View(shading: .solid), staged: true), View(shading: .materialPreview))
        var lit = ViewSwitch()
        XCTAssertEqual(lit.turn(View(shading: .solid), staged: false), View(shading: .sceneLit), "Its own light wins")
        XCTAssertEqual(lit.turn(View(shading: .materialPreview), staged: false), View(shading: .sceneLit), "Materials without its light are not the beautiful view")
        XCTAssertEqual(lit.turn(View(shading: .sceneLit), staged: false), View(shading: .materialPreview))

        let lines = View(shading: .wireframe), traced = View(shading: .pathTraced), xRay = View(shading: .materialPreview, xRay: true)
        XCTAssertEqual(turn.turn(traced, staged: true), View(shading: .solid))
        XCTAssertEqual(turn.turn(lines, staged: true), traced)
        XCTAssertEqual(turn.turn(traced, staged: true), lines)
        XCTAssertEqual(turn.turn(xRay, staged: true), traced, "X-ray is a working view and goes away")
        XCTAssertEqual(turn.turn(traced, staged: true), xRay)
    }

    func testStageLeavesTheArtistsLightAlone() {
        XCTAssertTrue(ViewStage.suits(packet()))
        XCTAssertFalse(ViewStage.suits(packet { $0.environment.preset = .sunset }))
        XCTAssertFalse(ViewStage.suits(packet { $0.environment.hdriVisibleInBackground = true }))
        let sunset = packet { $0.environment.choose(.sunset) }
        XCTAssertTrue(ViewStage.suits(sunset), "A built-in sky lights the stage")
        XCTAssertFalse(ViewStage.opensOnStage(sunset), "A project saved with a sky opens as it always has")
        XCTAssertFalse(ViewStage.suits(packet { $0.environment.choose(.sunset); $0.environment.atmosphere.fogDensity = 0.01 }))
        for elevation in [35.0, 2, -8] {
            let calculated = packet { scene in
                scene.environment.sunSky = SunSky(placement: .angles(elevation: elevation, azimuth: 135))
                scene.environment.hdriVisibleInBackground = true
            }
            XCTAssertFalse(ViewStage.suits(calculated), "A calculated sky is shown as it is, with the sun at \(elevation) degrees")
        }
        XCTAssertFalse(ViewStage.suits(packet { scene in
            for (id, object) in scene.objects {
                if case .light(var light) = object.kind { light.kind = .point; scene.objects[id]?.kind = .light(light) }
            }
        }), "A lamp the artist placed is their own light")
    }

    func testEverySkyLightsTheStage() throws {
        for preset in EnvironmentPreset.allCases {
            guard let sun = preset.light else { continue }
            let light = try XCTUnwrap(StageLight.under(.init(preset: preset, rotation: sun.suggestedRotation)))
            XCTAssertEqual(simd_length(light.toKey), 1, accuracy: 1e-4)
            let pixels = light.panorama(width: 64, height: 32)
            XCTAssertTrue(pixels.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 8.01 }, "\(preset)")
            XCTAssertGreaterThan(light.shadowTint.min(), 0.15)
        }
        // The brightest part of the sunset is where its light comes from, also when the sky is turned.
        for rotation in [0.0, 100, 250] {
            let light = try XCTUnwrap(StageLight.under(.init(preset: .sunset, rotation: rotation)))
            let around = (0..<360).map { SIMD3(cos(Float($0) * .pi / 180), 0, sin(Float($0) * .pi / 180)) }
            let glow = around.map { light.sky($0 + SIMD3(0, 0.14, 0)).x }, most = try XCTUnwrap(glow.max())
            // The sun's disc is equally bright all over, so its middle counts.
            let toward = simd_normalize(zip(around, glow).filter { $0.1 > most * 0.999 }.map(\.0).reduce(.zero, +))
            XCTAssertGreaterThan(simd_dot(toward, simd_normalize(SIMD3(light.toKey.x, 0, light.toKey.z))), 0.98, "\(rotation)")
        }
    }

    func testFinishStandsInOnlyForMaterialsNobodyPicked() {
        XCTAssertTrue(StageFinish.isUnpicked(nil))
        XCTAssertTrue(StageFinish.isUnpicked(MaterialResource(name: "Default Material")))
        XCTAssertFalse(StageFinish.isUnpicked(MaterialResource(name: "Gray")))
        XCTAssertFalse(StageFinish.isUnpicked(MaterialResource(name: "Default Material", roughnessFactor: 0.2)))
        let palette = StageFinish.palette(.gallery), ids = (0..<40).map { _ in ObjectID() }
        XCTAssertGreaterThan(Set(ids.map { palette.material(for: $0, among: 40).id }).count, 1)
        XCTAssertEqual(palette.material(for: ids[0], among: 1).id, palette.material(for: ids[0], among: 40).id)
        XCTAssertEqual(Set(ids.map { palette.material(for: $0, among: 5000).id }).count, 1)
    }

    func testStarterMaterialsAreNew() {
        XCTAssertTrue(Set(StageLook.gallery.starterMaterials().map(\.id)).isDisjoint(with: StageLook.gallery.starterMaterials().map(\.id)))
    }

    @MainActor
    private func pixels(of target: any MTLTexture, _ renderer: MetalViewportRenderer) throws -> [UInt8] {
        let device = target.device
        let queue = try XCTUnwrap(renderer.commandQueue), row = (target.width * 4 + 255) / 256 * 256
        let buffer = try XCTUnwrap(device.makeBuffer(length: row * target.height, options: .storageModeShared))
        let commands = try XCTUnwrap(queue.makeCommandBuffer()), copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
        copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: target.width, height: target.height, depth: 1), to: buffer, destinationOffset: 0,
                  destinationBytesPerRow: row, destinationBytesPerImage: row * target.height)
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let bytes = buffer.contents().assumingMemoryBound(to: UInt8.self)
        return (0..<target.height).flatMap { y in (0..<target.width * 4).map { bytes[y * row + $0] } }
    }

    /// Draws a canvas of the default scene and returns its pixels.
    @MainActor
    private func draw(_ stage: ViewStage?, selected: Bool = false) throws -> [UInt8] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 160, height: 120), device: device)
        renderer.attach(to: view)
        fix(view)
        renderer.shadingMode = .materialPreview
        renderer.stage = stage
        let scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let selection = selected ? SelectionState(selectedObjectIDs: [cube.id], activeObjectID: cube.id) : SelectionState()
        renderer.overlayContext = ViewportOverlayContext(options: .none, selection: selection, show3DCursor: false)
        renderer.currentPacket = SceneEvaluator().evaluate(snapshot: scene, selection: selection, aspectRatio: 4 / 3)
        let target = try XCTUnwrap(view.currentDrawable?.texture)
        view.draw()
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, 1)
        XCTAssertEqual(renderer.diagnostics().cacheStats.uploadFailures, 0)
        return try pixels(of: target, renderer)
    }

    @MainActor
    func testRefinementLooksAllOverThePixelAndEndsInItsMiddle() {
        let shifts = (0..<StageRefiner.frames).map(StageRefiner.shift)
        XCTAssertEqual(shifts.first, .zero)
        XCTAssertEqual(shifts.last, .zero)
        XCTAssertTrue(shifts.allSatisfy { abs($0.x) <= 0.5 && abs($0.y) <= 0.5 })
        XCTAssertLessThan(simd_length(shifts.reduce(.zero, +)) / Float(shifts.count), 0.05, "The picture does not drift")
    }

    /// On an M1, leftover memory showed as magenta squares that stayed for the whole refinement.
    @MainActor
    func testRefinementStartsCleanWhateverTheMemoryHeld() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw XCTSkip("No Metal device") }
        let refiner = try StageRefiner(cache: GPUResourceCache(device: device)), side = 64
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: side, height: side, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let frame = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        func fill(_ texture: any MTLTexture, _ value: Double, _ commands: any MTLCommandBuffer) throws {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: value, green: value, blue: value, alpha: 1)
            pass.colorAttachments[0].storeAction = .store
            try XCTUnwrap(commands.makeRenderCommandEncoder(descriptor: pass)).endEncoding()
        }
        func begin() {
            refiner.begin(.init(packet: UUID(), stage: ViewStage(look: .goldenHour, isDark: false), generation: 0, width: side, height: side))
        }
        let commands = try XCTUnwrap(queue.makeCommandBuffer())
        try fill(frame, 0.5, commands)
        begin()
        let sum = refiner.add(frame, commandBuffer: commands)
        XCTAssertFalse(sum === frame, "Averaging works on this Mac")
        try fill(sum, .nan, commands)
        begin()
        for _ in 0..<3 { XCTAssertTrue(refiner.add(frame, commandBuffer: commands) === sum) }
        let row = side * 8, buffer = try XCTUnwrap(device.makeBuffer(length: row * side, options: .storageModeShared))
        let copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
        copy.copy(from: sum, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: side, height: side, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * side)
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let values = UnsafeBufferPointer(start: buffer.contents().bindMemory(to: Float16.self, capacity: side * side * 4), count: side * side * 4)
        XCTAssertTrue(values.enumerated().allSatisfy { $0.offset % 4 == 3 || abs($0.element - 0.5) < 0.01 })
    }

    /// Draws one scene again and again, as a view that stands still does.
    @MainActor
    func testStillViewSettlesAndThenStaysTheSame() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 160, height: 120), device: device)
        renderer.attach(to: view)
        fix(view)
        renderer.shadingMode = .materialPreview
        renderer.stage = ViewStage(look: .goldenHour, isDark: false)
        renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
        renderer.currentPacket = packet()
        func settle(_ frames: Int) throws -> [UInt8] {
            var last: (any MTLTexture)?
            for _ in 0..<frames {
                last = view.currentDrawable?.texture
                view.draw()
                try wait(for: renderer)
            }
            return try pixels(of: XCTUnwrap(last), renderer)
        }
        let first = try settle(1), settled = try settle(StageRefiner.frames + 2), later = try settle(3)
        XCTAssertNotEqual(first, settled, "Refining changes edges")
        XCTAssertEqual(settled, later, "A settled picture stays as it is")
        let mean = zip(first, settled).map { abs(Double($0) - Double($1)) }.reduce(0, +) / Double(first.count)
        XCTAssertLessThan(mean, 4, "Refining does not change the look")
        renderer.currentPacket = packet { $0.environment.exposureStops = 1 }
        XCTAssertNotEqual(try settle(1), settled, "A change shows at once")
    }

    /// A graphics reset takes a frame of the average with it. Without a report the damage stays for as long as the view stands still.
    @MainActor
    func testALostFrameDoesNotStayInTheRefinedPicture() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let scene = packet()
        var pictures: [String: [UInt8]] = [:], single: [UInt8] = []
        for name in ["calm", "unreported", "reported"] {
            let renderer = MetalViewportRenderer(device: device)
            let view = MTKView(frame: CGRect(x: 0, y: 0, width: 160, height: 120), device: device)
            renderer.attach(to: view)
            fix(view)
            renderer.shadingMode = .materialPreview
            renderer.stage = ViewStage(look: .goldenHour, isDark: false)
            renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
            renderer.currentPacket = scene
            var last: (any MTLTexture)?
            func draw() async throws {
                last = view.currentDrawable?.texture
                view.draw()
                try wait(for: renderer)
                try await Task.sleep(for: .milliseconds(3)) // Lets the main thread hear about it.
            }
            try await draw()
            if name == "calm" { single = try pixels(of: XCTUnwrap(last), renderer) }
            for _ in 0..<9 { try await draw() }
            if name != "calm" {
                let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer()), pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = try XCTUnwrap(renderer.refinedPicture)
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].clearColor = MTLClearColor(red: 8, green: 0, blue: 8, alpha: 1)
                pass.colorAttachments[0].storeAction = .store
                try XCTUnwrap(commands.makeRenderCommandEncoder(descriptor: pass)).endEncoding()
                commands.commit()
                if name == "reported" { renderer.simulatedFrameFailure = { _ in true } }
                try await draw()
                renderer.simulatedFrameFailure = nil
                try await draw()
                if name == "reported" {
                    XCTAssertFalse(renderer.isSettled)
                    let shown = try pixels(of: XCTUnwrap(last), renderer)
                    XCTAssertLessThan(difference(shown, single), 0.5, "A clean single frame shows at once.")
                }
            }
            for _ in 0..<400 where !renderer.isSettled { try await draw() }
            XCTAssertTrue(renderer.isSettled, name)
            try await draw()
            pictures[name] = try pixels(of: XCTUnwrap(last), renderer)
        }
        let calm = try XCTUnwrap(pictures["calm"])
        let before = try difference(XCTUnwrap(pictures["unreported"]), calm)
        print(String(format: "REFINED damage that nobody reports: %.1f of 255 on average", before))
        XCTAssertGreaterThan(before, 1, "This is what a lost frame did before there was a report.")
        XCTAssertEqual(pictures["reported"], calm)
    }

    /// A frame whose uploads fail is never sent, although the refiner has counted it.
    @MainActor
    func testRefiningStartsOverAfterAFrameThatWasNeverSent() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 160, height: 120), device: device)
        renderer.attach(to: view)
        fix(view)
        renderer.shadingMode = .materialPreview
        renderer.stage = ViewStage(look: .goldenHour, isDark: false)
        let plain = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
        renderer.overlayContext = plain
        renderer.currentPacket = packet()
        func draw(_ frames: Int) throws {
            for _ in 0..<frames { view.draw(); try wait(for: renderer) }
        }
        try draw(10)
        XCTAssertFalse(renderer.isSettled)

        // All graphics memory is taken when an overlay needs some. It does not change the picture below it.
        let cache = try XCTUnwrap(renderer.resourceCache), before = renderer.diagnostics()
        var sketch = SketchOverlayState(), crowded = plain
        sketch.lines = [.init((0..<600).map { SIMD3(Double($0) * 0.001, 0, 0) }, color: SIMD4(1, 1, 1, 1))]
        crowded.sketch = sketch
        renderer.overlayContext = crowded
        cache.clearAll()
        var free = 0
        XCTAssertThrowsError(try cache.resourceBroker.acquire(ResourceRequest(gpuResidencyBytes: .max))) {
            free = ($0 as? ResourceRefusal)?.available ?? 0
        }
        let everything = try cache.resourceBroker.acquire(ResourceRequest(gpuResidencyBytes: free))
        try draw(1)
        everything.release()
        renderer.overlayContext = plain
        XCTAssertGreaterThan(renderer.diagnostics().cacheStats.uploadFailures, before.cacheStats.uploadFailures)
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, before.renderedFrameCount, "That frame was not sent")

        try draw(StageRefiner.frames - 1)
        XCTAssertFalse(renderer.isSettled, "The average starts over, so one frame is still missing")
        try draw(1)
        XCTAssertTrue(renderer.isSettled)
    }

    /// After a loss the stage shows single pictures for a moment. Smoke would keep the graphics chip just as busy with an average of its own.
    @MainActor
    func testSmokeWaitsWhileTheStagePausesAfterALoss() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        _ = try SharedShaders.volumes(device: device)
        let renderer = MetalViewportRenderer(device: device)
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 96, height: 96), device: device)
        renderer.attach(to: view)
        fix(view)
        renderer.shadingMode = .materialPreview
        renderer.stage = ViewStage(look: .goldenHour, isDark: false)
        renderer.currentPacket = packet { scene in
            var smoke = SceneObject(name: "Smoke", collectionID: scene.rootCollectionID, transform: .init(), kind: .empty)
            // Fog is drawn as smoke is, and needs no bake.
            smoke.volume = SceneVolume(kind: .fog, size: [3, 3, 3], look: VolumeLook(density: 0.6), fog: FogShape(edge: 0))
            scene.objects[smoke.id] = smoke
            scene.objectOrder.append(smoke.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(smoke.id)
        }
        func draw(_ frames: Int) throws {
            for _ in 0..<frames { view.draw(); try wait(for: renderer) }
        }
        try draw(3)
        XCTAssertNotNil(renderer.refinedPicture)
        XCTAssertNil(renderer.volumeRest.average, "The stage averages whole pictures, smoke included.")
        renderer.simulatedFrameFailure = { _ in true }
        try draw(1)
        renderer.simulatedFrameFailure = nil
        try await Task.sleep(for: .milliseconds(20)) // Lets the main thread hear about it.
        try draw(3)
        XCTAssertEqual(renderer.volumeRest.count, 0)
        XCTAssertNil(renderer.volumeRest.average, "Single pictures only, until the stage averages again.")

        renderer.stage = nil
        try draw(3)
        XCTAssertGreaterThan(renderer.volumeRest.count, 0, "Without the stage this smoke is in sight and averaged.")
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        zip(a, b).map { abs(Double($0) - Double($1)) }.reduce(0, +) / Double(max(1, a.count))
    }

    @MainActor
    func testALossCountsOnlyForThePresentAverage() {
        let average = AverageGuard(), old = average.run
        average.startOver()
        XCTAssertNil(average.lost(old, at: 100), "That frame belongs to an earlier average.")
        XCTAssertTrue(average.mayAverage(at: 100))
        let run = average.run
        XCTAssertEqual(average.lost(run, at: 100), .averageAgain(after: 0.25))
        XCTAssertNil(average.lost(run, at: 100), "Frames lost together count once.")
        XCTAssertFalse(average.mayAverage(at: 100.2))
        XCTAssertTrue(average.mayAverage(at: 100.25))
        var last: AverageGuard.Loss?
        for _ in 0..<5 { last = average.lost(average.run, at: 101) }
        XCTAssertEqual(last, .stop)
        average.pictureChanged(at: 120)
        XCTAssertFalse(average.mayAverage(at: 120))
        average.pictureChanged(at: 161)
        XCTAssertTrue(average.mayAverage(at: 161), "After a quiet minute a new picture tries again.")
    }

    /// One pixel per point on every screen. Attaching turns automatic sizes on, and a Retina screen then asks for twice
    /// the size while the first drawable still has the old one, so the canvas skips that frame.
    @MainActor
    private func fix(_ view: MTKView) {
        view.autoResizeDrawable = false
        view.drawableSize = view.bounds.size
    }

    @MainActor
    private func wait(for renderer: MetalViewportRenderer) throws {
        let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer())
        commands.commit()
        commands.waitUntilCompleted()
    }

    private func rings(_ count: Int) throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let mesh = MeshID()
        scene.meshes[mesh] = .torus(id: mesh, majorRadius: 0.62, minorRadius: 0.19, majorSegments: 96, minorSegments: 32)
        scene.objects[cube.id]?.kind = .mesh(MeshObjectData(meshID: mesh, materialSlots: [nil]))
        for index in 1..<max(count, 2) where count > 1 {
            var copy = try XCTUnwrap(scene.objects[cube.id])
            copy = SceneObject(name: "T\(index)", collectionID: copy.collectionID, transform: copy.transform, kind: copy.kind)
            copy.transform.translation = SIMD3(Double(index % 20) * 1.8, 0.19, Double(index / 20) * 1.8)
            scene.objects[copy.id] = copy
            scene.objectOrder.append(copy.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(copy.id)
        }
        return scene
    }

    /// Prints how long the graphics chip works on a frame with and without the stage while the camera moves. Runs only when asked for.
    @MainActor
    func testFrameTimes() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_STAGE_TIMES"] == "1" else { throw XCTSkip("Set MACPOLY_STAGE_TIMES=1") }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        for (name, count) in [("1 shape", 1), ("400 shapes", 400)] {
            let still = SceneEvaluator().evaluate(snapshot: try rings(count), aspectRatio: 16.0 / 9)
            for (label, stage) in [("plain", nil), ("golden hour", ViewStage(look: .goldenHour, isDark: false))] {
                let renderer = MetalViewportRenderer(device: device)
                let view = MTKView(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), device: device)
                renderer.attach(to: view)
                fix(view)
                renderer.shadingMode = .materialPreview
                renderer.stage = stage
                renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
                renderer.currentPacket = still
                var times: [Double] = []
                for _ in 0..<40 {
                    renderer.backingPropertiesChanged() // Starts the refinement over, as a moving camera does.
                    view.draw()
                    try wait(for: renderer)
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) // Lets the renderer note its time.
                    times.append(renderer.lastGPUDurationMs)
                }
                let sorted = times.dropFirst(5).sorted()
                print("STAGE \(name), \(label): \(Int(view.drawableSize.width))x\(Int(view.drawableSize.height)), median \(String(format: "%.2f", sorted[sorted.count / 2])) ms, best \(String(format: "%.2f", sorted[0])) ms, frames \(renderer.diagnostics().renderedFrameCount)")
            }
        }
    }

    /// A real turn, with and without the smaller pictures of a moving view.
    @MainActor
    func testTurningTimes() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_STAGE_TIMES"] == "1" else { throw XCTSkip("Set MACPOLY_STAGE_TIMES=1") }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let evaluator = SceneEvaluator()
        for count in [1, 400] {
            let start = evaluator.evaluate(snapshot: try rings(count), aspectRatio: 16.0 / 9)
            for (label, stage) in [("plain", nil), ("golden hour", ViewStage(look: .goldenHour, isDark: false))] {
                for adapts in [false, true] {
                    let renderer = MetalViewportRenderer(device: device)
                    let view = MTKView(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), device: device)
                    renderer.attach(to: view)
                    fix(view)
                    renderer.shadingMode = .materialPreview
                    renderer.stage = stage
                    renderer.adaptsToMotion = adapts
                    renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
                    renderer.currentPacket = start
                    var times: [Double] = []
                    let eye = start.cameraPositionWorld
                    for frame in 0..<60 {
                        let a = Double(frame) * 0.01
                        renderer.currentPacket = evaluator.reproject(start, cameraOverride: .lookAt(
                            eye: SIMD3(eye.x * cos(a) + eye.z * sin(a), eye.y, eye.z * cos(a) - eye.x * sin(a)), target: .zero, aspectRatio: 16.0 / 9))
                        view.draw()
                        try wait(for: renderer)
                        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
                        times.append(renderer.lastGPUDurationMs)
                    }
                    let sorted = times.dropFirst(20).sorted()
                    print("TURN \(count) \(label), adapts \(adapts): median \(String(format: "%.2f", sorted[sorted.count / 2])) ms, best \(String(format: "%.2f", sorted[0])), scale \(renderer.lastSceneScale), fewer samples \(renderer.drewFewerSamples)")
                }
            }
        }
    }

    @MainActor
    func testStagesAndTheRimCanBeSeen() throws {
        let plain = try draw(nil)
        XCTAssertEqual(plain, try draw(nil), "A canvas draws the same twice")
        var seen = [plain]
        for look in StageLook.allCases {
            for dark in [false, true] {
                let frame = try draw(ViewStage(look: look, isDark: dark))
                XCTAssertFalse(seen.contains(frame), "\(look) \(dark) looks like nothing else")
                seen.append(frame)
            }
        }
        let stage = ViewStage(look: .showroom, isDark: true)
        let changed = zip(try draw(stage), try draw(stage, selected: true)).filter { $0 != $1 }.count
        XCTAssertGreaterThan(changed, 200, "The rim shows")
    }

    /// Compare optional experimental shaders with the current stage on the same moving camera.
    /// The candidate bundle must contain MacPolyShaders.metal under Contents/Resources.
    @MainActor
    func testStageShadowComparison() throws {
        guard let path = ProcessInfo.processInfo.environment["MACPOLY_STAGE_SHADER_BUNDLE"] else {
            throw XCTSkip("Set MACPOLY_STAGE_SHADER_BUNDLE to compare a second raster shader")
        }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let bundle = try XCTUnwrap(Bundle(path: path))
        let evaluator = SceneEvaluator(), start = evaluator.evaluate(snapshot: try rings(400), aspectRatio: 16.0 / 9)
        let eye = start.cameraPositionWorld
        let pair = try [Bundle.main, bundle].map { source in
            let renderer = MetalViewportRenderer(device: device, bundle: source)
            let view = MTKView(frame: CGRect(x: 0, y: 0, width: 960, height: 540), device: device)
            renderer.attach(to: view)
            fix(view)
            renderer.shadingMode = .materialPreview
            renderer.stage = ViewStage(look: .goldenHour, isDark: false)
            renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
            renderer.adaptsToMotion = false
            renderer.currentPacket = start
            if source === bundle {
                let catalog = try XCTUnwrap(renderer.pipelines)
                guard catalog.libraryOrigin == .bundleMetalSource else {
                    throw PolyCoreError.invalidOperation("The candidate shader was not loaded. Check the source and bundle layout.")
                }
            }
            return (renderer, view)
        }
        var times = [[Double](), [Double]()]
        var total = 0, outliers = 0, channels = 0, peak = 0
        for frame in 0..<21 {
            let a = Double(frame) * 0.008
            let packet = evaluator.reproject(start, cameraOverride: .lookAt(
                eye: SIMD3(eye.x * cos(a) + eye.z * sin(a), eye.y, eye.z * cos(a) - eye.x * sin(a)), target: .zero, aspectRatio: 16.0 / 9))
            var pictures = [[UInt8](), [UInt8]()]
            for index in frame.isMultiple(of: 2) ? [0, 1] : [1, 0] {
                let (renderer, view) = pair[index]
                renderer.currentPacket = packet
                let target = try XCTUnwrap(view.currentDrawable?.texture)
                view.draw()
                pictures[index] = try pixels(of: target, renderer)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.003))
                if frame >= 4 {
                    XCTAssertEqual(renderer.lastSceneScale, 1)
                    times[index].append(renderer.lastGPUDurationMs)
                }
            }
            if frame >= 4 {
                XCTAssertEqual(pictures[0].count, pictures[1].count)
                for i in pictures[0].indices where i % 4 != 3 {
                    let delta = abs(Int(pictures[0][i]) - Int(pictures[1][i]))
                    total += delta
                    if delta > 8 { outliers += 1 }
                    channels += 1
                    peak = max(peak, delta)
                }
            }
        }
        let medians = times.map { $0.sorted()[$0.count / 2] }
        XCTAssertGreaterThan(medians.min() ?? 0, 0)
        print("STAGE_SHADOW medianGPU_MS=\(medians) meanDelta=\(Double(total) / Double(channels)) peakDelta=\(peak) above8=\(outliers)/\(channels)")
    }

    /// Thin shapes far above their shadow are easy to miss. With too few looks the floor got grainy and lighter while the view turned.
    @MainActor
    func testShadowsOfThinShapesStayTheSameWhileTheViewTurns() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let evaluator = SceneEvaluator(), start = evaluator.evaluate(snapshot: try rings(400), aspectRatio: 16.0 / 9), eye = start.cameraPositionWorld
        let pictures = try [false, true].map { fewer in
            let renderer = MetalViewportRenderer(device: device)
            let view = MTKView(frame: CGRect(x: 0, y: 0, width: 960, height: 540), device: device)
            renderer.attach(to: view)
            fix(view)
            renderer.shadingMode = .materialPreview
            renderer.stage = ViewStage(look: .goldenHour, isDark: false)
            renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
            renderer.motion.hasSoftEffects = true
            if fewer { for _ in 0..<2 { renderer.motion.record(milliseconds: 15, step: 0) } }
            renderer.currentPacket = start
            for a in [0.1, 0.2] {
                renderer.currentPacket = evaluator.reproject(start, cameraOverride: .lookAt(
                    eye: SIMD3(eye.x * cos(a) + eye.z * sin(a), eye.y, eye.z * cos(a) - eye.x * sin(a)), target: .zero, aspectRatio: 16.0 / 9))
            }
            let target = try XCTUnwrap(view.currentDrawable?.texture)
            view.draw()
            XCTAssertEqual(renderer.drewFewerSamples, fewer)
            XCTAssertEqual(renderer.lastSceneScale, 1)
            return try pixels(of: target, renderer)
        }
        let lighter = zip(pictures[1], pictures[0]).map { Double($0) - Double($1) }.reduce(0, +) / Double(pictures[0].count)
        let apart = difference(pictures[1], pictures[0])
        print("Thin shadows while turning: lighter by \(lighter), difference \(apart)")
        XCTAssertLessThan(abs(lighter), 0.1)
        XCTAssertLessThan(apart, 0.7, "It was 1.0 with half as many looks, and is 0.4 now")
    }

    @MainActor
    func testStageIsOnlyForTheWorkingCanvas() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device), packet = packet()
        XCTAssertFalse(renderer.showsStage(for: packet), "Off until someone chooses a look")
        renderer.stage = ViewStage(look: .gallery, isDark: true)
        XCTAssertFalse(renderer.showsStage(for: packet), "Solid stays plain")
        renderer.shadingMode = .materialPreview
        XCTAssertTrue(renderer.showsStage(for: packet))
        renderer.xRayEnabled = true
        XCTAssertFalse(renderer.showsStage(for: packet))
        renderer.xRayEnabled = false
        renderer.isShotPreview = true
        XCTAssertFalse(renderer.showsStage(for: packet))
    }
}
