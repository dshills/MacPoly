import Foundation
import PolyCore

extension DocumentSnapshot {
    /// Whether the project needs a version of MacPoly that knows the shape key tools. Plain keys do not.
    func validateShapeKeyTools() throws -> Bool {
        var needed = false
        for object in objects.values {
            guard let data = object.kind.meshData, !data.shapeKeys.isEmpty || !data.faceControls.isEmpty else { continue }
            if !data.shapeKeys.isEmpty, sculpts[data.meshID] != nil { needed = true }
            guard data.shapeKeys.contains(where: \.usesShapeTools) || !data.faceControls.isEmpty else { continue }
            do {
                try data.shapeKeys.validateShapeKeys()
                try data.validateFaceControls()
                try data.validateShapeAreas()
            } catch {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Object '\(object.name)': \(error.localizedDescription)")
            }
            needed = true
        }
        let isOutside = { (frame: Keyframe) in if case .scalar(let v) = frame.value { return !(0...1).contains(v) }; return false }
        let curves = propertyAnimation?.curves ?? []
        if curves.contains(where: { $0.target.channel == .shapeWeight && $0.keys.contains(where: isOutside) }) { return true }
        return needed || clips.values.contains { clip in
            clip.tracks.contains { track in
                guard case .shapeKeyWeight = track.target else { return false }
                return track.keyframes.contains(where: isOutside)
            }
        }
    }
}

extension DocumentSnapshot {
    /// Whether the project needs a version of MacPoly that blinks faces by itself.
    func validateBlinking() throws -> Bool {
        for object in objects.values where object.kind.meshData?.blinking != nil {
            do { try object.kind.meshData?.validateBlinking() } catch {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Object '\(object.name)': \(error.localizedDescription)")
            }
        }
        return hasBlinking
    }
}

extension Blinking {
    var packed: CanonicalJSONValue { .object(["keys": .array(keys.map { .string($0.uuidString) })]) }

    static func unpack(_ value: CanonicalJSONValue?, member: String) throws -> Blinking? {
        guard let value, !value.isNull else { return nil }
        guard let list = value.objectValue?["keys"]?.arrayValue else { throw StorageError.schemaValidationFailed(member: member, detail: "Invalid automatic blinking.") }
        return Blinking(keys: try list.map {
            guard let id = $0.stringValue.flatMap(ShapeKeyID.init(uuidString:)) else { throw StorageError.schemaValidationFailed(member: member, detail: "Invalid automatic blinking.") }
            return id
        })
    }
}

extension ShapeKey {
    /// Settings at their default are left out, so projects without them keep their bytes.
    func packTools(into result: inout [String: CanonicalJSONValue]) {
        if range.lowerBound != 0 { result["minimum"] = .double(range.lowerBound) }
        if range.upperBound != 1 { result["maximum"] = .double(range.upperBound) }
        if isMuted { result["muted"] = .bool(true) }
        if isSolo { result["solo"] = .bool(true) }
        if let basis { result["basis"] = .string(basis.uuidString) }
        if let area { result["area"] = .object(["group": .string(area.group.uuidString), "inverted": .bool(area.inverted)]) }
    }

    static func unpackTools(_ object: [String: CanonicalJSONValue], member: String) throws
        -> (range: ClosedRange<Double>, muted: Bool, solo: Bool, basis: ShapeKeyID?, area: ShapeKeyArea?) {
        func fail(_ field: String) -> StorageError { .schemaValidationFailed(member: member, detail: "ShapeKey has invalid '\(field)'.") }
        func number(_ field: String, _ fallback: Double) throws -> Double {
            guard let value = object[field] else { return fallback }
            guard let number = value.doubleValue, limits.contains(number) else { throw fail(field) }
            return number
        }
        func flag(_ field: String) throws -> Bool {
            guard let value = object[field] else { return false }
            guard let flag = value.boolValue else { throw fail(field) }
            return flag
        }
        let low = try number("minimum", 0), high = try number("maximum", 1)
        guard low < high else { throw fail("minimum") }
        var basis: ShapeKeyID?
        if let value = object["basis"] {
            guard let id = value.stringValue.flatMap(ShapeKeyID.init(uuidString:)) else { throw fail("basis") }
            basis = id
        }
        var area: ShapeKeyArea?
        if let value = object["area"] {
            guard let fields = value.objectValue, let group = fields["group"]?.stringValue.flatMap(VertexGroupID.init(uuidString:)),
                  let inverted = fields["inverted"]?.boolValue else { throw fail("area") }
            area = ShapeKeyArea(group, inverted: inverted)
        }
        return (low...high, try flag("muted"), try flag("solo"), basis, area)
    }
}

extension FaceControl {
    var packed: CanonicalJSONValue {
        .object([
            "id": .string(id.uuidString), "name": .string(name), "position": .vec3(position),
            "value": .array([.double(value.x), .double(value.y)]),
            "links": .array(links.map {
                .object(["shapeKeyID": .string($0.shapeKeyID.uuidString), "direction": .string($0.direction.rawValue), "amount": .double($0.amount)])
            }),
        ])
    }

