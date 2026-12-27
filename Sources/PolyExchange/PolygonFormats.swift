import Foundation
import PolyCore
import simd

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}

/// Little-endian values are read unaligned. Token and line scans work directly
/// on bytes to avoid materializing millions of substrings for large ASCII files.
struct PolygonCursor {
    let data: Data
    var offset: Int
    init(data: Data, offset: Int = 0) {
        self.data = data.startIndex == 0 ? data : Data(data)
        self.offset = offset
    }
    var remaining: Int { data.count - offset }
    mutating func read<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        try ProfileMesh.check(remaining >= MemoryLayout<T>.size, "Truncated binary data.")
        defer { offset += MemoryLayout<T>.size }
        return T(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) })
    }

    mutating func token(line: Bool = false) throws -> String {
        if !line { while remaining > 0 && data[offset] <= 32 { offset += 1 } }
        let start = offset
        while remaining > 0 && (line ? data[offset] != 10 : data[offset] > 32) {
            offset += 1
            try ProfileMesh.check(offset-start <= (line ? 8192 : 256), "Oversized text field.")
        }
        let end = offset
        if line && remaining > 0 { offset += 1 }
        guard end > start, let text = String(data: data[start..<end], encoding: .utf8) else {
            throw ExchangeError.invalidInput("Invalid text field or truncated file.")
        }
        return text
    }

    mutating func number() throws -> Double {
        guard let value = Double(try token()), value.isFinite else { throw ExchangeError.invalidInput("Invalid number.") }
        return value
    }

    mutating func expect(_ word: String) throws {
        try ProfileMesh.check(try token().lowercased() == word, "Expected \(word).")
    }
}

