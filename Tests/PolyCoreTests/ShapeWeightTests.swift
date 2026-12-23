import XCTest
@testable import PolyCore
import simd

/// Solid figures made of small cubes, so that neighboring limbs share one surface.
enum VoxelFigure {
    static func mesh(cell: Double, contains: (SIMD3<Double>) -> Bool, x: ClosedRange<Int>, y: ClosedRange<Int>, z: ClosedRange<Int>) throws -> MeshHandle {
        var solid = Set<SIMD3<Int>>()
        for i in x { for j in y { for k in z where contains((SIMD3(Double(i), Double(j), Double(k)) + 0.5) * cell) { solid.insert([i, j, k]) } } }
        var lookup = [SIMD3<Int>: UInt32](), positions = [SIMD3<Double>](), counts = [UInt32](), indices = [UInt32]()
        func vertex(_ p: SIMD3<Int>) -> UInt32 {
            if let known = lookup[p] { return known }
            lookup[p] = UInt32(positions.count)
            positions.append(SIMD3(Double(p.x), Double(p.y), Double(p.z)) * cell)
            return lookup[p]!
        }
        for c in solid.sorted(by: { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }) {
            for axis in 0..<3 {
                for side in [0, 1] {
                    var n = SIMD3<Int>.zero
                    n[axis] = side == 1 ? 1 : -1
                    if solid.contains(c &+ n) { continue }
                    var u = SIMD3<Int>.zero, v = SIMD3<Int>.zero, base = c
                    u[(axis + 1) % 3] = 1
                    v[(axis + 2) % 3] = 1
                    if side == 1 { base[axis] += 1 }
                    let ring = [base, base &+ u, base &+ u &+ v, base &+ v]
                    counts.append(4)
                    indices += (side == 1 ? ring : ring.reversed()).map(vertex)
                }
            }
        }
        return try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: indices).get().mesh
    }

    /// Two legs with a thin gap, joined by hips.
    static func legs(cell: Double = 0.05) throws -> MeshHandle {
        try mesh(cell: cell, contains: { p in
            if p.y > 1 { return p.y < 1.3 && abs(p.x) < 0.3 && abs(p.z) < 0.15 }
            return p.y > 0 && abs(p.x) > 0.04 && abs(p.x) < 0.3 && abs(p.z) < 0.15
        }, x: -Int(0.5 / cell)...Int(0.5 / cell), y: -2...Int(1.5 / cell), z: -Int(0.25 / cell)...Int(0.25 / cell))
    }

    static func legRig() throws -> SkeletonResource {
        let hips = JointNode(name: "Hips", restLocalTransform: Transform(translation: [0, 1.05, 0]), boneLength: 0.2)
        let down = Quatd(axis: [0, 0, 1], angleDegrees: 180)
        let left = JointNode(name: "Leg.L", parentJointID: hips.id, restLocalTransform: Transform(translation: [0.17, -0.02, 0], rotation: down), boneLength: 1)
        let right = JointNode(name: "Leg.R", parentJointID: hips.id, restLocalTransform: Transform(translation: [-0.17, -0.02, 0], rotation: down), boneLength: 1)
        var rig = SkeletonResource(name: "Legs", joints: [hips, left, right])
        rig.recomputeInverseBindMatrices()
        try rig.validateRig()
        return rig
    }
}

final class ShapeWeightTests: XCTestCase {
    private let identity = matrix_identity_double4x4

