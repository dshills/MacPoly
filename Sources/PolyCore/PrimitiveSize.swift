import Foundation

extension PrimitiveKind {
    /// The shapes a script can add, by the names it uses.
    @_spi(Automation) public static let scriptNames: Set<String> = ["cube", "plane", "sphere", "cylinder", "cone", "torus", "circle", "geoSphere"]

    /// A shape with this width, height and depth in meters. Without a size it is the shape the Add menu makes.
    /// The size goes into the shape itself, so that its scale stays 1 and bevels and insets come out even.
    @_spi(Automation) public init(_ name: String, size: SIMD3<Double>?) throws {
        func refuse(_ reason: String) -> PolyCoreError { .invalidOperation("'size' \(reason)") }
        guard let size else {
            self = switch name {
            case "plane": .plane()
            case "sphere": .uvSphere()
            case "cylinder": .cylinder()
            case "cone": .cone()
            case "torus": .torus()
            case "circle": .circle()
            case "geoSphere": .geoSphere()
            default: .cube()
            }
            return
        }
        let isFlat = name == "plane" || name == "circle"
        guard size.isFinite, size.x > 1e-5, size.z > 1e-5, size.x <= 1e6, size.y <= 1e6, size.z <= 1e6 else {
            throw refuse("must be the width, height and depth in meters, from 0.00001 to 1000000.")
        }
        guard isFlat ? size.y == 0 : size.y > 1e-5 else {
            throw refuse(isFlat ? "of a \(name) has no height. Use 0 for the middle number." : "needs a height, the middle number, above 0.")
        }
        // Everything but a cube and a plane is round from above.
        guard name == "cube" || name == "plane" || abs(size.x - size.z) <= 1e-9 * size.x else {
            throw refuse("of a \(name) needs the same width and depth. To make it oval, scale it.")
        }
        let radius = size.x / 2
        switch name {
        case "plane": self = .plane(width: size.x, depth: size.z)
        case "sphere", "geoSphere":
            guard abs(size.x - size.y) <= 1e-9 * size.x else { throw refuse("of a \(name) needs three equal numbers. To make it oval, scale it.") }
            self = name == "sphere" ? .uvSphere(radius: radius) : .geoSphere(radius: radius)
        case "cylinder": self = .cylinder(radius: radius, height: size.y)
        case "cone": self = .cone(radiusBottom: radius, height: size.y)
        case "torus":
            guard size.y < radius - 1e-5 else { throw refuse("of a torus must be more than twice as wide as it is high.") }
            self = .torus(majorRadius: radius - size.y / 2, minorRadius: size.y / 2)
        case "circle": self = .circle(radius: radius)
        default: self = .cube(size: size)
        }
    }
}
