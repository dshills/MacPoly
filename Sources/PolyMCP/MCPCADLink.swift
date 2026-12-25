import Foundation
import PolyCore
import PolyStorage

extension MCPToolRegistry {
    static let cadLinkSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let path = S.string("Local .cadlink file from MacCad.")
        let part = S.string("MacCad part UUID from cad_link_status.")
        return [
            .init(name: "cad_link_load", description: "Add a MacCad Live Link assembly and its motion to this document. Use cad_link_refresh for an existing link.",
                  inputSchema: S.object(properties: ["path": path], required: ["path"])),
            .init(name: "cad_link_refresh", description: "Read a new snapshot of the same MacCad assembly, keeping local finishes and compatible sculpt work.",
                  inputSchema: S.object(properties: ["path": path], required: ["path"])),
            .init(name: "cad_link_status", description: "Read the MacCad link, revision, parts, local finishes, motion count and permitted sculpt limits in millimeters.",
                  inputSchema: S.object(properties: [:])),
            .init(name: "cad_link_finish", description: "Change a linked MacCad part's finish, including on fixed parts. Supply one or more values. Omitted values stay unchanged.",
                  inputSchema: S.object(properties: [
                    "id": part, "color": S.vec3("sRGB [red, green, blue], each from 0 to 1."),
                    "metallic": S.number("Metallic factor from 0 to 1."), "roughness": S.number("Roughness from 0 to 1."),
                    "opacity": S.number("Opacity from 0 to 1.")
                  ], required: ["id"])),
            .init(name: "cad_link_studio", description: "Stage a linked product with a camera, area lights, tabletop and fine material detail. Undo as one edit. Does not change CAD return values.",
                  inputSchema: S.object(properties: [
                    "view": S.string("Composition. Defaults to hero.", enumValues: ["hero", "square", "profile"])
                  ])),
            .init(name: "cad_link_sculpt", description: "Set the absolute offset of the region authorized by MacCad. Supply either amountMM or four controlsMM on supported parts. Fixed parts cannot be reshaped.",
                  inputSchema: S.object(properties: [
                    "id": part, "amountMM": S.number("Signed millimeters along the specified axis, within ±limitMM. Zero restores the original shape."),
                    "controlsMM": .object(["type": .string("array"), "items": .object(["type": .string("number")]),
                                          "minItems": .int(4), "maxItems": .int(4),
                                          "description": .string("Lower left, lower right, upper left, upper right in mm, each within ±limitMM.")])
                  ], required: ["id"])),
            .init(name: "cad_link_return", description: "Write the local finish and sculpt edits for review in MacCad. Leaves the source and current document unchanged.",
                  inputSchema: S.object(properties: ["path": S.string("New local file ending in .cadreturn. Existing files are protected.")], required: ["path"]))
        ]
    }()

    func handleCADLink(_ tool: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let args = args.filter { !$0.value.isNull }
        let snapshot = await host.readSnapshot()
        func invalid(_ reason: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENT", message: reason) }
        func partID(_ value: String) throws -> UUID {
            guard let id = UUID(uuidString: value) else { throw invalid("Use the part UUID from cad_link_status.") }
            return id
        }
        func location(_ path: String, extension ext: String) throws -> URL {
            guard !path.utf8.contains(0), (path as NSString).pathExtension.lowercased() == ext else {
                throw invalid("Use a local .\(ext) path.")
            }
            return resolvePathURL(path)
        }
        if tool != "cad_link_load" && tool != "cad_link_status" && snapshot.cadLink == nil {
            throw invalid("Use cad_link_load to link an assembly first.")
        }
        let command: DocumentCommand
        switch tool {
        case "cad_link_status":
            return .json(.object(try cadLinkReport(snapshot)))
        case "cad_link_load", "cad_link_refresh":
            if tool == "cad_link_load", snapshot.cadLink != nil {
                throw invalid("This document is already linked. Use cad_link_refresh with a snapshot of the same assembly.")
            }
            let link = try CADLink.read(from: location(requireString("path", in: args), extension: "cadlink"))
            if link == snapshot.cadLink {
                var report = try cadLinkReport(snapshot)
                report["changed"] = .bool(false)
                return .json(.object(report))
            }
            command = try snapshot.cadLinkCommand(link)
        case "cad_link_finish":
            let id = try partID(requireString("id", in: args))
            guard args.count > 1 else { throw invalid("Supply a color, metallic factor, roughness or opacity.") }
            let current = try snapshot.cadFinish(id: id)
            var color = current.color
            if let value = args["color"] {
                guard value.arrayValue != nil, let rgb = value.vec3Value else { throw invalid("Use three sRGB values for color.") }
                color = [rgb.x, rgb.y, rgb.z]
            }
            let finish = try CADLink.Finish(color: color,
                metallic: args["metallic"] == nil ? current.metallic : requireDouble("metallic", in: args),
                roughness: args["roughness"] == nil ? current.roughness : requireDouble("roughness", in: args),
                opacity: args["opacity"] == nil ? current.opacity : requireDouble("opacity", in: args))
            command = try snapshot.cadFinishCommand(id: id, finish: finish)
        case "cad_link_studio":
            let name = args["view"] == nil ? "hero" : try requireString("view", in: args)
            guard let view = CADStudioView(rawValue: name) else { throw invalid("Choose hero, square or profile.") }
            command = try snapshot.cadStudioCommand(view: view)
        case "cad_link_sculpt":
            let id = try partID(requireString("id", in: args))
            if let controls = args["controlsMM"] {
                guard args["amountMM"] == nil, let values = controls.arrayValue, values.count == 4,
                      values.allSatisfy({ $0.doubleValue != nil }) else {
                    throw invalid("Supply either amountMM or four numeric controlsMM.")
                }
                command = try snapshot.cadSculptCommand(id: id, controlsMM: values.compactMap(\.doubleValue))
            } else {
                command = try snapshot.cadSculptCommand(id: id, amountMM: requireDouble("amountMM", in: args))
            }
        case "cad_link_return":
            let url = try location(requireString("path", in: args), extension: "cadreturn")
            let data = try snapshot.cadReturnData()
            var report = try cadLinkReport(snapshot)
            // Publish complete bytes exclusively, even if another process creates the destination during export.
            let pending = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
            try data.write(to: pending, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: pending) }
            try LocalFileSystem().publishNewPackage(at: url, from: pending)
            report["path"] = .string(url.path)
            report["bytes"] = .int(Int64(data.count))
            return .json(.object(report))
        default: throw invalid("Unknown MacCad Live Link operation.")
        }
        let (updated, _, _) = try await host.applyCommand(command, label: nil)
        var report = try cadLinkReport(updated)
        report["changed"] = .bool(updated.revision != snapshot.revision)
        return .json(.object(report))
    }

    private func cadLinkReport(_ snapshot: DocumentSnapshot) throws -> [String: JSONValue] {
        guard let link = snapshot.cadLink else { return ["linked": .bool(false)] }
        let parts = try link.parts.map { part -> JSONValue in
            let finish = try snapshot.cadFinish(id: part.id)
            var item: [String: JSONValue] = [
                "id": .string(part.id.uuidString), "objectID": .string(part.objectID.uuidString),
                "name": .string(part.name), "editable": .bool(part.editable),
                "vertexCount": .int(Int64(part.positions.count / 3)), "triangleCount": .int(Int64(part.indices.count / 3)),
                "finishOverridden": .bool(finish != part.finish),
                "finish": .object(["color": .array(finish.color.map(JSONValue.double)),
                                   "metallic": .double(finish.metallic), "roughness": .double(finish.roughness), "opacity": .double(finish.opacity)])
            ]
            if let region = part.sculpt {
                item["limitMM"] = .double(region.limitMM)
                if let controls = try snapshot.cadSculptControls(id: part.id) {
                    item["controlsMM"] = .array(controls.map(JSONValue.double))
                } else {
                    let amount = try snapshot.cadSculptAmount(id: part.id)
                    item["sculptAmountMM"] = .double(amount)
                    if region.basis != nil { item["controlsMM"] = .array(Array(repeating: .double(amount), count: 4)) }
                }
                item["sculpt"] = .object(["axis": .array(region.axis.map(JSONValue.double)), "limitMM": .double(region.limitMM)])
            }
            return .object(item)
        }
        return ["linked": .bool(true), "linkID": .string(link.linkID.uuidString), "revision": .string(link.revision.uuidString),
                "documentRevision": .int(Int64(clamping: snapshot.revision)), "frameCount": .int(Int64(link.frames.count)),
                "parts": .array(parts)]
    }
}
