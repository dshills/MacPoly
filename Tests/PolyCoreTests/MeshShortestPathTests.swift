import XCTest
import PolyCore
import simd
import PolyGeometry

final class MeshShortestPathTests: XCTestCase {
    private struct Oracle: Decodable {
        let domain: ComponentDomain
        let start, end: [Int]
        let metric, steps, step, fill, alternate, offset: [[Int]]
    }

    private func sheet() throws -> MeshHandle {
        var points = [SIMD3<Double>]()
        for i in 0..<20 { points.append([Double(i%5), Double(i/5), i == 7 ? 4.0 : 0.0]) }
        var cells = [UInt32]()
        for i: UInt32 in 0..<15 where i%5 < 4 { cells += [i,i+1,i+6,i+5] }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating:4,count:12),
            faceVertexIndices: cells).get().mesh
    }

    func testBlenderPaths() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let file = root.appendingPathComponent("Fixtures/Parity/shortest-path.json")
        let cases = try JSONDecoder().decode([Oracle].self,from: Data(contentsOf:file))
        XCTAssertEqual(cases.count,12)
        let mesh = try sheet()
        let vertices = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
        for row in cases {
            var ids = [[Int]: UInt64]()
            switch row.domain {
            case .vertex: for (i,v) in mesh.vertices.enumerated() { ids[[i]] = v.id }
            case .face: for (i,f) in mesh.faces.enumerated() { ids[[i]] = f.id }
            case .edge:
                for edge in mesh.edges {
                    let pair = [try XCTUnwrap(vertices[edge.v0]),try XCTUnwrap(vertices[edge.v1])]
                    ids[pair.sorted()] = edge.id
                }
            }
            let lookup = Dictionary(uniqueKeysWithValues: ids.map { ($1,$0) })
            let source = try XCTUnwrap(ids[row.end]), target = try XCTUnwrap(ids[row.start])
            func path(_ options: MeshPathOptions) throws -> [[Int]] {
                let result = try mesh.shortestPath(in: row.domain,from: source,to: target,options: options)
                XCTAssertEqual(result,try mesh.shortestPath(in:row.domain,from:source,to:target,options:options))
                XCTAssertEqual(Set(result).count,result.count)
                if options.route != .fill {
                    XCTAssertEqual(result.first,source)
                    XCTAssertEqual(result.last,target)
                }
                return try result.map { try XCTUnwrap(lookup[$0]) }
            }
            let metric = try path(.init())
            let checks: [([[Int]], [[Int]], String)] = [
                (metric,row.metric,"distance"),
                (try path(.init(route:.fewestSteps)),row.steps,"steps"),
                (try path(.init(faceStep:true)),row.step,"diagonals"),
                (try path(.init(route:.fill)),row.fill,"fill"),
                (try path(.init(skipped:1)),row.alternate,"alternate"),
                (try path(.init(skipped:2,offset:1)),row.offset,"offset")
            ]
            for (actual,expected,name) in checks {
                // Ties included: the same elements, not merely an equal cost.
                XCTAssertEqual(actual.count,expected.count)
                XCTAssertEqual(Set(actual),Set(expected),"\(row.domain) \(row.start)–\(row.end) \(name)")
            }
        }
    }

    func testEdgeFillInBothDirectionsAgainstBlender() throws {
        struct Study: Decodable {
            let points: [[Double]]
            let faces: [[UInt32]]
            let edges: [[Int]]
            let masks: [UInt64]
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Fixtures/Parity/edge-fill.json")
        let studies = try JSONDecoder().decode([Study].self, from: Data(contentsOf: file))
        XCTAssertEqual(studies.count, 22)
        XCTAssertEqual(studies.reduce(0) { $0 + $1.masks.count }, 5890)
        for (index, study) in studies.enumerated() {
            let mesh = try MeshHandle.buildFromRaw(
                positions: study.points.map { SIMD3<Double>($0[0], $0[1], $0[2]) },
                faceCornerCounts: study.faces.map { UInt32($0.count) },
                faceVertexIndices: study.faces.flatMap { $0 }).get().mesh
            let offsets = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
            var byPair = [[Int]: UInt64]()
            for e in mesh.edges {
                let pair = [try XCTUnwrap(offsets[e.v0]), try XCTUnwrap(offsets[e.v1])]
                byPair[pair.sorted()] = e.id
            }
            let ids = try study.edges.map { try XCTUnwrap(byPair[$0]) }
            XCTAssertEqual(ids.count, mesh.edgeCount)
            var doc = DocumentSnapshot.makeEmpty()
            let obj = SceneObject(name: "Fill", collectionID: doc.rootCollectionID,
                                  kind: .mesh(.init(meshID: mesh.meshID)))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[obj.id] = obj
            doc.objectOrder = [obj.id]
            // Generator order is first click then active edge. Each bit indexes
            // one lexicographically sorted pair of vertex offsets.
            var masks = study.masks.makeIterator()
            for first in ids {
                for active in ids where first != active {
                    let mask = try XCTUnwrap(masks.next())
                    let expected = Set(ids.indices.filter { mask & (1 << $0) != 0 }.map { ids[$0] })
                    var selection = SelectionState(mode: .edit, domain: .edge,
                        selectedObjectIDs: [obj.id], activeObjectID: obj.id,
                        selectedEdgeIDs: [first, active], activeElementID: active)
                    try selection.selectShortestPath(in: doc, options: .init(route: .fill))
                    XCTAssertEqual(selection.selectedEdgeIDs, expected,
                                   "Study \(index), edges \(first) then \(active)")
                    XCTAssertEqual(selection.activeElementID, expected.isEmpty ? nil : active)
                }
            }
            XCTAssertNil(masks.next())
        }
    }

    func testTwoEndpointToggleBeforeCheckerFiltering() throws {
        struct Case: Decodable {
            let domain: ComponentDomain
            let selected, skipped, offset: Int
            let last: Int
            let indices: [Int]
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Fixtures/Parity/endpoint-pairs.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: file))
        XCTAssertEqual(cases.count, 216)
        let mesh = try sheet()
        var scene = DocumentSnapshot.makeEmpty()
        let obj = SceneObject(name: "Sheet", collectionID: scene.rootCollectionID,
                              kind: .mesh(.init(meshID: mesh.meshID)))
        scene.meshes[mesh.meshID] = mesh
        scene.objects[obj.id] = obj
        scene.objectOrder = [obj.id]
        let vertices = mesh.vertices.map(\.id)
        func edge(_ index: Int) throws -> UInt64 {
            let pair = Set([vertices[index], vertices[index+1]])
            return try XCTUnwrap(mesh.edges.first { Set([$0.v0, $0.v1]) == pair }).id
        }
        let elements: [ComponentDomain: [UInt64]] = [
            .vertex: vertices, .edge: try [edge(0), edge(1), edge(2), edge(3)], .face: mesh.faces.map(\.id)
        ]
        func apply(_ domain: ComponentDomain, _ last: Int, _ options: MeshPathOptions) throws -> MeshComponentSelection {
            let ids = try XCTUnwrap(elements[domain])
            var state = SelectionState(mode: .edit, domain: domain,
                                       selectedObjectIDs: [obj.id], activeObjectID: obj.id)
            var group = MeshComponentSelection()
            group[domain] = [ids[0], ids[last]]
            group.active = ids[0]
            state.setComponents(group, for: obj.id)
            try state.selectShortestPath(in: scene, options: options)
            return state.components(for: obj.id)
        }
        for row in cases {
            let ids = try XCTUnwrap(elements[row.domain])
            let options = MeshPathOptions(route: .fewestSteps, selected: row.selected,
                                          skipped: row.skipped, offset: row.offset)
            let result = try apply(row.domain, row.last, options)
            let expected = Set(row.indices.map { ids[$0] })
            XCTAssertEqual(result[row.domain], expected, "\(row)")
            XCTAssertEqual(result.active, expected.isEmpty ? nil : ids[0])
        }
        for (domain, ids) in elements {
            XCTAssertTrue(try apply(domain, 1, .init(route: .fill))[domain].isEmpty)
            XCTAssertTrue(try apply(domain, 1, .init(route: .fewestSteps))[domain].isEmpty)
            XCTAssertEqual(try apply(domain, 2, .init(skipped: 1))[domain], [ids[0], ids[2]])
        }
    }

    /// Quads split along alternating diagonals, on a flat or uneven surface.
    private func triangles(uneven: Bool) throws -> MeshHandle {
        var points = [SIMD3<Double>](), corners = [UInt32]()
        for i in 0..<30 { points.append([Double(i%6),Double(i/6),uneven ? Double((i*7)%5)*0.3 : 0]) }
        for i: UInt32 in 0..<24 where i%6 < 5 {
            corners += i%2 == 0 ? [i,i+1,i+6,i+1,i+7,i+6] : [i,i+1,i+7,i,i+7,i+6]
        }
        return try MeshHandle.buildFromRaw(positions:points,faceCornerCounts:Array(repeating:3,count:40),
            faceVertexIndices:corners).get().mesh
    }

    func testCheckerKeepsAPatternOfTheFullRoute() throws {
        for mesh in [try sheet(),try triangles(uneven:false),try triangles(uneven:true)] {
            for (domain,ids) in [(ComponentDomain.vertex,mesh.vertices.map(\.id)),(.edge,mesh.edges.map(\.id)),
                                 (.face,mesh.faces.map(\.id))] {
                let pairs = [(ids[0],ids[ids.count-1]),(ids[ids.count-1],ids[0]),(ids[2],ids[ids.count/2])]
                for (start,end) in pairs {
                    for route in [MeshPathOptions.Route.distance,.fewestSteps] {
                        for faceStep in [false,true] {
                            let full = try mesh.shortestPath(in:domain,from:start,to:end,
                                options:.init(route:route,faceStep:faceStep))
                            XCTAssertEqual(full.first,start)
                            XCTAssertEqual(full.last,end)
                            for (selected,skipped,offset) in [(1,1,0),(1,2,1),(2,1,-1),(3,2,7),(1,3,-9)] {
                                let options = MeshPathOptions(route:route,faceStep:faceStep,
                                    selected:selected,skipped:skipped,offset:offset)
                                let period = selected + skipped
                                let kept = full.indices.filter { i in
                                    let phase = ((i - 1 + offset) % period + period) % period
                                    return i == 0 || i == full.count-1 || phase >= skipped
                                }.map { full[$0] }
                                XCTAssertEqual(try mesh.shortestPath(in:domain,from:start,to:end,options:options),kept)
                            }
                        }
                    }
                }
            }
        }
    }

    func testRebuiltMeshRepeatsTheRoute() throws {
        // Compare by position in the element lists: each build has its own mesh ID.
        let a = try triangles(uneven:false), b = try triangles(uneven:false)
        XCTAssertNotEqual(a.meshID,b.meshID)
        for (domain,first,second) in [(ComponentDomain.vertex,a.vertices.map(\.id),b.vertices.map(\.id)),
                                      (.edge,a.edges.map(\.id),b.edges.map(\.id)),
                                      (.face,a.faces.map(\.id),b.faces.map(\.id))] {
            for route in [MeshPathOptions.Route.distance,.fewestSteps,.fill] {
                let options = MeshPathOptions(route:route)
                XCTAssertEqual(
                    try a.shortestPath(in:domain,from:first[1],to:first[first.count-2],options:options)
                        .map { first.firstIndex(of:$0) },
                    try b.shortestPath(in:domain,from:second[1],to:second[second.count-2],options:options)
                        .map { second.firstIndex(of:$0) })
            }
        }
    }

    func testFewestEdgeStepsStayMinimalAndConnected() throws {
        for mesh in [try sheet(),try triangles(uneven:true)] {
            let ends = Dictionary(uniqueKeysWithValues: mesh.edges.map { ($0.id,Set([$0.v0,$0.v1])) })
            var touching = [UInt64: [UInt64]]()
            for edge in mesh.edges { for v in [edge.v0,edge.v1] { touching[v,default:[]].append(edge.id) } }
            for start in mesh.edges.map(\.id) {
                // Plain breadth-first counts over edges that share a corner.
                var steps = [start:0], wave = [start]
                while !wave.isEmpty {
                    var next = [UInt64]()
                    for id in wave { for v in ends[id]! { for other in touching[v]! where steps[other] == nil {
                        steps[other] = steps[id]! + 1
                        next.append(other)
                    } } }
                    wave = next
                }
                for end in mesh.edges.map(\.id) where end != start {
                    let path = try mesh.shortestPath(in:.edge,from:start,to:end,options:.init(route:.fewestSteps))
                    XCTAssertEqual(path.count-1,steps[end])
                    XCTAssertEqual(path.first,start)
                    XCTAssertEqual(path.last,end)
                    for (a,b) in zip(path,path.dropFirst()) { XCTAssertEqual(ends[a]!.intersection(ends[b]!).count,1) }
                }
            }
        }
    }

    func testSelectionAtomicityAndPatternBounds() throws {
        let mesh = try sheet()
        let start = mesh.vertices[15].id, end = mesh.vertices[19].id
        var scene = DocumentSnapshot.makeEmpty()
        let a = SceneObject(name:"Active",collectionID:scene.rootCollectionID,kind:.mesh(.init(meshID:mesh.meshID)))
        let other = try sheet()
        let b = SceneObject(name:"Other",collectionID:scene.rootCollectionID,kind:.mesh(.init(meshID:other.meshID)))
        scene.meshes = [mesh.meshID:mesh,other.meshID:other]
        scene.objects = [a.id:a,b.id:b]
        scene.objectOrder = [a.id,b.id]
        var s = SelectionState(mode:.edit,domain:.vertex,selectedObjectIDs:[a.id,b.id],activeObjectID:a.id,
            selectedVertexIDs:[start,end],activeElementID:start)
        var second = MeshComponentSelection()
        second.vertices = [other.vertices[0].id]
        s.setComponents(second,for:b.id)
        let old = s
        XCTAssertThrowsError(try s.selectShortestPath(in:scene))
        XCTAssertEqual(s,old)
        second.vertices.insert(other.vertices[1].id)
        s.setComponents(second,for:b.id)
        try s.selectShortestPath(in:scene,options:.init(selected:2,skipped:2,offset:-1))
        XCTAssertEqual(s.selectedVertexIDs,[start,mesh.vertices[16].id,end])
        XCTAssertEqual(s.activeElementID,start)
        XCTAssertEqual(s.components(for:b.id), MeshComponentSelection())
        XCTAssertThrowsError(try mesh.shortestPath(in:.vertex,from:start,to:end,options:.init(selected:0)))
        XCTAssertThrowsError(try mesh.shortestPath(in:.vertex,from:start,to:end,options:.init(skipped:Int.max)))
        XCTAssertThrowsError(try mesh.shortestPath(in:.vertex,from:start,to:start))
        XCTAssertThrowsError(try mesh.shortestPath(in:.edge,from:start,to:end))
        let small = ResourceBroker(limits:.init(cpuScratchBytes:1))
        XCTAssertThrowsError(try mesh.shortestPath(in:.vertex,from:start,to:end,broker:small))
        XCTAssertEqual(small.snapshot.activeLeases,0)
    }

    func testCannotCrossDisconnectedIslands() throws {
        let mesh = try MeshHandle.buildFromRaw(positions:[[0,0,0],[1,0,0],[0,1,0],[3,0,0],[4,0,0],[4,1,0]],
            faceCornerCounts:[3,3],faceVertexIndices:[0,1,2,3,4,5]).get().mesh
        for route in [MeshPathOptions.Route.distance,.fewestSteps,.fill] {
            let options = MeshPathOptions(route:route)
            XCTAssertThrowsError(try mesh.shortestPath(in:.vertex,from:mesh.vertices[0].id,to:mesh.vertices[4].id,options:options))
            XCTAssertThrowsError(try mesh.shortestPath(in:.face,from:mesh.faces[0].id,to:mesh.faces[1].id,options:options))
            XCTAssertThrowsError(try mesh.shortestPath(in:.edge,from:mesh.edges[0].id,to:mesh.edges[4].id,options:options))
        }
    }
}

