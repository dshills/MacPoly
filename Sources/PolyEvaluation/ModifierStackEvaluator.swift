import Foundation
import CryptoKit
import simd
import PolyCore

// MARK: - Evaluation Quality (GEO-03)

/// Controls subdivision viewport preview reduction.
/// Full display, offline rendering, and file export MUST all use `.full`.
public enum EvaluationQuality: String, CaseIterable, Codable, Sendable, Hashable {
    case viewport
    case full
}

// MARK: - Evaluated Stack Result

/// Outcome of evaluating an object's modifier stack against its base mesh.
public struct EvaluatedStackResult: Sendable {
    /// Evaluated geometry, or the last valid prefix / base cage if a stage failed.
    public let mesh: MeshHandle
    /// Unmodified base cage mesh.
    public let baseCage: MeshHandle
    /// False if any enabled modifier failed; final outputs depending on this mesh must be blocked.
    public let isValid: Bool
    /// ID of the first enabled modifier that failed, if any.
    public let firstFailingModifierID: ModifierID?
    /// Index among enabled modifiers where failure occurred (used internally for per-instance remapping).
    internal let failingEnabledStageIndex: Int?
    /// Actionable diagnostics keyed by the failing or warning modifier's ID.
    public let stageDiagnostics: [ModifierID: DiagnosticItem]
    /// Ordered diagnostics emitted across all evaluated stages.
    public let allDiagnostics: [DiagnosticItem]
    /// True when `.viewport` quality reduced a subdivision modifier below its full `levels` setting.
    public let usedViewportReducedLevel: Bool
    /// Derived triangle count of `mesh`.
    public let triangleCount: Int
    /// Content-addressed key combining base mesh identity, enabled modifier settings, quality, and evaluator version.
    public let contentKey: String

    public init(
        mesh: MeshHandle,
        baseCage: MeshHandle,
        isValid: Bool,
        firstFailingModifierID: ModifierID? = nil,
        failingEnabledStageIndex: Int? = nil,
        stageDiagnostics: [ModifierID: DiagnosticItem] = [:],
        allDiagnostics: [DiagnosticItem] = [],
        usedViewportReducedLevel: Bool = false,
        triangleCount: Int,
        contentKey: String
    ) {
        self.mesh = mesh
        self.baseCage = baseCage
        self.isValid = isValid
        self.firstFailingModifierID = firstFailingModifierID
        self.failingEnabledStageIndex = failingEnabledStageIndex
        self.stageDiagnostics = stageDiagnostics
        self.allDiagnostics = allDiagnostics
        self.usedViewportReducedLevel = usedViewportReducedLevel
        self.triangleCount = triangleCount
        self.contentKey = contentKey
    }

    /// Remaps modifier-ID-specific failure metadata onto another object sharing the same cached stack content key.
    internal func remapped(for modifiers: [ModifierSpec]) -> EvaluatedStackResult {
        guard let failIdx = failingEnabledStageIndex else { return self }
        let enabled = modifiers.filter(\.enabled)
        guard failIdx < enabled.count else { return self }
        let targetMod = enabled[failIdx]
        if targetMod.id == firstFailingModifierID {
            return self
        }
        var remappedStageDiags: [ModifierID: DiagnosticItem] = [:]
        if let oldID = firstFailingModifierID, let existing = stageDiagnostics[oldID] {
            let updated = DiagnosticItem(
                code: existing.code,
                severity: existing.severity,
                message: existing.message,
                targetEntity: targetMod.id.uuidString,
                suggestedAction: existing.suggestedAction,
                rawDetails: existing.rawDetails
            )
            remappedStageDiags[targetMod.id] = updated
            let remappedAll = allDiagnostics.map { diag in
                diag.targetEntity == oldID.uuidString ? updated : diag
            }
            return EvaluatedStackResult(
                mesh: mesh,
                baseCage: baseCage,
                isValid: isValid,
                firstFailingModifierID: targetMod.id,
                failingEnabledStageIndex: failIdx,
                stageDiagnostics: remappedStageDiags,
                allDiagnostics: remappedAll,
                usedViewportReducedLevel: usedViewportReducedLevel,
                triangleCount: triangleCount,
                contentKey: contentKey
            )
        }
        return self
    }
}

