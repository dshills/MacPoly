import Foundation
import simd
import PolyCore
import PolyEvaluation

// MARK: - Interactive 3D Gizmo Types

public enum GizmoToolKind: String, Sendable, Hashable, CaseIterable {
    case select
    case translate
    case rotate
    case scale

    public var gizmoKind: GizmoKind {
        switch self {
        case .select: return .none
        case .translate: return .translate
        case .rotate: return .rotate
        case .scale: return .scale
        }
    }

    public init(gizmoKind: GizmoKind) {
        switch gizmoKind {
        case .none: self = .select
        case .translate: self = .translate
        case .rotate: self = .rotate
        case .scale: self = .scale
        }
    }
}

public enum GizmoHandle: String, Sendable, Hashable, CaseIterable {
    case xAxis
    case yAxis
    case zAxis
    case xyPlane
    case xzPlane
    case yzPlane
    case uniform

    public var axis3D: Axis3D? {
        switch self {
        case .xAxis: return .x
        case .yAxis: return .y
        case .zAxis: return .z
        case .xyPlane, .xzPlane, .yzPlane, .uniform: return nil
        }
    }

    public init(axis3D: Axis3D) {
        switch axis3D {
        case .x: self = .xAxis
        case .y: self = .yAxis
        case .z: self = .zAxis
        }
    }
}

public struct GizmoDragSession: Sendable {
    public let tool: GizmoToolKind
    public let handle: GizmoHandle
    public let space: TransformSpace
    public let pivotWorld: SIMD3<Double>
    public let axisFrame: simd_double3x3
    public let startRayOrigin: SIMD3<Double>
    public let startRayDirection: SIMD3<Double>
    public let startHitPoint: SIMD3<Double>
    public let startScreenPoint: SIMD2<Double>
    public let worldScale: Double

    public init(
        tool: GizmoToolKind,
        handle: GizmoHandle,
        space: TransformSpace,
        pivotWorld: SIMD3<Double>,
        axisFrame: simd_double3x3,
        startRayOrigin: SIMD3<Double>,
        startRayDirection: SIMD3<Double>,
        startHitPoint: SIMD3<Double>,
        startScreenPoint: SIMD2<Double>,
        worldScale: Double = 1.0
    ) {
        self.tool = tool
        self.handle = handle
        self.space = space
        self.pivotWorld = pivotWorld
        self.axisFrame = axisFrame
        self.startRayOrigin = startRayOrigin
        self.startRayDirection = startRayDirection
        self.startHitPoint = startHitPoint
        self.startScreenPoint = startScreenPoint
        self.worldScale = worldScale
    }
}

public struct GizmoDragDelta: Sendable, Equatable {
    public var translationDelta: SIMD3<Double>
    public var rotationAxis: SIMD3<Double>
    public var rotationAngleRadians: Double
    public var scaleFactor: SIMD3<Double>
    public var readoutLabel: String

    public static let identity = GizmoDragDelta()

    public init(
        translationDelta: SIMD3<Double> = .zero,
        rotationAxis: SIMD3<Double> = SIMD3<Double>(0, 1, 0),
        rotationAngleRadians: Double = 0.0,
        scaleFactor: SIMD3<Double> = SIMD3<Double>(1, 1, 1),
        readoutLabel: String = ""
    ) {
        self.translationDelta = translationDelta
        self.rotationAxis = rotationAxis
        self.rotationAngleRadians = rotationAngleRadians
        self.scaleFactor = scaleFactor
        self.readoutLabel = readoutLabel
    }
}

// MARK: - Interactive 3D Gizmo Controller (Hit-Testing & Drag Math)

public enum GizmoController {
    /// Constant screen size target in logical points (~95 pt regardless of camera distance).
    public static let targetScreenSizePoints: Double = 95.0
    /// Screen-space hit-test tolerance in logical points.
    public static let hitTolerancePoints: Double = 10.0

    // Shared normalized geometry proportions matching SceneRenderEncoder
    public static let axisShaftStart: Double = 0.08
    public static let axisShaftEnd: Double = 1.0
    public static let planeOffsetStart: Double = 0.24
    public static let planeOffsetEnd: Double = 0.50
    public static let rotateRingRadius: Double = 1.0
    public static let screenRingRadius: Double = 1.16
    public static let ringSegmentCount: Int = 48
    public static let centerCubeHitRadiusPoints: Double = 12.0

    // MARK: - Constant Screen-Size World Scale

