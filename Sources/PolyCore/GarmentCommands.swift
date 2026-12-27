import Foundation
import simd

public extension DocumentSnapshot {
    /// The clothes that follow the same armature as this figure, from the innermost to the outermost.
    func garments(on id: ObjectID) -> [ObjectID] {
        guard let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID else { return [] }
        return objectOrder.filter { objects[$0]?.garment != nil && objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig }
            .sorted { objects[$0]!.garment!.kind.layer < objects[$1]!.garment!.kind.layer }
    }

    /// The figure that wears this piece.
    func wearer(ofGarment id: ObjectID) -> ObjectID? {
        guard objects[id]?.garment != nil, let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID else { return nil }
        return wearer(following: rig)
    }

    /// What a figure wears, as recipes, with the colors that the clothes have now.
    func wardrobe(on id: ObjectID) -> [Garment] {
        garments(on: id).compactMap { piece in
            guard var garment = objects[piece]?.garment else { return nil }
            func color(_ slot: Int) -> SIMD3<Double>? {
                guard let slots = objects[piece]?.kind.meshData?.materialSlots, slots.indices.contains(slot), let cloth = slots[slot].flatMap({ materials[$0] }), cloth.baseColorTexture == nil else { return nil }
                let tint = cloth.baseColorFactor
                return [tint.x, tint.y, tint.z]
            }
            garment.color = color(0) ?? garment.color
            garment.trim = color(1) ?? garment.trim
            return garment
        }
    }

    /// Dresses a figure in exactly these pieces, in one undo step. A piece of a kind that it wears already takes the place of the old one,
    /// everything else comes off. `triangles` is a limit for all pieces together. The body under the clothes is left out, and comes back when they do.
    /// A footwear change or reapplication keeps a shaped shirt. Use refit to cut it again from the body.
    func dressCommand(_ pieces: [Garment], on wearer: ObjectID, triangles: Int? = nil, label: String? = nil, refit: Bool = false) throws -> (command: DocumentCommand, pieces: [(kind: Garment.Kind, id: ObjectID, triangles: Int)]) {
        // A figure stands on its block heels, and back on the floor without them. The clothes are cut to fit the feet as they stand then.
        let heels = heelsCommand(for: pieces, on: wearer)
        var keep: ObjectID?
        if !refit, triangles == nil, pieces.contains(where: { $0.kind == .shirt }) {
            // Trousers can be cropped by boots. A shirt does not depend on footwear,
            // but a jacket, gloves or another cut can change the cloth and hidden skin.
            let worn = wardrobe(on: wearer).filter { $0.kind != .boots }
            if worn == pieces.filter({ $0.kind != .boots }).sorted(by: { $0.kind.layer < $1.kind.layer }),
               let shirt = garments(on: wearer).first(where: { objects[$0]?.garment?.kind == .shirt }),
               // Compare before moving the feet. A generated shirt must still be cut
               // for the new stance so it remains recognizable on a later reimport.
               heels == nil || !garmentsAsMade(on: wearer).contains(shirt) {
                keep = shirt
            }
        }
        if let heels {
            let raised = try DocumentReducer.apply(command: heels, to: self, selection: .init()).get().snapshot, made = try raised.dressing(pieces, on: wearer, triangles: triangles, label: label, keeping: keep)
            return (.batch(commands: [heels, made.command], label: made.command.undoLabel), made.pieces)
        }
        return try dressing(pieces, on: wearer, triangles: triangles, label: label, keeping: keep)
    }

