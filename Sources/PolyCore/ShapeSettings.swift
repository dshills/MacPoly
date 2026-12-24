/// One setting of a basic shape. The Add panel, the inspector and MCP all read these.
public struct ShapeSetting: Sendable, Identifiable, Equatable {
    public enum Kind: Sendable, Equatable { case length, count(ClosedRange<Int>), flag }
    public let id: String, title: String, kind: Kind, value: Double

    init(_ id: String, _ title: String, _ value: Double) { self.init(id, title, .length, value) }
    init(_ id: String, _ title: String, _ value: UInt32, _ range: ClosedRange<Int>) { self.init(id, title, .count(range), Double(value)) }
    init(_ id: String, _ title: String, _ value: Bool) { self.init(id, title, .flag, value ? 1 : 0) }
    private init(_ id: String, _ title: String, _ kind: Kind, _ value: Double) { self.id = id; self.title = title; self.kind = kind; self.value = value }

    /// Why a new value cannot be used, or nil.
    public func problem(with value: Double) -> String? {
        switch kind {
        case .length: return value.isFinite && value >= 0 ? nil : "\(title) must be a number of zero or more."
        case .count(let range):
            return value == value.rounded() && value >= Double(range.lowerBound) && value <= Double(range.upperBound)
                ? nil : "\(title) must be a whole number from \(range.lowerBound) to \(range.upperBound)."
        case .flag: return value == 0 || value == 1 ? nil : "\(title) must be on or off."
        }
    }
}

extension PrimitiveKind {
    /// Every basic shape with its usual settings, by the name MCP uses.
    public static let basicShapes: [(name: String, kind: PrimitiveKind)] = [
        ("cube", .cube()), ("plane", .plane()), ("circle", .circle()), ("uvSphere", .uvSphere()), ("geoSphere", .geoSphere()),
        ("cylinder", .cylinder()), ("cone", .cone()), ("torus", .torus())
    ]

    /// The name MCP uses.
    public var shapeName: String {
        switch self {
        case .cube: "cube"
        case .plane: "plane"
        case .circle: "circle"
        case .uvSphere: "uvSphere"
        case .geoSphere: "geoSphere"
        case .cylinder: "cylinder"
        case .cone: "cone"
        case .torus: "torus"
        }
    }

    public var settings: [ShapeSetting] {
        let around = 3...512
        switch self {
        case .cube(let size):
            return [.init("width", "Width", size.x), .init("height", "Height", size.y), .init("depth", "Depth", size.z)]
        case .plane(let width, let depth, let x, let z):
            return [.init("width", "Width", width), .init("depth", "Depth", depth), .init("segX", "Columns", x, 1...512), .init("segZ", "Rows", z, 1...512)]
        case .circle(let radius, let segments, let fan):
            return [.init("radius", "Radius", radius), .init("segments", "Segments", segments, around), .init("fan", "Triangles from Center", fan)]
        case .uvSphere(let radius, let segments, let rings):
            return [.init("radius", "Radius", radius), .init("segments", "Segments", segments, around), .init("rings", "Rings", rings, 2...256)]
        case .geoSphere(let radius, let divisions):
            return [.init("radius", "Radius", radius), .init("divisions", "Detail", divisions, 1...64)]
        case .cylinder(let radius, let height, let segments, let caps):
            return [.init("radius", "Radius", radius), .init("height", "Height", height), .init("segments", "Segments", segments, around), .init("capEnds", "Closed Ends", caps)]
        case .cone(let bottom, let top, let height, let segments, let caps):
            return [.init("radiusBottom", "Bottom Radius", bottom), .init("radiusTop", "Top Radius", top), .init("height", "Height", height),
                    .init("segments", "Segments", segments, around), .init("capEnds", "Closed Ends", caps)]
        case .torus(let major, let minor, let segments, let sides):
            return [.init("majorRadius", "Radius", major), .init("minorRadius", "Thickness", minor), .init("segments", "Segments", segments, around),
                    .init("minorSegments", "Sides", sides, 3...256)]
        }
    }

    /// The shape with other values. Settings it does not have, and values out of range, are refused.
    public func setting(_ changes: [String: Double]) throws -> PrimitiveKind {
        let known = settings
        if let extra = changes.keys.filter({ id in !known.contains { $0.id == id } }).min() {
            throw PolyCoreError.invalidOperation("A \(defaultName.lowercased()) has no setting '\(extra)'. It has \(known.map(\.id).joined(separator: ", ")).")
        }
        for item in known { if let value = changes[item.id], let problem = item.problem(with: value) { throw PolyCoreError.invalidOperation(problem) } }
        func n(_ id: String) -> Double { changes[id] ?? known.first { $0.id == id }?.value ?? 0 }
        func c(_ id: String) -> UInt32 { UInt32(clamping: Int(n(id))) }
        switch self {
        case .cube: return .cube(size: [n("width"), n("height"), n("depth")])
        case .plane: return .plane(width: n("width"), depth: n("depth"), segX: c("segX"), segZ: c("segZ"))
        case .circle: return .circle(radius: n("radius"), segments: c("segments"), fan: n("fan") != 0)
        case .uvSphere: return .uvSphere(radius: n("radius"), segments: c("segments"), rings: c("rings"))
        case .geoSphere: return .geoSphere(radius: n("radius"), divisions: c("divisions"))
        case .cylinder: return .cylinder(radius: n("radius"), height: n("height"), segments: c("segments"), capEnds: n("capEnds") != 0)
        case .cone: return .cone(radiusBottom: n("radiusBottom"), radiusTop: n("radiusTop"), height: n("height"), segments: c("segments"), capEnds: n("capEnds") != 0)
        case .torus: return .torus(majorRadius: n("majorRadius"), minorRadius: n("minorRadius"), majorSegments: c("segments"), minorSegments: c("minorSegments"))
        }
    }
}
