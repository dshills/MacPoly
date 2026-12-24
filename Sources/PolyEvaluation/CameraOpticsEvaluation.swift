import PolyCore
import simd

public extension CameraOptics {
    /// The lens of one camera at an evaluated frame: keys and drivers applied, focus distance measured to the focus object.
    static func evaluated(_ rest: CameraOptics, of camera: ObjectID, pose: EvaluatedPose,
                          worldMatrices: [ObjectID: simd_double4x4]) -> CameraOptics {
        var optics = rest
        for channel in animatedChannels {
            if let value = pose.propertyValues[AnimatedPath(camera.rawValue, channel)] { optics.set(value, for: channel) }
        }
        if let focused = optics.focus?.localPoint, let target = optics.focus?.objectID, let eye = worldMatrices[camera], let world = worldMatrices[target] {
            let back = SIMD3<Double>(eye.columns.2.x, eye.columns.2.y, eye.columns.2.z)
            let offset = eye.columns.3 - world * SIMD4(focused, 1)
            let depth = simd_dot(SIMD3(offset.x, offset.y, offset.z), simd_normalize(back))
            if depth.isFinite {
                optics.focus?.distance = min(max(depth, CameraFocus.distanceRange.lowerBound), CameraFocus.distanceRange.upperBound)
            }
        }
        return optics
    }
}

public extension EvaluatedCamera {
    /// This camera as its own view shows it: the whole picture in the middle, with some room around it.
    func viewfinder(pictureAspect: Double, viewAspect: Double) -> EvaluatedCamera {
        let view = optics.viewfinder(pictureAspect: pictureAspect, viewAspect: viewAspect)
        switch projection {
        case .perspective:
            return replacing(projection: projection, optics: view.optics, aspectRatio: viewAspect)
        case .orthographic(let width):
            return replacing(projection: .orthographic(width: width * view.zoom), optics: view.optics, aspectRatio: viewAspect)
        }
    }

    /// The same lens at another place. `world` is the camera's own matrix: right, up, back and position.
    func moved(to world: simd_double4x4) -> EvaluatedCamera {
        func axis(_ column: SIMD4<Double>) -> SIMD3<Double> { simd_normalize(SIMD3(column.x, column.y, column.z)) }
        let right = axis(world.columns.0), up = axis(world.columns.1), back = axis(world.columns.2)
        let eye = SIMD3(world.columns.3.x, world.columns.3.y, world.columns.3.z)
        let view = simd_double4x4(columns: (
            SIMD4(right.x, up.x, back.x, 0), SIMD4(right.y, up.y, back.y, 0), SIMD4(right.z, up.z, back.z, 0),
            SIMD4(-simd_dot(right, eye), -simd_dot(up, eye), -simd_dot(back, eye), 1)))
        return EvaluatedCamera(objectID: objectID, name: name, position: eye, forward: -back, up: up, viewMatrix: view,
                               projMatrix: projMatrix, projection: projection, near: near, far: far, aspectRatio: aspectRatio,
                               showSafeFrame: showSafeFrame, optics: optics)
    }

    private func replacing(projection: CameraProjection, optics: CameraOptics, aspectRatio: Double) -> EvaluatedCamera {
        let matrix = switch projection {
        case .perspective(let length):
            CameraMath.perspective(focalLengthMM: length, aspectRatio: aspectRatio, near: near, far: far, optics: optics)
        case .orthographic(let width):
            CameraMath.orthographic(width: width, aspectRatio: aspectRatio, near: near, far: far, optics: optics)
        }
        return EvaluatedCamera(objectID: objectID, name: name, position: position, forward: forward, up: up, viewMatrix: viewMatrix,
                               projMatrix: matrix, projection: projection, near: near, far: far, aspectRatio: aspectRatio,
                               showSafeFrame: showSafeFrame, optics: optics)
    }
}

public extension CameraBackdrop {
    /// A card in front of the camera that covers `extent` of its picture.
    func card(extent: SIMD2<Double>, pictureAspect: Double, camera: EvaluatedCamera) -> ReferencePicture {
        let distance = max(camera.near * 4, 1)
        let frame = CameraOptics.viewfinderFrame(pictureAspect: pictureAspect, viewAspect: camera.aspectRatio)
        let shift = camera.optics.pictureShift(aspectRatio: camera.aspectRatio)
        let width = switch camera.projection {
        case .perspective(let length): camera.optics.horizontalSpanMM(aspectRatio: camera.aspectRatio) / length * distance
        case .orthographic(let width): width
        }
        let height = width / camera.aspectRatio
        let right = simd_cross(camera.forward, camera.up)
        let center = camera.position + camera.forward * distance + right * (shift.x * width) + camera.up * (shift.y * height)
        return ReferencePicture(id: id, name: name, imageID: imageID ?? ImageID(), position: center,
                                rotation: Quatd.fromRotationMatrix(simd_double3x3(columns: (right, camera.up, -camera.forward))),
                                size: SIMD2(width * frame.x * extent.x, height * frame.y * extent.y), opacity: opacity)
    }
}
