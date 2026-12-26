import Foundation
import simd

public extension DocumentSnapshot {
    /// The figure that wears this hair: of the meshes that follow the same armature, the one that uses the most bones.
    func wearer(ofHair id: ObjectID) -> ObjectID? {
        guard let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID else { return nil }
        return wearer(following: rig)
    }

    func wearer(following rig: SkeletonID) -> ObjectID? {
        objectOrder.filter { objects[$0]?.hair == nil && objects[$0]?.garment == nil && objects[$0]?.strap == nil && objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig }
            .map { id in (id, Set((objects[id]?.kind.meshData?.skinBinding?.vertexWeights.values).map { $0.flatMap { w in w.shares.map(\.bone) } } ?? []).count) }
            .max { $0.1 < $1.1 }?.0
    }

    /// The hair that follows the same armature as this figure.
    func hair(on id: ObjectID) -> [ObjectID] {
        guard let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID else { return [] }
        return objectOrder.filter { objects[$0]?.hair != nil && objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig }
    }

    /// Measures the head of a figure.
    func hairHead(of id: ObjectID) throws -> HairHead {
        guard let object = objects[id], let data = object.kind.meshData, let mesh = meshes[data.meshID] else { throw PolyCoreError.invalidOperation("Choose a character to give it hair.") }
        guard let binding = data.skinBinding, let rig = skeletons[binding.skeletonID] else {
            throw PolyCoreError.invalidOperation("“\(object.name)” follows no armature. Hair needs a character with a Head bone.")
        }
        let bones = try HumanBones.found(in: rig), world = matrix(of: id, asSeenBy: rig)
        // Everything that hangs from the head bone counts as head, such as a jaw, but not hair or what hangs on it.
        var all = Set([bones.head])
        for _ in 0..<8 { for bone in rig.joints where !HairSwing.isHairBone(bone.name) { if let parent = bone.parentJointID, all.contains(parent) { all.insert(bone.id) } } }
        let head = Set(rig.joints.indices.filter { all.contains(rig.joints[$0].id) })
        let back = world.inverse
        func axis(_ v: SIMD3<Double>) -> SIMD3<Double> { simd_normalize(back.transformDirection(v)) }
        func slots(_ endings: String...) -> Set<UInt32> {
            Set(data.materialSlots.indices.filter { i in data.materialSlots[i].flatMap { materials[$0]?.name.lowercased() }.map { name in endings.contains { name.hasSuffix($0) } } ?? false }.map(UInt32.init))
        }
        let painted = slots("hair"), eyes = slots("eyes", "eye whites", "pupils"), brows = slots("brows"), up = axis(bones.up)
        let raising = data.shapeKeys.filter { [.browInnerUp, .browOuterUpLeft, .browOuterUpRight].contains(FaceExpression(rawValue: $0.name)) }
        func follows(_ bones: Set<Int>, _ vertex: UInt64) -> Bool {
            guard let pull = binding.vertexWeights[vertex] else { return false }
            return pull.slots.reduce(Float(0)) { bones.contains(Int(pull.joint($1))) ? $0 + pull.share($1) : $0 } > 0.6
        }
        // In files from other programs the neck often holds the jaw, and the head bone only the crown. Then the neck counts from the head bone up.
        var upper = Set<UInt64>()
        if let joint = rig.joints.first(where: { $0.id == bones.head }), let neck = joint.parentJointID.flatMap({ id in rig.joints.firstIndex { $0.id == id } }), let place = rig.restWorldMatrices()[bones.head] {
            let start = simd_dot(back.transformPoint(place.transformPoint(.zero)), up), heights = mesh.vertices.map { (id: $0.id, up: simd_dot(SIMD3(pgVec3d: $0.position), up)) }
            let own = heights.filter { follows(head, $0.id) }.map(\.up)
            if let low = own.min(), let top = own.max(), top > start, low > start + (top - start) * 0.5 {
                upper = Set(heights.filter { $0.up > start - (top - start) * 0.1 && follows(head.union([neck]), $0.id) }.map(\.id))
            }
        }
        return try HairHead(mesh, isHead: { upper.contains($0) || follows(head, $0) }, isPainted: { painted.contains($0) }, isEye: { eyes.contains($0) }, isBrow: { brows.contains($0) },
           rise: { vertex in raising.reduce(0) { $0 + max(0, simd_dot($1.vertexDeltas[vertex] ?? .zero, up)) } }, side: axis(bones.side), up: up, forward: axis(bones.forward))
    }

