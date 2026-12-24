import Foundation
import simd
import PolyGeometry

// MARK: - Length Units (SCN-01 / SCN-04)

public enum LengthUnit: String, CaseIterable, Codable, Sendable, Hashable {
    case meters
    case centimeters
    case millimeters

    public var symbol: String {
        switch self {
        case .meters: return "m"
        case .centimeters: return "cm"
        case .millimeters: return "mm"
        }
    }

    public var metersPerUnit: Double {
        switch self {
        case .meters: return 1.0
        case .centimeters: return 0.01
        case .millimeters: return 0.001
        }
    }

    public func toMeters(_ value: Double) -> Double {
        value * metersPerUnit
    }

    public func fromMeters(_ meters: Double) -> Double {
        meters / metersPerUnit
    }

    public func format(_ meters: Double, maxFractionDigits: Int = 4, includeUnit: Bool = true) -> String {
        guard meters.isFinite else { return "NaN" }
        var displayed = fromMeters(meters)
        if abs(displayed) < 1e-12 {
            displayed = 0.0
        }
        let formatted = String(format: "%.\(max(0, maxFractionDigits))f", locale: Locale(identifier: "en_US_POSIX"), displayed)
        let trimmed: String
        if formatted.contains(".") {
            var s = formatted
            while s.last == "0" { s.removeLast() }
            if s.last == "." { s.removeLast() }
            trimmed = (s == "-0") ? "0" : s
        } else {
            trimmed = (formatted == "-0") ? "0" : formatted
        }
        return includeUnit ? "\(trimmed) \(symbol)" : trimmed
    }

    /// Parses signed decimals with optional explicit unit suffix (`m`, `cm`, `mm`).
    /// Returns value in meters, or `nil` if input is invalid or non-finite.
    public static func parse(_ input: String, defaultUnit: LengthUnit = .meters) -> Double? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lowered = trimmed.lowercased()
        let unit: LengthUnit
        let numberPart: Substring

        if lowered.hasSuffix("mm") {
            unit = .millimeters
            numberPart = lowered.dropLast(2)
        } else if lowered.hasSuffix("cm") {
            unit = .centimeters
            numberPart = lowered.dropLast(2)
        } else if lowered.hasSuffix("m") {
            unit = .meters
            numberPart = lowered.dropLast(1)
        } else {
            unit = defaultUnit
            numberPart = Substring(lowered)
        }

        let numericString = numberPart.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !numericString.isEmpty else { return nil }

        // Reject hexadecimal, infinity, nan, underscores, or trailing non-numeric characters
        guard isValidDecimalLiteral(numericString) else { return nil }
        guard let parsed = Double(numericString), parsed.isFinite else { return nil }
        let meters = unit.toMeters(parsed)
        return meters.isFinite ? meters : nil
    }

    private static func isValidDecimalLiteral(_ s: String) -> Bool {
        var idx = s.startIndex
        if idx < s.endIndex && (s[idx] == "+" || s[idx] == "-") {
            idx = s.index(after: idx)
        }
        var hasDigits = false
        var hasDot = false
        while idx < s.endIndex {
            let ch = s[idx]
            if ch >= "0" && ch <= "9" {
                hasDigits = true
            } else if ch == "." && !hasDot {
                hasDot = true
            } else if (ch == "e" || ch == "E") && hasDigits {
                idx = s.index(after: idx)
                if idx < s.endIndex && (s[idx] == "+" || s[idx] == "-") {
                    idx = s.index(after: idx)
                }
                var expDigits = false
                while idx < s.endIndex {
                    let ec = s[idx]
                    if ec >= "0" && ec <= "9" {
                        expDigits = true
                        idx = s.index(after: idx)
                    } else {
                        return false
                    }
                }
                return expDigits
            } else {
                return false
            }
            idx = s.index(after: idx)
        }
        return hasDigits
    }
}

// MARK: - Vec3d & SIMD Helpers

public struct Vec3d: Sendable, Hashable, Codable {
    public var x: Double
    public var y: Double
    public var z: Double

    public static let zero = Vec3d(0, 0, 0)
    public static let one = Vec3d(1, 1, 1)
    public static let unitX = Vec3d(1, 0, 0)
    public static let unitY = Vec3d(0, 1, 0)
    public static let unitZ = Vec3d(0, 0, 1)

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public init(_ simd: SIMD3<Double>) {
        self.x = simd.x
        self.y = simd.y
        self.z = simd.z
    }

    public init(pgVec3d: PGVec3d) {
        self.x = pgVec3d.x
        self.y = pgVec3d.y
        self.z = pgVec3d.z
    }

    public var simd: SIMD3<Double> { SIMD3<Double>(x, y, z) }
    public var pgVec3d: PGVec3d { PGVec3d(x: x, y: y, z: z) }
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    public var lengthSquared: Double { x * x + y * y + z * z }
    public var length: Double { sqrt(lengthSquared) }

    public func normalized() -> Vec3d? {
        let len = length
        guard len.isFinite && len > 1e-15 else { return nil }
        return Vec3d(x / len, y / len, z / len)
    }