final class MeshSimilarityTests: XCTestCase {
    func testOrderedAreaAndPerimeterUseOriginalReferencesOnly() throws {
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[0,0,0],[1,0,0],[1,1,0],[0,1,0],
                        [2,0,0],[3,0,0],[3,1,0],[2,1,0],
                        [4,0,0],[5.5,0,0],[5.5,1,0],[4,1,0],
                        [6,0,0],[8,0,0],[8,1,0],[6,1,0]],
            faceCornerCounts: [4,4,4,4], faceVertexIndices: Array(0...15)).get().mesh
        let ids = mesh.faces.map(\.id), a = ids[0], b = ids[1], c = ids[2], d = ids[3]
        XCTAssertEqual(try mesh.similarComponents(to: [c], by: .faceArea, comparison: .greater), [c, d])
        XCTAssertEqual(try mesh.similarComponents(to: [a], by: .faceArea, comparison: .less), [a, b])
        XCTAssertEqual(try mesh.similarComponents(to: [a, c], by: .faceArea, comparison: .less), [a, b, c])
        XCTAssertEqual(try mesh.similarComponents(to: [c, d], by: .faceArea, comparison: .greater), [c, d])
        XCTAssertEqual(try mesh.similarComponents(to: [d], by: .facePerimeter,
                                                  tolerance: 1, comparison: .greater), [c, d])
        XCTAssertEqual(try mesh.similarComponents(to: [a], by: .faceSides, comparison: .greater), [a])
        XCTAssertThrowsError(try mesh.similarComponents(to: [a], by: .faceMaterial, comparison: .less))
    }

    func testOrderedAdjacencyAndSquaredEdgeThreshold() throws {
        let mesh = MeshHandle.plane(width: 2, depth: 2.25, segX: 2, segZ: 2)
        let point = try XCTUnwrap(mesh.vertices.first { abs($0.position.x) == 1 && abs($0.position.z) == 1.125 })
        XCTAssertEqual(try mesh.similarComponents(to: [point.id], by: .vertexFaces).count, 4)
        XCTAssertEqual(try mesh.similarComponents(to: [point.id], by: .vertexFaces, comparison: .greater).count, 6)
        let edge = try XCTUnwrap(mesh.edges.first { $0.v0 == point.id || $0.v1 == point.id })
        XCTAssertEqual(try mesh.similarComponents(to: [edge.id], by: .edgeFaces).count, 8)
        XCTAssertEqual(try mesh.similarComponents(to: [edge.id], by: .edgeFaces, comparison: .greater).count, 5)
        XCTAssertEqual(try mesh.similarComponents(to: [edge.id], by: .edgeLengthSquared, tolerance: 0.125).count, 6)
        XCTAssertEqual(try mesh.similarComponents(to: [edge.id], by: .edgeLengthSquared, tolerance: 0.265625).count, 12)
    }

    func testSelectSimilarOmitsHiddenFaces() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let box = MeshHandle.cube()
        let a = box.faces[0].id, b = box.faces[1].id
        let mesh = try box.hidingParts([b], in: .face)
        let object = SceneObject(name: "Box", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        scene.meshes[mesh.meshID] = mesh
        scene.objects[object.id] = object
        scene.objectOrder = [object.id]
        var state = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: [object.id],
                                   activeObjectID: object.id, selectedFaceIDs: [a], activeElementID: a)
        try state.selectSimilar(in: scene, by: .facePerimeter, comparison: .greater)
        XCTAssertEqual(state.selectedFaceIDs.count, 5)
        XCTAssertFalse(state.selectedFaceIDs.contains(b))
        XCTAssertEqual(state.activeElementID, a)
    }

    func testDistanceToleranceIsInclusiveAndCannotCascade() throws {
        let box = MeshHandle.cube(size: [1, 1.125, 1.25])
        let points = Dictionary(uniqueKeysWithValues: box.vertices.map { ($0.id, $0.position) })
        let width = Set(box.edges.filter { points[$0.v0]?.x != points[$0.v1]?.x }.map(\.id))
        let height = Set(box.edges.filter { points[$0.v0]?.y != points[$0.v1]?.y }.map(\.id))
        let depth = Set(box.edges.filter { points[$0.v0]?.z != points[$0.v1]?.z }.map(\.id))
        let a = try XCTUnwrap(width.min()), b = try XCTUnwrap(depth.min())
        XCTAssertEqual(try box.similarComponents(to: [a], by: .edgeLength), width)
        XCTAssertEqual(try box.similarComponents(to: [a], by: .edgeLength, tolerance: 0.125), width.union(height))
        XCTAssertEqual(try box.similarComponents(to: [a, b], by: .edgeLength), width.union(depth))
        XCTAssertEqual(try box.similarComponents(to: [b, a], by: .edgeLength, tolerance: 0.125), Set(box.edges.map(\.id)))
        XCTAssertEqual(try box.similarComponents(to: [b], by: .edgeLength, tolerance: 0.125), height.union(depth))
        let e = try box.setEdgeFlags(edgeIDs: [a, b], setFlags: UInt32(PG_EDGE_SEAM.rawValue)).get().mesh
        let sharp = try e.setEdgeFlags(edgeIDs: [a], setFlags: UInt32(PG_EDGE_SHARP.rawValue)).get().mesh
        XCTAssertEqual(try sharp.similarComponents(to: [a], by: .edgeSeam), [a, b])
        XCTAssertEqual(try sharp.similarComponents(to: [a], by: .edgeSharp), [a])
        XCTAssertEqual(try sharp.similarComponents(to: [b], by: .edgeSharp), Set(box.edges.map(\.id)).subtracting([a]))
    }

    func testConcaveAreaMaterialSidesAndSmooth() throws {
        // A concave L and a rectangle each have area 3. The triangle has area 3.5.
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[0,0,0],[2,0,0],[2,1,0],[1,1,0],[1,2,0],[0,2,0],
                        [3,0,0],[6,0,0],[6,1,0],[3,1,0], [7,0,0],[14,0,0],[7,1,0]],
            faceCornerCounts: [6,4,3], faceVertexIndices: Array(0...12), faceMaterialSlots: [0,1,0]).get().mesh
        let a = mesh.faces[0].id, b = mesh.faces[1].id, c = mesh.faces[2].id
        let edited = try mesh.setFaceAttributes(faceIDs: [a, b], smooth: true).get().mesh
        XCTAssertEqual(try edited.similarComponents(to: [a], by: .faceArea), [a, b])
        XCTAssertEqual(try edited.similarComponents(to: [a], by: .faceArea, tolerance: 0.5), [a, b, c])
        XCTAssertEqual(try edited.similarComponents(to: [a], by: .faceSides, tolerance: 100), [a])
        XCTAssertEqual(try edited.similarComponents(to: [a], by: .faceMaterial), [a, c])
        XCTAssertEqual(try edited.similarComponents(to: [a], by: .faceSmooth), [a, b])
    }

    func testValenceMaskAndInputValidation() throws {
        let mesh = MeshHandle.plane(width: 4, depth: 4, segX: 2, segZ: 2)
        let outer = Set(mesh.vertices.filter { abs($0.position.x) == 2 && abs($0.position.z) == 2 }.map(\.id))
        let seed = try XCTUnwrap(outer.min())
        XCTAssertEqual(try mesh.similarComponents(to: [seed], by: .vertexValence), outer)
        XCTAssertEqual(try mesh.similarComponents(to: [seed], by: .vertexMask), Set(mesh.vertices.map(\.id)))
        for bad in [-0.01, 1.01, .nan, .infinity] {
            XCTAssertThrowsError(try mesh.similarComponents(to: [seed], by: .vertexMask, tolerance: bad))
        }
        XCTAssertThrowsError(try mesh.similarComponents(to: [], by: .vertexValence))
        XCTAssertThrowsError(try mesh.similarComponents(to: [seed, UInt64.max], by: .vertexValence))
        let small = ResourceBroker(limits: .init(cpuScratchBytes: 1))
        XCTAssertThrowsError(try mesh.similarComponents(to: [seed], by: .vertexValence, broker: small))
        XCTAssertEqual(small.snapshot.activeLeases, 0)
    }

    func testReferenceScopeAndAtomicFailure() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let a = MeshHandle.cube(), b = MeshHandle.cube(size: [1, 2, 3])
        let objects = [a, b].map { SceneObject(name: "Box", collectionID: scene.rootCollectionID,
                                               kind: .mesh(.init(meshID: $0.meshID))) }
        scene.meshes = [a.meshID: a, b.meshID: b]
        scene.objects = Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0) })
        scene.objectOrder = objects.map(\.id)
        let first = a.faces[1].id, other = objects[1].id
        var state = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: scene.objectOrder,
                                   activeObjectID: objects[0].id, selectedFaceIDs: [first], activeElementID: first)
        var group = MeshComponentSelection()
        group.faces = [.max]
        state.setComponents(group, for: other)
        let original = state
        XCTAssertThrowsError(try state.selectSimilar(in: scene, by: .faceArea))
        XCTAssertThrowsError(try state.selectSimilar(in: scene, by: .edgeLength))
        XCTAssertEqual(state, original)
        group.faces = [b.faces[2].id]
        state.setComponents(group, for: other)
        try state.selectSimilar(in: scene, by: .faceArea)
        XCTAssertEqual(state.selectedFaceIDs.count, 6)
        XCTAssertEqual(state.activeElementID, first)
        XCTAssertEqual(state.components(for: other).faces.count, 2)
        XCTAssertEqual(state.components(for: other).active, b.faces[2].id)
    }
}

