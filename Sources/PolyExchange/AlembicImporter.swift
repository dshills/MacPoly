import Foundation
import PolyCore
import PolyGeometry
import simd

/// Builds a scene from an Alembic file: hierarchy, meshes with their point motion, curves and cameras.
struct AlembicImporter {
    typealias Archive = AlembicArchive

    private struct Place {
        let object: ObjectID
        let parent: Int?
        let transform: Archive.Property?
        let ops: [Int]
        let inherits: Bool
        var moves: Bool { transform?.varies ?? false }
    }

    private struct Zoom { let object: ObjectID, core: Archive.Property }

    private let file: Archive
    private let name: String
    private let scale: Double
    private var snapshot: DocumentSnapshot
    private var places = [Place](), zooms = [Zoom]()
    private var warnings = [String](), omitted = [String: [String]](), order = [String]()
    /// Everything that changes, to find the length and rate of the animation.
    private var spans = [ClosedRange<Double>](), rates = [Double: Int](), keys = Set<Double>()

    /// `data` should be mapped, so that long files are not loaded. `scale` turns the file's unit into metres, because the format does not name one.
    static func importAlembic(data: Data, name: String, scale: Double = 1) throws -> ExchangeImportResult {
        guard scale.isFinite, scale > 0 else { throw ExchangeError.invalidInput("Choose a scale above zero.") }
        var importer = AlembicImporter(file: try Archive(data), name: name, scale: scale, snapshot: .makeEmpty(name: name))
        return try importer.run()
    }

    private init(file: Archive, name: String, scale: Double, snapshot: DocumentSnapshot) {
        (self.file, self.name, self.scale, self.snapshot) = (file, name, scale, snapshot)
    }

    private mutating func warn(_ text: String) { if !warnings.contains(text), warnings.count < 200 { warnings.append(text) } }

    private mutating func omit(_ what: String, _ title: String) {
        if omitted[what] == nil { order.append(what) }
        omitted[what, default: []].append(title)
    }

    private mutating func run() throws -> ExchangeImportResult {
        for child in try file.children(file.top) { try add(child, parent: nil, hidden: false, depth: 0) }
        guard !snapshot.objects.isEmpty else { throw ExchangeError.invalidInput("The Alembic file has nothing to show.") }
        try addMotion()
        for text in order { warn("\(text): \(FBXImporter.list(Set(omitted[text]!))).") }
        try snapshot.validateMeshCaches()
        let bounds = snapshot.objects.values.compactMap { object -> BoundingBox3d? in
            guard let mesh = object.kind.meshData.flatMap({ snapshot.meshes[$0.meshID] }) else { return nil }
            return mesh.bounds.transformed(by: snapshot.worldMatrix(objectID: object.id))
        }.reduce(BoundingBox3d.empty) { $0.union($1) }
        return ExchangeImportResult(snapshot: snapshot, bounds: bounds, report: .init(informationalNotes: AdditionalExchange.profile(.abc, direction: .read).notes,
            warnings: warnings.map { .init(code: "exchange.abc.import", severity: .warning, message: $0) }))
    }

    // MARK: - Objects

