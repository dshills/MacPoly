import CryptoKit
import Foundation

/// Writes the binary structure of an Alembic file. Samples go to disk as they come. Only their places stay in memory.
final class AlembicWriter {
    final class Property {
        fileprivate enum Kind: Int { case compound = 0, scalar = 1, array = 2 }
        fileprivate let name: String, metadata: String, kind: Kind, type: Int, extent: Int, sampling: Int
        /// Place and check sum of every sample. Equal neighbours share one place.
        fileprivate var samples = [(place: UInt64, sum: Data)]()
        fileprivate var children = [Property]()

        fileprivate init(_ name: String, _ metadata: String, _ kind: Kind, type: Int = 0, extent: Int = 0, sampling: Int = 0) {
            (self.name, self.metadata, self.kind, self.type, self.extent, self.sampling) = (name, metadata, kind, type, extent, sampling)
        }

        func compound(_ name: String, _ metadata: String = "") -> Property { add(Property(name, metadata, .compound)) }
        func scalar(_ name: String, _ type: NumberType, extent: Int = 1, metadata: String = "", animated: Bool = true) -> Property {
            add(Property(name, metadata, .scalar, type: type.rawValue, extent: extent, sampling: animated ? 1 : 0))
        }
        func array(_ name: String, _ type: NumberType, extent: Int = 1, metadata: String = "", animated: Bool = true) -> Property {
            add(Property(name, metadata, .array, type: type.rawValue, extent: extent, sampling: animated ? 1 : 0))
        }
        private func add(_ property: Property) -> Property { children.append(property); return property }
    }

    enum NumberType: Int { case bool = 0, uint8 = 1, int8 = 2, uint32 = 5, int32 = 6, float = 10, double = 11 }

    final class Object {
        fileprivate let name: String, metadata: String
        fileprivate var children = [Object]()
        let properties = Property("", "", .compound)
        fileprivate init(_ name: String, _ metadata: String) { (self.name, self.metadata) = (name, metadata) }

        /// `schema` is such as `AbcGeom_Xform_v3`, and `title` the property that carries it.
        func child(_ name: String, schema: String, title: String, base: String? = nil) -> (object: Object, content: Property) {
            let own = "schema=\(schema)"
            let object = Object(name, own + (base.map { ";schemaBaseType=\($0)" } ?? "") + ";schemaObjTitle=\(schema):\(title)")
            children.append(object)
            return (object, object.properties.compound(title, own + (base.map { ";schemaBaseType=\($0)" } ?? "")))
        }
    }

    let top = Object("ABC", "")
    private let file: FileHandle
    private var position: UInt64 = 0
    private var pending = Data()
    private var tables = [String](), tableIndex = ["": 0]
    private static let dataBit: UInt64 = 1 << 63

    /// `file` must be empty and open for writing.
    init(_ file: FileHandle) throws {
        self.file = file
        // The byte after the name says that the file is not finished yet.
        try put(Data("Ogawa".utf8) + Data([0, 0, 1]) + Data(count: 8))
    }

    private func put(_ data: Data) throws {
        pending.append(data)
        position += UInt64(data.count)
        if pending.count > 4 << 20 { try file.write(contentsOf: pending); pending.removeAll(keepingCapacity: true) }
    }

    private static func little<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    // MARK: - Samples

    /// Adds the next sample. One that equals the sample before takes no space.
    func add(_ data: Data, to property: Property) throws {
        let sum = Data(SHA256.hash(data: data).prefix(16))
        if let last = property.samples.last, last.sum == sum { return property.samples.append(last) }
        let place = position
        try put(Self.little(UInt64(data.count + 16)) + sum)
        try put(data)
        property.samples.append((place, sum))
    }

    func add(_ values: [Double], to property: Property) throws {
        switch NumberType(rawValue: property.type) {
        case .double: try add(values.withUnsafeBytes { Data($0) }, to: property)
        case .float: try add(values.map(Float.init).withUnsafeBytes { Data($0) }, to: property)
        case .int32: try add(values.map(Int32.init).withUnsafeBytes { Data($0) }, to: property)
        case .uint32: try add(values.map(UInt32.init).withUnsafeBytes { Data($0) }, to: property)
        case .bool, .uint8: try add(Data(values.map(UInt8.init)), to: property)
        default: try add(Data(values.map { UInt8(bitPattern: Int8($0)) }), to: property)
        }
    }

    // MARK: - Structure

    private func data(_ data: Data) throws -> UInt64 {
        if data.isEmpty { return Self.dataBit }
        let place = position
        try put(Self.little(UInt64(data.count)) + data)
        return place | Self.dataBit
    }

