import simd
import Foundation
import PolyCore
import PolyGeometry

public struct BlendSaveReport: Codable, Sendable {
    public let format: String
    public let objects: Int
    public let meshes: Int
    public let polygons: Int
    public let materials: Int
    public let errors: [String]
    public let losses: [String]
    public let notes: [String]
    public var isBlocked: Bool { !errors.isEmpty }
}

public enum BlendSave {
    public static func preflight(snapshot: DocumentSnapshot) -> BlendSaveReport {
        BlendSavePlan(snapshot).report
    }

    /// The source is immutable. No starter file, Blender process, Python,
    /// third-party assets or project scripts participate in serialization.
    @discardableResult
    public static func write(snapshot: DocumentSnapshot, to url: URL,
                             acceptLosses: Bool = false) throws -> BlendSaveReport {
        guard url.isFileURL && url.pathExtension.lowercased() == "blend" else {
            throw ExchangeError.invalidInput("Choose a new local .blend file.")
        }
        let plan = BlendSavePlan(snapshot)
        let report = plan.report
        guard !report.isBlocked else { throw ExchangeError.unsupportedFeature(report.errors.joined(separator:" ")) }
        if !acceptLosses && !report.losses.isEmpty {
            throw ExchangeError.unsupportedFeature(report.losses.joined(separator:" "))
        }
        let bytes = try BlendWriter(plan:plan).encode()
        // Reparse and rebuild the editable meshes. This catches bad offsets,
        // connectivity and geometry that collapses at Blender float precision.
        let project = try BlendProject(source:url,data:bytes)
        let check = try project.convert(acceptLosses:true)
        try BlendLimits.check(check.objects.count == report.objects && check.meshes.count == report.meshes &&
            check.materials.count == report.materials &&
            check.meshes.values.reduce(0,{ $0+$1.faceCount }) == report.polygons,
            "Blender copy failed native verification.")
        try plan.verifyPackedImages(in: check)
        var kinds = [String:ObjectKind]()
        for object in check.objects.values { kinds[object.name] = object.kind }
        for object in plan.objects {
            let saved = kinds[object.name]
            if let mesh = object.kind.meshData {
                let slots = mesh.materialSlots.map { $0.flatMap { snapshot.materials[$0]?.name } }
                let copied = saved?.meshData?.materialSlots.map { $0.flatMap { check.materials[$0]?.name } }
                try BlendLimits.check(copied == slots,"Material slot assignments changed in Blender verification.")
                let stack = saved?.meshData?.modifiers ?? []
                try BlendLimits.check(stack.map(\.name) == mesh.modifiers.map(\.name) &&
                                      stack.map(\.enabled) == mesh.modifiers.map(\.enabled),
                                      "The modifier stack changed in Blender verification.")
            }
            try BlendLimits.check((object.kind.cameraData == nil) == (saved?.cameraData == nil) &&
                                  (object.kind.lightData == nil) == (saved?.lightData == nil),
                                  "Optical object was not recovered in Blender verification.")
        }
        let active = snapshot.renderSettings.activeCameraID.flatMap { snapshot.objects[$0]?.name }
        try BlendLimits.check(active == check.renderSettings.activeCameraID.flatMap { check.objects[$0]?.name },
                              "The active Blender camera changed during verification.")
        if let motion = plan.motion {
            try motion.verify(reopened:check)
        }
        try ExchangeFiles(url).publish(bytes,overwrite:false)
        return report
    }
}

extension BlendLimits {
    static let evaluatedCorners = 16_000_000

    /// Bound each multiplication before it happens, including on imported stacks.
    static func projectedCorners(_ corners: Int, modifiers: [ModifierSpec]) -> Int? {
        var result = corners
        for modifier in modifiers where modifier.enabled {
            let factor: Int
            switch modifier.kind {
            case .subdivide(let levels,let viewport,_,_):
                guard (0...6).contains(levels), (0...6).contains(viewport ?? levels) else { return nil }
                factor = 1 << (max(levels, viewport ?? levels)*2)
            case .mirror: factor = 2
            case .array(let count,_,_,_): factor = count
            default: continue
            }
            guard factor > 0, result <= evaluatedCorners/factor else { return nil }
            result *= factor
        }
        return result
    }
}