    private mutating func add(_ object: Archive.Object, parent: Int?, hidden: Bool, depth: Int) throws {
        try Task.checkCancellation()
        guard depth < 256 else { throw ExchangeError.invalidInput("The Alembic file is nested too deeply.") }
        let schema = object.schema
        if schema == "FaceSet" { return }
        if schema == "Points" { return omit("Particles were left out", object.name) }
        if schema == "NuPatch" { return omit("Smooth NURBS surfaces were left out. Convert them to a mesh first", object.name) }
        if schema == "Light" { return omit("Lights in Alembic files have no settings, so they were left out", object.name) }

        let own = try file.properties(object)
        if own[".instanceSource"] != nil || object.metadata["isInstance"] == "1" { return omit("Copies that only point to another object were left out", object.name) }
        let isShape = Self.shapes.contains(schema)
        var kids = try file.children(object), content = isShape ? object : nil, properties = own
        // A transform around one shape is one object here.
        if !isShape {
            let inside = kids.filter { Self.shapes.contains($0.schema) }
            if inside.count == 1 {
                content = inside[0]
                properties = try file.properties(inside[0])
                kids = try kids.filter { $0 !== inside[0] } + file.children(inside[0])
            }
        }
        let visible = [own["visible"], content === object ? nil : properties["visible"]].compactMap { $0 }
        var hidden = hidden
        for property in visible {
            if try file.numbers(property).first == 0 { hidden = true }
            if property.varies { omit("Objects do not appear or disappear over time here, so this was left out", object.name) }
        }

        let form = isShape ? [:] : try file.properties(own[".xform"])
        let ops = try file.integers(form[".ops"])
        let index = places.count
        let made = SceneObject(name: object.name.isEmpty ? "Object" : object.name, collectionID: snapshot.rootCollectionID, parentID: parent.map { places[$0].object },
                               childOrder: snapshot.objectOrder.count, viewportVisible: !hidden, renderVisible: !hidden, kind: .empty)
        places.append(Place(object: made.id, parent: parent, transform: form[".vals"], ops: ops, inherits: try file.numbers(form[".inherits"]).first != 0))
        snapshot.objects[made.id] = made
        snapshot.objectOrder.append(made.id)
        snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(made.id)
        let local = try local(index, at: nil)
        if local.sheared { omit("Slanted scale cannot be kept, so the nearest straight scale was used", made.name) }
        snapshot.objects[made.id]?.transform = local.transform
        note(form[".vals"])

        let geometry = try file.properties(properties[".geom"])
        switch content?.schema {
        case "PolyMesh"?, "SubD"?: try addMesh(geometry, isSmooth: content?.schema == "SubD", to: made.id, title: made.name)
        case "Curve"?: try addCurves(geometry, to: made.id, title: made.name)
        case "Camera"?: try addCamera(geometry, to: made.id, title: made.name)
        default: break
        }
        for child in kids { try add(child, parent: index, hidden: hidden, depth: depth + 1) }
    }

    private static let shapes: Set = ["PolyMesh", "SubD", "Curve", "Camera"]

    /// Remembers when something changes.
    private mutating func note(_ property: Archive.Property?) {
        guard let property, property.varies else { return }
        let changes = property.changes, sampling = property.sampling
        spans.append(sampling.time(changes.lowerBound)...max(sampling.time(changes.lowerBound), sampling.time(changes.upperBound)))
        if sampling.isUniform, let cycle = sampling.cycle { rates[1 / cycle, default: 0] += 1 }
        if keys.count < MotionClip.maximumFrames { for index in changes { keys.insert(sampling.time(index)) } }
    }

    // MARK: - Transforms

    private func matrix(_ place: Place, sample: Int) throws -> simd_double4x4 {
        let values = try file.numbers(place.transform, sample)
        var result = matrix_identity_double4x4, next = 0
        func take(_ count: Int) throws -> [Double] {
            guard next + count <= values.count else { throw Archive.damaged }
            defer { next += count }
            return Array(values[next..<next + count])
        }
        func turn(_ axis: SIMD3<Double>, _ degrees: Double) -> simd_double4x4 { Transform(rotation: Quatd(axis: axis, angleRadians: degrees * .pi / 180)).matrix }
        for op in place.ops {
            let step: simd_double4x4
            switch op >> 4 {
            case 0: let n = try take(3); step = Transform(scale: FBXImporter.usable([n[0], n[1], n[2]])).matrix
            case 1: let n = try take(3); step = Transform(translation: SIMD3(n[0], n[1], n[2]) * scale).matrix
            case 2: let n = try take(4); step = turn(SIMD3(n[0], n[1], n[2]).normalized() ?? [0, 1, 0], n[3])
            case 3:
                let n = try take(16)
                // The format multiplies from the left, so its rows are columns here.
                step = simd_double4x4(columns: ([n[0], n[1], n[2], n[3]], [n[4], n[5], n[6], n[7]], [n[8], n[9], n[10], n[11]], [n[12] * scale, n[13] * scale, n[14] * scale, n[15]]))
            case 4: step = turn([1, 0, 0], try take(1)[0])
            case 5: step = turn([0, 1, 0], try take(1)[0])
            case 6: step = turn([0, 0, 1], try take(1)[0])
            default: throw Archive.damaged
            }
            result = result * step
        }
        guard result.isFinite else { throw ExchangeError.invalidInput("‘\(snapshot.objects[place.object]?.name ?? "An object")’ has a place that is not valid.") }
        return result
    }

