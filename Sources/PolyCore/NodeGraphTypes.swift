import Foundation
import simd

// MARK: - Procedural Geometry & Shader Node Graphs (V1.6 / Track C)

public struct NodeGraphID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

public struct NodeID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

public enum NodeSocketType: String, CaseIterable, Codable, Sendable, Hashable {
    case float
    case vec3
    case color
    case geometry
    case points
    case int
    case string
    case curve
}

public enum NodeValue: Sendable, Hashable, Codable {
    case float(Double)
    case int(Int)
    case bool(Bool)
    case vec3(SIMD3<Double>)
    case color(SIMD4<Double>)
    case string(String)

    public var floatValue: Double? {
        switch self {
        case .float(let v): return v
        case .int(let i): return Double(i)
        default: return nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .int(let i): return i
        case .float(let v): return Int(exactly: v.rounded())
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var vec3Value: SIMD3<Double>? {
        if case .vec3(let v) = self { return v }
        return nil
    }

    public var colorValue: SIMD4<Double>? {
        if case .color(let c) = self { return c }
        return nil
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

public struct NodeLink: Sendable, Hashable, Codable, Identifiable {
    public let id: UUID
    public var fromNodeID: NodeID
    public var fromSocket: String
    public var toNodeID: NodeID
    public var toSocket: String

    public init(
        id: UUID = UUID(),
        fromNodeID: NodeID,
        fromSocket: String,
        toNodeID: NodeID,
        toSocket: String
    ) {
        self.id = id
        self.fromNodeID = fromNodeID
        self.fromSocket = fromSocket
        self.toNodeID = toNodeID
        self.toSocket = toSocket
    }
}

public struct NodeGraphCycleError: Error, Sendable, Equatable {
    public let cycleNodeIDs: [NodeID]
    public let cyclePorts: [String]
    public let message: String

    public init(cycleNodeIDs: [NodeID], cyclePorts: [String], message: String) {
        self.cycleNodeIDs = cycleNodeIDs
        self.cyclePorts = cyclePorts
        self.message = message
    }
}

// MARK: - Geometry Node Graph

public enum GeometryNodeKind: String, CaseIterable, Codable, Sendable, Hashable {
    case groupInput
    case groupOutput
    case primitiveCube
    case primitiveSphere
    case primitiveCone
    case primitiveCylinder
    case primitiveGrid
    case primitiveTorus
    case curveSpline
    case transform
    case setPositionNoise
    case extrudeMesh
    case mergeByDistance
    case hairStrands
    case distributePointsOnFaces
    case instanceOnPoints
    case realizeInstances
    case joinGeometry
    case booleanOp
    case subdivide
    case setMaterial
    // The kinds below need a version 2 graph. See GeometryNodeCatalog.swift.
    case curveLine, curveCircle, objectCurve, resampleCurve, trimCurve, setCurveRadius
    case curveToPoints, curveToMesh, meshEdgesToCurve
    case objectInfo, collectionInfo
    case setPosition, deleteGeometry, separateGeometry, switchGeometry
    case translateInstances, rotateInstances, scaleInstances
    case boundingBox, convexHull, triangulate, flipFaces, shadeSmooth
    /// Gives parts a named value for later nodes. See GeometryStoredValue.swift.
    case storeValue, storeOnPoints, storeOnCurve
    /// Other nodes as one. See GeometryNodeGroups.swift.
    case group
}

public struct GeometryNode: Sendable, Hashable, Codable, Identifiable {
    public let id: NodeID
    public var name: String
    public var kind: GeometryNodeKind
    public var canvasPosition: SIMD2<Double>
    public var parameters: [String: NodeValue]
    public var fields: GeometryFieldProgram?
    public var muted: Bool
    /// The group that a group node stands for.
    public var group: NodeGroupID?
    /// What goes in or out, on the input and output of a group.
    public var ports: [GeometryGroupPort]?
    /// Runs the group once for every part of what comes in. See GeometryEachPart.swift.
    public var each: GeometryEachPart?

    public init(
        id: NodeID = NodeID(),
        name: String,
        kind: GeometryNodeKind,
        canvasPosition: SIMD2<Double> = .zero,
        parameters: [String: NodeValue] = [:],
        fields: GeometryFieldProgram? = nil,
        muted: Bool = false,
        group: NodeGroupID? = nil,
        ports: [GeometryGroupPort]? = nil,
        each: GeometryEachPart? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.canvasPosition = canvasPosition
        self.parameters = parameters
        self.fields = fields
        self.muted = muted
        self.group = group
        self.ports = ports
        self.each = each
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(NodeID.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                  kind: try c.decode(GeometryNodeKind.self, forKey: .kind),
                  canvasPosition: try c.decode(SIMD2<Double>.self, forKey: .canvasPosition),
                  parameters: try c.decode([String: NodeValue].self, forKey: .parameters),
                  fields: try c.decodeIfPresent(GeometryFieldProgram.self, forKey: .fields),
                  muted: try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false,
                  group: try c.decodeIfPresent(NodeGroupID.self, forKey: .group),
                  ports: try c.decodeIfPresent([GeometryGroupPort].self, forKey: .ports),
                  each: try c.decodeIfPresent(GeometryEachPart.self, forKey: .each))
    }
}

public struct GeometryNodeGraph: Sendable, Hashable, Codable, Identifiable {
    public let id: NodeGraphID
    public var name: String
    public var nodes: [GeometryNode]
    public var links: [NodeLink]
    public var formatVersion: Int
    /// Settings this graph offers on every object that uses it.
    public var inputs: [GeometryGraphInput]
    /// What this object chose for those settings. A missing entry uses the default.
    public var inputValues: [String: NodeValue]
    /// Color inputs that follow a color of the project's palette, by its slot. Their color is in `inputValues` too.
    public var inputColors: [String: Int] = [:]
    /// The groups that its nodes use, and those that these use.
    public var groups: [GeometryNodeGroup]

    private enum CodingKeys: String, CodingKey { case id, name, nodes, links, formatVersion, inputs, inputValues, inputColors, groups }

    public init(
        id: NodeGraphID = NodeGraphID(),
        name: String = "Geometry Nodes",
        nodes: [GeometryNode] = [],
        links: [NodeLink] = [],
        formatVersion: Int = 2,
        inputs: [GeometryGraphInput] = [],
        inputValues: [String: NodeValue] = [:],
        groups: [GeometryNodeGroup] = []
    ) {
        self.id = id
        self.name = name
        self.nodes = nodes
        self.links = links
        self.formatVersion = formatVersion
        self.inputs = inputs
        self.inputValues = inputValues
        self.groups = groups
    }

    /// Graphs without exposed settings encode as they always have, so their
    /// content hashes and every cache address built from them stay the same.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(nodes, forKey: .nodes)
        try c.encode(links, forKey: .links)
        try c.encode(formatVersion, forKey: .formatVersion)
        if !inputs.isEmpty { try c.encode(inputs, forKey: .inputs) }
        if !inputValues.isEmpty { try c.encode(inputValues, forKey: .inputValues) }
        if !inputColors.isEmpty { try c.encode(inputColors, forKey: .inputColors) }
        if !groups.isEmpty { try c.encode(groups, forKey: .groups) }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(NodeGraphID.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                  nodes: try c.decode([GeometryNode].self, forKey: .nodes),
                  links: try c.decode([NodeLink].self, forKey: .links),
                  formatVersion: try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1,
                  inputs: try c.decodeIfPresent([GeometryGraphInput].self, forKey: .inputs) ?? [],
                  inputValues: try c.decodeIfPresent([String: NodeValue].self, forKey: .inputValues) ?? [:],
                  groups: try c.decodeIfPresent([GeometryNodeGroup].self, forKey: .groups) ?? [])
        inputColors = try c.decodeIfPresent([String: Int].self, forKey: .inputColors) ?? [:]
        // References to objects are text inside node settings, so a library has to be followed by hand.
        if let namespace = decoder.userInfo[LibraryCoding.namespaceKey] as? LibraryNamespace {
            self = remappingReferences(object: { namespace.map($0) }, collection: { namespace.map($0) })
            // Colors from another project cannot follow the palette of this one.
            inputColors = [:]
        }
        if let found = decoder.userInfo[LibraryReferences.key] as? LibraryReferences {
            _ = remappingReferences(object: { found.add($0); return $0 }, collection: { found.add($0); return $0 })
        }
        try validateForEvaluation()
    }

    /// Validates that the graph is a DAG, returning topological execution order or exact cycle ports.
    public func topologicalOrder() -> Result<[NodeID], NodeGraphCycleError> {
        guard Set(nodes.map(\.id)).count == nodes.count else {
            return .failure(NodeGraphCycleError(cycleNodeIDs: [], cyclePorts: [], message: "Duplicate geometry node identifier."))
        }
        return NodeGraphTopology.topologicalOrder(
            nodeIDs: nodes.map(\.id),
            nodeNames: Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.name) }),
            links: links
        )
    }

