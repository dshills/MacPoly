import CryptoKit
import Foundation
import PolyCore
import simd

public enum GeometryFieldInterpreter {
    public static func evaluate(_ program: GeometryFieldProgram, mesh: MeshHandle, domain: GeometryFieldDomain = .face,
                                frame: Int = 0, resume: GeometryFieldCheckpoint? = nil) throws -> GeometryFieldResult {
        try evaluate(program, context: GeometryFieldContext(mesh: mesh), domain: domain, frame: frame, resume: resume)
    }

    public static func evaluate(_ program: GeometryFieldProgram, positions: [SIMD3<Double>], ids: [UInt64],
                                domain: GeometryFieldDomain = .instance, frame: Int = 0,
                                resume: GeometryFieldCheckpoint? = nil) throws -> GeometryFieldResult {
        guard positions.count == ids.count, ids.count <= 2_000_000,
              positions.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }),
              zip(ids, ids.dropFirst()).allSatisfy({ $0 < $1 }) || Set(ids).count == ids.count else {
            throw PolyCoreError.invalidOperation("Point fields need one finite position and a unique stable ID per element.")
        }
        return try evaluate(program, context: GeometryFieldContext(positions: positions, ids: ids),
                            domain: domain, frame: frame, resume: resume)
    }

    static func evaluate(_ program: GeometryFieldProgram, context: GeometryFieldContext,
                         domain: GeometryFieldDomain, frame: Int, resume: GeometryFieldCheckpoint? = nil,
                         storedDigest: Data? = nil) throws -> GeometryFieldResult {
        try program.validate()
        let ids = try context.ids(domain)
        let start = resume?.frame ?? 0
        guard (0...10_000_000).contains(frame), start >= 0, start <= frame else {
            throw PolyCoreError.invalidOperation("Use frame 0–10000000 at or after the simulation checkpoint.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var hash = SHA256()
        hash.update(data: try encoder.encode(program))
        hash.update(data: Data(domain.rawValue.utf8))
        // A stateless field has no data to resume and needs no geometry
        // digest. In particular avoid hashing millions of unused positions.
        if !program.usesSimulation {
            guard resume == nil || resume?.states.isEmpty == true else {
                throw PolyCoreError.invalidOperation("Unexpected state on a stateless field.")
            }
        } else if let mesh = context.mesh {
            hash.update(data: mesh.contentHashData)
        } else {
            ids.withUnsafeBytes { hash.update(bufferPointer: $0) }
            // SIMD3 storage has a padding lane. It must not enter a cache key.
            var batch: [SIMD4<Double>] = []
            batch.reserveCapacity(4096)
            for point in context.positions {
                batch.append(SIMD4(point, 0))
                if batch.count == 4096 {
                    batch.withUnsafeBytes { hash.update(bufferPointer: $0) }
                    batch.removeAll(keepingCapacity: true)
                }
            }
            if !batch.isEmpty { batch.withUnsafeBytes { hash.update(bufferPointer: $0) } }
        }
        if program.usesSimulation {
            // A bake holds its input columns fixed and computes this once for the whole timeline.
            let stored = try storedDigest ?? storedInputDigest(program, domain: domain, curveSpots: context.curveSpots, readerIDs: { ids }) {
                try context.lookups?.stored?() ?? .init()
            }
            if !stored.isEmpty { hash.update(data: stored) }
            // A resumed state must come from the same surroundings too.
            if let digest = context.lookups?.digest, !digest.isEmpty { hash.update(data: Data(digest.utf8)) }
            if let places = context.parameters { places.withUnsafeBytes { hash.update(bufferPointer: $0) } }
            if let tangents = context.tangents { tangents.map { SIMD4($0, 0) }.withUnsafeBytes { hash.update(bufferPointer: $0) } }
        }
        let signature = Data(hash.finalize())
        if let resume, resume.signature != signature {
            throw PolyCoreError.invalidOperation("The checkpoint does not match the field program, domain or input geometry.")
        }
        let run = FieldRun(program, context: context, frame: frame, resume: resume)
        let bindings = Dictionary(uniqueKeysWithValues: program.sockets.map { ($0.id, FieldColumn.uniform($0.value)) })
        let scope = FieldScope(run: run, nodes: program.nodes, bindings: bindings, domain: domain)
        var columns: [String: FieldColumn] = [:]
        for key in program.outputs.keys.sorted() {
            let result = try scope.resolve(program.outputs[key]!, on: domain)
            if key == "density" {
                let negative = switch result {
                case .uniform(let x): (x.floatValue ?? 0) < 0
                case .floats(let values): values.contains { $0 < 0 }
                case .ints(let values): values.contains { $0 < 0 }
                default: false
                }
                if negative { throw PolyCoreError.invalidOperation("Density must be nonnegative.") }
            }
            columns[key] = result
        }
        if let resume, resume.states.keys != run.states.keys {
            throw PolyCoreError.invalidOperation("Unexpected simulation checkpoint entries.")
        }
        let checkpoint = GeometryFieldCheckpoint(frame: frame, signature: signature, states: run.states)
        return GeometryFieldResult(ids: ids, domain: domain, checkpoint: checkpoint,
                                   evaluatedNodes: run.evaluated, reusedExpressions: run.reused, columns: columns)
    }

    /// Even a zero-step bake depends on reads inside the zone body. Identify
    /// source layers before adaptation, without evaluating unused field branches.
    static func storedInputDigest(_ program: GeometryFieldProgram, domain: GeometryFieldDomain,
                                  curveSpots: [CurveSpot]? = nil, readerIDs: () throws -> [UInt64],
                                  read: () throws -> StoredValueFlow.Held) throws -> Data {
        var names = Set<String>()
        func collect(_ nodes: [GeometryFieldNode]) {
            for node in nodes where node.op == .storedValue {
                if let name = node.value?.stringValue { names.insert(name) }
            }
        }
        collect(program.nodes)
        for group in program.groups { collect(group.nodes) }
        guard !names.isEmpty else { return Data() }
        let held = try read()
        let mesh = domain != .point && domain != .instance
        var hash = SHA256()
        var readers: [UInt64]?
        for name in names.sorted() {
            hash.update(data: Data("\(name.utf8.count):\(name)".utf8))
            if mesh, let layer = held.mesh?.layers[name] {
                hash.update(data: Data("mesh:\(layer.domain.rawValue):".utf8))
                try layer.column.updateSimulationHash(&hash)
            } else if let spots = curveSpots, let layer = held.curve.layers[name] {
                hash.update(data: Data("curve:\(spots.count):".utf8))
                for start in stride(from: 0, to: spots.count, by: 2048) {
                    let end = min(start + 2048, spots.count)
                    try layer.column(at: Array(spots[start..<end])).updateSimulationHash(&hash)
                }
            } else if !mesh, curveSpots == nil, let layer = held.rows.layers[name] {
                // Layers on copies can have a different row order from the reader.
                hash.update(data: Data("rows:\(layer.rows.ids.count):".utf8))
                try FieldColumn.hashRows(layer.rows.ids, into: &hash)
                try layer.column.updateSimulationHash(&hash)
                // Numeric defaults are always zero. A missing color can be
                // transparent or opaque black, even with identical explicit rows.
                if layer.column.type == .color, layer.joinedRows != nil || held.rowsMayOmitCopies {
                    let ids = try readers ?? readerIDs()
                    readers = ids
                    try hashImplicitAlpha(layer, readers: ids, into: &hash)
                }
            } else {
                // Painted color fallback is already covered by the mesh hash.
                hash.update(data: Data("absent:".utf8))
            }
        }
        return Data(hash.finalize())
    }

    // Reader IDs already enter the simulation signature in order. Only
    // include defaults the field can actually see, in bounded batches.
    private static func hashImplicitAlpha(_ layer: StoredRowValues.Layer, readers: [UInt64], into hash: inout SHA256) throws {
        guard readers != layer.rows.ids else { return }
        let explicit = layer.rows.index
        var alpha = [UInt8]()
        var started = false
        for (i, id) in readers.enumerated() {
            if i & 16383 == 0 { try Task.checkCancellation() }
            guard explicit[id] == nil else { continue }
            if !started {
                hash.update(data: Data("implicit-alpha:v1:".utf8))
                started = true
            }
            // Outside the joined component the field uses .nothing(.color).
            alpha.append(layer.value(id)?.colorValue?.w == 0 ? 0 : 1)
            if alpha.count == 16384 {
                alpha.withUnsafeBytes { hash.update(bufferPointer: $0) }
                alpha.removeAll(keepingCapacity: true)
            }
        }
        if !alpha.isEmpty { alpha.withUnsafeBytes { hash.update(bufferPointer: $0) } }
    }
}

private final class FieldRun {
    let groups: [String: GeometryFieldGroup]
    let context: GeometryFieldContext
    let frame: Int
    let resume: GeometryFieldCheckpoint?
    var states: [String: FieldColumn] = [:]
    var evaluated = 0
    var reused = 0

    init(_ program: GeometryFieldProgram, context: GeometryFieldContext, frame: Int, resume: GeometryFieldCheckpoint?) {
        self.groups = Dictionary(uniqueKeysWithValues: program.groups.map { ($0.id, $0) })
        self.context = context
        self.frame = frame
        self.resume = resume
    }
}

private final class FieldScope {
    typealias Domain = GeometryFieldDomain
    private let run: FieldRun
    private let nodes: [String: GeometryFieldNode]
    private let captures: [String: String]
    private let bindings: [String: FieldColumn]
    private let scopeDomain: Domain
    private var memo: [Domain: [String: FieldColumn]] = [:]
    private var expressions: [Domain: [GeometryFieldNode: FieldColumn]] = [:]

    init(run: FieldRun, nodes: [GeometryFieldNode], bindings: [String: FieldColumn], domain: Domain) {
        self.run = run
        self.nodes = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        self.bindings = bindings
        self.scopeDomain = domain
        var named: [String: String] = [:]
        for node in nodes where node.op == .capture {
            if let key = node.key { named[key] = node.id }
        }
        captures = named
    }

    // Worker queues have a small stack. Keep pending operands on the heap so
    // each ordinary instruction finishes before another enters execute().
    private enum Work {
        case visit(String, Domain)
        case choose(GeometryFieldNode, Domain)
        case finish(GeometryFieldNode, Domain, GeometryFieldNode)
    }

    func resolve(_ id: String, on domain: Domain) throws -> FieldColumn {
        var work: [Work] = [.visit(id, domain)]
        // Groups nest. Only this loop stays on the stack while a body runs.
        while let group = try advance(&work) {
            store(try evaluateGroup(group.node, on: group.domain), for: group)
        }
        return try resolved(id, on: domain)
    }

    private typealias Finished = (node: GeometryFieldNode, domain: Domain, key: GeometryFieldNode)

    private func store(_ result: FieldColumn, for item: Finished) {
        memo[item.domain, default: [:]][item.node.id] = result
        expressions[item.domain, default: [:]][item.key] = result
    }

    /// Runs instructions until the work is done or a group has all its inputs.
    private func advance(_ work: inout [Work]) throws -> Finished? {
        while let item = work.popLast() {
            switch item {
            case let .visit(source, d):
                if memo[d]?[source] != nil { continue }
                guard let node = nodes[source] else {
                    throw PolyCoreError.invalidOperation("Unknown field source '\(source)'.")
                }
                let key = GeometryFieldNode(node.op == .simulationZone ? source : "", node.op, inputs: node.inputs,
                                            value: node.value, key: node.key, domain: node.domain,
                                            iterations: node.iterations, muted: node.muted)
                if let cached = expressions[d]?[key] {
                    run.reused += 1
                    memo[d, default: [:]][source] = cached
                    continue
                }
                run.evaluated += 1
                guard run.evaluated <= 500_000 else { throw PolyCoreError.invalidOperation("Field instruction budget exceeded.") }
                work.append(.finish(node, d, key))
                if let bypass = bypass(node) {
                    work.append(.visit(bypass, d))
                } else if node.op == .select {
                    work.append(.choose(node, d))
                    work.append(.visit(node.inputs["condition"]!, d))
                } else if node.op == .attribute {
                    work.append(.visit(captures[node.key!]!, d))
                } else if node.op == .capture {
                    work.append(.visit(node.inputs["value"]!, node.domain ?? d))
                } else {
                    for port in node.inputs.keys.sorted().reversed() {
                        work.append(.visit(node.inputs[port]!, d))
                    }
                }
            case let .choose(node, d):
                // A uniform condition must never run the inactive branch.
                if case .uniform(.bool(let condition)) = memo[d]?[node.inputs["condition"]!] {
                    work.append(.visit(node.inputs[condition ? "a" : "b"]!, d))
                } else {
                    work.append(.visit(node.inputs["b"]!, d))
                    work.append(.visit(node.inputs["a"]!, d))
                }
            case let .finish(node, d, key):
                let result: FieldColumn
                if let source = bypass(node) {
                    result = try resolved(source, on: d)
                } else if node.op == .group || node.op == .repeatZone || node.op == .simulationZone {
                    return (node, d, key)
                } else {
                    result = try execute(node, on: d)
                }
                store(result, for: (node, d, key))
            }
        }
        return nil
    }

    private func resolved(_ id: String, on domain: Domain) throws -> FieldColumn {
        guard let column = memo[domain]?[id] else {
            throw PolyCoreError.invalidOperation("Missing evaluated field input '\(id)'.")
        }
        return column
    }

    private func bypass(_ node: GeometryFieldNode) -> String? {
        guard node.muted else { return nil }
        return node.inputs["a"] ?? node.inputs["value"] ?? node.inputs["initial"]
    }

    // The program validator proves every port exists and carries its expected
    // type before this interpreter allocates a single dense result.
    private func execute(_ node: GeometryFieldNode, on domain: Domain) throws -> FieldColumn {
        let ctx = run.context
        let ids = try ctx.ids(domain)
        let count = ids.count
        func arg(_ key: String) throws -> FieldColumn { try resolved(node.inputs[key]!, on: domain) }
        func compute(_ type: GeometryFieldType, _ sources: [FieldColumn], _ block: (Int) throws -> NodeValue) throws -> FieldColumn {
            let uniform = !sources.isEmpty && sources.allSatisfy(\.isUniform)
            try ctx.reserve(uniform ? 1 : count, stride: type == .vec3 || type == .color ? 32 : 8)
            return try .make(type, count: count, uniform: uniform, body: block)
        }
        switch node.op {
        case .constant: return .uniform(node.value!)
        case .input: return try ctx.adapt(bindings[node.key!]!, from: scopeDomain, to: domain)
        case .index: try ctx.reserve(count); return .ints(Array(0..<count))
        case .elementID: try ctx.reserve(count); return .ints(ids.map { Int(truncatingIfNeeded: $0) })
        case .position, .normal, .mask, .uv, .faceArea, .edgeLength, .materialIndex:
            return try ctx.source(node.op, domain: domain)
        case .random:
            let seeds = try arg("seed")
            try ctx.reserve(count)
            func random(_ id: UInt64, seed: Int) -> Double {
                // Mix independently by stable ID, never by traversal order.
                var x = id &+ (UInt64(truncatingIfNeeded: seed) &* 0x9e3779b97f4a7c15) &+ 0x9e3779b97f4a7c15
                x = (x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
                x = (x ^ (x >> 27)) &* 0x94d049bb133111eb
                return Double((x ^ (x >> 31)) >> 11) * 0x1p-53
            }
            if case .uniform(.int(let seed)) = seeds { return .floats(ids.map { random($0, seed: seed) }) }
            return .floats(ids.indices.map { random(ids[$0], seed: seeds[$0].intValue!) })
        case .add, .subtract, .multiply, .divide, .minimum, .maximum, .lessThan, .greaterThan:
            let a = try arg("a"), b = try arg("b")
            if case .floats(let xs) = a, case .uniform(let scalar) = b, let y = scalar.floatValue {
                if node.op == .lessThan { try ctx.reserve(count, stride: 1); return .bools(xs.map { $0 < y }) }
                if node.op == .greaterThan { try ctx.reserve(count, stride: 1); return .bools(xs.map { $0 > y }) }
            }
            return try compute(node.op == .lessThan || node.op == .greaterThan ? .bool : .float, [a, b]) { i in
                let x = a[i].floatValue!, y = b[i].floatValue!
                switch node.op {
                case .add: return .float(x + y)
                case .subtract: return .float(x - y)
                case .multiply: return .float(x * y)
                case .divide:
                    guard y != 0 else { throw PolyCoreError.invalidOperation("Division by zero at '\(node.id).b'.") }
                    return .float(x / y)
                case .minimum: return .float(min(x, y))
                case .maximum: return .float(max(x, y))
                case .lessThan: return .bool(x < y)
                default: return .bool(x > y)
                }
            }
        case .equal, .and, .or:
            let a = try arg("a"), b = try arg("b")
            return try compute(.bool, [a,b]) { i in
                if node.op == .equal { return .bool(a[i] == b[i]) }
                let x = a[i].boolValue!, y = b[i].boolValue!
                return .bool(node.op == .and ? x && y : x || y)
            }
        case .not:
            let a = try arg("value")
            return try compute(.bool, [a]) { .bool(!a[$0].boolValue!) }
        case .select:
            let mask = try arg("condition")
            if case .uniform(.bool(let condition)) = mask { return try arg(condition ? "a" : "b") }
            let a = try arg("a"), b = try arg("b")
            return try compute(a.type!, [mask, a, b]) { mask[$0].boolValue! ? a[$0] : b[$0] }
        case .x, .y, .z, .length:
            let v = try arg("vector")
            return try compute(.float, [v]) { i in
                let p = v[i].vec3Value!
                switch node.op {
                case .x: return .float(p.x)
                case .y: return .float(p.y)
                case .z: return .float(p.z)
                default: return .float(simd_length(p))
                }
            }
        case .mixColor:
            let a = try arg("a"), b = try arg("b"), factor = try arg("factor")
            if case .uniform(.color(let x)) = a, case .uniform(.color(let y)) = b, case .floats(let f) = factor {
                try ctx.reserve(count, stride: 32)
                let delta = y - x
                let colors = try f.map { t in
                    let mixed = x + delta * t
                    guard mixed.x.isFinite && mixed.y.isFinite && mixed.z.isFinite && mixed.w.isFinite else {
                        throw PolyCoreError.invalidOperation("Non-finite color on '\(node.id)'.")
                    }
                    return mixed
                }
                return .colors(colors)
            }
            return try compute(.color, [a,b,factor]) { i in
                let x = a[i].colorValue!, y = b[i].colorValue!
                return .color(x + (y - x) * factor[i].floatValue!)
            }
        case .curveParameter, .curveTangent:
            return try ctx.source(node.op, domain: domain)
        case .sine, .cosine, .power, .modulo, .floor, .absolute, .clamp, .mapRange, .dot, .cross, .normalize,
             .scaleVector, .addVectors, .subtractVectors, .combine, .noise, .voronoi:
            let ports = try node.op.scenePorts.map(arg)
            let type: GeometryFieldType = switch node.op {
            case .cross, .normalize, .scaleVector, .addVectors, .subtractVectors, .combine: .vec3
            default: .float
            }
            let easing = node.key.flatMap(FieldEasing.init(rawValue:)) ?? .linear
            if node.op == .noise || node.op == .voronoi { try ctx.reserve(count, stride: 0) }
            return try compute(type, ports) { i in try FieldMath.value(node, ports.map { $0[i] }, easing: easing) }
        case .nearestPosition, .nearestNormal, .nearestDistance, .sampleNearest,
             .raycastPosition, .raycastNormal, .raycastDistance, .raycastHit:
            let ports = try node.op.scenePorts.map(arg)
            guard let lookups = ctx.lookups else {
                throw PolyCoreError.invalidOperation("“\(node.op.title)” reads another object, which is not available here.")
            }
            let sampled = node.value?.stringValue.flatMap(FieldSurfaceAttribute.init(rawValue:))
            let reach = node.value?.floatValue ?? 1e6
            let type: GeometryFieldType = switch node.op {
            case .sampleNearest: sampled!.type
            case .nearestDistance, .raycastDistance: .float
            case .raycastHit: .bool
            default: .vec3
            }
            let uniform = ports.allSatisfy(\.isUniform)
            let rows = uniform ? 1 : count
            // The result and the parallel scratch values.
            try ctx.reserve(rows, stride: 96)
            let chunk = 1024
            @Sendable func range(_ block: Int) -> Range<Int> { block * chunk..<min((block + 1) * chunk, rows) }
            let blocks = (rows + chunk - 1) / chunk
            // Each block is remembered by itself. A scatter with another count keeps its first points.
            let base = uniform ? nil : try lookups.memoryBase(node)
            let keys = base.map { base in ParallelWork.map(count: blocks) { [ports] in GeometrySurfaceLookups.memoryKey(base, ports: ports, rows: range($0)) } }
            let known = keys?.map { $0.flatMap(GeometryLookupMemory.shared.column) } ?? Array(repeating: nil, count: blocks)
            let missing = known.indices.filter { known[$0] == nil }
            let target = missing.isEmpty ? nil : try lookups.target(node.key, reader: node.op.title)
            let op = node.op
            let found = ParallelWork.map(count: missing.count) { [ports] item in
                let target = target!
                return range(missing[item]).map { i -> NodeValue in
                    let point = ports[0][i].vec3Value!
                    if op.scenePorts.count == 1 {
                        guard let hit = target.index.nearest(to: point) else { return .bool(false) }
                        switch op {
                        case .nearestPosition: return .vec3(hit.point)
                        case .nearestNormal: return .vec3(hit.normal)
                        case .nearestDistance: return .float(hit.distance)
                        default: return target.sample(sampled!, at: hit)
                        }
                    }
                    let direction = ports[1][i].vec3Value!
                    let hit = simd_length_squared(direction) > 1e-24
                        ? target.index.raycast(origin: point, direction: direction, maxDistance: reach) : nil
                    switch op {
                    case .raycastPosition: return .vec3(hit?.point ?? point)
                    case .raycastNormal: return .vec3(hit?.normal ?? .zero)
                    case .raycastDistance: return .float(hit?.distance ?? reach)
                    default: return .bool(hit != nil)
                    }
                }
            }
            try Task.checkCancellation()
            var fresh = Array(repeating: 0, count: blocks)
            for (item, block) in missing.enumerated() { fresh[block] = item }
            let column = try FieldColumn.make(type, count: count, uniform: uniform) { i in
                known[i / chunk]?[i % chunk] ?? found[fresh[i / chunk]][i % chunk]
            }
            for block in missing {
                if let key = keys?[block] { GeometryLookupMemory.shared.store(column.rows(range(block)), for: key) }
            }
            return column
        case .capture:
            let source = node.domain ?? domain
            let values = try resolved(node.inputs["value"]!, on: source)
            return try ctx.adapt(values, from: source, to: domain)
        case .storedValue: return try ctx.stored(node, domain: domain)
        case .attribute: return try resolved(captures[node.key!]!, on: domain)
        case .group, .repeatZone, .simulationZone:
            preconditionFailure("Group instructions run outside the arithmetic interpreter.")
        }
    }

    private func evaluateGroup(_ node: GeometryFieldNode, on domain: Domain) throws -> FieldColumn {
        let count = try run.context.ids(domain).count
        func arg(_ key: String) throws -> FieldColumn { try resolved(node.inputs[key]!, on: domain) }
        let body = run.groups[node.key!]!
        var bound: [String: FieldColumn] = [:]
        for socket in body.sockets {
            if node.inputs[socket.id] != nil { bound[socket.id] = try arg(socket.id) }
            else { bound[socket.id] = .uniform(socket.value) }
        }
        func step() throws -> FieldColumn {
            let local = FieldScope(run: run, nodes: body.nodes, bindings: bound, domain: domain)
            return try local.resolve(body.output, on: domain)
        }
        if node.op == .group { return try step() }
        let simulation = node.op == .simulationZone
        let key = domain.rawValue + "/" + node.id
        let start = simulation ? run.resume?.frame ?? 0 : 0
        let end = simulation ? run.frame : node.iterations!
        guard end - start <= 4096 else {
            throw PolyCoreError.invalidOperation("Run at most 4096 steps before saving a simulation checkpoint.")
        }
        var state = try arg("initial")
        if simulation, let checkpoint = run.resume {
            guard let restored = checkpoint.states[key], restored.valid(count: count, type: state.type) else {
                throw PolyCoreError.invalidOperation("Missing or incompatible state for simulation '\(node.id)'.")
            }
            state = restored
        }
        for i in start..<end {
            try Task.checkCancellation()
            bound["state"] = state
            bound["step"] = .uniform(.int(i))
            state = try step()
        }
        if simulation { run.states[key] = state }
        return state
    }
}