    /// The head of a figure with the clothes it has on, for hair that lies on them.
    func dressedHead(of id: ObjectID) throws -> HairHead {
        var head = try hairHead(of: id)
        guard let rig = objects[id]?.kind.meshData?.skinBinding.flatMap({ skeletons[$0.skeletonID] }) else { return head }
        let back = matrix(of: id, asSeenBy: rig).inverse
        head.hasHat = garments(on: id).contains { objects[$0]?.garment?.kind == .hat }
        head.clothes = try garments(on: id).filter { objects[$0]?.garment?.kind != .hat }.compactMap { [head] piece in
            let place = back * matrix(of: piece, asSeenBy: rig)
            return try objects[piece]?.kind.meshData.flatMap { meshes[$0.meshID] }?.closedForHair(at: place.inverse.transformPoint(head.place.transformPoint(.zero))).makeSurfaceIndex(targetToSource: place).get()
        }
        return head
    }

    /// Lays hair that reaches the shoulders out again, after what its wearer has on has changed. Hair that was shaped by hand stays as it is.
    /// `isShort` takes shorter hair as well, for a head that changed itself.
    func layingHair(_ id: ObjectID, from before: HairHead, to after: HairHead, isShort: Bool = false) throws -> [DocumentCommand] {
        guard let object = objects[id], let style = object.hair, let data = object.kind.meshData, let old = meshes[data.meshID], let binding = data.skinBinding, let rig = skeletons[binding.skeletonID] else { return [] }
        guard isShort || style.reachesShoulders, style.layers == nil, try style.make(on: before, meshID: data.meshID).mesh.contentHashHex == old.contentHashHex else { return [] }
        let made = try style.make(on: after, meshID: data.meshID)
        guard made.mesh.contentHashHex != old.contentHashHex || made.groom != nil else { return [] }
        // Clothes move no bones, so locks go on following the ones they have.
        let place = matrix(of: wearer(following: rig.id) ?? id, asSeenBy: rig) * made.place
        let chains = try layingHairBones(for: style, instead: style, hair: id, on: rig, place: place).chains.filter { chain in chain.bones.allSatisfy { bone in rig.joints.contains { $0.id == bone.id } } }
        var commands: [DocumentCommand] = grooms[id] != nil ? [.setGroom(objectID: id, groom: nil)] : []
        commands += [.replaceMesh(meshID: data.meshID, newMesh: made.mesh, label: "Lay Hair"),
                     .bindMeshToSkeleton(objectID: id, binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: try Self.hairPulls(made, on: rig, chains, style.layers ?? []), useDualQuaternion: binding.useDualQuaternion))]
        if let groom = made.groom { commands.append(.setGroom(objectID: id, groom: groom)) }
        return commands
    }

    /// Hair mirrors less light than most things, or dark hair would look gray.
    private static let hairShine = 1.2

    /// Gives a figure hair, or changes the hair it has, in one undo step. Its color follows the palette until another one is chosen. What is inside a hat is left out.
    func hairCommand(_ wanted: HairStyle, on wearer: ObjectID, replacing old: ObjectID? = nil, objectID: ObjectID = ObjectID()) throws -> (command: DocumentCommand, objectID: ObjectID, triangles: Int, newBones: NewHairBones) {
        let made = try openHairCommand(wanted, on: wearer, replacing: old, objectID: objectID)
        guard garments(on: wearer).contains(where: { objects[$0]?.garment?.kind == .hat }) else { return made }
        var scene = try DocumentReducer.apply(command: made.command, to: self, selection: .init()).get().snapshot
        scene.revision = revision
        let tuck = try scene.tucking(made.objectID, on: wearer), label = old == nil ? "Add Hair" : "Edit Hair"
        guard !tuck.isEmpty else { return made }
        return (.batch(commands: [made.command] + tuck, label: label), made.objectID, made.triangles, made.newBones)
    }

    /// Hair as if no hat were in the way of seeing it.
    private func openHairCommand(_ wanted: HairStyle, on wearer: ObjectID, replacing old: ObjectID? = nil, objectID: ObjectID = ObjectID()) throws -> (command: DocumentCommand, objectID: ObjectID, triangles: Int, newBones: NewHairBones) {
        let head = try dressedHead(of: wearer)
        guard let figure = objects[wearer], let body = figure.kind.meshData, let binding = body.skinBinding, let known = skeletons[binding.skeletonID] else { throw PolyCoreError.objectNotFound(wearer) }
        let before = old.flatMap { objects[$0] }, id = old ?? objectID
        if let old, before?.hair == nil || before?.kind.meshData == nil { throw PolyCoreError.invalidOperation("“\(objects[old]?.name ?? "This object")” is not hair with settings.") }
        // Hair that follows the palette has the color of the look that shows. Only a new choice of color changes what it follows.
        let used = before?.kind.meshData?.materialSlots.first ?? nil, isChosen = before == nil || before?.hair?.color != wanted.color
        let follows = isChosen ? hairSlot(for: wanted.color, on: wearer, now: used) : used.flatMap { palette?.slot(of: $0) }
        var style = wanted
        if let paint = follows.flatMap({ palette?.paint(slot: $0) }) { style.color = paint.color }
        let made = try style.make(on: head, meshID: before?.kind.meshData?.meshID ?? MeshID())
        // Braids and long locks have bones of their own, so that they can swing.
        // A new color or another swing leaves the bones and their weights as they are.
        let same = before.flatMap { bindingOfSameForm($0, made.mesh, style, on: known) }
        let (start, chains, newBones) = same != nil ? (self, [], NewHairBones()) : try layingHairBones(for: style, instead: before?.hair, hair: id, on: known, place: matrix(of: wearer, asSeenBy: known) * made.place, lying: head)
        let rig = start.skeletons[known.id] ?? known, pulls = try same?.vertexWeights ?? Self.hairPulls(made, on: rig, chains, style.layers ?? [])
        var commands: [DocumentCommand] = [], slots = before?.kind.meshData?.materialSlots ?? []
        let tint = SIMD4(style.color.x, style.color.y, style.color.z, 1)

        // The painted scalp of a ready character has the color of its hair, and shaped locks share its material.
        let painted = paintedHair(of: wearer)
        func own(_ slot: Int) -> MaterialResource? { slots.indices.contains(slot) ? slots[slot].flatMap { materials[$0] } : nil }
        let isCard = style.finish == .cards, current = own(0)
        // Cards show strands, and drawn hair shows the lines of a pen.
        let picture: ImageResource?
        if isCard { picture = HairPicture.image }
        else if style.layers == nil { picture = nil }
        else if style.drawn == .ribbonBraids {
            // Recoloring or combing saved braids keeps the original painted strands.
            let existing = before?.hair?.drawn == .ribbonBraids ? current?.baseColorTexture.flatMap { images[$0.imageID] } : nil
            picture = existing ?? HairLinePicture.illustrated
        } else { picture = HairLinePicture.image }
        if picture == nil, isCard || style.layers != nil { throw PolyCoreError.invalidOperation("The picture of strands could not be drawn.") }
        func shows(_ material: MaterialResource) -> Bool { material.baseColorTexture.flatMap { images[$0.imageID]?.sha256 } == picture?.sha256 }
        let sharesPainted = picture == nil && painted != nil && (current == nil || current?.id == painted?.id || current?.baseColorTexture != nil)
        // Drawn hair starts with clean tones and ink lines.
        let isDrawn = style.layers != nil, turnsDrawn = isDrawn && before?.hair?.layers == nil
        func look(_ preset: AnimeLook.Preset, isPattern: Bool = false) -> AnimeLook? {
            guard isDrawn else { return nil }
            var look = AnimeLook(preset)
            // One light is enough: painted on the locks, or from the look.
            if preset == .hair, made.hasShine || isPattern { look.shine = .none }
            // Many locks lie close together, so their ink is finer, and the lines of the pen stand in for folds.
            if preset == .hair { (look.line, look.innerLine, look.folds) = (0.8, 0.6, 0) }
            // The band of light and the dark lines in a braid are painted on the locks and have no outline.
            if isPattern { look.borders = false }
            return look
        }
        // A scalp that follows the palette by itself keeps doing so, unless a new color was chosen or the hair has its material.
        let tints = isChosen || sharesPainted || painted.flatMap { palette?.slot(of: $0.id) } == nil
        let inksPainted = turnsDrawn && painted != nil && painted?.anime == nil
        if var painted, tints && painted.baseColorFactor != tint || painted.ior == 1.5 || inksPainted {
            if tints { painted.baseColorFactor = tint }
            painted.ior = Self.hairShine
            if inksPainted { painted.anime = look(.hair) }
            commands.append(.updateMaterial(material: painted))
        }
        var hair: MaterialID?, lines: TextureBinding?
        if sharesPainted { hair = painted?.id }
        else if var current, current.id != painted?.id, shows(current) {
            let inks = turnsDrawn && current.anime == nil
            if current.baseColorFactor != tint || inks {
                current.baseColorFactor = tint
                if inks { current.anime = look(.hair) }
                commands.append(.updateMaterial(material: current))
            }
            (hair, lines) = (current.id, current.baseColorTexture)
        } else {
            var material = MaterialResource(name: "\(figure.name) \(isCard ? "Hair Cards" : isDrawn ? "Drawn Hair" : "Hair")", baseColorFactor: tint, metallicFactor: 0, roughnessFactor: isCard ? 0.8 : 0.85, ior: Self.hairShine)
            material.anime = look(.hair)
            if let picture {
                let known = images.values.filter { $0.sha256 == picture.sha256 }.min { $0.id.uuidString < $1.id.uuidString }
                let image = known ?? ImageResource(name: picture.name, sha256: picture.sha256, format: picture.format, width: picture.width, height: picture.height, encodedBytes: picture.encodedBytes)
                if known == nil { commands.append(.addImage(image: image)) }
                material.baseColorTexture = TextureBinding(imageID: image.id)
                if isCard { (material.alphaMode, material.doubleSided) = (.mask(cutoff: 0.4), true) }
            }
            commands.append(.createMaterial(material: material))
            (hair, lines) = (material.id, material.baseColorTexture)
        }
        slots = [hair] + slots.dropFirst()
        if made.hasBand, own(1) == nil {
            let red = isDrawn ? SIMD3(0.27, 0.008, 0.020) : SIMD3(0.45, 0.04, 0.05)
            var band = MaterialResource(name: "\(figure.name) Hair Tie", baseColorFactor: SIMD4(style.ribbonColor ?? red, 1), metallicFactor: 0, roughnessFactor: 0.7)
            band.anime = look(.cloth)
            commands.append(.createMaterial(material: band))
            slots = [hair, band.id] + slots.dropFirst(2)
        } else if made.hasBand, var band = own(1) {
            let was = band
            if let color = style.ribbonColor, color != before?.hair?.ribbonColor { band.baseColorFactor = SIMD4(color, 1) }
            if turnsDrawn, band.anime == nil { band.anime = look(.cloth) }
            if band != was { commands.append(.updateMaterial(material: band)) }
        }
        /// Shades of the hair have materials of their own that follow it. One that was given a color of its own keeps it.
        func tone(_ slot: Int, _ name: String, _ shade: Double, roughness: Double = 0.85, ior: Double, texture: TextureBinding? = nil) {
            let color = SIMD4(ColorLink.shaded(style.color, shade), 1), link = hair.map { ColorLink($0, shade: shade) }
            if var own = own(slot) {
                guard own.colorLink != nil, own.colorLink != link else { return }
                // When switching cuts, carry only a matching strand texture along.
                if let texture, own.baseColorTexture == current?.baseColorTexture { own.baseColorTexture = texture }
                (own.baseColorFactor, own.colorLink) = (color, link)
                commands.append(.updateMaterial(material: own))
            } else {
                var new = MaterialResource(name: "\(figure.name) \(name)", baseColorFactor: color, metallicFactor: 0, roughnessFactor: roughness, ior: ior)
                new.colorLink = link
                new.baseColorTexture = texture
                new.anime = look(.hair, isPattern: true)
                commands.append(.createMaterial(material: new))
                slots += Array(repeating: nil, count: max(0, slot + 1 - slots.count))
                slots[slot] = new.id
            }
        }
        // Roots are matt, or lamps glint through the hair as white flecks. They hardly bend light, so they mirror almost nothing.
        if made.hasRoots { tone(2, "Hair Roots", ColorLink.roots, ior: 1.05) }
        if made.hasShine { tone(3, "Hair Shine", style.tones.bandShade, ior: Self.hairShine) }
        if made.hasShade { tone(4, "Hair Shade", style.tones.darkShade, ior: Self.hairShine, texture: isDrawn ? lines : nil) }
        let weights = MeshSkinBinding(skeletonID: rig.id, vertexWeights: pulls, useDualQuaternion: same?.useDualQuaternion ?? binding.useDualQuaternion)
        if let before, let meshID = before.kind.meshData?.meshID {
            if grooms[id] != nil { commands.append(.setGroom(objectID: id, groom: nil)) }
            commands.append(.replaceMesh(meshID: meshID, newMesh: made.mesh, label: "Edit Hair"))
            if slots != before.kind.meshData?.materialSlots {
                for (i, slot) in slots.enumerated() { commands.append(.assignMaterial(objectID: id, slotIndex: i, materialID: slot)) }
            }
        } else {
            guard objects[id] == nil else { throw PolyCoreError.invalidOperation("This ID is already in use.") }
            let title = "\(figure.name) Hair", names = Set(objects.values.map { $0.name.lowercased() })
            let name = names.contains(title.lowercased()) ? (2...).lazy.map { "\(title) \($0)" }.first { !names.contains($0.lowercased()) } ?? title : title
            // It hangs from the figure, so that it goes along when the figure is moved, copied or deleted.
            let object = SceneObject(id: id, name: name, collectionID: figure.collectionID, parentID: wearer, transform: .identity, kind: .mesh(.init(meshID: made.mesh.meshID, materialSlots: slots)))
            commands.append(.addObject(object: object, mesh: made.mesh, meshName: name))
        }
        commands += [.bindMeshToSkeleton(objectID: id, binding: weights), .setHairStyle(objectID: id, style)]
        if let groom = made.groom { commands.append(.setGroom(objectID: id, groom: groom)) }
        let label = before == nil ? "Add Hair" : "Edit Hair", triangles = made.groom.map { $0.segmentCount * 6 } ?? made.triangles
        var shared = palette
        for case let material? in Set([hair, isChosen ? painted?.id : nil]) where shared?.slot(of: material) != follows { shared?.link(material, to: follows) }
        if shared != palette || rig != known {
            // One change from here to the finished hair, as for new figures.
            var scene = try DocumentReducer.apply(command: .batch(commands: commands, label: ""), to: start, selection: .init()).get().snapshot
            scene.revision = revision
            if let shared, shared != palette { scene = try scene.applying(shared) }
            return (.batch(commands: [.applyLibrary(LibraryTransition(before: self, after: scene, label: label))], label: label), id, triangles, newBones)
        }
        return (.batch(commands: commands, label: label), id, triangles, newBones)
    }

    /// Locks with bones follow them along their guides. Other hair follows the head. What hangs below the chin goes over to the chest, so that long hair lies on the back.
    private static func hairPulls(_ made: HairStyle.Made, on rig: SkeletonResource, _ chains: [HairSwing.Chain], _ layers: [HairLayer]) throws -> [UInt64: VertexSkinInfluence] {
        let bones = try HumanBones.found(in: rig), back = made.place.inverse
        guard let head = rig.joints.firstIndex(where: { $0.id == bones.head }), let chest = rig.joints.firstIndex(where: { $0.id == bones.chest }) else { throw PolyCoreError.invalidOperation("The armature has no head.") }
        var pulls = [UInt64: VertexSkinInfluence]()
        let numbers = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($1.id, $0) })
        for (i, vertex) in made.mesh.vertices.enumerated() {
            if made.places.indices.contains(i), let at = made.places[i], layers.indices.contains(at.layer),
               let chain = chains.first(where: { $0.layer == layers[at.layer].id && $0.guide == at.guide && $0.isFlipped == at.isFlipped }) {
                pulls[vertex.id] = chain.influence(at: at.share, end: at.end, indices: numbers, head: head)
                continue
            }
            let low = max(0, min(1, (-0.55 - back.transformPoint(SIMD3(pgVec3d: vertex.position)).y) / 0.7)), share = Float(low * low * (3 - 2 * low)) * 0.85
            pulls[vertex.id] = VertexSkinInfluence(jointIndices: [UInt16(head), share > 0 ? UInt16(chest) : 0, 0, 0], weights: [1 - share, share, 0, 0])
        }
        return pulls
    }
}
