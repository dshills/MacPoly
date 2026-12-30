import Foundation
import PolyCore
import PolyEvaluation

/// Standard Cryptomatte object and material labels. Placements share their
/// host's matte label, while ObjectID.ID preserves the raw per-placement ID.
public struct FilmMatteManifest: Sendable {
    private let objects, materials: [UInt32: String]
    private let groups: [(ClosedRange<UInt32>, String)]
    private let identifiers: [String: UInt32]
    private let objectJSON, materialJSON: String

    public init(packet: RenderPacket) {
        var hosts = [UInt32: String]()
        for host in packet.instances { hosts[host.pickID] = host.name }
        let ranges: [(ClosedRange<UInt32>, String)] = packet.instanceBatches.compactMap { batch in
            guard let first = batch.placements.first, let last = batch.placements.last, first.pickID <= last.pickID else { return nil }
            return (first.pickID...last.pickID, batch.prototype.name)
        }
        let slots = Dictionary(uniqueKeysWithValues: packet.materials.keys.sorted().enumerated().map {
            (UInt32($0.offset + 1), packet.materials[$0.element]!.name)
        })
        self.init(objects: hosts, materials: slots, groups: ranges)
    }

    public init(objects: [UInt32: String], materials: [UInt32: String], groups: [(ClosedRange<UInt32>, String)] = []) {
        self.objects = objects
        self.materials = materials
        self.groups = groups
        let names = Set(objects.values).union(groups.map { $0.1 })
        let slots = Set(materials.values)
        let table = Dictionary(uniqueKeysWithValues: names.union(slots).map { ($0, Self.identifier($0)) })
        identifiers = table
        func manifest(_ values: Set<String>) -> String {
            let dictionary = Dictionary(uniqueKeysWithValues: values.map { ($0, String(format: "%08x", table[$0]!)) })
            let data = try? JSONSerialization.data(withJSONObject: dictionary, options: [.sortedKeys, .withoutEscapingSlashes])
            return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
        objectJSON = manifest(names)
        materialJSON = manifest(slots)
    }

    /// MurmurHash3 x86 32-bit, seed zero, as specified for Cryptomatte.
    static func identifier(_ label: String) -> UInt32 {
        func mix(_ k: UInt32) -> UInt32 {
            let x = k &* 0xcc9e2d51
            return ((x << 15) | (x >> 17)) &* 0x1b873593
        }
        var h: UInt32 = 0, tail: UInt32 = 0, shift = 0
        for byte in label.utf8 {
            tail |= UInt32(byte) << shift
            shift += 8
            if shift == 32 {
                h ^= mix(tail)
                h = ((h << 13) | (h >> 19)) &* 5 &+ 0xe6546b64
                shift = 0
                tail = 0
            }
        }
        if shift != 0 { h ^= mix(tail) }
        h ^= UInt32(label.utf8.count)
        h = (h ^ (h >> 16)) &* 0x85ebca6b
        h = (h ^ (h >> 13)) &* 0xc2b2ae35
        return h ^ (h >> 16)
    }

    fileprivate func add(_ ids: [UInt32], objects isObject: Bool, layer: String, to film: inout FilmTile) {
        let name = layer + (isObject ? ".CryptoObject" : ".CryptoMaterial")
        let key = "cryptomatte/" + String(String(format: "%08x", Self.identifier(name)).prefix(7)) + "/"
        film.metadata[key + "name"] = name
        film.metadata[key + "hash"] = "MurmurHash3_32"
        film.metadata[key + "conversion"] = "uint32_to_float32"
        film.metadata[key + "manifest"] = isObject ? objectJSON : materialJSON
        var sampled = [UInt32: Float]()
        let values: [Float] = ids.map { id in
            if id == 0 { return 0 }
            if let value = sampled[id] { return value }
            let label = isObject ? objects[id] ?? groups.first { $0.0.contains(id) }?.1 : materials[id]
            guard let label, var bits = identifiers[label] else { return 0 }
            let exponent = (bits >> 23) & 255
            if exponent == 0 || exponent == 255 { bits ^= 1 << 23 }
            let value = Float(bitPattern: bits)
            sampled[id] = value
            return value
        }
        let empty = FilmPlane.float(Array(repeating: Float.zero, count: ids.count))
        film.channels[name + "00.R"] = .float(values)
        film.channels[name + "00.G"] = .float(values.map { $0 == 0 ? 0 : 1 })
        film.channels[name + "00.B"] = empty
        film.channels[name + "00.A"] = empty
    }
}

public extension PathTraceTile {
    func displayRGBA8(using configuration: FilmColorConfiguration?) -> [UInt8] {
        configuration?.displayRGBA8(filteredDisplay ?? beauty, premultiplied: true,
            dither: FineDither(width: width, left: filmOrigin.x, top: filmOrigin.y)) ?? rgba8
    }

    func film(layer: String = "ViewLayer", mattes: FilmMatteManifest? = nil) -> FilmTile {
        var film = FilmTile(width: width, height: height)
        film.setRGBA(layer + ".Combined", beauty)
        film.setRGB(layer + ".Albedo", albedo)
        film.setXYZ(layer + ".Normal", normal)
        film.channels[layer + ".Depth.Z"] = .float(depth)
        // Exponential extinction in scene units. Preserve any renderer-supplied pass.
        if passes["Mist"] == nil {
            film.channels[layer + ".Mist.Z"] = .float(depth.map { 1 - expf(-max(0, $0) / 25) })
            film.metadata["macpoly/mistDistance"] = "25"
        }
        for (key, values) in passes {
            let name = layer + "." + key
            if let output = shaderAOVs.first(where: { $0.name == key }) {
                switch output.kind {
                case .color: film.setRGBA(name, values)
                case .value: film.channels[name + ".X"] = .float(values.map(\.x))
                }
                continue
            }
            switch key {
            case "ObjectID", "MaterialID":
                let codes = values.map { $0.x.bitPattern }
                film.channels[name + ".ID"] = .uint(codes)
                mattes?.add(codes, objects: key == "ObjectID", layer: layer, to: &film)
            case "Position": film.setXYZ(name, values)
            case "Vector": film.setXYZW(name, values)
            case "Mist": film.channels[name + ".Z"] = .float(values.map(\.x))
            default: film.setRGB(name, values)
            }
        }
        return film
    }
}