    public static func makeNoiseDisplacePreset(
        seed: Int = 42,
        scale: Double = 1.5,
        amplitude: Double = 0.25,
        detail: Int = 3
    ) -> GeometryNodeGraph {
        let inputID = NodeID()
        let noiseID = NodeID()
        let outputID = NodeID()
        return GeometryNodeGraph(
            name: "Noise Displace",
            nodes: [
                GeometryNode(id: inputID, name: "Group Input", kind: .groupInput, canvasPosition: SIMD2<Double>(60, 140)),
                GeometryNode(
                    id: noiseID,
                    name: "3D Noise Displace",
                    kind: .setPositionNoise,
                    canvasPosition: SIMD2<Double>(300, 140),
                    parameters: [
                        "seed": .int(seed),
                        "scale": .float(scale),
                        "amplitude": .float(amplitude),
                        "detail": .int(detail)
                    ]
                ),
                GeometryNode(id: outputID, name: "Group Output", kind: .groupOutput, canvasPosition: SIMD2<Double>(560, 140))
            ],
            links: [
                NodeLink(fromNodeID: inputID, fromSocket: "Geometry", toNodeID: noiseID, toSocket: "Geometry"),
                NodeLink(fromNodeID: noiseID, fromSocket: "Geometry", toNodeID: outputID, toSocket: "Geometry")
            ]
        )
    }

