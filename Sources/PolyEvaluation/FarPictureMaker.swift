import Foundation
import PolyCore
import PolyGeometry
import simd

/// Draws an object from several sides onto a few flat cards that stand in for it far away.
///
/// The cards are an ordinary mesh with ordinary images and become a detail level, so every engine that reads detail levels
/// reads them too. The images hold color, outline, shine and the direction of the surface, but no light, so the cards are lit like the object.
public enum FarPictureMaker {
    /// Used below a tenth of the screen height unless told otherwise.
    public static let usualCoverage = 0.1
    /// Along each side of an image point, so that outlines are smooth and fine parts do not get lost.
    private static let steps = 4
    private static let border = 4
    /// Closer points would never be seen, and more of them would only cost memory.
    static let pixelRange = 32...1024

    /// Draws the cards and makes them a detail level, as one undo step. An object that has far cards gets them drawn again.
    /// - Parameters:
    ///   - cards: Upright cards, each seen from the front and the back. Nil keeps what there is, or takes two.
    ///   - fromAbove: One more card for a camera that looks down.
    ///   - coverage: The share of the screen height below which the cards are shown.
    public static func command(for id: ObjectID, cards: Int? = nil, fromAbove: Bool? = nil, coverage: Double? = nil, in snapshot: DocumentSnapshot,
                               evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) throws -> DocumentCommand {
        guard let owner = snapshot.objects[id], owner.kind.meshData != nil else { throw PolyCoreError.invalidOperation("Select a mesh object first.") }
        if snapshot.effectiveLocked(objectID: id) { throw PolyCoreError.objectLocked(id) }
        var spec = owner.gameAsset ?? GameAssetSpec()
        let index = spec.levels.firstIndex { $0.picture != nil }, old = index.map { spec.levels[$0] }
        let below = coverage ?? old?.screenCoverage ?? usual(after: spec)
        guard below.isFinite, below > 0, below < 1 else { throw PolyCoreError.invalidOperation("Choose a size on screen above 0 and below 1.") }
        let count = cards ?? old?.picture?.cards ?? 2, above = fromAbove ?? old?.picture?.fromAbove ?? false
        guard FarPicture.cardRange.contains(count) else {
            throw PolyCoreError.invalidOperation("Choose \(FarPicture.cardRange.lowerBound) to \(FarPicture.cardRange.upperBound) cards.")
        }
        let subject = try Subject(id, in: snapshot, evaluator: evaluator), pixels = pixels(for: below)
        let made = try draw(subject, name: owner.name, cards: count, fromAbove: above, pixels: pixels, in: snapshot)
        let picture = FarPicture(cards: count, fromAbove: above, pixels: pixels, madeFrom: subject.digest)

        var commands = made.images.map { DocumentCommand.addImage(image: $0) }, material = made.material
        // The same object, mesh and material as before, so that nothing piles up and names someone gave stay.
        if let index, let before = spec.levels[index].source.objectID.flatMap({ snapshot.objects[$0] }), let data = before.kind.meshData, snapshot.meshes[data.meshID] != nil,
           !snapshot.effectiveLocked(objectID: before.id), data.modifiers.isEmpty, snapshot.objectsUsingMesh(data.meshID) == [before.id] {
            let fitted = try made.mesh(scaledBy: owner.transform.scale / before.transform.scale)
            commands.append(.replaceMesh(meshID: data.meshID, newMesh: fitted, label: "Far-Away Picture"))
            if let known = data.materialSlots.first.flatMap({ $0 }).flatMap({ snapshot.materials[$0] }), snapshot.objectsUsingMaterial(known.id) == [before.id] {
                material = material.copied(id: known.id, name: known.name)
                commands.append(.updateMaterial(material: material))
            } else {
                commands += [.createMaterial(material: material), .assignMaterial(objectID: before.id, slotIndex: 0, materialID: material.id)]
            }
            spec.levels[index].screenCoverage = below
            spec.levels[index].picture = picture
        } else {
            let mesh = try made.mesh(scaledBy: .one)
            // Beside the object, where it can be looked at. Renders leave it out.
            var place = owner.transform
            let bounds = subject.shape.mesh.bounds.transformed(by: subject.world)
            let parent = owner.parentID.map { snapshot.worldMatrix(objectID: $0) } ?? matrix_identity_double4x4
            let aside = parent.inverse * SIMD4((bounds.max.x - bounds.min.x) * 1.25 * Double((index ?? spec.levels.count) + 1), 0, 0, 0)
            place.translation += SIMD3(aside.x, aside.y, aside.z)
            let object = SceneObject(name: "\(owner.name) Far", collectionID: owner.collectionID, parentID: owner.parentID, transform: place, renderVisible: false,
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
            commands += [.createMaterial(material: material), .addObject(object: object, mesh: mesh, meshName: object.name)]
            if let index {
                spec.levels[index] = DetailLevel(id: spec.levels[index].id, source: .authored(object.id), screenCoverage: below, picture: picture)
            } else {
                spec.levels.append(DetailLevel(source: .authored(object.id), screenCoverage: below, picture: picture))
            }
        }
        commands.append(.setGameAsset(objectID: id, spec: spec))
        return .batch(commands: commands, label: "Far-Away Picture")
    }

    /// Whether the object looks different now, or gets larger on screen than its cards were drawn for.
    public static func isOutdated(_ id: ObjectID, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) -> Bool {
        guard let level = snapshot.objects[id]?.gameAsset?.levels.first(where: { $0.picture != nil }), let picture = level.picture else { return false }
        if Double(pixels(for: level.screenCoverage)) > Double(picture.pixels) * 1.5 { return true }
        guard let subject = try? Subject(id, in: snapshot, evaluator: evaluator) else { return false }
        return subject.digest != picture.madeFrom
    }

    static func usual(after spec: GameAssetSpec) -> Double {
        let last = spec.levels.last?.screenCoverage ?? 1, half = min(usualCoverage, last / 2)
        return half > spec.cullCoverage ? half : (last + spec.cullCoverage) / 2
    }

    /// Points along the longest side.
    static func pixels(for coverage: Double) -> Int {
        min(max(Int((coverage * Double(GameAssetSpec.usualScreenPixels)).rounded(.up)), pixelRange.lowerBound), pixelRange.upperBound)
    }

    // MARK: - What is drawn

    /// The object at rest, measured in meters along its own axes.
    struct Subject {
        let shape: SurfaceShape
        let world: simd_double4x4
        let stretch: SIMD3<Double>
        let materials: [Int: MaterialResource]
        /// Its own axes that point up and to the front in the world.
        let up: SIMD3<Double>, front: SIMD3<Double>
        /// Changes with anything that the cards show.
        let digest: String

        init(_ id: ObjectID, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator) throws {
            let mesh = try SurfaceWearBaker.surface(of: id, in: snapshot, evaluator: evaluator)
            guard mesh.faceCount > 0 else { throw PolyCoreError.invalidOperation("The object has no faces to draw.") }
            shape = try SurfaceShape(mesh)
            world = snapshot.worldMatrix(objectID: id)
            stretch = surfaceStretch(world)
            let slots = snapshot.objects[id]?.kind.meshData?.materialSlots ?? []
            var materials = [Int: MaterialResource]()
            for slot in shape.usedSlots where slots.indices.contains(slot) {
                materials[slot] = slots[slot].flatMap { snapshot.materials[$0] }?.withoutBakedLight
            }
            self.materials = materials
            let m = world, axes = [m.columns.0, m.columns.1, m.columns.2].map { simd_normalize(SIMD3($0.x, $0.y, $0.z)) }
            func axis(_ i: Int, _ height: Double) -> SIMD3<Double> {
                var v = SIMD3<Double>.zero
                v[i] = height < 0 ? -1 : 1
                return v
            }
            // Ties go to the first axis, so that a small turn does not decide.
            func closest(to part: Int, among choices: [Int]) -> Int {
                var best = choices[0], most = -1.0
                for i in choices {
                    let share: Double = abs(axes[i][part]) + (i == part ? 0.01 : 0)
                    if share > most { (best, most) = (i, share) }
                }
                return best
            }
            let y = closest(to: 1, among: [0, 1, 2])
            let z = closest(to: 2, among: [0, 1, 2].filter { $0 != y })
            up = axis(y, axes[y].y)
            front = axis(z, axes[z].z)
            var layers = Set(materials.values.flatMap { $0.allTextureBindings.compactMap(\.uvLayerID) })
            layers.insert(mesh.renderUVLayerID)
            let source = try SurfaceWear.source(mesh: mesh, layers: layers.intersection(mesh.uvLayers.map(\.id)),
                                                originals: shape.usedSlots.map { (slot: $0, material: materials[$0]) }, images: snapshot.images)
            let size = [stretch.x, stretch.y, stretch.z].map { String(Int((log2($0) * 50).rounded())) }
            digest = source + " \(y)\(up[y] < 0 ? "-" : "+") \(z)\(front[z] < 0 ? "-" : "+") " + size.joined(separator: " ")
        }
    }

    /// One side of a card. `right` and `up` span the picture, and `normal` looks at the viewer.
    struct View {
        let normal: SIMD3<Double>, right: SIMD3<Double>, up: SIMD3<Double>
        var low = SIMD2<Double>.zero, high = SIMD2<Double>.zero
        /// Where its picture lies in the image, in points and without the border.
        var x = 0, y = 0, width = 0, height = 0

        init(normal: SIMD3<Double>, up: SIMD3<Double>, around points: [SIMD3<Double>]) {
            (self.normal, self.up) = (normal, up)
            right = simd_cross(up, normal)
            low = SIMD2(repeating: .infinity)
            high = -low
            for p in points {
                let q = SIMD2(simd_dot(p, right), simd_dot(p, up))
                (low, high) = (simd_min(low, q), simd_max(high, q))
            }
        }

        var size: SIMD2<Double> { high - low }
    }

    struct Drawn {
        let material: MaterialResource
        let images: [ImageResource]
        let views: [View]
        let middle: SIMD3<Double>
        let stretch: SIMD3<Double>
        let imageSize: SIMD2<Int>

        /// - Parameter extra: Undoes a scale that the cards were given by hand.
        func mesh(scaledBy extra: SIMD3<Double>) throws -> MeshHandle {
            try FarPictureMaker.mesh(views, middle: middle, stretch: stretch / extra, image: imageSize)
        }
    }

    /// Two triangles for each side. They lie back to back, so a game never draws both sides of one card.
    static func mesh(_ views: [View], middle: SIMD3<Double>, stretch: SIMD3<Double>, image: SIMD2<Int>) throws -> MeshHandle {
        var points = [SIMD3<Double>](), uvs = [SIMD2<Float>]()
        for view in views {
            let base = view.normal * simd_dot(middle, view.normal)
            for (x, y) in [(0.0, 0.0), (1, 0), (1, 1), (0, 1)] {
                let p = base + view.right * (view.low.x + view.size.x * x) + view.up * (view.low.y + view.size.y * y)
                points.append(p / stretch)
                uvs.append(SIMD2(Float((Double(view.x) + Double(view.width) * x) / Double(image.x)),
                                 Float((Double(view.y) + Double(view.height) * (1 - y)) / Double(image.y))))
            }
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [UInt32](repeating: 4, count: views.count),
                                           faceVertexIndices: (0..<UInt32(points.count)).map { $0 }, cornerUVs: uvs).get().mesh
    }

    // MARK: - Drawing

    static func draw(_ subject: Subject, name: String, cards: Int, fromAbove: Bool, pixels: Int, in snapshot: DocumentSnapshot) throws -> Drawn {
        let shape = subject.shape, stretch = subject.stretch
        let points = shape.positions.map { SIMD3<Double>($0) * stretch }
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for p in points { (low, high) = (simd_min(low, p), simd_max(high, p)) }
        let side = simd_cross(subject.up, subject.front)
        var views = [View]()
        for card in 0..<cards {
            let angle = Double(card) * .pi / Double(cards), normal = subject.front * cos(angle) + side * sin(angle)
            for facing in [normal, -normal] { views.append(View(normal: facing, up: subject.up, around: points)) }
        }
        if fromAbove { views.append(View(normal: subject.up, up: -subject.front, around: points)) }
        let longest = views.map { $0.size.max() }.max() ?? 0
        guard longest > 1e-9, longest.isFinite else { throw PolyCoreError.invalidOperation("The object is too small to draw.") }
        // A flat sign shows nothing from its side.
        views.removeAll { $0.size.min() * Double(pixels) < longest }
        guard !views.isEmpty else { throw PolyCoreError.invalidOperation("The object is a thin line from every side. Use a generated level instead.") }
        let image = arrange(&views, density: Double(pixels) / longest)

        let spacing = longest / Double(pixels) / Double(steps), library = SurfaceImages(snapshot.images)
        var looks = [Int: SurfaceLook]()
        for slot in shape.usedSlots {
            var material = subject.materials[slot]
            if let sized = material, sized.realSize != nil { material = average(sized, images: snapshot.images) }
            looks[slot] = try SurfaceLook(material, slot: slot, shape: shape, layer: shape.mesh.renderUVLayerID, world: subject.world, spacing: spacing,
                                          library: library, images: snapshot.images, purpose: "draw it from afar")
        }
        let middle = (low + high) / 2
        let cards = try SurfaceShape(mesh(views, middle: middle, stretch: stretch, image: image)), tangents = try cards.tangents(cards.mesh.renderUVLayerID)
        let canvas = Canvas(image)
        for (i, view) in views.enumerated() {
            try Task.checkCancellation()
            let corner = SurfacePoint(corner: (i * 4, i * 4, i * 4), weight: SIMD3(1, 0, 0))
            let frame = SurfaceFrame(normal: cards.normal(corner), tangent: corner.mix(tangents), stretch: stretch)
            canvas.paint(view, subject: subject, points: points, looks: looks, frame: frame)
        }
        guard canvas.covered.contains(where: { $0 != 0 }) else { throw PolyCoreError.invalidOperation("Nothing of the object can be seen from outside. Its faces may point inward, or it is see-through.") }
        let made = try canvas.finish(name: "\(name) Far")
        return Drawn(material: made.material, images: made.images, views: views, middle: middle, stretch: stretch, imageSize: image)
    }

    /// From far away a pattern that keeps its size in meters is one color.
    private static func average(_ material: MaterialResource, images: [ImageID: ImageResource]) -> MaterialResource {
        var plain = material
        func mean(_ binding: TextureBinding?, srgb: Bool) -> SIMD3<Double> {
            guard let image = binding.flatMap({ images[$0.imageID] }), let small = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: srgb, width: 32, height: 32) else { return .one }
            var sum = SIMD3<Double>.zero
            for i in stride(from: 0, to: small.bytes.count, by: 4) {
                for c in 0..<3 { sum[c] += srgb ? MaterialMap.linear[Int(small.bytes[i + c])] : Double(small.bytes[i + c]) / 255 }
            }
            return sum / Double(max(1, small.bytes.count / 4))
        }
        let color = mean(material.baseColorTexture, srgb: true), finish = mean(material.metallicRoughnessTexture, srgb: false)
        plain.baseColorFactor = SIMD4(plain.baseColorFactor.x * color.x, plain.baseColorFactor.y * color.y, plain.baseColorFactor.z * color.z, plain.baseColorFactor.w)
        plain.roughnessFactor *= finish.y
        plain.metallicFactor *= finish.z
        plain.realSize = nil
        plain.baseColorTexture = nil
        plain.metallicRoughnessTexture = nil
        plain.normalTexture = nil
        return plain
    }

