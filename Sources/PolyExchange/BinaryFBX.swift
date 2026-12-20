import Foundation
import simd
import zlib

// Binary FBX static mesh profile. Parse only the common mesh and transform
// records. Media, links, properties and scripts never trigger secondary I/O.
private enum FBXValue {
    case text(String), int(Int32), id(Int64), real(Double), array(UInt8,Data)

    var number: Double? {
        switch self {
        case .int(let n): return Double(n)
        case .real(let n): return n
        default: return nil
        }
    }

    func append(to buffer: inout Data) {
        switch self {
        case .text(let text):
            buffer.append(83)
            buffer.appendLE(UInt32(text.utf8.count))
            buffer.append(contentsOf: text.utf8)
        case .int(let value): buffer.append(73); buffer.appendLE(value)
        case .id(let value): buffer.append(76); buffer.appendLE(value)
        case .real(let value): buffer.append(68); buffer.appendLE(value.bitPattern)
        case .array(let kind, let data):
            buffer.append(kind)
            buffer.appendLE(UInt32(data.count / (kind == 100 ? 8 : 4)))
            buffer.appendLE(UInt32(0))
            buffer.appendLE(UInt32(data.count))
            buffer.append(data)
        }
    }
}

private struct FBXNode {
    static let header = Data("Kaydara FBX Binary  \0\u{1a}\0".utf8)
    let name: String
    var properties: [FBXValue]
    var children: [FBXNode]

    init(_ name: String, _ values: [FBXValue] = [], _ children: [FBXNode] = []) {
        self.name = name
        properties = values
        self.children = children
    }

    subscript(_ name: String) -> FBXNode? { children.first { $0.name == name } }

    func append(to buffer: inout Data) {
        let offset = buffer.count
        buffer.appendLE(UInt32(0))
        buffer.appendLE(UInt32(properties.count))
        buffer.appendLE(UInt32(0))
        buffer.append(UInt8(name.utf8.count))
        buffer.append(contentsOf: name.utf8)
        let start = buffer.count
        for property in properties { property.append(to: &buffer) }
        let size = UInt32(buffer.count - start).littleEndian
        withUnsafeBytes(of: size) { buffer.replaceSubrange((offset+8)..<(offset+12), with: $0) }
        for child in children { child.append(to: &buffer) }
        if !children.isEmpty { buffer.append(Data(repeating: 0,count: 13)) }
        let end = UInt32(buffer.count).littleEndian
        withUnsafeBytes(of: end) { buffer.replaceSubrange(offset..<(offset+4), with: $0) }
    }

    func parameters() throws -> [String:[Double]] {
        var result = [String:[Double]]()
        for p in self["Properties70"]?.children ?? [] where p.name == "P" {
            if case .text(let key) = p.properties.first {
                let values = p.properties.dropFirst(4).compactMap(\.number)
                try ProfileMesh.check(values.allSatisfy(\.isFinite))
                result[key] = values
            }
        }
        return result
    }

    func transform() throws -> simd_double4x4 {
        let p = try parameters()
        let ones = SIMD3<Double>(repeating: 1)
        func vector(_ key: String, _ fallback: SIMD3<Double> = .zero) throws -> SIMD3<Double> {
            guard let value = p[key] else { return fallback }
            try ProfileMesh.check(value.count == 3)
            return SIMD3(value[0],value[1],value[2])
        }
        for key in ["RotationOffset","RotationPivot","ScalingOffset","ScalingPivot","PreRotation",
                    "PostRotation","GeometricTranslation","GeometricRotation","GeometricScaling"] {
            let expected = key == "GeometricScaling" ? ones : .zero
            try ProfileMesh.check(try vector(key,expected) == expected, "FBX pivots and geometry offsets unsupported.")
        }
        try ProfileMesh.check((p["RotationOrder"]?.first ?? 0) == 0, "Only XYZ FBX rotations are supported.")
        let t = try vector("Lcl Translation"), s = try vector("Lcl Scaling",ones)
        let r = try vector("Lcl Rotation") * (Double.pi / 180)
        let rotation = simd_quatd(angle: r.z, axis: .init(0,0,1)) *
            simd_quatd(angle: r.y, axis: .init(0,1,0)) * simd_quatd(angle: r.x, axis: .init(1,0,0))
        var matrix = simd_double4x4(rotation) * simd_double4x4(diagonal: .init(s,1))
        matrix.columns.3 = SIMD4(t,1)
        return matrix
    }
}

private struct FBXReader {
    var input: PolygonCursor
    var wide = false
    var bytesLeft = ProfileMesh.bytes
    var records = 0

    mutating func word() throws -> Int {
        if !wide { return Int(try input.read(UInt32.self)) }
        let n = try input.read(UInt64.self)
        try ProfileMesh.check(n <= ProfileMesh.bytes)
        return Int(n)
    }

    mutating func take(_ count: Int) throws -> Data {
        try ProfileMesh.check(count <= input.remaining)
        defer { input.offset += count }
        return input.data.subdata(in: input.offset..<(input.offset+count))
    }

