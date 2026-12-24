import Foundation
import PolyCore
import simd

public enum PropertyDriverEvaluator {
    /// Consume the same action samples as ordinary animation. Drivers operate
    /// after strip blending and before object constraints and joint IK.
    public static func applying(_ result: AnimationEvaluationResult,
                                snapshot: DocumentSnapshot) -> AnimationEvaluationResult {
        guard !result.hasErrors else { return result }
        guard let animation = snapshot.propertyAnimation, !animation.isEmpty else {
            var pose = result.pose
            pose.applyFaceControls(of: snapshot)
            return .init(pose: pose, diagnostics: result.diagnostics)
        }
        var pose = result.pose
        var diagnostics = result.diagnostics
        do {
            let steps = try animation.plan(in: snapshot)
            var values: [AnimatedPath: Double] = [:]
            for entry in animation.custom { values[entry.path] = entry.value }
            func read(_ path: AnimatedPath) throws -> Double {
                if let value = values[path] { return value }
                let id = ObjectID(rawValue: path.owner)
                let axis = path.channel.component
                switch path.channel {
                case .locationX, .locationY, .locationZ:
                    if let transform = pose.objectTransforms[id] { return transform.translation[axis] }
                case .scaleX, .scaleY, .scaleZ:
                    if let transform = pose.objectTransforms[id] { return transform.scale[axis] }
                case .lightIntensity:
                    if let value = pose.lightIntensities[id] { return value }
                case .cameraFocalLength:
                    if let value = pose.cameraFocalLengths[id] { return value }
                case .shapeWeight:
                    if let shape = path.element, let value = pose.shapeKeyWeights[ShapeKeyID(rawValue: shape)] { return value }
                case .jointX, .jointY, .jointZ, .jointAngle:
                    if let element = path.element {
                        let joint = JointID(rawValue: element)
                        if path.channel == .jointAngle {
                            if let rotation = pose.jointRotations[joint],
                               let rest = snapshot.skeletons[SkeletonID(rawValue: path.owner)]?.joints.first(where: { $0.id == joint }) {
                                return rotation.angularDistanceRadians(to: rest.restLocalTransform.rotation)
                            }
                        } else if let position = pose.jointTranslations[joint] { return position[axis] }
                    }
                default: break
                }
                return try path.defaultValue(in: snapshot, custom: animation.custom)
            }

            if let clip = pose.clipID.flatMap({ snapshot.clips[$0] }) {
                let curves = Dictionary(grouping: animation.curves, by: \.clipID)
                for (sample, part) in Companion.samples(of: clip, at: pose.evaluatedTick, in: snapshot) {
                    for curve in curves[sample.clipID] ?? [] {
                        var target = curve.target
                        if let slot = sample.slot {
                            guard target.channel.isObjectProperty, target.owner == slot.source.rawValue else { continue }
                            target = .init(slot.target.rawValue, target.channel, element: target.element, key: target.key)
                            _ = try target.defaultValue(in: snapshot, custom: animation.custom)
                        }
                        if let part, !part.contains(target) { continue }
                        let base = try read(target)
                        guard sample.tick.magnitude <= 1 << 61 else {
                            throw DriverError(target.description, "Sample time is outside the supported tick range.")
                        }
                        var value = AnimationEvaluator.sampleScalar(keyframes: curve.keys, at: sample.tick, defaultValue: base,
                            trackID: curve.id, diagnostics: &diagnostics, channel: curve.channel, extrapolation: curve.extrapolation)
                        // Back and Elastic leave the range of the keys, and so may noise and a continued slope.
                        if curve.usesAnimationEditing { value = target.channel.nearestValid(value) }
                        values[target] = sample.blend(value, over: base)
                    }
                }
            }
            for step in steps {
                var inputs = ["time": TimeClock.ticksToSeconds(pose.evaluatedTick), "tick": Double(pose.evaluatedTick)]
                for key in step.driver.variables.keys.sorted() {
                    let source = step.driver.variables[key]!
                    inputs[key] = try source.checked(read(source))
                }
                values[step.driver.target] = try step.driver.target.checked(step.expression.evaluate(inputs))
            }
            if diagnostics.contains(where: { $0.severity == .error }) {
                return .init(pose: result.pose, diagnostics: diagnostics)
            }
            for path in values.keys.sorted(by: { $0.description < $1.description }) {
                let value = try path.checked(values[path]!)
                let oid = ObjectID(rawValue: path.owner)
                let axis = path.channel.component
                switch path.channel {
                case .locationX, .locationY, .locationZ: pose.objectTransforms[oid]?.translation[axis] = value
                case .scaleX, .scaleY, .scaleZ: pose.objectTransforms[oid]?.scale[axis] = value
                case .lightIntensity: pose.lightIntensities[oid] = value
                case .cameraFocalLength: pose.cameraFocalLengths[oid] = value
                case .shapeWeight:
                    if let id = path.element.map(ShapeKeyID.init(rawValue:)) {
                        pose.shapeKeyWeights[id] = snapshot.objects[oid]?.kind.meshData?.shapeKeys.key(id)?.limited(value) ?? value
                    }
                case .jointX, .jointY, .jointZ:
                    guard let id = path.element,
                          let rig = snapshot.skeletons[SkeletonID(rawValue: path.owner)],
                          let joint = rig.joints.first(where: { $0.id.rawValue == id }) else { continue }
                    let rest = rig.poseOverrides[joint.id] ?? joint.restLocalTransform
                    pose.jointTranslations[joint.id, default: rest.translation][axis] = value
                default: break
                }
            }
            pose.propertyValues = values
            pose.applyFaceControls(of: snapshot)
            return .init(pose: pose, diagnostics: diagnostics)
        } catch {
            diagnostics.append(.init(code: "ANIM_PROPERTY_DRIVER", severity: .error,
                message: error.localizedDescription, targetEntity: (error as? DriverError)?.path,
                suggestedAction: "Correct the path, dependency cycle or expression before playback."))
            return .init(pose: result.pose, diagnostics: diagnostics)
        }
    }
}