final class CheckerDeselectTests: XCTestCase {
    private func grid(_ w: Int, _ h: Int) throws -> MeshHandle {
        var points = [SIMD3<Double>](), corners = [UInt32]()
        for y in 0...h {
            for x in 0...w {
                points.append([Double(x), Double(y), 0])
                let i = (w + 1) * y + x
                if x < w && y < h { corners += [i, i+1, i+w+2, i+w+1].map(UInt32.init) }
            }
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: w*h),
            faceVertexIndices: corners).get().mesh
    }

    func testActiveFaceBandsAndIsland() throws {
        let mesh = try grid(6,3)
        let ids = mesh.faces.map(\.id)
        XCTAssertEqual(try mesh.checkerDeselect(in: .face, selected: Set(ids), active: ids[3], keep: 2),
                       Set([1,2,4,5,6,8,9,10,12,13,15,17].map { ids[$0] }))
        let picks = Set([0,1,2,4,5].map { ids[$0] })
        XCTAssertEqual(try mesh.checkerDeselect(in: .face, selected: picks, active: ids[0], skip: 2, offset: -1),
                       [ids[0],ids[4],ids[5]])
        XCTAssertThrowsError(try mesh.checkerDeselect(in: .face, selected: picks, active: nil, keep: 0))
        XCTAssertThrowsError(try mesh.checkerDeselect(in: .face, selected: [UInt64.max], active: nil))
    }

    func testVertexWaveAndParallelEdgeRing() throws {
        let mesh = try grid(6,1)
        let ids = mesh.vertices.map(\.id)
        XCTAssertEqual(try mesh.checkerDeselect(in: .vertex, selected: Set(ids), active: ids[0], offset: Int.min),
                       Set([1,3,5,7,9,11,13].map { ids[$0] }))
        let ring = try (0..<7).map { i in
            try XCTUnwrap(mesh.edges.first { Set([$0.v0,$0.v1]) == [ids[i],ids[i+7]] }?.id)
        }
        XCTAssertEqual(try mesh.checkerDeselect(in: .edge, selected: Set(ring), active: ring[2]),
                       [ring[1],ring[3],ring[5]])
    }

    func testAllCagesOrNone() throws {
        var scene = DocumentSnapshot.makeEmpty()
        var selection = SelectionState(mode: .edit, domain: .face)
        for _ in 0..<2 {
            let mesh = try grid(6,1)
            let item = SceneObject(name: "Row", collectionID: scene.rootCollectionID,
                                   kind: .mesh(.init(meshID: mesh.meshID)))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[item.id] = item
            selection.selectedObjectIDs.append(item.id)
            if selection.activeObjectID == nil { selection.activeObjectID = item.id }
            var group = MeshComponentSelection()
            group.faces = Set(mesh.faces.map(\.id))
            group.active = mesh.faces.first?.id
            selection.setComponents(group, for: item.id)
        }
        let previous = selection
        try selection.checkerDeselect(in: scene)
        XCTAssertEqual(selection.totalComponentCount, 6)
        XCTAssertNil(selection.activeElementID)
        selection = previous
        scene.objects.removeValue(forKey: try XCTUnwrap(selection.selectedObjectIDs.last))
        XCTAssertThrowsError(try selection.checkerDeselect(in: scene))
        XCTAssertEqual(selection, previous)
    }
}

