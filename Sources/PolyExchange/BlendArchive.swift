import Foundation
import CryptoKit
import zlib
import PolyGeometry

/// The native reader deals only in local, bounded byte ranges. Old addresses
/// identify other file blocks, never pointers in this process.
enum BlendLimits {
    static let decoded = 512 << 20
    static let packed = 256 << 20
    static let blocks = 500_000

    static func check(_ condition: Bool, _ detail: String = "Invalid Blender block or data range.") throws {
        if !condition { throw ExchangeError.invalidInput(detail) }
    }

    static func hash(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).hexText
    }

    static func expand(_ payload: Data) throws -> (String, Data) {
        try check(!payload.isEmpty && payload.count <= packed, "Blender file exceeds 256 MiB input budget or is empty.")
        if payload.starts(with:[0x28,0xb5,0x2f,0xfd]) {
            let data = try payload.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Data in
                let input = source.bindMemory(to:UInt8.self).baseAddress
                let length = pg_zstd_decoded_size(input, source.count)
                try check(length > 0 && length <= decoded, "Invalid, unknown or excessive Zstandard expansion.")
                var output = Data(count:length)
                let success = output.withUnsafeMutableBytes { buffer in
                    pg_decode_zstd(buffer.bindMemory(to:UInt8.self).baseAddress, buffer.count, input, source.count)
                }
                try check(success, "Zstandard decompression failed.")
                return output
            }
            return ("zstd",data)
        }
        if payload.starts(with:[0x1f,0x8b]) {
            var stream = z_stream()
            try check(inflateInit2_(&stream,31,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size)) == Z_OK)
            defer { inflateEnd(&stream) }
            let data = try payload.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Data in
                stream.next_in = UnsafeMutablePointer(mutating:source.bindMemory(to:UInt8.self).baseAddress)
                stream.avail_in = UInt32(source.count)
                var output = Data(), temp = Data(count:65536)
                while true {
                    let status = temp.withUnsafeMutableBytes { buffer in
                        stream.next_out = buffer.bindMemory(to:UInt8.self).baseAddress
                        stream.avail_out = UInt32(buffer.count)
                        return inflate(&stream,Z_NO_FLUSH)
                    }
                    let n = temp.count - Int(stream.avail_out)
                    try check(output.count+n <= decoded && (status == Z_STREAM_END || status == Z_OK && n > 0),
                              "Truncated gzip or expanded Blender budget exceeded.")
                    output.append(temp.prefix(n))
                    if status == Z_STREAM_END { break }
                }
                try check(stream.avail_in == 0)
                return output
            }
            return ("gzip",data)
        }
        return ("none", payload.startIndex == 0 ? payload : Data(payload))
    }
}

struct BlendAddress: Hashable {
    let scope: Int
    let address: UInt64
}

struct BlendBlock {
    let scope: Int
    let code: String
    let schema: Int
    let address: UInt64
    let start: Int
    let length: Int
    let count: Int
}

struct BlendLayout {
    struct Field {
        let type: String
        let offset: Int
        let size: Int
        let pointer: Bool
    }

    let name: String
    let size: Int
    let fields: [String:Field]

