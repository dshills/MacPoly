import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import simd

/// One material for a whole set of game assets. Every plain color becomes a swatch in a small picture.
extension MCPToolRegistry {
    static let assetPaletteSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "game_asset_palette",
            description: "Give a set of objects one shared material with a color palette, which game engines draw fastest. Changing a swatch then recolors every asset that uses it. "
                + "Each plain material becomes a swatch with its color, roughness and metal. Run it again with new objects to add swatches: old ones never move. "
                + "Replaces the UVs of those faces. Materials with textures, patterns, glow or transparency stay as they are, and the reply names them. The original materials stay in the project. One undo step.",
            inputSchema: S.object(properties: [
                "objects": S.array(items: S.string("Object name or UUID."), description: "Mesh objects to move to the palette. Leave out to only change colors."),
                "palette": S.string("Name of the shared material. Default Palette. Use the same name to add to it."),
                "colors": S.array(items: S.object(properties: [
                    "swatch": S.integer("Number of the swatch, from the reply."), "color": S.string("New color such as #6b4a2f."),
                    "roughness": S.number("0 to 1."), "metallic": S.number("0 to 1.")
                ], required: ["swatch"]), description: "Swatches to change.")
            ]))]
    }()

    private struct Swatch: Hashable {
        var red, green, blue, roughness, metallic: UInt8
        var hex: String { String(format: "#%02x%02x%02x", red, green, blue) }
        init(red: UInt8, green: UInt8, blue: UInt8, roughness: UInt8, metallic: UInt8) {
            (self.red, self.green, self.blue, self.roughness, self.metallic) = (red, green, blue, roughness, metallic)
        }
        init(_ material: MaterialResource) {
            let color = material.baseColorFactor
            func byte(_ value: Double) -> UInt8 { UInt8((min(1, max(0, value)) * 255).rounded()) }
            func encoded(_ value: Double) -> UInt8 { byte(value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055) }
            self.init(red: encoded(color.x), green: encoded(color.y), blue: encoded(color.z), roughness: byte(material.roughnessFactor), metallic: byte(material.metallicFactor))
        }
        static func byte(_ share: Double) -> UInt8 { UInt8((share * 255).rounded()) }
    }

    /// 16 by 16 swatches of 16 pixels. The place of a swatch never depends on how many there are.
    private static let paletteSide = 16, paletteCell = 16

    private static func paletteUV(_ index: Int) -> SIMD2<Float> {
        SIMD2((Float(index % paletteSide) + 0.5) / Float(paletteSide), (Float(index / paletteSide) + 0.5) / Float(paletteSide))
    }

    /// Unused places are transparent, so the picture itself tells how many swatches there are.
    private static func paletteImages(_ swatches: [Swatch]) -> (colors: Data, surface: Data)? {
        let side = paletteSide * paletteCell
        func picture(_ color: (Swatch) -> [UInt8]) -> Data? {
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            for (index, swatch) in swatches.enumerated() {
                let bytes = color(swatch), left = index % paletteSide * paletteCell, top = index / paletteSide * paletteCell
                for y in top..<top + paletteCell { for x in left..<left + paletteCell { for k in 0..<4 { pixels[(y * side + x) * 4 + k] = bytes[k] } } }
            }
            return png(pixels, width: side, height: side)
        }
        // glTF reads roughness from green and metal from blue.
        guard let colors = picture({ [$0.red, $0.green, $0.blue, 255] }), let surface = picture({ [255, $0.roughness, $0.metallic, 255] }) else { return nil }
        return (colors, surface)
    }

    private static func readPalette(_ material: MaterialResource, in scene: DocumentSnapshot) -> [Swatch]? {
        let side = paletteSide * paletteCell
        func pixels(_ binding: TextureBinding?) -> [UInt8]? {
            guard let binding, let image = scene.images[binding.imageID], image.width == side, image.height == side,
                  let source = CGImageSourceCreateWithData(image.encodedBytes as CFData, nil), let picture = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            var bytes = [UInt8](repeating: 0, count: side * side * 4)
            let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
                guard let context = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
                return true
            }
            return drawn ? bytes : nil
        }
        guard let colors = pixels(material.baseColorTexture), let surface = pixels(material.metallicRoughnessTexture) else { return nil }
        var result = [Swatch]()
        for index in 0..<paletteSide * paletteSide {
            let at = ((index / paletteSide * paletteCell + paletteCell / 2) * side + index % paletteSide * paletteCell + paletteCell / 2) * 4
            guard colors[at + 3] == 255 else { break }
            result.append(Swatch(red: colors[at], green: colors[at + 1], blue: colors[at + 2], roughness: surface[at + 1], metallic: surface[at + 2]))
        }
        return result
    }

    /// Why a material cannot become a flat swatch, or nil when it can.
    private static func reasonToKeep(_ material: MaterialResource) -> String? {
        if material.shaderGraph != nil { return "uses material nodes" }
        if !material.referencedImageIDs.isEmpty { return "has textures" }
        if material.surfacePattern != .none { return "has a pattern" }
        if material.emissiveFactor != .zero { return "glows" }
        if material.alphaMode != .opaque || material.transmissionFactor > 0 { return "is transparent" }
        let extras = [material.clearcoatFactor, material.iridescenceFactor, material.subsurfaceFactor, material.anisotropy, material.volumeDensity, material.sheenColor.max()]
        return extras.contains { $0 != 0 } ? "has a special surface, such as clear coat or sheen" : nil
    }

    static func png(_ pixels: [UInt8], width: Int, height: Int) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let source = CGDataProvider(data: Data(pixels) as CFData),
              let picture = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: source, decode: nil,
                                    shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, picture, nil)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    func handleAssetPalette(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String, _ next: String? = nil) -> MCPToolError { MCPToolError(code: "PALETTE_REFUSED", message: message + " Nothing was changed.", suggestedAction: next) }
        let scene = await host.readSnapshot(), title = args["palette"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? "Palette"
        let ids = try (args["objects"]?.arrayValue ?? []).map { item in
            guard let name = item.stringValue else { throw fail("'objects' has to be a list of names.") }
            return try resolveObject(name, in: scene).id
        }
        let changes = args["colors"]?.arrayValue ?? []
        guard !ids.isEmpty || !changes.isEmpty else { throw fail("Name objects to move to the palette, or colors to change.") }

        let same = scene.materials.values.filter { $0.name == title }
        guard same.count < 2 else { throw fail("\(same.count) materials are named '\(title)'.", "Rename one of them, or choose another palette name.") }
        var swatches = [Swatch]()
        if let old = same.first {
            guard let read = Self.readPalette(old, in: scene) else { throw fail("The material '\(title)' is not a palette.", "Choose another palette name.") }
            swatches = read
        }
        let before = swatches

        // Colors first, so that new objects can join a color that was just set.
        for change in changes {
            guard let index = change["swatch"]?.intValue.map({ Int($0) }), swatches.indices.contains(index) else {
                throw fail(swatches.isEmpty ? "The palette '\(title)' has no swatches yet." : "A swatch has to be from 0 to \(swatches.count - 1).")
            }
            if let text = change["color"]?.stringValue {
                let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
                guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let number = UInt32(digits, radix: 16) else { throw fail("'\(text.prefix(24))' is not a color.", "Write colors as #6b4a2f.") }
                (swatches[index].red, swatches[index].green, swatches[index].blue) = (UInt8(number >> 16 & 255), UInt8(number >> 8 & 255), UInt8(number & 255))
            }
            for (key, part) in [("roughness", \Swatch.roughness), ("metallic", \Swatch.metallic)] {
                guard let given = change[key] else { continue }
                guard let share = given.doubleValue, (0...1).contains(share) else { throw fail("\(key) has to be from 0 to 1.") }
                swatches[index][keyPath: part] = Swatch.byte(share)
            }
        }

        var moved = [MaterialID: Int](), kept = [MaterialID: String](), empty = Set<String>(), plans = [MeshID: (slots: [Int: Int], first: Int)](), users = [MeshID: [ObjectID]]()
        for id in ids {
            guard let object = scene.objects[id], let data = object.kind.meshData, let mesh = scene.meshes[data.meshID] else { throw fail("‘\(scene.objects[id]?.name ?? "")’ is not a mesh object.") }
            guard scene.geometrySources[data.meshID] == nil else { throw fail("‘\(object.name)’ is still a live shape, such as text or a curve.", "Convert it to a mesh first.") }
            for other in scene.objectsUsingMesh(data.meshID) where other != id {
                let name = scene.objects[other]?.name ?? ""
                guard ids.contains(other) else {
                    throw fail("‘\(object.name)’ shares its shape with ‘\(name)’, which would change too.", "Name both, or give it its own shape with object_make_unique.")
                }
                guard scene.objects[other]?.kind.meshData?.materialSlots == data.materialSlots else {
                    throw fail("‘\(object.name)’ and ‘\(name)’ share a shape but not their materials.", "Give one its own shape with object_make_unique.")
                }
            }
            users[data.meshID, default: []].append(id)
            guard plans[data.meshID] == nil else { continue }
            var slots = [Int: Int]()
            for slot in Set(mesh.faces.map { Int($0.materialSlot) }).sorted() {
                guard data.materialSlots.indices.contains(slot), let use = data.materialSlots[slot], let material = scene.materials[use] else { empty.insert(object.name); continue }
                if use == same.first?.id { continue }
                if let reason = Self.reasonToKeep(material) { kept[use] = reason; continue }
                let swatch = Swatch(material), index: Int
                if let known = moved[use] { index = known }
                else if let known = swatches.firstIndex(of: swatch) { index = known }
                else {
                    guard swatches.count < Self.paletteSide * Self.paletteSide else { throw fail("The palette is full with \(swatches.count) swatches.", "Start another palette for the remaining objects.") }
                    index = swatches.count
                    swatches.append(swatch)
                }
                moved[use] = index
                slots[slot] = index
            }
            if let first = data.materialSlots.firstIndex(of: same.first?.id).flatMap({ same.isEmpty ? nil : $0 }) ?? slots.keys.min(), !slots.isEmpty { plans[data.meshID] = (slots, first) }
        }

        var commands = [DocumentCommand](), palette = same.first ?? MaterialResource(name: title, baseColorFactor: [1, 1, 1, 1], metallicFactor: 1, roughnessFactor: 1)
        let wantsBothSides = palette.doubleSided || moved.keys.contains { scene.materials[$0]?.doubleSided == true }
        if swatches != before {
            guard let images = Self.paletteImages(swatches) else { throw fail("The palette picture could not be made.") }
            let side = Self.paletteSide * Self.paletteCell
            func picture(_ name: String, _ data: Data) -> ImageResource { ImageResource(name: "\(title) \(name)", format: .png, width: side, height: side, encodedBytes: data) }
            let colors = picture("Colors", images.colors), surface = picture("Surface", images.surface)
            if let a = palette.baseColorTexture?.imageID, let b = palette.metallicRoughnessTexture?.imageID {
                commands += [.relinkImage(imageID: a, newImage: colors), .relinkImage(imageID: b, newImage: surface)]
            } else {
                palette.baseColorTexture = TextureBinding(imageID: colors.id, wrapS: .clampToEdge, wrapT: .clampToEdge, minFilter: .nearest, magFilter: .nearest)
                palette.metallicRoughnessTexture = TextureBinding(imageID: surface.id, wrapS: .clampToEdge, wrapT: .clampToEdge, minFilter: .nearest, magFilter: .nearest)
                commands += [.addImage(image: colors), .addImage(image: surface)]
            }
        }
        if same.isEmpty {
            palette.doubleSided = wantsBothSides
            if !swatches.isEmpty { commands.append(.createMaterial(material: palette)) }
        } else if wantsBothSides != palette.doubleSided {
            palette.doubleSided = wantsBothSides
            commands.append(.updateMaterial(material: palette))
        }
        for (meshID, plan) in plans.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let mesh = scene.meshes[meshID] else { continue }
            try Task.checkCancellation()
            let map = mesh.renderUVLayerID
            var coordinates = mesh.uvCoordinates(layerID: map) ?? mesh.corners.map { SIMD2($0.uv.x, $0.uv.y) }, faces = [UInt64]()
            for face in mesh.faces {
                guard let index = plan.slots[Int(face.materialSlot)] else { continue }
                faces.append(face.id)
                let place = Self.paletteUV(index)
                for corner in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) { coordinates[corner] = place }
            }
            // One slot for all palette faces, so that engines draw them in one go.
            let joined = try mesh.setFaceAttributes(faceIDs: faces, materialSlot: UInt32(plan.first)).get().mesh
            let painted = map == joined.activeUVLayerID ? try joined.replacingActiveUVs(coordinates) : try joined.replacingUVLayer(map, coordinates: coordinates)
            commands.append(.replaceMesh(meshID: meshID, newMesh: painted, label: "Use \(title)"))
            for id in users[meshID] ?? [] {
                for slot in Set(plan.slots.keys).union([plan.first]) { commands.append(.assignMaterial(objectID: id, slotIndex: slot, materialID: palette.id)) }
            }
        }
        guard !commands.isEmpty || !ids.isEmpty else { throw fail("These colors are already set.") }
        if !commands.isEmpty {
            guard await host.readSnapshot().revision == scene.revision else { throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.") }
            _ = try await host.applyCommand(.batch(commands: commands, label: "Use \(title)"), label: "Use \(title)")
        }
        func uv(_ index: Int) -> JSONValue { let place = Self.paletteUV(index); return .array([.double(Double(place.x)), .double(Double(place.y))]) }
        var reply: [String: JSONValue] = [
            "palette": .string(title), "changed": .bool(!commands.isEmpty),
            "swatches": .array(swatches.enumerated().map { index, item in
                .object(["swatch": .int(Int64(index)), "color": .string(item.hex), "roughness": .double((Double(item.roughness) / 2.55).rounded() / 100),
                         "metallic": .double((Double(item.metallic) / 2.55).rounded() / 100), "uv": uv(index)])
            }),
            "materials": .array(moved.sorted { ($0.value, scene.materials[$0.key]?.name ?? "") < ($1.value, scene.materials[$1.key]?.name ?? "") }.map { id, index in
                .object(["material": .string(scene.materials[id]?.name ?? ""), "swatch": .int(Int64(index)), "uv": uv(index)])
            }),
            "kept": .array(kept.map { id, reason in (scene.materials[id]?.name ?? "", reason) }.sorted { $0.0 < $1.0 }.map { .string("‘\($0.0)’ \($0.1), so it stays its own material.") })
        ]
        if !moved.isEmpty { reply["note"] = .string("The UVs of the faces that moved to the palette were replaced. The original materials are still in the project.") }
        if !empty.isEmpty { reply["withoutMaterial"] = .array(empty.sorted().map { .string($0) }) }
        return .json(.object(reply))
    }
}