    /// Finds the smallest image that holds all pictures, and then uses what is left of it for sharper ones.
    static func arrange(_ views: inout [View], density: Double) -> SIMD2<Int> {
        func place(_ views: [View], _ density: Double, _ image: SIMD2<Int>) -> [View]? {
            var placed = views, x = 0, y = 0, row = 0
            for i in views.indices.sorted(by: { (views[$0].size.y, $1) > (views[$1].size.y, $0) }) {
                let width = max(1, Int((views[i].size.x * density).rounded(.up))), height = max(1, Int((views[i].size.y * density).rounded(.up)))
                if x + width + border * 2 > image.x { (x, y, row) = (0, y + row, 0) }
                guard x + width + border * 2 <= image.x, y + height + border * 2 <= image.y else { return nil }
                (placed[i].x, placed[i].y, placed[i].width, placed[i].height) = (x + border, y + border, width, height)
                x += width + border * 2
                row = max(row, height + border * 2)
            }
            return placed
        }
        var sizes = [SIMD2<Int>]()
        for w in 5...13 { for h in 5...13 { sizes.append(SIMD2(1 << w, 1 << h)) } }
        sizes.sort { (a: SIMD2<Int>, b: SIMD2<Int>) -> Bool in
            let areas = (a.x * a.y, b.x * b.y)
            return areas.0 == areas.1 ? abs(a.x - a.y) < abs(b.x - b.y) : areas.0 < areas.1
        }
        for image in sizes {
            guard var best = place(views, density, image) else { continue }
            var (enough, much) = (1.0, 2.0)
            for _ in 0..<10 {
                let middle = (enough + much) / 2
                if let sharper = place(views, density * middle, image) { (enough, best) = (middle, sharper) } else { much = middle }
            }
            views = best
            return image
        }
        // Nine pictures of 1024 points always fit.
        return sizes[sizes.count - 1]
    }