    private func dressing(_ pieces: [Garment], on wearer: ObjectID, triangles: Int?, label: String?, keeping: ObjectID?) throws -> (command: DocumentCommand, pieces: [(kind: Garment.Kind, id: ObjectID, triangles: Int)]) {
        guard let figure = objects[wearer], let data = figure.kind.meshData, let body = meshes[data.meshID] else { throw PolyCoreError.invalidOperation("Choose a character to dress.") }
        guard let binding = data.skinBinding, let rig = skeletons[binding.skeletonID] else {
            throw PolyCoreError.invalidOperation("“\(figure.name)” follows no armature. Clothes need a character with bones.")
        }
        guard Set(pieces.map(\.kind)).count == pieces.count else { throw PolyCoreError.invalidOperation("Choose each piece of clothing once.") }
        let world = matrix(of: wearer, asSeenBy: rig), locks = hair(on: wearer), drawn = locks.filter { objects[$0]?.hair?.layers != nil }, hasHat = pieces.contains { $0.kind == .hat }
        var skulls: (before: HairHead, after: HairHead)?
        if !drawn.isEmpty {
            let before = try dressedHead(of: wearer)
            var after = before
            after.hasHat = hasHat
            skulls = (before, after)
        }
        let redrawn = try drawn.filter { id in try skulls.map { try isAsDrawn(id, on: $0.before) } ?? false }
        // Hair as it lies in the space of the figure.
        let strands = !hasHat ? [] : try locks.map { id -> [(id: UInt64, place: SIMD3<Double>)] in
            let into = world.inverse * matrix(of: id, asSeenBy: rig)
            if redrawn.contains(id), let head = skulls?.after, let style = objects[id]?.hair {
                // Drawn hair lies flat under the hat, which then fits closer.
                return try style.make(on: head, meshID: MeshID()).mesh.vertices.map { ($0.id, SIMD3(pgVec3d: $0.position)) }
            }
            return (objects[id]?.kind.meshData).flatMap { meshes[$0.meshID] }?.vertices.map { ($0.id, into.transformPoint(SIMD3(pgVec3d: $0.position))) } ?? []
        }
        let form = try FittingBody(body, binding: binding, rig: rig, world: world, skull: hasHat ? hairHead(of: wearer) : nil, hair: strands.flatMap { $0.map(\.place) }, slots: body.faces.map(\.materialSlot))
        let old = Dictionary(garments(on: wearer).map { (objects[$0]!.garment!.kind, $0) }) { a, _ in a }
        var commands = [DocumentCommand](), result = [(kind: Garment.Kind, id: ObjectID, triangles: Int)](), worn = [FittedGarment](), created = [(MaterialID, Bool)]()
        let gone = garments(on: wearer).filter { id in !pieces.contains { old[$0.kind] == id } }
        if !gone.isEmpty { commands.append(.deleteObjects(objectIDs: gone, keepChildren: true)) }
        var names = Set(objects.values.filter { !gone.contains($0.id) }.map { $0.name.lowercased() })
        let pieces = pieces.sorted { $0.kind.layer < $1.kind.layer }
        for piece in pieces { worn.append(try piece.fitted(to: form, over: worn)) }
        let under = CoveredBody(form, slots: body.faces.map(\.materialSlot), pieces: pieces)
        var fits = [FittedGarment](), colorSlots = [[UInt32]]()
        for (order, piece) in pieces.enumerated() {
            var fit = worn[order]
            fit.end(under: Array(pieces[(order + 1)...]), on: form, depth: form.height * (piece.kind == .shirt ? 0.005 : 0.010))
            // Skin that ends under the cloth keeps the materials of the body.
            let skin = under.skin[order], colors = Set(skin?.slots ?? []).sorted()
            if let skin {
                let base = fit.points.count
                fit.points += skin.points
                fit.pulls += skin.pulls
                fit.faces += skin.faces.map { $0.map { $0 + base } }
                fit.slots += skin.slots.map { UInt32(piece.tints.count + colors.firstIndex(of: $0)!) }
            }
            fit.tidy(form.height)
            fit.splitBentFaces()
            if skin != nil { fit.separateSkinFans(firstSlot: UInt32(piece.tints.count)) }
            fits.append(fit)
            colorSlots.append(colors)
        }
        // Clothes on a drawn figure are drawn as well.
        let isDrawn = AnimeFigure.isDrawn(figure, in: self)
        var keptShirt: MeshHandle?
        let limits = try Self.limit(&fits, to: triangles, pieces: pieces, rig: rig, world: world, title: figure.name)
        for (order, var piece) in pieces.enumerated() {
            piece.triangles = limits[order]
            let before = old[piece.kind].flatMap { objects[$0] }, id = before?.id ?? ObjectID(), title = "\(figure.name) \(piece.kind.title)"
            // The heel command has already carried this mesh and its weights into place.
            if id == keeping, let mesh = before?.kind.meshData.flatMap({ meshes[$0.meshID] }),
               piece.triangles.map({ mesh.triangleCount <= $0 }) ?? true {
                keptShirt = mesh
                result.append((piece.kind, id, mesh.triangleCount))
                continue
            }
            let fit = fits[order], colors = colorSlots[order]
            let mesh = try fit.mesh(id: before?.kind.meshData?.meshID ?? MeshID(), smooth: body.faceCount > 4000)
            // Behind its own colors come those of the skin that is left, which are never changed here.
            var slots = Array((before?.kind.meshData?.materialSlots ?? []).prefix(before?.garment?.tints.count ?? 2))
            for (i, (part, color)) in piece.tints.enumerated() {
                let tint = SIMD4(color.x, color.y, color.z, 1)
                if slots.indices.contains(i), var known = slots[i].flatMap({ materials[$0] }), known.baseColorTexture == nil {
                    guard known.baseColorFactor != tint else { continue }
                    known.baseColorFactor = tint
                    commands.append(.updateMaterial(material: known))
                } else {
                    var new = MaterialResource(name: part.map { "\(title) \($0)" } ?? title, baseColorFactor: tint, metallicFactor: 0, roughnessFactor: 0.85)
                    if slots.indices.contains(i), let known = slots[i].flatMap({ materials[$0] }) {
                        // Only the picture gives way to the color. The look stays as somebody set it.
                        new.anime = known.anime
                    } else if isDrawn { new.anime = AnimeLook(piece.kind == .boots ? .leather : .cloth) }
                    commands.append(.createMaterial(material: new))
                    // A color that came with the clothes, not one that somebody chose.
                    let usual = [Garment(piece.kind)] + Outfit.allCases.flatMap(\.pieces).filter { $0.kind == piece.kind }
                    created.append((new.id, usual.contains { $0.tints.count > i && $0.tints[i].color == color }))
                    if slots.indices.contains(i) { slots[i] = new.id } else { slots.append(new.id) }
                }
            }
            slots = slots.prefix(piece.tints.count) + colors.map { data.materialSlots.indices.contains(Int($0)) ? data.materialSlots[Int($0)] : nil }
            if before != nil {
                commands.append(.replaceMesh(meshID: mesh.meshID, newMesh: mesh, label: "Fit Clothes"))
                if slots != before?.kind.meshData?.materialSlots { for (i, slot) in slots.enumerated() { commands.append(.assignMaterial(objectID: id, slotIndex: i, materialID: slot)) } }
            } else {
                let name = names.contains(title.lowercased()) ? (2...).lazy.map { "\(title) \($0)" }.first { !names.contains($0.lowercased()) } ?? title : title
                names.insert(name.lowercased())
                // It hangs from the figure, so that it goes along when the figure is moved, copied or deleted.
                commands.append(.addObject(object: SceneObject(id: id, name: name, collectionID: figure.collectionID, parentID: wearer, childOrder: objectOrder.count + order, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: slots))), mesh: mesh, meshName: name))
            }
            let pulls = Dictionary(uniqueKeysWithValues: zip(mesh.vertices.map(\.id), fit.pulls))
            commands += [.bindMeshToSkeleton(objectID: id, binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: pulls, useDualQuaternion: binding.useDualQuaternion)), .setGarment(objectID: id, piece)]
            result.append((piece.kind, id, fit.triangleCount))
        }
        commands += hiding(form.whole(under.points), beside: form.whole(under.rim), on: wearer, data)
        // Hair inside a hat is left out as well.
        let line = hasHat ? form.skull.map(HatLine.init) : nil
        var heads: (before: HairHead, after: HairHead)?
        if locks.contains(where: { !drawn.contains($0) && objects[$0]?.hair?.reachesShoulders == true }) {
            let before = try dressedHead(of: wearer)
            var after = before
            after.clothes = try zip(pieces, fits).filter { $0.0.kind != .hat }.map { piece, fit in
                if piece.kind == .shirt, let keptShirt, let keeping {
                    let place = world.inverse * matrix(of: keeping, asSeenBy: rig)
                    return try keptShirt.closedForHair(at: place.inverse.transformPoint(after.place.transformPoint(.zero))).makeSurfaceIndex(targetToSource: place).get()
                }
                return try fit.mesh(id: MeshID(), smooth: false).closedForHair(at: after.place.transformPoint(.zero)).makeSurfaceIndex().get()
            }
            heads = (before, after)
        }
        for (i, id) in locks.enumerated() {
            guard let data = objects[id]?.kind.meshData, !redrawn.contains(id) else { continue }
            if let heads, !drawn.contains(id) { commands += try layingHair(id, from: heads.before, to: heads.after) }
            var inside = Set(line.map { line in strands[i].filter { line.height($0.place) > form.height * 0.012 }.map(\.id) } ?? [])
            if let line, let hat = worn.last, let mesh = meshes[data.meshID] { inside.formUnion(line.looseEnds(strands[i], of: mesh, hidden: inside, below: hat.points)) }
            commands += hiding(inside, on: id, data)
        }
        let step = label ?? (pieces.isEmpty ? "Take Off Clothes" : "Dress \(figure.name)")
        commands += try layingStraps(on: wearer, after: commands)
        if var shared = palette, !created.isEmpty {
            // New clothes take the colors of the project, unless they were given their own.
            var scene = try DocumentReducer.apply(command: .batch(commands: commands, label: step), to: self, selection: .init()).get().snapshot
            scene.revision = revision
            for (id, adopts) in created { if let material = scene.materials[id] { shared.join(material, owner: figure.name, adopts: adopts) } }
            return (.applyLibrary(LibraryTransition(before: self, after: try scene.applying(shared).drawingAgain(redrawn, on: wearer), label: step)), result)
        }
        if !redrawn.isEmpty {
            var scene = try DocumentReducer.apply(command: .batch(commands: commands, label: step), to: self, selection: .init()).get().snapshot
            scene.revision = revision
            return (.applyLibrary(LibraryTransition(before: self, after: try scene.drawingAgain(redrawn, on: wearer), label: step)), result)
        }
        return (.batch(commands: commands, label: step), result)
    }

    /// Takes triangles away until all pieces together keep to the limit, or each keeps to its own. Gives back what each piece may have.
    private static func limit(_ fits: inout [FittedGarment], to total: Int?, pieces: [Garment], rig: SkeletonResource, world: simd_double4x4, title: String) throws -> [Int?] {
        let each = pieces.map(\.triangles), whole = fits, counts = fits.map(\.triangleCount), poses = rig.testPoses(for: world)
        /// As few as asked for, or the fewest that can be reached.
        func squeezed(_ fit: FittedGarment, _ goal: Int) -> FittedGarment {
            // With fewer than this, it no longer looks like clothing.
            var goal = max(goal, fit.triangleCount / 8, min(fit.triangleCount, 40))
            while goal < fit.triangleCount {
                let made = fit.reduced(to: goal, bones: rig.joints.count, poses: poses)
                if let small = made.fit { return small }
                // The fewest depends a little on the way there, so the next number is tried until one works.
                goal = max(goal + 1, made.least ?? fit.triangleCount)
            }
            return fit
        }
        guard let total else {
            for i in fits.indices { if let limit = each[i], limit < counts[i] { fits[i] = squeezed(fits[i], limit) } }
            return each
        }
        func sum(_ fits: [FittedGarment]) -> Int { fits.reduce(0) { $0 + $1.triangleCount } }
        guard sum(fits) > total else { return [Int?](repeating: nil, count: fits.count) }
        // Each piece gives in proportion. One that cannot go so low keeps what it needs, and the others give more.
        var fixed = Set<Int>()
        // A jacket has already cropped the shirt down to its exposed edges.
        // Reduce the shirt half as much and the jacket three quarters as much
        // if the other pieces can absorb the difference without losing their shape.
        if let shirt = pieces.firstIndex(where: { $0.kind == .shirt }),
           let jacket = pieces.firstIndex(where: { $0.kind == .jacket }) {
            let full = sum(whole), cut = 1 - Double(total) / Double(full)
            let shirtGoal = Int(Double(counts[shirt]) * (1 - cut * 0.5))
            let jacketGoal = Int(Double(counts[jacket]) * (1 - cut * 0.75))
            let rest = full - counts[shirt] - counts[jacket]
            if rest > 0, total - shirtGoal - jacketGoal >= rest / 3 {
                fits[shirt] = squeezed(whole[shirt], shirtGoal)
                fits[jacket] = squeezed(whole[jacket], jacketGoal)
                fixed = [shirt, jacket]
            }
        }
        while fixed.count < fits.count {
            let open = fits.indices.filter { !fixed.contains($0) }, left = total - fixed.reduce(0) { $0 + fits[$1].triangleCount }, size = open.reduce(0) { $0 + counts[$1] }
            guard left > 0 else { break }
            var isDone = true
            for i in open {
                let goal = max(4, left * counts[i] / max(size, 1))
                fits[i] = squeezed(whole[i], goal)
                if fits[i].triangleCount > goal { fixed.insert(i); isDone = false }
            }
            if isDone { break }
        }
        if sum(fits) > total {
            fits = whole.map { squeezed($0, 0) }
            let least = sum(fits)
            guard least <= total else {
                throw TriangleBudget.Refusal(smallest: least, message: "These clothes need at least \(least) triangles on “\(title)”. Ask for \(least), or leave a piece out.")
            }
        }
        return fits.map(\.triangleCount)
    }

    /// Leaves out the points that clothes cover, with a group and a Hide Part modifier of their own.
    internal func hiding(_ points: Set<UInt64>, beside rim: Set<UInt64> = [], on id: ObjectID, _ data: MeshObjectData, title: String = MeshObjectData.coveredTitle) -> [DocumentCommand] {
        let known = data.coveredBy(title)
        var groups = data.vertexGroups, group = VertexGroup(name: title)
        if let known, case .group(let at)? = known.reach?.source, let old = groups.first(where: { $0.id == at }) { group = old }
        group.weights = VertexWeights(Dictionary(uniqueKeysWithValues: points.map { ($0, Float(1)) } + rim.subtracting(points).map { ($0, CoveredBody.rimWeight) }))
        groups.removeAll { $0.id == group.id }
        guard !points.isEmpty else {
            return known.map { [.removeModifier(objectID: id, modifierID: $0.id), .setVertexGroups(objectID: id, groups: groups)] } ?? []
        }
        let set = DocumentCommand.setVertexGroups(objectID: id, groups: groups + [group])
        return known != nil ? [set] : [set, .addModifier(objectID: id, modifier: ModifierSpec(name: title, kind: .shape(.hide), reach: .init(.group(group.id))), index: 0)]
    }
}