    mutating func value() throws -> FBXValue {
        let tag = try input.read(UInt8.self)
        switch tag {
        case 67: return .int(Int32(try input.read(UInt8.self)))
        case 89: return .int(Int32(try input.read(Int16.self)))
        case 73: return .int(try input.read(Int32.self))
        case 76: return .id(try input.read(Int64.self))
        case 68: return .real(Double(bitPattern: try input.read(UInt64.self)))
        case 70: return .real(Double(Float(bitPattern: try input.read(UInt32.self))))
        case 83,82:
            let n = Int(try input.read(UInt32.self))
            try ProfileMesh.check(n <= 1 << 20)
            return .text(String(decoding: try take(n), as: UTF8.self))
        case 100,105:
            let count = Int(try input.read(UInt32.self)), encoding = try input.read(UInt32.self)
            let length = Int(try input.read(UInt32.self))
            let size = count * (tag == 100 ? 8 : 4)
            try ProfileMesh.check(size > 0 && size <= bytesLeft && length <= input.remaining)
            bytesLeft -= size
            let payload = try take(length)
            if encoding == 0 {
                try ProfileMesh.check(size == length)
                return .array(tag,payload)
            }
            try ProfileMesh.check(encoding == 1 && length > 0, "Unsupported FBX array encoding.")
            var data = Data(count: size)
            var written = UInt(size)
            let status = data.withUnsafeMutableBytes { output in
                payload.withUnsafeBytes { source in
                    uncompress(output.bindMemory(to: UInt8.self).baseAddress, &written,
                               source.bindMemory(to: UInt8.self).baseAddress, UInt(length))
                }
            }
            try ProfileMesh.check(status == Z_OK && written == size, "Corrupt compressed FBX array.")
            return .array(tag,data)
        default: throw ExchangeError.unsupportedFeature("Unsupported FBX property encoding.")
        }
    }

    mutating func nodes(until bound: Int, depth: Int = 0) throws -> [FBXNode] {
        try ProfileMesh.check(depth < 12)
        var result = [FBXNode]()
        while input.offset < bound {
            let end = try word(), count = try word(), length = try word()
            let nameLength = Int(try input.read(UInt8.self))
            if end == 0 {
                try ProfileMesh.check(count == 0 && length == 0 && nameLength == 0)
                return result
            }
            let name = String(decoding: try take(nameLength),as: UTF8.self)
            records += 1
            try ProfileMesh.check(records <= 200_000 && end >= input.offset + length && end <= bound)
            guard ["Objects","Connections","GlobalSettings","Model","Geometry","Properties70","P","C",
                   "Vertices","PolygonVertexIndex"].contains(name) else {
                input.offset = end
                continue
            }
            try ProfileMesh.check(count <= 32)
            let start = input.offset
            var properties = [FBXValue]()
            for _ in 0..<count { properties.append(try value()) }
            try ProfileMesh.check(input.offset == start + length)
            let children = try nodes(until: end, depth: depth+1)
            try ProfileMesh.check(input.offset == end)
            result.append(.init(name,properties,children))
        }
        return result
    }
}

extension ProfileMesh {
    func fbx() throws -> Data {
        var xyz = Data(), polygons = Data()
        for p in points { for j in 0..<3 { xyz.appendLE((p[j]*100).bitPattern) } }
        for (i,index) in indices.enumerated() { polygons.appendLE(i % 3 == 2 ? ~index : index) }
        let axes: [(String, Int32)] = [("UpAxis",1),("UpAxisSign",1),("FrontAxis",2),
                                        ("FrontAxisSign",1),("CoordAxis",0),("CoordAxisSign",1)]
        var settings = axes.map { key, value in
            FBXNode("P",[.text(key),.text("int"),.text("Integer"),.text(""),.int(value)])
        }
        settings.append(.init("P",[.text("UnitScaleFactor"),.text("double"),.text("Number"),.text(""),.real(1)]))
        let nodes: [FBXNode] = [
            .init("FBXHeaderExtension",[],[.init("FBXHeaderVersion",[.int(1003)]),.init("FBXVersion",[.int(7400)]),
                                           .init("Creator",[.text("MacPoly")])]),
            .init("GlobalSettings",[],[.init("Version",[.int(1000)]),.init("Properties70",[],settings)]),
            .init("Documents",[],[.init("Count",[.int(1)]),
                                  .init("Document",[.id(1),.text("Scene"),.text("Scene")],[.init("RootNode",[.id(0)])])]),
            .init("Definitions",[],[.init("Version",[.int(100)]),.init("Count",[.int(2)]),
                                    .init("ObjectType",[.text("Model")],[.init("Count",[.int(1)])]),
                                    .init("ObjectType",[.text("Geometry")],[.init("Count",[.int(1)])])]),
            .init("Objects",[],[
                .init("Geometry",[.id(2),.text("Mesh\0\u{1}Geometry"),.text("Mesh")],[
                    .init("GeometryVersion",[.int(124)]),.init("Vertices",[.array(100,xyz)]),
                    .init("PolygonVertexIndex",[.array(105,polygons)])]),
                .init("Model",[.id(3),.text("Mesh\0\u{1}Model"),.text("Mesh")],[
                    .init("Version",[.int(232)]),.init("Properties70"),.init("Culling",[.text("CullingOff")])])]),
            .init("Connections",[],[.init("C",[.text("OO"),.id(3),.id(0)]),
                                    .init("C",[.text("OO"),.id(2),.id(3)])])]
        var bytes = FBXNode.header
        bytes.appendLE(UInt32(7400))
        for node in nodes { node.append(to: &bytes) }
        bytes.append(Data(repeating: 0,count: 13))
        bytes.append(contentsOf: [0xfa,0xbc,0xab,0x09,0xd0,0xc8,0xd4,0x66,0xb1,0x76,0xfb,0x83,0x1c,0xf7,0x26,0x7e])
        bytes.append(Data(repeating: 0,count: 4))
        bytes.append(Data(repeating: 0,count: 16-bytes.count%16))
        bytes.appendLE(UInt32(7400))
        bytes.append(Data(repeating: 0,count: 120))
        bytes.append(contentsOf: [0xf8,0x5a,0x8c,0x6a,0xde,0xf5,0xd9,0x7e,0xec,0xe9,0x0c,0xe3,0x75,0x8f,0x29,0x0b])
        return bytes
    }