extension ProfileMesh {
    func stl(unitScale: Double = 1000, asciiName: String? = nil) throws -> Data {
        let name = asciiName.map { String($0.prefix(256)).components(separatedBy: .newlines).joined(separator:" ") }
        var data = Data()
        if let name { data.append(contentsOf: "solid \(name)\n".utf8) }
        else {
            data = Data(repeating: 0, count: 80)
            data.appendLE(UInt32(counts.count))
        }
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = points[Int(indices[i])], b = points[Int(indices[i+1])], c = points[Int(indices[i+2])]
            let n = simd_normalize(simd_cross(b-a,c-a))
            try Self.check(simd_length_squared(n).isFinite, "Degenerate STL triangle.")
            let vectors = [n,a*unitScale,b*unitScale,c*unitScale].map { SIMD3<Float>($0) }
            try Self.check(vectors.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite },
                           "Coordinates exceed the STL numeric range.")
            if name != nil {
                func text(_ p: SIMD3<Float>) -> String { "\(p.x) \(p.y) \(p.z)" }
                let facet = """
                  facet normal \(text(vectors[0]))
                    outer loop
                      vertex \(text(vectors[1]))
                      vertex \(text(vectors[2]))
                      vertex \(text(vectors[3]))
                    endloop
                  endfacet

                """
                data.append(contentsOf: facet.utf8)
            } else {
                for p in vectors { for j in 0..<3 { data.appendLE(p[j].bitPattern) } }
                data.appendLE(UInt16(0))
            }
        }
        if let name { data.append(contentsOf: "endsolid \(name)\n".utf8) }
        return data
    }

    static func readSTL(_ data: Data, unitScale: Double = 0.001) throws -> Self {
        var result = Self(), cursor = PolygonCursor(data: data)
        var unique = [SIMD3<Double>: UInt32]()
        func add(_ point: SIMD3<Double>) throws {
            try check(simd_length_squared(point) <= 1e26 && result.indices.count < limit * 3)
            if let i = unique[point] { result.indices.append(i) }
            else {
                let id = UInt32(result.points.count)
                unique[point] = id
                result.indices.append(id)
                result.points.append(point * unitScale)
            }
        }
        if data.count >= 84 {
            cursor.offset = 80
            let count = Int(try cursor.read(UInt32.self))
            if count * 50 == cursor.remaining {
                try check(count <= limit)
                for _ in 0..<count {
                    cursor.offset += 12
                    for _ in 0..<3 {
                        var p = SIMD3<Double>()
                        for j in 0..<3 { p[j] = Double(Float(bitPattern: try cursor.read(UInt32.self))) }
                        try add(p)
                    }
                    cursor.offset += 2
                }
                result.counts = Array(repeating: 3, count: count)
                return result
            }
        }
        cursor.offset = 0
        try check(try cursor.token(line: true).lowercased().split(whereSeparator: \.isWhitespace).first == "solid")
        while true {
            let word = try cursor.token().lowercased()
            if word == "endsolid" { break }
            try check(word == "facet")
            try cursor.expect("normal")
            for _ in 0..<3 { _ = try cursor.number() }
            try cursor.expect("outer")
            try cursor.expect("loop")
            for _ in 0..<3 {
                try cursor.expect("vertex")
                try add(SIMD3(cursor.number(),cursor.number(),cursor.number()))
            }
            try cursor.expect("endloop")
            try cursor.expect("endfacet")
            result.counts.append(3)
        }
        while cursor.remaining > 0 && cursor.data[cursor.offset] != 10 { cursor.offset += 1 }
        if cursor.remaining > 0 { cursor.offset += 1 }
        try check(cursor.data.suffix(cursor.remaining).allSatisfy { $0 <= 32 })
        return result
    }

    func ply() -> Data {
        // The header declares one count type for every face. Bytes suit nearly all
        // meshes and every reader. A single larger face moves the whole file to uint.
        let wide = counts.contains { $0 > UInt32(UInt8.max) }
        var bytes = Data("""
        ply
        format binary_little_endian 1.0
        comment MacPoly metres Y-up
        element vertex \(points.count)
        property float x
        property float y
        property float z
        element face \(counts.count)
        property list \(wide ? "uint" : "uchar") int vertex_indices
        end_header

        """.utf8)
        bytes.reserveCapacity(bytes.count + points.count * 12 + counts.count * (wide ? 4 : 1) + indices.count * 4)
        for point in points {
            for j in 0..<3 { bytes.appendLE(Float(point[j]).bitPattern) }
        }
        var cursor = 0
        for count in counts {
            let n = Int(count)
            if wide { bytes.appendLE(count) } else { bytes.append(UInt8(count)) }
            for j in 0..<n { bytes.appendLE(indices[cursor + j]) }
            cursor += n
        }
        return bytes
    }

    static func readPLY(_ data: Data) throws -> Self {
        var result = Self(), cursor = PolygonCursor(data: data)
        func line() throws -> [String] {
            try check(cursor.offset < 65536, "Missing PLY header terminator.")
            return try cursor.token(line: true).split(whereSeparator: \.isWhitespace).map(String.init)
        }
        try check(try line() == ["ply"])
        let format = try line()
        let ascii = format == ["format","ascii","1.0"]
        try check(ascii || format == ["format","binary_little_endian","1.0"], "Unsupported PLY encoding.")
        var vertices = 0, faces = 0, properties = [(String,String)](), list = [String]()
        while true {
            let words = try line()
            if words == ["end_header"] { break }
            switch words.first {
            case "comment", "obj_info": continue
            case "element":
                guard words.count == 3, let count = Int(words[2]), count > 0 else {
                    throw ExchangeError.invalidInput("Invalid PLY element count.")
                }
                if words[1] == "vertex", vertices == 0, count <= 2*limit { vertices = count }
                else if words[1] == "face", vertices > 0, faces == 0, count <= limit { faces = count }
                else { throw ExchangeError.unsupportedFeature("Expected vertex then face data.") }
            case "property":
                if vertices > 0 && faces == 0 && words.count == 3 && properties.count < 64 {
                    properties.append((words[1],words[2]))
                } else if faces > 0 && words.count == 5 && words[1] == "list" && list.isEmpty &&
                            ["vertex_indices","vertex_index"].contains(words[4]) {
                    list = [words[2],words[3]]
                } else { throw ExchangeError.unsupportedFeature("Unsupported PLY property.") }
            default: throw ExchangeError.invalidInput("Unexpected PLY header line.")
            }
        }
        let names = properties.map { $0.1 }
        try check(Set(names).count == names.count && Set(["x","y","z"]).isSubset(of: names) && list.count == 2)
        func value(_ type: String) throws -> Double {
            let integerTypes = ["uchar","uint8","char","int8","short","int16","ushort","uint16","int","int32","uint","uint32"]
            if ascii {
                try check(integerTypes.contains(type) || ["float","float32","double","float64"].contains(type))
                return try cursor.number()
            }
            switch type {
            case "float", "float32": return Double(Float(bitPattern: try cursor.read(UInt32.self)))
            case "double", "float64": return Double(bitPattern: try cursor.read(UInt64.self))
            case "uchar", "uint8": return Double(try cursor.read(UInt8.self))
            case "char", "int8": return Double(try cursor.read(Int8.self))
            case "ushort", "uint16": return Double(try cursor.read(UInt16.self))
            case "short", "int16": return Double(try cursor.read(Int16.self))
            case "uint", "uint32": return Double(try cursor.read(UInt32.self))
            case "int", "int32": return Double(try cursor.read(Int32.self))
            default: throw ExchangeError.unsupportedFeature("Unknown PLY scalar type.")
            }
        }
        // Scanners write red, green and blue. Some older programs put "diffuse_" before them.
        let channels = [["red", "green", "blue"], ["diffuse_red", "diffuse_green", "diffuse_blue"]].first { Set($0).isSubset(of: names) } ?? []
        for _ in 0..<vertices {
            var point = SIMD3<Double>(), color = SIMD4<Float>.one
            for (type, name) in properties {
                let x = try value(type)
                if let channel = channels.firstIndex(of: name) {
                    let full = type.hasPrefix("float") || type.hasPrefix("double") ? 1.0 : type.contains("short") || type.contains("16") ? 65535 : 255
                    color[channel] = ColorService.sRGBToLinear(Float(min(max(x / full, 0), 1)))
                }
                if name == "x" { point.x = x }
                if name == "y" { point.y = x }
                if name == "z" { point.z = x }
            }
            result.points.append(point)
            if !channels.isEmpty { result.colors.append(color) }
        }
        for _ in 0..<faces {
            guard let n = UInt32(exactly: try value(list[0])), (3...4096).contains(n),
                  Int(n) <= limit * 3 - result.indices.count else {
                throw ExchangeError.invalidInput("Invalid PLY face length.")
            }
            result.counts.append(n)
            for _ in 0..<n {
                guard let index = UInt32(exactly: try value(list[1])), index < vertices else {
                    throw ExchangeError.invalidInput("Invalid PLY vertex index.")
                }
                result.indices.append(index)
            }
        }
        try check(cursor.remaining == 0 || (ascii && data.suffix(cursor.remaining).allSatisfy { $0 <= 32 }))
        return result
    }
}
