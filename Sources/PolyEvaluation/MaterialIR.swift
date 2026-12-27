import Foundation
import simd
import PolyCore

/// Reference material response in scene-linear units. Opacity is straight
/// coverage, independent of transmission through a surface.
public struct MaterialClosure: Sendable, Equatable {
    public var rayPortal: RayPortal?
    public var baseColor: SIMD4<Double> = .one
    public var metallic = 0.0
    public var roughness = 0.5
    public var transmission = 0.0
    public var ior = 1.5
    public var emission = SIMD3<Double>.zero
    public var anisotropy = 0.0
    public var subsurface = 0.0
    public var hairRoughness = 0.0
    public var volumeDensity = 0.0
    public var displacement = 0.0
    public var normal = SIMD3<Double>(0, 0, 1)
    public var opacity: Double { baseColor.w }

    fileprivate func layered(with b: Self, weight: Double) -> Self {
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * weight }
        var result = self
        result.baseColor += (b.baseColor - baseColor) * weight
        result.emission += (b.emission - emission) * weight
        result.normal = unit(normal + (b.normal - normal) * weight)
        result.metallic = mix(metallic, b.metallic)
        result.roughness = mix(roughness, b.roughness)
        result.transmission = mix(transmission, b.transmission)
        result.ior = mix(ior, b.ior)
        result.anisotropy = mix(anisotropy, b.anisotropy)
        result.subsurface = mix(subsurface, b.subsurface)
        result.hairRoughness = mix(hairRoughness, b.hairRoughness)
        result.volumeDensity = mix(volumeDensity, b.volumeDensity)
        result.displacement = mix(displacement, b.displacement)
        return result
    }
}

private func unit(_ v: SIMD3<Double>) -> SIMD3<Double> {
    v.isFinite && simd_length_squared(v) > 1e-20 ? simd_normalize(v) : SIMD3(0, 0, 1)
}

public struct MaterialIR: Sendable {
    public let rayPortal: RayPortal?
    public let instructions: [MaterialProgram.Instruction]
    public let output: Int
    static let hairLimit = "The Metal path tracer lights hair along the strands under direct lights. Other renderers may show a plain surface. Light scattering inside a strand is approximated."
    public let approximations: [String]
    public let baked: Bool
    /// Only dependencies of the actual surface count. Disconnected nodes
    /// and shader passes can still be present in the validated program.
    public let previewsUV: Bool

    public static func compile(material: MaterialResource) throws -> Self {
        guard let program = material.shaderGraph?.program else {
            throw PolyCoreError.invalidOperation("Choose a typed material graph first.")
        }
        try material.validateSurface()
        let (instructions, output) = try program.lower()
        var active: Set<Int> = [output]
        for i in instructions.indices.reversed() where active.contains(i) {
            active.formUnion(instructions[i].operands)
        }
        let ops = Set(active.map { instructions[$0].op })
        var notes: [String] = []
        let portal = try program.rayPortal()
        let previewsUV = portal == nil && !program.baked && ops.contains(.uv)
            && ops.isDisjoint(with: [.position, .normal])
        if portal != nil { notes.append("Only realistic pictures look through the portal. The live view and exports show its tint.") }
        if portal == nil && !program.baked && !ops.isDisjoint(with: [.uv, .position, .normal, .imageColor, .imageData]) {
            if previewsUV {
                notes.append("Pictures preview color, opacity, roughness and metal on one repeating UV tile. Other settings use the center sample. Bake maps for finer detail and export.")
            } else {
                notes.append("Pictures use a single sample for this graph. Bake maps to show the pattern.")
            }
        }
        if ops.contains(.layer) { notes.append("Layers are mixed into one surface before the light is added.") }
        if ops.contains(.volume) { notes.append("Fog in this material is equally thick everywhere.") }
        if ops.contains(.hair) { notes.append(Self.hairLimit) }
        if ops.contains(.displacement) { notes.append("Displacement does not move the surface yet.") }
        if ops.contains(.surfaceNormal) { notes.append("Bumps from this graph show only in the sample picture.") }
        if ops.contains(.world) { notes.append("A world output shows as a glowing surface.") }
        return Self(rayPortal: portal, instructions: instructions, output: output, approximations: notes,
                    baked: program.baked, previewsUV: previewsUV)
    }

    public static func compileAsync(material: MaterialResource) async throws -> Self {
        try Task.checkCancellation()
        let result = try await Task.detached(priority: .userInitiated) { try compile(material: material) }.value
        try Task.checkCancellation()
        return result
    }

    /// Backends share this projection onto the native material uniforms. Existing
    /// image bindings remain intact in the source document.
    public func resolvedMaterial(from source: MaterialResource) -> MaterialResource {
        let c = evaluate(uv: SIMD2(repeating: 0.5))
        var result = source
        result.baseColorFactor = baked ? .one : c.baseColor
        result.metallicFactor = baked ? 1 : c.metallic
        result.roughnessFactor = baked ? 1 : c.roughness
        if !baked {
            result.baseColorTexture = nil
            result.metallicRoughnessTexture = nil
        }
        result.emissiveFactor = c.emission
        result.transmissionFactor = c.transmission
        result.ior = c.ior
        result.anisotropy = c.anisotropy
        result.volumeDensity = c.volumeDensity
        result.hairRoughness = c.hairRoughness
        result.subsurfaceFactor = c.subsurface
        return result
    }

