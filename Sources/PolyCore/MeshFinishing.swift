import PolyGeometry

public extension MeshHandle {
    func weightedNormals(_ settings: WeightedNormalSettings) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        let mode: PGNormalWeightMode = switch settings.mode {
        case .faceArea: PG_NORMAL_FACE_AREA
        case .cornerAngle: PG_NORMAL_CORNER_ANGLE
        case .faceAreaAndAngle: PG_NORMAL_FACE_AREA_AND_ANGLE
        }
        return finishingModifier("Weighted Normal") { mesh, diagnostics in
            pg_modifier_weighted_normal(rawRef, mode, settings.weight, settings.threshold, settings.keepSharp, &mesh, &diagnostics)
        }
    }

    func weld(_ settings: WeldSettings) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        finishingModifier("Weld") { mesh, diagnostics in
            pg_modifier_weld(rawRef, settings.distance, settings.connectedOnly, &mesh, &diagnostics)
        }
    }

    private func finishingModifier(
        _ name: String, evaluate: (inout PGMeshRef?, inout PGDiagnosticList) -> PGStatus
    ) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var output: PGMeshRef?
        var list = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&list) }
        let status = evaluate(&output, &list)
        let diagnostics = extractDiagnostics(list)
        guard status == PG_OK, let mesh = output else {
            return .failure(makeGeometryError(status, diagnostics: diagnostics, fallback: "\(name) failed"))
        }
        return .success((MeshHandle(takingOwnership: mesh), diagnostics))
    }
}