public extension EvaluatedPose {
    /// Material, light-color, modifier and node replacements are transient.
    /// Transform and rig properties already reside in the evaluated pose.
    func projectedSnapshot(from source: DocumentSnapshot) -> DocumentSnapshot {
        guard !propertyValues.isEmpty else { return source }
        var doc = source
        for (path, value) in propertyValues {
            let object = ObjectID(rawValue: path.owner)
            let material = MaterialID(rawValue: path.owner)
            let axis = path.channel.component
            switch path.channel {
            case .lightRed, .lightGreen, .lightBlue:
                if case .light(var light) = doc.objects[object]?.kind {
                    light.color[axis] = value
                    doc.objects[object]?.kind = .light(light)
                }
            case .baseRed, .baseGreen, .baseBlue, .opacity:
                doc.materials[material]?.baseColorFactor[axis] = value
            case .emissionRed, .emissionGreen, .emissionBlue:
                doc.materials[material]?.emissiveFactor[axis] = value
            case .metallic: doc.materials[material]?.metallicFactor = value
            case .roughness: doc.materials[material]?.roughnessFactor = value
            case .shaderInput:
                if let i = doc.materials[material]?.shaderGraph?.program?.nodes.firstIndex(where: { $0.id == path.key }) {
                    doc.materials[material]?.shaderGraph?.program?.nodes[i].value = .float(value)
                }
            case .geometryInput:
                if var data = doc.objects[object]?.kind.meshData, let key = path.key,
                   let i = data.geometryGraph?.nodes.firstIndex(where: { $0.id.rawValue == path.element }) {
                    // Newer nodes refuse what is outside their range. A curve may overshoot it between keys.
                    let node = data.geometryGraph!.nodes[i]
                    let range = node.kind.needsSceneGraph || node.kind == .group ? data.geometryGraph!.parameter(key, of: node)?.range : nil
                    data.geometryGraph!.nodes[i].parameters[key] = .float(range.map { min($0.upperBound, max($0.lowerBound, value)) } ?? value)
                    doc.objects[object]?.kind = .mesh(data)
                } else if var data = doc.objects[object]?.kind.meshData, let key = path.key,
                          data.geometryGraph?.id.rawValue == path.element {
                    data.geometryGraph?.animate(key, to: value)
                    doc.objects[object]?.kind = .mesh(data)
                }
            case .modifierNumber:
                guard var data = doc.objects[object]?.kind.meshData, let key = path.key,
                      let i = data.modifiers.firstIndex(where: { $0.id.rawValue == path.element }),
                      let range = data.modifiers[i].numbers.first(where: { $0.key == key })?.range else { continue }
                // A curve may overshoot between its keys.
                data.modifiers[i][number: key] = min(range.upperBound, max(range.lowerBound, value))
                doc.objects[object]?.kind = .mesh(data)
            case .bevelWidth, .thickness, .deformFactor:
                guard var data = doc.objects[object]?.kind.meshData,
                      let i = data.modifiers.firstIndex(where: { $0.id.rawValue == path.element }) else { continue }
                switch data.modifiers[i].kind {
                case .bevel(_, let segments, let filter, let angle, let shape):
                    data.modifiers[i].kind = .bevel(width: value, segments: segments, filter: filter, angleDegrees: angle, shape: shape)
                case .solidify(_, let offset, let rim):
                    data.modifiers[i].kind = .solidify(thickness: value, offset: offset, createRim: rim)
                case .simpleDeform(let mode, let axis, let degrees, _):
                    data.modifiers[i].kind = .simpleDeform(mode: mode, axis: axis, angleDegrees: degrees, factor: value)
                default: continue
                }
                doc.objects[object]?.kind = .mesh(data)
            default: break
            }
        }
        return doc
    }
}
