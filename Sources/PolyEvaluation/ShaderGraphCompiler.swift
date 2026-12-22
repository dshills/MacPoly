import Foundation
import simd
import PolyCore

// MARK: - Procedural Shader Graph Compiler & Texture Baker (V1.6 / Track C)

public struct BakedShaderTextures: Sendable {
    public let baseColorPNG: Data
    public let metallicRoughnessPNG: Data
    public let compiledMSL: String
    public let defaultMetallic: Double
    public let defaultRoughness: Double

    public init(
        baseColorPNG: Data,
        metallicRoughnessPNG: Data,
        compiledMSL: String,
        defaultMetallic: Double,
        defaultRoughness: Double
    ) {
        self.baseColorPNG = baseColorPNG
        self.metallicRoughnessPNG = metallicRoughnessPNG
        self.compiledMSL = compiledMSL
        self.defaultMetallic = defaultMetallic
        self.defaultRoughness = defaultRoughness
    }
}

public enum ShaderGraphCompiler {

    // MARK: - MSL Compilation

    /// Compiles a `ShaderNodeGraph` DAG into standalone Metal Shading Language source
    /// exposing `evaluate_procedural_surface(float2 uv, float3 objPos, float3 N, float3 V)`.
    public static func compileToMSL(graph: ShaderNodeGraph) -> Result<String, PolyCoreError> {
        guard graph.program == nil else {
            return .failure(.invalidOperation("Typed materials use the validated closure interpreter. Use a material bake for exchange."))
        }
        let order: [NodeID]
        switch graph.topologicalOrder() {
        case .success(let ordered):
            order = ordered
        case .failure(let cycleErr):
            return .failure(.invalidOperation(cycleErr.message))
        }

        let nodeByID = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        var incomingByNode: [NodeID: [NodeLink]] = [:]
        incomingByNode.reserveCapacity(graph.nodes.count)
        for link in graph.links {
            incomingByNode[link.toNodeID, default: []].append(link)
        }

        enum ExprType {
            case float
            case float3
            case float4
        }
        struct MSLExpr {
            let code: String
            let type: ExprType
        }

        var outputs: [NodeID: [String: MSLExpr]] = [:]
        var bodyLines: [String] = []
        bodyLines.reserveCapacity(order.count * 4 + 16)
        bodyLines.append("    (void)uv; (void)objPos; (void)N; (void)V;")
        bodyLines.append("    ProceduralSurfaceOut out;")
        bodyLines.append("    out.baseColor = float4(0.8f, 0.8f, 0.8f, 1.0f);")
        bodyLines.append("    out.metallic = 0.0f;")
        bodyLines.append("    out.roughness = 0.5f;")
        bodyLines.append("    out.emissive = float3(0.0f, 0.0f, 0.0f);")

        func coerce(_ expr: MSLExpr, to target: ExprType) -> String {
            switch (expr.type, target) {
            case (.float, .float), (.float3, .float3), (.float4, .float4):
                return expr.code
            case (.float, .float3):
                return "float3(\(expr.code))"
            case (.float, .float4):
                return "float4(\(expr.code), \(expr.code), \(expr.code), 1.0f)"
            case (.float3, .float):
                return "((\(expr.code)).x + (\(expr.code)).y + (\(expr.code)).z) * 0.33333334f"
            case (.float3, .float4):
                return "float4(\(expr.code), 1.0f)"
            case (.float4, .float):
                return "dot((\(expr.code)).rgb, float3(0.2126f, 0.7152f, 0.0722f))"
            case (.float4, .float3):
                return "(\(expr.code)).rgb"
            }
        }

        func lookupInput(_ nodeID: NodeID, sockets: [String]) -> MSLExpr? {
            let incoming = incomingByNode[nodeID] ?? []
            for s in sockets {
                if let link = incoming.first(where: { $0.toSocket == s }),
                   let nodeOuts = outputs[link.fromNodeID] {
                    if let exact = nodeOuts[link.fromSocket] { return exact }
                    let lowerFrom = link.fromSocket.lowercased()
                    if let ci = nodeOuts.first(where: { $0.key.lowercased() == lowerFrom })?.value { return ci }
                    if let primary = nodeOuts["Color"] ?? nodeOuts["Fac"] ?? nodeOuts["Distance"] ?? nodeOuts["Value"] ?? nodeOuts["UV"] {
                        return primary
                    }
                }
            }
            for s in sockets {
                let lowerS = s.lowercased()
                if let link = incoming.first(where: { $0.toSocket.lowercased() == lowerS }),
                   let nodeOuts = outputs[link.fromNodeID] {
                    if let exact = nodeOuts[link.fromSocket] { return exact }
                    let lowerFrom = link.fromSocket.lowercased()
                    if let ci = nodeOuts.first(where: { $0.key.lowercased() == lowerFrom })?.value { return ci }
                    if let primary = nodeOuts["Color"] ?? nodeOuts["Fac"] ?? nodeOuts["Distance"] ?? nodeOuts["Value"] ?? nodeOuts["UV"] {
                        return primary
                    }
                }
            }
            return nil
        }

        func resolveFloat(_ node: ShaderNode, sockets: [String], paramKeys: [String], defaultVal: Double) -> String {
            if let expr = lookupInput(node.id, sockets: sockets) {
                return coerce(expr, to: .float)
            }
            for k in paramKeys {
                if let v = node.parameters[k]?.floatValue, v.isFinite {
                    return mslFloat(v)
                }
            }
            return mslFloat(defaultVal)
        }

        func resolveVec3(_ node: ShaderNode, sockets: [String], defaultExpr: String) -> String {
            if let expr = lookupInput(node.id, sockets: sockets) {
                return coerce(expr, to: .float3)
            }
            return defaultExpr
        }

        func resolveColor(_ node: ShaderNode, sockets: [String], paramKeys: [String], defaultVal: SIMD4<Double>) -> String {
            if let expr = lookupInput(node.id, sockets: sockets) {
                return coerce(expr, to: .float4)
            }
            for k in paramKeys {
                if let c = node.parameters[k]?.colorValue, c.isFinite {
                    return mslFloat4(c)
                }
                if let v = node.parameters[k]?.vec3Value, v.isFinite {
                    return mslFloat4(SIMD4<Double>(v.x, v.y, v.z, 1.0))
                }
            }
            return mslFloat4(defaultVal)
        }

        for (idx, nodeID) in order.enumerated() {
            guard let node = nodeByID[nodeID] else { continue }
            let pfx = "n\(idx)"

            switch node.kind {
            case .texCoord:
                bodyLines.append("    float3 \(pfx)_uv = float3(uv.x, uv.y, 0.0f);")
                bodyLines.append("    float3 \(pfx)_obj = objPos;")
                bodyLines.append("    float3 \(pfx)_nrm = normalize(length(N) > 1e-6f ? N : float3(0.0f, 0.0f, 1.0f));")
                outputs[nodeID] = [
                    "UV": MSLExpr(code: "\(pfx)_uv", type: .float3),
                    "Generated": MSLExpr(code: "\(pfx)_uv", type: .float3),
                    "Object": MSLExpr(code: "\(pfx)_obj", type: .float3),
                    "Normal": MSLExpr(code: "\(pfx)_nrm", type: .float3)
                ]

            case .noiseTexture:
                let vec = resolveVec3(node, sockets: ["Vector"], defaultExpr: "float3(uv.x, uv.y, 0.0f)")
                let scale = resolveFloat(node, sockets: ["Scale"], paramKeys: ["scale"], defaultVal: 5.0)
                let detail = max(1, min(8, node.parameters["detail"]?.intValue ?? 3))
                bodyLines.append("    float3 \(pfx)_p = (\(vec)) * (\(scale));")
                bodyLines.append("    float \(pfx)_fac = macpoly_fbm(\(pfx)_p, \(detail));")
                bodyLines.append("    float4 \(pfx)_col = float4(\(pfx)_fac, macpoly_fbm(\(pfx)_p + float3(31.7f, 17.3f, 9.1f), \(detail)), macpoly_fbm(\(pfx)_p + float3(53.2f, 41.9f, 23.7f), \(detail)), 1.0f);")
                outputs[nodeID] = [
                    "Fac": MSLExpr(code: "\(pfx)_fac", type: .float),
                    "Color": MSLExpr(code: "\(pfx)_col", type: .float4)
                ]

            case .voronoiTexture:
                let vec = resolveVec3(node, sockets: ["Vector"], defaultExpr: "float3(uv.x, uv.y, 0.0f)")
                let scale = resolveFloat(node, sockets: ["Scale"], paramKeys: ["scale"], defaultVal: 5.0)
                bodyLines.append("    float3 \(pfx)_p = (\(vec)) * (\(scale));")
                bodyLines.append("    float \(pfx)_dist = macpoly_voronoi(\(pfx)_p);")
                bodyLines.append("    float4 \(pfx)_col = macpoly_voronoi_color(\(pfx)_p);")
                outputs[nodeID] = [
                    "Distance": MSLExpr(code: "\(pfx)_dist", type: .float),
                    "Fac": MSLExpr(code: "\(pfx)_dist", type: .float),
                    "Color": MSLExpr(code: "\(pfx)_col", type: .float4)
                ]

            case .checkerTexture:
                let vec = resolveVec3(node, sockets: ["Vector"], defaultExpr: "float3(uv.x, uv.y, 0.0f)")
                let scale = resolveFloat(node, sockets: ["Scale"], paramKeys: ["scale"], defaultVal: 8.0)
                let colA = resolveColor(node, sockets: ["ColorA", "Color1"], paramKeys: ["colorA", "color1"], defaultVal: SIMD4<Double>(0.15, 0.16, 0.18, 1.0))
                let colB = resolveColor(node, sockets: ["ColorB", "Color2"], paramKeys: ["colorB", "color2"], defaultVal: SIMD4<Double>(0.88, 0.89, 0.91, 1.0))
                bodyLines.append("    float \(pfx)_fac = macpoly_checker(\(vec), \(scale));")
                bodyLines.append("    float4 \(pfx)_col = mix(\(colA), \(colB), \(pfx)_fac);")
                outputs[nodeID] = [
                    "Fac": MSLExpr(code: "\(pfx)_fac", type: .float),
                    "Color": MSLExpr(code: "\(pfx)_col", type: .float4)
                ]

            case .waveTexture:
                let vec = resolveVec3(node, sockets: ["Vector"], defaultExpr: "float3(uv.x, uv.y, 0.0f)")
                let scale = resolveFloat(node, sockets: ["Scale"], paramKeys: ["scale"], defaultVal: 6.0)
                let distortion = resolveFloat(node, sockets: ["Distortion"], paramKeys: ["distortion"], defaultVal: 2.0)
                bodyLines.append("    float \(pfx)_fac = macpoly_wave(\(vec), \(scale), \(distortion));")
                bodyLines.append("    float4 \(pfx)_col = float4(\(pfx)_fac, \(pfx)_fac, \(pfx)_fac, 1.0f);")
                outputs[nodeID] = [
                    "Fac": MSLExpr(code: "\(pfx)_fac", type: .float),
                    "Color": MSLExpr(code: "\(pfx)_col", type: .float4)
                ]

            case .colorRamp:
                let fac = resolveFloat(node, sockets: ["Fac"], paramKeys: ["fac"], defaultVal: 0.5)
                let colA = resolveColor(node, sockets: ["ColorA"], paramKeys: ["colorA"], defaultVal: SIMD4<Double>(0.0, 0.0, 0.0, 1.0))
                let colB = resolveColor(node, sockets: ["ColorB"], paramKeys: ["colorB"], defaultVal: SIMD4<Double>(1.0, 1.0, 1.0, 1.0))
                let posA = finiteDouble(node.parameters["posA"], default: 0.0)
                let posB = finiteDouble(node.parameters["posB"], default: 1.0)
                let span = max(1e-5, posB - posA)
                bodyLines.append("    float \(pfx)_t = clamp(((\(fac)) - \(mslFloat(posA))) / \(mslFloat(span)), 0.0f, 1.0f);")
                bodyLines.append("    float4 \(pfx)_col = mix(\(colA), \(colB), \(pfx)_t);")
                outputs[nodeID] = [
                    "Color": MSLExpr(code: "\(pfx)_col", type: .float4),
                    "Alpha": MSLExpr(code: "\(pfx)_col.a", type: .float)
                ]

            case .mixColor:
                let fac = resolveFloat(node, sockets: ["Fac"], paramKeys: ["fac"], defaultVal: 0.5)
                let colA = resolveColor(node, sockets: ["ColorA", "Color1", "A"], paramKeys: ["colorA", "color1"], defaultVal: SIMD4<Double>(0.0, 0.0, 0.0, 1.0))
                let colB = resolveColor(node, sockets: ["ColorB", "Color2", "B"], paramKeys: ["colorB", "color2"], defaultVal: SIMD4<Double>(1.0, 1.0, 1.0, 1.0))
                let mode = (node.parameters["mode"] ?? node.parameters["blendMode"])?.stringValue?.lowercased() ?? "mix"
                bodyLines.append("    float \(pfx)_t = clamp(\(fac), 0.0f, 1.0f);")
                bodyLines.append("    float4 \(pfx)_a = \(colA);")
                bodyLines.append("    float4 \(pfx)_b = \(colB);")
                switch mode {
                case "multiply":
                    bodyLines.append("    float4 \(pfx)_col = mix(\(pfx)_a, \(pfx)_a * \(pfx)_b, \(pfx)_t);")
                case "add":
                    bodyLines.append("    float4 \(pfx)_col = clamp(\(pfx)_a + \(pfx)_b * \(pfx)_t, 0.0f, 1.0f);")
                case "screen":
                    bodyLines.append("    float4 \(pfx)_scr = float4(1.0f) - (float4(1.0f) - \(pfx)_a) * (float4(1.0f) - \(pfx)_b);")
                    bodyLines.append("    float4 \(pfx)_col = mix(\(pfx)_a, \(pfx)_scr, \(pfx)_t);")
                default:
                    bodyLines.append("    float4 \(pfx)_col = mix(\(pfx)_a, \(pfx)_b, \(pfx)_t);")
                }
                outputs[nodeID] = [
                    "Color": MSLExpr(code: "\(pfx)_col", type: .float4)
                ]

            case .math:
                let a = resolveFloat(node, sockets: ["ValueA", "A", "Value"], paramKeys: ["valueA", "a", "value"], defaultVal: 0.0)
                let b = resolveFloat(node, sockets: ["ValueB", "B"], paramKeys: ["valueB", "b"], defaultVal: 0.0)
                let op = (node.parameters["operation"] ?? node.parameters["op"])?.stringValue?.lowercased() ?? "add"
                let clampOut = node.parameters["clamp"]?.boolValue ?? false
                bodyLines.append("    float \(pfx)_a = \(a);")
                bodyLines.append("    float \(pfx)_b = \(b);")
                let rawExpr: String
                switch op {
                case "subtract", "sub": rawExpr = "\(pfx)_a - \(pfx)_b"
                case "multiply", "mul": rawExpr = "\(pfx)_a * \(pfx)_b"
                case "divide", "div": rawExpr = "(abs(\(pfx)_b) > 1e-6f ? (\(pfx)_a / \(pfx)_b) : 0.0f)"
                case "power", "pow": rawExpr = "pow(max(\(pfx)_a, 0.0f), \(pfx)_b)"
                case "min": rawExpr = "min(\(pfx)_a, \(pfx)_b)"
                case "max": rawExpr = "max(\(pfx)_a, \(pfx)_b)"
                case "sine", "sin": rawExpr = "sin(\(pfx)_a)"
                case "cosine", "cos": rawExpr = "cos(\(pfx)_a)"
                case "abs": rawExpr = "abs(\(pfx)_a)"
                case "invert": rawExpr = "1.0f - \(pfx)_a"
                case "modulo", "mod": rawExpr = "(abs(\(pfx)_b) > 1e-6f ? fmod(\(pfx)_a, \(pfx)_b) : 0.0f)"
                case "smoothstep": rawExpr = "smoothstep(0.0f, 1.0f, \(pfx)_a)"
                default: rawExpr = "\(pfx)_a + \(pfx)_b"
                }
                if clampOut {
                    bodyLines.append("    float \(pfx)_val = clamp(\(rawExpr), 0.0f, 1.0f);")
                } else {
                    bodyLines.append("    float \(pfx)_val = \(rawExpr);")
                }
                outputs[nodeID] = [
                    "Value": MSLExpr(code: "\(pfx)_val", type: .float),
                    "Fac": MSLExpr(code: "\(pfx)_val", type: .float)
                ]

            case .fresnel:
                let ior = resolveFloat(node, sockets: ["IOR"], paramKeys: ["ior"], defaultVal: 1.45)
                let nrm = resolveVec3(node, sockets: ["Normal"], defaultExpr: "N")
                bodyLines.append("    float \(pfx)_ior = max(1.0f, \(ior));")
                bodyLines.append("    float \(pfx)_r0 = (1.0f - \(pfx)_ior) / (1.0f + \(pfx)_ior);")
                bodyLines.append("    float \(pfx)_f0 = \(pfx)_r0 * \(pfx)_r0;")
                bodyLines.append("    float3 \(pfx)_nn = normalize(length(\(nrm)) > 1e-6f ? (\(nrm)) : float3(0.0f, 0.0f, 1.0f));")
                bodyLines.append("    float3 \(pfx)_nv = normalize(length(V) > 1e-6f ? V : float3(0.0f, 0.0f, 1.0f));")
                bodyLines.append("    float \(pfx)_ndv = clamp(dot(\(pfx)_nn, \(pfx)_nv), 0.0f, 1.0f);")
                bodyLines.append("    float \(pfx)_fac = clamp(\(pfx)_f0 + (1.0f - \(pfx)_f0) * pow(max(1.0f - \(pfx)_ndv, 0.0f), 5.0f), 0.0f, 1.0f);")
                outputs[nodeID] = [
                    "Fac": MSLExpr(code: "\(pfx)_fac", type: .float)
                ]

            case .principledOutput:
                let baseColor = resolveColor(node, sockets: ["BaseColor", "Base Color", "Color"], paramKeys: ["baseColor"], defaultVal: SIMD4<Double>(0.8, 0.8, 0.8, 1.0))
                let metallic = resolveFloat(node, sockets: ["Metallic"], paramKeys: ["metallic"], defaultVal: 0.0)
                let roughness = resolveFloat(node, sockets: ["Roughness"], paramKeys: ["roughness"], defaultVal: 0.5)
                let emissive: String
                if let emExpr = lookupInput(nodeID, sockets: ["Emissive", "Emission"]) {
                    emissive = coerce(emExpr, to: .float3)
                } else if let ev = node.parameters["emissive"]?.vec3Value, ev.isFinite {
                    emissive = mslFloat3(ev)
                } else if let ec = node.parameters["emissive"]?.colorValue, ec.isFinite {
                    emissive = mslFloat3(SIMD3<Double>(ec.x, ec.y, ec.z))
                } else {
                    emissive = "float3(0.0f, 0.0f, 0.0f)"
                }
                bodyLines.append("    out.baseColor = clamp(\(baseColor), 0.0f, 1.0f);")
                bodyLines.append("    out.metallic = clamp(\(metallic), 0.0f, 1.0f);")
                bodyLines.append("    out.roughness = clamp(\(roughness), 0.04f, 1.0f);")
                bodyLines.append("    out.emissive = max(\(emissive), float3(0.0f));")
            }
        }

        bodyLines.append("    return out;")

        let source = mslPreamble + "\nProceduralSurfaceOut evaluate_procedural_surface(float2 uv, float3 objPos, float3 N, float3 V) {\n"
            + bodyLines.joined(separator: "\n")
            + "\n}\n"

        return .success(source)
    }

