import Foundation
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
                + "Replaces the UVs of those faces. Swatches made from materials that follow a color of project_palette keep following it. Materials with textures, patterns, glow or transparency stay as they are, and the reply names them. The original materials stay in the project. One undo step.",
            inputSchema: S.object(properties: [
                "objects": S.array(items: S.string("Object name or UUID."), description: "Mesh objects to move to the palette. Leave out to only change colors."),
                "palette": S.string("Name of the shared material. Default Palette. Use the same name to add to it."),
                "colors": S.array(items: S.object(properties: [
                    "swatch": S.integer("Number of the swatch, from the reply."), "color": S.string("New color such as #6b4a2f."),
                    "roughness": S.number("0 to 1."), "metallic": S.number("0 to 1.")
                ], required: ["swatch"]), description: "Swatches to change.")
            ]))]
    }()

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
        typealias Swatch = PaletteSheet.Swatch
        let shared = scene.palette
        var swatches = [Swatch](), ties = shared?.sheets.first { $0.material == same.first?.id }?.slots ?? []
        if let old = same.first {
            guard let read = PaletteSheet(reading: old, in: scene)?.swatches else { throw fail("The material '\(title)' is not a palette.", "Choose another palette name.") }
            swatches = read
        }
        let before = swatches
        ties += Array(repeating: -1, count: max(0, swatches.count - ties.count))

        // Colors first, so that new objects can join a color that was just set.
        for change in changes {
            guard let index = change["swatch"]?.intValue.map({ Int($0) }), swatches.indices.contains(index) else {
                throw fail(swatches.isEmpty ? "The palette '\(title)' has no swatches yet." : "A swatch has to be from 0 to \(swatches.count - 1).")
            }
            if let swatch = shared?.colors.first(where: { $0.slot == ties[index] }) {
                throw fail("Swatch \(index) follows ‘\(swatch.name)’ of the project palette.", "Change that color with project_palette, so that everything else follows too.")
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
                if let reason = material.reasonNotPlain { kept[use] = reason; continue }
                let swatch = Swatch(material), tie = shared?.slot(of: use) ?? -1, index: Int
                if let known = moved[use] { index = known }
                else if let known = swatches.indices.first(where: { swatches[$0] == swatch && ties[$0] == tie }) { index = known }
                else {
                    guard swatches.count < PaletteSheet.capacity else { throw fail("The palette is full with \(swatches.count) swatches.", "Start another palette for the remaining objects.") }
                    index = swatches.count
                    swatches.append(swatch)
                    ties.append(tie)
                }
                moved[use] = index
                slots[slot] = index
            }
            if let first = data.materialSlots.firstIndex(of: same.first?.id).flatMap({ same.isEmpty ? nil : $0 }) ?? slots.keys.min(), !slots.isEmpty { plans[data.meshID] = (slots, first) }
        }

        var commands = [DocumentCommand](), palette = same.first ?? MaterialResource(name: title, baseColorFactor: [1, 1, 1, 1], metallicFactor: 1, roughnessFactor: 1)
        let wantsBothSides = palette.doubleSided || moved.keys.contains { scene.materials[$0]?.doubleSided == true }
        if swatches != before {
            guard let images = PaletteSheet(swatches).images() else { throw fail("The palette picture could not be made.") }
            let side = PaletteSheet.pixels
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
                let place = PaletteSheet.uv(index)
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
            if ties.contains(where: { $0 >= 0 }), var project = shared {
                project.setSheet(palette.id, slots: ties)
                var after = try DocumentReducer.apply(command: .batch(commands: commands, label: ""), to: scene, selection: .init()).get().snapshot
                after.revision = scene.revision
                if after.palette != project { commands.append(try after.paletteCommand(project, label: "Use \(title)")) }
            }
            _ = try await host.applyCommand(.batch(commands: commands, label: "Use \(title)"), label: "Use \(title)")
        }
        func uv(_ index: Int) -> JSONValue { let place = PaletteSheet.uv(index); return .array([.double(Double(place.x)), .double(Double(place.y))]) }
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