    private func group(_ children: [UInt64]) throws -> UInt64 {
        if children.isEmpty { return 0 }
        let place = position
        try put(Self.little(UInt64(children.count)) + children.reduce(into: Data()) { $0.append(Self.little($1)) })
        return place
    }

    /// Common descriptions are written once.
    private func table(_ metadata: String) -> Int {
        if let known = tableIndex[metadata] { return known }
        guard tables.count < 253, metadata.utf8.count < 256 else { return 255 }
        tables.append(metadata)
        tableIndex[metadata] = tables.count
        return tables.count
    }

    private func write(_ property: Property) throws -> (place: UInt64, sum: Data) {
        var hash = SHA256()
        if property.kind == .compound {
            var children = [UInt64](), header = Data()
            for child in property.children {
                let written = try write(child)
                children.append(written.place)
                hash.update(data: written.sum)
                header.append(self.header(child))
            }
            if !children.isEmpty { children.append(try data(header)) }
            return (try group(children), Data(hash.finalize()))
        }
        let (first, last) = Self.changes(property)
        var children = [UInt64]()
        for index in last == 0 ? [0] : [0] + Array(first...last) where property.samples.indices.contains(index) {
            children.append(property.samples[index].place | Self.dataBit)
            hash.update(data: property.samples[index].sum)
            // The second place holds the shape of a list. An empty one means a plain list.
            if property.kind == .array { children.append(Self.dataBit) }
        }
        return (try group(children), Data(hash.finalize()))
    }

    private static func changes(_ property: Property) -> (first: Int, last: Int) {
        let all = property.samples
        guard let first = all.indices.dropFirst().first(where: { all[$0].sum != all[$0 - 1].sum }),
              let last = all.indices.dropFirst().last(where: { all[$0].sum != all[$0 - 1].sum }) else { return (0, 0) }
        return (first, last)
    }

    private func header(_ property: Property) -> Data {
        // Every number is written with four bytes.
        var info = property.kind.rawValue | 2 << 2, body = Data()
        func add(_ value: Int) { body.append(Self.little(UInt32(value))) }
        let code = table(property.metadata)
        info |= code << 20
        if property.kind != .compound {
            let (first, last) = Self.changes(property)
            info |= property.type << 4 | property.extent << 12 | 0x400
            add(property.samples.count)
            if last == 0 { info |= 0x800 } else { info |= 0x200; add(first); add(last) }
            if property.sampling != 0 { info |= 0x100; add(property.sampling) }
        }
        add(property.name.utf8.count)
        body.append(Data(property.name.utf8))
        if code == 255 { add(property.metadata.utf8.count); body.append(Data(property.metadata.utf8)) }
        return Self.little(UInt32(info)) + body
    }

    private func write(_ object: Object) throws -> (place: UInt64, sum: Data) {
        let own = try write(object.properties)
        var children = [own.place], header = Data(), hash = SHA256()
        for child in object.children {
            let written = try write(child)
            children.append(written.place)
            hash.update(data: written.sum)
            let code = table(child.metadata)
            header.append(Self.little(UInt32(child.name.utf8.count)) + Data(child.name.utf8) + Data([UInt8(code)]))
            if code == 255 { header.append(Self.little(UInt32(child.metadata.utf8.count)) + Data(child.metadata.utf8)) }
        }
        let below = Data(hash.finalize())
        header.append(own.sum.prefix(16) + below.prefix(16))
        children.append(try data(header))
        return (try group(children), Data(SHA256.hash(data: own.sum + below)))
    }

    /// Writes the structure and marks the file as finished. `rate` is in frames per second, `start` in seconds.
    func finish(rate: Double, start: Double, samples: Int) throws {
        let version = try data(Self.little(Int32(0))), library = try data(Self.little(Int32(10803)))
        let object = try write(top).place
        let named = try data(Data("FramesPerTimeUnit=\(rate);_ai_Application=MacPoly".utf8))
        func sampling(_ count: Int, _ cycle: Double, _ first: Double) -> Data { Self.little(UInt32(count)) + Self.little(cycle.bitPattern) + Self.little(UInt32(1)) + Self.little(first.bitPattern) }
        let times = try data(sampling(1, 1, 0) + sampling(samples, 1 / rate, start))
        let shared = try data(tables.reduce(into: Data()) { $0.append(UInt8($1.utf8.count)); $0.append(Data($1.utf8)) })
        let root = try group([version, library, object, named, times, shared])
        try file.write(contentsOf: pending)
        pending.removeAll()
        try file.seek(toOffset: 8)
        try file.write(contentsOf: Self.little(root))
        try file.seek(toOffset: 5)
        try file.write(contentsOf: Data([0xff]))
        try file.synchronize()
    }
}