    // MARK: - CPU Procedural Map Baking

    /// Evaluates the shader node graph across `[0, 1]^2` UV space on CPU and encodes
    /// `baseColorPNG` (sRGB) and `metallicRoughnessPNG` (linear: R=255 AO, G=roughness, B=metallic).
    public static func bakeProceduralMaps(
        graph: ShaderNodeGraph,
        width: Int = 256,
        height: Int = 256
    ) -> Result<BakedShaderTextures, PolyCoreError> {
        guard width >= 1 && width <= 4096 && height >= 1 && height <= 4096 else {
            return .failure(.invalidOperation("Procedural shader bake dimensions must be in 1...4096 (got \(width)x\(height))."))
        }

        if graph.program != nil {
            do {
                return .success(try bakeMaterial(MaterialResource(shaderGraph: graph), images: [:], width: width, height: height))
            } catch let error as PolyCoreError { return .failure(error) }
            catch { return .failure(.invalidOperation(error.localizedDescription)) }
        }
        let compiledMSL: String
        switch compileToMSL(graph: graph) {
        case .success(let msl):
            compiledMSL = msl
        case .failure(let err):
            return .failure(err)
        }

        let order: [NodeID]
        switch graph.topologicalOrder() {
        case .success(let ordered):
            order = ordered
        case .failure(let cycleErr):
            return .failure(.invalidOperation(cycleErr.message))
        }

        let plan = buildBakePlan(graph: graph, order: order)

        let pixelCount = width * height
        var baseColorBytes = [UInt8](repeating: 0, count: pixelCount * 4)
        var mrBytes = [UInt8](repeating: 0, count: pixelCount * 4)

        var floatRegs = [Float](repeating: 0.0, count: plan.floatRegisterCount)
        var vec3Regs = [SIMD3<Float>](repeating: .zero, count: plan.vec3RegisterCount)
        var colorRegs = [SIMD4<Float>](repeating: SIMD4<Float>(0, 0, 0, 1), count: plan.colorRegisterCount)

        let invW = 1.0 / Float(width)
        let invH = 1.0 / Float(height)
        let defaultN = SIMD3<Float>(0, 0, 1)
        let defaultV = SIMD3<Float>(0, 0, 1)

        for y in 0..<height {
            let v = (Float(y) + 0.5) * invH
            for x in 0..<width {
                let u = (Float(x) + 0.5) * invW
                let uv3 = SIMD3<Float>(u, v, 0.0)
                let objPos = SIMD3<Float>(u * 2.0 - 1.0, v * 2.0 - 1.0, 0.0)

                var outBaseColor = SIMD4<Float>(0.8, 0.8, 0.8, 1.0)
                var outMetallic: Float = 0.0
                var outRoughness: Float = 0.5

                for op in plan.ops {
                    switch op {
                    case .texCoord(let uvReg, let objReg, let nrmReg):
                        vec3Regs[uvReg] = uv3
                        vec3Regs[objReg] = objPos
                        vec3Regs[nrmReg] = defaultN

                    case .noiseTexture(let vecSrc, let scaleSrc, let detail, let facReg, let colReg):
                        let p = evalVec3(vecSrc, uv3: uv3, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let s = evalFloat(scaleSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let ps = p * s
                        let f = cpuFBM(ps, detail: detail)
                        floatRegs[facReg] = f
                        if colReg >= 0 {
                            let g = cpuFBM(ps + SIMD3<Float>(31.7, 17.3, 9.1), detail: detail)
                            let b = cpuFBM(ps + SIMD3<Float>(53.2, 41.9, 23.7), detail: detail)
                            colorRegs[colReg] = SIMD4<Float>(f, g, b, 1.0)
                        }

                    case .voronoiTexture(let vecSrc, let scaleSrc, let distReg, let colReg):
                        let p = evalVec3(vecSrc, uv3: uv3, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let s = evalFloat(scaleSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let ps = p * s
                        let (dist, cellColor) = cpuVoronoi(ps)
                        floatRegs[distReg] = dist
                        if colReg >= 0 {
                            colorRegs[colReg] = cellColor
                        }

                    case .checkerTexture(let vecSrc, let scaleSrc, let colASrc, let colBSrc, let facReg, let colReg):
                        let p = evalVec3(vecSrc, uv3: uv3, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let s = evalFloat(scaleSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let f = cpuChecker(p, scale: s)
                        floatRegs[facReg] = f
                        let ca = evalColor(colASrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let cb = evalColor(colBSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        colorRegs[colReg] = ca + (cb - ca) * f

                    case .waveTexture(let vecSrc, let scaleSrc, let distSrc, let facReg, let colReg):
                        let p = evalVec3(vecSrc, uv3: uv3, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let s = evalFloat(scaleSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let d = evalFloat(distSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let f = cpuWave(p, scale: s, distortion: d)
                        floatRegs[facReg] = f
                        colorRegs[colReg] = SIMD4<Float>(f, f, f, 1.0)

                    case .colorRamp(let facSrc, let colASrc, let colBSrc, let posA, let invSpan, let colReg, let alphaReg):
                        let f = evalFloat(facSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let t = max(0.0, min(1.0, (f - posA) * invSpan))
                        let ca = evalColor(colASrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let cb = evalColor(colBSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let c = ca + (cb - ca) * t
                        colorRegs[colReg] = c
                        floatRegs[alphaReg] = c.w

                    case .mixColor(let facSrc, let colASrc, let colBSrc, let mode, let colReg):
                        let t = max(0.0, min(1.0, evalFloat(facSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)))
                        let ca = evalColor(colASrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let cb = evalColor(colBSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let res: SIMD4<Float>
                        switch mode {
                        case .mix:
                            res = ca + (cb - ca) * t
                        case .multiply:
                            let m = ca * cb
                            res = ca + (m - ca) * t
                        case .add:
                            res = simd_clamp(ca + cb * t, SIMD4<Float>(repeating: 0.0), SIMD4<Float>(repeating: 1.0))
                        case .screen:
                            let one = SIMD4<Float>(repeating: 1.0)
                            let scr = one - (one - ca) * (one - cb)
                            res = ca + (scr - ca) * t
                        }
                        colorRegs[colReg] = res

                    case .math(let aSrc, let bSrc, let opKind, let clampOut, let outReg):
                        let a = evalFloat(aSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let b = evalFloat(bSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        var val: Float
                        switch opKind {
                        case .add: val = a + b
                        case .subtract: val = a - b
                        case .multiply: val = a * b
                        case .divide: val = abs(b) > 1e-6 ? (a / b) : 0.0
                        case .power: val = powf(max(a, 0.0), b)
                        case .min: val = min(a, b)
                        case .max: val = max(a, b)
                        case .sine: val = sinf(a)
                        case .cosine: val = cosf(a)
                        case .abs: val = abs(a)
                        case .invert: val = 1.0 - a
                        case .modulo: val = abs(b) > 1e-6 ? fmodf(a, b) : 0.0
                        case .smoothstep:
                            let t = max(0.0, min(1.0, a))
                            val = t * t * (3.0 - 2.0 * t)
                        }
                        if clampOut { val = max(0.0, min(1.0, val)) }
                        floatRegs[outReg] = val.isFinite ? val : 0.0

                    case .fresnel(let iorSrc, let nrmSrc, let outReg):
                        let ior = max(1.0, evalFloat(iorSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs))
                        let nRaw = evalVec3(nrmSrc, uv3: defaultN, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        let nLen = simd_length(nRaw)
                        let nn = nLen > 1e-6 ? (nRaw / nLen) : defaultN
                        let r0 = (1.0 - ior) / (1.0 + ior)
                        let f0 = r0 * r0
                        let ndv = max(0.0, min(1.0, simd_dot(nn, defaultV)))
                        let fres = f0 + (1.0 - f0) * powf(max(1.0 - ndv, 0.0), 5.0)
                        floatRegs[outReg] = max(0.0, min(1.0, fres))

                    case .principledOutput(let baseColorSrc, let metallicSrc, let roughnessSrc):
                        let bc = evalColor(baseColorSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)
                        outBaseColor = simd_clamp(bc, SIMD4<Float>(repeating: 0.0), SIMD4<Float>(repeating: 1.0))
                        outMetallic = max(0.0, min(1.0, evalFloat(metallicSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)))
                        outRoughness = max(0.04, min(1.0, evalFloat(roughnessSrc, floats: floatRegs, vec3s: vec3Regs, colors: colorRegs)))
                    }
                }

                let byteIdx = (y * width + x) * 4
                baseColorBytes[byteIdx + 0] = ColorService.linearToSRGB8(outBaseColor.x)
                baseColorBytes[byteIdx + 1] = ColorService.linearToSRGB8(outBaseColor.y)
                baseColorBytes[byteIdx + 2] = ColorService.linearToSRGB8(outBaseColor.z)
                baseColorBytes[byteIdx + 3] = ColorService.linearToUInt8(outBaseColor.w)

                // glTF metallicRoughness packing: R = 255 (AO), G = linear roughness, B = linear metallic, A = 255
                mrBytes[byteIdx + 0] = 255
                mrBytes[byteIdx + 1] = ColorService.linearToUInt8(outRoughness)
                mrBytes[byteIdx + 2] = ColorService.linearToUInt8(outMetallic)
                mrBytes[byteIdx + 3] = 255
            }
        }

        let baseColorPNG: Data
        switch MeshHandle.encodeRGBA8ToPNG(
            rgba8: Data(baseColorBytes),
            width: width,
            height: height,
            isSRGB: true,
            preserveAlpha: true
        ) {
        case .success(let png):
            baseColorPNG = png
        case .failure(let err):
            return .failure(err)
        }

        let metallicRoughnessPNG: Data
        switch MeshHandle.encodeRGBA8ToPNG(
            rgba8: Data(mrBytes),
            width: width,
            height: height,
            isSRGB: false,
            preserveAlpha: false
        ) {
        case .success(let png):
            metallicRoughnessPNG = png
        case .failure(let err):
            return .failure(err)
        }

        return .success(BakedShaderTextures(
            baseColorPNG: baseColorPNG,
            metallicRoughnessPNG: metallicRoughnessPNG,
            compiledMSL: compiledMSL,
            defaultMetallic: plan.defaultMetallic,
            defaultRoughness: plan.defaultRoughness
        ))
    }

    // MARK: - Compiled CPU Execution Plan

    private enum ValueSource {
        case floatConst(Float)
        case colorConst(SIMD4<Float>)
        case defaultUV
        case floatReg(Int)
        case vec3Reg(Int)
        case colorReg(Int)
    }

    private enum MixMode {
        case mix, multiply, add, screen
    }

    private enum MathOp {
        case add, subtract, multiply, divide, power, min, max, sine, cosine, abs, invert, modulo, smoothstep
    }

    private enum BakeOp {
        case texCoord(uvReg: Int, objReg: Int, nrmReg: Int)
        case noiseTexture(vec: ValueSource, scale: ValueSource, detail: Int, facReg: Int, colReg: Int)
        case voronoiTexture(vec: ValueSource, scale: ValueSource, distReg: Int, colReg: Int)
        case checkerTexture(vec: ValueSource, scale: ValueSource, colA: ValueSource, colB: ValueSource, facReg: Int, colReg: Int)
        case waveTexture(vec: ValueSource, scale: ValueSource, distortion: ValueSource, facReg: Int, colReg: Int)
        case colorRamp(fac: ValueSource, colA: ValueSource, colB: ValueSource, posA: Float, invSpan: Float, colReg: Int, alphaReg: Int)
        case mixColor(fac: ValueSource, colA: ValueSource, colB: ValueSource, mode: MixMode, colReg: Int)
        case math(a: ValueSource, b: ValueSource, op: MathOp, clampOut: Bool, outReg: Int)
        case fresnel(ior: ValueSource, normal: ValueSource, outReg: Int)
        case principledOutput(baseColor: ValueSource, metallic: ValueSource, roughness: ValueSource)
    }

    private struct BakePlan {
        let ops: [BakeOp]
        let floatRegisterCount: Int
        let vec3RegisterCount: Int
        let colorRegisterCount: Int
        let defaultMetallic: Double
        let defaultRoughness: Double
    }

    private static func buildBakePlan(graph: ShaderNodeGraph, order: [NodeID]) -> BakePlan {
        let nodeByID = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        var incomingByNode: [NodeID: [NodeLink]] = [:]
        var outgoingSocketsUsed: [NodeID: Set<String>] = [:]
        for link in graph.links {
            incomingByNode[link.toNodeID, default: []].append(link)
            outgoingSocketsUsed[link.fromNodeID, default: []].insert(link.fromSocket.lowercased())
        }

        var floatRegCount = 0
        var vec3RegCount = 0
        var colorRegCount = 0

        func allocFloat() -> Int { defer { floatRegCount += 1 }; return floatRegCount }
        func allocVec3() -> Int { defer { vec3RegCount += 1 }; return vec3RegCount }
        func allocColor() -> Int { defer { colorRegCount += 1 }; return colorRegCount }

        var nodeOutSources: [NodeID: [String: ValueSource]] = [:]
        var ops: [BakeOp] = []
        ops.reserveCapacity(order.count)

        var defaultMetallic = 0.0
        var defaultRoughness = 0.5

        func lookupSource(_ nodeID: NodeID, sockets: [String]) -> ValueSource? {
            let incoming = incomingByNode[nodeID] ?? []
            for s in sockets {
                if let link = incoming.first(where: { $0.toSocket == s }),
                   let outs = nodeOutSources[link.fromNodeID] {
                    if let exact = outs[link.fromSocket] { return exact }
                    let lf = link.fromSocket.lowercased()
                    if let ci = outs.first(where: { $0.key.lowercased() == lf })?.value { return ci }
                    if let primary = outs["Color"] ?? outs["Fac"] ?? outs["Distance"] ?? outs["Value"] ?? outs["UV"] {
                        return primary
                    }
                }
            }
            for s in sockets {
                let ls = s.lowercased()
                if let link = incoming.first(where: { $0.toSocket.lowercased() == ls }),
                   let outs = nodeOutSources[link.fromNodeID] {
                    if let exact = outs[link.fromSocket] { return exact }
                    let lf = link.fromSocket.lowercased()
                    if let ci = outs.first(where: { $0.key.lowercased() == lf })?.value { return ci }
                    if let primary = outs["Color"] ?? outs["Fac"] ?? outs["Distance"] ?? outs["Value"] ?? outs["UV"] {
                        return primary
                    }
                }
            }
            return nil
        }

        func floatSrc(_ node: ShaderNode, sockets: [String], paramKeys: [String], defaultVal: Double) -> ValueSource {
            if let s = lookupSource(node.id, sockets: sockets) { return s }
            for k in paramKeys {
                if let v = node.parameters[k]?.floatValue, v.isFinite {
                    return .floatConst(Float(v))
                }
            }
            return .floatConst(Float(defaultVal))
        }

        func colorSrc(_ node: ShaderNode, sockets: [String], paramKeys: [String], defaultVal: SIMD4<Double>) -> ValueSource {
            if let s = lookupSource(node.id, sockets: sockets) { return s }
            for k in paramKeys {
                if let c = node.parameters[k]?.colorValue, c.isFinite {
                    return .colorConst(SIMD4<Float>(Float(c.x), Float(c.y), Float(c.z), Float(c.w)))
                }
                if let v = node.parameters[k]?.vec3Value, v.isFinite {
                    return .colorConst(SIMD4<Float>(Float(v.x), Float(v.y), Float(v.z), 1.0))
                }
            }
            return .colorConst(SIMD4<Float>(Float(defaultVal.x), Float(defaultVal.y), Float(defaultVal.z), Float(defaultVal.w)))
        }

        for nodeID in order {
            guard let node = nodeByID[nodeID] else { continue }
            let usedSockets = outgoingSocketsUsed[nodeID] ?? []

            switch node.kind {
            case .texCoord:
                let uvR = allocVec3()
                let objR = allocVec3()
                let nrmR = allocVec3()
                ops.append(.texCoord(uvReg: uvR, objReg: objR, nrmReg: nrmR))
                nodeOutSources[nodeID] = [
                    "UV": .vec3Reg(uvR),
                    "Generated": .vec3Reg(uvR),
                    "Object": .vec3Reg(objR),
                    "Normal": .vec3Reg(nrmR)
                ]

            case .noiseTexture:
                let vec = lookupSource(nodeID, sockets: ["Vector"]) ?? .defaultUV
                let scale = floatSrc(node, sockets: ["Scale"], paramKeys: ["scale"], defaultVal: 5.0)
                let detail = max(1, min(8, node.parameters["detail"]?.intValue ?? 3))
                let facR = allocFloat()
                let needsColor = usedSockets.contains("color")
                let colR = needsColor ? allocColor() : -1
                ops.append(.noiseTexture(vec: vec, scale: scale, detail: detail, facReg: facR, colReg: colR))
                var outs: [String: ValueSource] = ["Fac": .floatReg(facR)]
                if colR >= 0 { outs["Color"] = .colorReg(colR) }
                nodeOutSources[nodeID] = outs

            case .voronoiTexture:
                let vec = lookupSource(nodeID, sockets: ["Vector"]) ?? .defaultUV
                let scale = floatSrc(node, sockets: ["Scale"], paramKeys: ["scale"], defaultVal: 5.0)
                let distR = allocFloat()
                let needsColor = usedSockets.contains("color")
                let colR = needsColor ? allocColor() : -1
                ops.append(.voronoiTexture(vec: vec, scale: scale, distReg: distR, colReg: colR))
                var outs: [String: ValueSource] = [
                    "Distance": .floatReg(distR),
                    "Fac": .floatReg(distR)
                ]
                if colR >= 0 { outs["Color"] = .colorReg(colR) }
                nodeOutSources[nodeID] = outs

            case .checkerTexture:
                let vec = lookupSource(nodeID, sockets: ["Vector"]) ?? .defaultUV
                let scale = floatSrc(node, sockets: ["Scale"], paramKeys: ["scale"], defaultVal: 8.0)
                let colA = colorSrc(node, sockets: ["ColorA", "Color1"], paramKeys: ["colorA", "color1"], defaultVal: SIMD4<Double>(0.15, 0.16, 0.18, 1.0))
                let colB = colorSrc(node, sockets: ["ColorB", "Color2"], paramKeys: ["colorB", "color2"], defaultVal: SIMD4<Double>(0.88, 0.89, 0.91, 1.0))
                let facR = allocFloat()
                let colR = allocColor()
                ops.append(.checkerTexture(vec: vec, scale: scale, colA: colA, colB: colB, facReg: facR, colReg: colR))
                nodeOutSources[nodeID] = [
                    "Fac": .floatReg(facR),
                    "Color": .colorReg(colR)
                ]

            case .waveTexture:
                let vec = lookupSource(nodeID, sockets: ["Vector"]) ?? .defaultUV
                let scale = floatSrc(node, sockets: ["Scale"], paramKeys: ["scale"], defaultVal: 6.0)
                let dist = floatSrc(node, sockets: ["Distortion"], paramKeys: ["distortion"], defaultVal: 2.0)
                let facR = allocFloat()
                let colR = allocColor()
                ops.append(.waveTexture(vec: vec, scale: scale, distortion: dist, facReg: facR, colReg: colR))
                nodeOutSources[nodeID] = [
                    "Fac": .floatReg(facR),
                    "Color": .colorReg(colR)
                ]

            case .colorRamp:
                let fac = floatSrc(node, sockets: ["Fac"], paramKeys: ["fac"], defaultVal: 0.5)
                let colA = colorSrc(node, sockets: ["ColorA"], paramKeys: ["colorA"], defaultVal: SIMD4<Double>(0.0, 0.0, 0.0, 1.0))
                let colB = colorSrc(node, sockets: ["ColorB"], paramKeys: ["colorB"], defaultVal: SIMD4<Double>(1.0, 1.0, 1.0, 1.0))
                let posA = Float(finiteDouble(node.parameters["posA"], default: 0.0))
                let posB = Float(finiteDouble(node.parameters["posB"], default: 1.0))
                let invSpan = 1.0 / max(1e-5, posB - posA)
                let colR = allocColor()
                let alphaR = allocFloat()
                ops.append(.colorRamp(fac: fac, colA: colA, colB: colB, posA: posA, invSpan: invSpan, colReg: colR, alphaReg: alphaR))
                nodeOutSources[nodeID] = [
                    "Color": .colorReg(colR),
                    "Alpha": .floatReg(alphaR)
                ]

            case .mixColor:
                let fac = floatSrc(node, sockets: ["Fac"], paramKeys: ["fac"], defaultVal: 0.5)
                let colA = colorSrc(node, sockets: ["ColorA", "Color1", "A"], paramKeys: ["colorA", "color1"], defaultVal: SIMD4<Double>(0.0, 0.0, 0.0, 1.0))
                let colB = colorSrc(node, sockets: ["ColorB", "Color2", "B"], paramKeys: ["colorB", "color2"], defaultVal: SIMD4<Double>(1.0, 1.0, 1.0, 1.0))
                let modeStr = (node.parameters["mode"] ?? node.parameters["blendMode"])?.stringValue?.lowercased() ?? "mix"
                let mode: MixMode
                switch modeStr {
                case "multiply": mode = .multiply
                case "add": mode = .add
                case "screen": mode = .screen
                default: mode = .mix
                }
                let colR = allocColor()
                ops.append(.mixColor(fac: fac, colA: colA, colB: colB, mode: mode, colReg: colR))
                nodeOutSources[nodeID] = ["Color": .colorReg(colR)]

            case .math:
                let a = floatSrc(node, sockets: ["ValueA", "A", "Value"], paramKeys: ["valueA", "a", "value"], defaultVal: 0.0)
                let b = floatSrc(node, sockets: ["ValueB", "B"], paramKeys: ["valueB", "b"], defaultVal: 0.0)
                let opStr = (node.parameters["operation"] ?? node.parameters["op"])?.stringValue?.lowercased() ?? "add"
                let opKind: MathOp
                switch opStr {
                case "subtract", "sub": opKind = .subtract
                case "multiply", "mul": opKind = .multiply
                case "divide", "div": opKind = .divide
                case "power", "pow": opKind = .power
                case "min": opKind = .min
                case "max": opKind = .max
                case "sine", "sin": opKind = .sine
                case "cosine", "cos": opKind = .cosine
                case "abs": opKind = .abs
                case "invert": opKind = .invert
                case "modulo", "mod": opKind = .modulo
                case "smoothstep": opKind = .smoothstep
                default: opKind = .add
                }
                let clampOut = node.parameters["clamp"]?.boolValue ?? false
                let outR = allocFloat()
                ops.append(.math(a: a, b: b, op: opKind, clampOut: clampOut, outReg: outR))
                nodeOutSources[nodeID] = [
                    "Value": .floatReg(outR),
                    "Fac": .floatReg(outR)
                ]

            case .fresnel:
                let ior = floatSrc(node, sockets: ["IOR"], paramKeys: ["ior"], defaultVal: 1.45)
                let nrm = lookupSource(nodeID, sockets: ["Normal"]) ?? .defaultUV
                let outR = allocFloat()
                ops.append(.fresnel(ior: ior, normal: nrm, outReg: outR))
                nodeOutSources[nodeID] = ["Fac": .floatReg(outR)]

            case .principledOutput:
                let bc = colorSrc(node, sockets: ["BaseColor", "Base Color", "Color"], paramKeys: ["baseColor"], defaultVal: SIMD4<Double>(0.8, 0.8, 0.8, 1.0))
                let met = floatSrc(node, sockets: ["Metallic"], paramKeys: ["metallic"], defaultVal: 0.0)
                let rgh = floatSrc(node, sockets: ["Roughness"], paramKeys: ["roughness"], defaultVal: 0.5)
                defaultMetallic = max(0.0, min(1.0, finiteDouble(node.parameters["metallic"], default: 0.0)))
                defaultRoughness = max(0.04, min(1.0, finiteDouble(node.parameters["roughness"], default: 0.5)))
                ops.append(.principledOutput(baseColor: bc, metallic: met, roughness: rgh))
            }
        }

        return BakePlan(
            ops: ops,
            floatRegisterCount: floatRegCount,
            vec3RegisterCount: vec3RegCount,
            colorRegisterCount: colorRegCount,
            defaultMetallic: defaultMetallic,
            defaultRoughness: defaultRoughness
        )
    }

    @inline(__always)
    private static func evalFloat(
        _ src: ValueSource,
        floats: [Float],
        vec3s: [SIMD3<Float>],
        colors: [SIMD4<Float>]
    ) -> Float {
        switch src {
        case .floatConst(let v): return v
        case .colorConst(let c): return c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722
        case .defaultUV: return 0.0
        case .floatReg(let r): return floats[r]
        case .vec3Reg(let r):
            let v = vec3s[r]
            return (v.x + v.y + v.z) * 0.33333334
        case .colorReg(let r):
            let c = colors[r]
            return c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722
        }
    }

    @inline(__always)
    private static func evalVec3(
        _ src: ValueSource,
        uv3: SIMD3<Float>,
        floats: [Float],
        vec3s: [SIMD3<Float>],
        colors: [SIMD4<Float>]
    ) -> SIMD3<Float> {
        switch src {
        case .defaultUV: return uv3
        case .floatConst(let v): return SIMD3<Float>(repeating: v)
        case .colorConst(let c): return SIMD3<Float>(c.x, c.y, c.z)
        case .floatReg(let r): return SIMD3<Float>(repeating: floats[r])
        case .vec3Reg(let r): return vec3s[r]
        case .colorReg(let r):
            let c = colors[r]
            return SIMD3<Float>(c.x, c.y, c.z)
        }
    }

    @inline(__always)
    private static func evalColor(
        _ src: ValueSource,
        floats: [Float],
        vec3s: [SIMD3<Float>],
        colors: [SIMD4<Float>]
    ) -> SIMD4<Float> {
        switch src {
        case .colorConst(let c): return c
        case .floatConst(let v): return SIMD4<Float>(v, v, v, 1.0)
        case .defaultUV: return SIMD4<Float>(0, 0, 0, 1)
        case .floatReg(let r):
            let v = floats[r]
            return SIMD4<Float>(v, v, v, 1.0)
        case .vec3Reg(let r):
            let v = vec3s[r]
            return SIMD4<Float>(v.x, v.y, v.z, 1.0)
        case .colorReg(let r):
            return colors[r]
        }
    }

    // MARK: - CPU Procedural Noise / Voronoi / Wave / Checker (Parity With MSL)

    @inline(__always)
    private static func fractf(_ x: Float) -> Float {
        x - floorf(x)
    }

    @inline(__always)
    private static func cpuHash31(_ p: SIMD3<Float>) -> Float {
        let q = SIMD3<Float>(fractf(p.x * 0.1031), fractf(p.y * 0.1031), fractf(p.z * 0.1031))
        let d = simd_dot(q, SIMD3<Float>(q.y + 33.33, q.z + 33.33, q.x + 33.33))
        let q2 = q + SIMD3<Float>(repeating: d)
        return fractf((q2.x + q2.y) * q2.z)
    }

    @inline(__always)
    private static func cpuHash33(_ p: SIMD3<Float>) -> SIMD3<Float> {
        var q = SIMD3<Float>(fractf(p.x * 0.1031), fractf(p.y * 0.1030), fractf(p.z * 0.0973))
        let d = simd_dot(q, SIMD3<Float>(q.y + 33.33, q.z + 33.33, q.x + 33.33))
        q += SIMD3<Float>(repeating: d)
        return SIMD3<Float>(
            fractf((q.x + q.y) * q.z),
            fractf((q.x + q.z) * q.y),
            fractf((q.y + q.z) * q.x)
        )
    }

    private static func cpuNoise3D(_ p: SIMD3<Float>) -> Float {
        let i = SIMD3<Float>(floorf(p.x), floorf(p.y), floorf(p.z))
        let f = p - i
        let u = f * f * (SIMD3<Float>(repeating: 3.0) - 2.0 * f)

        let n000 = cpuHash31(i)
        let n100 = cpuHash31(i + SIMD3<Float>(1, 0, 0))
        let n010 = cpuHash31(i + SIMD3<Float>(0, 1, 0))
        let n110 = cpuHash31(i + SIMD3<Float>(1, 1, 0))
        let n001 = cpuHash31(i + SIMD3<Float>(0, 0, 1))
        let n101 = cpuHash31(i + SIMD3<Float>(1, 0, 1))
        let n011 = cpuHash31(i + SIMD3<Float>(0, 1, 1))
        let n111 = cpuHash31(i + SIMD3<Float>(1, 1, 1))

        let x00 = n000 + (n100 - n000) * u.x
        let x10 = n010 + (n110 - n010) * u.x
        let x01 = n001 + (n101 - n001) * u.x
        let x11 = n011 + (n111 - n011) * u.x

        let y0 = x00 + (x10 - x00) * u.y
        let y1 = x01 + (x11 - x01) * u.y
        return y0 + (y1 - y0) * u.z
    }

    private static func cpuFBM(_ p: SIMD3<Float>, detail: Int) -> Float {
        let octaves = max(1, min(8, detail))
        var sum: Float = 0.0
        var amp: Float = 0.5
        var freq: Float = 1.0
        var norm: Float = 0.0
        for _ in 0..<octaves {
            sum += amp * cpuNoise3D(p * freq)
            norm += amp
            amp *= 0.5
            freq *= 2.02
        }
        return norm > 0.0 ? max(0.0, min(1.0, sum / norm)) : 0.0
    }

    private static func cpuVoronoi(_ p: SIMD3<Float>) -> (distance: Float, color: SIMD4<Float>) {
        let n = SIMD3<Float>(floorf(p.x), floorf(p.y), floorf(p.z))
        let f = p - n
        var minDistSq: Float = 8.0
        var bestCell = n

        for dz in -1...1 {
            for dy in -1...1 {
                for dx in -1...1 {
                    let g = SIMD3<Float>(Float(dx), Float(dy), Float(dz))
                    let cell = n + g
                    let o = cpuHash33(cell)
                    let r = g + o - f
                    let d2 = simd_dot(r, r)
                    if d2 < minDistSq {
                        minDistSq = d2
                        bestCell = cell
                    }
                }
            }
        }
        let dist = max(0.0, min(1.0, sqrtf(minDistSq)))
        let col = cpuHash33(bestCell + SIMD3<Float>(7.1, 13.7, 19.3))
        return (dist, SIMD4<Float>(col.x, col.y, col.z, 1.0))
    }

    private static func cpuWave(_ p: SIMD3<Float>, scale: Float, distortion: Float) -> Float {
        let turb = cpuFBM(p * (scale * 0.5), detail: 3)
        let phase = (p.x + p.y + p.z) * scale * Float.pi + distortion * turb * (2.0 * Float.pi)
        return 0.5 + 0.5 * sinf(phase)
    }

    private static func cpuChecker(_ p: SIMD3<Float>, scale: Float) -> Float {
        guard let cx = Int(exactly: floorf(p.x * scale + 1e-4)),
              let cy = Int(exactly: floorf(p.y * scale + 1e-4)),
              let cz = Int(exactly: floorf(p.z * scale + 1e-4)) else { return 0 }
        return ((cx &+ cy &+ cz) & 1) != 0 ? 1.0 : 0.0
    }

    // MARK: - MSL Preamble & Formatting

    private static func finiteDouble(_ value: NodeValue?, default fallback: Double) -> Double {
        if let v = value?.floatValue, v.isFinite {
            return v
        }
        return fallback
    }

    private static func mslFloat(_ v: Double) -> String {
        let safe = v.isFinite ? v : 0.0
        return String(format: "%.6ff", locale: Locale(identifier: "en_US_POSIX"), Float(safe))
    }

    private static func mslFloat3(_ v: SIMD3<Double>) -> String {
        "float3(\(mslFloat(v.x)), \(mslFloat(v.y)), \(mslFloat(v.z)))"
    }

    private static func mslFloat4(_ v: SIMD4<Double>) -> String {
        "float4(\(mslFloat(v.x)), \(mslFloat(v.y)), \(mslFloat(v.z)), \(mslFloat(v.w)))"
    }

    private static let mslPreamble: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct ProceduralSurfaceOut {
        float4 baseColor;
        float metallic;
        float roughness;
        float3 emissive;
    };

    static inline float macpoly_hash31(float3 p) {
        float3 q = fract(p * 0.1031f);
        q += dot(q, q.yzx + 33.33f);
        return fract((q.x + q.y) * q.z);
    }

    static inline float3 macpoly_hash33(float3 p) {
        float3 q = fract(p * float3(0.1031f, 0.1030f, 0.0973f));
        q += dot(q, q.yxz + 33.33f);
        return fract((q.xxy + q.yxx) * q.zyx);
    }

    static inline float macpoly_noise3d(float3 p) {
        float3 i = floor(p);
        float3 f = fract(p);
        float3 u = f * f * (3.0f - 2.0f * f);
        float n000 = macpoly_hash31(i + float3(0.0f, 0.0f, 0.0f));
        float n100 = macpoly_hash31(i + float3(1.0f, 0.0f, 0.0f));
        float n010 = macpoly_hash31(i + float3(0.0f, 1.0f, 0.0f));
        float n110 = macpoly_hash31(i + float3(1.0f, 1.0f, 0.0f));
        float n001 = macpoly_hash31(i + float3(0.0f, 0.0f, 1.0f));
        float n101 = macpoly_hash31(i + float3(1.0f, 0.0f, 1.0f));
        float n011 = macpoly_hash31(i + float3(0.0f, 1.0f, 1.0f));
        float n111 = macpoly_hash31(i + float3(1.0f, 1.0f, 1.0f));
        float x00 = mix(n000, n100, u.x);
        float x10 = mix(n010, n110, u.x);
        float x01 = mix(n001, n101, u.x);
        float x11 = mix(n011, n111, u.x);
        return mix(mix(x00, x10, u.y), mix(x01, x11, u.y), u.z);
    }

    static inline float macpoly_fbm(float3 p, int detail) {
        int octaves = clamp(detail, 1, 8);
        float sum = 0.0f;
        float amp = 0.5f;
        float freq = 1.0f;
        float norm = 0.0f;
        for (int i = 0; i < octaves; ++i) {
            sum += amp * macpoly_noise3d(p * freq);
            norm += amp;
            amp *= 0.5f;
            freq *= 2.02f;
        }
        return norm > 0.0f ? clamp(sum / norm, 0.0f, 1.0f) : 0.0f;
    }

    static inline float macpoly_voronoi(float3 p) {
        float3 n = floor(p);
        float3 f = fract(p);
        float minDistSq = 8.0f;
        for (int dz = -1; dz <= 1; ++dz) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dx = -1; dx <= 1; ++dx) {
                    float3 g = float3(float(dx), float(dy), float(dz));
                    float3 o = macpoly_hash33(n + g);
                    float3 r = g + o - f;
                    minDistSq = min(minDistSq, dot(r, r));
                }
            }
        }
        return clamp(sqrt(minDistSq), 0.0f, 1.0f);
    }

    static inline float4 macpoly_voronoi_color(float3 p) {
        float3 n = floor(p);
        float3 f = fract(p);
        float minDistSq = 8.0f;
        float3 bestCell = n;
        for (int dz = -1; dz <= 1; ++dz) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dx = -1; dx <= 1; ++dx) {
                    float3 g = float3(float(dx), float(dy), float(dz));
                    float3 cell = n + g;
                    float3 o = macpoly_hash33(cell);
                    float3 r = g + o - f;
                    float d2 = dot(r, r);
                    if (d2 < minDistSq) {
                        minDistSq = d2;
                        bestCell = cell;
                    }
                }
            }
        }
        float3 col = macpoly_hash33(bestCell + float3(7.1f, 13.7f, 19.3f));
        return float4(col, 1.0f);
    }

    static inline float macpoly_wave(float3 p, float scale, float distortion) {
        float turb = macpoly_fbm(p * (scale * 0.5f), 3);
        float phase = (p.x + p.y + p.z) * scale * 3.14159265f + distortion * turb * 6.2831853f;
        return 0.5f + 0.5f * sin(phase);
    }

    static inline float macpoly_checker(float3 p, float scale) {
        int3 c = int3(floor(p * scale + 1e-4f));
        return ((c.x + c.y + c.z) & 1) != 0 ? 1.0f : 0.0f;
    }
    """
}
