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
    public static func preflight(snapshot: DocumentSnapshot, editableMotion: Bool = false) -> BlendSaveReport {
        BlendSavePlan(snapshot, editableMotion:editableMotion).report
    }

    /// The source is immutable. No starter file, Blender process, Python,
    /// third-party assets or project scripts participate in serialization.
    @discardableResult
    public static func write(snapshot: DocumentSnapshot, to url: URL,
                             acceptLosses: Bool = false, editableMotion: Bool = false) throws -> BlendSaveReport {
        guard url.isFileURL && url.pathExtension.lowercased() == "blend" else {
            throw ExchangeError.invalidInput("Choose a new local .blend file.")
        }
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        guard !parent.pathComponents.contains(where: { $0.lowercased().hasSuffix(".macpoly") }) else {
            throw ExchangeError.invalidInput("Save the Blender copy outside MacPoly project packages.")
        }
        let plan = BlendSavePlan(snapshot, editableMotion:editableMotion)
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
        try plan.verifySurfaces(in:check)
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
                if case .solidify(let thickness,let offset,let rim) = mesh.modifiers.first?.kind {
                    guard stack.first?.kind == .solidify(thickness:Double(Float(thickness)),offset:offset,createRim:rim),
                          let original = snapshot.meshes[mesh.meshID], let id = saved?.meshData?.meshID,
                          let copy = check.meshes[id], BlendSolidify.sameCage(original,copy) else {
                        throw ExchangeError.invalidInput("Solidify settings or sheet changed in Blender verification.")
                    }
                }
            }
            try BlendLimits.check((object.kind.cameraData == nil) == (saved?.cameraData == nil) &&
                                  (object.kind.lightData == nil) == (saved?.lightData == nil),
                                  "Optical object was not recovered in Blender verification.")
        }
        let active = snapshot.renderSettings.activeCameraID.flatMap { snapshot.objects[$0]?.name }
        try BlendLimits.check(active == check.renderSettings.activeCameraID.flatMap { check.objects[$0]?.name },
                              "The active Blender camera changed during verification.")
        try plan.verifyCharacters(source:snapshot.withoutCompanions().settlingRigs(),reopened:check)
        try ExchangeFiles(url).publish(bytes,overwrite:false)
        return report
    }
}

extension BlendLimits {
    static let evaluatedCorners = 16_000_000

    /// Match the first whole subdivision in ModifierStackEvaluator. Only disjoint
    /// copies carry the split records to it. Check both levels written to Blender,
    /// then the MacPoly stacks where a preceding weld may be hidden. Full-quality
    /// canvas previews use the final level even with a reduced viewport level.
    fileprivate static func splitSubdivision(_ stack: [ModifierSpec]) -> ModifierSpec? {
        func first(in place: ModifierPlaces?) -> ModifierSpec? {
            for modifier in stack where modifier.enabled {
                if let place, modifier.hiddenIn?.contains(place) == true { continue }
                guard modifier.reach == nil else { return nil }
                switch modifier.kind {
                case .array, .mirror(_,false,_,false): continue
                case .subdivide(let levels,let viewport,true,_):
                    if levels > 0 || (place == nil && (viewport ?? levels) > 0) { return modifier }
                default: return nil
                }
            }
            return nil
        }
        return first(in:nil) ?? first(in:.canvas) ?? first(in:.finalRender)
    }

    /// Bound each multiplication before it happens, including on imported stacks.
    static func projectedCorners(_ corners: Int, modifiers: [ModifierSpec]) -> Int? {
        var result = corners
        for modifier in modifiers where modifier.enabled {
            let factor: Int
            switch modifier.kind {
            case .subdivide(let levels,let viewport,_,_):
                guard (0...6).contains(levels), (0...6).contains(viewport ?? levels) else { return nil }
                factor = 1 << (max(levels, viewport ?? levels)*2)
            case .solidify(_,_,let rim): factor = rim ? 6 : 2 // two skins and at most one quad per corner
            case .mirror: factor = 2
            case .array(let count,_,_,_,_): factor = count
            default: continue
            }
            guard factor > 0, result <= evaluatedCorners/factor else { return nil }
            result *= factor
        }
        return result
    }
}

struct BlendSavePlan {
    static let maximumMaterialSlots = 256