    /// The samples around a time, and how far between them it is.
    private func around(_ property: Archive.Property, _ time: Double) -> (low: Int, high: Int, share: Double) {
        let range = property.changes
        var low = range.lowerBound, high = range.upperBound
        if time <= property.sampling.time(low) { return (low, low, 0) }
        if time >= property.sampling.time(high) { return (high, high, 0) }
        while high - low > 1 { let middle = (low + high) / 2; if property.sampling.time(middle) <= time { low = middle } else { high = middle } }
        let a = property.sampling.time(low), b = property.sampling.time(high), share = b > a ? (time - a) / (b - a) : 0
        // Times are stored as fractions that are slightly off.
        if share < 1e-4 { return (low, low, 0) }
        return share > 1 - 1e-4 ? (high, high, 0) : (low, high, share)
    }

    private func own(_ index: Int, at time: Double?) throws -> simd_double4x4 {
        let place = places[index]
        guard let property = place.transform, property.count > 0 else { return matrix_identity_double4x4 }
        guard let time, property.varies else { return try matrix(place, sample: 0) }
        let (low, high, share) = around(property, time), a = try matrix(place, sample: low)
        guard share > 0 else { return a }
        let from = FBXImporter.parts(a).transform, to = FBXImporter.parts(try matrix(place, sample: high)).transform
        return Transform(translation: simd_mix(from.translation, to.translation, .init(repeating: share)), rotation: Quatd.slerp(from.rotation, to.rotation, t: share),
                         scale: simd_mix(from.scale, to.scale, .init(repeating: share))).matrix
    }

    private func world(_ index: Int, at time: Double?) throws -> simd_double4x4 {
        let own = try own(index, at: time)
        guard places[index].inherits, let parent = places[index].parent else { return own }
        return try world(parent, at: time) * own
    }

    private func local(_ index: Int, at time: Double?) throws -> (transform: Transform, sheared: Bool) {
        var matrix = try own(index, at: time)
        if !places[index].inherits, let parent = places[index].parent {
            let above = try world(parent, at: time).inverse
            if above.isFinite { matrix = above * matrix }
        }
        let parts = FBXImporter.parts(matrix)
        return (parts.transform, parts.sheared && USDSceneBuilder.slant(matrix) > 1e-3)
    }

    // MARK: - Shapes

    /// Values that belong to corners, points, faces or the whole mesh, spread over the corners.
    private func corners(_ property: Archive.Property?, width: Int, corners: [Int], counts: [Int], points: Int) throws -> (values: [Double], index: [Int])? {
        guard let property else { return nil }
        let inner = try file.properties(property), values = try file.numbers(property.kind == .compound ? inner[".vals"] : property)
        let list = property.kind == .compound ? try file.integers(inner[".indices"]) : [], count = values.count / width
        guard count > 0, list.allSatisfy({ (0..<count).contains($0) }) else { return nil }
        let number = list.isEmpty ? count : list.count, scope = property.metadata["geoScope"]
        let places: [Int]
        switch scope {
        case "con"?: places = Array(repeating: 0, count: corners.count)
        case "uni"? where number == counts.count: places = counts.indices.flatMap { Array(repeating: $0, count: counts[$0]) }
        case "vtx"? where number == points, "var"? where number == points: places = corners
        default:
            if number == corners.count { places = Array(corners.indices) } else if number == points { places = corners } else { return nil }
        }
        return (values, list.isEmpty ? places : places.map { list[$0] })
    }