    public static func + (lhs: Vec3d, rhs: Vec3d) -> Vec3d {
        Vec3d(lhs.x + rhs.x, lhs.y + rhs.y, lhs.z + rhs.z)
    }

    public static func - (lhs: Vec3d, rhs: Vec3d) -> Vec3d {
        Vec3d(lhs.x - rhs.x, lhs.y - rhs.y, lhs.z - rhs.z)
    }

    public static func * (lhs: Vec3d, rhs: Double) -> Vec3d {
        Vec3d(lhs.x * rhs, lhs.y * rhs, lhs.z * rhs)
    }

    public static func * (lhs: Double, rhs: Vec3d) -> Vec3d {
        Vec3d(lhs * rhs.x, lhs * rhs.y, lhs * rhs.z)
    }

    public static prefix func - (v: Vec3d) -> Vec3d {
        Vec3d(-v.x, -v.y, -v.z)
    }
}

public extension SIMD3 where Scalar == Double {
    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    var lengthSquared: Double { simd_length_squared(self) }
    var length: Double { simd_length(self) }

    func normalized() -> SIMD3<Double>? {
        let len = simd_length(self)
        guard len.isFinite && len > 1e-15 else { return nil }
        return self / len
    }

    var pgVec3d: PGVec3d { PGVec3d(x: x, y: y, z: z) }

    init(pgVec3d v: PGVec3d) {
        self.init(v.x, v.y, v.z)
    }
}

public extension SIMD4 where Scalar == Double {
    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite && w.isFinite }
}

public extension simd_double4x4 {
    var isFinite: Bool {
        columns.0.isFinite && columns.1.isFinite && columns.2.isFinite && columns.3.isFinite
    }

    var pgMat4d: PGMat4d {
        PGMat4d(m: (
            columns.0.x, columns.0.y, columns.0.z, columns.0.w,
            columns.1.x, columns.1.y, columns.1.z, columns.1.w,
            columns.2.x, columns.2.y, columns.2.z, columns.2.w,
            columns.3.x, columns.3.y, columns.3.z, columns.3.w
        ))
    }

    init(pgMat4d mat: PGMat4d) {
        let m = mat.m
        self.init(columns: (
            SIMD4<Double>(m.0, m.1, m.2, m.3),
            SIMD4<Double>(m.4, m.5, m.6, m.7),
            SIMD4<Double>(m.8, m.9, m.10, m.11),
            SIMD4<Double>(m.12, m.13, m.14, m.15)
        ))
    }

    func transformPoint(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let v = self * SIMD4<Double>(p.x, p.y, p.z, 1.0)
        if abs(v.w) > 1e-15 && v.w != 1.0 {
            return SIMD3<Double>(v.x / v.w, v.y / v.w, v.z / v.w)
        }
        return SIMD3<Double>(v.x, v.y, v.z)
    }

    func transformDirection(_ d: SIMD3<Double>) -> SIMD3<Double> {
        let v = self * SIMD4<Double>(d.x, d.y, d.z, 0.0)
        return SIMD3<Double>(v.x, v.y, v.z)
    }

    var upperLeft3x3: simd_double3x3 {
        simd_double3x3(columns: (
            SIMD3<Double>(columns.0.x, columns.0.y, columns.0.z),
            SIMD3<Double>(columns.1.x, columns.1.y, columns.1.z),
            SIMD3<Double>(columns.2.x, columns.2.y, columns.2.z)
        ))
    }

    var normalMatrix3x3: simd_double3x3 {
        upperLeft3x3.inverse.transpose
    }

    func transformNormal(_ n: SIMD3<Double>) -> SIMD3<Double> {
        let transformed = normalMatrix3x3 * n
        return transformed.normalized() ?? n
    }
}

// MARK: - Quaternion (Normalized XYZW)

