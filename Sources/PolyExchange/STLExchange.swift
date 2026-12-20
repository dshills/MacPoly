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

    public init(
        unitScale: Double = 1000.0,
        ascii: Bool = false,
        evaluator: SceneEvaluator? = nil
    ) {
        self.unitScale = max(1e-6, unitScale)
        self.ascii = ascii
        self.evaluator = evaluator
    }
}

public struct STLExportResult: Sendable {
    public let url: URL
    public let triangleCount: Int
    public let byteCount: Int
    public let isASCII: Bool
    public let unitScale: Double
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

    public static func exportSTL(
        snapshot: DocumentSnapshot,
        to url: URL,
        options: STLExportOptions = STLExportOptions()
    ) throws -> STLExportResult {
        let eval = options.evaluator ?? SceneEvaluator()
        let packet = eval.evaluate(snapshot: snapshot, clipID: snapshot.renderSettings.activeClipID, frame: 0, quality: .full)

        if packet.hasBlockingErrors {
            throw ExchangeError.blocked(ExchangeConversionReport(errors: packet.diagnostics.filter { $0.severity == .error }))
        }
        if packet.instanceBatches.contains(where: { $0.prototype.renderVisible && !$0.placements.isEmpty }) {
            throw ExchangeError.unsupportedFeature(placementWarning)
        }
        let scale = options.unitScale
        var triangles: [(n: SIMD3<Float>, v0: SIMD3<Float>, v1: SIMD3<Float>, v2: SIMD3<Float>)] = []

        for inst in packet.instances {
            guard inst.renderVisible,
                  let obj = snapshot.objects[inst.objectID],
                  !obj.name.hasPrefix(StudioStageBuilder.objectNamePrefix),
                  let rMesh = packet.meshes[inst.contentKey] else { continue }

            let dm = rMesh.displayMesh
            let verts = dm.vertices
            let indices = dm.indices
            let wm = inst.worldMatrix
            let triCount = indices.count / 3
            triangles.reserveCapacity(triangles.count + triCount)

            for t in 0..<triCount {
                let i0 = Int(indices[t * 3])
                let i1 = Int(indices[t * 3 + 1])
                let i2 = Int(indices[t * 3 + 2])
                guard i0 < verts.count, i1 < verts.count, i2 < verts.count else { continue }
                let p0 = transformPoint(wm, verts[i0].position) * scale
                let p1 = transformPoint(wm, verts[i1].position) * scale
                let p2 = transformPoint(wm, verts[i2].position) * scale
                let cr = simd_cross(p1 - p0, p2 - p0)
                let len = simd_length(cr)
                let n = len > 1e-12 ? (cr / len) : SIMD3<Double>(0, 1, 0)
                let nf = SIMD3<Float>(Float(n.x), Float(n.y), Float(n.z))
                let v0f = SIMD3<Float>(Float(p0.x), Float(p0.y), Float(p0.z))
                let v1f = SIMD3<Float>(Float(p1.x), Float(p1.y), Float(p1.z))
                let v2f = SIMD3<Float>(Float(p2.x), Float(p2.y), Float(p2.z))
                triangles.append((nf, v0f, v1f, v2f))
            }
        }

        let data: Data
        if options.ascii {
            var lines: [String] = ["solid \(snapshot.name)"]
            lines.reserveCapacity(triangles.count * 7 + 2)
            for tri in triangles {
                lines.append(String(format: "  facet normal %.6g %.6g %.6g", tri.n.x, tri.n.y, tri.n.z))
                lines.append("    outer loop")
                lines.append(String(format: "      vertex %.6g %.6g %.6g", tri.v0.x, tri.v0.y, tri.v0.z))
                lines.append(String(format: "      vertex %.6g %.6g %.6g", tri.v1.x, tri.v1.y, tri.v1.z))
                lines.append(String(format: "      vertex %.6g %.6g %.6g", tri.v2.x, tri.v2.y, tri.v2.z))
                lines.append("    endloop")
                lines.append("  endfacet")
            }
            lines.append("endsolid \(snapshot.name)")
            data = Data((lines.joined(separator: "\n") + "\n").utf8)
        } else {
            // Standard Binary STL: 80-byte header + UInt32 count + N * 50 bytes
            var out = Data(capacity: 84 + triangles.count * 50)
            var header = Data("MacPoly Binary STL (scale=\(scale))".utf8)
            if header.count > 80 { header = header.prefix(80) }
            if header.count < 80 { header.append(Data(repeating: 0, count: 80 - header.count)) }
            out.append(header)

            var countLE = UInt32(triangles.count).littleEndian
            withUnsafeBytes(of: &countLE) { out.append(contentsOf: $0) }

            @inline(__always)
            func appendVec3(_ v: SIMD3<Float>) {
                var fx = v.x.bitPattern.littleEndian
                var fy = v.y.bitPattern.littleEndian
                var fz = v.z.bitPattern.littleEndian
                withUnsafeBytes(of: &fx) { out.append(contentsOf: $0) }
                withUnsafeBytes(of: &fy) { out.append(contentsOf: $0) }
                withUnsafeBytes(of: &fz) { out.append(contentsOf: $0) }
            }

            var attrLE: UInt16 = 0
            for tri in triangles {
                appendVec3(tri.n)
                appendVec3(tri.v0)
                appendVec3(tri.v1)
                appendVec3(tri.v2)
                withUnsafeBytes(of: &attrLE) { out.append(contentsOf: $0) }
            }
            data = out
        }

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return STLExportResult(
            url: url,
            triangleCount: triangles.count,
            byteCount: data.count,
            isASCII: options.ascii,
            unitScale: scale
        )
    }