    /// The projected document. The caller's snapshot stays unchanged.
    private(set) var doc: DocumentSnapshot
    var objects = [SceneObject]()
    var meshes = [(mesh:MeshHandle, name:String, slots:[MaterialID?])]()
    var materials = [MaterialResource]()
    var addresses = [ObjectID:Int]()
    var meshAddresses = [MeshID:Int]()
    var materialAddresses = [MaterialID:Int]()
    var slotOverrides = [ObjectID:Data]()
    /// Named maps and image blocks per material slot. See BlendSurfacePlan.
    var surfaceMaps = [MaterialID:[BlendSurface.Slot:SurfaceMap]]()
    var packedImages = [PackedImage]()
    var tiledMaps = [MeshID:Set<UInt32>]()
    /// Rigs, skins, shape keys and motion after projection. See BlendProjection.
    var projection: BlendProjection?
    var armatures = [(rig:BlendArmature, object:Int, data:Int)]()
    var characters = [MeshID:BlendMeshCharacter]()
    var shapeOwners = [MeshID:ObjectID]()
    var polygons = 0
    var hasSolidify = false
    var motion: BlendMotion?
    var errors = Set<String>(), losses = Set<String>()
    var report: BlendSaveReport {
        .init(format:motion == nil ? "MacPoly static scene · Blender 5.3" : "MacPoly animated scene · Blender 5.3",objects:objects.count-(projection?.helpers.count ?? 0),meshes:meshes.count,
              polygons:polygons,materials:materials.count,errors:errors.sorted(),losses:losses.sorted(),notes:[
                "New scene-only file. Blender uses its own workspace and may show a library file warning.",
                "Authored polygon cages, mesh sharing and local transforms use meters and 32-bit coordinates.",
                "Perspective and orthographic cameras use horizontal fit. Native import retains the active scene camera."
              ] + (projection?.stack.map { ["\($0.addresses.count) editable actions on \($0.layers.count) NLA layers."] } ?? motion?.notes ?? []) + (packedImages.isEmpty ? [] : [
                  "Embedding \(packedImages.count) packed image(s) in Principled materials. Color maps use sRGB and data maps use Non-Color."
              ]))
    }

    /// The name that Blender shows for the datablock behind an action.
    func title(_ owner: BlendMotionOwner) -> String {
        switch owner {
        case .object(let id), .lens(let id), .lamp(let id): doc.objects[id]?.name ?? ""
        case .rig(let id): armatures.first { $0.rig.skeleton.id == id }?.rig.objectName ?? ""
        case .shapes(let id): doc.objects[id]?.kind.meshData.flatMap { doc.meshNames[$0.meshID] } ?? doc.objects[id]?.name ?? ""
        }
    }