    // MARK: - Canvas

    private final class Canvas: @unchecked Sendable {
        let width: Int, height: Int
        private(set) var covered: [UInt8]
        private var color: [SIMD4<Float>], normal: [SIMD3<Float>], surface: [SIMD3<Float>], glow: [SIMD3<Float>]

        init(_ size: SIMD2<Int>) {
            (width, height) = (size.x, size.y)
            let count = width * height
            covered = [UInt8](repeating: 0, count: count)
            color = [SIMD4<Float>](repeating: .zero, count: count)
            normal = [SIMD3<Float>](repeating: SIMD3(0, 0, 1), count: count)
            surface = [SIMD3<Float>](repeating: SIMD3(1, 1, 0), count: count)
            glow = [SIMD3<Float>](repeating: .zero, count: count)
        }

        /// How much of what stands behind it a surface hides. Clear glass lets every other ray through.
        private static func opacity(_ look: SurfaceLook, _ p: SurfacePoint, _ registers: inout [MaterialIR.Register]) -> Double {
            let clear = 1 - 0.5 * min(1, max(0, look.material.transmissionFactor))
            switch look.material.alphaMode {
            case .opaque: return clear
            // Every cutoff lies at one half here.
            case .mask: return look.value(p, registers: &registers).alpha >= 0.5 ? clear : 0
            case .blend: return look.value(p, registers: &registers).alpha * clear
            }
        }