public struct Quatd: Sendable, Hashable, Codable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var w: Double

    public static let identity = Quatd(x: 0, y: 0, z: 0, w: 1)

    public init(x: Double, y: Double, z: Double, w: Double) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    public init(xyzw: SIMD4<Double>) {
        self.x = xyzw.x
        self.y = xyzw.y
        self.z = xyzw.z
        self.w = xyzw.w
    }

    public init(axis: SIMD3<Double>, angleRadians: Double) {
        guard let unit = axis.normalized(), angleRadians.isFinite else {
            self = .identity
            return
        }
        let half = angleRadians * 0.5
        let s = sin(half)
        let c = cos(half)
        self.init(x: unit.x * s, y: unit.y * s, z: unit.z * s, w: c)
    }

    public init(axis: SIMD3<Double>, angleDegrees: Double) {
        self.init(axis: axis, angleRadians: angleDegrees * .pi / 180.0)
    }

    public var xyzw: SIMD4<Double> {
        SIMD4<Double>(x, y, z, w)
    }

    public var isFinite: Bool {
        x.isFinite && y.isFinite && z.isFinite && w.isFinite
    }

    public var lengthSquared: Double {
        x * x + y * y + z * z + w * w
    }

    public var length: Double {
        sqrt(lengthSquared)
    }

    public var isNormalized: Bool {
        isFinite && abs(length - 1.0) <= 1e-5
    }

    public func normalized() -> Quatd? {
        guard isFinite else { return nil }
        let len = length
        guard len.isFinite && len > 1e-12 else { return nil }
        return Quatd(x: x / len, y: y / len, z: z / len, w: w / len)
    }

    public var conjugate: Quatd {
        Quatd(x: -x, y: -y, z: -z, w: w)
    }

    public var inverse: Quatd {
        let lenSq = lengthSquared
        guard lenSq > 1e-15 else { return .identity }
        return Quatd(x: -x / lenSq, y: -y / lenSq, z: -z / lenSq, w: w / lenSq)
    }

    public var negated: Quatd {
        Quatd(x: -x, y: -y, z: -z, w: -w)
    }

    public static func dot(_ a: Quatd, _ b: Quatd) -> Double {
        a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w
    }

    public func ensuredSignContinuity(relativeTo previous: Quatd) -> Quatd {
        Quatd.dot(self, previous) < 0.0 ? negated : self
    }

    public static func * (lhs: Quatd, rhs: Quatd) -> Quatd {
        Quatd(
            x: lhs.w * rhs.x + lhs.x * rhs.w + lhs.y * rhs.z - lhs.z * rhs.y,
            y: lhs.w * rhs.y - lhs.x * rhs.z + lhs.y * rhs.w + lhs.z * rhs.x,
            z: lhs.w * rhs.z + lhs.x * rhs.y - lhs.y * rhs.x + lhs.z * rhs.w,
            w: lhs.w * rhs.w - lhs.x * rhs.x - lhs.y * rhs.y - lhs.z * rhs.z
        )
    }

    public func rotate(_ v: SIMD3<Double>) -> SIMD3<Double> {
        let qv = SIMD3<Double>(x, y, z)
        let t = 2.0 * simd_cross(qv, v)
        return v + w * t + simd_cross(qv, t)
    }

    /// Shortest-arc spherical linear interpolation (normalized).
    public static func slerp(_ a: Quatd, _ b: Quatd, t: Double) -> Quatd {
        let qa = a.normalized() ?? .identity
        var qb = b.normalized() ?? .identity
        var cosTheta = dot(qa, qb)
        if cosTheta < 0.0 {
            qb = qb.negated
            cosTheta = -cosTheta
        }
        let clampedT = min(max(t, 0.0), 1.0)
        if cosTheta > 0.9999995 {
            let lerp = Quatd(
                x: qa.x + clampedT * (qb.x - qa.x),
                y: qa.y + clampedT * (qb.y - qa.y),
                z: qa.z + clampedT * (qb.z - qa.z),
                w: qa.w + clampedT * (qb.w - qa.w)
            )
            return lerp.normalized() ?? qa
        }
        let theta = acos(min(max(cosTheta, -1.0), 1.0))
        let sinTheta = sin(theta)
        let w0 = sin((1.0 - clampedT) * theta) / sinTheta
        let w1 = sin(clampedT * theta) / sinTheta
        let res = Quatd(
            x: w0 * qa.x + w1 * qb.x,
            y: w0 * qa.y + w1 * qb.y,
            z: w0 * qa.z + w1 * qb.z,
            w: w0 * qa.w + w1 * qb.w
        )
        return res.normalized() ?? qa
    }

    public func angularDistanceRadians(to other: Quatd) -> Double {
        let qa = normalized() ?? .identity
        let qb = other.normalized() ?? .identity
        let d = min(1.0, abs(Quatd.dot(qa, qb)))
        return 2.0 * acos(d)
    }

    public func angularDistanceDegrees(to other: Quatd) -> Double {
        angularDistanceRadians(to: other) * 180.0 / .pi
    }

    /// Constructs rotation from extrinsic XYZ Euler angles in radians (`Rz * Ry * Rx`).
    public static func fromEulerXYZRadians(_ radians: SIMD3<Double>) -> Quatd {
        let qx = Quatd(axis: SIMD3<Double>(1, 0, 0), angleRadians: radians.x)
        let qy = Quatd(axis: SIMD3<Double>(0, 1, 0), angleRadians: radians.y)
        let qz = Quatd(axis: SIMD3<Double>(0, 0, 1), angleRadians: radians.z)
        return (qz * qy * qx).normalized() ?? .identity
    }

    /// Constructs rotation from extrinsic XYZ Euler angles in degrees (`Rz * Ry * Rx`).
    public static func fromEulerXYZDegrees(_ degrees: SIMD3<Double>) -> Quatd {
        fromEulerXYZRadians(degrees * (.pi / 180.0))
    }

    /// Extracts extrinsic XYZ Euler angles in radians (`Rz * Ry * Rx`).
    public func toEulerXYZRadians() -> SIMD3<Double> {
        let q = normalized() ?? .identity
        let m = q.toMatrix3x3()
        // R = Rz * Ry * Rx:
        // m[0][2] = -sin(y)  (column 0, row 2)
        // m[1][2] = cos(y)*sin(x) (column 1, row 2)
        // m[2][2] = cos(y)*cos(x) (column 2, row 2)
        // m[0][1] = cos(y)*sin(z) (column 0, row 1)
        // m[0][0] = cos(y)*cos(z) (column 0, row 0)
        let sinY = -min(max(m.columns.0.z, -1.0), 1.0)
        let ry = asin(sinY)
        let rx: Double
        let rz: Double
        if abs(sinY) < 0.9999999 {
            rx = atan2(m.columns.1.z, m.columns.2.z)
            rz = atan2(m.columns.0.y, m.columns.0.x)
        } else {
            // Gimbal lock: set rz = 0 and solve rx
            rz = 0.0
            rx = atan2(-m.columns.2.y, m.columns.1.y)
        }
        return SIMD3<Double>(rx, ry, rz)
    }

    /// Extracts extrinsic XYZ Euler angles in degrees (`Rz * Ry * Rx`).
    public func toEulerXYZDegrees() -> SIMD3<Double> {
        toEulerXYZRadians() * (180.0 / .pi)
    }

    public func toMatrix3x3() -> simd_double3x3 {
        let q = normalized() ?? .identity
        let xx = q.x * q.x, yy = q.y * q.y, zz = q.z * q.z
        let xy = q.x * q.y, xz = q.x * q.z, yz = q.y * q.z
        let wx = q.w * q.x, wy = q.w * q.y, wz = q.w * q.z

        let c0 = SIMD3<Double>(1.0 - 2.0 * (yy + zz), 2.0 * (xy + wz), 2.0 * (xz - wy))
        let c1 = SIMD3<Double>(2.0 * (xy - wz), 1.0 - 2.0 * (xx + zz), 2.0 * (yz + wx))
        let c2 = SIMD3<Double>(2.0 * (xz + wy), 2.0 * (yz - wx), 1.0 - 2.0 * (xx + yy))
        return simd_double3x3(columns: (c0, c1, c2))
    }

    public func toMatrix4x4() -> simd_double4x4 {
        let r = toMatrix3x3()
        return simd_double4x4(columns: (
            SIMD4<Double>(r.columns.0.x, r.columns.0.y, r.columns.0.z, 0.0),
            SIMD4<Double>(r.columns.1.x, r.columns.1.y, r.columns.1.z, 0.0),
            SIMD4<Double>(r.columns.2.x, r.columns.2.y, r.columns.2.z, 0.0),
            SIMD4<Double>(0.0, 0.0, 0.0, 1.0)
        ))
    }

    /// Converts a proper orthonormal 3x3 rotation matrix (`det = +1`) into a normalized quaternion.
    public static func fromRotationMatrix(_ m: simd_double3x3) -> Quatd {
        let m00 = m.columns.0.x, m01 = m.columns.1.x, m02 = m.columns.2.x
        let m10 = m.columns.0.y, m11 = m.columns.1.y, m12 = m.columns.2.y
        let m20 = m.columns.0.z, m21 = m.columns.1.z, m22 = m.columns.2.z

        let trace = m00 + m11 + m22
        let q: Quatd
        if trace > 0.0 {
            let s = sqrt(trace + 1.0) * 2.0
            q = Quatd(
                x: (m21 - m12) / s,
                y: (m02 - m20) / s,
                z: (m10 - m01) / s,
                w: 0.25 * s
            )
        } else if m00 > m11 && m00 > m22 {
            let s = sqrt(1.0 + m00 - m11 - m22) * 2.0
            q = Quatd(
                x: 0.25 * s,
                y: (m01 + m10) / s,
                z: (m02 + m20) / s,
                w: (m21 - m12) / s
            )
        } else if m11 > m22 {
            let s = sqrt(1.0 + m11 - m00 - m22) * 2.0
            q = Quatd(
                x: (m01 + m10) / s,
                y: 0.25 * s,
                z: (m12 + m21) / s,
                w: (m02 - m20) / s
            )
        } else {
            let s = sqrt(1.0 + m22 - m00 - m11) * 2.0
            q = Quatd(
                x: (m02 + m20) / s,
                y: (m12 + m21) / s,
                z: 0.25 * s,
                w: (m10 - m01) / s
            )
        }
        return q.normalized() ?? .identity
    }

    // Encode as [x, y, z, w] array; decode either [x, y, z, w] array or keyed {x,y,z,w}.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(x)
        try container.encode(y)
        try container.encode(z)
        try container.encode(w)
    }

    public init(from decoder: any Decoder) throws {
        if var arr = try? decoder.unkeyedContainer() {
            let x = try arr.decode(Double.self)
            let y = try arr.decode(Double.self)
            let z = try arr.decode(Double.self)
            let w = try arr.decode(Double.self)
            self.init(x: x, y: y, z: z, w: w)
            return
        }
        enum CodingKeys: String, CodingKey { case x, y, z, w }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let x = try container.decode(Double.self, forKey: .x)
        let y = try container.decode(Double.self, forKey: .y)
        let z = try container.decode(Double.self, forKey: .z)
        let w = try container.decode(Double.self, forKey: .w)
        self.init(x: x, y: y, z: z, w: w)
    }
}