    // MARK: - Import (Auto-Detect Binary vs ASCII STL + Spatial Vertex Welding)

    public static func importSTL(
        from url: URL,
        unitScale: Double = 0.001,
        weldTolerance: Double = 1e-5
    ) throws -> STLImportResult {
        let data = try Data(contentsOf: url)
        guard data.count >= 15 else {
            throw ExchangeError.invalidInput("STL file '\(url.lastPathComponent)' is too small or empty.")
        }

        // Detect binary vs ASCII STL reliably:
        // Binary STL has exact size 84 + 50 * triCount (even if header starts with "solid"!).
        var isBinary = false
        if data.count >= 84 {
            let triCountLE = data.withUnsafeBytes { raw -> UInt32 in
                raw.loadUnaligned(fromByteOffset: 80, as: UInt32.self)
            }
            let triCount = Int(UInt32(littleEndian: triCountLE))
            if triCount > 0 && 84 + triCount * 50 == data.count {
                isBinary = true
            }
        }

        var rawTris: [(SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)] = []
        let stem = url.deletingPathExtension().lastPathComponent
        var solidName = stem.isEmpty ? "ImportedSTL" : stem

        if isBinary {
            let triCount = Int(UInt32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 80, as: UInt32.self) }))
            rawTris.reserveCapacity(triCount)
            data.withUnsafeBytes { raw in
                for t in 0..<triCount {
                    let base = 84 + t * 50 + 12 // skip 12-byte normal
                    func readVec(_ off: Int) -> SIMD3<Double> {
                        let bx = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: off, as: UInt32.self))
                        let by = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: off + 4, as: UInt32.self))
                        let bz = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: off + 8, as: UInt32.self))
                        return SIMD3<Double>(
                            Double(Float(bitPattern: bx)) * unitScale,
                            Double(Float(bitPattern: by)) * unitScale,
                            Double(Float(bitPattern: bz)) * unitScale
                        )
                    }
                    rawTris.append((readVec(base), readVec(base + 12), readVec(base + 24)))
                }
            }
        } else {
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
                throw ExchangeError.invalidInput("STL file is neither valid Binary STL nor readable ASCII STL.")
            }
            var currentLoop: [SIMD3<Double>] = []
            for rawLine in text.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.lowercased().hasPrefix("solid ") {
                    let rest = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty { solidName = rest }
                } else if line.lowercased().hasPrefix("vertex ") {
                    let parts = line.split(whereSeparator: \.isWhitespace)
                    if parts.count >= 4,
                       let x = Double(parts[1]),
                       let y = Double(parts[2]),
                       let z = Double(parts[3]) {
                        currentLoop.append(SIMD3<Double>(x * unitScale, y * unitScale, z * unitScale))
                        if currentLoop.count == 3 {
                            rawTris.append((currentLoop[0], currentLoop[1], currentLoop[2]))
                            currentLoop.removeAll(keepingCapacity: true)
                        }
                    }
                }
            }
        }

        guard !rawTris.isEmpty else {
            throw ExchangeError.invalidInput("STL file '\(url.lastPathComponent)' contained zero triangles.")
        }

        // Spatial quantization vertex welding so STL triangle soup becomes a clean shared-edge manifold mesh!
        struct QKey: Hashable { let x: Int64; let y: Int64; let z: Int64 }
        let invTol = 1.0 / max(1e-7, weldTolerance)
        var vertMap: [QKey: UInt32] = [:]
        vertMap.reserveCapacity(rawTris.count)
        var positions: [SIMD3<Double>] = []
        positions.reserveCapacity(rawTris.count)

        func intern(_ p: SIMD3<Double>) -> UInt32 {
            let key = QKey(
                x: Int64((p.x * invTol).rounded()),
                y: Int64((p.y * invTol).rounded()),
                z: Int64((p.z * invTol).rounded())
            )
            if let existing = vertMap[key] { return existing }
            let idx = UInt32(positions.count)
            positions.append(p)
            vertMap[key] = idx
            return idx
        }

        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        faceCounts.reserveCapacity(rawTris.count)
        faceIndices.reserveCapacity(rawTris.count * 3)

        for (p0, p1, p2) in rawTris {
            let i0 = intern(p0), i1 = intern(p1), i2 = intern(p2)
            if i0 == i1 || i1 == i2 || i2 == i0 { continue }
            faceCounts.append(3)
            faceIndices.append(contentsOf: [i0, i1, i2])
        }

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            allowReadOnlyFallback: true
        ).get()
        let report = try? built.mesh.inspect().get()
        return STLImportResult(
            mesh: built.mesh,
            objectName: solidName,
            triangleCount: faceCounts.count,
            weldedVertexCount: positions.count,
            isWatertight: report?.isWatertight ?? false
        )
    }

    // MARK: - One-Click 3D Print Prep Validator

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
        warnings.append(contentsOf: packet.diagnostics.filter { $0.severity == .error }.map(\.message))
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
            let scale = obj.transform.scale
            let volScale = abs(scale.x * scale.y * scale.z)
            let volM3 = abs(insp?.signedVolume ?? 0.0) * volScale
            let volCC = volM3 * 1_000_000.0 // 1 m³ = 1,000,000 cm³
            let areaCM2 = (insp?.surfaceArea ?? 0.0) * pow(volScale, 2.0 / 3.0) * 10_000.0

            let wm = inst.worldMatrix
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
                warnings.append("'\(obj.name)' (\(Int(dimsMM.x))×\(Int(dimsMM.y))×\(Int(dimsMM.z)) mm) exceeds build plate (\(Int(buildVolumeMM.x))×\(Int(buildVolumeMM.y))×\(Int(buildVolumeMM.z)) mm).")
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

    private static func transformPoint(_ m: simd_double4x4, _ p: PGVec3f) -> SIMD3<Double> {
        let v = m * SIMD4<Double>(Double(p.x), Double(p.y), Double(p.z), 1.0)
        return SIMD3<Double>(v.x, v.y, v.z)
    }
}