        func paint(_ view: View, subject: Subject, points: [SIMD3<Double>], looks: [Int: SurfaceLook], frame: SurfaceFrame) {
            let steps = FarPictureMaker.steps, columns = view.width * steps, rows = view.height * steps, shape = subject.shape, stretch = subject.stretch
            let scale = SIMD2(Double(columns), Double(rows)) / view.size
            let flat = points.map { p in
                SIMD3((simd_dot(p, view.right) - view.low.x) * scale.x, (view.high.y - simd_dot(p, view.up)) * scale.y, simd_dot(p, view.normal))
            }
            // Each band of rows finds the nearest surface by itself.
            var nearest = [Int32](repeating: -1, count: columns * rows)
            let band = steps * 8, bands = (rows + band - 1) / band
            let triangles = shape.triangleCorners
            let solid = looks.mapValues { look in if case .opaque = look.material.alphaMode { look.material.transmissionFactor <= 0 } else { false } }
            nearest.withUnsafeMutableBufferPointer { nearest in
                nonisolated(unsafe) let nearest = nearest
                DispatchQueue.concurrentPerform(iterations: bands) { part in
                    let first = part * band, last = min(rows, first + band)
                    var depth = [Double](repeating: -.infinity, count: columns * (last - first)), registers = [MaterialIR.Register]()
                    for t in stride(from: 0, to: triangles.count - 2, by: 3) {
                        let corner = (Int(triangles[t]), Int(triangles[t + 1]), Int(triangles[t + 2]))
                        let a = flat[corner.0], b = flat[corner.1], c = flat[corner.2]
                        let top = min(a.y, b.y, c.y), bottom = max(a.y, b.y, c.y)
                        guard bottom >= Double(first), top <= Double(last) else { continue }
                        // Rows count downward, so faces that look at the viewer have a negative area.
                        let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
                        guard abs(area) > 1e-12, let look = looks[shape.slots[corner.0]], area < 0 || look.material.doubleSided else { continue }
                        let opaque = solid[shape.slots[corner.0]] == true
                        let left = max(0, Int((min(a.x, b.x, c.x) - 0.5).rounded(.up))), right = min(columns - 1, Int((max(a.x, b.x, c.x) - 0.5).rounded(.down)))
                        guard left <= right else { continue }
                        for y in max(first, Int((top - 0.5).rounded(.up)))..<max(max(first, Int((top - 0.5).rounded(.up))), min(last, Int((bottom - 0.5).rounded(.down)) + 1)) {
                            for x in left...right {
                                let w = Self.weights(a, b, c, area, x, y)
                                guard w.min() >= 0 else { continue }
                                let z = simd_dot(w, SIMD3(a.z, b.z, c.z)), i = (y - first) * columns + x
                                guard z > depth[i] else { continue }
                                if !opaque {
                                    // An even pattern of small steps stands for a see-through surface.
                                    let step = Double(((x % 4) ^ (y % 4)) * 4 + (y % 4)) / 16 + 1 / 32
                                    guard Self.opacity(look, SurfacePoint(corner: corner, weight: w), &registers) > step else { continue }
                                }
                                depth[i] = z
                                nearest[y * columns + x] = Int32(t)
                            }
                        }
                    }
                }
            }
            let found = nearest, width = width
            covered.withUnsafeMutableBufferPointer { covered in color.withUnsafeMutableBufferPointer { color in normal.withUnsafeMutableBufferPointer { normal in
                surface.withUnsafeMutableBufferPointer { surface in glow.withUnsafeMutableBufferPointer { glow in
                    // Every iteration writes only its own row.
                    nonisolated(unsafe) let covered = covered, color = color, normal = normal, surface = surface, glow = glow
                    DispatchQueue.concurrentPerform(iterations: view.height) { row in
                        var registers = [MaterialIR.Register]()
                        for column in 0..<view.width {
                            var hits = 0.0, tone = SIMD3<Double>.zero, facing = SIMD3<Double>.zero, finish = SIMD3<Double>.zero, shine = SIMD3<Double>.zero
                            for y in row * steps..<(row + 1) * steps {
                                for x in column * steps..<(column + 1) * steps {
                                    let t = Int(found[y * columns + x])
                                    guard t >= 0 else { continue }
                                    let corner = (Int(triangles[t]), Int(triangles[t + 1]), Int(triangles[t + 2]))
                                    guard let look = looks[shape.slots[corner.0]] else { continue }
                                    let a = flat[corner.0], b = flat[corner.1], c = flat[corner.2]
                                    let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
                                    let p = SurfacePoint(corner: corner, weight: Self.weights(a, b, c, area, x, y)), v = look.value(p, registers: &registers)
                                    var paint = v.color
                                    if let tint = shape.tint {
                                        let t = p.mix(tint)
                                        paint = simd_clamp(paint * SIMD3(t.x, t.y, t.z), .zero, .one)
                                    }
                                    let direction = surfaceUnit(look.normal(p) / stretch, or: view.normal)
                                    hits += 1
                                    tone += paint
                                    facing += area < 0 ? direction : -direction
                                    finish += SIMD3(v.occlusion, v.roughness, v.metal)
                                    shine += simd_min(v.glow, SIMD3(repeating: 1e6))
                                }
                            }
                            guard hits > 0 else { continue }
                            let i = (view.y + row) * width + view.x + column
                            covered[i] = 1
                            color[i] = SIMD4<Float>(SIMD4(tone / hits, hits / Double(steps * steps)))
                            var n = frame.local(surfaceUnit(facing, or: view.normal))
                            // Smooth shading can turn away from the viewer at the outline.
                            n.z = max(n.z, 0.05)
                            normal[i] = SIMD3<Float>(simd_normalize(n))
                            surface[i] = SIMD3<Float>(finish / hits)
                            glow[i] = SIMD3<Float>(shine / hits)
                        }
                    }
                } }
            } } }
            sharpen(view)
        }