// MARK: - Transform (SCN-01)

public enum TransformError: Error, Sendable, Equatable, LocalizedError {
    case nonFiniteValues(String)
    case degenerateScale(axis: String, magnitude: Double, minimum: Double)
    case unrepresentableShear(maxOrthogonalityError: Double, tolerance: Double)
    case nonAffineMatrix
    case singularParentMatrix
    case invalidRotation

    public var errorDescription: String? {
        switch self {
        case .nonFiniteValues(let context):
            return "Transform contains non-finite values (\(context))."
        case .degenerateScale(let axis, let magnitude, let minimum):
            return "Scale magnitude on axis \(axis) (\(magnitude)) is below minimum allowed (\(minimum))."
        case .unrepresentableShear(let err, let tol):
            return "Transform requires unrepresentable shear (basis orthogonality error \(String(format: "%.6g", err)) exceeds \(tol)). Apply Scale and Rotation to the ancestor or object before reparenting."
        case .nonAffineMatrix:
            return "Matrix is not an affine 3D transform (bottom row must be [0, 0, 0, 1])."
        case .singularParentMatrix:
            return "Parent transform matrix is singular and cannot be inverted. Apply Scale to the parent before reparenting."
        case .invalidRotation:
            return "Transform rotation quaternion is non-finite or zero-length."
        }
    }
}