    private mutating func addMesh(_ geometry: [String: Archive.Property], isSmooth: Bool, to id: ObjectID, title: String) throws {
        let points = try file.triples(geometry["P"]).map { $0 * scale }, counts = try file.integers(geometry[".faceCounts"]), corners = try file.integers(geometry[".faceIndices"])
        guard !points.isEmpty, !counts.isEmpty else { return warn("‘\(title)’ has no faces. It came in empty.") }
        var total = 0
        for count in counts where count >= 0 { total = min(1 << 40, total + count) }
        guard points.allSatisfy(\.isFinite), counts.allSatisfy({ $0 >= 0 }), total == corners.count, corners.allSatisfy(points.indices.contains) else {
            return warn("‘\(title)’ is damaged: its faces do not match its points. It came in empty.")
        }
        // Faces run the other way round here.
        var turned = [Int](), kept = [UInt32](), start = 0
        turned.reserveCapacity(corners.count)
        for count in counts {
            if count >= 3 { turned += (start..<start + count).reversed(); kept.append(UInt32(count)) }
            start += count
        }
        guard !kept.isEmpty else { return warn("‘\(title)’ has no faces. It came in empty.") }
        var shape = FBXGeometry(name: title)
        shape.points = points
        shape.counts = kept
        shape.corners = turned.map { UInt32(corners[$0]) }
        if let found = try self.corners(geometry["N"], width: 3, corners: corners, counts: counts, points: points.count) {
            shape.normals = turned.map { let i = found.index[$0] * 3, n = SIMD3(found.values[i], found.values[i + 1], found.values[i + 2]); return n.isFinite ? n : .zero }
        } else if geometry["N"] != nil, try !file.numbers(geometry["N"]).isEmpty { omit("Normals do not match the mesh and were left out", title) }
        let extra = try file.properties(geometry[".arbGeomParams"])
        func maps(_ key: String, _ property: Archive.Property) throws {
            guard let found = try self.corners(property, width: 2, corners: corners, counts: counts, points: points.count) else { return }
            // The format counts up from the bottom of the picture, MacPoly down from the top.
            shape.maps.append((property.metadata["sourceName"].flatMap { $0.isEmpty ? nil : $0 } ?? key, turned.map { SIMD2(Float(found.values[found.index[$0] * 2]), 1 - Float(found.values[found.index[$0] * 2 + 1])) }))
        }
        if let uv = geometry["uv"] { try maps("UVMap", uv) }
        for (key, property) in extra.sorted(by: { $0.key < $1.key }) {
            let inner = property.kind == .compound ? try file.properties(property)[".vals"] : property
            let extent = Int(property.metadata["podExtent"] ?? "") ?? inner?.extent ?? 1, meaning = property.metadata["interpretation"] ?? ""
            if extent == 2, shape.maps.count < 8, inner.map({ $0.type >= 9 && $0.type <= 11 }) == true { try maps(key, property) }
            if meaning == "rgb" || meaning == "rgba", let found = try self.corners(property, width: extent, corners: corners, counts: counts, points: points.count), extent >= 3 {
                shape.colors.append((key, turned.map { let i = found.index[$0] * extent; return SIMD4(Float(found.values[i]), Float(found.values[i + 1]), Float(found.values[i + 2]), extent > 3 ? Float(found.values[i + 3]) : 1) }))
            }
        }
        let built: (mesh: MeshHandle, points: [Int], notes: [String])
        do {
            guard let result = try shape.mesh(matrix: matrix_identity_double4x4, slotCount: 0) else { return warn("‘\(title)’ has only faces without any area. It came in empty.") }
            built = (result.mesh, result.points, result.notes)
        } catch let error as ExchangeError { return warn(error.localizedDescription + " It came in empty.") }
        for text in built.notes { warn(text) }
        snapshot.meshes[built.mesh.meshID] = built.mesh
        snapshot.meshNames[built.mesh.meshID] = title
        var data = MeshObjectData(meshID: built.mesh.meshID)
        if isSmooth {
            let settings = try file.properties(geometry[".userProperties"])
            func level(_ key: String, _ usual: Int) throws -> Int { min(3, max(1, try file.integers(settings[key]).first ?? usual)) }
            data.modifiers = [ModifierSpec(name: "Subdivision", kind: .subdivide(levels: try level("subdivRenderLevels", 2), viewportLevels: try level("subdivViewportLevels", 1), preserveBoundaries: true))]
            if try !file.numbers(geometry[".creaseSharpnesses"]).isEmpty { omit("Creases were left out", title) }
            if try !file.integers(geometry[".holes"]).isEmpty { omit("Hidden faces show here", title) }
        }
        snapshot.objects[id]?.kind = .mesh(data)

        guard let moving = geometry["P"], moving.varies else { return }
        guard geometry[".faceCounts"]?.varies != true, geometry[".faceIndices"]?.varies != true else {
            return omit("The faces change over time, which a mesh cannot do here. The first shape was kept", title)
        }
        let archive = file, scale = scale
        try addCache(built.mesh, moving, behind: built.points, to: id, title: title) { sample in try archive.triples(moving, sample).map { $0 * scale } }
    }