    init(_ original: DocumentSnapshot, editableMotion: Bool = false) {
        var source = original
        do { source = try original.withoutCompanions().settlingRigs() } catch { errors.insert(error.localizedDescription) }
        doc = source
        guard !doc.isReadOnly, doc.repairIssues.isEmpty,
              let slotLinks = BlendSlotLinks.read(doc.unknownOptionalJSON) else {
            errors.insert("Resolve repair issues and unsupported document data before saving.")
            return
        }
        guard (1...4096).contains(doc.objects.count), doc.materials.count <= 1024,
              doc.objectOrder.count == doc.objects.count && Set(doc.objectOrder) == Set(doc.objects.keys) else {
            errors.insert("Use 1–4,096 ordered objects and up to 1,024 materials.")
            return
        }
        do {
            let projected = try BlendProjection(source, editableMotion:editableMotion)
            projection = projected
            doc = projected.doc
            losses.formUnion(projected.losses)
            motion = projected.motions.first
            if let stack = projected.stack {
                losses.insert("Editable motion uses \(stack.layers.count) NLA tracks. Blender blends rotation channels differently. Check the motion before rendering.")
            } else if motion != nil {
                losses.insert("Object curves become separate Blender actions on one timeline. Rotations use sampled quaternion components. Clip names and curve groups stay in MacPoly.")
            }
            for (i,rig) in projected.armatures.enumerated() { armatures.append((rig,3_500_000+i*64,3_000_000+i*64)) }
        } catch {
            errors.insert(error.localizedDescription)
            return
        }
        let doc = doc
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
        if !doc.referencePictures.isEmpty { losses.insert("Reference pictures stay in MacPoly.") }
        if !doc.textBlocks.isEmpty { losses.insert("Text blocks and scripts stay in MacPoly.") }
        if doc.objects.values.contains(where: { $0.gameAsset?.hasParts == true }) {
            losses.insert("Detail levels and collision shapes stay in MacPoly. Export GLB or FBX to deliver them.")
        }
        if doc.objects.values.contains(where: { $0.surfaceWear != nil }) {
            losses.insert("Wear and dirt transfer as images. Their settings stay in MacPoly.")
        }
        if !doc.bakedLightMaps.isEmpty { losses.insert("Baked light stays in MacPoly. Its UV maps transfer.") }
        if doc.hasPointLight { losses.insert("Baked light in points stays in MacPoly.") }
        if !doc.paintStacks.isEmpty { losses.insert("Paint layers transfer as flattened images. The layers stay in MacPoly.") }
        if doc.usesPhysics { losses.insert("Physics settings, joints and world stay in MacPoly. Solved keys transfer as ordinary animation.") }
        if source.usesEffects { losses.insert("Particle settings, force fields and the bonds of shattered pieces stay in MacPoly.") }
        if doc.usesVolumes { losses.insert("\(ExchangeRegistry.volumeLoss(doc)) stay in MacPoly.") }
        var solved = [ExchangeLossItem]()
        MeshMotionExport.appendLoss(source, format: "Blender files", to: &solved)
        ParticleExport.appendLoss(source, format: "Blender files", frame: nil, to: &solved)
        for loss in solved { losses.insert("\(loss.message) Affects \(loss.affectedEntities.joined(separator: ", ")).") }
        if doc.collections.count != 1 { losses.insert("Collections flatten into one scene collection.") }
        if !validName(doc.name) { errors.insert("Choose a scene name of 1–255 UTF-8 bytes.") }
        if let camera = doc.renderSettings.activeCameraID, doc.objects[camera]?.kind.cameraData == nil {
            errors.insert("Select an existing active camera.")
        }
        if !(4...65536).contains(doc.renderSettings.width) || !(4...65536).contains(doc.renderSettings.height) {
            errors.insert("Choose render dimensions from 4 to 65,536 pixels.")
        }
        var used = Set<String>(), meshNames = Set<String>()
        var restoresQuads = [MeshID:Bool]()
        // Validate ownership before projection. Animated users can receive
        // distinct projected meshes even when their source still shares one.
        var defaults = [MeshID:[MaterialID?]](), explicit = [ObjectID:Data]()
        for entry in slotLinks {
            let available = entry.defaults.map { $0.flatMap { doc.materials[$0] == nil ? nil : $0 } }
            for user in entry.users {
                guard let object = source.objects[user.id] else { continue }
                guard object.kind.meshData?.meshID == entry.mesh, let data = doc.objects[user.id]?.kind.meshData,
                      data.materialSlots.count == entry.defaults.count else {
                    losses.insert("The mesh or slot count on “\(object.name)” changed. Blender links will follow its current assignments.")
                    continue
                }
                if available != entry.defaults {
                    losses.insert("A material used as a Blender mesh default was removed. Its old binding is omitted.")
                }
                defaults[data.meshID] = available
                explicit[user.id] = Data(user.flags.utf8.map { $0 - 48 })
            }
        }
        var slotsByMesh = [MeshID:[MaterialID?]](), corners = 0, instances = 0
        let stationary = original.clips.isEmpty && original.propertyAnimation == nil && motion == nil &&
            projection?.stack == nil && original.meshCaches.isEmpty && original.skeletons.isEmpty &&
            !original.usesPhysics && !original.usesEffects
        var meshUsers = [MeshID:Int]()
        for item in original.objects.values {
            if let id = item.kind.meshData?.meshID { meshUsers[id,default:0] += 1 }
        }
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
                if lamp.shaping.reach != .everything || lamp.shaping.group != nil {
                    losses.insert("Blender files leave out which objects a light falls on, and light groups.")
                }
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
                      data.geometryGraph == nil else {
                    errors.insert("Resolve missing geometry and apply or remove graph instances.")
                    continue
                }
                guard data.modifiers.count <= 256 else {
                    errors.insert("Limit the editable stack to 256 modifiers per object.")
                    continue
                }
                if !data.vertexGroups.isEmpty { losses.insert("Vertex groups stay in MacPoly.") }
                var names = Set<String>()
                for mod in data.modifiers {
                    if mod.hiddenIn != nil { losses.insert("Modifiers show everywhere. Leaving one out of the canvas, Edit mode or final pictures stays in MacPoly.") }
                    guard validName(mod.name,limit:63), names.insert(mod.name).inserted else {
                        errors.insert("Use distinct modifier names of 1–63 UTF-8 bytes per object.")
                        break
                    }
                    switch mod.kind {
                    case .solidify(let thickness,let offset,_):
                        hasSolidify = true
                        let requirements = "Keep Solidify alone on a stationary, unweighted rectangular sheet of one or two flat quads with one UV map, unit scale, offset −1 and thickness 0.0001–0.1 m. Otherwise apply it first."
                        guard stationary, let author = original.objects[id], author.parentID == nil, author.constraints.isEmpty,
                              abs(author.transform.translation).max() <= 8, author.transform.scale == SIMD3(repeating:1),
                              let cage = author.kind.meshData, cage.modifiers == [mod], cage.vertexGroups.isEmpty,
                              cage.faceControls.isEmpty, cage.blinking == nil,
                              cage.shapeKeys.isEmpty, cage.skinBinding == nil, cage.geometryGraph == nil,
                              meshUsers[data.meshID] == 1, data.materialSlots.count <= 1,
                              mod.reach == nil, mod.hiddenIn == nil, offset == -1 else {
                            errors.insert(requirements)
                            continue
                        }
                        switch BlendSolidify.cageIssue(mesh,thickness:thickness) {
                        case .shortEdge:
                            errors.insert("Solidify requires edges at least \(BlendSolidify.minimumEdge) m long before and after rounding vertex coordinates to Blender’s Float32 precision. Widen the sheet or apply Solidify first.")
                        case .unsupported: errors.insert(requirements)
                        case nil: break
                        }
                    case .subdivide(let levels,let viewport,true,_) where
                            (0...6).contains(levels) && (0...6).contains(viewport ?? levels):
                        losses.insert("Catmull–Clark stays live. Crease, UV, boundary and limit-surface evaluation can differ.")
                    case .mirror(_,_,let tolerance,false) where (0...1).contains(tolerance):
                        losses.insert("Mirror stays live. Merge tolerances and vertex ordering can differ.")
                    case .array(let count,let offset,let rotation,let scale,let relative) where
                            (1...1000).contains(count) && rotation == .zero && scale == SIMD3(repeating: 1) &&
                            (0..<3).allSatisfy({ abs(offset[$0]) <= 1e7 && abs(relative?[$0] ?? 0) <= 1e7 }):
                        break
                    case .surface(.curve), .surface(.curveArray):
                        errors.insert("Apply Curve and curve Array modifiers first. Their result can be saved, the live link to the curve cannot.")
                    case .surface(.shape):
                        errors.insert("Apply \(mod.name) first. Its result can be saved, the live modifier cannot.")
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
                // Check every user before deduplicating mesh blocks. One subdivision
                // face per input corner is the unmerged result. A smaller count
                // means the kernel would restore quads that Blender cannot see.
                if mesh.hasQuadSplits, let sub = BlendLimits.splitSubdivision(data.modifiers) {
                    // A pose can make a concave pair usable between keys. With no
                    // attribute-only query, conservatively include all moving cages.
                    let moves = data.skinBinding?.vertexWeights.isEmpty == false ||
                        data.shapeKeys.contains { !$0.vertexDeltas.isEmpty } ||
                        source.meshCaches[id]?.isPlaying == true || source.meshMotions[id] != nil
                    if !moves && restoresQuads[data.meshID] == nil {
                        let level = mesh.preflightSubdivide(levels:1, maxTriangles:.max)
                        restoresQuads[data.meshID] = !level.isAcceptable || level.estimatedFaces < UInt64(mesh.cornerCount)
                    }
                    if moves || restoresQuads[data.meshID] == true {
                        errors.insert("Live subdivision on “\(object.name)” can restore edited quads in MacPoly. "
                            + "Blender would subdivide the triangles. Apply “\(sub.name)” before saving, "
                            + "or explicitly triangulate the mesh to keep the triangles.")
                    }
                }
                let baseline = slotsByMesh[data.meshID] ?? defaults[data.meshID] ?? data.materialSlots
                guard baseline.count == data.materialSlots.count,
                      data.materialSlots.compactMap({ $0 }).allSatisfy({ doc.materials[$0] != nil }) else {
                    errors.insert("Shared meshes require the same slot count and existing materials.")
                    continue
                }
                // An explicit OBJECT assignment remains independent even when
                // empty or equal to DATA. Native edits always take precedence.
                var flags = explicit[id] ?? Data(count:baseline.count)
                for i in baseline.indices where baseline[i] != data.materialSlots[i] { flags[i] = 1 }
                if flags.contains(1) { slotOverrides[id] = flags }
                if slotsByMesh[data.meshID] != nil { continue }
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
                guard data.materialSlots.count <= Self.maximumMaterialSlots,
                      mesh.faces.allSatisfy({ $0.cornerCount <= 4096 && $0.materialSlot < max(1,data.materialSlots.count) }) else {
                    errors.insert("Check face sizes, material references and slot counts.")
                    continue
                }
                if !mesh.vertices.allSatisfy({ abs($0.position.x) <= 1e7 && abs($0.position.y) <= 1e7 && abs($0.position.z) <= 1e7 }) {
                    errors.insert("Keep mesh coordinates within ten million meters.")
                }
                let uv = mesh.uvLayers
                let reserved = Set(["position","material_index","sharp_edge","sharp_face","crease_edge","bevel_weight_edge","uv_seam"])
                if uv.count > 8 || Set(uv.map(\.name)).count != uv.count || uv.contains(where:{
                    !validName($0.name,limit:63) || $0.name.hasPrefix(".") || reserved.contains($0.name)
                }) {
                    errors.insert("Use up to eight uniquely named UV sets. Avoid internal attribute names.")
                }
                if !mesh.colorLayers.isEmpty || mesh.vertices.contains(where:{$0.mask != 0}) ||
                    mesh.corners.contains(where:{$0.flags & ~UInt32(PG_CORNER_UV_PINNED.rawValue) != 0}) {
                    losses.insert("Unmapped flags, split normals, color layers and sculpt masks stay in MacPoly.")
                }
                if mesh.hasFaceSets { losses.insert("Sculpt face sets stay in MacPoly. Hidden faces are saved with the rest.") }
                polygons += mesh.faceCount
                slotsByMesh[data.meshID] = baseline
                meshAddresses[mesh.meshID] = 500_000+meshes.count*64
                meshes.append((mesh,name,baseline))
                if data.skinBinding != nil || !data.shapeKeys.isEmpty {
                    let rig = data.skinBinding.flatMap { skin in armatures.first { $0.rig.skeleton.id == skin.skeletonID }?.rig }
                    characters[mesh.meshID] = .init(skin:data.skinBinding,armature:rig,shapes:data.shapeKeys,
                                                    animated:motion?.channels[.shapes(id)] != nil)
                    shapeOwners[mesh.meshID] = id
                }
            }
        }
        if instances > BlendLimits.evaluatedCorners { errors.insert("Reduce instancing or subdivision below 16 million evaluated corners.") }
        if slotsByMesh.count != doc.meshes.count { errors.insert("Remove unreferenced meshes before saving.") }
        if !doc.materials.isEmpty {
            losses.insert("Materials become Principled node trees. Blender's lighting model can render them differently.")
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
            let (surface,loss) = BlendSurface.resolve(material)
            if let loss { losses.insert(loss) }
            losses.formUnion(BlendSurface.losses(surface))
            guard surface.emissiveFactor.isFinite, surface.emissiveFactor.min() >= 0, surface.emissiveFactor.max() <= 1e6,
                  surface.normalScale.isFinite, (0...1000).contains(surface.normalScale),
                  (0...1).contains(surface.occlusionStrength), (1...3).contains(surface.ior) else {
                errors.insert("Check emission, normal, occlusion and IOR values on \(material.name).")
                continue
            }
            materialAddresses[id] = 900_000+materials.count*64
            materials.append(surface)
        }
        planSurfaces()
    }

    private func validName(_ name: String, limit: Int = 255) -> Bool {
        (1...limit).contains(name.utf8.count) && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}

private extension BlendSolidify {
    static func sameCage(_ original: MeshHandle, _ copy: MeshHandle) -> Bool {
        defer { withExtendedLifetime((original,copy)) {} }
        guard original.uvLayers.map(\.name) == copy.uvLayers.map(\.name),
              original.faces.map(\.materialSlot) == copy.faces.map(\.materialSlot),
              original.vertexCount == copy.vertexCount, original.cornerCount == copy.cornerCount else { return false }
        var ids = [UInt64:UInt64]()
        for (a,b) in zip(original.vertices,copy.vertices) {
            let p = a.position, q = b.position
            guard SIMD3(Float(p.x),Float(p.y),Float(p.z)) == SIMD3(Float(q.x),Float(q.y),Float(q.z)) else { return false }
            ids[a.id] = b.id
        }
        return zip(original.corners,copy.corners).allSatisfy { a,b in
            ids[a.vertexID] == b.vertexID && a.uv.x == b.uv.x && abs(a.uv.y-b.uv.y) <= 1e-6
        }
    }
}