    public static func makeScatterPreset(
        seed: Int = 421,
        count: Int = 24,
        minScale: Double = 0.15,
        maxScale: Double = 0.35,
        instanceKind: GeometryNodeKind = .primitiveCone
    ) -> GeometryNodeGraph {
        let inputID = NodeID()
        let distID = NodeID()
        let instPrimID = NodeID()
        let instPtsID = NodeID()
        let joinID = NodeID()
        let outputID = NodeID()
        return GeometryNodeGraph(
            name: "Scatter Instances",
            nodes: [
                GeometryNode(id: inputID, name: "Base Surface", kind: .groupInput, canvasPosition: SIMD2<Double>(40, 100)),
                GeometryNode(
                    id: distID,
                    name: "Distribute Points",
                    kind: .distributePointsOnFaces,
                    canvasPosition: SIMD2<Double>(260, 160),
                    parameters: ["seed": .int(seed), "count": .int(count)]
                ),
                GeometryNode(
                    id: instPrimID,
                    name: "Instance Shape",
                    kind: instanceKind,
                    canvasPosition: SIMD2<Double>(260, 320),
                    parameters: ["radius": .float(0.5), "height": .float(1.4), "segments": .int(10)]
                ),
                GeometryNode(
                    id: instPtsID,
                    name: "Instance on Points",
                    kind: .instanceOnPoints,
                    canvasPosition: SIMD2<Double>(500, 220),
                    parameters: ["seed": .int(seed &+ 17), "minScale": .float(minScale), "maxScale": .float(maxScale), "alignNormal": .bool(true)]
                ),
                GeometryNode(id: joinID, name: "Join Geometry", kind: .joinGeometry, canvasPosition: SIMD2<Double>(740, 140)),
                GeometryNode(id: outputID, name: "Group Output", kind: .groupOutput, canvasPosition: SIMD2<Double>(960, 140))
            ],
            links: [
                NodeLink(fromNodeID: inputID, fromSocket: "Geometry", toNodeID: distID, toSocket: "Geometry"),
                NodeLink(fromNodeID: distID, fromSocket: "Points", toNodeID: instPtsID, toSocket: "Points"),
                NodeLink(fromNodeID: instPrimID, fromSocket: "Geometry", toNodeID: instPtsID, toSocket: "Instance"),
                NodeLink(fromNodeID: inputID, fromSocket: "Geometry", toNodeID: joinID, toSocket: "GeometryA"),
                NodeLink(fromNodeID: instPtsID, fromSocket: "Geometry", toNodeID: joinID, toSocket: "GeometryB"),
                NodeLink(fromNodeID: joinID, fromSocket: "Geometry", toNodeID: outputID, toSocket: "Geometry")
            ],
            formatVersion: 1
        )
    }
}