    /// Returns the gizmo scale in world meters that renders at ~95 logical points at `pivotWorld`
    /// regardless of camera distance or projection type.
    public static func gizmoWorldScale(
        pivotWorld: SIMD3<Double>,
        camera: EvaluatedCamera,
        viewportSizePoints: SIMD2<Double>
    ) -> Double {
        let vpWidth = max(viewportSizePoints.x, 1.0)
        switch camera.projection {
        case .orthographic(let orthoWidth):
            let metersPerPoint = max(orthoWidth, 1e-6) / vpWidth
            return max(targetScreenSizePoints * metersPerPoint, 1e-4)

        case .perspective(let focalLengthMM):
            let viewPos = camera.viewMatrix.transformPoint(pivotWorld)
            let depth = max(-viewPos.z, max(camera.near + 0.05, 0.1))
            let tanHalfHFOV = (camera.optics.horizontalSpanMM(aspectRatio: camera.aspectRatio) * 0.5) / max(focalLengthMM, 1e-3)
            let worldWidthAtDepth = 2.0 * depth * tanHalfHFOV
            let metersPerPoint = worldWidthAtDepth / vpWidth
            return max(targetScreenSizePoints * metersPerPoint, 1e-4)
        }
    }

    // MARK: - Screen-Space Hit-Testing

    /// Hit-tests the 3D transform gizmo in logical top-left screen coordinates with 10-pt tolerance,
    /// prioritizing center/planar handles cleanly over axis shafts when appropriate.
    public static func hitTest(
        screenPointTopLeft: SIMD2<Double>,
        viewportSizePoints: SIMD2<Double>,
        camera: EvaluatedCamera,
        tool: GizmoToolKind,
        pivotWorld: SIMD3<Double>,
        axisFrame: simd_double3x3 = matrix_identity_double3x3
    ) -> GizmoHandle? {
        guard tool != .select,
              viewportSizePoints.x > 0, viewportSizePoints.y > 0 else {
            return nil
        }

        let frame = orthonormalize(axisFrame)
        let ax = frame.columns.0
        let ay = frame.columns.1
        let az = frame.columns.2
        let scale = gizmoWorldScale(pivotWorld: pivotWorld, camera: camera, viewportSizePoints: viewportSizePoints)
        let vp = camera.viewProjMatrix

        func project(_ worldPt: SIMD3<Double>) -> SIMD3<Double>? {
            guard let p = CameraMath.project(worldPoint: worldPt, viewProjection: vp, viewportSize: viewportSizePoints),
                  p.z >= 0.0, p.z <= 1.0 else {
                return nil
            }
            return p
        }

        switch tool {
        case .select:
            return nil

        case .translate:
            // 1. Prioritize planar drag quads (XY, XZ, YZ)
            let planes: [(GizmoHandle, SIMD3<Double>, SIMD3<Double>)] = [
                (.xyPlane, ax, ay),
                (.xzPlane, ax, az),
                (.yzPlane, ay, az)
            ]
            var bestPlane: (handle: GizmoHandle, depth: Double)? = nil
            for (handle, u, v) in planes {
                let w00 = pivotWorld + (u * planeOffsetStart + v * planeOffsetStart) * scale
                let w10 = pivotWorld + (u * planeOffsetEnd + v * planeOffsetStart) * scale
                let w11 = pivotWorld + (u * planeOffsetEnd + v * planeOffsetEnd) * scale
                let w01 = pivotWorld + (u * planeOffsetStart + v * planeOffsetEnd) * scale
                guard let p00 = project(w00),
                      let p10 = project(w10),
                      let p11 = project(w11),
                      let p01 = project(w01) else {
                    continue
                }
                let q0 = SIMD2<Double>(p00.x, p00.y)
                let q1 = SIMD2<Double>(p10.x, p10.y)
                let q2 = SIMD2<Double>(p11.x, p11.y)
                let q3 = SIMD2<Double>(p01.x, p01.y)

                // Ignore nearly edge-on quads
                let area2 = abs(cross2D(q1 - q0, q2 - q0)) + abs(cross2D(q2 - q0, q3 - q0))
                guard area2 >= 32.0 else { continue }

                if pointInQuad2D(screenPointTopLeft, q0, q1, q2, q3) {
                    let avgDepth = (p00.z + p10.z + p11.z + p01.z) * 0.25
                    if let cur = bestPlane {
                        if avgDepth < cur.depth {
                            bestPlane = (handle, avgDepth)
                        }
                    } else {
                        bestPlane = (handle, avgDepth)
                    }
                }
            }
            if let bestPlane {
                return bestPlane.handle
            }

            // 2. Axis shafts + arrowheads (X, Y, Z)
            return hitTestAxes(
                screenPoint: screenPointTopLeft,
                pivotWorld: pivotWorld,
                frame: frame,
                scale: scale,
                project: project
            )

        case .scale:
            // 1. Prioritize center uniform cube
            if let pivotProj = project(pivotWorld) {
                let dCenter = simd_distance(screenPointTopLeft, SIMD2<Double>(pivotProj.x, pivotProj.y))
                if dCenter <= centerCubeHitRadiusPoints {
                    return .uniform
                }
            }

            // 2. Axis shafts + end cubes (X, Y, Z)
            return hitTestAxes(
                screenPoint: screenPointTopLeft,
                pivotWorld: pivotWorld,
                frame: frame,
                scale: scale,
                project: project
            )

        case .rotate:
            let viewNormal = (camera.position - pivotWorld).normalized() ?? -camera.forward
            let rings: [(GizmoHandle, SIMD3<Double>, Double)] = [
                (.xAxis, ax, scale * rotateRingRadius),
                (.yAxis, ay, scale * rotateRingRadius),
                (.zAxis, az, scale * rotateRingRadius),
                (.uniform, viewNormal, scale * screenRingRadius)
            ]

            var bestRing: (handle: GizmoHandle, dist: Double, depth: Double)? = nil
            for (handle, normal, radius) in rings {
                guard let hit = hitTestRing(
                    screenPoint: screenPointTopLeft,
                    center: pivotWorld,
                    normal: normal,
                    radius: radius,
                    segments: ringSegmentCount,
                    project: project
                ) else {
                    continue
                }
                guard hit.distance <= hitTolerancePoints else { continue }
                if let cur = bestRing {
                    let distDiff = hit.distance - cur.dist
                    if distDiff < -2.0 || (abs(distDiff) <= 2.0 && hit.depth < cur.depth) {
                        bestRing = (handle, hit.distance, hit.depth)
                    }
                } else {
                    bestRing = (handle, hit.distance, hit.depth)
                }
            }
            return bestRing?.handle
        }
    }