public struct Transform: Sendable, Hashable, Codable {
    public static let minScaleMagnitude: Double = 1e-6
    public static let shearTolerance: Double = 1e-5

    public var translation: SIMD3<Double>
    public var rotation: Quatd
    public var scale: SIMD3<Double>

    public static let identity = Transform(
        translation: .zero,
        rotation: .identity,
        scale: SIMD3<Double>(1, 1, 1)
    )

    public init(
        translation: SIMD3<Double> = .zero,
        rotation: Quatd = .identity,
        scale: SIMD3<Double> = SIMD3<Double>(1, 1, 1)
    ) {
        self.translation = translation
        self.rotation = rotation
        self.scale = scale
    }

    public func validate() throws {
        guard translation.isFinite else {
            throw TransformError.nonFiniteValues("translation")
        }
        guard rotation.isFinite, rotation.length > 1e-12 else {
            throw TransformError.invalidRotation
        }
        guard scale.isFinite else {
            throw TransformError.nonFiniteValues("scale")
        }
        if abs(scale.x) < Self.minScaleMagnitude {
            throw TransformError.degenerateScale(axis: "X", magnitude: abs(scale.x), minimum: Self.minScaleMagnitude)
        }
        if abs(scale.y) < Self.minScaleMagnitude {
            throw TransformError.degenerateScale(axis: "Y", magnitude: abs(scale.y), minimum: Self.minScaleMagnitude)
        }
        if abs(scale.z) < Self.minScaleMagnitude {
            throw TransformError.degenerateScale(axis: "Z", magnitude: abs(scale.z), minimum: Self.minScaleMagnitude)
        }
    }

    public var isValid: Bool {
        (try? validate()) != nil
    }

    public func normalized() throws -> Transform {
        try validate()
        guard let q = rotation.normalized() else {
            throw TransformError.invalidRotation
        }
        return Transform(translation: translation, rotation: q, scale: scale)
    }

    /// Right-handed column-major matrix `T * R * S` (`SCN-01`).
    public var matrix: simd_double4x4 {
        let r = rotation.toMatrix3x3()
        let c0 = r.columns.0 * scale.x
        let c1 = r.columns.1 * scale.y
        let c2 = r.columns.2 * scale.z
        return simd_double4x4(columns: (
            SIMD4<Double>(c0.x, c0.y, c0.z, 0.0),
            SIMD4<Double>(c1.x, c1.y, c1.z, 0.0),
            SIMD4<Double>(c2.x, c2.y, c2.z, 0.0),
            SIMD4<Double>(translation.x, translation.y, translation.z, 1.0)
        ))
    }