// MARK: - Shader Node Graph

public enum ShaderNodeKind: String, CaseIterable, Codable, Sendable, Hashable {
    case principledOutput
    case texCoord
    case noiseTexture
    case voronoiTexture
    case checkerTexture
    case waveTexture
    case colorRamp
    case mixColor
    case math
    case fresnel
    case value, rgb, mapping
    case imageTexture, gradientTexture, brickTexture, magicTexture, whiteNoiseTexture
    case colorCurves, hueSaturation, brightnessContrast, gamma, invertColor, separateColor, combineColor, colorToValue
    case separateVector, combineVector, vectorMath, mapRange, clamp
    case bump, normalMap
}

public struct ShaderNode: Sendable, Hashable, Codable, Identifiable {
    public let id: NodeID
    public var name: String
    public var kind: ShaderNodeKind
    public var canvasPosition: SIMD2<Double>
    public var parameters: [String: NodeValue]
    /// The picture of an Image node.
    public var texture: TextureBinding?

    public init(
        id: NodeID = NodeID(),
        name: String,
        kind: ShaderNodeKind,
        canvasPosition: SIMD2<Double> = .zero,
        parameters: [String: NodeValue] = [:],
        texture: TextureBinding? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.canvasPosition = canvasPosition
        self.parameters = parameters
        self.texture = texture
    }
}

public struct ShaderNodeGraph: Sendable, Hashable, Codable, Identifiable {
    public let id: NodeGraphID
    public var name: String
    public var nodes: [ShaderNode]
    public var links: [NodeLink]
    /// V1 uses the original untyped graph. V2 has one typed source of truth.
    public var program: MaterialProgram?
    /// The images made from a visual graph that keeps its material up to date.
    public var maps: ShaderNodeMaps?
    /// A flat group of peers sharing the network up to Base Color. No graph points at another.
    public var colorGroup: NodeGraphID?
    public var formatVersion: Int { program == nil ? 1 : 2 }

    public init(
        id: NodeGraphID = NodeGraphID(),
        name: String = "Shader Nodes",
        nodes: [ShaderNode] = [],
        links: [NodeLink] = [],
        program: MaterialProgram? = nil,
        maps: ShaderNodeMaps? = nil
    ) {
        self.id = id
        self.name = name
        self.nodes = nodes
        self.links = links
        self.program = program
        self.maps = maps
    }