/// Output of "Apply Through Here" (`GEO-03`): unique evaluated prefix mesh plus remaining suffix stack.
public struct ApplyThroughResult: Sendable {
    public let mesh: MeshHandle
    public let remainingModifiers: [ModifierSpec]
    public let appliedModifierIDs: [ModifierID]
    public let diagnostics: [DiagnosticItem]

    public init(
        mesh: MeshHandle,
        remainingModifiers: [ModifierSpec],
        appliedModifierIDs: [ModifierID],
        diagnostics: [DiagnosticItem]
    ) {
        self.mesh = mesh
        self.remainingModifiers = remainingModifiers
        self.appliedModifierIDs = appliedModifierIDs
        self.diagnostics = diagnostics
    }
}

// MARK: - Modifier Stack Evaluator (GEO-03)

/// Evaluates an ordered local-space modifier stack with preflight growth checks and failure containment.
public struct ModifierStackEvaluator: Sendable {
    public static let defaultMaxTriangles: Int = 5_000_000
    public static let maxArrayCopies: Int = 256
    public static let maxSubdivideLevels: Int = 3
    public static let evaluatorVersion: String = PolyEvaluationModule.version

    public init() {}

    // MARK: - Content Key Hashing (ARCH-03)

    /// Computes a deterministic content-addressed key for `(baseMeshHash, enabledModifiers, quality, evaluatorVersion)`.
    /// Independent of modifier UUIDs, modifier names, and disabled modifiers so linked instances share cached meshes.
    public static func contentKey(
        baseMesh: MeshHandle,
        modifiers: [ModifierSpec],
        quality: EvaluationQuality
    ) -> String {
        contentKey(baseMeshHash: baseMesh.contentHashHex, modifiers: modifiers, quality: quality)
    }

    public static func contentKey(
        baseMeshHash: String,
        modifiers: [ModifierSpec],
        quality: EvaluationQuality
    ) -> String {
        let enabledModifiers = modifiers.filter(\.enabled)
        if enabledModifiers.isEmpty {
            return "base:\(baseMeshHash):v\(evaluatorVersion)"
        }

        var hasher = SHA256()

        func feedTag(_ s: String) {
            hasher.update(data: Data(s.utf8))
            hasher.update(data: Data([0]))
        }

        func feedBool(_ b: Bool) {
            hasher.update(data: Data([b ? 1 : 0]))
        }

        func feedInt64(_ v: Int64) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { hasher.update(bufferPointer: $0) }
        }

        func feedDouble(_ d: Double) {
            let normalized = (d == 0.0) ? 0.0 : d
            var bits = normalized.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { hasher.update(bufferPointer: $0) }
        }

        func feedVec3(_ v: SIMD3<Double>) {
            feedDouble(v.x)
            feedDouble(v.y)
            feedDouble(v.z)
        }

        feedTag("macpoly.stack")
        feedTag(evaluatorVersion)
        feedTag(quality.rawValue)
        feedTag(baseMeshHash)
        feedInt64(Int64(enabledModifiers.count))

        for mod in enabledModifiers {
            switch mod.kind {
            case .mirror(let axis, let weldCenter, let weldTolerance, let bisect):
                feedTag("mirror")
                feedTag(axis.rawValue)
                feedBool(weldCenter)
                feedDouble(weldTolerance)
                feedBool(bisect)

            case .array(let count, let offset, let rotationDegrees, let scale):
                feedTag("array")
                feedInt64(Int64(count))
                feedVec3(offset)
                feedVec3(rotationDegrees)
                feedVec3(scale)

            case .bevel(let width, let segments, let filter, let angleDegrees):
                feedTag("bevel")
                feedDouble(width)
                feedInt64(Int64(segments))
                feedTag(filter.rawValue)
                feedDouble(angleDegrees)

            case .solidify(let thickness, let offset, let createRim):
                feedTag("solidify")
                feedDouble(thickness)
                feedDouble(offset)
                feedBool(createRim)

            case .subdivide(let levels, let viewportLevels, let preserveBoundaries):
                feedTag("subdivide")
                let effectiveLevels: Int
                if quality == .viewport, let vp = viewportLevels {
                    effectiveLevels = min(vp, levels)
                } else {
                    effectiveLevels = levels
                }
                feedInt64(Int64(levels))
                feedInt64(Int64(effectiveLevels))
                feedBool(preserveBoundaries)
            }
        }