    /// Decomposes a column-major affine matrix into `T * R * S`.
    /// Rejects non-finite entries, scale magnitudes `< 1e-6`, and shear beyond `1e-5`.
    public static func decompose(
        matrix m: simd_double4x4,
        shearTolerance: Double = Transform.shearTolerance
    ) throws -> Transform {
        guard m.isFinite else {
            throw TransformError.nonFiniteValues("matrix")
        }
        let bottomRowError = max(
            abs(m.columns.0.w),
            abs(m.columns.1.w),
            abs(m.columns.2.w),
            abs(m.columns.3.w - 1.0)
        )
        if bottomRowError > 1e-5 {
            throw TransformError.nonAffineMatrix
        }

        let translation = SIMD3<Double>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let c0 = SIMD3<Double>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let c1 = SIMD3<Double>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let c2 = SIMD3<Double>(m.columns.2.x, m.columns.2.y, m.columns.2.z)

        var sx = simd_length(c0)
        let sy = simd_length(c1)
        let sz = simd_length(c2)

        if !sx.isFinite || sx < minScaleMagnitude {
            throw TransformError.degenerateScale(axis: "X", magnitude: sx, minimum: minScaleMagnitude)
        }
        if !sy.isFinite || sy < minScaleMagnitude {
            throw TransformError.degenerateScale(axis: "Y", magnitude: sy, minimum: minScaleMagnitude)
        }
        if !sz.isFinite || sz < minScaleMagnitude {
            throw TransformError.degenerateScale(axis: "Z", magnitude: sz, minimum: minScaleMagnitude)
        }

        var u0 = c0 / sx
        let u1 = c1 / sy
        let u2 = c2 / sz

        let dot01 = abs(simd_dot(u0, u1))
        let dot02 = abs(simd_dot(u0, u2))
        let dot12 = abs(simd_dot(u1, u2))
        let maxShear = max(dot01, max(dot02, dot12))
        if maxShear > shearTolerance {
            throw TransformError.unrepresentableShear(maxOrthogonalityError: maxShear, tolerance: shearTolerance)
        }

        let det = simd_dot(u0, simd_cross(u1, u2))
        if det < 0.0 {
            sx = -sx
            u0 = -u0
        }

        let rotMat = simd_double3x3(columns: (u0, u1, u2))
        let q = Quatd.fromRotationMatrix(rotMat)
        let result = Transform(translation: translation, rotation: q, scale: SIMD3<Double>(sx, sy, sz))
        try result.validate()
        return result
    }

    /// Computes local transform preserving `worldMatrix` under `newParentWorld`.
    /// Rejects singular parent matrices and shear.
    public static func reparent(
        worldMatrix: simd_double4x4,
        newParentWorld: simd_double4x4
    ) throws -> Transform {
        guard worldMatrix.isFinite else {
            throw TransformError.nonFiniteValues("worldMatrix")
        }
        guard newParentWorld.isFinite else {
            throw TransformError.nonFiniteValues("newParentWorld")
        }

        let parent3 = newParentWorld.upperLeft3x3
        let det = simd_determinant(parent3)
        if !det.isFinite || abs(det) < 1e-18 {
            throw TransformError.singularParentMatrix
        }

        let invParent = newParentWorld.inverse
        guard invParent.isFinite else {
            throw TransformError.singularParentMatrix
        }

        let localMatrix = invParent * worldMatrix
        return try decompose(matrix: localMatrix)
    }
}

// MARK: - Bounding Box

public struct BoundingBox3d: Sendable, Hashable, Codable {
    public var min: SIMD3<Double>
    public var max: SIMD3<Double>
    public var isValid: Bool

    public static let empty = BoundingBox3d(
        min: SIMD3<Double>(.infinity, .infinity, .infinity),
        max: SIMD3<Double>(-.infinity, -.infinity, -.infinity),
        isValid: false
    )

    public init(min: SIMD3<Double>, max: SIMD3<Double>, isValid: Bool = true) {
        self.min = min
        self.max = max
        self.isValid = isValid && min.isFinite && max.isFinite
    }

    public init(pgBounds b: PGBounds3d) {
        if b.valid {
            self.init(min: SIMD3<Double>(pgVec3d: b.min), max: SIMD3<Double>(pgVec3d: b.max), isValid: true)
        } else {
            self = .empty
        }
    }

    public init(points: [SIMD3<Double>]) {
        var box = BoundingBox3d.empty
        for p in points where p.isFinite {
            box = box.expanded(by: p)
        }
        self = box
    }

    public var center: SIMD3<Double> {
        isValid ? (min + max) * 0.5 : .zero
    }

    /// The box around the main subject of a scene. A wide, flat ground is left out, and so is
    /// whatever reaches far beyond most of the pieces, such as distant hills or a sky dome.
    public static func subject(of boxes: [BoundingBox3d]) -> BoundingBox3d {
        func around(_ boxes: [BoundingBox3d]) -> BoundingBox3d { boxes.reduce(.empty) { $0.union($1) } }
        let all = boxes.filter(\.isValid)
        func isFlat(_ box: BoundingBox3d) -> Bool { box.extents.y <= 0.03 * Swift.max(box.extents.x, box.extents.z) }
        let raised = around(all.filter { !isFlat($0) })
        guard raised.isValid else { return around(all) }
        let pieces = all.filter { !isFlat($0) || Swift.max($0.extents.x, $0.extents.z) < 2 * raised.diagonal }
        guard pieces.count >= 4 else { return around(pieces) }
        func middle(_ axis: Int) -> Double { pieces.map { $0.center[axis] }.sorted()[pieces.count / 2] }
        let heart = SIMD3(middle(0), middle(1), middle(2))
        let reach = pieces.map { simd_length(simd_max(simd_abs($0.min - heart), simd_abs($0.max - heart))) }
        let limit = 2.5 * reach.sorted()[(pieces.count - 1) * 3 / 4]
        return around(zip(pieces, reach).filter { $1 <= limit }.map(\.0))
    }

    public var extents: SIMD3<Double> {
        isValid ? (max - min) : .zero
    }

    public var diagonal: Double {
        isValid ? simd_length(max - min) : 0.0
    }

