import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
import simd

/// Evaluated, visible geometry shared by the static exchange profiles. Keep
/// source vertex IDs within a single instance, even across hard normal seams.
struct ProfileMesh {
    static let limit = 2_000_000
    static let bytes = 128 << 20
    var points = [SIMD3<Double>]()
    var counts = [UInt32]()
    var indices = [UInt32]()
    /// One linear color for each point, or empty.
    var colors = [SIMD4<Float>]()

    static func check(_ valid: Bool, _ message: String = "Invalid geometry or exchange budget exceeded.") throws {
        if !valid { throw ExchangeError.invalidInput(message) }
    }

    func validate() throws {
        try Self.check(!points.isEmpty && points.count <= Self.limit * 2 && !counts.isEmpty &&
                       counts.count <= Self.limit && indices.count <= Self.limit * 3 &&
                       counts.allSatisfy { (3...4096).contains($0) } &&
                       counts.reduce(0, { $0 + Int($1) }) == indices.count &&
                       indices.allSatisfy { $0 < points.count } &&
                       points.allSatisfy { simd_length_squared($0) <= 1e20 })
    }

    mutating func append(_ mesh: DisplayMeshHandle, _ world: simd_double4x4) throws {
        let vertices = mesh.vertices, source = mesh.indices
        let determinant = simd_determinant(world.upperLeft3x3)
        try Self.check(determinant.isFinite && determinant != 0 && source.count % 3 == 0 &&
                       source.count <= Self.limit * 3 - indices.count)
        var remap = [UInt64: UInt32]()
        for index in source {
            try Self.check(index < vertices.count)
            let vertex = vertices[Int(index)]
            if let id = remap[vertex.vertexID] { indices.append(id) }
            else {
                let id = UInt32(points.count), p = vertex.position
                remap[vertex.vertexID] = id
                indices.append(id)
                points.append(world.transformPoint(SIMD3(Double(p.x),Double(p.y),Double(p.z))))
            }
            if indices.count % 3 == 0 {
                counts.append(3)
                if determinant < 0 { indices.swapAt(indices.count-1, indices.count-2) }
            }
        }
    }
}

public enum AdditionalExchange {
    public static func profile(_ format: ExchangeFormat, direction: ExchangeDirection) -> ExchangeProfile {
        let scope = direction == .write
            ? "Visible evaluated triangles at one frame, flattened to world space with reflected winding corrected."
            : "Geometry only. No external references are resolved. Materials, animation and authored attributes are omitted."
        if format == .fbx, direction == .write {
            return .init(format: format, direction: direction, units: "cm", axes: "Right handed, +Y up",
                         native: [.geometry, .normals, .uvSets, .colors, .skin, .morph, .instances, .hierarchy],
                         partial: [.animation, .timing, .materials, .alpha, .cameras],
                         notes: ["Binary FBX 7.4 scene with cameras, bones, skin weights, blend shapes, sampled clips, detail levels and collision for game engines. A chosen frame freezes the pose.",
                                 "Materials carry base color, normal and emission. Roughness, metal and occlusion pictures go beside the file, packed for the engine. Lights are omitted."], available: true)
        }
        if format == .fbx {
            return .init(format: format, direction: direction, units: "UnitScaleFactor", axes: "Any, converted to right handed +Y up",
                         native: [.geometry, .normals, .uvSets, .colors, .hierarchy, .skin, .morph, .instances, .compressed],
                         partial: [.animation, .timing, .materials, .alpha, .visibility, .cameras, .lights],
                         notes: ["Binary FBX 7.3 to 7.7 with hierarchy, pivots, materials, skeletons, up to eight bones for each point, shape keys, cameras, lights and one clip per animation stack with its layers blended. Curves are sampled at every frame.",
                                 "PNG and JPEG textures are read from inside the file, or from a folder you choose. Lower detail levels and engine collision meshes are skipped."])
        }
        var note: String, units = "m", axes = "Right handed, +Y up"
        var available = true, partial: Set<ExchangeCapability> = [.geometry]
        switch format {
        case .stl:
            note = "Binary output and binary or ASCII input. Facet normals are recalculated."
            units = "mm"
            partial.insert(.normals)
        case .ply:
            note = "PLY 1.0 binary little endian output and binary little endian or ASCII polygon input."
            if direction == .read {
                note += " Colors on points become a color layer."
                partial.insert(.colors)
            }
        case .abc:
            return .init(format: format, direction: direction, units: "m", axes: axes,
                         native: [.geometry, .normals, .uvSets, .hierarchy, .caches, .timing], partial: [.animation, .cameras],
                         notes: direction == .write ? ["Alembic with hierarchy, cameras and the evaluated points of every frame. A chosen frame freezes the pose. Written to disk frame by frame, so length does not matter.",
                                                       "Materials and lights are omitted. Curve objects are written as the mesh they show."]
                             : ["Alembic (Ogawa) with hierarchy, meshes, subdivision surfaces, curves and cameras. Moving points become a motion cache that plays from disk.",
                                "A mesh whose faces change over time keeps its first shape. Particles and NURBS surfaces are skipped."], available: true)
        case .svg:
            axes = "XY plane, +Y down"
            units = "mm or 96 dpi CSS px"
            note = "Front orthographic projection. Closed polygon, rect and linear paths. No styling or depth."
        case .vdb:
            partial = [.caches,.sparse,.compressed]
            available = GridBridge.available
            note = "One axis-aligned cubic density field, samples in [0,1] quantized to bytes. Configure MACPOLY_OPENVDB_PYTHON for OpenVDB."
        default:
            available = false
            note = "Use ExchangeRegistry for this profile."
        }
        return .init(format: format, direction: direction, units: units, axes: axes, partial: partial,
                     notes: format == .vdb ? [note] : [scope,note], available: available)
    }

