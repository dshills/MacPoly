import Foundation
import PolyCore

extension BlendSavePlan {
    struct PackedImage {
        struct Tile { let number: Int; let image: ImageResource }
        let key: BlendSurface.ImageKey
        let tiles: [Tile]
        let address: Int
        let isTiled: Bool
    }

    struct SurfaceMap {
        let address: Int
        let uv: String?
    }

    /// Choose one packed image and UV map for every bound slot.
    mutating func planSurfaces() {
        let label = "PNG or JPEG"
        var users = [MaterialID:[MeshHandle]]()
        for object in objects {
            guard let data = object.kind.meshData, let mesh = doc.meshes[data.meshID] else { continue }
            for id in Set(data.materialSlots.compactMap { $0 }) { users[id,default:[]].append(mesh) }
        }
        var encoded = 0, decoded: UInt64 = 0, checked = [ImageID:Bool](), used = Set<ImageID>()
        var addresses = [BlendSurface.ImageKey:Int]()

        func isIntact(_ image: ImageResource) -> Bool {
            if let known = checked[image.id] { return known }
            guard image.encodedBytes.count <= BlendLimits.packed - encoded,
                  let header = try? ExchangeImageValidator.validateImageHeader(data:image.encodedBytes,expectedFormat:image.format),
                  header.width == image.width, header.height == image.height,
                  header.decodedRGBABytes <= ExchangeLimits.maxDecodedTextureBytes - decoded,
                  ImageResource.computeSHA256Hex(image.encodedBytes) == image.sha256,
                  let pixels = ColorService.decodeRGBA8(data:image.encodedBytes,isSRGB:false),
                  pixels.width == image.width, pixels.height == image.height else {
                checked[image.id] = false
                return false
            }
            encoded += image.encodedBytes.count
            decoded += header.decodedRGBABytes
            checked[image.id] = true
            return true
        }

        for mat in materials {
            var maps = [BlendSurface.Slot:SurfaceMap]()
            let meshes = users[mat.id] ?? []
            for slot in BlendSurface.Slot.allCases {
                guard let binding = mat[keyPath:slot.path] else { continue }
                let owner = "Material \(mat.name): the \(slot.label) image"
                var tiles = [(1001,binding.imageID)]
                if let others = binding.udimTiles {
                    tiles += others.filter { $0.key != 1001 }.map { ($0.key,$0.value) }.sorted { $0.0 < $1.0 }
                }
                var images = [PackedImage.Tile]()
                for (number,id) in tiles {
                    guard let image = doc.images[id], image.id == id, !image.isMissingOrCorrupt else {
                        errors.insert("Repair the missing or damaged \(slot.label) image on \(mat.name).")
                        continue
                    }
                    if image.format == .hdr { continue }
                    guard isIntact(image) else {
                        errors.insert("Repair the \(slot.label) image or reduce the texture budget on \(mat.name).")
                        continue
                    }
                    images.append(.init(number:number,image:image))
                }
                used.formUnion(tiles.map { $0.1 })
                guard images.count == tiles.count, let first = images.first else {
                    if tiles.contains(where: { doc.images[$0.1]?.format == .hdr }) {
                        losses.insert("\(owner) stays in MacPoly. Convert HDR material maps to \(label).")
                    }
                    continue
                }
                guard images.allSatisfy({ $0.image.format == first.image.format }) else {
                    losses.insert("\(owner) stays in MacPoly. Its UDIM tiles must share one file format.")
                    continue
                }
                let tiled = binding.udimTiles != nil
                let hash = tiled ? ImageResource.computeSHA256Hex(Data(images.map { "\($0.number):\($0.image.sha256)" }
                    .joined(separator:",").utf8)) : first.image.sha256
                let key = BlendSurface.ImageKey(sha256:hash,space:slot.space)
                let address = addresses[key] ?? 2_000_000 + packedImages.count*64
                if addresses[key] == nil {
                    addresses[key] = address
                    packedImages.append(.init(key:key,tiles:images,address:address,isTiled:tiled))
                }
                var uv: String?
                if let layer = binding.uvLayerID {
                    let names = Set(meshes.map { mesh in mesh.uvLayers.first { $0.id == layer }?.name })
                    if names.count == 1, let name = names.first ?? nil { uv = name } else {
                        losses.insert("\(owner) has no single UV map name for layer \(layer). It follows each mesh's render map in Blender.")
                    }
                }
                maps[slot] = .init(address:address,uv:uv)
            }
            surfaceMaps[mat.id] = maps
            for mesh in meshes {
                tiledMaps[mesh.meshID,default:[]].formUnion(BlendUDIM.layers(mesh,[mat]))
            }
        }
        let packedBytes = packedImages.flatMap(\.tiles).reduce(0) { $0+$1.image.encodedBytes.count }
        if packedBytes > BlendLimits.packed { errors.insert("Reduce packed material images below 256 MiB.") }
        if !Set(doc.images.keys).subtracting(used).subtracting(doc.referencePictureImageIDs).subtracting(doc.cameraBackdropImageIDs).subtracting(doc.assetPreviewIDs).isEmpty {
            losses.insert("Images that no written material slot uses stay in MacPoly.")
        }
    }