    static func read(_ data: Data) throws -> [Self] {
        var cursor = PolygonCursor(data:data)
        func tag(_ text:String) throws {
            let raw = Data(text.utf8)
            try BlendLimits.check(cursor.remaining >= raw.count && data[cursor.offset..<(cursor.offset+raw.count)] == raw,
                                  "Malformed Blender SDNA \(text) section.")
            cursor.offset += raw.count
        }
        func count() throws -> Int {
            let n = Int(try cursor.read(UInt32.self))
            try BlendLimits.check((1...65536).contains(n))
            return n
        }
        func align() { cursor.offset = (cursor.offset+3) & ~3 }
        func strings() throws -> [String] {
            var out = [String]()
            for _ in 0..<(try count()) {
                try BlendLimits.check(cursor.remaining > 0)
                guard let end = data[cursor.offset...].prefix(1024).firstIndex(of:0),
                      let text = String(data:data[cursor.offset..<end],encoding:.utf8) else {
                    throw ExchangeError.invalidInput("Invalid Blender SDNA string.")
                }
                out.append(text)
                cursor.offset = end + 1
            }
            align()
            return out
        }
        try tag("SDNANAME")
        let names = try strings()
        try tag("TYPE")
        let types = try strings()
        try tag("TLEN")
        let lengths = try types.map { _ in Int(try cursor.read(UInt16.self)) }
        align()
        try tag("STRC")
        var result = [Self]()
        for _ in 0..<(try count()) {
            let type = Int(try cursor.read(UInt16.self))
            try BlendLimits.check(type < types.count)
            var fields = [String:Field](), offset = 0
            for _ in 0..<Int(try cursor.read(UInt16.self)) {
                let t = Int(try cursor.read(UInt16.self)), n = Int(try cursor.read(UInt16.self))
                try BlendLimits.check(t < types.count && n < names.count)
                let parts = names[n].split(separator:"[",omittingEmptySubsequences:false)
                let pointer = parts[0].contains("*")
                let key = String(parts[0].drop(while: { $0 == "*" }))
                var size = pointer ? 8 : lengths[t]
                for part in parts.dropFirst() {
                    guard part.hasSuffix("]"), let extent = Int(part.dropLast()), (1...65535).contains(extent) else {
                        throw ExchangeError.invalidInput("Malformed Blender SDNA array.")
                    }
                    size *= extent
                    try BlendLimits.check(size <= 65535)
                }
                fields[key] = Field(type:types[t],offset:offset,size:size,pointer:pointer)
                offset += size
            }
            try BlendLimits.check(offset == lengths[type],"Blender SDNA size mismatch for \(types[type]).")
            result.append(.init(name:types[type],size:offset,fields:fields))
        }
        try BlendLimits.check(cursor.remaining == 0)
        return result
    }
}

struct BlendArchive {
    let data: Data
    let compression: String
    let digest: String
    let layoutDigest: String
    let blocks: [BlendBlock]
    let layouts: [BlendLayout]
    let addresses: [BlendAddress:Int]
    let typeIndex: [String:Int]

    static let header = "BLENDER17-01v0503"
    static let approvedLayout = "2efec01e546c78b40e05a8bf8ae36c68eadc48d24e1891936c0ad7edfb92235a"

    init(_ source: Data) throws {
        let (compression,data) = try BlendLimits.expand(source)
        guard data.starts(with: Self.header.utf8) else {
            if data.starts(with:"BLENDER".utf8) {
                throw ExchangeError.unsupportedFeature("Unsupported Blender version or architecture. Expected Blender 5.3, 64-bit little-endian block format 01.")
            }
            throw ExchangeError.invalidInput("Missing Blender project signature.")
        }
        self.data = data
        self.compression = compression
        self.digest = BlendLimits.hash(source)
        var items = [BlendBlock](), pointers = [BlendAddress:Int](), scope = 0
        var state = PolygonCursor(data:data,offset:Self.header.utf8.count)
        var schema: Data?
        while state.remaining >= 32 {
            let code = String(decoding:data[state.offset..<(state.offset+4)].prefix(while: { $0 != 0 }),as:UTF8.self)
            state.offset += 4
            let index = Int(try state.read(UInt32.self)), address = try state.read(UInt64.self)
            let length = try state.read(UInt64.self), count = try state.read(UInt64.self)
            try BlendLimits.check(items.count < BlendLimits.blocks && length <= state.remaining && count <= 50_000_000)
            if code == "DNA1" {
                try BlendLimits.check(schema == nil && length <= 4 << 20)
                schema = data.subdata(in:state.offset..<(state.offset+Int(length)))
            }
            if code != "DATA" { scope = items.count }
            if address != 0 && !["REND","GLOB","TEST","DNA1","ENDB"].contains(code) {
                let key = BlendAddress(scope:code == "DATA" ? scope : -1,address:address)
                try BlendLimits.check(pointers[key] == nil,"Ambiguous Blender block address.")
                pointers[key] = items.count
            }
            items.append(.init(scope:scope,code:code,schema:index,address:address,start:state.offset,length:Int(length),count:Int(count)))
            state.offset += Int(length)
            if code == "ENDB" { try BlendLimits.check(length == 0 && count == 0); break }
        }
        guard let schema, state.remaining == 0, items.last?.code == "ENDB" else {
            throw ExchangeError.invalidInput("Incomplete Blender schema or missing ENDB.")
        }
        layoutDigest = BlendLimits.hash(schema)
        // Only the qualified upstream bytes and the exact compact profiles.
        // Preserve the initial compact profile when adding optical fields.
        guard layoutDigest == Self.approvedLayout || schema == BlendSchema.profile.data ||
              schema == BlendSchema.firstProfile.data || schema == BlendSchema.animated.data ||
              schema == BlendSchema.stack.data || schema == BlendSchema.animatedStack.data ||
              schema == BlendSchema.textured.data || schema == BlendSchema.current.data || schema == BlendSchema.zoom.data ||
              schema == BlendSchema.lightKeys.data || schema == BlendSchema.editableMotion.data ||
              schema == BlendSchema.solidify.data else {
            throw ExchangeError.unsupportedFeature("Unqualified Blender 5.3 SDNA layout \(layoutDigest).")
        }
        self.layouts = try BlendLayout.read(schema)
        var index = [String:Int]()
        for (i,layout) in layouts.enumerated() {
            try BlendLimits.check(index[layout.name] == nil)
            index[layout.name] = i
        }
        for b in items {
            try BlendLimits.check(b.schema < layouts.count &&
                                  (b.schema == 0 || b.length == b.count * layouts[b.schema].size))
        }
        blocks = items
        typeIndex = index
        addresses = pointers
    }