        @inline(__always) private static func weights(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, _ area: Double, _ x: Int, _ y: Int) -> SIMD3<Double> {
            let p = SIMD2(Double(x) + 0.5, Double(y) + 0.5)
            let u = ((p.x - a.x) * (c.y - a.y) - (p.y - a.y) * (c.x - a.x)) / area, v = ((b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)) / area
            return SIMD3(1 - u - v, u, v)
        }

        /// Games cut the outline where half a point is covered, which would lose railings and twigs. This moves
        /// the cut so that as much stays as the object really covers.
        private func sharpen(_ view: View) {
            var places = [Int](), total: Float = 0
            for y in view.y..<view.y + view.height {
                for i in y * width + view.x..<y * width + view.x + view.width where color[i].w > 0 {
                    places.append(i)
                    total += color[i].w
                }
            }
            guard !places.isEmpty else { return }
            let order = places.map { color[$0].w }.sorted(by: >), kept = min(order.count, max(1, Int(total.rounded())))
            let cut = min(0.7, max(0.2, order[kept - 1]))
            for i in places {
                let a = color[i].w
                color[i].w = a < cut ? 0.49 * a / cut : 0.51 + 0.49 * (a - cut) / (1 - cut)
            }
        }

        func finish(name: String) throws -> (material: MaterialResource, images: [ImageResource]) {
            var images = [ImageResource]()
            func add(_ title: String, srgb: Bool, alpha: Bool = false, _ value: (Int) -> SIMD4<UInt8>) throws -> TextureBinding {
                try Task.checkCancellation()
                let count = width * height
                var pixels = [UInt8](repeating: 0, count: count * 4), sum = SIMD4<Int>.zero, found = 0
                for i in 0..<count where covered[i] != 0 {
                    let v = value(i)
                    for c in 0..<4 { pixels[i * 4 + c] = v[c] }
                    sum &+= SIMD4(Int(v.x), Int(v.y), Int(v.z), Int(v.w))
                    found += 1
                }
                // Small versions of an image mix in what lies around the outline, so the color goes on there.
                let mean = SIMD4<UInt8>(truncatingIfNeeded: sum / max(1, found))
                for i in 0..<count where covered[i] == 0 { for c in 0..<4 { pixels[i * 4 + c] = mean[c] } }
                var around = covered
                pg_dilate_islands(&pixels, &around, UInt32(width), UInt32(height), 16)
                for i in 0..<count { pixels[i * 4 + 3] = alpha && covered[i] == 0 ? 0 : alpha ? value(i).w : 255 }
                let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: width, height: height, isSRGB: srgb, preserveAlpha: alpha).get()
                let image = ImageResource(name: "\(name) \(title).png", format: .png, width: width, height: height, encodedBytes: png)
                images.append(image)
                return TextureBinding(imageID: image.id, wrapS: .clampToEdge, wrapT: .clampToEdge)
            }
            func color(_ c: SIMD3<Float>, _ a: Float = 1) -> SIMD4<UInt8> {
                SIMD4(ColorService.linearToSRGB8(c.x), ColorService.linearToSRGB8(c.y), ColorService.linearToSRGB8(c.z), ColorService.linearToUInt8(a))
            }
            func plain(_ c: SIMD3<Float>) -> SIMD4<UInt8> { SIMD4(ColorService.linearToUInt8(c.x), ColorService.linearToUInt8(c.y), ColorService.linearToUInt8(c.z), 255) }
            var material = MaterialResource(name: name, baseColorFactor: .one, metallicFactor: 1, roughnessFactor: 1)
            material.alphaMode = .mask(cutoff: 0.5)
            material.baseColorTexture = try add("Color", srgb: true, alpha: true) { let c = self.color[$0]; return color(SIMD3(c.x, c.y, c.z), c.w) }
            let shown = covered.indices.filter { covered[$0] != 0 }
            // One finish everywhere needs no image.
            let first = surface[shown[0]]
            if shown.allSatisfy({ simd_reduce_max(abs(surface[$0] - first)) < 0.01 }), first.x > 0.99 {
                (material.roughnessFactor, material.metallicFactor) = (Double(first.y), Double(first.z))
            } else {
                material.metallicRoughnessTexture = try add("Surface", srgb: false) { plain(self.surface[$0]) }
                if shown.contains(where: { surface[$0].x < 0.99 }) { material.occlusionTexture = material.metallicRoughnessTexture }
            }
            material.normalTexture = try add("Normal", srgb: false) { plain(self.normal[$0] * 0.5 + 0.5) }
            let peak = glow.reduce(0) { max($0, $1.max()) }
            if peak > 0 {
                material.emissiveTexture = try add("Glow", srgb: true) { color(self.glow[$0] / peak) }
                material.emissiveFactor = SIMD3(repeating: Double(peak))
            }
            return (material, images)
        }
    }
}
