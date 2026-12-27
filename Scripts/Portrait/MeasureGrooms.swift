// Report evaluated triangle counts and the device's required uncompacted
// bottom-level acceleration structure sizes. No GPU command buffers are sent.
import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyGeometry
import PolyStorage

func measure(_ scene: DocumentSnapshot, _ quality: EvaluationQuality, _ device: MTLDevice) throws {
    let start = Date()
    let packet = SceneEvaluator().evaluate(snapshot: scene, quality: quality)
    let elapsed = Date().timeIntervalSince(start)
    guard !packet.hasBlockingErrors else {
        throw PolyCoreError.invalidOperation(String(describing: packet.diagnostics))
    }
    var triangles = 0
    var bytes = 0
    var scratch = 0
    var hair = 0
    for batch in packet.instanceBatches { hair += packet.meshes[batch.prototype.contentKey]!.triangleCount }
    for mesh in packet.meshes.values {
        let display = try mesh.meshHandle.triangulateDisplay().get().displayMesh
        let stride = MemoryLayout<PGDisplayVertex>.stride
        guard let vb = device.makeBuffer(length: display.vertices.count * stride, options: .storageModePrivate),
            let ib = device.makeBuffer(length: display.indices.count * 4, options: .storageModePrivate)
        else {
            throw PolyCoreError.invalidOperation("Insufficient device memory")
        }
        let desc = MTLPrimitiveAccelerationStructureDescriptor()
        desc.geometryDescriptors = display.submeshes.filter { $0.indexCount >= 3 }.map { part in
            let g = MTLAccelerationStructureTriangleGeometryDescriptor()
            g.vertexBuffer = vb
            g.vertexStride = stride
            g.vertexFormat = .float3
            g.indexBuffer = ib
            g.indexBufferOffset = Int(part.indexOffset) * 4
            g.indexType = .uint32
            g.triangleCount = Int(part.indexCount) / 3
            g.opaque = true
            return g
        }
        if #available(macOS 26.0, *) { desc.usage = .preferFastIntersection }
        let sizes = device.accelerationStructureSizes(descriptor: desc)
        bytes += max(256, sizes.accelerationStructureSize)
        scratch = max(scratch, sizes.buildScratchBufferSize)
        triangles += mesh.triangleCount
    }
    print(
        scene.name, quality, "strand triangles", hair, "unique triangles", triangles, "BLAS bytes", bytes,
        "largest scratch", scratch, "evaluation seconds", elapsed)
}
guard let device = MTLCreateSystemDefaultDevice() else { throw PolyCoreError.invalidOperation("No Metal device") }
for arg in CommandLine.arguments.dropFirst() {
    if let count = Int(arg) {
        var scene = DocumentSnapshot.makeDefault()
        let id = scene.defaultInitialSelection.activeObjectID!
        let mesh = scene.meshes[scene.objects[id]!.kind.meshData!.meshID]!
        scene.name = "Budget-\(count)"
        scene.grooms[id] = try .bind(
            to: mesh, count: count / 20, length: 0.07, radius: 0.00018, segments: 5, children: 3)
        try measure(scene, count == 64000 ? .viewport : .full, device)
    } else {
        let scene = try PackageReader().read(at: URL(fileURLWithPath: arg)).snapshot
        for quality in [EvaluationQuality.viewport, .full] { try measure(scene, quality, device) }
    }
}