    public func topologicalOrder() -> Result<[NodeID], NodeGraphCycleError> {
        guard nodes.count <= 4096, links.count <= 16384, Set(nodes.map(\.id)).count == nodes.count else {
            return .failure(NodeGraphCycleError(cycleNodeIDs: [], cyclePorts: [], message: "Duplicate or excessive shader nodes."))
        }
        return NodeGraphTopology.topologicalOrder(
            nodeIDs: nodes.map(\.id),
            nodeNames: Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.name) }),
            links: links
        )
    }

    public static func makePreset(_ presetName: String) -> ShaderNodeGraph {
        let tcID = NodeID()
        let texID = NodeID()
        let rampID = NodeID()
        let outID = NodeID()
        switch presetName.lowercased() {
        case "voronoi", "cellular", "alien":
            return ShaderNodeGraph(
                name: "Procedural Voronoi",
                nodes: [
                    ShaderNode(id: tcID, name: "Tex Coord", kind: .texCoord, canvasPosition: SIMD2<Double>(40, 140)),
                    ShaderNode(id: texID, name: "Voronoi", kind: .voronoiTexture, canvasPosition: SIMD2<Double>(240, 140), parameters: ["scale": .float(8.0)]),
                    ShaderNode(id: rampID, name: "Color Ramp", kind: .colorRamp, canvasPosition: SIMD2<Double>(460, 140), parameters: [
                        "colorA": .color(SIMD4<Double>(0.08, 0.22, 0.35, 1.0)),
                        "colorB": .color(SIMD4<Double>(0.25, 0.85, 0.92, 1.0))
                    ]),
                    ShaderNode(id: outID, name: "Principled BSDF", kind: .principledOutput, canvasPosition: SIMD2<Double>(700, 140), parameters: ["metallic": .float(0.25), "roughness": .float(0.32)])
                ],
                links: [
                    NodeLink(fromNodeID: tcID, fromSocket: "UV", toNodeID: texID, toSocket: "Vector"),
                    NodeLink(fromNodeID: texID, fromSocket: "Distance", toNodeID: rampID, toSocket: "Fac"),
                    NodeLink(fromNodeID: rampID, fromSocket: "Color", toNodeID: outID, toSocket: "BaseColor")
                ]
            )
        case "wood", "woodgrain":
            return ShaderNodeGraph(
                name: "Procedural Wood Grain",
                nodes: [
                    ShaderNode(id: tcID, name: "Tex Coord", kind: .texCoord, canvasPosition: SIMD2<Double>(40, 140)),
                    ShaderNode(id: texID, name: "Wood Wave", kind: .waveTexture, canvasPosition: SIMD2<Double>(240, 140), parameters: ["scale": .float(10.0), "distortion": .float(3.2)]),
                    ShaderNode(id: rampID, name: "Wood Ramp", kind: .colorRamp, canvasPosition: SIMD2<Double>(460, 140), parameters: [
                        "colorA": .color(SIMD4<Double>(0.22, 0.11, 0.05, 1.0)),
                        "colorB": .color(SIMD4<Double>(0.58, 0.36, 0.18, 1.0))
                    ]),
                    ShaderNode(id: outID, name: "Principled BSDF", kind: .principledOutput, canvasPosition: SIMD2<Double>(700, 140), parameters: ["metallic": .float(0.0), "roughness": .float(0.55)])
                ],
                links: [
                    NodeLink(fromNodeID: tcID, fromSocket: "UV", toNodeID: texID, toSocket: "Vector"),
                    NodeLink(fromNodeID: texID, fromSocket: "Fac", toNodeID: rampID, toSocket: "Fac"),
                    NodeLink(fromNodeID: rampID, fromSocket: "Color", toNodeID: outID, toSocket: "BaseColor")
                ]
            )
        case "brushedmetal", "metal":
            return ShaderNodeGraph(
                name: "Procedural Brushed Metal",
                nodes: [
                    ShaderNode(id: tcID, name: "Tex Coord", kind: .texCoord, canvasPosition: SIMD2<Double>(40, 140)),
                    ShaderNode(id: texID, name: "Aniso Noise", kind: .noiseTexture, canvasPosition: SIMD2<Double>(240, 140), parameters: ["scale": .float(24.0), "detail": .int(4)]),
                    ShaderNode(id: rampID, name: "Metal Tint", kind: .colorRamp, canvasPosition: SIMD2<Double>(460, 140), parameters: [
                        "colorA": .color(SIMD4<Double>(0.68, 0.71, 0.75, 1.0)),
                        "colorB": .color(SIMD4<Double>(0.88, 0.90, 0.93, 1.0))
                    ]),
                    ShaderNode(id: outID, name: "Principled BSDF", kind: .principledOutput, canvasPosition: SIMD2<Double>(700, 140), parameters: ["metallic": .float(0.95), "roughness": .float(0.24)])
                ],
                links: [
                    NodeLink(fromNodeID: tcID, fromSocket: "UV", toNodeID: texID, toSocket: "Vector"),
                    NodeLink(fromNodeID: texID, fromSocket: "Fac", toNodeID: rampID, toSocket: "Fac"),
                    NodeLink(fromNodeID: rampID, fromSocket: "Color", toNodeID: outID, toSocket: "BaseColor"),
                    NodeLink(fromNodeID: texID, fromSocket: "Fac", toNodeID: outID, toSocket: "Roughness")
                ]
            )
        case "checker":
            return ShaderNodeGraph(
                name: "Procedural Checker",
                nodes: [
                    ShaderNode(id: tcID, name: "Tex Coord", kind: .texCoord, canvasPosition: SIMD2<Double>(40, 140)),
                    ShaderNode(id: texID, name: "Checker", kind: .checkerTexture, canvasPosition: SIMD2<Double>(260, 140), parameters: [
                        "scale": .float(8.0),
                        "colorA": .color(SIMD4<Double>(0.15, 0.16, 0.18, 1.0)),
                        "colorB": .color(SIMD4<Double>(0.88, 0.89, 0.91, 1.0))
                    ]),
                    ShaderNode(id: outID, name: "Principled BSDF", kind: .principledOutput, canvasPosition: SIMD2<Double>(540, 140), parameters: ["metallic": .float(0.0), "roughness": .float(0.45)])
                ],
                links: [
                    NodeLink(fromNodeID: tcID, fromSocket: "UV", toNodeID: texID, toSocket: "Vector"),
                    NodeLink(fromNodeID: texID, fromSocket: "Color", toNodeID: outID, toSocket: "BaseColor")
                ]
            )
        default: // marble
            return ShaderNodeGraph(
                name: "Procedural Marble",
                nodes: [
                    ShaderNode(id: tcID, name: "Tex Coord", kind: .texCoord, canvasPosition: SIMD2<Double>(40, 140)),
                    ShaderNode(id: texID, name: "Marble Wave", kind: .waveTexture, canvasPosition: SIMD2<Double>(240, 140), parameters: ["scale": .float(6.0), "distortion": .float(6.5)]),
                    ShaderNode(id: rampID, name: "Marble Ramp", kind: .colorRamp, canvasPosition: SIMD2<Double>(460, 140), parameters: [
                        "colorA": .color(SIMD4<Double>(0.18, 0.20, 0.24, 1.0)),
                        "colorB": .color(SIMD4<Double>(0.93, 0.91, 0.88, 1.0))
                    ]),
                    ShaderNode(id: outID, name: "Principled BSDF", kind: .principledOutput, canvasPosition: SIMD2<Double>(700, 140), parameters: ["metallic": .float(0.0), "roughness": .float(0.18)])
                ],
                links: [
                    NodeLink(fromNodeID: tcID, fromSocket: "UV", toNodeID: texID, toSocket: "Vector"),
                    NodeLink(fromNodeID: texID, fromSocket: "Fac", toNodeID: rampID, toSocket: "Fac"),
                    NodeLink(fromNodeID: rampID, fromSocket: "Color", toNodeID: outID, toSocket: "BaseColor")
                ]
            )
        }
    }
}

