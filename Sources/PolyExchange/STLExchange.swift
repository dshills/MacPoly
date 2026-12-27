import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry

// MARK: - V2.8 Native Binary & ASCII STL 3D-Printing Exchange + Print-Prep Validator

public struct STLExportOptions: Sendable {
    /// Output coordinate scale multiplier (1000.0 = meters to millimeters, standard for 3D slicers).
    public var unitScale: Double
    /// Emit human-readable ASCII STL instead of compact 50-byte-per-triangle Binary STL.
    public var ascii: Bool
    /// Optional scene evaluator for evaluating non-destructive modifier stacks before export.
    public var evaluator: SceneEvaluator?
    public var approvedLosses: Set<ExchangeLossCode>
    public var overwrite: Bool

    public init(
        unitScale: Double = 1000.0,
        ascii: Bool = false,
        evaluator: SceneEvaluator? = nil,
        approvedLosses: Set<ExchangeLossCode> = [],
        overwrite: Bool = false
    ) {
        self.unitScale = unitScale
        self.ascii = ascii
        self.evaluator = evaluator
        self.approvedLosses = approvedLosses
        self.overwrite = overwrite
    }
}

public struct STLExportResult: Sendable {
    public let url: URL
    public let triangleCount: Int
    public let byteCount: Int
    public let isASCII: Bool
    public let unitScale: Double
    public let report: ExchangeConversionReport
}

public struct STLImportResult: Sendable {
    public let mesh: MeshHandle
    public let objectName: String
    public let triangleCount: Int
    public let weldedVertexCount: Int
    public let isWatertight: Bool
}

public struct PrintPrepObjectStatus: Sendable {
    public let objectID: ObjectID
    public let objectName: String
    public let triangleCount: Int
    public let isWatertight: Bool
    public let nonManifoldEdgeCount: Int
    public let openBoundaryEdgeCount: Int
    public let dimensionsMM: SIMD3<Double>
    public let volumeCubicCM: Double
    public let surfaceAreaSquareCM: Double
    public let fitsBuildVolume: Bool
}

public struct PrintPrepReport: Sendable {
    public let isPrintReady: Bool
    public let buildVolumeMM: SIMD3<Double>
    public let totalTriangles: Int
    public let totalVolumeCubicCM: Double
    public let estimatedPLAMassGrams: Double
    public let combinedDimensionsMM: SIMD3<Double>
    public let fitsBuildVolume: Bool
    public let objects: [PrintPrepObjectStatus]
    public let warnings: [String]
}

public enum STLExchange {

    private static let placementWarning = "STL needs physical geometry. Use Realize Instances on all visible placements before printing."

    // MARK: - Export (Binary & ASCII STL)

    public static func preflight(snapshot: DocumentSnapshot, options: STLExportOptions = .init()) -> ExchangeConversionReport {
        AdditionalExchange.plan(.stl, snapshot, nil, 0, printing: options).report
    }

    public static func exportSTL(
        snapshot: DocumentSnapshot,
        to url: URL,
        options: STLExportOptions = STLExportOptions()
    ) throws -> STLExportResult {
        let plan = AdditionalExchange.plan(.stl, snapshot, nil, 0, printing: options)
        if plan.report.isBlocked { throw ExchangeError.blocked(plan.report) }
        let missing = plan.report.requiredLossCodes.subtracting(options.approvedLosses)
        if !missing.isEmpty { throw ExchangeError.unapprovedLosses(missing, plan.report) }
        let data = try plan.mesh.stl(unitScale: options.unitScale, asciiName: options.ascii ? snapshot.name : nil)
        try ProfileMesh.check(data.count <= ProfileMesh.bytes)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ExchangeFiles(url).publish(data, overwrite: options.overwrite)
        return .init(url: url, triangleCount: plan.mesh.counts.count, byteCount: data.count,
                     isASCII: options.ascii, unitScale: options.unitScale, report: plan.report)
    }

    // MARK: - Import (Auto-Detect Binary vs ASCII STL + Spatial Vertex Welding)