    // MARK: - Drag Session Begin & Update

    /// Initiates an interactive 3D gizmo drag session from a top-left logical pointer position.
    public static func beginDrag(
        screenPointTopLeft: SIMD2<Double>,
        viewportSizePoints: SIMD2<Double>,
        camera: EvaluatedCamera,
        tool: GizmoToolKind,
        handle: GizmoHandle,
        space: TransformSpace,
        pivotWorld: SIMD3<Double>,
        axisFrame: simd_double3x3 = matrix_identity_double3x3
    ) -> GizmoDragSession? {
        guard tool != .select,
              viewportSizePoints.x > 0, viewportSizePoints.y > 0 else {
            return nil
        }

        let invVP = camera.viewProjMatrix.inverse
        guard let ray = CameraMath.screenRay(
            screenPoint: screenPointTopLeft,
            inverseViewProjection: invVP,
            viewportSize: viewportSizePoints
        ) else {
            return nil
        }

        let frame = orthonormalize(axisFrame)
        let worldScale = gizmoWorldScale(pivotWorld: pivotWorld, camera: camera, viewportSizePoints: viewportSizePoints)
        let viewNormal = (camera.position - pivotWorld).normalized() ?? -camera.forward

        let startHitPoint: SIMD3<Double>
        switch tool {
        case .select:
            return nil

        case .translate:
            switch handle {
            case .xAxis, .yAxis, .zAxis:
                let axis = axisVector(for: handle, in: frame)
                startHitPoint = closestPointOnAxis(
                    pivot: pivotWorld,
                    axis: axis,
                    rayOrigin: ray.origin,
                    rayDir: ray.direction
                ) ?? pivotWorld
            case .xyPlane, .xzPlane, .yzPlane:
                let normal = planeNormal(for: handle, in: frame)
                startHitPoint = intersectRayPlane(
                    rayOrigin: ray.origin,
                    rayDir: ray.direction,
                    planePoint: pivotWorld,
                    planeNormal: normal
                ) ?? pivotWorld
            case .uniform:
                startHitPoint = intersectRayPlane(
                    rayOrigin: ray.origin,
                    rayDir: ray.direction,
                    planePoint: pivotWorld,
                    planeNormal: viewNormal
                ) ?? pivotWorld
            }

        case .rotate:
            let rotAxis = rotationAxisVector(for: handle, in: frame, viewNormal: viewNormal)
            startHitPoint = intersectRayPlane(
                rayOrigin: ray.origin,
                rayDir: ray.direction,
                planePoint: pivotWorld,
                planeNormal: rotAxis
            ) ?? pivotWorld

        case .scale:
            switch handle {
            case .xAxis, .yAxis, .zAxis:
                let axis = axisVector(for: handle, in: frame)
                startHitPoint = closestPointOnAxis(
                    pivot: pivotWorld,
                    axis: axis,
                    rayOrigin: ray.origin,
                    rayDir: ray.direction
                ) ?? (pivotWorld + axis * worldScale)
            case .xyPlane, .xzPlane, .yzPlane:
                let normal = planeNormal(for: handle, in: frame)
                startHitPoint = intersectRayPlane(
                    rayOrigin: ray.origin,
                    rayDir: ray.direction,
                    planePoint: pivotWorld,
                    planeNormal: normal
                ) ?? pivotWorld
            case .uniform:
                startHitPoint = intersectRayPlane(
                    rayOrigin: ray.origin,
                    rayDir: ray.direction,
                    planePoint: pivotWorld,
                    planeNormal: viewNormal
                ) ?? pivotWorld
            }
        }

        return GizmoDragSession(
            tool: tool,
            handle: handle,
            space: space,
            pivotWorld: pivotWorld,
            axisFrame: frame,
            startRayOrigin: ray.origin,
            startRayDirection: ray.direction,
            startHitPoint: startHitPoint,
            startScreenPoint: screenPointTopLeft,
            worldScale: worldScale
        )
    }