struct BlendSavePlan {
    let doc: DocumentSnapshot
    var objects = [SceneObject]()
    var meshes = [(mesh:MeshHandle, name:String, slots:[MaterialID?])]()
    var materials = [MaterialResource]()
    var addresses = [ObjectID:Int]()
    var meshAddresses = [MeshID:Int]()
    var materialAddresses = [MaterialID:Int]()
    var slotOverrides = Set<ObjectID>()
    var needsStackSchema = false
    var packedBindings = [MaterialID:ImageID]()
    var packedImages = [ImageResource]()
    var imageAddresses = [ImageID:Int]()
    var polygons = 0
    var motion: BlendMotion?
    private var errors = Set<String>(), losses = Set<String>()
    var report: BlendSaveReport {
        .init(format:motion == nil ? "MacPoly static scene · Blender 5.3" : "MacPoly animated scene · Blender 5.3",objects:objects.count,meshes:meshes.count,
              polygons:polygons,materials:materials.count,errors:errors.sorted(),losses:losses.sorted(),notes:[
                "New scene-only file. Blender uses its own workspace and may show a library file warning.",
                "Authored polygon cages, mesh sharing and local transforms use meters and 32-bit coordinates.",
                "Perspective and orthographic cameras use horizontal fit. Native import retains the active scene camera."
              ] + (motion?.notes ?? []) + (packedImages.isEmpty ? [] : [
                  "Embedding \(packedImages.count) local sRGB image(s) in \(packedBindings.count) Principled base color material(s)."
              ]))
    }