    public func expanded(by point: SIMD3<Double>) -> BoundingBox3d {
        guard point.isFinite else { return self }
        if !isValid {
            return BoundingBox3d(min: point, max: point, isValid: true)
        }
        return BoundingBox3d(
            min: simd_min(min, point),
            max: simd_max(max, point),
            isValid: true
        )
    }

    public func union(_ other: BoundingBox3d) -> BoundingBox3d {
        if !isValid { return other }
        if !other.isValid { return self }
        return BoundingBox3d(
            min: simd_min(min, other.min),
            max: simd_max(max, other.max),
            isValid: true
        )
    }

    public func transformed(by matrix: simd_double4x4) -> BoundingBox3d {
        guard isValid && matrix.isFinite else { return .empty }
        let corners: [SIMD3<Double>] = [
            SIMD3<Double>(min.x, min.y, min.z),
            SIMD3<Double>(max.x, min.y, min.z),
            SIMD3<Double>(min.x, max.y, min.z),
            SIMD3<Double>(max.x, max.y, min.z),
            SIMD3<Double>(min.x, min.y, max.z),
            SIMD3<Double>(max.x, min.y, max.z),
            SIMD3<Double>(min.x, max.y, max.z),
            SIMD3<Double>(max.x, max.y, max.z)
        ]
        var result = BoundingBox3d.empty
        for c in corners {
            result = result.expanded(by: matrix.transformPoint(c))
        }
        return result
    }

    public func contains(_ point: SIMD3<Double>) -> Bool {
        guard isValid && point.isFinite else { return false }
        return point.x >= min.x && point.x <= max.x &&
               point.y >= min.y && point.y <= max.y &&
               point.z >= min.z && point.z <= max.z
    }
}

// MARK: - Camera Math (SCN-01 / SURF-03, Metal NDC z in [0, 1])

public enum CameraMath {
    /// Standard 35mm full-frame horizontal sensor width in millimeters (`SURF-03`).
    public static let horizontalSensorMM: Double = 36.0

    public static func horizontalFOVRadians(focalLengthMM: Double) -> Double {
        let f = Swift.max(focalLengthMM, 1e-3)
        return 2.0 * atan(horizontalSensorMM / (2.0 * f))
    }

    public static func verticalFOVRadians(focalLengthMM: Double, aspectRatio: Double) -> Double {
        let f = Swift.max(focalLengthMM, 1e-3)
        let aspect = Swift.max(aspectRatio, 1e-6)
        return 2.0 * atan((horizontalSensorMM / aspect) / (2.0 * f))
    }