    static func readFBX(_ data: Data) throws -> Self {
        try check(data.starts(with: FBXNode.header), "Expected binary FBX.")
        var reader = FBXReader(input: .init(data: data, offset: FBXNode.header.count))
        let version = try reader.input.read(UInt32.self)
        try check((7300...7700).contains(version), "Expected FBX 7.3–7.7.")
        reader.wide = version >= 7500
        let root = FBXNode("Root",[],try reader.nodes(until: data.count))
        let settings = try root["GlobalSettings"]?.parameters() ?? [:]
        for (key,value) in ["UpAxis":1.0,"CoordAxis":0,"FrontAxis":2,"CoordAxisSign":1,"UpAxisSign":1,"FrontAxisSign":1] {
            try check((settings[key]?.first ?? value) == value, "Expected standard +Y up FBX axes.")
        }
        let unit = (settings["UnitScaleFactor"]?.first ?? 1) / 100
        try check(unit > 0 && unit < 1e6)
        var models = [Int64:simd_double4x4](), links = [Int64:[Int64]](), result = Self()
        for node in root["Objects"]?.children ?? [] where node.name == "Model" {
            guard case .id(let id) = node.properties.first, id != 0, models[id] == nil else {
                throw ExchangeError.invalidInput("Missing or duplicate FBX model.")
            }
            models[id] = try node.transform()
        }
        for node in root["Connections"]?.children ?? [] {
            let p = node.properties
            if p.count == 3, case .text("OO") = p[0], case .id(let child) = p[1], case .id(let parent) = p[2] {
                links[child,default:[]].append(parent)
            }
        }
        for node in root["Objects"]?.children ?? [] where node.name == "Geometry" {
            guard case .text("Mesh") = node.properties.last else { continue }
            guard case .id(let id) = node.properties.first, let instances = links[id],
                  case .array(100,let v) = node["Vertices"]?.properties.first,
                  case .array(105,let f) = node["PolygonVertexIndex"]?.properties.first else {
                throw ExchangeError.invalidInput("Incomplete FBX mesh.")
            }
            try check(!v.isEmpty && v.count % 24 == 0 && !f.isEmpty && f.count % 4 == 0)
            for instance in instances {
                var matrix = matrix_identity_double4x4, model = instance, depth = 0
                while model != 0 {
                    guard let m = models[model], depth < 128, (links[model]?.count ?? 0) <= 1 else {
                        throw ExchangeError.invalidInput("Unresolved or cyclic FBX parent.")
                    }
                    matrix = m * matrix
                    depth += 1
                    model = links[model]?.first ?? 0
                }
                let reverse = simd_determinant(matrix.upperLeft3x3) < 0
                var xyz = PolygonCursor(data: v), polygons = PolygonCursor(data: f)
                let base = UInt32(result.points.count)
                try check(v.count/24 <= 2*limit - result.points.count && f.count/4 <= 3*limit - result.indices.count)
                while xyz.remaining > 0 {
                    var p = SIMD3<Double>()
                    for j in 0..<3 { p[j] = Double(bitPattern: try xyz.read(UInt64.self)) }
                    result.points.append(matrix.transformPoint(p)*unit)
                }
                var face = [UInt32]()
                while polygons.remaining > 0 {
                    let i = try polygons.read(Int32.self)
                    let index = UInt32(i < 0 ? ~i : i)
                    try check(index < v.count/24 && face.count < 4096)
                    face.append(index+base)
                    if i < 0 {
                        result.counts.append(UInt32(face.count))
                        if reverse { face.reverse() }
                        result.indices.append(contentsOf: face)
                        face.removeAll(keepingCapacity: true)
                    }
                }
                try check(face.isEmpty)
            }
        }
        return result
    }
}