    private mutating func addCache(_ mesh: MeshHandle, _ property: Archive.Property, behind: [Int]?, to id: ObjectID, title: String, points: (Int) throws -> [SIMD3<Double>]) throws {
        let changes = property.changes
        do {
            snapshot.meshCaches[id] = try PointMotionReader.cache(mesh, name: name, behind: behind, seconds: changes.map(property.sampling.time)) { try points(changes.lowerBound + $0) }
            note(property)
        } catch { warn(try PointMotionReader.explain(error, title)) }
    }

    // MARK: - Curves

    private mutating func addCurves(_ geometry: [String: Archive.Property], to id: ObjectID, title: String) throws {
        let kind = try file.integers(geometry["curveBasisAndType"]), basis = kind.count > 2 ? kind[2] : 0, scale = scale
        let set = CurveSet(points: try file.triples(geometry["P"]).map { $0 * scale }, counts: try file.integers(geometry["nVertices"]), widths: try file.numbers(geometry["width"]).map { $0 * scale },
                           kind: kind.first == 0 ? basis == 1 ? .bezier : basis == 3 ? .catmullRom : .bSpline : .linear, isClosed: kind.count > 1 && kind[1] == 1)
        guard set.isValid else { return warn("‘\(title)’ has curves that are damaged. It came in empty.") }
        guard set.counts.count <= CurveSet.maximum else { return omit("Hair and other large groups of curves were left out", title) }
        guard geometry["nVertices"]?.varies != true else { return omit("The number of curve points changes over time, so the curves were left out", title) }
        guard let made = try snapshot.add(set, to: id, title: title) else { return omit("Curves of an unusual kind were left out", title) }
        guard let moving = geometry["P"], moving.varies else { return }
        let archive = file
        for item in made {
            try addCache(item.mesh, moving, behind: nil, to: item.object, title: title) { try CurveSet.surface(item.strand, archive.triples(moving, $0).map { $0 * scale }) }
        }
    }

    // MARK: - Cameras

    /// One sample of a lens. The file measures lenses in millimetres, but film and focus in centimetres.
    private struct Lens {
        /// Millimetres of film across the picture, with the squeeze of the lens.
        var width = 36.0, height = 24.0, squeeze = 1.0
        var focal: Double, shift = SIMD2<Double>.zero, distance = 0.05, fStop = 5.6

        /// `reach` is the meters in one unit of focus distance.
        init(_ core: [Double], reach: Double) {
            func value(_ index: Int) -> Double? { core.indices.contains(index) && core[index].isFinite ? core[index] : nil }
            func size(_ index: Int) -> Double? { value(index).flatMap { $0 > 0 ? $0 : nil } }
            focal = size(0) ?? 35
            squeeze = size(5) ?? 1
            if let film = size(1) { width = film * 10 * squeeze }
            if let film = size(3) { height = film * 10 }
            shift = SIMD2(value(2) ?? 0, value(4) ?? 0) * 10 / width
            distance = value(11).map { $0 * reach } ?? 0.05
            fStop = value(10) ?? 5.6
        }

        /// The lens that shows the same on film of another width.
        func focal(on film: Double) -> Double { min(10_000, max(1, focal * film / width)) }
    }

    /// Alembic asks for centimetres, but Blender writes the units of its scene.
    private var focusReach: Double { file.metadata["_ai_Application"]?.hasPrefix("Blender") == true ? scale : 0.01 }

