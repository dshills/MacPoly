import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

@testable import PolyMCP

let root = URL(fileURLWithPath: CommandLine.arguments[1])
for name in ["Lee", "Mira"] {
    let scene = try PackageReader().read(at: root.appending(path: name + ".macpoly")).snapshot
    let script = try PackageReader().read(at: root.appending(path: name + "Trim.macpoly")).snapshot
    let head = scene.objects.values.first { $0.name.hasPrefix("Infinite") }!.id
    let scalp = scene.objects.values.first { $0.name == "Scalp" }!.id
    let original = scene.grooms[scalp]!
    let edited = try original.configured(children: 1, clump: 0.44, materialSlot: original.materialSlot)
    let native = TransactionHistory(initialSnapshot: scene)
    precondition(native.commit(command: .setGroom(objectID: scalp, groom: edited)).isCommitted)
    let expected = native.currentSnapshot.grooms
    precondition(original.guides == edited.guides)
    let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
    let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
    let args: [String: JSONValue] = [
        "action": .string("configure"), "object": .string(scalp.uuidString), "children": .int(1),
        "clump": .double(0.44),
    ]
    let result = await tools.callTool(name: "mesh_groom", arguments: args)
    precondition(!result.isError, String(describing: result))
    let after = await host.readSnapshot()
    precondition(after.grooms == expected)
    var bad = args
    bad["children"] = .int(17)
    let refused = await tools.callTool(name: "mesh_groom", arguments: bad)
    precondition(refused.isError)
    let restored = try await host.undo()
    precondition(restored.snapshot.grooms == scene.grooms)
    let redone = try await host.redo()
    precondition(redone.snapshot.grooms == expected)
    let points: [SIMD3<Double>] = [[0, 0.116, -0.071], [0.009, 0.116, -0.077]]
    let mesh = scene.meshes[scene.objects[scalp]!.kind.meshData!.meshID]!
    let index = try mesh.makeSurfaceIndex().get()
    let samples = points.map {
        SculptSample(position: $0, normal: index.nearest(to: $0)!.normal, delta: $0 - points[0])
    }
    let combed = try edited.applying(.init(kind: .comb, radius: 0.045), samples: samples, on: mesh)
    precondition(combed.guides != edited.guides)
    precondition(native.commit(command: .setGroom(objectID: scalp, groom: combed)).isCommitted)
    let stroke = await tools.callTool(
        name: "mesh_groom",
        arguments: [
            "object": .string(scalp.uuidString), "action": .string("stroke"), "brush": .string("comb"),
            "radius": .double(0.045), "points": .array(points.map { .from($0) }),
        ])
    precondition(!stroke.isError, String(describing: stroke))
    let brushed = await host.readSnapshot()
    precondition(brushed.grooms == native.currentSnapshot.grooms && script.grooms == brushed.grooms)
    let uncombed = try await host.undo()
    precondition(uncombed.snapshot.grooms == expected)
    let recombed = try await host.redo()
    precondition(recombed.snapshot.grooms == script.grooms)
    let retained = try PackageReader().read(at: root.appending(path: "Retained").appending(path: name + ".macpoly"))
        .snapshot
    precondition(retained.grooms == script.grooms)
    var pose = scene
    pose.objects[head]?.transform.rotation = .fromEulerXYZDegrees([0, 31, -8])
    let packet = SceneEvaluator().evaluate(snapshot: pose, quality: .viewport)
    precondition(!packet.hasBlockingErrors)
    var checked = 0
    for (key, groom) in scene.grooms {
        let obj = scene.objects[key]!
        precondition(key == head || obj.parentID == head)
        precondition(packet.worldMatrices[key] == packet.worldMatrices[head])
        let objMesh = obj.kind.meshData!
        let target = ModifierStackEvaluator.evaluate(
            baseMesh: scene.meshes[objMesh.meshID]!, modifiers: objMesh.modifiers)
        let strands = try groom.deformed(on: target.mesh, includeChildren: false)
        precondition(strands.count == groom.guides.count)
        for (line, guide) in zip(strands, groom.guides) {
            precondition(simd_distance(line.points[0], guide.root.restPoint) < 1e-7)
            if key == head {
                let p = guide.root.restPoint * 1000
                let x = abs(p.x)
                precondition(!(x < 25 && p.y > -52 && p.y < -26))
                precondition(!(x < 30 && abs(p.y + 70) < 19))
                precondition(!(abs(x - 31.45) < 14 && abs(p.y + 6.8) < 7))
            }
            checked += 1
        }
    }
    print(
        name, "passed", checked,
        "guide roots, head turn, native / script / MCP configuration and comb, refusal, undo and redo")
}