    /// The sampler returns straight RGBA in the source image encoding. Only
    /// color-image RGB channels undergo the sRGB transfer.
    public func evaluate(uv: SIMD2<Double>, position: SIMD3<Double> = .zero,
                         normal: SIMD3<Double> = SIMD3(0, 0, 1),
                         sample: (TextureBinding, SIMD2<Double>) -> SIMD4<Double> = { _, _ in .one }) -> MaterialClosure {
        var registers: [Register] = []
        registers.reserveCapacity(instructions.count)
        return evaluate(uv: uv, position: position, normal: normal, sample: sample, registers: &registers)
    }

    struct Register {
        var vector = SIMD4<Double>.zero
        var surface = MaterialClosure()
    }

    func evaluate(uv: SIMD2<Double>, position: SIMD3<Double>, normal: SIMD3<Double>,
                  sample: (TextureBinding, SIMD2<Double>) -> SIMD4<Double>, registers: inout [Register]) -> MaterialClosure {
        registers.removeAll(keepingCapacity: true)
        func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
        for op in instructions {
            func vector(_ i: Int) -> SIMD4<Double> { registers[op.operands[i]].vector }
            func xyz(_ i: Int) -> SIMD3<Double> {
                let v = vector(i)
                return SIMD3(v.x, v.y, v.z)
            }
            func x(_ i: Int) -> Double { vector(i).x }
            func surface(_ i: Int) -> MaterialClosure { registers[op.operands[i]].surface }
            var r = Register()
            switch op.op {
            case .constant:
                switch op.value {
                case .float(let value): r.vector.x = value
                case .vec3(let value): r.vector = SIMD4(value, 0)
                case .color(let value): r.vector = value
                default: break
                }
            case .input, .group: break // resolved to shared registers by lowering
            case .uv: r.vector = SIMD4(uv.x, uv.y, 0, 0)
            case .position: r.vector = SIMD4(position, 0)
            case .normal: r.vector = SIMD4(unit(normal), 0)
            case .mapping: r.vector = vector(0) * vector(1) + vector(2)
            case .x: r.vector.x = vector(0).x
            case .y: r.vector.x = vector(0).y
            case .imageColor, .imageData:
                let v = vector(0)
                if let texture = op.texture { r.vector = sample(texture, SIMD2(v.x, v.y)) }
                if op.op == .imageColor {
                    for i in 0..<3 { r.vector[i] = Double(ColorService.sRGBToLinear(Float(r.vector[i]))) }
                }
            case .noise:
                let value = sin(simd_dot(xyz(0) * x(1), SIMD3(12.9898, 78.233, 45.164))) * 43758.5453
                r.vector.x = value - floor(value)
            case .checker:
                let v = xyz(0) * x(1)
                r.vector.x = abs((floor(v.x) + floor(v.y) + floor(v.z)).truncatingRemainder(dividingBy: 2))
            case .add: r.vector.x = x(0) + x(1)
            case .subtract: r.vector.x = x(0) - x(1)
            case .multiply: r.vector.x = x(0) * x(1)
            case .divide: r.vector.x = abs(x(1)) < 1e-12 ? 0 : x(0) / x(1)
            case .alpha: r.vector.x = vector(0).w
            case .ramp: r.vector = vector(0) + (vector(1) - vector(0)) * clamp(x(2))
            case .normalMap: r.vector = SIMD4(unit(xyz(0) * 2 - .one), 0)
            case .bump: r.vector = SIMD4(unit(SIMD3(-x(0) * x(2), -x(1) * x(2), 1)), 0)
            case .rayPortal:
                r.surface.rayPortal = rayPortal
                r.surface.baseColor = SIMD4(xyz(0),1)
            case .principled, .glass, .emission, .world:
                r.surface.baseColor = simd_clamp(vector(0), .zero, .one)
                r.surface.normal = unit(normal)
                if op.op == .principled {
                    r.surface.metallic = clamp(x(1))
                    r.surface.roughness = clamp(x(2))
                    r.surface.baseColor.w *= clamp(x(3))
                } else if op.op == .glass {
                    r.surface.transmission = 1
                    r.surface.roughness = clamp(x(1))
                    r.surface.ior = min(3, max(1, x(2)))
                } else {
                    r.surface.emission = simd_max(.zero, xyz(0)) * max(0, x(1))
                }
            case .layer: r.surface = surface(0).layered(with: surface(1), weight: clamp(x(2)))
            case .anisotropic: r.surface = surface(0); r.surface.anisotropy = clamp(x(1))
            case .subsurface: r.surface = surface(0); r.surface.subsurface = clamp(x(1))
            case .volume: r.surface = surface(0); r.surface.volumeDensity = min(1000, max(0, x(1)))
            case .hair: r.surface = surface(0); r.surface.hairRoughness = clamp(x(1))
            case .surfaceNormal: r.surface = surface(0); r.surface.normal = unit(xyz(1))
            case .displacement: r.surface = surface(0); r.surface.displacement = x(1)
            }
            if !r.vector.isFinite { r.vector = .zero }
            r.vector = simd_clamp(r.vector, SIMD4(repeating: -1e6), SIMD4(repeating: 1e6))
            registers.append(r)
        }
        return registers[output].surface
    }
}
