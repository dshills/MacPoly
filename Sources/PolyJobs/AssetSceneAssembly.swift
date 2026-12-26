import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

public extension AssetDiscovery.Plan {
    var items: [AssetDiscovery.Match] {
        placements.map(\.match) + [floor, environment].compactMap { $0 }
    }

    /// A tool can show a proposed layout and require that exact layout on apply.
    /// Scores and explanatory text do not affect the result.
    var identifier: String {
        var fields = [String(describing: floorSize)]
        for item in items {
            fields += [item.providerID, item.asset.id, item.asset.revision, item.asset.licenseURL.absoluteString]
        }
        for item in placements {
            fields += [item.request, String(describing: item.position), String(item.yawDegrees)]
        }
        return ImageResource.computeSHA256Hex((try? JSONEncoder().encode(fields)) ?? Data())
    }
}

/// Prepares one undoable edit off the main actor. Neither a partial download nor
/// an unsuccessful import changes the open document.
public struct AssetSceneAssembly: Sendable {
    public let command: DocumentCommand
    public let notes: [String]
    public let objects: [ObjectID]
    public let camera: ObjectID?

    public static func resolution(_ asset: OnlineAsset) -> Int? {
        asset.resolutions.contains(1) ? 1 : asset.defaultResolution
    }

    public static func prepare(_ plan: AssetDiscovery.Plan, into initial: DocumentSnapshot,
                               providers: [any OnlineAssetProvider] = OnlineAssets.providers,
                               store: OnlineAssetStore = .shared, download: Bool = false, frame: Bool = true,
                               progress: @escaping @Sendable (String, Double) -> Void = { _, _ in }) async throws -> Self {
        guard !initial.isReadOnly else { throw LibraryError("The project is read-only.") }
        let items = plan.items
        guard !items.isEmpty, items.count <= 18, plan.placements.count <= 16 else {
            throw LibraryError("Choose a layout with at most 16 models, a floor and an environment.")
        }
        var remaining: Int64 = 512 << 20
        var queue = [(AssetDiscovery.Match, any OnlineAssetProvider)]()
        var seen = Set<OnlineAsset>()
        for item in items where seen.insert(item.asset).inserted {
            try Task.checkCancellation()
            let asset = item.asset, size = resolution(asset)
            guard let provider = providers.first(where: { $0.id == item.providerID && $0.catalog.contains(asset) }) else {
                throw LibraryError("The catalog changed. Review the scene again.")
            }
            queue.append((item, provider))
            if await store.cached(asset, from: provider, resolution: size) != nil { continue }
            guard download else { throw LibraryError("“\(asset.name)” needs a download. Review the proposed assets before allowing downloads.") }
            var bytes = asset.byteCount(at: size)
            if bytes == 0 { bytes = try await provider.downloadSize(asset, resolution: size) }
            guard bytes > 0, bytes <= remaining else { throw LibraryError("Keep new scene downloads within 512 MiB.") }
            remaining -= bytes
        }
        var result = Builder(scene: initial, objectsLeft: min(4096, StorageLimits.default.maxObjects - initial.objects.count))
        var sources = [OnlineAsset: (AssetEntry, DocumentSnapshot)]()
        for (i, row) in queue.enumerated() {
            try Task.checkCancellation()
            let asset = row.0.asset, size = resolution(asset), count = Double(queue.count)
            let prepared: PreparedOnlineAsset
            if let cached = await store.cachedResult(asset, from: row.1, resolution: size) {
                prepared = cached
            } else {
                guard download else { throw LibraryError("A cached model was removed. Review the layout again.") }
                prepared = try await store.prepare(asset, from: row.1, resolution: size) { value in
                    progress(asset.name, (Double(i) + value) / count)
                }
            }
            guard let url = prepared.entry.url else { throw LibraryError("Couldn’t locate “\(asset.name)”.") }
            sources[asset] = (prepared.entry, try LibraryArchive.read(url))
            result.notes += prepared.warnings.map { "\(asset.name) — \($0)" }
            progress(asset.name, Double(i + 1) / count)
        }
        for part in plan.placements {
            try Task.checkCancellation()
            let asset = part.match.asset
            guard let (entry, source) = sources[asset] else { throw LibraryError("The model is missing.") }
            try result.place(entry, source, part)
        }
        if let floor = plan.floor, let (entry, source) = sources[floor.asset] {
            let id = ObjectID()
            try result.add(.addPrimitive(name: "Floor", kind: .plane(width: plan.floorSize.x, depth: plan.floorSize.y), objectID: id))
            let edit = try AssetImport(entry.target, from: source, path: source.name, method: .reuse,
                                       into: result.scene, slot: .init(objectID: id, index: 0))
            try result.add(edit.command)
            result.notes += edit.notes
            result.objects.append(id)
        }
        if let sky = plan.environment, let (entry, source) = sources[sky.asset] {
            let edit = try AssetImport(entry.target, from: source, path: source.name, method: .reuse, into: result.scene, skyOnly: true)
            try result.add(edit.command)
            result.notes += edit.notes
        }
        let camera = frame ? try result.frameModels() : nil
        try Task.checkCancellation()
        return Self(command: .batch(commands: result.commands, label: "Build Scene from Library"),
                    notes: result.notes, objects: result.objects, camera: camera)
    }

