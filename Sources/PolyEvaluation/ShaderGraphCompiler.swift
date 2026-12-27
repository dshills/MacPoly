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
        if let node = graph.nodes.first(where: { !$0.hasMetalSource }) {
            if graph.nodes.contains(where: \.hasNonNativeNoiseSampling) {
                return .failure(.invalidOperation("Non-native Noise is CPU-only and has no standalone Metal source."))
            }
            return .failure(.invalidOperation("‘\(node.name)’ works through images and has no Metal source."))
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

            case .value, .rgb, .mapping, .imageTexture, .gradientTexture, .brickTexture,
                 .magicTexture, .whiteNoiseTexture, .colorCurves, .hueSaturation, .brightnessContrast, .gamma,
                 .invertColor, .separateColor, .combineColor, .colorToValue, .separateVector, .combineVector,
                 .vectorMath, .mapRange, .clamp, .bump, .normalMap:
                break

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
        images: [ImageID: ImageResource] = [:],
        width: Int = 256,
        height: Int = 256
    ) -> Result<BakedShaderTextures, PolyCoreError> {
        guard width >= 1 && width <= 4096 && height >= 1 && height <= 4096 else {
            return .failure(.invalidOperation("Procedural shader bake dimensions must be in 1...4096 (got \(width)x\(height))."))
        }

        if graph.nodes.contains(where: \.hasNonNativeNoiseSampling) {
            return .failure(.invalidOperation("Non-native Noise cannot be exported as procedural maps yet."))
        }
        if graph.program != nil {
            do {
                return .success(try bakeMaterial(MaterialResource(shaderGraph: graph), images: [:], width: width, height: height))
            } catch let error as PolyCoreError { return .failure(error) }
            catch { return .failure(.invalidOperation(error.localizedDescription)) }
        }
        let compiledMSL: String
        if graph.nodes.allSatisfy(\.hasMetalSource) {
            switch compileToMSL(graph: graph) {
            case .success(let msl):
                compiledMSL = msl
            case .failure(let err):
                return .failure(err)
            }
        } else { compiledMSL = "" }

        do {
            return .success(try MaterialNodeBaker.plainMaps(graph, images: images, width: width, height: height, compiledMSL: compiledMSL))
        } catch let error as PolyCoreError { return .failure(error) }
        catch { return .failure(.invalidOperation(error.localizedDescription)) }
    }

    // MARK: - MSL Preamble & Formatting

    private static func finiteDouble(_ value: NodeValue?, default fallback: Double) -> Double {
        value?.floatValue.flatMap { $0.isFinite ? $0 : nil } ?? fallback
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

private extension ShaderNode {
    /// The readable Metal source covers the first ten nodes with their original settings.
    var hasMetalSource: Bool {
        guard !hasNonNativeNoiseSampling, !kind.isRecent, texture == nil, parameters["stopCount"] == nil else { return false }
        let added: Set<String> = switch kind {
        case .noiseTexture: ["type", "roughness", "lacunarity", "distortion"]
        case .voronoiTexture: ["sampling", "feature", "metric", "randomness", "smoothness"]
        case .waveTexture: ["type", "spacing", "direction", "profile", "detail", "phase"]
        case .colorRamp: ["interpolation"]
        default: []
        }
        return kind.settings.allSatisfy { !added.contains($0.key) || value(of: $0) == $0.standard }
    }
}