// MARK: - Shared DAG Validator (Cycle Reporting With Exact Ports)

public enum NodeGraphTopology {
    public static func topologicalOrder(
        nodeIDs: [NodeID],
        nodeNames: [NodeID: String],
        links: [NodeLink]
    ) -> Result<[NodeID], NodeGraphCycleError> {
        let validSet = Set(nodeIDs)
        var inDegree: [NodeID: Int] = Dictionary(uniqueKeysWithValues: nodeIDs.map { ($0, 0) })
        var outgoing: [NodeID: [NodeLink]] = [:]

        for link in links {
            guard validSet.contains(link.fromNodeID), validSet.contains(link.toNodeID) else { continue }
            if link.fromNodeID == link.toNodeID {
                let n = nodeNames[link.fromNodeID] ?? link.fromNodeID.uuidString
                let port = "\(n).\(link.fromSocket) -> \(n).\(link.toSocket)"
                return .failure(NodeGraphCycleError(
                    cycleNodeIDs: [link.fromNodeID],
                    cyclePorts: [port],
                    message: "Self-cycle detected at port \(port)."
                ))
            }
            outgoing[link.fromNodeID, default: []].append(link)
            inDegree[link.toNodeID, default: 0] += 1
        }

        var queue = nodeIDs.filter { (inDegree[$0] ?? 0) == 0 }
        var order: [NodeID] = []
        order.reserveCapacity(nodeIDs.count)

        var idx = 0
        while idx < queue.count {
            let cur = queue[idx]
            idx += 1
            order.append(cur)
            for link in outgoing[cur] ?? [] {
                let next = link.toNodeID
                let deg = (inDegree[next] ?? 1) - 1
                inDegree[next] = deg
                if deg == 0 {
                    queue.append(next)
                }
            }
        }

        if order.count == nodeIDs.count {
            return .success(order)
        }

        // Identify exact nodes & ports participating in the cycle
        let remaining = Set(nodeIDs.filter { (inDegree[$0] ?? 0) > 0 })
        let cycleLinks = links.filter { remaining.contains($0.fromNodeID) && remaining.contains($0.toNodeID) }
        let ports = cycleLinks.map { link in
            let fromN = nodeNames[link.fromNodeID] ?? link.fromNodeID.uuidString
            let toN = nodeNames[link.toNodeID] ?? link.toNodeID.uuidString
            return "\(fromN).\(link.fromSocket) -> \(toN).\(link.toSocket)"
        }
        return .failure(NodeGraphCycleError(
            cycleNodeIDs: Array(remaining).sorted(),
            cyclePorts: ports,
            message: "Cycle detected in node graph across ports: \(ports.joined(separator: ", "))"
        ))
    }
}