    private struct Builder {
        var scene: DocumentSnapshot
        var objectsLeft: Int
        var vertices = 4_000_000, corners = 16_000_000
        var commands = [DocumentCommand]()
        var notes = [String]()
        var objects = [ObjectID]()
        var subject = BoundingBox3d.empty

        mutating func add(_ command: DocumentCommand) throws {
            let edit = try DocumentReducer.apply(command: command, to: scene, selection: .init(), nextRevision: scene.revision).get()
            scene = edit.snapshot
            commands.append(command)
        }

        mutating func place(_ entry: AssetEntry, _ source: DocumentSnapshot, _ part: AssetDiscovery.Placement) throws {
            objectsLeft -= source.objects.count
            for object in source.objects.values {
                guard let id = object.kind.meshData?.meshID, let mesh = source.meshes[id] else { continue }
                vertices -= mesh.vertexCount
                corners -= mesh.cornerCount
            }
            guard vertices >= 0, corners >= 0, objectsLeft >= 0 else {
                throw LibraryError("Use a smaller layout. Limit the models to 4,096 objects, 4 million vertices and 16 million face corners.")
            }
            let extract = try AssetExtract(entry.target, from: source)
            let box = SceneEvaluator().evaluate(snapshot: extract.snapshot, frame: 0).sceneBounds
            guard box.isValid, extract.root != nil else { throw LibraryError("“\(entry.name)” has no visible model.") }
            let center = AssetPlacement.matrix(bounds: box, point: .zero, normal: [0, 1, 0])
            var pose = simd_double4x4(simd_quatd(angle: part.yawDegrees * .pi / 180, axis: [0, 1, 0]))
            pose.columns.3 = SIMD4(part.position, 1)
            let matrix = pose * center
            var model = source
            var method = AssetMethod.reuse
            if let finish = AssetDiscovery.finish(for: part.request, model: part.match.asset) {
                if source.materials.count == 1, var material = source.materials.values.first,
                   material.alphaMode == .opaque, material.transmissionFactor == 0 {
                    material.name = finish.name.capitalized + " · " + material.name
                    material.baseColorTexture = nil
                    material.baseColorFactor = finish.color
                    model.materials[material.id] = material
                    // A new color must never overwrite a material reused by earlier placements.
                    method = .append
                } else {
                    notes.append("Kept the original materials on \(entry.name). Set its \(finish.name) finish by hand.")
                }
            }
            let edit = try AssetImport(entry.target, from: model, path: source.name, method: method, into: scene, placement: matrix)
            guard let id = edit.objectID else { throw LibraryError("“\(entry.name)” couldn’t be placed.") }
            try add(edit.command)
            notes += edit.notes
            objects.append(id)
            subject = subject.union(box.transformed(by: matrix))
        }

        mutating func frameModels() throws -> ObjectID? {
            guard subject.isValid else { return nil }
            let span = subject.extents
            let distance = max(0.25, max(span.x * 1.13, span.y * 2.1) + span.z * 0.58)
            let eye = subject.center + SIMD3(0.15, 0.19, 1.0) * distance
            let camera = CameraData(projection: .perspective(focalLengthMM: 36), nearClip: 0.01, farClip: max(200, distance * 5))
            let object = SceneObject(id: ObjectID(), name: "Library Camera", collectionID: scene.rootCollectionID,
                                     transform: CameraMath.cameraWorldTransform(eye: eye, target: subject.center), kind: .camera(camera))
            try add(.addObject(object: object))
            try add(.setActiveCamera(object.id))
            return object.id
        }
    }
}