    func testOneLegDoesNotPullTheOther() throws {
        let mesh = try VoxelFigure.legs(), rig = try VoxelFigure.legRig()
        let old = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: identity, skeleton: rig)
        let new = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: identity, skeleton: rig)
        XCTAssertEqual(new.unsolvedVertexIDs, [])
        XCTAssertEqual(new.hiddenParts, 0)
        XCTAssertTrue(new.binding.weightReport(mesh: mesh, skeleton: rig).isValid)
        var worstOld: Float = 0, worstNew: Float = 0
        for vertex in mesh.vertices where vertex.position.y < 0.7 && vertex.position.x > 0 {
            worstOld = max(worstOld, old.weight(forVertexID: vertex.id, jointIndex: 2))
            worstNew = max(worstNew, new.binding.weight(forVertexID: vertex.id, jointIndex: 2))
            XCTAssertGreaterThan(new.binding.weight(forVertexID: vertex.id, jointIndex: 1), 0.9)
        }
        XCTAssertGreaterThan(worstOld, 0.1, "The distance method shows the problem this solves.")
        XCTAssertLessThan(worstNew, 0.01)
        // The result is symmetric and does not depend on the order in which workers finish.
        let again = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: identity, skeleton: rig)
        XCTAssertEqual(again.binding, new.binding)
    }

    func testSmoothBlendAcrossAJointAndObjectTransform() throws {
        let mesh = try VoxelFigure.mesh(cell: 0.05, contains: { abs($0.x) < 0.15 && abs($0.z) < 0.15 && $0.y > 0 && $0.y < 2 },
                                        x: -5...5, y: 0...45, z: -5...5)
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.joints.removeLast()
        // The object can be placed and scaled anywhere, as long as the bones are inside.
        let shrink = Transform(translation: [0, 1, 0], scale: [0.5, 0.5, 0.5])
        var moved = rig
        moved.joints[0].restLocalTransform = Transform(translation: [0, 1, 0])
        moved.joints[0].boneLength = 0.5
        moved.joints[1].restLocalTransform = Transform(translation: [0, 0.5, 0])
        moved.joints[1].boneLength = 0.5
        let solved = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: identity, skeleton: rig), plain = solved.binding
        XCTAssertEqual(solved.unsolvedVertexIDs, [])
        let placed = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: shrink.matrix, skeleton: moved).binding
        var heights = [Int: Float]()
        for vertex in mesh.vertices {
            let w = plain.weight(forVertexID: vertex.id, jointIndex: 1)
            XCTAssertEqual(w, placed.weight(forVertexID: vertex.id, jointIndex: 1), accuracy: 2e-3)
            heights[Int((vertex.position.y / 0.05).rounded())] = w
        }
        let ordered = heights.sorted { $0.key < $1.key }.map(\.value)
        for (a, b) in zip(ordered, ordered.dropFirst()) { XCTAssertGreaterThan(b, a - 0.02) }
        XCTAssertLessThan(try XCTUnwrap(ordered.first), 0.02)
        XCTAssertGreaterThan(try XCTUnwrap(ordered.last), 0.98)
        XCTAssertEqual(try XCTUnwrap(heights[20]) + XCTUnwrap(heights[21]), 1, accuracy: 0.05, "The blend is centered on the joint.")
        XCTAssertGreaterThan(try XCTUnwrap(heights[17]), 0.1, "It is as wide as the limb is thick.")
    }

    func testOpenMeshPartsSeamsAndLooseVertices() throws {
        // An open strip whose middle seam has doubled vertices, a button floating outside, and a loose vertex.
        var positions = [SIMD3<Double>](), counts = [UInt32](), faces = [UInt32]()
        for half in 0..<2 {
            let base = UInt32(positions.count)
            for row in 0...10 { for column in 0...4 { positions.append([Double(column) * 0.1 - 0.2, Double(half) + Double(row) * 0.1, 0.1]) } }
            for row in 0..<10 { for column in 0..<4 {
                let a = base + UInt32(row * 5 + column)
                counts.append(4)
                faces += [a, a + 1, a + 6, a + 5]
            } }
        }
        let button = UInt32(positions.count)
        positions += [[-0.02, 1.7, 0.13], [0.02, 1.7, 0.13], [0.02, 1.74, 0.13], [-0.02, 1.74, 0.13]]
        counts.append(4)
        faces += [button, button + 1, button + 2, button + 3]
        let loose = positions.count
        positions.append([3, 3, 3])
        let built = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: faces, allowReadOnlyFallback: true).get()
        let mesh = built.mesh
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.joints.removeLast()
        let result = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: identity, skeleton: rig)
        XCTAssertEqual(result.hiddenParts, 1)
        let vertices = Array(mesh.vertices)
        if vertices.count == positions.count { XCTAssertEqual(result.unsolvedVertexIDs, [vertices[loose].id]) }
        XCTAssertEqual(result.binding.vertexWeights.count, mesh.vertexCount)
        XCTAssertTrue(result.binding.weightReport(mesh: mesh, skeleton: rig).isValid)
        // Both sides of the seam move together.
        var seam = [Double: Set<VertexSkinInfluence>]()
        for vertex in vertices where abs(vertex.position.y - 1) < 1e-9 && vertex.position.x < 1 { seam[vertex.position.x, default: []].insert(result.binding.vertexWeights[vertex.id]!) }
        XCTAssertEqual(seam.count, 5)
        XCTAssertTrue(seam.values.allSatisfy { $0.count == 1 })
        // The button takes the weights of the cloth behind it.
        for vertex in vertices where vertex.position.z > 0.12 && vertex.position.x < 1 {
            XCTAssertGreaterThan(result.binding.weight(forVertexID: vertex.id, jointIndex: 1), 0.8)
        }
    }

    func testRefusalsAndCancellation() throws {
        let mesh = try VoxelFigure.legs(), rig = try VoxelFigure.legRig()
        XCTAssertThrowsError(try HeatWeights.solve(mesh: mesh, meshWorldMatrix: identity, skeleton: SkeletonResource()))
        var flat = identity
        flat.columns.3.x = .nan
        XCTAssertThrowsError(try HeatWeights.solve(mesh: mesh, meshWorldMatrix: flat, skeleton: rig))
        let work = WeightWork()
        work.cancel()
        XCTAssertThrowsError(try HeatWeights.solve(mesh: mesh, meshWorldMatrix: identity, skeleton: rig, work: work)) { XCTAssertTrue($0 is CancellationError) }
        let late = WeightWork()
        XCTAssertThrowsError(try HeatWeights.solve(mesh: mesh, meshWorldMatrix: identity, skeleton: rig, work: late, progress: { if $0 > 0.1 { late.cancel() } })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    // MARK: - Tools

    private func bound() throws -> (MeshHandle, SkeletonResource, MeshSkinBinding) {
        let mesh = try VoxelFigure.legs(), rig = try VoxelFigure.legRig()
        return (mesh, rig, try HeatWeights.solve(mesh: mesh, meshWorldMatrix: identity, skeleton: rig).binding)
    }

    func testMirrorByNameAndPositionKeepsCenterBones() throws {
        var (mesh, rig, binding) = try bound()
        XCTAssertEqual(rig.leftSide, .positiveToNegative)
        let pairs = rig.mirroredBones()
        XCTAssertEqual(pairs[rig.joints[0].id], rig.joints[0].id)
        XCTAssertEqual(pairs[rig.joints[1].id], rig.joints[2].id)
        let good = binding
        for vertex in mesh.vertices where vertex.position.x < -1e-6 { binding.vertexWeights[vertex.id] = VertexSkinInfluence() }
        let result = try binding.applying(.mirror(.positiveToNegative), mesh: mesh, world: identity, skeleton: rig)
        XCTAssertEqual(result.skippedVertexIDs, [])
        XCTAssertEqual(result.unpairedBones, [])
        for vertex in mesh.vertices { for joint in 0..<3 {
            XCTAssertEqual(result.binding.weight(forVertexID: vertex.id, jointIndex: joint), good.weight(forVertexID: vertex.id, jointIndex: joint), accuracy: 0.02)
        } }
        // Without side names the place decides. Without a partner the bone is named and its vertices stay.
        rig.joints[1].name = "One"
        rig.joints[2].name = "Two"
        XCTAssertEqual(rig.mirroredBones(), pairs)
        rig.joints[2].restLocalTransform.translation.x = -0.4
        rig.joints[2].restLocalTransform.translation.z = 0.3
        let lost = try good.applying(.mirror(.positiveToNegative), mesh: mesh, world: identity, skeleton: rig)
        XCTAssertEqual(lost.unpairedBones, ["One", "Two"])
        XCTAssertFalse(lost.skippedVertexIDs.isEmpty)
        for id in lost.skippedVertexIDs { XCTAssertEqual(lost.binding.vertexWeights[id], good.vertexWeights[id]) }
    }

    func testSideNames() {
        for (a, b) in [("Hand.L", "Hand.R"), ("Hand_l", "Hand_r"), ("mixamorig:LeftArm", "mixamorig:RightArm"), ("L_Foot", "R_Foot"), ("Finger.L.001", "Finger.R.001"), ("Arm Left", "Arm Right")] {
            XCTAssertEqual(SkeletonResource.oppositeSideName(a), b)
            XCTAssertEqual(SkeletonResource.oppositeSideName(b), a)
        }
        XCTAssertNil(SkeletonResource.oppositeSideName("Spine"))
    }

    func testSmoothSharpenLimitCleanGradientAndLocks() throws {
        var (mesh, rig, binding) = try bound()
        func spread(_ value: MeshSkinBinding) -> Double {
            var total = 0.0
            for edge in mesh.edges { total += Double(abs(value.weight(forVertexID: edge.v0, jointIndex: 0) - value.weight(forVertexID: edge.v1, jointIndex: 0))) }
            return total
        }
        let smooth = try binding.applying(.smooth(strength: 1, repeats: 6), mesh: mesh, world: identity, skeleton: rig)
        let sharp = try binding.applying(.sharpen(strength: 1, repeats: 3), mesh: mesh, world: identity, skeleton: rig)
        func steepest(_ value: MeshSkinBinding) -> Float {
            mesh.edges.map { abs(value.weight(forVertexID: $0.v0, jointIndex: 0) - value.weight(forVertexID: $0.v1, jointIndex: 0)) }.max() ?? 0
        }
        XCTAssertLessThan(steepest(smooth.binding), steepest(binding))
        XCTAssertGreaterThan(steepest(sharp.binding), steepest(binding))
        for value in [smooth, sharp] { XCTAssertTrue(value.binding.weightReport(mesh: mesh, skeleton: rig).isValid) }

        let one = try binding.applying(.limit(bones: 1), mesh: mesh, world: identity, skeleton: rig).binding
        XCTAssertTrue(one.vertexWeights.values.allSatisfy { value in (0..<4).filter { value.weights[$0] > 0 }.count == 1 })
        let clean = try binding.applying(.clean(below: 0.1), mesh: mesh, world: identity, skeleton: rig).binding
        XCTAssertTrue(clean.vertexWeights.values.allSatisfy { value in (0..<4).allSatisfy { value.weights[$0] == 0 || value.weights[$0] >= 0.1 } })
        XCTAssertTrue(clean.weightReport(mesh: mesh, skeleton: rig).isValid)

        let some = Set(mesh.vertices.filter { $0.position.x > 0 }.map(\.id))
        let ramp = try binding.applying(.gradient(bone: rig.joints[1].id, start: .zero, end: [0, 1, 0], radial: false),
                                        mesh: mesh, world: identity, skeleton: rig, vertexIDs: some)
        for vertex in mesh.vertices {
            let w = ramp.binding.weight(forVertexID: vertex.id, jointIndex: 1)
            if some.contains(vertex.id) { XCTAssertEqual(Double(w), 1 - min(1, vertex.position.y), accuracy: 1e-5) }
            else { XCTAssertEqual(ramp.binding.vertexWeights[vertex.id], binding.vertexWeights[vertex.id]) }
        }

        rig.rigAuthoring = RigAuthoring(mode: .weight, lockedJoints: [rig.joints[0].id])
        for tool in [WeightTool.smooth(strength: 1, repeats: 3), .sharpen(strength: 0.5, repeats: 2), .limit(bones: 1), .clean(below: 0.5), .mirror(.negativeToPositive)] {
            let kept = try binding.applying(tool, mesh: mesh, world: identity, skeleton: rig).binding
            for vertex in mesh.vertices {
                XCTAssertEqual(kept.weight(forVertexID: vertex.id, jointIndex: 0), binding.weight(forVertexID: vertex.id, jointIndex: 0), accuracy: 1e-6, tool.title)
            }
        }
        XCTAssertThrowsError(try binding.applying(.gradient(bone: rig.joints[0].id, start: .zero, end: [0, 1, 0], radial: false), mesh: mesh, world: identity, skeleton: rig))
        XCTAssertThrowsError(try binding.applying(.limit(bones: 0), mesh: mesh, world: identity, skeleton: rig))
        XCTAssertThrowsError(try binding.applying(.smooth(strength: 2, repeats: 1), mesh: mesh, world: identity, skeleton: rig))
        XCTAssertThrowsError(try binding.applying(.clean(below: .nan), mesh: mesh, world: identity, skeleton: rig))
        XCTAssertThrowsError(try binding.applying(.limit(bones: 2), mesh: mesh, world: identity, skeleton: .makeTwoBoneRig()))
        XCTAssertGreaterThan(spread(binding), 0)
    }

    func testStrokeMatchesMirrorsLocksAndTouchesOnlyTheBrush() throws {
        var (mesh, rig, binding) = try bound()
        let stroke = try WeightStroke(binding: binding, mesh: mesh, world: identity, skeleton: rig)
        XCTAssertFalse(stroke.hasChanges)
        let brush = WeightStroke.Brush(radius: 0.2, strength: 1, mode: .subtract, mirrored: true)
        let changed = stroke.dab(at: [0.3, 0.5, 0], joint: 1, brush: brush)
        XCTAssertTrue(changed.isEmpty || stroke.hasChanges)
        // Subtracting has to hand the weight to another bone. These vertices know only one, so paint the hips in.
        let added = stroke.dab(at: [0.3, 0.5, 0], joint: 0, brush: .init(radius: 0.2, strength: 0.5, mode: .add, mirrored: true))
        XCTAssertFalse(added.isEmpty)
        let result = stroke.finished()
        XCTAssertTrue(result.weightReport(mesh: mesh, skeleton: rig).isValid)
        for vertex in mesh.vertices {
            let p = SIMD3(pgVec3d: vertex.position)
            let near = min(simd_distance(p, [0.3, 0.5, 0]), simd_distance(p, [-0.3, 0.5, 0])) <= 0.2
            if !near { XCTAssertEqual(result.vertexWeights[vertex.id], binding.vertexWeights[vertex.id]) }
            if simd_distance(p, [0.3, 0.5, 0]) < 1e-6 || simd_distance(p, [-0.3, 0.5, 0]) < 1e-6 {
                XCTAssertGreaterThan(result.weight(forVertexID: vertex.id, jointIndex: 0), 0.45)
            }
        }
        rig.rigAuthoring = RigAuthoring(lockedJoints: [rig.joints[1].id])
        let locked = try WeightStroke(binding: binding, mesh: mesh, world: identity, skeleton: rig)
        XCTAssertEqual(locked.dab(at: [0.3, 0.5, 0], joint: 1, brush: brush), [])
        XCTAssertEqual(locked.dab(at: [0.3, 0.5, 0], joint: 9, brush: brush), [])
        XCTAssertEqual(locked.finished(), binding)
        // Set reaches its value and smooth evens out a spike.
        rig.rigAuthoring = nil
        let level = try WeightStroke(binding: binding, mesh: mesh, world: identity, skeleton: rig)
        for _ in 0..<12 { level.dab(at: [0.3, 0.5, 0], joint: 0, brush: .init(radius: 0.1, strength: 0.6, mode: .set)) }
        let spike = try XCTUnwrap(level.nodePositions.firstIndex { simd_distance($0, [0.3, 0.5, 0]) < 1e-6 })
        XCTAssertEqual(level.weight(node: spike, joint: 0), 0.6, accuracy: 0.01)
        for _ in 0..<20 { level.dab(at: [0.3, 0.5, 0], joint: 0, brush: .init(radius: 0.3, strength: 1, mode: .smooth)) }
        XCTAssertLessThan(level.weight(node: spike, joint: 0), 0.3)
    }

    /// The button beside "Some vertices were skipped" edits exactly those vertices.
    func testSkippedVerticesBecomeTheSelection() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        // Legs with one loose point far away, which no surface joins to a bone.
        let legs = try VoxelFigure.legs(cell: 0.05), corners = legs.corners
        var lookup = [UInt64: UInt32](), counts = [UInt32](), indices = [UInt32]()
        for (i, vertex) in legs.vertices.enumerated() { lookup[vertex.id] = UInt32(i) }
        for face in legs.faces {
            counts.append(face.cornerCount)
            for corner in 0..<face.cornerCount { indices.append(lookup[corners[Int(face.cornerStart + corner)].vertexID]!) }
        }
        let positions = legs.vertices.map { SIMD3(pgVec3d: $0.position) } + [[3, 3, 3]]
        let mesh = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: indices, allowReadOnlyFallback: true).get().mesh
        let skipped = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: identity, skeleton: VoxelFigure.legRig()).unsolvedVertexIDs
        XCTAssertEqual(skipped, [try XCTUnwrap(mesh.vertices.last?.id)])
        data.meshID = mesh.meshID
        scene.meshes[mesh.meshID] = mesh
        scene.objects[id]?.kind = .mesh(data)

        var selection = SelectionState()
        selection.selectSingleObject(id)
        XCTAssertFalse(selection.selectVertices(skipped, of: id, in: scene), "Only edit mode has vertices to select.")
        try selection.beginMeshEditing(in: scene)
        selection.domain = .face
        selection.selectedFaceIDs = [mesh.faces[0].id]
        let before = selection
        XCTAssertFalse(selection.selectVertices([.max], of: id, in: scene))
        XCTAssertFalse(selection.selectVertices(skipped, of: ObjectID(), in: scene))
        XCTAssertEqual(selection, before, "Nothing to select changes nothing.")
        XCTAssertTrue(selection.selectVertices(skipped + [.max], of: id, in: scene))
        XCTAssertEqual(selection.domain, .vertex)
        XCTAssertEqual(selection.selectedVertexIDs, Set(skipped))
        XCTAssertEqual(selection.totalComponentCount, 1)
        XCTAssertTrue(selection.selectedFaceIDs.isEmpty)
        XCTAssertEqual(selection.activeElementID, skipped.min())
    }

    func testBrushFollowsThePosedSurface() throws {
        let (mesh, rig, binding) = try bound()
        let posed = mesh.vertices.map { SIMD3(pgVec3d: $0.position) + [5, 0, 0] }
        let stroke = try WeightStroke(binding: binding, mesh: mesh, world: identity, skeleton: rig, posed: posed)
        XCTAssertEqual(stroke.dab(at: [0.3, 0.5, 0], joint: 0, brush: .init(radius: 0.2)), [])
        let changed = stroke.dab(at: [5.3, 0.5, 0], joint: 0, brush: .init(radius: 0.2, mirrored: true))
        XCTAssertTrue(changed.contains { stroke.nodePositions[$0].x > 5 })
        XCTAssertTrue(changed.contains { stroke.nodePositions[$0].x < 5 })
    }

    /// The time that counts is measured in Release. This keeps the scale honest in every build.
    func testDenseMeshStaysBounded() throws {
        let mesh = try VoxelFigure.legs(cell: 0.01), rig = try VoxelFigure.legRig()
        let start = Date()
        let result = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: identity, skeleton: rig)
        print("HEAT vertices \(mesh.vertexCount) seconds \(Date().timeIntervalSince(start))")
        XCTAssertEqual(result.unsolvedVertexIDs, [])
        let stroke = try WeightStroke(binding: result.binding, mesh: mesh, world: identity, skeleton: rig)
        XCTAssertFalse(stroke.dab(at: [0.3, 0.5, 0], joint: 0, brush: .init(radius: 0.1)).isEmpty)
        XCTAssertGreaterThan(mesh.vertexCount, 15_000)
    }
}