    /// How far a move goes along its handle, for the note beside the pointer.
    public static func moveReadout(_ handle: GizmoHandle, delta: SIMD3<Double>, frame: simd_double3x3) -> String {
        let frame = orthonormalize(frame)
        switch handle {
        case .xAxis, .yAxis, .zAxis:
            return String(format: "%@: %+.3f m", handleShortName(handle), simd_dot(delta, axisVector(for: handle, in: frame)))
        case .xyPlane, .xzPlane, .yzPlane:
            let (u, v, _) = planeBasis(for: handle, in: frame)
            return String(format: "%@: %+.3f, %+.3f m", handleShortName(handle), simd_dot(delta, u), simd_dot(delta, v))
        case .uniform:
            return String(format: "XYZ: %+.2f, %+.2f, %+.2f m", delta.x, delta.y, delta.z)
        }
    }

    /// Evaluates the cumulative transform delta for an active `GizmoDragSession` at the current pointer position.
    public static func updateDrag(
        session: GizmoDragSession,
        screenPointTopLeft: SIMD2<Double>,
        viewportSizePoints: SIMD2<Double>,
        camera: EvaluatedCamera,
        snapSettings: SnapSettings = SnapSettings()
    ) -> GizmoDragDelta {
        guard session.tool != .select,
              viewportSizePoints.x > 0, viewportSizePoints.y > 0 else {
            return .identity
        }

        let invVP = camera.viewProjMatrix.inverse
        guard let ray = CameraMath.screenRay(
            screenPoint: screenPointTopLeft,
            inverseViewProjection: invVP,
            viewportSize: viewportSizePoints
        ) else {
            return .identity
        }

        let frame = orthonormalize(session.axisFrame)
        let viewNormal = (camera.position - session.pivotWorld).normalized() ?? -camera.forward
        let snapEnabled = snapSettings.enabled

        switch session.tool {
        case .select:
            return .identity

        case .translate:
            switch session.handle {
            case .xAxis, .yAxis, .zAxis:
                let axis = axisVector(for: session.handle, in: frame)
                guard let currentHit = closestPointOnAxis(
                    pivot: session.pivotWorld,
                    axis: axis,
                    rayOrigin: ray.origin,
                    rayDir: ray.direction
                ) else {
                    return .identity
                }
                var dist = simd_dot(currentHit - session.startHitPoint, axis)
                if snapEnabled && snapSettings.gridIncrementMeters > 1e-12 {
                    let inc = snapSettings.gridIncrementMeters
                    dist = (dist / inc).rounded(.toNearestOrEven) * inc
                }
                let delta = axis * dist
                let label = String(format: "%@: %+.3f m", handleShortName(session.handle), dist)
                return GizmoDragDelta(translationDelta: delta, readoutLabel: label)

            case .xyPlane, .xzPlane, .yzPlane:
                let (uAxis, vAxis, normal) = planeBasis(for: session.handle, in: frame)
                guard let currentHit = intersectRayPlane(
                    rayOrigin: ray.origin,
                    rayDir: ray.direction,
                    planePoint: session.pivotWorld,
                    planeNormal: normal
                ) else {
                    return .identity
                }
                let rawDelta = currentHit - session.startHitPoint
                var du = simd_dot(rawDelta, uAxis)
                var dv = simd_dot(rawDelta, vAxis)
                if snapEnabled && snapSettings.gridIncrementMeters > 1e-12 {
                    let inc = snapSettings.gridIncrementMeters
                    du = (du / inc).rounded(.toNearestOrEven) * inc
                    dv = (dv / inc).rounded(.toNearestOrEven) * inc
                }
                let delta = uAxis * du + vAxis * dv
                let label = String(format: "%@: %+.3f, %+.3f m", handleShortName(session.handle), du, dv)
                return GizmoDragDelta(translationDelta: delta, readoutLabel: label)

            case .uniform:
                guard let currentHit = intersectRayPlane(
                    rayOrigin: ray.origin,
                    rayDir: ray.direction,
                    planePoint: session.pivotWorld,
                    planeNormal: viewNormal
                ) else {
                    return .identity
                }
                var delta = currentHit - session.startHitPoint
                if snapEnabled && snapSettings.gridIncrementMeters > 1e-12 {
                    delta = SnapEngine.snapToGrid(position: delta, increment: snapSettings.gridIncrementMeters)
                }
                let label = String(format: "XYZ: %+.2f, %+.2f, %+.2f m", delta.x, delta.y, delta.z)
                return GizmoDragDelta(translationDelta: delta, readoutLabel: label)
            }

        case .rotate:
            let rotAxis = rotationAxisVector(for: session.handle, in: frame, viewNormal: viewNormal)
            var angleRadians = 0.0

            let startNotGrazing = abs(simd_dot(session.startRayDirection, rotAxis)) >= 0.08
            let currNotGrazing = abs(simd_dot(ray.direction, rotAxis)) >= 0.08

            if startNotGrazing && currNotGrazing,
               let currHit = intersectRayPlane(
                   rayOrigin: ray.origin,
                   rayDir: ray.direction,
                   planePoint: session.pivotWorld,
                   planeNormal: rotAxis
               ) {
                let startVec = projectPerpendicular(session.startHitPoint - session.pivotWorld, normal: rotAxis)
                let currVec = projectPerpendicular(currHit - session.pivotWorld, normal: rotAxis)
                if let u0 = startVec.normalized(), let u1 = currVec.normalized() {
                    let cosA = min(max(simd_dot(u0, u1), -1.0), 1.0)
                    let sinA = simd_dot(rotAxis, simd_cross(u0, u1))
                    angleRadians = atan2(sinA, cosA)
                }
            } else if let pivotProj = CameraMath.project(
                worldPoint: session.pivotWorld,
                viewProjection: camera.viewProjMatrix,
                viewportSize: viewportSizePoints
            ) {
                // Edge-on fallback: 2D angle around projected pivot in screen space
                let center2D = SIMD2<Double>(pivotProj.x, pivotProj.y)
                let a0 = session.startScreenPoint - center2D
                let a1 = screenPointTopLeft - center2D
                let l0 = simd_length(a0)
                let l1 = simd_length(a1)
                if l0 > 2.0 && l1 > 2.0 {
                    let u0 = a0 / l0
                    let u1 = a1 / l1
                    // Screen +Y is downward; negate cross for right-handed camera-facing angle
                    let screenAngle = atan2(-(u0.x * u1.y - u0.y * u1.x), min(max(simd_dot(u0, u1), -1.0), 1.0))
                    let facingSign: Double = (simd_dot(rotAxis, viewNormal) >= 0.0) ? 1.0 : -1.0
                    angleRadians = screenAngle * facingSign
                }
            }

            if snapEnabled && snapSettings.rotationIncrementDegrees > 1e-12 {
                let deg = SnapEngine.snapAngleDegrees(
                    angleRadians * 180.0 / .pi,
                    increment: snapSettings.rotationIncrementDegrees
                )
                angleRadians = deg * .pi / 180.0
            }

            let degrees = angleRadians * 180.0 / .pi
            let label = String(format: "Rot %@: %+.1f°", handleShortName(session.handle), degrees)
            return GizmoDragDelta(
                rotationAxis: rotAxis,
                rotationAngleRadians: angleRadians,
                readoutLabel: label
            )

        case .scale:
            switch session.handle {
            case .xAxis, .yAxis, .zAxis:
                let axis = axisVector(for: session.handle, in: frame)
                guard let currentHit = closestPointOnAxis(
                    pivot: session.pivotWorld,
                    axis: axis,
                    rayOrigin: ray.origin,
                    rayDir: ray.direction
                ) else {
                    return .identity
                }
                let tStart = simd_dot(session.startHitPoint - session.pivotWorld, axis)
                let tCurr = simd_dot(currentHit - session.pivotWorld, axis)
                var factor: Double
                if abs(tStart) > max(session.worldScale * 0.15, 1e-4) {
                    factor = tCurr / tStart
                } else {
                    factor = 1.0 + (tCurr - tStart) / max(session.worldScale, 0.1)
                }
                factor = max(factor, 0.05)
                if snapEnabled && snapSettings.scaleIncrement > 1e-12 {
                    let inc = snapSettings.scaleIncrement
                    factor = max(inc, (factor / inc).rounded(.toNearestOrEven) * inc)
                }
                let scaleVec: SIMD3<Double>
                switch session.handle {
                case .xAxis: scaleVec = SIMD3<Double>(factor, 1.0, 1.0)
                case .yAxis: scaleVec = SIMD3<Double>(1.0, factor, 1.0)
                case .zAxis: scaleVec = SIMD3<Double>(1.0, 1.0, factor)
                default: scaleVec = SIMD3<Double>(factor, factor, factor)
                }
                let label = String(format: "Scale %@: %.2fx", handleShortName(session.handle), factor)
                return GizmoDragDelta(scaleFactor: scaleVec, readoutLabel: label)

            case .xyPlane, .xzPlane, .yzPlane:
                let (uAxis, vAxis, normal) = planeBasis(for: session.handle, in: frame)
                guard let currentHit = intersectRayPlane(
                    rayOrigin: ray.origin,
                    rayDir: ray.direction,
                    planePoint: session.pivotWorld,
                    planeNormal: normal
                ) else {
                    return .identity
                }
                let s0 = session.startHitPoint - session.pivotWorld
                let s1 = currentHit - session.pivotWorld
                let d0 = hypot(simd_dot(s0, uAxis), simd_dot(s0, vAxis))
                let d1 = hypot(simd_dot(s1, uAxis), simd_dot(s1, vAxis))
                var factor = (d0 > max(session.worldScale * 0.1, 1e-4)) ? (d1 / d0) : (1.0 + (d1 - d0) / max(session.worldScale, 0.1))
                factor = max(factor, 0.05)
                if snapEnabled && snapSettings.scaleIncrement > 1e-12 {
                    let inc = snapSettings.scaleIncrement
                    factor = max(inc, (factor / inc).rounded(.toNearestOrEven) * inc)
                }
                let scaleVec: SIMD3<Double>
                switch session.handle {
                case .xyPlane: scaleVec = SIMD3<Double>(factor, factor, 1.0)
                case .xzPlane: scaleVec = SIMD3<Double>(factor, 1.0, factor)
                case .yzPlane: scaleVec = SIMD3<Double>(1.0, factor, factor)
                default: scaleVec = SIMD3<Double>(factor, factor, factor)
                }
                let label = String(format: "Scale %@: %.2fx", handleShortName(session.handle), factor)
                return GizmoDragDelta(scaleFactor: scaleVec, readoutLabel: label)

            case .uniform:
                let deltaScreen = screenPointTopLeft - session.startScreenPoint
                // Dragging right (+X) or up (-Y in top-left coords) scales up
                let signedPts = deltaScreen.x - deltaScreen.y
                var factor = max(0.05, 1.0 + signedPts / 120.0)
                if snapEnabled && snapSettings.scaleIncrement > 1e-12 {
                    let inc = snapSettings.scaleIncrement
                    factor = max(inc, (factor / inc).rounded(.toNearestOrEven) * inc)
                }
                let scaleVec = SIMD3<Double>(factor, factor, factor)
                let label = String(format: "Scale: %.2fx", factor)
                return GizmoDragDelta(scaleFactor: scaleVec, readoutLabel: label)
            }
        }
    }

