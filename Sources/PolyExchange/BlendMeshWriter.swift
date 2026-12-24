import Foundation
import PolyCore
import PolyGeometry

extension BlendWriter {
    func mesh(_ mesh: MeshHandle, name: String, slots: [MaterialID?]) throws {
        guard let address = plan.meshAddresses[mesh.meshID] else { throw ExchangeError.invalidInput("Missing mesh address.") }
        let vertices = mesh.vertices, edges = mesh.edges, faces = mesh.faces, corners = mesh.corners
        defer { withExtendedLifetime(mesh) {} }
        var indices = [UInt64:Int](), edgeIndices = [UInt64:Int]()
        var positions = Data(), pairs = Data(), vertexByCorner = Data(), edgeByCorner = Data()
        var offsets = Data(), slotIndex = Data(), flat = Data()
        for (i,vertex) in vertices.enumerated() {
            indices[vertex.id] = i
            let v = vertex.position
            try positions.blendFloat(v.x)
            try positions.blendFloat(-v.z)
            try positions.blendFloat(v.y)
        }
        for (i,edge) in edges.enumerated() {
            guard let v0 = indices[edge.v0], let v1 = indices[edge.v1] else { throw ExchangeError.invalidInput("Invalid mesh edge.") }
            edgeIndices[edge.id] = i
            pairs.blendInt(v0)
            pairs.blendInt(v1)
        }
        for face in faces {
            offsets.blendInt(Int(face.cornerStart))
            slotIndex.blendInt(Int(face.materialSlot))
            flat.append(face.flags & 1 == 0 ? 1 : 0)
            for j in 0..<Int(face.cornerCount) {
                let corner = corners[Int(face.cornerStart)+j]
                let next = corners[Int(face.cornerStart)+(j+1)%Int(face.cornerCount)]
                guard let v = indices[corner.vertexID], let e = edgeIndices[corner.edgeID],
                      (edges[e].v0 == corner.vertexID && edges[e].v1 == next.vertexID) ||
                      (edges[e].v1 == corner.vertexID && edges[e].v0 == next.vertexID) else {
                    throw ExchangeError.invalidInput("Inconsistent vertex or edge loop in \(name).")
                }
                vertexByCorner.blendInt(v)
                edgeByCorner.blendInt(e)
            }
        }
        offsets.blendInt(corners.count)
        var attributes = Data(), payload = Data(), count = 0
        func append(_ label: String, kind: Int, domain: Int, count elements: Int, _ data: Data) throws {
            let a = 1000+64*count
            attributes.append(try schema.record("Attribute",["name":.i(a),"data_type":.i(kind),
                "domain":.i(domain),"data":.i(a+16)]))
            payload.append(try schema.block("DATA","raw_data",a,Data((label+"\0").utf8)))
            payload.append(try schema.block("DATA","raw_data",a+32,data))
            let storage = try schema.record("AttributeArray",["data":.i(a+32),"sharing_info":.i(a+48),"size":.i(elements)])
            payload.append(try schema.block("DATA","AttributeArray",a+16,storage))
            count += 1
        }
        try append("position",kind:7,domain:0,count:vertices.count,positions)
        try append(".edge_verts",kind:4,domain:1,count:edges.count,pairs)
        try append(".corner_vert",kind:3,domain:3,count:corners.count,vertexByCorner)
        try append(".corner_edge",kind:3,domain:3,count:corners.count,edgeByCorner)
        try append("sharp_face",kind:0,domain:2,count:faces.count,flat)
        for (label,flag) in [("sharp_edge",PG_EDGE_SHARP),("uv_seam",PG_EDGE_SEAM)] {
            let bit = UInt32(flag.rawValue)
            if edges.contains(where:{ $0.flags & bit != 0 }) {
                try append(label,kind:0,domain:1,count:edges.count,Data(edges.map { $0.flags & bit == 0 ? 0 : 1 }))
            }
        }
        if edges.contains(where:{ pg_edge_crease_weight($0.flags) > 0 }) {
            var weights = Data()
            for edge in edges { try weights.blendFloat(Double(pg_edge_crease_weight(edge.flags))) }
            try append("crease_edge",kind:5,domain:1,count:edges.count,weights)
        }
        if edges.contains(where:{ pg_edge_bevel_weight($0.flags) > 0 }) {
            var weights = Data()
            for edge in edges { try weights.blendFloat(Double(pg_edge_bevel_weight(edge.flags))) }
            try append("bevel_weight_edge",kind:5,domain:1,count:edges.count,weights)
        }
        if !slots.isEmpty { try append("material_index",kind:3,domain:2,count:faces.count,slotIndex) }
        let uvLayers = mesh.uvLayers
        for layer in uvLayers {
            guard let coordinates = mesh.uvCoordinates(layerID:layer.id), coordinates.count == corners.count else {
                throw ExchangeError.invalidInput("Missing corner UVs in \(name).")
            }
            var data = Data()
            if plan.tiledMaps[mesh.meshID]?.contains(layer.id) == true {
                // UDIM rows count upward in both apps, but V flips inside a row.
                for face in faces {
                    let range = Int(face.cornerStart)..<(Int(face.cornerStart)+Int(face.cornerCount))
                    let row = BlendUDIM.row(coordinates[range])
                    for i in range {
                        try data.blendFloat(Double(coordinates[i].x))
                        try data.blendFloat(2*row+1-Double(coordinates[i].y))
                    }
                }
            } else {
                for uv in coordinates {
                    try data.blendFloat(Double(uv.x))
                    try data.blendFloat(1-Double(uv.y))
                }
            }
            try append(layer.name,kind:6,domain:3,count:corners.count,data)
            // Switching the active layer exposes that map's own pin flags
            // without changing the original document or render map.
            let active = try mesh.activatingUVLayer(layer.id)
            let pin = UInt32(PG_CORNER_UV_PINNED.rawValue)
            let mask = withExtendedLifetime(active) {
                Data(active.corners.map { $0.flags & pin == 0 ? 0 : 1 })
            }
            if mask.contains(1) {
                try append(".pn." + layer.name,kind:0,domain:3,count:corners.count,mask)
            }
        }
        let storage = try schema.record("AttributeStorage",["dna_attributes":.i(64),"dna_attributes_num":.i(count)])
        let active = uvLayers.first(where: \.active)?.name ?? uvLayers.first?.name
        let render = uvLayers.first(where: \.render)?.name ?? active
        let character = plan.characters[mesh.meshID], skin = character?.skin, rig = character?.armature
        let groups = skin == nil ? 0 : rig?.bones.count ?? 0
        let key = character?.shapes.isEmpty == false ? address+16 : 0
        let empty = try schema.record("CustomData",[:])
        let layer = try schema.record("CustomData",["layers":.i(152),"totlayer":.i(1),"maxlayer":.i(1)])
        try block("ME","Mesh",address,["key":.i(key),"vdata":.raw(groups == 0 ? empty : layer),
            "vertex_group_names":try list(groups == 0 ? 0 : 20_000,groups == 0 ? 0 : 20_000+(groups-1)*8),
            "vertex_group_active_index":.i(groups == 0 ? 0 : 1),"id":try id("ME"+name),"totvert":.i(vertices.count),"totedge":.i(edges.count),
            "totpoly":.i(faces.count),"totloop":.i(corners.count),"poly_offset_indices":.i(80),"attribute_storage":.raw(storage),
            "attributes_active_index":.i(-1),"size":.floats([1,1,1]),"texflag":.i(3),"editflag":.i(1),"flag":.i(65),
            "remesh_voxel_size":.f(0.1),"radial_symmetry":.raw(Data([1,1,1])),"mat":.i(slots.isEmpty ? 0 : 96),"totcol":.i(slots.count),
            "active_uv_map_attribute":.i(active == nil ? 0 : 112),"default_uv_map_attribute":.i(render == nil ? 0 : 128)])
        bytes.append(try schema.block("DATA","Attribute",64,attributes,count:count))
        bytes.append(payload)
        try raw(offsets,80)
        if let active { try raw(Data((active+"\0").utf8),112) }
        if let render { try raw(Data((render+"\0").utf8),128) }
        if !slots.isEmpty {
            var links = Data()
            for id in slots { links.blendInt(id.flatMap { plan.materialAddresses[$0] } ?? 0,8) }
            try raw(links,96)
        }
        if let skin, let rig { try weights(skin,rig,vertices:vertices.map(\.id)) }
        if let character, key != 0 {
            try shapeKeys(character.shapes,mesh:mesh,name:name,owner:address,address:key,animated:character.animated)
        }
    }
}
