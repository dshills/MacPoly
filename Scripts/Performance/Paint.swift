import AppKit
import Foundation
import MetalKit
import PolyCore
import PolyEvaluation
import PolyMetal

// Use the real material viewport offscreen. Wait for its Metal queue before
// measuring the next update. Input translation, ray picking and final undo
// construction are outside this measurement.
final class PaintView: MTKView {
    var captured: (any CAMetalDrawable)?
    override var currentDrawable: (any CAMetalDrawable)? {
        if let next = super.currentDrawable { captured = next }
        return captured
    }
}

@MainActor
func run() throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let device = MTLCreateSystemDefaultDevice()!
    let renderer = MetalViewportRenderer(device: device)
    let view = PaintView(frame: NSRect(x: 0, y: 0, width: 960, height: 720), device: device)
    renderer.attach(to: view)
    renderer.shadingMode = .materialPreview
    view.autoResizeDrawable = false
    view.drawableSize = CGSize(width: 960, height: 720)
    let queue = renderer.commandQueue!
    let evaluator = SceneEvaluator()
    var doc = DocumentSnapshot.makeDefault()
    let id = doc.objectOrder.first { doc.objects[$0]?.kind.meshData != nil }!
    var data = doc.objects[id]!.kind.meshData!
    let image = try TexturePaintCanvas(width: 4096, height: 4096).makeImageResource().get()
    let binding = TextureBinding(imageID: image.id)
    let material = MaterialResource(name: "Paint", baseColorTexture: binding)
    data.materialSlots = [material.id]
    doc.objects[id]!.kind = .mesh(data)
    doc.materials[material.id] = material
    doc.images[image.id] = image
    let stroke = try TilePaintStroke(binding: binding, images: doc.images)
    let brush = PaintBrushSettings(radiusPixels: 48)
    func refresh() {
        doc.revision &+= 1
        let packet = evaluator.evaluate(snapshot: doc, aspectRatio: 4.0 / 3)
        precondition(!packet.hasBlockingErrors)
        renderer.currentPacket = packet
    }
    func draw() {
        view.captured = nil
        let expected = renderer.diagnostics().renderedFrameCount + 1
        view.draw()
        let fence = queue.makeCommandBuffer()!
        fence.commit()
        fence.waitUntilCompleted()
        precondition(fence.status == .completed && renderer.diagnostics().renderedFrameCount == expected)
    }
    func pixels() -> Data {
        let texture = view.captured!.texture
        let bytes = texture.width * texture.height * 4
        let read = device.makeBuffer(length: bytes, options: .storageModeShared)!
        let command = queue.makeCommandBuffer()!
        let blit = command.makeBlitCommandEncoder()!
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                  to: read, destinationOffset: 0, destinationBytesPerRow: texture.width * 4,
                  destinationBytesPerImage: bytes)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        precondition(command.status == .completed)
        return Data(bytes: read.contents(), count: bytes)
    }
    refresh()
    draw()
    let original = pixels()
    #if !BASELINE
    renderer.paintStroke = stroke
    #endif
    var times = [Double]()
    var uploads = [UInt64]()
    for i in 0..<10 {
        try autoreleasepool {
            let bytes = renderer.resourceCache!.stats().textureUploadBytes
            let start = DispatchTime.now().uptimeNanoseconds
            try stroke.paint(to: [0.45 + Float(i) * 0.011, 0.50], brush: brush)
            #if BASELINE
            doc.images[image.id] = try stroke.preview()[image.id]!
            refresh()
            #endif
            draw()
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            if i == 0 { print("First paint update ms", elapsed) }
            else {
                times.append(elapsed)
                uploads.append(renderer.resourceCache!.stats().textureUploadBytes - bytes)
            }
        }
    }
    let preview = pixels()
    precondition(preview != original)
    try preview.write(to: output.appendingPathComponent("paint.bgra"))
    #if !BASELINE
    renderer.paintStroke = nil
    draw()
    precondition(pixels() == original)
    #endif
    let final = try stroke.preview()[image.id]!
    doc.images[image.id] = final
    refresh()
    draw()
    precondition(pixels() == preview)
    try final.encodedBytes.write(to: output.appendingPathComponent("paint.png"))
    print("4096² texture, 9 warm updates, median ms", times.sorted()[4], "median bytes", uploads.sorted()[4])
}
try run()