final class LinkedFlatFaceTests: XCTestCase {
    private func fan() throws -> MeshHandle {
        var row = [SIMD3<Double>.zero]
        for degree in [0.0, 6, 12, 18, 65, 65] {
            let angle = degree * .pi / 180
            row.append(row.last! + SIMD3(cos(angle), 0, sin(angle)))
        }
        var indices = [UInt32]()
        for i in UInt32(0)..<6 { indices += [i, i+1, i+8, i+7] }
        return try MeshHandle.buildFromRaw(positions: row + row.map { $0 + [0,1,0] },
            faceCornerCounts: Array(repeating: 4, count: 6), faceVertexIndices: indices).get().mesh
    }

    func testLocalBendAndMultipleSeeds() throws {
        let mesh = try fan(), f = mesh.faces.map(\.id)
        XCTAssertEqual(try mesh.linkedFlatFaces(from: [f[0]], angleDegrees: 10), Set(f[0..<4]))
        XCTAssertEqual(try mesh.linkedFlatFaces(from: [f[4]], angleDegrees: 5), Set(f[4..<6]))
        XCTAssertEqual(try mesh.linkedFlatFaces(from: [f[3], f[4]], angleDegrees: 10), Set(f))
        XCTAssertEqual(try mesh.linkedFlatFaces(from: [f[4]], angleDegrees: 0), [f[4]])
    }

