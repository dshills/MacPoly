import Foundation
import simd

/// Everything about the palette of a project in one request, for tools and scripts. Colors are written as #rrggbb.
public struct PaletteEdit: Decodable, Sendable {
    public struct Variant: Decodable, Sendable {
        public let look: String
        public let color: String?
        public let roughness, metallic: Double?
        enum CodingKeys: String, CodingKey, CaseIterable { case look, color, roughness, metallic }
        public init(from decoder: Decoder) throws {
            let c = try strict(decoder, CodingKeys.self)
            (look, color) = (try c.decode(String.self, forKey: .look), try c.decodeIfPresent(String.self, forKey: .color))
            (roughness, metallic) = (try c.decodeIfPresent(Double.self, forKey: .roughness), try c.decodeIfPresent(Double.self, forKey: .metallic))
        }
    }

    public struct Color: Decodable, Sendable {
        public let name: String
        public let rename, color: String?
        public let roughness, metallic: Double?
        public let looks: [Variant]?
        public let remove: Bool?
        enum CodingKeys: String, CodingKey, CaseIterable { case name, rename, color, roughness, metallic, looks, remove }
        public init(from decoder: Decoder) throws {
            let c = try strict(decoder, CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            (rename, color) = (try c.decodeIfPresent(String.self, forKey: .rename), try c.decodeIfPresent(String.self, forKey: .color))
            (roughness, metallic) = (try c.decodeIfPresent(Double.self, forKey: .roughness), try c.decodeIfPresent(Double.self, forKey: .metallic))
            (looks, remove) = (try c.decodeIfPresent([Variant].self, forKey: .looks), try c.decodeIfPresent(Bool.self, forKey: .remove))
        }
    }

    public struct Look: Decodable, Sendable {
        public let name: String
        public let like, rename: String?
        public let remove: Bool?
        enum CodingKeys: String, CodingKey, CaseIterable { case name, like, rename, remove }
        public init(from decoder: Decoder) throws {
            let c = try strict(decoder, CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            (like, rename) = (try c.decodeIfPresent(String.self, forKey: .like), try c.decodeIfPresent(String.self, forKey: .rename))
            remove = try c.decodeIfPresent(Bool.self, forKey: .remove)
        }
    }

    public struct Link: Decodable, Sendable {
        public let material: String
        public let color: String?
        enum CodingKeys: String, CodingKey, CaseIterable { case material, color }
        public init(from decoder: Decoder) throws {
            let c = try strict(decoder, CodingKeys.self)
            (material, color) = (try c.decode(String.self, forKey: .material), try c.decodeIfPresent(String.self, forKey: .color))
        }
    }

    public struct Fill: Decodable, Sendable {
        public let object, color: String
        public let faces: [UInt64]?
        enum CodingKeys: String, CodingKey, CaseIterable { case object, color, faces }
        public init(from decoder: Decoder) throws {
            let c = try strict(decoder, CodingKeys.self)
            (object, color) = (try c.decode(String.self, forKey: .object), try c.decode(String.self, forKey: .color))
            faces = try c.decodeIfPresent([UInt64].self, forKey: .faces)
        }
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// A misspelled setting is an answer, not a silence.
    private static func strict<K: CodingKey & CaseIterable>(_ decoder: Decoder, _ keys: K.Type) throws -> KeyedDecodingContainer<K> {
        let known = K.allCases.map(\.stringValue)
        if let stray = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue).sorted().first(where: { !known.contains($0) }) {
            throw PolyCoreError.invalidOperation("There is no setting '\(stray)' here. Use \(known.joined(separator: ", ")).")
        }
        return try decoder.container(keyedBy: keys)
    }

    public var collect = false
    public var colors: [Color] = []
    public var looks: [Look] = []
    public var look: String?
    public var links: [Link] = []
    public var fills: [Fill] = []
    public var remove = false