    // MARK: - Internal Math Helpers

    internal static func orthonormalize(_ m: simd_double3x3) -> simd_double3x3 {
        let c0 = m.columns.0.normalized() ?? SIMD3<Double>(1, 0, 0)
        var c1 = (m.columns.1 - c0 * simd_dot(m.columns.1, c0)).normalized()
        if c1 == nil {
            let fallback = abs(c0.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(0, 0, 1)
            c1 = simd_cross(fallback, c0).normalized() ?? SIMD3<Double>(0, 1, 0)
        }
        let u1 = c1!
        var c2 = simd_cross(c0, u1).normalized() ?? SIMD3<Double>(0, 0, 1)
        if simd_dot(c2, m.columns.2) < 0.0 {
            c2 = -c2
        }
        return simd_double3x3(columns: (c0, u1, c2))
    }

    private static func axisVector(for handle: GizmoHandle, in frame: simd_double3x3) -> SIMD3<Double> {
        switch handle {
        case .xAxis: return frame.columns.0
        case .yAxis: return frame.columns.1
        case .zAxis: return frame.columns.2
        default: return frame.columns.1
        }
    }

    private static func planeNormal(for handle: GizmoHandle, in frame: simd_double3x3) -> SIMD3<Double> {
        switch handle {
        case .xyPlane: return frame.columns.2
        case .xzPlane: return frame.columns.1
        case .yzPlane: return frame.columns.0
        default: return frame.columns.1
        }
    }

    private static func planeBasis(for handle: GizmoHandle, in frame: simd_double3x3) -> (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>) {
        switch handle {
        case .xyPlane: return (frame.columns.0, frame.columns.1, frame.columns.2)
        case .xzPlane: return (frame.columns.0, frame.columns.2, frame.columns.1)
        case .yzPlane: return (frame.columns.1, frame.columns.2, frame.columns.0)
        default: return (frame.columns.0, frame.columns.1, frame.columns.2)
        }
    }

    private static func rotationAxisVector(
        for handle: GizmoHandle,
        in frame: simd_double3x3,
        viewNormal: SIMD3<Double>
    ) -> SIMD3<Double> {
        switch handle {
        case .xAxis: return frame.columns.0
        case .yAxis: return frame.columns.1
        case .zAxis: return frame.columns.2
        case .uniform, .xyPlane, .xzPlane, .yzPlane:
            return viewNormal.normalized() ?? SIMD3<Double>(0, 0, 1)
        }
    }

    private static func handleShortName(_ handle: GizmoHandle) -> String {
        switch handle {
        case .xAxis: return "X"
        case .yAxis: return "Y"
        case .zAxis: return "Z"
        case .xyPlane: return "XY"
        case .xzPlane: return "XZ"
        case .yzPlane: return "YZ"
        case .uniform: return "View"
        }
    }

    private static func projectPerpendicular(_ v: SIMD3<Double>, normal: SIMD3<Double>) -> SIMD3<Double> {
        v - normal * simd_dot(v, normal)
    }

    /// Closest point on axis line `pivot + t * axis` to ray `rayOrigin + s * rayDir`.
    private static func closestPointOnAxis(
        pivot: SIMD3<Double>,
        axis: SIMD3<Double>,
        rayOrigin: SIMD3<Double>,
        rayDir: SIMD3<Double>
    ) -> SIMD3<Double>? {
        guard let d1 = axis.normalized(), let d2 = rayDir.normalized() else { return nil }
        let w0 = pivot - rayOrigin
        let b = simd_dot(d1, d2)
        let denom = 1.0 - b * b
        if denom > 1e-8 {
            let d = simd_dot(d1, w0)
            let e = simd_dot(d2, w0)
            let t = (b * e - d) / denom
            guard t.isFinite else { return nil }
            return pivot + d1 * t
        }
        return nil
    }

    /// Intersects ray `rayOrigin + s * rayDir` with infinite plane `(planePoint, planeNormal)`.
    private static func intersectRayPlane(
        rayOrigin: SIMD3<Double>,
        rayDir: SIMD3<Double>,
        planePoint: SIMD3<Double>,
        planeNormal: SIMD3<Double>
    ) -> SIMD3<Double>? {
        guard let n = planeNormal.normalized() else { return nil }
        let denom = simd_dot(rayDir, n)
        guard abs(denom) > 1e-7 else { return nil }
        let t = simd_dot(planePoint - rayOrigin, n) / denom
        guard t.isFinite else { return nil }
        return rayOrigin + rayDir * t
    }

    private static func hitTestAxes(
        screenPoint: SIMD2<Double>,
        pivotWorld: SIMD3<Double>,
        frame: simd_double3x3,
        scale: Double,
        project: (SIMD3<Double>) -> SIMD3<Double>?
    ) -> GizmoHandle? {
        let axes: [(GizmoHandle, SIMD3<Double>)] = [
            (.xAxis, frame.columns.0),
            (.yAxis, frame.columns.1),
            (.zAxis, frame.columns.2)
        ]

        var best: (handle: GizmoHandle, dist: Double, depth: Double)? = nil
        for (handle, dir) in axes {
            let w0 = pivotWorld + dir * (axisShaftStart * scale)
            let w1 = pivotWorld + dir * (axisShaftEnd * scale)
            guard let p0 = project(w0), let p1 = project(w1) else { continue }
            let a = SIMD2<Double>(p0.x, p0.y)
            let b = SIMD2<Double>(p1.x, p1.y)
            let (dist, t) = pointToSegmentDistance2D(screenPoint, a, b)
            guard dist <= hitTolerancePoints else { continue }
            let depth = p0.z + (p1.z - p0.z) * t
            if let cur = best {
                let diff = dist - cur.dist
                if diff < -1.5 || (abs(diff) <= 1.5 && depth < cur.depth) {
                    best = (handle, dist, depth)
                }
            } else {
                best = (handle, dist, depth)
            }
        }
        return best?.handle
    }

    private static func hitTestRing(
        screenPoint: SIMD2<Double>,
        center: SIMD3<Double>,
        normal: SIMD3<Double>,
        radius: Double,
        segments: Int,
        project: (SIMD3<Double>) -> SIMD3<Double>?
    ) -> (distance: Double, depth: Double)? {
        guard let n = normal.normalized() else { return nil }
        let upHint = abs(n.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
        guard let u = simd_cross(n, upHint).normalized() else { return nil }
        let v = simd_cross(n, u)

        var projected: [SIMD3<Double>?] = []
        projected.reserveCapacity(segments)
        for k in 0..<segments {
            let angle = Double(k) * 2.0 * .pi / Double(segments)
            let worldPt = center + (u * cos(angle) + v * sin(angle)) * radius
            projected.append(project(worldPt))
        }

        var bestDist = Double.infinity
        var bestDepth = Double.infinity
        for k in 0..<segments {
            guard let p0 = projected[k], let p1 = projected[(k + 1) % segments] else { continue }
            let a = SIMD2<Double>(p0.x, p0.y)
            let b = SIMD2<Double>(p1.x, p1.y)
            let (d, t) = pointToSegmentDistance2D(screenPoint, a, b)
            let depth = p0.z + (p1.z - p0.z) * t
            if d < bestDist - 1e-6 || (abs(d - bestDist) <= 1e-6 && depth < bestDepth) {
                bestDist = d
                bestDepth = depth
            }
        }

        guard bestDist.isFinite else { return nil }
        return (bestDist, bestDepth)
    }

    private static func pointToSegmentDistance2D(
        _ p: SIMD2<Double>,
        _ a: SIMD2<Double>,
        _ b: SIMD2<Double>
    ) -> (distance: Double, t: Double) {
        let ab = b - a
        let lenSq = simd_length_squared(ab)
        if lenSq < 1e-12 {
            return (simd_distance(p, a), 0.0)
        }
        let t = min(max(simd_dot(p - a, ab) / lenSq, 0.0), 1.0)
        let proj = a + ab * t
        return (simd_distance(p, proj), t)
    }

    private static func cross2D(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        a.x * b.y - a.y * b.x
    }

    private static func pointInQuad2D(
        _ p: SIMD2<Double>,
        _ q0: SIMD2<Double>,
        _ q1: SIMD2<Double>,
        _ q2: SIMD2<Double>,
        _ q3: SIMD2<Double>
    ) -> Bool {
        return pointInTriangle2D(p, q0, q1, q2) || pointInTriangle2D(p, q0, q2, q3)
    }

    private static func pointInTriangle2D(
        _ p: SIMD2<Double>,
        _ a: SIMD2<Double>,
        _ b: SIMD2<Double>,
        _ c: SIMD2<Double>
    ) -> Bool {
        let c1 = cross2D(b - a, p - a)
        let c2 = cross2D(c - b, p - b)
        let c3 = cross2D(a - c, p - c)
        let hasNeg = (c1 < 0) || (c2 < 0) || (c3 < 0)
        let hasPos = (c1 > 0) || (c2 > 0) || (c3 > 0)
        return !(hasNeg && hasPos)
    }
}