    public static func importSTL(
        from url: URL,
        unitScale: Double = 0.001,
        weldTolerance: Double = 1e-5
    ) throws -> STLImportResult {
        try ProfileMesh.check(unitScale.isFinite && unitScale > 0 && weldTolerance.isFinite && weldTolerance >= 0,
                              "STL requires a positive scale and non-negative weld tolerance.")
        let data = try ExchangeFiles.read(url, limit: ProfileMesh.bytes)
        let geometry = try ProfileMesh.readSTL(data, unitScale: unitScale)
        try geometry.validate()
        let tolerance = max(weldTolerance, 1e-7)
        var lookup = [SIMD3<Int64>: UInt32]()
        var points = [SIMD3<Double>](), remap = [UInt32](), indices = [UInt32]()
        for point in geometry.points {
            let rounded = (point / tolerance).rounded(.toNearestOrAwayFromZero)
            guard let x = Int64(exactly: rounded.x), let y = Int64(exactly: rounded.y), let z = Int64(exactly: rounded.z) else {
                throw ExchangeError.invalidInput("STL coordinate exceeds the welding grid.")
            }
            let key = SIMD3(x,y,z)
            if let id = lookup[key] { remap.append(id) }
            else {
                let id = UInt32(points.count)
                remap.append(id)
                lookup[key] = id
                points.append(point)
            }
        }
        for i in stride(from: 0, to: geometry.indices.count, by: 3) {
            let a = remap[Int(geometry.indices[i])]
            let b = remap[Int(geometry.indices[i+1])]
            let c = remap[Int(geometry.indices[i+2])]
            if a != b && b != c && c != a { indices.append(contentsOf:[a,b,c]) }
        }
        try ProfileMesh.check(!indices.isEmpty, "Every STL triangle collapsed at this weld tolerance.")
        let built = try MeshHandle.buildFromRaw(id: MeshID(), positions: points,
            faceCornerCounts: Array(repeating: 3, count: indices.count/3), faceVertexIndices: indices,
            allowReadOnlyFallback: true).get()
        let report = try? built.mesh.inspect().get()
        var name = url.deletingPathExtension().lastPathComponent
        // Only treat "solid <name>" as an ASCII STL label when the file is not a binary STL.
        let isBinarySTL = data.count >= 84 && {
            let triCount = data.withUnsafeBytes {
                Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 80, as: UInt32.self)))
            }
            return 84 + triCount * 50 == data.count
        }()
        if !isBinarySTL, data.starts(with: "solid ".utf8), let line = String(data: data.prefix(1024).prefix(while: { $0 >= 32 }), encoding:.utf8) {
            let label = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            if !label.isEmpty { name = label }
        }
        return STLImportResult(mesh: built.mesh, objectName: name, triangleCount: indices.count/3,
                               weldedVertexCount: points.count, isWatertight: report?.isWatertight ?? false)
    }

    // MARK: - One-Click 3D Print Prep Validator

    private static func sizeText(_ mm: SIMD3<Double>) -> String {
        [mm.x, mm.y, mm.z].map { String(format: "%.0f", $0.rounded(.towardZero)) }.joined(separator: "×")
    }

    public static func analyze3DPrintReadiness(
        snapshot: DocumentSnapshot,
        buildVolumeMM: SIMD3<Double> = SIMD3<Double>(256, 256, 256),
        infillFraction: Double = 0.20,
        materialDensityGPerCC: Double = 1.24 // Standard PLA
    ) -> PrintPrepReport {
        let eval = SceneEvaluator()
        let packet = eval.evaluate(snapshot: snapshot, clipID: snapshot.renderSettings.activeClipID, frame: 0, quality: .full)

        var objStatuses: [PrintPrepObjectStatus] = []
        var warnings: [String] = []
        var totalTris = 0
        var totalVolCC = 0.0
        var cMin = SIMD3<Double>(repeating: Double.greatestFiniteMagnitude)
        var cMax = SIMD3<Double>(repeating: -Double.greatestFiniteMagnitude)
        var allWatertight = !packet.hasBlockingErrors
        warnings.append(contentsOf: (packet.diagnostics.filter { $0.severity == .error } + packet.missingTargetWarnings).map(\.message))
        if packet.instanceBatches.contains(where: { $0.prototype.renderVisible && !$0.placements.isEmpty }) {
            allWatertight = false
            warnings.append(placementWarning)
        }

        for inst in packet.instances {
            guard inst.renderVisible,
                  let obj = snapshot.objects[inst.objectID],
                  !obj.name.hasPrefix(StudioStageBuilder.objectNamePrefix),
                  let rMesh = packet.meshes[inst.contentKey] else { continue }

            let mesh = rMesh.meshHandle
            let insp = try? mesh.inspect().get()
            let wm = inst.worldMatrix
            let det = simd_determinant(wm.upperLeft3x3)
            let volScale = det.isFinite ? abs(det) : abs(obj.transform.scale.x * obj.transform.scale.y * obj.transform.scale.z)
            let volM3 = abs(insp?.signedVolume ?? 0.0) * volScale
            let volCC = volM3 * 1_000_000.0 // 1 m³ = 1,000,000 cm³
            let areaCM2 = (insp?.surfaceArea ?? 0.0) * pow(volScale, 2.0 / 3.0) * 10_000.0
            var bMin = SIMD3<Double>(repeating: Double.greatestFiniteMagnitude)
            var bMax = SIMD3<Double>(repeating: -Double.greatestFiniteMagnitude)
            if mesh.bounds.isValid {
                let lo = mesh.bounds.min, hi = mesh.bounds.max
                for cx in [lo.x, hi.x] {
                    for cy in [lo.y, hi.y] {
                        for cz in [lo.z, hi.z] {
                            let wp4 = wm * SIMD4<Double>(cx, cy, cz, 1.0)
                            let wp = SIMD3<Double>(wp4.x, wp4.y, wp4.z)
                            bMin = simd_min(bMin, wp)
                            bMax = simd_max(bMax, wp)
                        }
                    }
                }
                cMin = simd_min(cMin, bMin)
                cMax = simd_max(cMax, bMax)
            } else {
                bMin = .zero; bMax = .zero
            }

            let dimsMM = (bMax - bMin) * 1000.0
            let fits = dimsMM.x <= buildVolumeMM.x + 1e-3 && dimsMM.y <= buildVolumeMM.y + 1e-3 && dimsMM.z <= buildVolumeMM.z + 1e-3
            let watertight = insp?.isWatertight ?? false
            let nonManifold = insp?.nonManifoldEdges.count ?? 0
            let openBoundary = insp?.boundaryEdges.count ?? 0

            if !watertight {
                allWatertight = false
                warnings.append("'\(obj.name)' is not watertight (\(openBoundary) open boundary edges, \(nonManifold) non-manifold edges). Run mesh_auto_repair before slicing.")
            }
            if !fits {
                warnings.append("'\(obj.name)' (\(sizeText(dimsMM)) mm) exceeds build plate (\(sizeText(buildVolumeMM)) mm).")
            }

            totalTris += rMesh.triangleCount
            totalVolCC += volCC
            objStatuses.append(PrintPrepObjectStatus(
                objectID: obj.id,
                objectName: obj.name,
                triangleCount: rMesh.triangleCount,
                isWatertight: watertight,
                nonManifoldEdgeCount: nonManifold,
                openBoundaryEdgeCount: openBoundary,
                dimensionsMM: dimsMM,
                volumeCubicCM: volCC,
                surfaceAreaSquareCM: areaCM2,
                fitsBuildVolume: fits
            ))
        }

        let combinedMM = (cMin.x <= cMax.x) ? ((cMax - cMin) * 1000.0) : .zero
        let combinedFits = combinedMM.x <= buildVolumeMM.x + 1e-3 && combinedMM.y <= buildVolumeMM.y + 1e-3 && combinedMM.z <= buildVolumeMM.z + 1e-3
        // Shell (approx 20% solid wall contribution) + interior infill
        let effectiveFill = min(1.0, max(0.15, 0.18 + infillFraction * 0.82))
        let estGrams = totalVolCC * effectiveFill * materialDensityGPerCC

        return PrintPrepReport(
            isPrintReady: !objStatuses.isEmpty && allWatertight && combinedFits,
            buildVolumeMM: buildVolumeMM,
            totalTriangles: totalTris,
            totalVolumeCubicCM: totalVolCC,
            estimatedPLAMassGrams: estGrams,
            combinedDimensionsMM: combinedMM,
            fitsBuildVolume: combinedFits,
            objects: objStatuses,
            warnings: warnings
        )
    }
}