    /// Compare every written slot and factor after an independent reread.
    func verifySurfaces(in copy: DocumentSnapshot) throws {
        let results = Dictionary(grouping:copy.materials.values,by:\.name)
        for mat in materials {
            func require(_ condition: Bool, _ detail: String) throws {
                try BlendLimits.check(condition,"Blender material verification failed on \(mat.name): \(detail).")
            }
            guard let result = results[mat.name]?.first else { throw ExchangeError.invalidInput("Missing Blender material \(mat.name).") }
            func near(_ a: Double, _ b: Double) -> Bool { abs(a-b) <= 1e-5*max(1,abs(a)) }
            func near3(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { (0..<3).allSatisfy { near(a[$0],b[$0]) } }
            let c = mat.baseColorFactor, d = result.baseColorFactor
            try require((0..<4).allSatisfy { near(c[$0],d[$0]) },"base color")
            try require(near(mat.metallicFactor,result.metallicFactor) && near(mat.roughnessFactor,result.roughnessFactor),"surface factors")
            try require(near3(mat.emissiveFactor,result.emissiveFactor),"emission")
            try require(mat.doubleSided == result.doubleSided,"sidedness")
            switch (mat.alphaMode,result.alphaMode) {
            case (.opaque,.opaque),(.blend,.blend): break
            case (.mask(let a),.mask(let b)) where near(a,b): break
            default: try require(false,"opacity mode")
            }
            try require(near(mat.clearcoatFactor,result.clearcoatFactor) && near(mat.transmissionFactor,result.transmissionFactor) &&
                        near(mat.ior,result.ior) && near(mat.subsurfaceFactor,result.subsurfaceFactor) &&
                        near(mat.anisotropy,result.anisotropy),"layered factors")
            let maps = surfaceMaps[mat.id] ?? [:]
            if maps[.normal] != nil { try require(near(mat.normalScale,result.normalScale),"normal strength") }
            if maps[.occlusion] != nil { try require(near(mat.occlusionStrength,result.occlusionStrength),"occlusion strength") }
            for slot in BlendSurface.Slot.allCases {
                let written = maps[slot] == nil ? nil : mat[keyPath:slot.path], read = result[keyPath:slot.path]
                try require((written == nil) == (read == nil),"\(slot.label) image")
                guard let written, let read else { continue }
                func hashes(_ binding: TextureBinding, _ doc: DocumentSnapshot) -> [Int:String?] {
                    var tiles = binding.udimTiles ?? [:]
                    tiles[1001] = binding.imageID
                    return tiles.mapValues { doc.images[$0]?.sha256 }
                }
                try require(hashes(written,doc) == hashes(read,copy),"\(slot.label) pixels")
                try require(BlendSurface.sampler(written).extend == BlendSurface.sampler(read).extend &&
                            written.magFilter == read.magFilter,"\(slot.label) sampling")
                for mesh in copy.meshes.values where read.uvLayerID != nil || maps[slot]?.uv != nil {
                    guard copy.objects.values.contains(where: {
                        $0.kind.meshData?.meshID == mesh.meshID && $0.kind.meshData?.materialSlots.contains(result.id) == true
                    }) else { continue }
                    let name = mesh.uvLayers.first { $0.id == read.uvLayerID }?.name
                    try require(name == maps[slot]?.uv,"\(slot.label) UV map")
                }
            }
        }
    }
}
