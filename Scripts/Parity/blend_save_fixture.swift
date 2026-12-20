import Foundation
import PolyCore
import PolyStorage

/// Native author. No .blend input or Blender runtime.
@main enum Author {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        var doc = DocumentSnapshot.makeDefault(name:"Copper Study")
        let collection = doc.rootCollectionID
        guard let id = doc.objectOrder.first, var cube = doc.objects[id], var data = cube.kind.meshData,
              let material = data.materialSlots.first ?? nil else { throw CocoaError(.fileReadCorruptFile) }
        doc.meshNames[data.meshID] = "Shared cage"
        doc.materials[material]?.name = "Copper"
        doc.materials[material]?.baseColorFactor = [0.7,0.3,0.1,1]
        doc.materials[material]?.metallicFactor = 0.75
        doc.materials[material]?.roughnessFactor = 0.35
        let parent = SceneObject(name:"Stand",collectionID:collection,transform:.init(translation:[1,2,3]),kind:.empty)
        let twin = SceneObject(name:"Right",collectionID:collection,transform:.init(translation:[-2,0,1]),kind:.mesh(data))
        cube.name = "Left"
        cube.parentID = parent.id
        cube.transform = Transform(translation:[4,5,6],rotation:Quatd(axis:[0,1,0],angleRadians:.pi/3),scale:[2,3,4])
        data.modifiers = [.init(name:"Polish",kind:.subdivide(levels:2,viewportLevels:1,preserveBoundaries:true))]
        cube.kind = .mesh(data)
        doc.objects[id] = cube
        for obj in [parent,twin] {
            doc.objectOrder.append(obj.id)
            doc.objects[obj.id] = obj
            doc.collections[collection]?.objectIDs.append(obj.id)
        }
        _ = try PackageWriter().write(snapshot:doc,to:root.appendingPathComponent("Study.macpoly"))
        data.modifiers = [.init(name:"Unapplied",kind:.mirror(axis:.x,weldCenter:false,weldTolerance:0,bisect:false))]
        doc.objects[id]?.kind = .mesh(data)
        _ = try PackageWriter().write(snapshot:doc,to:root.appendingPathComponent("Unsupported.macpoly"))
    }
}