    init(_ doc: DocumentSnapshot) {
        self.doc = doc
        guard !doc.isReadOnly, doc.repairIssues.isEmpty, doc.unknownOptionalJSON.isEmpty else {
            errors.insert("Resolve repair issues and unsupported document data before saving.")
            return
        }
        guard (1...4096).contains(doc.objects.count), doc.materials.count <= 1024,
              doc.objectOrder.count == doc.objects.count && Set(doc.objectOrder) == Set(doc.objects.keys) else {
            errors.insert("Use 1–4,096 ordered objects and up to 1,024 materials.")
            return
        }
        if !doc.skeletons.isEmpty { errors.insert("Separate rigs before saving this scene.") }
        if !doc.clips.isEmpty || doc.propertyAnimation != nil {
            do {
                motion = try BlendMotion(doc)
                losses.insert("Object curves become separate Blender actions on one timeline. Rotations use sampled quaternion components. Clip names and curve groups stay in MacPoly.")
            } catch { errors.insert(error.localizedDescription) }
        }
        if !doc.libraryLinks.isEmpty || doc.sceneLayout != nil {
            errors.insert("Use a single local scene without library links, instances or view layers.")
        }
        if !doc.sculpts.isEmpty || !doc.grooms.isEmpty || !doc.geometrySources.isEmpty {
            errors.insert("Convert generated surfaces, sculpts and grooms to explicit meshes before saving.")
        }
        if doc.sequenceTimeline != nil || doc.tracking != nil || doc.drawing != nil || doc.compositeGraph != nil ||
            !doc.shaderAOVs.isEmpty || doc.filmColor != nil || doc.calibratedLighting {
            losses.insert("Sequence, tracking, drawing, compositor, named passes and film configuration stay in MacPoly.")
        }
        losses.insert("Blender supplies workspace, environment and render defaults. Only frame dimensions and supported clip timing transfer.")
        if !doc.textBlocks.isEmpty { losses.insert("Text blocks and scripts stay in MacPoly.") }
        if doc.collections.count != 1 { losses.insert("Collections flatten into one scene collection.") }
        if !validName(doc.name) { errors.insert("Choose a scene name of 1–255 UTF-8 bytes.") }
        if let camera = doc.renderSettings.activeCameraID, doc.objects[camera]?.kind.cameraData == nil {
            errors.insert("Select an existing active camera.")
        }
        if !(4...65536).contains(doc.renderSettings.width) || !(4...65536).contains(doc.renderSettings.height) {
            errors.insert("Choose render dimensions from 4 to 65,536 pixels.")
        }
        var used = Set<String>(), meshNames = Set<String>()
        var slotsByMesh = [MeshID:[MaterialID?]](), corners = 0, instances = 0
        for id in doc.objectOrder {
            guard let object = doc.objects[id], object.id == id else { errors.insert("Invalid object identity."); continue }
            addresses[id] = 100_000+objects.count*64
            objects.append(object)
            if !validName(object.name) || !used.insert(object.name).inserted {
                errors.insert("Use distinct object names of 1–255 UTF-8 bytes.")
            }
            let t = object.transform
            if (try? t.normalized()) == nil || abs(t.translation).max() > 1e7 || abs(t.scale).max() > 1e7 {
                errors.insert("Resolve invalid or extreme object transforms.")
            }
            var parent = object.parentID, seen = Set<ObjectID>([object.id])
            while let key = parent {
                guard let item = doc.objects[key], seen.insert(key).inserted, seen.count < 256,
                      item.kind.cameraData == nil && item.kind.lightData == nil else {
                    errors.insert("Use a valid hierarchy below depth 256 with cameras and lamps as leaves.")
                    break
                }
                parent = item.parentID
            }
            if !object.constraints.isEmpty { errors.insert("Bake or remove object constraints before saving.") }
            guard let collection = doc.collections[object.collectionID], collection.viewportVisible,
                  collection.renderVisible else { errors.insert("Make all owning collections visible before saving."); continue }
            if object.locked || collection.locked { losses.insert("Editor locks are omitted.") }
            switch object.kind {
            case .empty: break
            case .camera(let camera):
                losses.insert("Camera framing and clip planes transfer. Safe-frame display and view locks stay in MacPoly.")
                let lens: Double = switch camera.projection {
                case .orthographic(let width): width
                case .perspective(let focalLengthMM): focalLengthMM
                }
                let minimum: Double = switch camera.projection {
                case .perspective: 0.1
                case .orthographic: 0.0001
                }
                if Double(Float(lens)) <= minimum || !lens.isFinite || lens > 1e6 ||
                    Float(camera.nearClip) >= Float(camera.farClip) || !(0.000001...1e6).contains(camera.nearClip) ||
                    !camera.farClip.isFinite || camera.farClip <= camera.nearClip || camera.farClip > 1e10 {
                    errors.insert("Resolve unsupported camera clipping or projection.")
                }
            case .light(let lamp):
                losses.insert("Blender lamp energy uses the source intensity number. Photometry, attenuation, spot falloff and shadows can differ.")
                switch lamp.kind {
                case .spot(let inner,let outer):
                    if !(0...89.99).contains(inner) || !(0.01...90).contains(outer) || inner > outer {
                        errors.insert("Check spot light cone angles.")
                    }
                case .area(let width,let height):
                    if !(0.000101...1e7).contains(width) || !(0.000101...1e7).contains(height) {
                        errors.insert("Check area light dimensions.")
                    }
                default: break
                }
                if let range = lamp.range, !Float(range).isFinite || Float(range) <= 0 {
                    errors.insert("Use a finite positive light range.")
                }
                if !lamp.color.isFinite || lamp.color.min() < 0 || lamp.color.max() > 1 ||
                   !(0...1e12).contains(lamp.intensity) { errors.insert("Use finite lamp energy and linear colors in 0–1.") }
            case .mesh(let data):
                guard let mesh = doc.meshes[data.meshID], mesh.meshID == data.meshID, !mesh.isReadOnlyPreview,
                      data.skinBinding == nil, data.shapeKeys.isEmpty, data.geometryGraph == nil else {
                    errors.insert("Resolve missing geometry and apply or remove skinning, shape keys and graph instances.")
                    continue
                }
                guard data.modifiers.count <= 256 else {
                    errors.insert("Limit the editable stack to 256 modifiers per object.")
                    continue
                }
                var names = Set<String>()
                for mod in data.modifiers {
                    guard validName(mod.name,limit:63), names.insert(mod.name).inserted else {
                        errors.insert("Use distinct modifier names of 1–63 UTF-8 bytes per object.")
                        break
                    }
                    switch mod.kind {
                    case .subdivide(let levels,let viewport,true,_) where
                            (0...6).contains(levels) && (0...6).contains(viewport ?? levels):
                        losses.insert("Catmull–Clark stays live. Crease, UV, boundary and limit-surface evaluation can differ.")
                    case .mirror(_,_,let tolerance,false) where (0...1).contains(tolerance):
                        needsStackSchema = true
                        losses.insert("Mirror stays live. Merge tolerances and vertex ordering can differ.")
                    case .array(let count,let offset,let rotation,let scale) where
                            (1...1000).contains(count) && rotation == .zero && scale == SIMD3(repeating: 1) &&
                            (0..<3).allSatisfy({ abs(offset[$0]) <= 1e7 }):
                        needsStackSchema = true
                    default:
                        errors.insert("Apply unsupported modifiers first. Keep boundary-preserving Catmull–Clark (0–6 levels), single-axis Mirror without bisect (tolerance 0–1) or translation-only Array (1–1,000 copies).")
                        continue
                    }
                }
                guard let projected = BlendLimits.projectedCorners(mesh.cornerCount,modifiers:data.modifiers) else {
                    errors.insert("Reduce the modifier stack below 16 million evaluated corners.")
                    continue
                }
                instances += projected
                if let existing = slotsByMesh[data.meshID] {
                    if existing.count != data.materialSlots.count ||
                       !data.materialSlots.compactMap({ $0 }).allSatisfy({ doc.materials[$0] != nil }) {
                        errors.insert("Shared meshes require the same slot count and existing materials.")
                    } else if existing != data.materialSlots {
                        slotOverrides.insert(id)
                    }
                    continue
                }
                let name = doc.meshNames[mesh.meshID] ?? object.name
                guard validName(name),meshNames.insert(name).inserted else {
                    errors.insert("Use distinct mesh names of 1–255 UTF-8 bytes.")
                    continue
                }
                corners += mesh.cornerCount
                guard corners <= 1_000_000, (3...500_000).contains(mesh.vertexCount),
                      (1...500_000).contains(mesh.faceCount), mesh.edgeCount <= mesh.cornerCount,
                      mesh.vertexCount <= mesh.cornerCount, mesh.validate().isValid else {
                    errors.insert("Use valid polygon meshes within one million total corners and 500,000 vertices per mesh.")
                    return
                }
                guard data.materialSlots.count <= 256, data.materialSlots.compactMap({$0}).allSatisfy({doc.materials[$0] != nil}),
                      mesh.faces.allSatisfy({ $0.cornerCount <= 4096 && $0.materialSlot < max(1,data.materialSlots.count) }) else {
                    errors.insert("Check face sizes, material references and slot counts.")
                    continue
                }
                if !mesh.vertices.allSatisfy({ abs($0.position.x) <= 1e7 && abs($0.position.y) <= 1e7 && abs($0.position.z) <= 1e7 }) {
                    errors.insert("Keep mesh coordinates within ten million meters.")
                }
                let uv = mesh.uvLayers
                let reserved = Set(["position","material_index","sharp_edge","sharp_face","crease_edge","uv_seam"])
                if uv.count > 8 || Set(uv.map(\.name)).count != uv.count || uv.contains(where:{
                    !validName($0.name,limit:63) || $0.name.hasPrefix(".") || reserved.contains($0.name)
                }) {
                    errors.insert("Use up to eight uniquely named UV sets. Avoid internal attribute names.")
                }
                if !mesh.colorLayers.isEmpty || mesh.vertices.contains(where:{$0.mask != 0}) ||
                    mesh.corners.contains(where:{$0.flags & ~UInt32(PG_CORNER_UV_PINNED.rawValue) != 0}) {
                    losses.insert("Unmapped flags, split normals, color layers and sculpt masks stay in MacPoly.")
                }
                polygons += mesh.faceCount
                slotsByMesh[data.meshID] = data.materialSlots
                meshAddresses[mesh.meshID] = 500_000+meshes.count*64
                meshes.append((mesh,name,data.materialSlots))
            }
        }
        if instances > BlendLimits.evaluatedCorners { errors.insert("Reduce instancing or subdivision below 16 million evaluated corners.") }
        if slotsByMesh.count != doc.meshes.count { errors.insert("Remove unreferenced meshes before saving.") }
        if !doc.materials.isEmpty {
            losses.insert("Materials retain viewport RGBA, roughness, metallic and face slots. Shader graphs, emission and rendered appearance stay in MacPoly.")
        }
        used.removeAll()
        for id in doc.materials.keys.sorted() {
            guard let material = doc.materials[id], material.id == id, validName(material.name),
                  used.insert(material.name).inserted, material.baseColorFactor.isFinite,
                  material.baseColorFactor.min() >= 0, material.baseColorFactor.max() <= 1,
                  (0...1).contains(material.roughnessFactor), (0...1).contains(material.metallicFactor) else {
                errors.insert("Check material names and viewport factors in the 0–1 range.")
                continue
            }
            materialAddresses[id] = 900_000+materials.count*64
            materials.append(material)
        }
        planPackedImages()
    }