        let digest = hasher.finalize()
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "stack:\(hex)"
    }

    // MARK: - Stack Evaluation

    /// Evaluates `modifiers` in order against `baseMesh`.
    /// Preflights every enabled stage before allocation. On failure, returns the last valid prefix (or base cage)
    /// with `isValid == false`, `firstFailingModifierID` set, and actionable diagnostics.
    public static func evaluate(
        baseMesh: MeshHandle,
        modifiers: [ModifierSpec],
        quality: EvaluationQuality = .full,
        maxTriangles: Int = defaultMaxTriangles
    ) -> EvaluatedStackResult {
        let key = contentKey(baseMesh: baseMesh, modifiers: modifiers, quality: quality)
        let triLimit = UInt64(max(1, maxTriangles))

        var currentMesh = baseMesh
        var usedViewportReducedLevel = false
        var stageDiagnostics: [ModifierID: DiagnosticItem] = [:]
        var allDiagnostics: [DiagnosticItem] = []
        var firstFailingModifierID: ModifierID?
        var failingEnabledStageIndex: Int?
        var isValid = true
        var enabledStageIdx = 0

        for modifier in modifiers {
            guard modifier.enabled else { continue }

            let stageResult = evaluateSingleStage(
                mesh: currentMesh,
                modifier: modifier,
                quality: quality,
                maxTriangles: triLimit,
                usedViewportReducedLevel: &usedViewportReducedLevel
            )

            switch stageResult {
            case .success(let stageMesh, let stageDiagnosticsOutput):
                currentMesh = stageMesh
                if !stageDiagnosticsOutput.isEmpty {
                    allDiagnostics.append(contentsOf: stageDiagnosticsOutput)
                }
            case .failure(let diag):
                isValid = false
                firstFailingModifierID = modifier.id
                failingEnabledStageIndex = enabledStageIdx
                stageDiagnostics[modifier.id] = diag
                allDiagnostics.append(diag)
                // Stop at the first failing stage; preserve last valid prefix in `currentMesh`.
                break
            }

            if !isValid {
                break
            }
            enabledStageIdx += 1
        }

        let triangleCount = derivedTriangleCount(of: currentMesh)

        return EvaluatedStackResult(
            mesh: currentMesh,
            baseCage: baseMesh,
            isValid: isValid,
            firstFailingModifierID: firstFailingModifierID,
            failingEnabledStageIndex: failingEnabledStageIndex,
            stageDiagnostics: stageDiagnostics,
            allDiagnostics: allDiagnostics,
            usedViewportReducedLevel: usedViewportReducedLevel,
            triangleCount: triangleCount,
            contentKey: key
        )
    }

    // MARK: - Apply Through Here (GEO-03)

    /// Evaluates the modifier prefix up to and including `modifierID`, returning a unique cloned `MeshHandle`
    /// with a fresh `MeshID` alongside the remaining suffix `[ModifierSpec]`.
    public static func applyThrough(
        modifierID: ModifierID,
        in modifiers: [ModifierSpec],
        baseMesh: MeshHandle,
        quality: EvaluationQuality = .full,
        maxTriangles: Int = defaultMaxTriangles
    ) throws -> ApplyThroughResult {
        guard let targetIndex = modifiers.firstIndex(where: { $0.id == modifierID }) else {
            throw PolyCoreError.modifierNotFound(modifierID)
        }

        let prefix = Array(modifiers[...targetIndex])
        let suffix = Array(modifiers[(targetIndex + 1)...])

        let result = evaluate(
            baseMesh: baseMesh,
            modifiers: prefix,
            quality: quality,
            maxTriangles: maxTriangles
        )

        guard result.isValid else {
            let message = result.firstFailingModifierID
                .flatMap { result.stageDiagnostics[$0]?.message }
                ?? result.allDiagnostics.first?.message
                ?? "Cannot apply modifier stack because a stage failed validation."
            throw PolyCoreError.geometryFailure(
                status: .invalidArgument,
                message: message,
                diagnostics: result.allDiagnostics
            )
        }

        // Always produce a unique MeshHandle with a new MeshID so linked siblings remain unaffected.
        let uniqueMesh = result.mesh.clone(withNewID: MeshID())
        return ApplyThroughResult(
            mesh: uniqueMesh,
            remainingModifiers: suffix,
            appliedModifierIDs: prefix.map(\.id),
            diagnostics: result.allDiagnostics
        )
    }

    // MARK: - Triangle Count Helper

    /// Fast derived triangle count (`sum(max(0, cornerCount - 2))`) matching the geometry kernel.
    public static func derivedTriangleCount(of mesh: MeshHandle) -> Int {
        var total = 0
        for face in mesh.faces {
            if face.cornerCount >= 3 {
                total += Int(face.cornerCount - 2)
            }
        }
        return total
    }

    // MARK: - Single Stage Evaluation with Preflight

    private enum StageOutcome {
        case success(mesh: MeshHandle, diagnostics: [DiagnosticItem])
        case failure(DiagnosticItem)
    }

    private static func evaluateSingleStage(
        mesh: MeshHandle,
        modifier: ModifierSpec,
        quality: EvaluationQuality,
        maxTriangles: UInt64,
        usedViewportReducedLevel: inout Bool
    ) -> StageOutcome {
        if mesh.isReadOnlyPreview {
            return .failure(makeDiagnostic(
                modifier: modifier,
                code: "MOD_READ_ONLY_BASE",
                message: "Modifier '\(modifier.name)' cannot run on a read-only preview mesh.",
                suggestedAction: "Repair or replace the base mesh before enabling modifiers."
            ))
        }

        switch modifier.kind {
        case .mirror(let axis, let weldCenter, let weldTolerance, let bisect):
            guard weldTolerance.isFinite && weldTolerance >= 0.0 else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_MIRROR_INVALID_TOLERANCE",
                    message: "Mirror modifier '\(modifier.name)' has invalid weld tolerance (\(weldTolerance)).",
                    suggestedAction: "Set a non-negative finite weld tolerance."
                ))
            }
            let preflight = mesh.preflightMirror(axis: axis, weldCenter: weldCenter, maxTriangles: maxTriangles)
            guard preflight.isAcceptable else {
                return .failure(makePreflightDiagnostic(
                    modifier: modifier,
                    preflight: preflight,
                    maxTriangles: maxTriangles,
                    suggestedAction: "Reduce base mesh detail or disable Mirror '\(modifier.name)' to stay within the \(maxTriangles)-triangle limit."
                ))
            }
            switch mesh.applyMirror(
                axis: axis,
                weldCenter: weldCenter,
                weldTolerance: weldTolerance,
                bisect: bisect,
                maxTriangles: maxTriangles
            ) {
            case .success(let output):
                return .success(mesh: output.mesh, diagnostics: output.diagnostics)
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .array(let count, let offset, let rotationDegrees, let scale):
            guard count >= 1 else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_ARRAY_INVALID_COUNT",
                    message: "Array modifier '\(modifier.name)' count must be at least 1 (got \(count)).",
                    suggestedAction: "Set Array count between 1 and \(maxArrayCopies)."
                ))
            }
            guard count <= maxArrayCopies else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_ARRAY_LIMIT_EXCEEDED",
                    message: "Array modifier '\(modifier.name)' count \(count) exceeds the maximum allowed limit of \(maxArrayCopies) copies.",
                    suggestedAction: "Reduce Array count to \(maxArrayCopies) or fewer.",
                    rawDetails: "count=\(count), limit=\(maxArrayCopies)"
                ))
            }
            guard offset.isFinite && rotationDegrees.isFinite && scale.isFinite else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_ARRAY_NONFINITE",
                    message: "Array modifier '\(modifier.name)' contains non-finite transform parameters.",
                    suggestedAction: "Enter finite offset, rotation, and scale values."
                ))
            }
            let minScale = Transform.minScaleMagnitude
            if abs(scale.x) < minScale || abs(scale.y) < minScale || abs(scale.z) < minScale {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_ARRAY_DEGENERATE_SCALE",
                    message: "Array modifier '\(modifier.name)' scale magnitude must be at least \(minScale) on all axes.",
                    suggestedAction: "Set non-zero scale components on Array '\(modifier.name)'."
                ))
            }
            let preflight = mesh.preflightArray(count: UInt32(count), maxTriangles: maxTriangles)
            guard preflight.isAcceptable else {
                return .failure(makePreflightDiagnostic(
                    modifier: modifier,
                    preflight: preflight,
                    maxTriangles: maxTriangles,
                    suggestedAction: "Reduce Array count on '\(modifier.name)' or simplify upstream geometry."
                ))
            }
            switch mesh.applyArray(
                count: UInt32(count),
                offset: offset,
                rotationDegrees: rotationDegrees,
                scale: scale,
                maxTriangles: maxTriangles
            ) {
            case .success(let output):
                return .success(mesh: output.mesh, diagnostics: output.diagnostics)
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .bevel(let width, let segments, let filter, let angleDegrees):
            guard width.isFinite && width > 0.0 else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_BEVEL_INVALID_WIDTH",
                    message: "Bevel modifier '\(modifier.name)' width must be positive and finite (got \(width)).",
                    suggestedAction: "Set a positive bevel width smaller than the shortest adjacent edge."
                ))
            }
            guard segments >= 1 && segments <= 8 else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_BEVEL_INVALID_SEGMENTS",
                    message: "Bevel modifier '\(modifier.name)' segments must be between 1 and 8 (got \(segments)).",
                    suggestedAction: "Choose a segment count between 1 and 8."
                ))
            }
            guard angleDegrees.isFinite else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_BEVEL_INVALID_ANGLE",
                    message: "Bevel modifier '\(modifier.name)' angle threshold must be finite.",
                    suggestedAction: "Set a finite angle threshold in degrees."
                ))
            }
            let preflight = mesh.preflightBevel(
                segments: UInt32(segments),
                filter: filter,
                angleDegrees: angleDegrees,
                maxTriangles: maxTriangles
            )
            guard preflight.isAcceptable else {
                return .failure(makePreflightDiagnostic(
                    modifier: modifier,
                    preflight: preflight,
                    maxTriangles: maxTriangles,
                    suggestedAction: "Lower bevel segments or raise the angle threshold on '\(modifier.name)'."
                ))
            }
            switch mesh.applyBevel(
                width: width,
                segments: UInt32(segments),
                filter: filter,
                angleDegrees: angleDegrees,
                maxTriangles: maxTriangles
            ) {
            case .success(let output):
                return .success(mesh: output.mesh, diagnostics: output.diagnostics)
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .solidify(let thickness, let offset, let createRim):
            guard thickness.isFinite && abs(thickness) >= 1e-9 else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_SOLIDIFY_INVALID_THICKNESS",
                    message: "Solidify modifier '\(modifier.name)' requires non-zero finite thickness (got \(thickness)).",
                    suggestedAction: "Set thickness magnitude >= 1e-9 m."
                ))
            }
            guard offset.isFinite else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_SOLIDIFY_INVALID_OFFSET",
                    message: "Solidify modifier '\(modifier.name)' offset must be finite.",
                    suggestedAction: "Enter a finite offset value (typically between -1 and 1)."
                ))
            }
            let preflight = mesh.preflightSolidify(createRim: createRim, maxTriangles: maxTriangles)
            guard preflight.isAcceptable else {
                return .failure(makePreflightDiagnostic(
                    modifier: modifier,
                    preflight: preflight,
                    maxTriangles: maxTriangles,
                    suggestedAction: "Simplify upstream geometry or disable Solidify '\(modifier.name)'."
                ))
            }
            switch mesh.applySolidify(
                thickness: thickness,
                offset: offset,
                createRim: createRim,
                maxTriangles: maxTriangles
            ) {
            case .success(let output):
                return .success(mesh: output.mesh, diagnostics: output.diagnostics)
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .subdivide(let levels, let viewportLevels, let preserveBoundaries):
            guard levels >= 0 && levels <= maxSubdivideLevels else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_SUBDIVIDE_INVALID_LEVELS",
                    message: "Subdivide modifier '\(modifier.name)' levels (\(levels)) must be in 0...\(maxSubdivideLevels).",
                    suggestedAction: "Set subdivision levels between 0 and \(maxSubdivideLevels)."
                ))
            }
            if let vp = viewportLevels, (vp < 0 || vp > maxSubdivideLevels) {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_SUBDIVIDE_INVALID_VIEWPORT_LEVELS",
                    message: "Subdivide modifier '\(modifier.name)' viewport levels (\(vp)) must be in 0...\(maxSubdivideLevels).",
                    suggestedAction: "Set viewport subdivision levels between 0 and \(maxSubdivideLevels)."
                ))
            }

            let effectiveLevels: Int
            if quality == .viewport, let vp = viewportLevels, vp < levels {
                effectiveLevels = vp
                usedViewportReducedLevel = true
            } else {
                effectiveLevels = levels
            }

            let preflight = mesh.preflightSubdivide(levels: UInt32(effectiveLevels), maxTriangles: maxTriangles)
            guard preflight.isAcceptable else {
                return .failure(makePreflightDiagnostic(
                    modifier: modifier,
                    preflight: preflight,
                    maxTriangles: maxTriangles,
                    suggestedAction: "Lower subdivision levels on '\(modifier.name)' to stay within the \(maxTriangles)-triangle limit."
                ))
            }
            if effectiveLevels == 0 {
                return .success(mesh: mesh, diagnostics: [])
            }
            switch mesh.applySubdivide(
                levels: UInt32(effectiveLevels),
                preserveBoundaries: preserveBoundaries,
                maxTriangles: maxTriangles
            ) {
            case .success(let output):
                return .success(mesh: output.mesh, diagnostics: output.diagnostics)
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }
        }
    }

    private static func makeDiagnostic(
        modifier: ModifierSpec,
        code: String,
        message: String,
        suggestedAction: String,
        rawDetails: String? = nil
    ) -> DiagnosticItem {
        DiagnosticItem(
            code: code,
            severity: .error,
            message: message,
            targetEntity: modifier.id.uuidString,
            suggestedAction: suggestedAction,
            rawDetails: rawDetails
        )
    }

    private static func makePreflightDiagnostic(
        modifier: ModifierSpec,
        preflight: MeshPreflightResult,
        maxTriangles: UInt64,
        suggestedAction: String
    ) -> DiagnosticItem {
        let baseMessage = preflight.message.isEmpty ? preflight.status.description : preflight.message
        return DiagnosticItem(
            code: "MOD_PREFLIGHT_\(preflight.status.rawValue)",
            severity: .error,
            message: "Modifier '\(modifier.name)' rejected before allocation: \(baseMessage) (estimated \(preflight.estimatedTriangles) triangles, limit \(maxTriangles)).",
            targetEntity: modifier.id.uuidString,
            suggestedAction: suggestedAction,
            rawDetails: "status=\(preflight.status.description), estTriangles=\(preflight.estimatedTriangles), estVerts=\(preflight.estimatedVertices), estBytes=\(preflight.estimatedBytes), limit=\(maxTriangles)"
        )
    }

    private static func makeErrorDiagnostic(
        modifier: ModifierSpec,
        error: PolyCoreError
    ) -> DiagnosticItem {
        let message: String
        let rawDetails: String?
        let code: String
        switch error {
        case .geometryFailure(let status, let msg, let diags):
            code = "MOD_STAGE_\(status.rawValue)"
            message = "Modifier '\(modifier.name)' failed: \(msg)"
            rawDetails = diags.first?.rawDetails ?? "status=\(status.description)"
        default:
            code = "MOD_STAGE_ERROR"
            message = "Modifier '\(modifier.name)' failed: \(error.localizedDescription)"
            rawDetails = nil
        }
        return DiagnosticItem(
            code: code,
            severity: .error,
            message: message,
            targetEntity: modifier.id.uuidString,
            suggestedAction: "Adjust parameters on '\(modifier.name)' or disable it to let downstream modifiers evaluate.",
            rawDetails: rawDetails
        )
    }
}