    static func unpack(_ value: CanonicalJSONValue?, member: String) throws -> [FaceControl] {
        guard let value, !value.isNull else { return [] }
        let invalid = StorageError.schemaValidationFailed(member: member, detail: "Invalid face slider.")
        guard let list = value.arrayValue else { throw invalid }
        return try list.map { item in
            guard let o = item.objectValue, let id = o["id"]?.stringValue.flatMap(UUID.init(uuidString:)), let name = o["name"]?.stringValue,
                  let position = try o["position"]?.asVec3(member: member, path: "faceControls.position"),
                  let knob = o["value"]?.arrayValue, knob.count == 2, let x = knob[0].doubleValue, let y = knob[1].doubleValue,
                  let links = o["links"]?.arrayValue else { throw invalid }
            return FaceControl(id: id, name: name, position: position, links: try links.map {
                guard let l = $0.objectValue, let key = l["shapeKeyID"]?.stringValue.flatMap(ShapeKeyID.init(uuidString:)),
                      let direction = l["direction"]?.stringValue.flatMap(Direction.init(rawValue:)), let amount = l["amount"]?.doubleValue else { throw invalid }
                return Link(key, direction, amount: amount)
            }, value: [x, y])
        }
    }
}

/// Dense facial shapes frequently reuse the same few thousand displacements.
/// Index their exact IEEE bits. The record count follows from the input bytes,
/// so a hostile count cannot request an unbounded decompression or allocation.
enum IndexedShapeDeltas {
    typealias Values = [UInt64: SIMD3<Double>]
    private static let minimum = 16_384
    // A tagged record stores the same persistent ID in four bytes when it
    // fits. Do not remap IDs to positions or change any palette entries.
    static let shortPrefix = "u32:"

    static func canShorten(_ values: Values) -> Bool {
        eligible(values) && values.keys.allSatisfy { $0 <= UInt64(UInt32.max) }
    }

    static func hasBoundCandidate(in snapshot: DocumentSnapshot) -> Bool {
        snapshot.objects.values.contains { object in
            guard let mesh = object.kind.meshData, mesh.skinBinding != nil else { return false }
            return mesh.shapeKeys.contains { canShorten($0.vertexDeltas) }
        }
    }

    static func hasStandaloneCandidate(in snapshot: DocumentSnapshot) -> Bool {
        snapshot.objects.values.contains { object in
            guard let mesh = object.kind.meshData, mesh.skinBinding == nil else { return false }
            return mesh.shapeKeys.contains { eligible($0.vertexDeltas) }
        }
    }

    static func eligible(_ values: Values) -> Bool {
        guard values.count >= minimum else { return false }
        let limit = min(65_536, values.count / 2)
        var bits = Set<UInt64>()
        for delta in values.values {
            for i in 0..<3 {
                guard delta[i].isFinite else { return false }
                bits.insert(delta[i].bitPattern)
            }
            if bits.count > limit { return false }
        }
        return true
    }

    static func pack(_ values: Values, shortenIDs: Bool = false) -> String? {
        guard eligible(values) else { return nil }
        var palette = [UInt64: UInt16]()
        var header = Data(repeating: 0, count: 4)
        let short = shortenIDs && values.keys.allSatisfy { $0 <= UInt64(UInt32.max) }
        var records = Data(capacity: (short ? 10 : 14) * values.count)
        for vertex in values.keys.sorted() {
            let delta = values[vertex]!
            if short {
                withUnsafeBytes(of: UInt32(vertex).littleEndian) { records.append(contentsOf: $0) }
            } else {
                withUnsafeBytes(of: vertex.littleEndian) { records.append(contentsOf: $0) }
            }
            for i in 0..<3 {
                let bits = delta[i].bitPattern
                let index: UInt16
                if let saved = palette[bits] {
                    index = saved
                } else {
                    guard let next = UInt16(exactly: palette.count) else { return nil }
                    index = next
                    palette[bits] = next
                    withUnsafeBytes(of: bits.littleEndian) { header.append(contentsOf: $0) }
                }
                withUnsafeBytes(of: index.littleEndian) { records.append(contentsOf: $0) }
            }
        }
        withUnsafeBytes(of: UInt32(palette.count).littleEndian) { header.replaceSubrange(0..<4, with: $0) }
        header.append(records)
        return (short ? shortPrefix : "") + header.base64EncodedString()
    }

    static func unpack(_ value: String, member: String) throws -> Values {
        let invalid = StorageError.schemaValidationFailed(member: member, detail: "Invalid indexed shape deltas.")
        let short = value.hasPrefix(shortPrefix)
        let payload = short ? String(value.dropFirst(shortPrefix.count)) : value
        let width = short ? 4 : 8
        let stride = width + 6
        guard let data = Data(base64Encoded: payload), data.count >= 4,
              data.base64EncodedString() == payload else { throw invalid }
        return try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            let size = Int(UInt32(littleEndian: bytes.loadUnaligned(as: UInt32.self)))
            guard (1...65_536).contains(size) else { throw invalid }
            let start = 4 + size * 8, length = bytes.count - start
            guard length >= minimum * stride, length.isMultiple(of: stride),
                  size <= length / stride / 2 else { throw invalid }
            var palette = [Double](), seen = Set<UInt64>()
            for i in 0..<size {
                let bits = UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: 4 + i * 8, as: UInt64.self))
                let number = Double(bitPattern: bits)
                guard number.isFinite, seen.insert(bits).inserted else { throw invalid }
                palette.append(number)
            }
            var result = Values(), previous: UInt64?, used = 0
            result.reserveCapacity(length / stride)
            for i in Swift.stride(from: start, to: bytes.count, by: stride) {
                let id = short
                    ? UInt64(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self)))
                    : UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt64.self))
                if let previous, id <= previous { throw invalid }
                previous = id
                var delta = SIMD3<Double>.zero
                for j in 0..<3 {
                    let index = Int(UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: i + width + 2*j, as: UInt16.self)))
                    guard index < size, index <= used else { throw invalid }
                    if index == used { used += 1 }
                    delta[j] = palette[index]
                }
                result[id] = delta
            }
            guard used == size else { throw invalid }
            return result
        }
    }
}