    func target(_ address: UInt64, scope: Int) throws -> BlendBlock {
        guard let index = addresses[.init(scope:scope,address:address)] else { throw ExchangeError.invalidInput("Missing Blender block target.") }
        return blocks[index]
    }

    func record(_ block: BlendBlock, _ index: Int = 0) throws -> BlendRecord {
        let layout = layouts[block.schema]
        try BlendLimits.check(block.schema != 0 && index >= 0 && index < block.count)
        return BlendRecord(archive:self,layout:layout,scope:block.scope,offset:block.start + index*layout.size)
    }

    func value<T:FixedWidthInteger>(_ offset: Int, _ type: T.Type) throws -> T {
        try BlendLimits.check(offset >= 0 && offset <= data.count - MemoryLayout<T>.size)
        return data.withUnsafeBytes { T(littleEndian:$0.loadUnaligned(fromByteOffset:offset,as:T.self)) }
    }

    func float(_ offset: Int) throws -> Double {
        let n = Double(Float(bitPattern:try value(offset,UInt32.self)))
        try BlendLimits.check(n.isFinite, "Non-finite Blender value.")
        return n
    }

    func string(_ offset:Int, _ length:Int) throws -> String {
        try BlendLimits.check(offset >= 0 && length > 0 && offset <= data.count-length)
        let range = data[offset..<(offset+min(4096,length))].prefix { $0 != 0 }
        guard range.count < length, range.count < 4096, let value = String(data:range,encoding:.utf8) else {
            throw ExchangeError.invalidInput("Malformed Blender name.")
        }
        return value
    }
}

struct BlendRecord {
    let archive: BlendArchive, layout: BlendLayout, scope: Int, offset: Int

    func field(_ key:String, size:Int? = nil) throws -> Int {
        guard let f = layout.fields[key], size == nil || size == f.size else {
            throw ExchangeError.invalidInput("Expected Blender field \(layout.name).\(key).")
        }
        return offset+f.offset
    }

    func nested(_ key:String) throws -> Self {
        guard let f = layout.fields[key], !f.pointer, let type = archive.typeIndex[f.type],
              f.size == archive.layouts[type].size else { throw ExchangeError.invalidInput("Invalid embedded structure.") }
        return Self(archive:archive,layout:archive.layouts[type],scope:scope,offset:offset+f.offset)
    }

    func string(_ key:String) throws -> String {
        let start = try field(key)
        return try archive.string(start,layout.fields[key]!.size)
    }
    func pointer(_ key:String) throws -> UInt64 { try archive.value(field(key,size:8),UInt64.self) }
    func int(_ key:String) throws -> Int { Int(try archive.value(field(key,size:4),Int32.self)) }
    func short(_ key:String) throws -> Int { Int(try archive.value(field(key,size:2),Int16.self)) }
    func float(_ key:String) throws -> Double { try archive.float(field(key,size:4)) }
    func vector(_ key:String) throws -> SIMD3<Double> {
        let o = try field(key,size:12)
        return try SIMD3(archive.float(o),archive.float(o+4),archive.float(o+8))
    }
    func target(_ key:String) throws -> BlendBlock { try archive.target(pointer(key),scope:scope) }
}
