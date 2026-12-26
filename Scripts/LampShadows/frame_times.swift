import AppKit
import Metal
import MetalKit
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd
import ObjectiveC
import os
// Adds up the graphics chip's own time of every command buffer.
let chip = OSAllocatedUnfairLock(initialState: [Double]())
func watchChip(_ device: any MTLDevice) {
    let kind: AnyClass = object_getClass(device.makeCommandQueue()!.makeCommandBuffer()!)!
    let name = NSSelectorFromString("commit"), method = class_getInstanceMethod(kind, name)!
    typealias Commit = @convention(c) (AnyObject, Selector) -> Void
    let old = unsafeBitCast(method_getImplementation(method), to: Commit.self)
    let new: @convention(block) (AnyObject) -> Void = { buffer in
        (buffer as! any MTLCommandBuffer).addCompletedHandler { done in
            let time = done.gpuEndTime - done.gpuStartTime
            chip.withLock { $0.append(time * 1000) }
        }
        old(buffer, name)
    }
    method_setImplementation(method, imp_implementationWithBlock(new))
}
// fps PROJECT NAME : time per frame of the real live view at 1920 x 1080, as fast as it goes. Turning around the scene, and moving forward.
MainActor.assumeIsolated {
    _ = NSApplication.shared
    precondition(CommandLine.arguments.count == 3, "Supply a project path and benchmark name")
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    let scene = try! PackageReader().read(at: url).snapshot
    let evaluator = SceneEvaluator(), first = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 16.0 / 9)
    let device = MTLCreateSystemDefaultDevice()!, renderer = MetalViewportRenderer(device: device)
    watchChip(device)
    let view = MTKView(frame: CGRect(x: 0, y: 0, width: 960, height: 540), device: device)
    renderer.attach(to: view)
    view.autoResizeDrawable = false
    view.drawableSize = CGSize(width: 1920, height: 1080)
    (view.layer as? CAMetalLayer)?.displaySyncEnabled = false
    renderer.shadingMode = .sceneLit
    // FULL=1 measures all the detail. Otherwise the view takes detail away when it is slow, as in the app.
    renderer.adaptsToMotion = ProcessInfo.processInfo.environment["FULL"] == nil
    let eye = first.cameraPositionWorld, ahead = first.activeCamera.forward
    let middle = eye + ahead * max(simd_dot(first.sceneBounds.center - eye, ahead), 1)
    func turned(_ angle: Double) -> RenderPacket {
        let o = eye - middle
        return evaluator.reproject(first, cameraOverride: .lookAt(eye: middle + SIMD3(o.x * cos(angle) + o.z * sin(angle), o.y, o.z * cos(angle) - o.x * sin(angle)), target: middle))
    }
    func look(_ angle: Double) -> RenderPacket {
        let a = SIMD3(ahead.x * cos(angle) + ahead.z * sin(angle), ahead.y, ahead.z * cos(angle) - ahead.x * sin(angle))
        return evaluator.reproject(first, cameraOverride: .lookAt(eye: eye, target: eye + a * 5))
    }
    @MainActor func draw(_ packet: RenderPacket) {
        let before = renderer.diagnostics().renderedFrameCount
        renderer.currentPacket = packet
        var tries = 0
        while renderer.diagnostics().renderedFrameCount == before, tries < 10_000 { autoreleasepool { view.draw() }; if renderer.diagnostics().renderedFrameCount == before { usleep(100); tries += 1 } }
    }
    for i in 0..<20 { draw(turned(Double(i) * 1e-4)) }
    var line = CommandLine.arguments[2]
    for (name, make) in [("almost still", { (i: Int) in turned(Double(i) * 1e-5) }), ("orbit", { (i: Int) in turned(Double(i) * 0.01) }), ("look around", { (i: Int) in look(Double(i) * 0.01) })] {
        let packets = (0..<240).map(make)
        for p in packets.prefix(5) { draw(p) }
        usleep(100_000)
        chip.withLock { $0 = [] }
        for (n, p) in packets.enumerated() {
            draw(p)
            let deadline = Date().addingTimeInterval(3)
            while chip.withLock({ $0.count }) <= n {
                guard Date() < deadline else { fatalError("No GPU result for frame \(n)") }
                usleep(50)
            }
        }
        usleep(200_000)
        let times = chip.withLock { $0 }, sorted = times.sorted()
        line += String(format: " | %@: middle %.2f mean %.2f worst %.2f (%d)", name, sorted[sorted.count / 2], times.reduce(0, +) / 240, sorted.last!, times.count)
    }
    print(line + (renderer.adaptsToMotion ? " | adapts" : " | full detail"))
}