    /// Right-handed lookAt view matrix (world -> camera space).
    /// Camera looks along local `-Z` with `+Y` up.
    public static func lookAt(
        eye: SIMD3<Double>,
        target: SIMD3<Double>,
        up: SIMD3<Double> = SIMD3<Double>(0, 1, 0)
    ) -> simd_double4x4 {
        let zAxis = (eye - target).normalized() ?? SIMD3<Double>(0, 0, 1)
        var upVec = up.normalized() ?? SIMD3<Double>(0, 1, 0)
        if abs(simd_dot(zAxis, upVec)) > 0.9999 {
            upVec = abs(zAxis.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(0, 0, -1)
        }
        let xAxis = simd_cross(upVec, zAxis).normalized() ?? SIMD3<Double>(1, 0, 0)
        let yAxis = simd_cross(zAxis, xAxis)

        return simd_double4x4(columns: (
            SIMD4<Double>(xAxis.x, yAxis.x, zAxis.x, 0.0),
            SIMD4<Double>(xAxis.y, yAxis.y, zAxis.y, 0.0),
            SIMD4<Double>(xAxis.z, yAxis.z, zAxis.z, 0.0),
            SIMD4<Double>(-simd_dot(xAxis, eye), -simd_dot(yAxis, eye), -simd_dot(zAxis, eye), 1.0)
        ))
    }

    /// World-space Transform for a camera located at `eye` looking toward `target` (local `-Z` forward, `+Y` up).
    public static func cameraWorldTransform(
        eye: SIMD3<Double>,
        target: SIMD3<Double>,
        up: SIMD3<Double> = SIMD3<Double>(0, 1, 0)
    ) -> Transform {
        let zAxis = (eye - target).normalized() ?? SIMD3<Double>(0, 0, 1)
        var upVec = up.normalized() ?? SIMD3<Double>(0, 1, 0)
        if abs(simd_dot(zAxis, upVec)) > 0.9999 {
            upVec = abs(zAxis.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(0, 0, -1)
        }
        let xAxis = simd_cross(upVec, zAxis).normalized() ?? SIMD3<Double>(1, 0, 0)
        let yAxis = simd_cross(zAxis, xAxis)

        let rotMat = simd_double3x3(columns: (xAxis, yAxis, zAxis))
        return Transform(translation: eye, rotation: Quatd.fromRotationMatrix(rotMat), scale: SIMD3<Double>(1, 1, 1))
    }

    /// Right-handed perspective projection matching Metal NDC (`z in [0, 1]`, camera looks down `-Z`).
    public static func perspective(
        focalLengthMM: Double,
        aspectRatio: Double,
        near: Double,
        far: Double,
        optics: CameraOptics = .standard
    ) -> simd_double4x4 {
        let f = Swift.max(focalLengthMM, 1e-3)
        let aspect = Swift.max(aspectRatio, 1e-6)
        let n = Swift.max(near, 1e-6)
        let fa = Swift.max(far, n + 1e-4)

        let tanHalfHFOV = (optics.horizontalSpanMM(aspectRatio: aspect) * 0.5) / f
        let shift = optics.pictureShift(aspectRatio: aspect) * 2
        let xScale = 1.0 / tanHalfHFOV
        let yScale = xScale * aspect
        let zScale = fa / (n - fa)
        let wzScale = (n * fa) / (n - fa)

        return simd_double4x4(columns: (
            SIMD4<Double>(xScale, 0.0, 0.0, 0.0),
            SIMD4<Double>(0.0, yScale, 0.0, 0.0),
            SIMD4<Double>(shift.x, shift.y, zScale, -1.0),
            SIMD4<Double>(0.0, 0.0, wzScale, 0.0)
        ))
    }

    /// Right-handed orthographic projection matching Metal NDC (`z in [0, 1]`, camera looks down `-Z`).
    public static func orthographic(
        width: Double,
        aspectRatio: Double,
        near: Double,
        far: Double,
        optics: CameraOptics = .standard
    ) -> simd_double4x4 {
        let w = Swift.max(width, 1e-6)
        let aspect = Swift.max(aspectRatio, 1e-6)
        let halfW = w * 0.5
        let halfH = halfW / aspect
        let shift = optics.pictureShift(aspectRatio: aspect) * 2
        let depthSpan = near - far
        let invDepth = abs(depthSpan) > 1e-9 ? (1.0 / depthSpan) : -1.0

        return simd_double4x4(columns: (
            SIMD4<Double>(1.0 / halfW, 0.0, 0.0, 0.0),
            SIMD4<Double>(0.0, 1.0 / halfH, 0.0, 0.0),
            SIMD4<Double>(0.0, 0.0, invDepth, 0.0),
            SIMD4<Double>(0.0 - shift.x, 0.0 - shift.y, near * invDepth, 1.0)
        ))
    }

    /// Projects a world-space point into top-left viewport logical coordinates `(x, y, ndcZ)` where `ndcZ in [0, 1]`.
    public static func project(
        worldPoint: SIMD3<Double>,
        viewProjection: simd_double4x4,
        viewportSize: SIMD2<Double>
    ) -> SIMD3<Double>? {
        let clip = viewProjection * SIMD4<Double>(worldPoint.x, worldPoint.y, worldPoint.z, 1.0)
        guard clip.w.isFinite && clip.w > 1e-9 else { return nil }
        let ndc = SIMD3<Double>(clip.x / clip.w, clip.y / clip.w, clip.z / clip.w)
        guard ndc.isFinite else { return nil }
        let sx = (ndc.x * 0.5 + 0.5) * viewportSize.x
        let sy = (0.5 - ndc.y * 0.5) * viewportSize.y
        return SIMD3<Double>(sx, sy, ndc.z)
    }

    /// Unprojects top-left viewport logical coordinates `(x, y)` and Metal NDC depth `ndcZ in [0, 1]` to world space.
    public static func unproject(
        screenPoint: SIMD2<Double>,
        ndcDepth: Double,
        inverseViewProjection: simd_double4x4,
        viewportSize: SIMD2<Double>
    ) -> SIMD3<Double>? {
        guard viewportSize.x > 0 && viewportSize.y > 0 else { return nil }
        let ndcX = (screenPoint.x / viewportSize.x) * 2.0 - 1.0
        let ndcY = 1.0 - (screenPoint.y / viewportSize.y) * 2.0
        let clip = SIMD4<Double>(ndcX, ndcY, ndcDepth, 1.0)
        let world = inverseViewProjection * clip
        guard world.w.isFinite && abs(world.w) > 1e-12 else { return nil }
        let res = SIMD3<Double>(world.x / world.w, world.y / world.w, world.z / world.w)
        return res.isFinite ? res : nil
    }

    /// Constructs a world-space picking ray from a top-left screen point.
    public static func screenRay(
        screenPoint: SIMD2<Double>,
        inverseViewProjection: simd_double4x4,
        viewportSize: SIMD2<Double>
    ) -> (origin: SIMD3<Double>, direction: SIMD3<Double>)? {
        guard
            let nearPt = unproject(
                screenPoint: screenPoint,
                ndcDepth: 0.0,
                inverseViewProjection: inverseViewProjection,
                viewportSize: viewportSize
            ),
            let farPt = unproject(
                screenPoint: screenPoint,
                ndcDepth: 1.0,
                inverseViewProjection: inverseViewProjection,
                viewportSize: viewportSize
            ),
            let dir = (farPt - nearPt).normalized()
        else {
            return nil
        }
        return (origin: nearPt, direction: dir)
    }
}
