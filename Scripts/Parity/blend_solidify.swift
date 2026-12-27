import Foundation
import PolyCore
import PolyExchange

/// Author and reopen independently of Blender's mesh evaluation.
@main enum SolidifyCheck {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        let author = CommandLine.arguments[2] == "author"
        for (tag,rim,enabled,pair) in [("rim",true,true,false),("open",false,true,false),
                                      ("pair",true,true,true),("pair-open",false,true,true),
                                      ("disabled",true,false,false)] {
            let file = root.appendingPathComponent(tag + (author ? ".blend" : "-edited.blend"))
            let width = author ? 0.01 : 0.025
            let expected = ModifierKind.solidify(thickness:Double(Float(width)),offset:-1,createRim:rim)
            if author {
                var doc = DocumentSnapshot.makeEmpty(name:"Sheet")
                let positions: [SIMD3<Double>] = [[-1,0,1],[1,0,1],[1,0,-1],[-1,0,-1],[2,0,1],[2,0,-1]]
                let indices: [UInt32] = pair ? [0,1,2,3,1,4,5,2] : [0,1,2,3]
                let uv: [SIMD2<Float>] = [[0,1],[0.5,1],[0.5,0.25],[0,0.25],[0.75,1],[0.75,0.25]]
                let mesh = try MeshHandle.buildFromRaw(positions:Array(positions.prefix(pair ? 6 : 4)),
                    faceCornerCounts:pair ? [4,4] : [4],faceVertexIndices:indices,cornerUVs:indices.map { uv[Int($0)] }).get().mesh
                let shell = ModifierSpec(name:"Shell",enabled:enabled,kind:.solidify(thickness:width,offset:-1,createRim:rim))
                let object = SceneObject(name:"Panel",collectionID:doc.rootCollectionID,
                                         kind:.mesh(.init(meshID:mesh.meshID,materialSlots:[],modifiers:[shell])))
                doc.objects[object.id] = object
                doc.objectOrder = [object.id]
                doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
                doc.meshes[mesh.meshID] = mesh
                _ = try BlendSave.write(snapshot:doc,to:file,acceptLosses:true)
            }
            let project = try BlendProject(from:file)
            let controls = project.inventory.controls.filter { $0.path == "OBPanel/modifier/Shell/thickness" }
            precondition(controls.count == 1 && controls[0].value == Double(Float(width)),tag)
            let doc = try project.convert(acceptLosses:true)
            guard let data = doc.objects.values.first(where:{ $0.name == "Panel" })?.kind.meshData,
                  let mesh = doc.meshes[data.meshID], data.modifiers.count == 1,
                  let shell = data.modifiers.first, shell.name == "Shell", shell.enabled == enabled,
                  shell.kind == expected, case .solidify(let thickness,let offset,let createRim) = shell.kind else {
                throw ExchangeError.invalidInput("Lost live Solidify in \(file.lastPathComponent)")
            }
            if !author {
                _ = try BlendSave.write(snapshot:doc,to:root.appendingPathComponent(tag+"-resaved.blend"),acceptLosses:true)
            }
            let result = enabled ? try mesh.applySolidify(thickness:thickness,offset:offset,createRim:createRim).get().mesh : mesh
            let report = try ["base":describe(mesh),"evaluated":describe(result)]
            try JSONSerialization.data(withJSONObject:report).write(to:file.appendingPathExtension("native.json"))
        }
        if !author {
            for url in try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)
                where url.lastPathComponent.hasPrefix("unsupported-") && url.pathExtension == "blend" {
                let project = try BlendProject(from:url)
                precondition(project.inventory.conversionLosses.contains { $0.contains("SolidifyModifierData") },url.lastPathComponent)
                precondition(!project.inventory.controls.contains { $0.path.hasSuffix("/thickness") })
                precondition((try? project.convert()) == nil)
                if url.lastPathComponent == "unsupported-even.blend" {
                    let copy = root.appendingPathComponent("archive-copy.blend")
                    let edits = BlendChanges(sourceSHA256:project.inventory.sourceSHA256,values:["OBPanel/location.X":1])
                    let inventory = try project.writeCopy(edits,to:copy)
                    precondition(inventory.structures["SolidifyModifierData"] == 1)
                    precondition(inventory.conversionLosses.contains { $0.contains("SolidifyModifierData") })
                }
                if url.lastPathComponent == "unsupported-animated.blend" {
                    // The action reader requires unsupported channels to be baked even with losses accepted.
                    do {
                        _ = try project.convert(acceptLosses:true)
                        preconditionFailure("Animated thickness was discarded")
                    } catch ExchangeError.unsupportedFeature(let reason) {
                        precondition(reason.contains("thickness"))
                    }
                    continue
                }
                let doc = try project.convert(acceptLosses:true)
                guard let panel = doc.objects.values.first(where:{ $0.name == "Panel" })?.kind.meshData,
                      doc.meshes[panel.meshID]?.faceCount == 2 else {
                    throw ExchangeError.invalidInput("Missing cage in \(url.lastPathComponent)")
                }
                if url.lastPathComponent == "unsupported-mixed.blend" {
                    guard panel.modifiers.count == 1, case .subdivide = panel.modifiers[0].kind else {
                        throw ExchangeError.invalidInput("Lost the supported part of the mixed stack")
                    }
                } else {
                    precondition(panel.modifiers.isEmpty)
                }
            }
        }
    }

    static func describe(_ mesh: MeshHandle) throws -> [String:Any] {
        defer { withExtendedLifetime(mesh) {} }
        let ids = Dictionary(uniqueKeysWithValues:mesh.vertices.enumerated().map { ($0.element.id,$0.offset) })
        let vertices = mesh.vertices.map { [$0.position.x,-$0.position.z,$0.position.y] }
        let edges = mesh.edges.map { [ids[$0.v0]!,ids[$0.v1]!] }
        var normals = [UInt64:[UInt64:[Float]]]()
        let display = try mesh.triangulateDisplay().get().displayMesh
        for v in display.vertices {
            normals[v.faceID,default:[:]][v.vertexID] = [v.normal.x,-v.normal.z,v.normal.y]
        }
        var faces = [[String:Any]]()
        for f in mesh.faces {
            let n = mesh.faceNormal(faceID:f.id)
            let corners = (0..<f.cornerCount).map { mesh.corners[Int(f.cornerStart+$0)] }
            faces.append(["ids":corners.map { ids[$0.vertexID]! }, "normal":[n.x,-n.z,n.y],
                          "uv":corners.map { [$0.uv.x,1-$0.uv.y] }, "smooth":f.flags & 1 != 0,
                          "slot":f.materialSlot,"normals":corners.map { normals[f.id]![$0.vertexID]! }])
        }
        return ["vertices":vertices,"edges":edges,"faces":faces,"layers":mesh.uvLayers.map(\.name)]
    }
}