    private mutating func planPackedImages() {
        // The unconnected Vector socket uses Blender's render UV map. Explicit
        // UV selections are representable only if all material users agree.
        guard materials.contains(where: { !$0.allTextureBindings.isEmpty }) else {
            if !doc.images.isEmpty { losses.insert("Images outside the supported base color bindings stay in MacPoly.") }
            return
        }
        var unsupportedUV = Set<MaterialID>()
        for object in objects {
            guard let mesh = object.kind.meshData, let source = doc.meshes[mesh.meshID] else { continue }
            let layers = source.uvLayers
            let render = layers.first(where: \.render) ?? layers.first(where: \.active) ?? layers.first
            for case let id? in mesh.materialSlots {
                if let selected = doc.materials[id]?.baseColorTexture?.uvLayerID, selected != render?.id {
                    unsupportedUV.insert(id)
                }
            }
        }
        var encoded = 0, decoded: UInt64 = 0
        var canonical = [String:ImageID]()
        for mat in materials {
            if mat.allTextureBindings.count > (mat.baseColorTexture == nil ? 0 : 1) {
                losses.insert("Non-base-color texture channels stay in MacPoly.")
            }
            guard let binding = mat.baseColorTexture else { continue }
            guard let image = doc.images[binding.imageID], image.id == binding.imageID, !image.isMissingOrCorrupt else {
                errors.insert("Repair the missing or damaged base color image on \(mat.name).")
                continue
            }
            let color = mat.baseColorFactor
            guard mat.shaderGraph == nil, color.x == 1, color.y == 1, color.z == 1,
                  !unsupportedUV.contains(mat.id), image.format != .hdr,
                  binding == TextureBinding(imageID:image.id,uvLayerID:binding.uvLayerID) else {
                losses.insert("Base color image on \(mat.name) stays in MacPoly. Use an untinted PNG or JPEG on the render UV map with linear repeat sampling and no node graph or UDIM tiles.")
                continue
            }
            if let existing = canonical[image.sha256], let shared = doc.images[existing],
               shared.format == image.format, shared.width == image.width, shared.height == image.height,
               existing == image.id || shared.encodedBytes == image.encodedBytes {
                imageAddresses[image.id] = imageAddresses[existing]
            } else {
                guard image.encodedBytes.count <= BlendLimits.packed - encoded,
                      let header = try? ExchangeImageValidator.validateImageHeader(data:image.encodedBytes,expectedFormat:image.format),
                      header.width == image.width, header.height == image.height,
                      header.decodedRGBABytes <= ExchangeLimits.maxDecodedTextureBytes - decoded,
                      ImageResource.computeSHA256Hex(image.encodedBytes) == image.sha256 else {
                    errors.insert("Repair the base color image or reduce the texture budget on \(mat.name).")
                    continue
                }
                encoded += image.encodedBytes.count
                decoded += header.decodedRGBABytes
                imageAddresses[image.id] = 2_000_000 + packedImages.count * 64
                canonical[image.sha256] = image.id
                packedImages.append(image)
            }
            packedBindings[mat.id] = image.id
        }
        if imageAddresses.count < doc.images.count {
            losses.insert("Images outside the supported base color bindings stay in MacPoly.")
        }
        if !packedBindings.isEmpty {
            losses.insert("Packed images feed color only. Per-pixel opacity and custom texture settings stay in MacPoly.")
        }
    }

