import PolyCore
import PolyEvaluation

/// Smoke or fire that becomes a mesh, and meshes that become fog.
extension MCPToolRegistry {
    static let volumeConvertSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "volume_convert",
                description: "Turn baked smoke or fire at one frame into a closed mesh, or meshes into fog of the same shape. The original stays, hidden. Change the look of the fog with scene_volume.",
                inputSchema: S.object(properties: [
                    "objects": S.array(items: S.string("Object name or UUID."), description: "One smoke or fire object, or one or more meshes that become a single fog."),
                    "frame": S.integer("Scene frame to use. Default 0, or the last baked frame of smoke and fire."),
                    "detail": S.integer("Cells along the longest side, 16 to 160. Default 80 for a mesh and 96 for fog."),
                    "keep": S.number("Smoke and fire: share that ends up inside the mesh, 0.05 to 0.995. Default 0.85. More takes in thin wisps."),
                    "smoothing": S.integer("Smoke and fire: how often it is softened first, 0 to 12. Default 2."),
                    "softness": S.number("Meshes: 0 is a crisp outline and 1 a soft cloud. Default 0.3."),
                    "hideSource": S.boolean("Hide the original (default true).")
                ], required: ["objects"]))
        ]
    }()

    func handleVolumeConvert(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func wrong(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENT", message: message) }
        func whole(_ key: String) throws -> Int? {
            guard let given = args[key] else { return nil }
            guard let value = given.intValue.flatMap({ Int(exactly: $0) }), abs(value) <= 2_000_000 else { throw wrong("'\(key)' must be a whole number.") }
            return value
        }
        func number(_ key: String) throws -> Double? {
            guard let given = args[key] else { return nil }
            guard let value = given.doubleValue else { throw wrong("'\(key)' must be a number.") }
            return value
        }
        let snapshot = await host.readSnapshot()
        guard let list = args["objects"]?.arrayValue ?? args["objects"]?.stringValue.map({ [.string($0)] }), !list.isEmpty else { throw wrong("'objects' must be a list of names.") }
        let names = list.compactMap(\.stringValue)
        guard names.count == list.count else { throw wrong("'objects' must be a list of names.") }
        let objects = try names.map { try resolveObject($0, in: snapshot) }
        guard Set(objects.map(\.id)).count == objects.count else { throw wrong("The same object is listed twice.") }
        if let given = args["hideSource"], given.boolValue == nil { throw wrong("'hideSource' must be true or false.") }
        let hides = args["hideSource"]?.boolValue ?? true, frame = try whole("frame"), detail = try whole("detail")
        let clip = snapshot.renderSettings.activeClipID

        do {
            let command: DocumentCommand, id: ObjectID
            var facts = [String: JSONValue]()
            if let source = objects.first(where: { $0.volume != nil }) {
                guard objects.count == 1 else { throw wrong("Turn one smoke or fire object into a mesh at a time, without other objects.") }
                guard args["softness"] == nil else { throw wrong("'softness' is for meshes that become fog. Use 'smoothing' here.") }
                if let reason = snapshot.refusesVolumeToMesh(source.id) { throw PolyCoreError.invalidOperation(reason) }
                let bake = snapshot.volumeBakes[source.id]!
                var place = Double(bake.startFrame + bake.frameCount - 1)
                if let frame {
                    let rate = clip.flatMap { snapshot.clips[$0]?.preciseFPS } ?? 24
                    place = Double(frame) * bake.fps / rate
                }
                let settings = VolumeToMesh(keep: try number("keep") ?? 0.85, detail: detail ?? 80, smoothing: try whole("smoothing") ?? 2, hidesSource: hides)
                let made = try snapshot.volumeToMesh(source.id, at: place, settings)
                (command, id) = (made.command, made.objectID)
                facts = ["kind": .string("mesh"), "bakeFrame": .double(place), "triangles": .int(Int64(made.mesh.triangleCount)), "vertexCount": .int(Int64(made.mesh.vertexCount))]
            } else {
                for key in ["keep", "smoothing"] where args[key] != nil { throw wrong("'\(key)' is for smoke and fire. Use 'softness' for meshes.") }
                if let reason = snapshot.refusesMeshToFog(objects.map(\.id)) { throw PolyCoreError.invalidOperation(reason) }
                let packet = SceneEvaluator().evaluate(snapshot: snapshot, clipID: clip, frame: frame ?? 0, quality: .full)
                let made = try snapshot.meshToFog(objects.map(\.id), in: packet, MeshToFog(softness: try number("softness") ?? 0.3, detail: detail ?? 96, hidesSource: hides))
                (command, id) = (made.command, made.objectID)
                facts = ["kind": .string("fog"), "size": .from(made.volume.size), "density": .double(made.volume.look.density),
                         "cells": .array((0..<3).map { .int(Int64(made.bake.dimensions[$0])) })]
            }
            let label = facts["kind"] == .string("fog") ? "Mesh to Fog" : "Smoke to Mesh"
            let after = try await host.applyCommand(.batch(commands: [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision), command], label: label), label: label).snapshot
            facts["objectID"] = .string(id.uuidString)
            facts["objectName"] = .string(after.objects[id]?.name ?? "")
            return .json(.object(facts))
        } catch let error as PolyCoreError {
            throw MCPToolError(code: "CONVERT_REFUSED", message: error.localizedDescription + " Nothing was changed.")
        } catch let error as SimulationCacheError {
            throw MCPToolError(code: "CONVERT_REFUSED", message: error.localizedDescription + " Nothing was changed.")
        }
    }
}