    enum CodingKeys: String, CodingKey, CaseIterable { case collect, colors, looks, look, links, fills, remove }

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try Self.strict(decoder, CodingKeys.self)
        collect = try c.decodeIfPresent(Bool.self, forKey: .collect) ?? false
        colors = try c.decodeIfPresent([Color].self, forKey: .colors) ?? []
        looks = try c.decodeIfPresent([Look].self, forKey: .looks) ?? []
        look = try c.decodeIfPresent(String.self, forKey: .look)
        links = try c.decodeIfPresent([Link].self, forKey: .links) ?? []
        fills = try c.decodeIfPresent([Fill].self, forKey: .fills) ?? []
        remove = try c.decodeIfPresent(Bool.self, forKey: .remove) ?? false
    }

    public var isEmpty: Bool { !collect && colors.isEmpty && looks.isEmpty && look == nil && links.isEmpty && fills.isEmpty && !remove }

    /// Linear color from "#rrggbb".
    public static func color(_ text: String) throws -> SIMD3<Double> {
        let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { throw PolyCoreError.invalidOperation("'\(text.prefix(24))' is not a color. Write colors as #6b4a2f.") }
        func linear(_ shift: UInt32) -> Double { let c = Double(value >> shift & 255) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return [linear(16), linear(8), linear(0)]
    }

    /// One undo step with everything that was asked for, or an error and no change at all.
    public func command(in scene: DocumentSnapshot) throws -> (command: DocumentCommand, notes: [String]) {
        var now = scene, notes = [String]()
        func refuse(_ text: String) -> PolyCoreError { .invalidOperation(text) }
        if remove {
            guard !collect, colors.isEmpty, looks.isEmpty, look == nil, links.isEmpty, fills.isEmpty else { throw refuse("Removing the palette goes on its own.") }
            guard scene.palette != nil else { throw refuse("This project has no palette.") }
            return (try scene.paletteCommand(nil, label: "Remove Palette"), ["Everything keeps the colors it has. Nothing follows a palette any more."])
        }
        if collect {
            let made = try scene.collectedPalette()
            now = made.after
            if !made.left.isEmpty { notes.append("The palette is full. These materials stay on their own: \(made.left.joined(separator: ", ")).") }
        }
        var palette = now.palette ?? ProjectPalette()
        func find(look name: String) throws -> UUID {
            guard let look = palette.look(named: name) else { throw refuse("There is no look '\(name.prefix(60))'. The looks are \(palette.looks.map(\.name).joined(separator: ", ")).") }
            return look.id
        }
        func find(color name: String) throws -> Int {
            guard let swatch = palette.swatch(named: name) else {
                throw refuse("The palette has no color '\(name.prefix(60))'. " + (palette.colors.isEmpty ? "It is still empty." : "It has \(palette.colors.map(\.name).joined(separator: ", "))."))
            }
            return swatch.slot
        }
        for item in looks {
            if item.remove == true { try palette.removeLook(find(look: item.name)); continue }
            let id: UUID
            if let known = palette.look(named: item.name) {
                guard item.rename != nil else { throw refuse("There is already a look '\(known.name)'. Give rename or remove to change it.") }
                id = known.id
            } else if now.palette == nil, palette.looks.count == 1, palette.colors.isEmpty, item.like == nil, palette.activeLook.name == "Main" {
                // A new palette starts with the first look that is asked for.
                id = palette.activeLookID
                palette.renameLook(id, to: item.name)
            } else { id = try palette.addLook(item.name, like: item.like.map(find(look:))) }
            if let name = item.rename { palette.renameLook(id, to: name) }
        }
        if let look { palette.choose(look: try find(look: look)) }
        let before = Set(palette.colors.map(\.slot))
        for item in colors {
            if item.remove == true { palette.remove(slot: try find(color: item.name)); continue }
            func changed(_ paint: ProjectPalette.Paint, _ color: String?, _ roughness: Double?, _ metallic: Double?) throws -> ProjectPalette.Paint {
                ProjectPalette.Paint(color: try color.map(Self.color) ?? paint.color, roughness: roughness ?? paint.roughness, metallic: metallic ?? paint.metallic)
            }
            let slot: Int
            if let known = palette.swatch(named: item.name) {
                slot = known.slot
                if let paint = palette.paint(slot: slot) { palette.set(slot: slot, try changed(paint, item.color, item.roughness, item.metallic)) }
            } else {
                guard item.color != nil || item.looks?.contains(where: { $0.color != nil }) == true else { throw refuse("Give the new color '\(item.name.prefix(60))' a color such as #6b4a2f.") }
                let first = try item.color ?? item.looks!.first { $0.color != nil }!.color!
                slot = try palette.add(item.name, changed(.init(color: .one), first, item.roughness, item.metallic), avoiding: before)
            }
            for variant in item.looks ?? [] {
                let id = try find(look: variant.look)
                if let paint = palette.paint(slot: slot, look: id) { palette.set(slot: slot, try changed(paint, variant.color, variant.roughness, variant.metallic), look: id) }
            }
            if let name = item.rename { palette.rename(slot: slot, to: name) }
        }
        for item in links {
            let found = now.materials.values.filter { $0.id.uuidString.caseInsensitiveCompare(item.material) == .orderedSame || $0.name == item.material }
            guard found.count == 1, let material = found.first else {
                throw refuse(found.isEmpty ? "There is no material '\(item.material.prefix(60))'." : "\(found.count) materials are named '\(item.material.prefix(60))'. Give the ID.")
            }
            palette.link(material.id, to: try item.color.map(find(color:)))
        }
        now = try now.applying(palette)
        for item in fills {
            let found = now.objects.values.filter { $0.id.uuidString.caseInsensitiveCompare(item.object) == .orderedSame || $0.name == item.object }
            guard found.count == 1, let object = found.first else {
                throw refuse(found.isEmpty ? "There is no object '\(item.object.prefix(60))'." : "\(found.count) objects are named '\(item.object.prefix(60))'. Give the ID.")
            }
            let slot = try find(color: item.color)
            // The same way as the brush, so that no material tints the color.
            let fill = try ColorPainting.fill([object.id], color: palette.paint(slot: slot)?.color ?? .one, faces: item.faces.map(Set.init), paletteSlot: slot, in: now)
            let revision = now.revision
            now = try DocumentReducer.apply(command: fill, to: now, selection: .init()).get().snapshot
            now.revision = revision
        }
        guard now != scene else { throw refuse("The palette is already like this.") }
        let label = scene.palette == nil ? "Make Palette" : look != nil && colors.isEmpty && links.isEmpty && fills.isEmpty ? "Use \(palette.activeLook.name) Look" : "Edit Palette"
        return (.applyLibrary(LibraryTransition(before: scene, after: now, label: label)), notes)
    }
}

public extension DocumentSnapshot {
    /// The palette in plain values, for tools and scripts.
    func paletteReport() -> [String: Any] {
        guard let palette else { return ["hasPalette": false, "colors": [Any](), "looks": [Any]()] }
        func values(_ paint: ProjectPalette.Paint) -> [String: Any] {
            ["color": PaletteSheet.Swatch(color: paint.color, roughness: 0, metallic: 0).hex, "roughness": (paint.roughness * 1000).rounded() / 1000, "metallic": (paint.metallic * 1000).rounded() / 1000]
        }
        return [
            "hasPalette": true, "look": palette.activeLook.name, "looks": palette.looks.map(\.name),
            "colors": palette.colors.map { swatch -> [String: Any] in
                var item = palette.paint(slot: swatch.slot).map(values) ?? [:]
                item["name"] = swatch.name
                item["looks"] = palette.looks.compactMap { look in palette.paint(slot: swatch.slot, look: look.id).map { values($0).merging(["look": look.name]) { a, _ in a } } }
                item["materials"] = palette.links.filter { $0.slot == swatch.slot }.compactMap { materials[$0.material]?.name }.sorted()
                return item
            },
            "paintedObjects": objectOrder.compactMap { objects[$0] }.filter { $0.kind.meshData.flatMap { meshes[$0.meshID] }?.followsPalette == true }.map(\.name)
        ]
    }

    /// The linear color that a palette color has in the look the project shows. Geometry nodes and other makers of color ask here by name.
    func paletteColor(named name: String) -> SIMD3<Double>? { palette.flatMap { palette in palette.swatch(named: name).flatMap { palette.paint(slot: $0.slot)?.color } } }
}