    struct Plan {
        var report = ExchangeConversionReport()
        var mesh = ProfileMesh()
        var grid: VolumeSource?
    }

    static func plan(_ format: ExchangeFormat, _ snapshot: DocumentSnapshot,
                             _ selection: SelectionState?, _ frame: Int?, printing: STLExportOptions? = nil) -> Plan {
        let description = profile(format, direction: .write)
        var result = Plan()
        result.report.informationalNotes = description.notes
        do {
            try ProfileMesh.check(description.available, description.notes.last ?? "Profile unavailable.")
            let packet = (printing?.evaluator ?? SceneEvaluator()).evaluate(snapshot: snapshot, clipID: snapshot.renderSettings.activeClipID,
                                                   frame: frame ?? 0, quality: .full)
            result.report.warnings = packet.diagnostics.filter { $0.severity == .warning }
            let errors = packet.diagnostics.filter { $0.severity == .error }
            if !errors.isEmpty {
                result.report.errors = errors
                result.report.isBlocked = true
                return result
            }
            var included = Set(selection?.selectedObjectIDs ?? snapshot.objectOrder)
            if let selection { included = snapshot.exportScope(Set(selection.selectedObjectIDs)) }
            var materialNames = [String]()
            var flatten = format == .svg || format == .vdb
            var meshNames = [String](), cameras = [String](), lights = [String]()
            for id in snapshot.objectOrder where included.contains(id) && snapshot.effectiveRenderVisible(objectID: id) {
                guard let object = snapshot.objects[id] else { continue }
                switch object.kind {
                case .camera: cameras.append(object.name)
                case .light: lights.append(object.name)
                default: break
                }
            }
            if selection == nil, snapshot.environment.preset != .transparent { lights.append("Environment") }
            for instance in packet.instances where included.contains(instance.objectID) && instance.renderVisible {
                guard let object = snapshot.objects[instance.objectID],
                      !object.name.hasPrefix(StudioStageBuilder.objectNamePrefix),
                      let mesh = packet.meshes[instance.contentKey] else { continue }
                meshNames.append(object.name)
                let handle = mesh.meshHandle
                let hasAttributes = instance.materialSlots.contains { $0 != nil } || handle.hasCustomLayers ||
                    handle.corners.contains {
                        $0.uv.x != 0 || $0.uv.y != 0 || $0.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue) != 0 ||
                            $0.flags & UInt32(PG_CORNER_UV_PINNED.rawValue) != 0
                    }
                if hasAttributes { materialNames.append(object.name) }
                flatten = flatten || object.parentID != nil || object.transform != .identity ||
                    object.collectionID != snapshot.rootCollectionID || !object.constraints.isEmpty ||
                    object.kind.meshData?.modifiers.isEmpty == false || object.kind.meshData?.geometryGraph != nil ||
                    snapshot.geometrySources[handle.meshID] != nil || handle.cornerCount != 3 * handle.faceCount
                if instance.hasInvalidModifier || mesh.isReadOnlyPreview {
                    throw ExchangeError.invalidInput("Resolve invalid geometry or modifiers before exchange.")
                }
                if format == .vdb {
                    guard result.grid == nil, let data = object.kind.meshData, data.modifiers.isEmpty,
                          case .volume(var field) = snapshot.geometrySources[data.meshID] else {
                        throw ExchangeError.unsupportedFeature("Select one volume without modifiers.")
                    }
                    let linear = instance.worldMatrix.upperLeft3x3
                    let scale = linear.columns.0.x
                    try ProfileMesh.check(scale > 0 && linear == simd_double3x3(diagonal: SIMD3(repeating: scale)),
                                          "Volume supports translation and positive uniform scale only.")
                    field.origin = instance.worldMatrix.transformPoint(field.origin)
                    field.spacing *= scale
                    try GridBridge.validate(field)
                    result.grid = field
                } else { try result.mesh.append(mesh.displayMesh, instance.worldMatrix) }
            }
            for batch in packet.instanceBatches where included.contains(batch.prototype.objectID) &&
                batch.prototype.renderVisible && !batch.placements.isEmpty {
                if printing != nil {
                    throw ExchangeError.unsupportedFeature("Use Realize Instances before preparing a physical print.")
                }
                guard format != .vdb, let mesh = packet.meshes[batch.prototype.contentKey] else {
                    throw ExchangeError.unsupportedFeature("Realize or exclude placements before exporting this field.")
                }
                let name = snapshot.objects[batch.prototype.objectID]?.name ?? "Instances"
                meshNames.append(name)
                materialNames.append(name)
                flatten = true
                for placement in batch.placements {
                    try result.mesh.append(mesh.displayMesh, batch.prototype.worldMatrix * ProfileMesh.doubleMatrix(placement.localMatrix))
                }
            }
            try ProfileMesh.check(!meshNames.isEmpty, "No visible geometry in scope.")
            if format != .vdb { try result.mesh.validate() }
            if format == .svg { _ = try result.mesh.svg() }
            func loss(_ code: ExchangeLossCode, _ message: String, _ names: [String]) {
                if names.isEmpty { return }
                result.report.losses.append(.init(code: code, message: message, affectedEntities: names))
                result.report.requiredLossCodes.insert(code)
            }
            loss(.lighting, "Lighting and environment omitted.", lights)
            loss(.optics, "Cameras omitted.", cameras)
            loss(.materials, "Materials, alpha, textures, UVs, split normals, tangents and color attributes omitted.", materialNames)
            var extras = ExchangeRegistry.authoringResources(snapshot)
            if snapshot.propertyAnimation != nil { extras.append("Property drivers and curves") }
            if !snapshot.skeletons.isEmpty { extras.append("Skeletons and weights") }
            let morphs = included.compactMap { id -> String? in
                guard let object = snapshot.objects[id], let mesh = object.kind.meshData,
                      !mesh.shapeKeys.isEmpty || mesh.skinBinding != nil else { return nil }
                return object.name
            }.sorted()
            loss(.animation, "Skin and morph channels baked into geometry.", morphs)
            MeshMotionExport.appendLoss(snapshot, ids: Set(included), format: format.rawValue.uppercased(), frame: frame ?? 0, to: &result.report.losses)
            ParticleExport.appendLoss(snapshot, ids: Set(included), format: format.rawValue.uppercased(), frame: frame ?? 0, to: &result.report.losses)
            loss(.hierarchy, "These editing resources cannot be represented in this file.", extras)
            loss(.animation, "Animation sampled at frame \(frame ?? 0).", snapshot.clips.values.map(\.name).sorted())
            let detail = format == .svg ? " Depth is removed by front projection." :
                format == .vdb ? " Density only. Surface threshold omitted." : ""
            if flatten || meshNames.count > 1 {
                loss(.hierarchy, "Hierarchy, visibility, instances, polygon topology, deformation and authoring history flattened." + detail, meshNames)
            }
            if let printing {
                try ProfileMesh.check(printing.unitScale.isFinite && printing.unitScale > 0, "Invalid STL unit scale.")
                try ProfileMesh.check(!printing.ascii || result.mesh.counts.count <= 250_000,
                                      "Choose binary STL above 250,000 triangles.")
                result.report.informationalNotes = [description.notes[0],
                    "Printing in \(printing.ascii ? "ASCII" : "binary") STL, \(printing.unitScale) units per meter."]
            }
        } catch {
            result.report.errors.append(.init(code: "exchange.\(format.rawValue)", severity: .error,
                                              message: error.localizedDescription))
            result.report.isBlocked = true
        }
        return result
    }

    private static func alembic(_ snapshot: DocumentSnapshot, _ selection: SelectionState?, _ frame: Int?, _ expand: Bool) -> AlembicExporter {
        AlembicExporter(snapshot, selection: selection.map { Set($0.selectedObjectIDs) }, expandSelection: expand, frame: frame)
    }

    private static func fbx(_ snapshot: DocumentSnapshot, _ selection: SelectionState?, _ frame: Int?, _ expand: Bool,
                            _ convention: GameAssetConvention?, _ joins: Bool, _ eightBones: Bool) -> FBXExporter {
        FBXExporter(snapshot, options: .init(selection: selection.map { Set($0.selectedObjectIDs) }, expandSelection: expand, frame: frame,
                                             convention: convention ?? .unreal, joinsColors: joins, eightBones: eightBones))
    }

    public static func preflight(_ format: ExchangeFormat, snapshot: DocumentSnapshot, selection: SelectionState?,
                                 frame: Int?, expandObjectSelection: Bool = true, gameAssets: GameAssetConvention? = nil,
                                 joinsColors: Bool = false, eightBones: Bool = false) -> ExchangeConversionReport {
        if format == .fbx { return fbx(snapshot, selection, frame, expandObjectSelection, gameAssets, joinsColors, eightBones).report }
        if format == .abc { return alembic(snapshot, selection, frame, expandObjectSelection).report }
        return plan(format, snapshot, selection, frame).report
    }

    public static func write(_ format: ExchangeFormat, snapshot: DocumentSnapshot, to url: URL, selection: SelectionState?,
                             frame: Int?, approved: Set<ExchangeLossCode>, overwrite: Bool = false,
                             expandObjectSelection: Bool = true, gameAssets: GameAssetConvention? = nil,
                             joinsColors: Bool = false, eightBones: Bool = false) throws -> ExchangeConversionReport {
        if format == .fbx {
            var export = fbx(snapshot, selection, frame, expandObjectSelection, gameAssets, joinsColors, eightBones)
            if export.report.isBlocked { throw ExchangeError.blocked(export.report) }
            let missing = export.report.requiredLossCodes.subtracting(approved)
            if !missing.isEmpty { throw ExchangeError.unapprovedLosses(missing, export.report) }
            let output = try ExchangeFiles(url)
            try export.addSurfacePictures(folder: output.prefix)
            try output.publish(try export.scene.encoded(), resources: export.files, overwrite: overwrite)
            var report = export.report
            if !export.files.isEmpty { report.filesBeside = export.files.keys.sorted().map { output.prefix + $0 } }
            return report
        }
        if format == .abc {
            let export = alembic(snapshot, selection, frame, expandObjectSelection)
            if export.report.isBlocked { throw ExchangeError.blocked(export.report) }
            let missing = export.report.requiredLossCodes.subtracting(approved)
            if !missing.isEmpty { throw ExchangeError.unapprovedLosses(missing, export.report) }
            try export.write(to: url, overwrite: overwrite)
            return export.report
        }
        let plan = plan(format, snapshot, selection, frame)
        if plan.report.isBlocked { throw ExchangeError.blocked(plan.report) }
        let missing = plan.report.requiredLossCodes.subtracting(approved)
        if !missing.isEmpty { throw ExchangeError.unapprovedLosses(missing, plan.report) }
        let bytes: Data
        switch format {
        case .stl: bytes = try plan.mesh.stl()
        case .ply: bytes = plan.mesh.ply()
        case .svg: bytes = try plan.mesh.svg()
        case .vdb:
            guard let grid = plan.grid else { throw ExchangeError.invalidInput("Missing volume.") }
            bytes = try GridBridge.encode(grid)
        // FBX and Alembic returned above. Other formats have their own writers.
        case .fbx, .abc, .glb, .gltf, .obj, .usd, .usda, .usdc, .usdz, .spz: throw ExchangeError.unsupportedFeature(format.rawValue)
        }
        try ProfileMesh.check(!bytes.isEmpty && bytes.count <= ProfileMesh.bytes)
        try ExchangeFiles(url).publish(bytes, overwrite: overwrite)
        return plan.report
    }

    public static func read(_ format: ExchangeFormat, from url: URL, authorizedRoot: URL?, options: SceneReadOptions = .init()) throws -> ExchangeImportResult {
        let description = profile(format, direction: .read)
        try ProfileMesh.check(description.available, description.notes.last ?? "Profile unavailable.")
        // No sidecar reads. Pin the bytes before handing off to platform decoders.
        try ProfileMesh.check(url.isFileURL, "Choose a local file.")
        let root = try ExchangeRoot(url.deletingLastPathComponent().resolvingSymlinksInPath())
        let reference = url.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        if format == .abc {
            let result = try AlembicImporter.importAlembic(data: root.map(reference, relativeTo: url), name: url.deletingPathExtension().lastPathComponent, scale: options.scale)
            return options.staticOnly ? .init(snapshot: result.snapshot.withoutMotion(), bounds: result.bounds, report: result.report) : result
        }
        let bytes = try root.read(reference, relativeTo: url, maximumBytes: format == .fbx ? FBXReader.fileLimit : ProfileMesh.bytes)
        let id = MeshID(), name = url.deletingPathExtension().lastPathComponent
        if format == .fbx { return try FBXImporter.importFBX(data: bytes, name: name, options: .init(staticOnly: options.staticOnly), source: url, authorizedRoot: authorizedRoot) }
        var snapshot = DocumentSnapshot.makeEmpty(name: name)
        let mesh: MeshHandle
        if format == .vdb {
            let field = try GridBridge.decode(bytes)
            mesh = try field.generateMesh(id: id)
            snapshot.geometrySources[id] = .volume(field)
        } else {
            let geometry: ProfileMesh
            switch format {
            case .stl: geometry = try .readSTL(bytes)
            case .ply: geometry = try .readPLY(bytes)
            case .svg: geometry = try .readSVG(bytes)
            default: throw ExchangeError.unsupportedFeature(format.rawValue)
            }
            try geometry.validate()
            let shape = try MeshHandle.buildFromRaw(id: id, positions: geometry.points, faceCornerCounts: geometry.counts,
                                                    faceVertexIndices: geometry.indices).get().mesh
            mesh = geometry.colors.isEmpty ? shape
                : try shape.addingColorLayer(name: "Color", colors: geometry.indices.map { geometry.colors[Int($0)] })
        }
        let object = SceneObject(id: ObjectID(), name: name, collectionID: snapshot.rootCollectionID,
                                 parentID: nil, childOrder: 0, transform: .identity,
                                 kind: .mesh(.init(meshID: id, materialSlots: [], modifiers: [])))
        snapshot.objectOrder = [object.id]
        snapshot.objects[object.id] = object
        snapshot.collections[snapshot.rootCollectionID]?.objectIDs = [object.id]
        snapshot.meshes[id] = mesh
        snapshot.meshNames[id] = name
        snapshot.addMaterialUnderPointColors()
        return .init(snapshot: snapshot, bounds: mesh.bounds,
                     report: .init(informationalNotes: description.notes))
    }
}

extension ProfileMesh {
    static func doubleMatrix(_ value: simd_float4x4) -> simd_double4x4 {
        simd_double4x4((0..<4).map { SIMD4<Double>(value[$0]) })
    }
}