    func testRightAnglesAndBoundary() throws {
        let cube = MeshHandle.cube(), f = cube.faces.map(\.id)
        XCTAssertEqual(try cube.linkedFlatFaces(from: [f[0]], angleDegrees: 89), [f[0]])
        XCTAssertEqual(try cube.linkedFlatFaces(from: [f[0]], angleDegrees: 90), Set(f))
        let mesh = try MeshHandle.buildFromRaw(positions: [[0,0,0],[1,0,0],[0,1,0],[-1,0,0],[0,-1,0],[0,0,0]],
            faceCornerCounts: [3,3], faceVertexIndices: [0,1,2,5,3,4]).get().mesh
        let first = mesh.faces[0].id
        XCTAssertEqual(try mesh.linkedFlatFaces(from: [first], angleDegrees: 180), [first])
    }

    func testHiddenFaceStopsFlood() throws {
        let mesh = try fan(), f = mesh.faces.map(\.id)
        var flags = mesh.faceSetValues
        flags[2] |= UInt32(PG_FACE_SCULPT_HIDDEN.rawValue)
        let hidden = try mesh.settingFaceSetValues(flags)
        XCTAssertEqual(try hidden.linkedFlatFaces(from: [f[0]], angleDegrees: 180), [f[0], f[1]])
        XCTAssertThrowsError(try hidden.linkedFlatFaces(from: [f[2]]))
    }