    func verifyPackedImages(in copy: DocumentSnapshot) throws {
        try BlendLimits.check(copy.images.count == packedImages.count,"Blender image count changed.")
        for image in packedImages {
            try Task.checkCancellation()
            guard let pixels = ColorService.decodeRGBA8(data:image.encodedBytes,isSRGB:true),
                  pixels.width == image.width, pixels.height == image.height else {
                throw ExchangeError.invalidInput("Cannot decode packed base color image.")
            }
        }
        for mat in materials {
            guard let id = packedBindings[mat.id] else { continue }
            guard let result = copy.materials.values.first(where: { $0.name == mat.name }),
                  let imageID = result.baseColorTexture?.imageID,
                  let image = copy.images[imageID], image.sha256 == doc.images[id]?.sha256,
                  abs(result.metallicFactor - mat.metallicFactor) < 1e-6,
                  abs(result.roughnessFactor - mat.roughnessFactor) < 1e-6,
                  abs(result.baseColorFactor.w - mat.baseColorFactor.w) < 1e-6 else {
                throw ExchangeError.invalidInput("Blender packed color verification failed on \(mat.name).")
            }
        }
    }

    private func validName(_ name: String, limit: Int = 255) -> Bool {
        (1...limit).contains(name.utf8.count) && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}