    private mutating func addCamera(_ geometry: [String: Archive.Property], to id: ObjectID, title: String) throws {
        let core = try file.numbers(geometry[".core"])
        let lens = Lens(core, reach: focusReach)
        var data = CameraData(), optics = CameraOptics.standard
        if lens.width != CameraMath.horizontalSensorMM || lens.squeeze != 1 {
            (optics.sensorWidthMM, optics.sensorHeightMM, optics.squeeze) = (lens.width / lens.squeeze, lens.height, lens.squeeze)
            // An unusual sensor size keeps its field of view on a 36 mm wide frame.
            if (try? optics.validate()) == nil { optics = .standard }
        }
        data.projection = .perspective(focalLengthMM: lens.focal(on: optics.pictureWidthMM))
        if core.count >= 16 {
            if core[14].isFinite, core[15].isFinite, core[14] > 0, core[15] > core[14] {
                data.nearClip = max(1e-4, core[14] * scale)
                data.farClip = max(data.nearClip * 2, core[15] * scale)
            }
            var shifted = optics
            (shifted.shiftX, shifted.shiftY) = (lens.shift.x, lens.shift.y)
            if (try? shifted.validate()) != nil { optics = shifted } else { omit("Lens shift was left out", title) }
            // Every camera has these numbers. Untouched ones say nothing.
            if abs(core[10] - 5.6) > 1e-6 || abs(core[11] - 5) > 1e-6 {
                var focused = optics
                focused.focus = CameraFocus(isEnabled: false, distance: max(CameraFocus.distanceRange.lowerBound, lens.distance), fStop: lens.fStop)
                if (try? focused.validate()) != nil {
                    optics = focused
                    omit("Alembic does not say whether depth of field is on. Focus and f-stop came in, and blur is off", title)
                }
            }
        }
        data.optics = optics
        snapshot.objects[id]?.kind = .camera(data)
        if snapshot.renderSettings.activeCameraID == nil { snapshot.renderSettings.activeCameraID = id }
        if let property = geometry[".core"], property.varies {
            zooms.append(Zoom(object: id, core: property))
            note(property)
        }
    }

    // MARK: - Clip

    /// Whether something above an object moves.
    private func isCarried(_ index: Int) -> Bool {
        var next = places[index].parent
        while let above = next {
            if places[above].moves { return true }
            next = places[above].parent
        }
        return false
    }

    private mutating func addMotion() throws {
        let moving = places.indices.filter { places[$0].moves || !places[$0].inherits && isCarried($0) }
        guard let start = spans.map(\.lowerBound).min(), let stop = spans.map(\.upperBound).max(), stop > start else { return }
        // Programs say how many frames make a second. Otherwise the most common spacing does.
        let named = file.metadata["FramesPerTimeUnit"].flatMap(Double.init).flatMap { (1...Double(TimeClock.maxFPS)).contains($0) ? $0 : nil }
        let common = rates.filter { (0.999...Double(TimeClock.maxFPS) + 0.01).contains($0.key) }.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key
        var made: MotionClip
        do {
            made = try MotionClip(name: "Animation", rate: MotionClip.rate(named ?? common ?? 24), start: start, stop: stop, perSecond: 1, keys: keys)
        } catch let error as ExchangeError { return warn(error.localizedDescription + " Objects are where they start.") }
        guard made.samples.count * (moving.count + zooms.count) <= MotionClip.maximumSamples else { return warn("The file has too much motion to open, so objects are where they start.") }
        for index in moving {
            try Task.checkCancellation()
            let id = places[index].object
            var slanted = false
            let values = try made.samples.map { sample -> Transform in
                let value = try local(index, at: sample.time)
                slanted = slanted || value.sheared
                return value.transform
            }
            if slanted { omit("Slanted scale cannot be kept while an object moves", snapshot.objects[id]?.name ?? "") }
            made.transforms(id, values, rest: snapshot.objects[id]?.transform ?? .identity)
        }
        for zoom in zooms {
            guard let camera = snapshot.objects[zoom.object]?.kind.cameraData, case .perspective(let rest) = camera.projection else { continue }
            let film = camera.optics.pictureWidthMM
            // Focal length, shift, focus distance and f-stop.
            func values(_ index: Int) throws -> [Double] {
                let lens = Lens(try file.numbers(zoom.core, index), reach: focusReach)
                return [lens.focal(on: film), lens.shift.x, lens.shift.y, lens.distance, lens.fStop]
            }
            var lists = [[Double]](repeating: [], count: 5)
            for sample in made.samples {
                let (low, high, share) = around(zoom.core, sample.time), a = try values(low), b = share > 0 ? try values(high) : a
                for index in lists.indices { lists[index].append(a[index] + (b[index] - a[index]) * share) }
            }
            made.numbers(.cameraFocalLength(zoom.object), lists[0], rest: rest, scale: rest)
            for (channel, list) in zip([AnimatedChannel.cameraShiftX, .cameraShiftY, .cameraFocusDistance, .cameraFStop], lists.dropFirst()) {
                made.lens(zoom.object, channel, list, of: camera.optics)
            }
        }
        // A clip without keys still gives moving points their place on the timeline.
        guard !made.isEmpty || !snapshot.meshCaches.isEmpty else { return }
        made.add(to: &snapshot)
    }
}