    func testAngleInputAndMemoryLimit() throws {
        let mesh = try fan(), seed: Set<UInt64> = [mesh.faces[0].id]
        for angle in [Double.nan, .infinity, -1, 181] {
            XCTAssertThrowsError(try mesh.linkedFlatFaces(from: seed, angleDegrees: angle))
        }
        XCTAssertThrowsError(try mesh.linkedFlatFaces(from: []))
        XCTAssertThrowsError(try mesh.linkedFlatFaces(from: [UInt64.max]))
        let small = ResourceBroker(limits: .init(cpuScratchBytes: 1))
        XCTAssertThrowsError(try mesh.linkedFlatFaces(from: seed, broker: small))
        XCTAssertEqual(small.snapshot.activeLeases, 0)
    }

    func testAtomicSelectionAndRetainedActiveFace() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let a = try fan(), b = MeshHandle.cube()
        let objects = [a,b].map {
            SceneObject(name: "Sample", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: $0.meshID)))
        }
        scene.meshes = [a.meshID: a, b.meshID: b]
        scene.objects = Dictionary(uniqueKeysWithValues: objects.map { ($0.id,$0) })
        scene.objectOrder = objects.map(\.id)
        let first = a.faces[2].id, other = objects[1].id
        var state = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: scene.objectOrder,
                                   activeObjectID: objects[0].id, selectedFaceIDs: [first], activeElementID: first)
        var group = MeshComponentSelection()
        group.faces = [.max]
        state.setComponents(group, for: other)
        let original = state
        XCTAssertThrowsError(try state.selectLinkedFlatFaces(in: scene, angleDegrees: 10))
        XCTAssertEqual(state, original)
        group.faces = [b.faces[2].id]
        state.setComponents(group, for: other)
        try state.selectLinkedFlatFaces(in: scene, angleDegrees: 10)
        XCTAssertEqual(state.selectedFaceIDs.count, 4)
        XCTAssertEqual(state.activeElementID, first)
        XCTAssertEqual(state.components(for: other).faces, group.faces)
    }
}
