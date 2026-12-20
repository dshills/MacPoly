import Foundation
import ModelIO
import PolyCore
import simd

private func withScratch<T>(_ body: (URL) throws -> T) throws -> T {
    let fm = FileManager.default
    let url = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: url) }
    return try body(url)
}

extension ProfileMesh {
    func alembic() throws -> Data {
        try withScratch { directory in
            let url = directory.appendingPathComponent("scene.abc")
            let allocator = MDLMeshBufferDataAllocator()
            var vertices = Data()
            vertices.reserveCapacity(points.count * 12)
            for p in points { for j in 0..<3 { vertices.appendLE(Float(p[j]).bitPattern) } }
            let desc = MDLVertexDescriptor()
            desc.attributes[0] = MDLVertexAttribute(name: MDLVertexAttributePosition, format: .float3,
                                                    offset: 0, bufferIndex: 0)
            desc.layouts[0] = MDLVertexBufferLayout(stride: 12)
            let submesh = MDLSubmesh(indexBuffer: allocator.newBuffer(with: indices.withUnsafeBytes { Data($0) },
                                                                       type: .index),
                                     indexCount: indices.count, indexType: .uInt32, geometryType: .triangles, material: nil)
            let mesh = MDLMesh(vertexBuffer: allocator.newBuffer(with: vertices, type: .vertex),
                               vertexCount: points.count, descriptor: desc, submeshes: [submesh])
            mesh.name = "Geometry"
            // Model I/O writes a zero scale when the transform is absent.
            mesh.transform = MDLTransform(matrix: matrix_identity_float4x4)
            let asset = MDLAsset()
            asset.add(mesh)
            try asset.export(to: url)
            let bytes = try Data(contentsOf: url)
            try Self.check(bytes.starts(with: "Ogawa".utf8), "Apple Model I/O did not emit an Alembic archive.")
            return bytes
        }
    }

    static func readAlembic(_ bytes: Data) throws -> Self {
        try check(bytes.starts(with: "Ogawa".utf8), "Expected an Ogawa Alembic archive.")
        return try withScratch { directory in
            let url = directory.appendingPathComponent("scene.abc")
            try bytes.write(to: url)
            let asset = MDLAsset(url: url)
            var output = Self()
            for case let mesh as MDLMesh in asset.childObjects(of: MDLMesh.self) {
                guard let vertex = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3),
                      let subs = mesh.submeshes as? [MDLSubmesh] else {
                    throw ExchangeError.unsupportedFeature("Alembic needs mesh positions and triangle indices.")
                }
                try check((1...2*limit).contains(mesh.vertexCount) && vertex.stride >= 12)
                let matrix = Self.doubleMatrix(MDLTransform.globalTransform(with: mesh, atTime: asset.startTime))
                let reflected = simd_determinant(matrix.upperLeft3x3) < 0
                var remap = [SIMD3<Double>: UInt32]()
                for sub in subs {
                    try check(sub.geometryType == .triangles && sub.indexCount % 3 == 0 &&
                              sub.indexCount <= 3*limit - output.indices.count, "Expected triangulated Alembic.")
                    let buffer = sub.indexBuffer(asIndexType: .uInt32)
                    try check(buffer.length >= 4 * sub.indexCount)
                    let map = buffer.map()
                    for i in 0..<sub.indexCount {
                        let index = Int(map.bytes.loadUnaligned(fromByteOffset: 4*i, as: UInt32.self))
                        try check(index < mesh.vertexCount)
                        let ptr = vertex.dataStart.advanced(by: index * vertex.stride)
                        var p = SIMD3<Double>()
                        for j in 0..<3 { p[j] = Double(ptr.loadUnaligned(fromByteOffset: j*4, as: Float.self)) }
                        p = matrix.transformPoint(p)
                        if let id = remap[p] { output.indices.append(id) }
                        else {
                            let id = UInt32(output.points.count)
                            output.points.append(p)
                            remap[p] = id
                            output.indices.append(id)
                        }
                        if i % 3 == 2 {
                            output.counts.append(3)
                            let end = output.indices.count
                            if reflected { output.indices.swapAt(end-2,end-1) }
                        }
                    }
                    withExtendedLifetime(map) {}
                }
            }
            try check(!output.points.isEmpty, "Apple Model I/O could not read any Alembic mesh samples.")
            return output
        }
    }
}

/// OpenVDB is optional. The interpreter is explicitly selected by the host,
/// never by a document. The script and all arguments except private paths are
/// constants. No document-supplied code or module names cross this boundary.
enum GridBridge {
    private static var interpreter: String? {
        guard let path = ProcessInfo.processInfo.environment["MACPOLY_OPENVDB_PYTHON"],
              path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return path
    }
    static var available: Bool { interpreter != nil }

    static func validate(_ grid: VolumeSource) throws {
        try grid.validate()
        try ProfileMesh.check(grid.dimensions.min() == grid.dimensions.max() &&
                              grid.spacing.min() == grid.spacing.max() && grid.spacing.x <= 1024 &&
                              simd_length(grid.origin) <= 1e7, "Expected one cubic density grid with uniform spacing.")
    }

    static func encode(_ grid: VolumeSource) throws -> Data {
        try validate(grid)
        return try convert(JSONEncoder().encode(grid), writing: true)
    }

    static func decode(_ data: Data) throws -> VolumeSource {
        let field = try JSONDecoder().decode(VolumeSource.self, from: convert(data, writing: false))
        try validate(field)
        return field
    }

    private static func convert(_ bytes: Data, writing: Bool) throws -> Data {
        guard let interpreter else { throw ExchangeError.unsupportedFeature("Configure MACPOLY_OPENVDB_PYTHON.") }
        return try withScratch { directory in
            let field = directory.appendingPathComponent("density.json"), vdb = directory.appendingPathComponent("density.vdb")
            let input = writing ? field : vdb, output = writing ? vdb : field
            try bytes.write(to: input)
            let process = Process(), done = DispatchSemaphore(value: 0)
            process.executableURL = URL(fileURLWithPath: interpreter)
            process.currentDirectoryURL = directory
            process.environment = ["HOME":directory.path,"TMPDIR":directory.path,"PATH":"/usr/bin:/bin"]
            process.arguments = ["-I", "-c", script, input.path, output.path]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { _ in done.signal() }
            try process.run()
            if done.wait(timeout: .now() + 30) == .timedOut {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                throw ExchangeError.ioFailure("OpenVDB conversion exceeded 30 seconds.")
            }
            try ProfileMesh.check(process.terminationStatus == 0,
                "OpenVDB requires Python with numpy and openvdb, one uniform float density grid in [0,1] up to 96³.")
            return try ExchangeRoot(directory).read(output.lastPathComponent, relativeTo: input, maximumBytes: 16 << 20)
        }
    }

    private static let script = #"""
    import sys, json, base64, resource
    resource.setrlimit(resource.RLIMIT_CPU,(25,25))
    resource.setrlimit(resource.RLIMIT_FSIZE,(16<<20,16<<20))
    import numpy as np
    import openvdb as vdb
    source, dest = sys.argv[1:]
    def check(predicate):
        if not predicate: raise ValueError('unsupported grid')
    if source.endswith('.json'):
        f = json.load(open(source,'rb'))
        n = f['dimensions'][0]
        data = np.frombuffer(base64.b64decode(f['density']),np.uint8).reshape(n,n,n).transpose(2,1,0)
        g = vdb.FloatGrid()
        g.name = 'density'
        g.gridClass = vdb.GridClass.FOG_VOLUME
        t = vdb.createLinearTransform(voxelSize=f['spacing'][0])
        t.postTranslate(tuple(f['origin']))
        g.transform = t
        g.copyFromArray(np.ascontiguousarray(data,dtype=np.float32)/255)
        vdb.write(dest,grids=[g],metadata={'macpoly:resolution':n,'macpoly:lengthUnit':'m'})
    else:
        info = vdb.readAllGridMetadata(source)
        check(len(info)==1 and isinstance(info[0],vdb.FloatGrid) and info[0].name=='density')
        check(info[0].metadata.get('file_voxel_count',0)<=96**3)
        grids, meta = vdb.readAll(source)
        g, = grids
        check(g.background==0 and 0 < g.activeVoxelCount() <= 96**3 and meta.get('macpoly:lengthUnit','m')=='m')
        lo,hi = map(np.array,g.evalActiveVoxelBoundingBox())
        n = int(meta.get('macpoly:resolution',max(hi-lo)+1))
        if 'macpoly:resolution' in meta: lo = np.zeros(3,dtype=np.int64)
        check(1<=n<=96 and np.all(hi-lo<n) and np.all(np.array(g.evalActiveVoxelBoundingBox()[0])>=lo))
        t = g.transform
        origin = t.indexToWorld(tuple(map(int,lo)))
        pitch = t.voxelSize()[0]
        check(t.isLinear and 0.0001<=pitch<=1024)
        for axis in np.eye(3):
            check(np.allclose(t.indexToWorld(tuple(lo+axis)), np.array(origin)+axis*pitch,rtol=1e-12,atol=1e-10))
        a = np.zeros((n,n,n),np.float32)
        g.copyToArray(a,ijk=tuple(map(int,lo)))
        check(a.min()>=0 and a.max()<=1)
        data = np.rint(a.transpose(2,1,0)*255).astype(np.uint8)
        check(data.max()>0)
        json.dump(dict(dimensions=[n]*3,origin=origin,spacing=[pitch]*3,
                       density=base64.b64encode(data.tobytes()).decode(),threshold=min(0.5,float(data.max())/510)),open(dest,'w'))
    """#
}
