import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import simd
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyGeometry
import PolyStorage

// MARK: - Programmatic 4-Quadrant Blade Texture Generator (ACCEPTANCE.md §1)

public enum FourQuadrantTextureGenerator {
    public struct GeneratedTexture: Sendable {
        public let pngData: Data
        public let width: Int
        public let height: Int
    }

    /// Generates a crisp color-tagged sRGB PNG with 4 distinct colored quadrants,
    /// directional arrow (pointing toward blade tip), and contrasting front/back details.
    public static func generatePNG(size: Int = 512) throws -> GeneratedTexture {
        let clamped = max(64, size)
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw WindmillBuilderError.textureGenerationFailed("Unable to create sRGB CGColorSpace.")
        }

        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )
        guard let ctx = CGContext(
            data: nil,
            width: clamped,
            height: clamped,
            bitsPerComponent: 8,
            bytesPerRow: clamped * 4,
            space: srgb,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            throw WindmillBuilderError.textureGenerationFailed("Unable to allocate CGContext.")
        }

        let w = CGFloat(clamped)
        let h = CGFloat(clamped)
        let halfW = w * 0.5
        let halfH = h * 0.5

        // Flip to top-left origin so drawing matches MacPoly native top-left UV space (0, 0).
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)

        // Four visually distinct quadrants:
        // Top-Left: Crimson Red | Top-Right: Royal Blue
        // Bottom-Left: Golden Amber | Bottom-Right: Emerald Teal
        ctx.setFillColor(red: 0.84, green: 0.19, blue: 0.17, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: halfW, height: halfH))

        ctx.setFillColor(red: 0.14, green: 0.42, blue: 0.84, alpha: 1.0)
        ctx.fill(CGRect(x: halfW, y: 0, width: halfW, height: halfH))

        ctx.setFillColor(red: 0.92, green: 0.70, blue: 0.14, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: halfH, width: halfW, height: halfH))

        ctx.setFillColor(red: 0.13, green: 0.66, blue: 0.42, alpha: 1.0)
        ctx.fill(CGRect(x: halfW, y: halfH, width: halfW, height: halfH))

        // Crisp center cross & outer border lines
        ctx.setStrokeColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
        ctx.setLineWidth(max(2.0, w * 0.012))
        ctx.stroke(CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: w * 0.006, dy: h * 0.006))
        ctx.move(to: CGPoint(x: halfW, y: 0))
        ctx.addLine(to: CGPoint(x: halfW, y: h))
        ctx.move(to: CGPoint(x: 0, y: halfH))
        ctx.addLine(to: CGPoint(x: w, y: halfH))
        ctx.strokePath()

        // Front detail (left half): bold upward directional arrow + white chevron stripes
        ctx.setFillColor(red: 0.98, green: 0.98, blue: 0.98, alpha: 1.0)
        let arrowX = halfW * 0.5
        let arrowPath = CGMutablePath()
        arrowPath.move(to: CGPoint(x: arrowX, y: h * 0.12))
        arrowPath.addLine(to: CGPoint(x: arrowX + w * 0.13, y: h * 0.34))
        arrowPath.addLine(to: CGPoint(x: arrowX + w * 0.05, y: h * 0.34))
        arrowPath.addLine(to: CGPoint(x: arrowX + w * 0.05, y: h * 0.82))
        arrowPath.addLine(to: CGPoint(x: arrowX - w * 0.05, y: h * 0.82))
        arrowPath.addLine(to: CGPoint(x: arrowX - w * 0.05, y: h * 0.34))
        arrowPath.addLine(to: CGPoint(x: arrowX - w * 0.13, y: h * 0.34))
        arrowPath.closeSubpath()
        ctx.addPath(arrowPath)
        ctx.fillPath()

        ctx.setStrokeColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
        ctx.setLineWidth(max(1.5, w * 0.008))
        ctx.addPath(arrowPath)
        ctx.strokePath()

        // Back detail (right half): contrasting dark diagonal stripes + target ring + downward pointer
        ctx.setStrokeColor(red: 0.10, green: 0.10, blue: 0.14, alpha: 0.75)
        ctx.setLineWidth(max(2.0, w * 0.014))
        for step in 1...4 {
            let dy = h * (0.12 + CGFloat(step) * 0.16)
            ctx.move(to: CGPoint(x: halfW + w * 0.06, y: dy))
            ctx.addLine(to: CGPoint(x: w - w * 0.06, y: dy - h * 0.08))
        }
        ctx.strokePath()

        let ringCenter = CGPoint(x: halfW + halfW * 0.5, y: halfH * 0.5)
        let ringRadius = w * 0.11
        ctx.setFillColor(red: 0.98, green: 0.96, blue: 0.85, alpha: 1.0)
        ctx.fillEllipse(in: CGRect(
            x: ringCenter.x - ringRadius,
            y: ringCenter.y - ringRadius,
            width: ringRadius * 2.0,
            height: ringRadius * 2.0
        ))
        ctx.setStrokeColor(red: 0.10, green: 0.10, blue: 0.14, alpha: 1.0)
        ctx.setLineWidth(max(2.0, w * 0.01))
        ctx.strokeEllipse(in: CGRect(
            x: ringCenter.x - ringRadius,
            y: ringCenter.y - ringRadius,
            width: ringRadius * 2.0,
            height: ringRadius * 2.0
        ))

        // Large centered directional arrow spanning all 4 quadrants so any UV chart clearly shows orientation
        let centerArrow = CGMutablePath()
        centerArrow.move(to: CGPoint(x: halfW, y: h * 0.08))
        centerArrow.addLine(to: CGPoint(x: halfW + w * 0.07, y: h * 0.22))
        centerArrow.addLine(to: CGPoint(x: halfW - w * 0.07, y: h * 0.22))
        centerArrow.closeSubpath()
        ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.95)
        ctx.addPath(centerArrow)
        ctx.fillPath()

        guard let cgImage = ctx.makeImage() else {
            throw WindmillBuilderError.textureGenerationFailed("CGContext.makeImage returned nil.")
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw WindmillBuilderError.textureGenerationFailed("Unable to create PNG CGImageDestination.")
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw WindmillBuilderError.textureGenerationFailed("CGImageDestinationFinalize failed.")
        }

        return GeneratedTexture(pngData: mutableData as Data, width: clamped, height: clamped)
    }
}

// MARK: - Builder Errors & Result Types

public enum WindmillBuilderError: Error, Sendable, LocalizedError {
    case commandFailed(label: String, detail: String)
    case verificationFailed(String)
    case textureGenerationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .commandFailed(let label, let detail):
            return "Authoring command '\(label)' failed: \(detail)"
        case .verificationFailed(let detail):
            return "Windmill verification failed: \(detail)"
        case .textureGenerationFailed(let detail):
            return "Texture generation failed: \(detail)"
        }
    }
}

public struct WindmillBuildResult: Sendable {
    public let history: TransactionHistory
    public var snapshot: DocumentSnapshot { history.committedSnapshot }
    public let towerID: ObjectID
    public let roofID: ObjectID
    public let stoneBaseID: ObjectID
    public let rotorID: ObjectID
    public let hubID: ObjectID
    public let bladeIDs: [ObjectID]
    public let bladeMeshID: MeshID
    public let tipID: ObjectID
    public let tipMarkerID: ObjectID
    public let cameraID: ObjectID
    public let keyLightID: ObjectID
    public let fillLightID: ObjectID
    public let turnClipID: ClipID
    public let bladeImageID: ImageID
    public let bladeMaterialID: MaterialID
    public let bladeTexturePNG: Data
    public let commandLog: [String]
}

public struct StarterPropBuildResult: Sendable {
    public let history: TransactionHistory
    public var snapshot: DocumentSnapshot { history.committedSnapshot }
    public let crateID: ObjectID
    public let cameraID: ObjectID
    public let keyLightID: ObjectID
    public let commandLog: [String]
}

// MARK: - Deterministic Reference Windmill Authoring Replay (ACCEPTANCE.md §1)

public enum WindmillBuilder {

    /// Builds `Windmill.macpoly` step-by-step exclusively through normal `TransactionHistory` +
    /// `DocumentReducer` + `MeshHandle` + `SculptSessionHandle` editor commands, matching `ACCEPTANCE.md` §1.
    public static func buildAndVerify(textureSize: Int = 512) throws -> WindmillBuildResult {
        let initial = DocumentSnapshot.makeEmpty(name: "Windmill")
        let history = TransactionHistory(initialSnapshot: initial)
        var commandLog: [String] = []

        @discardableResult
        func commit(_ command: DocumentCommand) throws -> TransactionOutcome {
            switch history.commit(command: command) {
            case .committed(_, _, let outcome):
                commandLog.append(outcome.label)
                return outcome
            case .requiresConfirmation(let warning):
                throw WindmillBuilderError.commandFailed(label: command.undoLabel, detail: warning.message)
            case .failed(let err):
                throw WindmillBuilderError.commandFailed(label: command.undoLabel, detail: err.localizedDescription)
            }
        }

        let rootColID = initial.rootCollectionID

        // ---------------------------------------------------------------------
        // Step 1: Materials, Tower (2m x 4m x 2m resting on Y=0), Roof, Sculpted StoneBase
        // ---------------------------------------------------------------------
        let towerMat = MaterialResource(
            name: "StoneTower",
            baseColorFactor: SIMD4<Double>(0.76, 0.72, 0.65, 1.0),
            metallicFactor: 0.0,
            roughnessFactor: 0.78
        )
        let roofMat = MaterialResource(
            name: "RoofShingles",
            baseColorFactor: SIMD4<Double>(0.48, 0.20, 0.16, 1.0),
            metallicFactor: 0.02,
            roughnessFactor: 0.68
        )
        let stoneMat = MaterialResource(
            name: "SculptedStone",
            baseColorFactor: SIMD4<Double>(0.46, 0.45, 0.43, 1.0),
            metallicFactor: 0.0,
            roughnessFactor: 0.85
        )
        let hubMat = MaterialResource(
            name: "HubIron",
            baseColorFactor: SIMD4<Double>(0.22, 0.24, 0.27, 1.0),
            metallicFactor: 0.75,
            roughnessFactor: 0.38
        )
        let tipMat = MaterialResource(
            name: "RedTipMarker",
            baseColorFactor: SIMD4<Double>(0.90, 0.08, 0.06, 1.0),
            metallicFactor: 0.05,
            roughnessFactor: 0.32
        )

        for mat in [towerMat, roofMat, stoneMat, hubMat, tipMat] {
            try commit(.createMaterial(material: mat))
        }

        // 1a. Tower: 2m x 4m x 2m cube centered on Y axis resting on Y = 0
        let towerID = ObjectID()
        let towerMeshID = MeshID()
        try commit(.addPrimitive(
            name: "Tower",
            kind: .cube(size: SIMD3<Double>(2.0, 4.0, 2.0)),
            transform: Transform(translation: SIMD3<Double>(0.0, 2.0, 0.0)),
            collectionID: rootColID,
            materialID: towerMat.id,
            objectID: towerID,
            meshID: towerMeshID
        ))

        // Inset front (+Z) panel on Tower
        guard let towerMesh0 = history.committedSnapshot.meshes[towerMeshID] else {
            throw WindmillBuilderError.verificationFailed("Tower mesh missing after primitive creation.")
        }
        guard let frontFaceID = findFaceID(in: towerMesh0, matchingNormal: SIMD3<Double>(0, 0, 1)) else {
            throw WindmillBuilderError.verificationFailed("Could not locate Tower +Z front face.")
        }
        let insetResult = try towerMesh0.insetFaces(faceIDs: [frontFaceID], thickness: 0.35, depth: 0.0).get()
        try commit(.replaceMesh(meshID: towerMeshID, newMesh: insetResult.mesh, label: "Inset Tower Front Panel"))

        // Extrude doorway recess inward so outer meter footprint remains exact 2m x 4m x 2m
        let doorwayFaceID: UInt64
        if let firstSelected = insetResult.remap.selectedResult.first {
            doorwayFaceID = firstSelected
        } else if let fallback = findSmallestFaceID(in: insetResult.mesh, matchingNormal: SIMD3<Double>(0, 0, 1)) {
            doorwayFaceID = fallback
        } else {
            throw WindmillBuilderError.verificationFailed("Could not locate inset Tower doorway face.")
        }
        let extrudeResult = try insetResult.mesh.extrudeRegion(faceIDs: [doorwayFaceID], distance: -0.25).get()
        try commit(.replaceMesh(meshID: towerMeshID, newMesh: extrudeResult.mesh, label: "Extrude Tower Doorway"))

        // Mark top trim edges sharp and attach a live editable Bevel modifier on Tower's stack
        let topTrimEdges = findEdges(in: extrudeResult.mesh) { v0, v1 in
            v0.y > 1.99 && v1.y > 1.99
        }
        guard topTrimEdges.count == 4 else {
            throw WindmillBuilderError.verificationFailed("Expected 4 top trim edges on Tower, found \(topTrimEdges.count).")
        }
        let markedTowerRaw = try extrudeResult.mesh.setEdgeFlags(
            edgeIDs: topTrimEdges,
            setFlags: UInt32(PG_EDGE_SHARP.rawValue)
        ).get().mesh
        let towerBoxUV = try markedTowerRaw.uvProjectBox(scale: 0.25).get().mesh
        let markedTower = try towerBoxUV.uvPackIslands(textureSize: 2048, paddingPixels: 4).get().mesh
        try commit(.replaceMesh(meshID: towerMeshID, newMesh: markedTower, label: "Mark Tower Trim Edges & UVs"))

        let towerBevelMod = ModifierSpec(
            name: "Trim Bevel",
            enabled: true,
            kind: .bevel(width: 0.05, segments: 2, filter: .sharp, angleDegrees: 30.0)
        )
        try commit(.addModifier(objectID: towerID, modifier: towerBevelMod))

        // Verify Tower modifier stack evaluates cleanly and preserves 2m x 4m x 2m bounds resting on Y = 0
        let towerStackEval = ModifierStackEvaluator.evaluate(
            baseMesh: markedTower,
            modifiers: [towerBevelMod],
            quality: .full
        )
        guard towerStackEval.isValid else {
            throw WindmillBuilderError.verificationFailed("Tower Bevel modifier failed evaluation.")
        }
        let towerWorldBounds = towerStackEval.mesh.bounds.transformed(
            by: history.committedSnapshot.worldMatrix(objectID: towerID)
        )
        let towerExtents = towerWorldBounds.extents
        guard abs(towerExtents.x - 2.0) < 1e-4,
              abs(towerExtents.y - 4.0) < 1e-4,
              abs(towerExtents.z - 2.0) < 1e-4,
              abs(towerWorldBounds.min.y - 0.0) < 1e-4 else {
            throw WindmillBuilderError.verificationFailed(
                "Tower evaluated world bounds mismatch: min=\(towerWorldBounds.min), extents=\(towerExtents)."
            )
        }

        // 1b. Centered Roof cone/pyramid with editable Subdivide modifier
        let roofID = ObjectID()
        let roofMeshID = MeshID()
        try commit(.addPrimitive(
            name: "Roof",
            kind: .cone(radiusBottom: 1.48, radiusTop: 0.0, height: 1.6, segments: 8, capEnds: true),
            transform: Transform(translation: SIMD3<Double>(0.0, 4.8, 0.0)),
            collectionID: rootColID,
            materialID: roofMat.id,
            objectID: roofID,
            meshID: roofMeshID
        ))
        let roofSubdivMod = ModifierSpec(
            name: "Roof Smooth",
            enabled: true,
            kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true)
        )
        try commit(.addModifier(objectID: roofID, modifier: roofSubdivMod))

        // 1c. Sculpted StoneBase (triangulated cylinder + real Draw / Inflate / Smooth strokes with X-symmetry)
        let stoneBaseID = ObjectID()
        let stoneBaseMeshID = MeshID()
        try commit(.addPrimitive(
            name: "StoneBase",
            kind: .cylinder(radius: 1.55, height: 0.45, segments: 16, capEnds: true),
            transform: Transform(translation: SIMD3<Double>(0.0, 0.225, 0.0)),
            collectionID: rootColID,
            materialID: stoneMat.id,
            objectID: stoneBaseID,
            meshID: stoneBaseMeshID
        ))

        guard let rawBaseMesh = history.committedSnapshot.meshes[stoneBaseMeshID] else {
            throw WindmillBuilderError.verificationFailed("StoneBase mesh missing.")
        }
        let triStone = try rawBaseMesh.commitTriangulate().get().mesh
        try commit(.replaceMesh(meshID: stoneBaseMeshID, newMesh: triStone, label: "Triangulate StoneBase"))

        let sculptSession = try triStone.beginSculptSession().get()
        let drawPts = [
            SIMD3<Double>(1.35, 0.15, 0.70),
            SIMD3<Double>(1.45, 0.18, 0.20),
            SIMD3<Double>(1.45, 0.18, -0.35)
        ]
        let drawNormals = [
            SIMD3<Double>(0.88, 0.20, 0.43),
            SIMD3<Double>(0.97, 0.20, 0.13),
            SIMD3<Double>(0.95, 0.20, -0.22)
        ]
        _ = try sculptSession.stroke(
            brush: .draw,
            points: drawPts,
            normals: drawNormals,
            pressures: [0.85, 1.0, 0.85],
            radius: 0.55,
            strength: 0.22,
            symmetryX: true,
            frontFaceOnly: false,
            viewDirection: SIMD3<Double>(0, 0, -1)
        ).get()

        _ = try sculptSession.stroke(
            brush: .inflate,
            points: [SIMD3<Double>(0.95, 0.22, 1.15), SIMD3<Double>(0.35, 0.22, 1.45)],
            normals: [SIMD3<Double>(0.6, 0.5, 0.62), SIMD3<Double>(0.2, 0.5, 0.84)],
            pressures: [0.9, 0.9],
            radius: 0.50,
            strength: 0.18,
            symmetryX: true,
            frontFaceOnly: false,
            viewDirection: SIMD3<Double>(0, 0, -1)
        ).get()

        _ = try sculptSession.stroke(
            brush: .smooth,
            points: drawPts,
            normals: drawNormals,
            pressures: [0.7, 0.8, 0.7],
            radius: 0.60,
            strength: 0.25,
            symmetryX: true,
            frontFaceOnly: false,
            viewDirection: SIMD3<Double>(0, 0, -1)
        ).get()

        let sculptedStone = try sculptSession.finish().get().mesh
        guard sculptedStone.contentHashHex != triStone.contentHashHex,
              sculptedStone.vertexCount == triStone.vertexCount else {
            throw WindmillBuilderError.verificationFailed("Sculpt strokes must deform StoneBase while preserving vertex count.")
        }
        try commit(.replaceMesh(meshID: stoneBaseMeshID, newMesh: sculptedStone, label: "Sculpt StoneBase"))

        // ---------------------------------------------------------------------
        // Step 2: Rotor Empty at (0, 3, 1.25), Hub, 4 Linked Blades, Tip & Red TipMarker
        // ---------------------------------------------------------------------
        let rotorID = ObjectID()
        let rotorObj = SceneObject(
            id: rotorID,
            name: "Rotor",
            collectionID: rootColID,
            parentID: nil,
            childOrder: history.committedSnapshot.objectOrder.count,
            transform: Transform(
                translation: SIMD3<Double>(0.0, 3.0, 1.25),
                rotation: .identity,
                scale: SIMD3<Double>(1.0, 1.0, 1.0)
            ),
            kind: .empty
        )
        try commit(.addObject(object: rotorObj))

        // Hub child mesh centered on Rotor
        let hubID = ObjectID()
        let hubMeshID = MeshID()
        try commit(.addPrimitive(
            name: "Hub",
            kind: .cylinder(radius: 0.26, height: 0.36, segments: 16, capEnds: true),
            transform: .identity,
            collectionID: rootColID,
            materialID: hubMat.id,
            objectID: hubID,
            meshID: hubMeshID
        ))
        try commit(.reparentObject(objectID: hubID, newParentID: rotorID, preserveWorld: false))
        try commit(.setTransform(
            objectID: hubID,
            transform: Transform(
                translation: .zero,
                rotation: Quatd(axis: SIMD3<Double>(1, 0, 0), angleDegrees: 90.0),
                scale: SIMD3<Double>(1, 1, 1)
            )
        ))

        // Blade_0 extending from radius 0.25 m to 2.25 m along local +Y with visibly tapered profile
        let blade0ID = ObjectID()
        let bladeMeshID = MeshID()
        try commit(.addPrimitive(
            name: "Blade_0",
            kind: .cube(size: SIMD3<Double>(0.42, 2.0, 0.08)),
            transform: .identity,
            collectionID: rootColID,
            materialID: nil,
            objectID: blade0ID,
            meshID: bladeMeshID
        ))

        guard let bladeBox = history.committedSnapshot.meshes[bladeMeshID] else {
            throw WindmillBuilderError.verificationFailed("Blade_0 mesh missing.")
        }

        // Shift vertices up by +1.25 along local +Y so blade spans [0.25, 2.25]
        let allBladeVerts = bladeBox.vertices.map(\.id)
        let shiftMat = makeTranslationMatrix(SIMD3<Double>(0.0, 1.25, 0.0))
        let shiftedBlade = try bladeBox.transformVertices(
            vertexIDs: allBladeVerts,
            transform: shiftMat,
            pivot: .zero
        ).get().mesh
        try commit(.replaceMesh(meshID: bladeMeshID, newMesh: shiftedBlade, label: "Offset Blade Span 0.25..2.25"))

        // Taper tip end (Y ~ 2.25) visibly narrower than mid/root
        let tipVerts = shiftedBlade.vertices.filter { $0.position.y > 2.0 }.map(\.id)
        let taperedTip = try shiftedBlade.transformVertices(
            vertexIDs: tipVerts,
            transform: makeScaleMatrix(SIMD3<Double>(0.55, 1.0, 0.70)),
            pivot: SIMD3<Double>(0.0, 2.25, 0.0)
        ).get().mesh
        try commit(.replaceMesh(meshID: bladeMeshID, newMesh: taperedTip, label: "Taper Blade Tip"))

        // Taper root slightly at hub attachment (Y ~ 0.25)
        let rootVerts = taperedTip.vertices.filter { $0.position.y < 0.5 }.map(\.id)
        let taperedBlade = try taperedTip.transformVertices(
            vertexIDs: rootVerts,
            transform: makeScaleMatrix(SIMD3<Double>(0.78, 1.0, 1.0)),
            pivot: SIMD3<Double>(0.0, 0.25, 0.0)
        ).get().mesh
        try commit(.replaceMesh(meshID: bladeMeshID, newMesh: taperedBlade, label: "Taper Blade Root"))

        try commit(.reparentObject(objectID: blade0ID, newParentID: rotorID, preserveWorld: false))

        // Add 3 linked copies Blade_1, Blade_2, Blade_3 at local Z angles 90°, 180°, 270°
        var bladeIDs: [ObjectID] = [blade0ID]
        for idx in 1...3 {
            let dupOutcome = try commit(.duplicateObjects(objectIDs: [blade0ID], linked: true))
            guard let dupID = dupOutcome.createdObjectIDs.first else {
                throw WindmillBuilderError.verificationFailed("duplicateObjects returned no created blade ID.")
            }
            try commit(.renameObject(objectID: dupID, newName: "Blade_\(idx)"))
            try commit(.setTransform(
                objectID: dupID,
                transform: Transform(
                    translation: .zero,
                    rotation: Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: Double(idx) * 90.0),
                    scale: SIMD3<Double>(1, 1, 1)
                )
            ))
            bladeIDs.append(dupID)
        }

        // Tip empty marker at rotor-local (0, 2.25, 0) m
        let tipID = ObjectID()
        let tipObj = SceneObject(
            id: tipID,
            name: "Tip",
            collectionID: rootColID,
            parentID: rotorID,
            childOrder: history.committedSnapshot.objectOrder.count,
            transform: Transform(
                translation: SIMD3<Double>(0.0, 2.25, 0.0),
                rotation: .identity,
                scale: SIMD3<Double>(1.0, 1.0, 1.0)
            ),
            kind: .empty
        )
        try commit(.addObject(object: tipObj))

        // Separate red TipMarker mesh child so quarter-turns are visually distinguishable
        let tipMarkerID = ObjectID()
        let tipMarkerMeshID = MeshID()
        try commit(.addPrimitive(
            name: "TipMarker",
            kind: .cube(size: SIMD3<Double>(0.18, 0.18, 0.14)),
            transform: .identity,
            collectionID: rootColID,
            materialID: tipMat.id,
            objectID: tipMarkerID,
            meshID: tipMarkerMeshID
        ))
        try commit(.reparentObject(objectID: tipMarkerID, newParentID: rotorID, preserveWorld: false))
        try commit(.setTransform(
            objectID: tipMarkerID,
            transform: Transform(
                translation: SIMD3<Double>(0.0, 2.25, 0.06),
                rotation: .identity,
                scale: SIMD3<Double>(1.0, 1.0, 1.0)
            )
        ))

        // ---------------------------------------------------------------------
        // Step 3: Seams, LSCM Unwrap, 2048^2 4px Pack, 4-Quadrant Texture,
        //         Shared Width Edit, Make Unique + Modify + Undo Verification
        // ---------------------------------------------------------------------
        guard let currentBlade = history.committedSnapshot.meshes[bladeMeshID] else {
            throw WindmillBuilderError.verificationFailed("Blade mesh missing before UV unwrap.")
        }
        guard let bladeFrontFace = findFaceID(in: currentBlade, matchingNormal: SIMD3<Double>(0, 0, 1)),
              let frontFaceRecord = currentBlade.findFace(id: bladeFrontFace) else {
            throw WindmillBuilderError.verificationFailed("Could not find front +Z face on blade mesh.")
        }
        let cornersBuf = currentBlade.corners
        let seamEdges = (0..<Int(frontFaceRecord.cornerCount)).map { offset in
            cornersBuf[Int(frontFaceRecord.cornerStart) + offset].edgeID
        }
        let seamedBlade = try currentBlade.setEdgeFlags(
            edgeIDs: seamEdges,
            setFlags: UInt32(PG_EDGE_SEAM.rawValue)
        ).get().mesh
        try commit(.replaceMesh(meshID: bladeMeshID, newMesh: seamedBlade, label: "Mark Blade UV Seams"))

        let unwrappedBlade = try seamedBlade.uvUnwrapLSCM().get().mesh
        try commit(.replaceMesh(meshID: bladeMeshID, newMesh: unwrappedBlade, label: "Unwrap Blade UVs (LSCM)"))

        let packedBlade = try unwrappedBlade.uvPackIslands(textureSize: 2048, paddingPixels: 4).get().mesh
        try commit(.replaceMesh(meshID: bladeMeshID, newMesh: packedBlade, label: "Pack Blade UV Islands"))

        let uvAnalysis = try packedBlade.uvAnalyze().get()
        guard uvAnalysis.islandCount >= 2,
              uvAnalysis.overlappingFaces.isEmpty,
              uvAnalysis.collapsedFaces.isEmpty else {
            throw WindmillBuilderError.verificationFailed(
                "Blade UV analysis failed: islands=\(uvAnalysis.islandCount), overlaps=\(uvAnalysis.overlappingFaces.count), collapsed=\(uvAnalysis.collapsedFaces.count)."
            )
        }

        // Generate 4-quadrant PNG texture & assign Blade PBR material
        let generatedTex = try FourQuadrantTextureGenerator.generatePNG(size: textureSize)
        let bladeImageID = ImageID()
        let bladeImage = ImageResource(
            id: bladeImageID,
            name: "blade_quadrants.png",
            format: .png,
            width: generatedTex.width,
            height: generatedTex.height,
            encodedBytes: generatedTex.pngData
        )
        try commit(.addImage(image: bladeImage))

        let bladeMaterialID = MaterialID()
        let bladeMat = MaterialResource(
            id: bladeMaterialID,
            name: "WindmillBlade",
            baseColorFactor: SIMD4<Double>(1.0, 1.0, 1.0, 1.0),
            metallicFactor: 0.05,
            roughnessFactor: 0.45,
            baseColorTexture: TextureBinding(
                imageID: bladeImageID,
                wrapS: .clampToEdge,
                wrapT: .clampToEdge,
                minFilter: .linear,
                magFilter: .linear
            )
        )
        try commit(.createMaterial(material: bladeMat))
        for bid in bladeIDs {
            try commit(.assignMaterial(objectID: bid, slotIndex: 0, materialID: bladeMaterialID))
        }

        // Edit shared blade width -> verify all 4 blades update
        let widthBefore = packedBlade.bounds.extents.x
        let widenedBlade = try packedBlade.transformVertices(
            vertexIDs: packedBlade.vertices.map(\.id),
            transform: makeScaleMatrix(SIMD3<Double>(1.12, 1.0, 1.0)),
            pivot: SIMD3<Double>(0.0, 1.25, 0.0)
        ).get().mesh
        try commit(.replaceMesh(meshID: bladeMeshID, newMesh: widenedBlade, label: "Widen Shared Blade"))

        let widthAfterSharedEdit = widenedBlade.bounds.extents.x
        guard widthAfterSharedEdit > widthBefore * 1.10 else {
            throw WindmillBuilderError.verificationFailed("Shared blade width edit did not widen geometry.")
        }
        guard history.committedSnapshot.meshInstanceCount(meshID: bladeMeshID) == 4 else {
            throw WindmillBuilderError.verificationFailed("Expected 4 instances sharing bladeMeshID after shared width edit.")
        }

        // Make Blade_1 unique, modify it, then UNDO both edits and confirm all 4 blades share ONE MeshID again!
        let blade1ID = bladeIDs[1]
        try commit(.makeMeshUnique(objectID: blade1ID))
        guard let uniqueBlade1MeshID = history.committedSnapshot.objects[blade1ID]?.kind.meshData?.meshID,
              uniqueBlade1MeshID != bladeMeshID,
              let uniqueBlade1Mesh = history.committedSnapshot.meshes[uniqueBlade1MeshID] else {
            throw WindmillBuilderError.verificationFailed("makeMeshUnique did not assign a distinct MeshID to Blade_1.")
        }
        guard history.committedSnapshot.meshInstanceCount(meshID: bladeMeshID) == 3 else {
            throw WindmillBuilderError.verificationFailed("Expected 3 remaining shared blades after makeMeshUnique.")
        }

        let narrowedUnique = try uniqueBlade1Mesh.transformVertices(
            vertexIDs: uniqueBlade1Mesh.vertices.map(\.id),
            transform: makeScaleMatrix(SIMD3<Double>(0.70, 1.0, 1.0)),
            pivot: SIMD3<Double>(0.0, 1.25, 0.0)
        ).get().mesh
        try commit(.replaceMesh(meshID: uniqueBlade1MeshID, newMesh: narrowedUnique, label: "Modify Unique Blade_1"))
        guard narrowedUnique.bounds.extents.x < widenedBlade.bounds.extents.x * 0.8 else {
            throw WindmillBuilderError.verificationFailed("Unique Blade_1 modification did not change width.")
        }

        // Undo both edits (Modify Unique Blade_1 + Make Mesh Unique)
        _ = try history.undo().get()
        _ = try history.undo().get()
        commandLog.append("Undo: Modify Unique Blade_1")
        commandLog.append("Undo: Make Mesh Unique")

        // Verify all 4 blades share ONE MeshID again
        let postUndoMeshIDs = Set(bladeIDs.compactMap { history.committedSnapshot.objects[$0]?.kind.meshData?.meshID })
        guard postUndoMeshIDs == [bladeMeshID],
              history.committedSnapshot.meshInstanceCount(meshID: bladeMeshID) == 4 else {
            throw WindmillBuilderError.verificationFailed("Undo failed to restore single shared MeshID across all 4 blades.")
        }

        // ---------------------------------------------------------------------
        // Step 4: Clip "Turn" @ 24 fps, range 0...47, terminalKeyFrame = 48
        // ---------------------------------------------------------------------
        let turnClipID = ClipID()
        let turnClip = AnimationClip(
            id: turnClipID,
            name: "Turn",
            fps: 24,
            startFrame: 0,
            endFrame: 47,
            terminalKeyFrame: 48
        )
        try commit(.createClip(clip: turnClip))

        let keyFramesAndAngles: [(frame: Int, degrees: Double)] = [
            (0, 0.0),
            (12, 90.0),
            (24, 180.0),
            (36, 270.0),
            (48, 360.0)
        ]
        var prevQ: Quatd?
        for (frame, deg) in keyFramesAndAngles {
            let tick = TimeClock.frameToTicks(frame: frame, fps: 24)
            var q = Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: deg).normalized() ?? .identity
            if let prev = prevQ {
                q = q.ensuredSignContinuity(relativeTo: prev)
            }
            prevQ = q
            try commit(.insertKeyframe(
                clipID: turnClipID,
                target: .objectRotation(rotorID),
                keyframe: Keyframe(tick: tick, value: .quat(q), interpolation: .linear),
                replaceExisting: true
            ))
        }

        // ---------------------------------------------------------------------
        // Step 5: Perspective ShotCamera (28mm, 16:9), Key & Fill Lights, Environment
        // ---------------------------------------------------------------------
        let cameraID = ObjectID()
        let camTransform = CameraMath.cameraWorldTransform(
            eye: SIMD3<Double>(0.0, 3.0, 11.0),
            target: SIMD3<Double>(0.0, 3.0, 0.0)
        )
        let cameraObj = SceneObject(
            id: cameraID,
            name: "ShotCamera",
            collectionID: rootColID,
            parentID: nil,
            childOrder: history.committedSnapshot.objectOrder.count,
            transform: camTransform,
            kind: .camera(CameraData(
                projection: .perspective(focalLengthMM: 28.0),
                nearClip: 0.1,
                farClip: 200.0,
                showSafeFrame: true,
                lockedToView: false
            ))
        )
        try commit(.addObject(object: cameraObj))

        let keyLightID = ObjectID()
        let keyLightObj = SceneObject(
            id: keyLightID,
            name: "KeyLight",
            collectionID: rootColID,
            parentID: nil,
            childOrder: history.committedSnapshot.objectOrder.count,
            transform: Transform(
                translation: SIMD3<Double>(6.0, 9.0, 7.0),
                rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(-42.0, 34.0, 0.0)),
                scale: SIMD3<Double>(1, 1, 1)
            ),
            kind: .light(LightData(
                kind: .directional,
                color: SIMD3<Double>(1.0, 0.96, 0.90),
                intensity: 5.5,
                range: nil,
                castsShadows: true
            ))
        )
        try commit(.addObject(object: keyLightObj))

        let fillLightID = ObjectID()
        let fillLightObj = SceneObject(
            id: fillLightID,
            name: "FillLight",
            collectionID: rootColID,
            parentID: nil,
            childOrder: history.committedSnapshot.objectOrder.count,
            transform: Transform(
                translation: SIMD3<Double>(-6.0, 5.0, 5.0),
                rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(-22.0, -40.0, 0.0)),
                scale: SIMD3<Double>(1, 1, 1)
            ),
            kind: .light(LightData(
                kind: .directional,
                color: SIMD3<Double>(0.76, 0.85, 1.0),
                intensity: 1.8,
                range: nil,
                castsShadows: false
            ))
        )
        try commit(.addObject(object: fillLightObj))

        try commit(.updateEnvironment(EnvironmentSettings(
            preset: .daylight,
            backgroundColor: SIMD3<Double>(0.45, 0.62, 0.84),
            exposureStops: 0.0,
            ambientIntensity: 0.35,
            studioPreviewOverride: false
        )))

        try commit(.updateRenderSettings(RenderSettings(
            width: 1920,
            height: 1080,
            samplesPerPixel: 4,
            transparentBackground: false,
            activeCameraID: cameraID,
            activeClipID: turnClipID
        )))

        // Final oracle sanity check across all 9 reference frames (ACCEPTANCE.md §1)
        try verifyWindmillAnimationOracle(snapshot: history.committedSnapshot, clipID: turnClipID)

        return WindmillBuildResult(
            history: history,
            towerID: towerID,
            roofID: roofID,
            stoneBaseID: stoneBaseID,
            rotorID: rotorID,
            hubID: hubID,
            bladeIDs: bladeIDs,
            bladeMeshID: bladeMeshID,
            tipID: tipID,
            tipMarkerID: tipMarkerID,
            cameraID: cameraID,
            keyLightID: keyLightID,
            fillLightID: fillLightID,
            turnClipID: turnClipID,
            bladeImageID: bladeImageID,
            bladeMaterialID: bladeMaterialID,
            bladeTexturePNG: generatedTex.pngData,
            commandLog: commandLog
        )
    }

    /// Independent animation oracle check against `(-2.25 sin θ, 3 + 2.25 cos θ, 1.25)` at all 9 frames (`ACCEPTANCE.md` §1).
    public static func verifyWindmillAnimationOracle(
        snapshot: DocumentSnapshot,
        clipID: ClipID? = nil
    ) throws {
        guard let targetClipID = clipID ?? snapshot.clips.values.first(where: { $0.name == "Turn" })?.id else {
            throw WindmillBuilderError.verificationFailed("Clip 'Turn' not found in snapshot.")
        }
        guard let rotorObj = snapshot.objects.values.first(where: { $0.name == "Rotor" }) else {
            throw WindmillBuilderError.verificationFailed("Object 'Rotor' not found in snapshot.")
        }
        guard let tipObj = snapshot.objects.values.first(where: { $0.name == "Tip" }) else {
            throw WindmillBuilderError.verificationFailed("Object 'Tip' not found in snapshot.")
        }

        let oracleFrames = [0, 6, 12, 18, 24, 30, 36, 42, 48]
        for frame in oracleFrames {
            let pose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: targetClipID, frame: frame)
            let worlds = AnimationEvaluator.worldMatrices(snapshot: snapshot, pose: pose)
            guard let tipWorld = worlds[tipObj.id], let rotorWorld = worlds[rotorObj.id] else {
                throw WindmillBuilderError.verificationFailed("Missing world matrix at frame \(frame).")
            }

            let tipPos = tipWorld.transformPoint(.zero)
            let theta = 2.0 * Double.pi * Double(frame) / 48.0
            let expectedTip = SIMD3<Double>(
                -2.25 * sin(theta),
                3.0 + 2.25 * cos(theta),
                1.25
            )
            let posError = simd_length(tipPos - expectedTip)
            guard posError <= 0.0001 else {
                throw WindmillBuilderError.verificationFailed(
                    "Frame \(frame): Tip world position \(tipPos) deviated from \(expectedTip) by \(posError) m (limit 0.0001 m)."
                )
            }

            let rotorTransform = try Transform.decompose(matrix: rotorWorld)
            let expectedRot = Quatd(axis: SIMD3<Double>(0, 0, 1), angleRadians: theta)
            let angErrorDeg = rotorTransform.rotation.angularDistanceDegrees(to: expectedRot)
            guard angErrorDeg <= 0.1 else {
                throw WindmillBuilderError.verificationFailed(
                    "Frame \(frame): Rotor rotation deviated by \(angErrorDeg)° (limit 0.1°)."
                )
            }
        }
    }

    /// Exports canonical reference artifacts into `examplesDir` and `fixturesDir`:
    /// - `Examples/Windmill.macpoly`
    /// - `Examples/StarterProp.macpoly`
    /// - `Examples/Windmill.glb`
    /// - `Examples/Tower.obj`
    /// - `Fixtures/textures/blade_quadrants.png`
    @discardableResult
    public static func exportReferenceArtifacts(
        to examplesDir: URL,
        fixturesDir: URL? = nil,
        windmill: WindmillBuildResult? = nil
    ) throws -> WindmillBuildResult {
        let fm = FileManager.default
        try fm.createDirectory(at: examplesDir, withIntermediateDirectories: true)

        let built = try windmill ?? buildAndVerify(textureSize: 512)
        let starter = try StarterPropBuilder.build()

        let writer = PackageWriter(fileSystem: TestLocalFileSystem())
        let writeOpts = PackageWriteOptions(isSaveCopy: true, includeSavedAtTimestamp: false)

        let windmillPkgURL = examplesDir.appendingPathComponent("Windmill.macpoly", isDirectory: true)
        if fm.fileExists(atPath: windmillPkgURL.path) {
            try fm.removeItem(at: windmillPkgURL)
        }
        _ = try writer.write(snapshot: built.snapshot, to: windmillPkgURL, options: writeOpts)

        let starterPkgURL = examplesDir.appendingPathComponent("StarterProp.macpoly", isDirectory: true)
        if fm.fileExists(atPath: starterPkgURL.path) {
            try fm.removeItem(at: starterPkgURL)
        }
        _ = try writer.write(snapshot: starter.snapshot, to: starterPkgURL, options: writeOpts)

        // Export animated Windmill.glb (acknowledging omitted lighting/studio environment)
        let glbURL = examplesDir.appendingPathComponent("Windmill.glb", isDirectory: false)
        _ = try GLBExporter.exportGLB(
            snapshot: built.snapshot,
            to: glbURL,
            options: GLBExportOptions(approvedLosses: [.lighting])
        )

        // Export Tower alone to OBJ (verifying 2m x 4m x 2m meter dimensions)
        let towerOBJURL = examplesDir.appendingPathComponent("Tower.obj", isDirectory: false)
        _ = try OBJExchange.exportOBJ(
            snapshot: built.snapshot,
            to: towerOBJURL,
            options: OBJExportOptions(
                selectedObjectIDs: [built.towerID],
                approvedLosses: [.materials, .lighting, .optics, .animation, .hierarchy]
            )
        )

        if let fixturesDir {
            let texDir = fixturesDir.appendingPathComponent("textures", isDirectory: true)
            try fm.createDirectory(at: texDir, withIntermediateDirectories: true)
            let texURL = texDir.appendingPathComponent("blade_quadrants.png", isDirectory: false)
            try built.bladeTexturePNG.write(to: texURL, options: .atomic)
        }

        return built
    }

    // MARK: - Mesh Selection & Transform Helpers

    static func makeTranslationMatrix(_ t: SIMD3<Double>) -> simd_double4x4 {
        var m = matrix_identity_double4x4
        m.columns.3 = SIMD4<Double>(t.x, t.y, t.z, 1.0)
        return m
    }

    static func makeScaleMatrix(_ s: SIMD3<Double>) -> simd_double4x4 {
        simd_double4x4(diagonal: SIMD4<Double>(s.x, s.y, s.z, 1.0))
    }

    static func findFaceID(in mesh: MeshHandle, matchingNormal target: SIMD3<Double>) -> UInt64? {
        for f in mesh.faces {
            let n = mesh.faceNormal(faceID: f.id)
            if simd_dot(n, target) > 0.9 {
                return f.id
            }
        }
        return nil
    }

    static func findSmallestFaceID(in mesh: MeshHandle, matchingNormal target: SIMD3<Double>) -> UInt64? {
        var bestID: UInt64?
        var bestArea = Double.infinity
        for f in mesh.faces {
            let n = mesh.faceNormal(faceID: f.id)
            if simd_dot(n, target) > 0.9 {
                let area = mesh.faceArea(faceID: f.id)
                if area < bestArea {
                    bestArea = area
                    bestID = f.id
                }
            }
        }
        return bestID
    }

    static func findEdges(in mesh: MeshHandle, predicate: (SIMD3<Double>, SIMD3<Double>) -> Bool) -> [UInt64] {
        var verts: [UInt64: SIMD3<Double>] = [:]
        verts.reserveCapacity(mesh.vertexCount)
        for v in mesh.vertices {
            verts[v.id] = SIMD3<Double>(pgVec3d: v.position)
        }
        var result: [UInt64] = []
        for e in mesh.edges {
            if let p0 = verts[e.v0], let p1 = verts[e.v1], predicate(p0, p1) {
                result.append(e.id)
            }
        }
        return result
    }
}

// MARK: - Five-Minute Guided Starter Prop Builder (UI-04 / SPEC.md §1.2)

public enum StarterPropBuilder {
    /// Builds `StarterProp.macpoly` — the 5-minute guided crate prop with inset, extrude, bevel,
    /// live Mirror modifier, LSCM UVs, material, camera, and directional key light.
    public static func build() throws -> StarterPropBuildResult {
        let initial = DocumentSnapshot.makeEmpty(name: "StarterProp")
        let history = TransactionHistory(initialSnapshot: initial)
        var log: [String] = []

        @discardableResult
        func commit(_ cmd: DocumentCommand) throws -> TransactionOutcome {
            switch history.commit(command: cmd) {
            case .committed(_, _, let outcome):
                log.append(outcome.label)
                return outcome
            case .requiresConfirmation(let warn):
                throw WindmillBuilderError.commandFailed(label: cmd.undoLabel, detail: warn.message)
            case .failed(let err):
                throw WindmillBuilderError.commandFailed(label: cmd.undoLabel, detail: err.localizedDescription)
            }
        }

        let rootCol = initial.rootCollectionID

        let crateMat = MaterialResource(
            name: "PaintedCrate",
            baseColorFactor: SIMD4<Double>(0.72, 0.50, 0.28, 1.0),
            metallicFactor: 0.05,
            roughnessFactor: 0.58
        )
        try commit(.createMaterial(material: crateMat))

        // Build half-crate resting on Y=0, centered along +X so Mirror(X, weldCenter: true) forms a symmetric 2m crate!
        let crateID = ObjectID()
        let crateMeshID = MeshID()
        try commit(.addPrimitive(
            name: "Crate",
            kind: .cube(size: SIMD3<Double>(1.0, 1.6, 1.6)),
            transform: Transform(translation: SIMD3<Double>(0.0, 0.8, 0.0)),
            collectionID: rootCol,
            materialID: crateMat.id,
            objectID: crateID,
            meshID: crateMeshID
        ))

        guard let baseBox = history.committedSnapshot.meshes[crateMeshID] else {
            throw WindmillBuilderError.verificationFailed("Crate base mesh missing.")
        }

        // Shift half-crate so its -X face lies cleanly on X = 0 for Mirror(X) welding
        let shifted = try baseBox.transformVertices(
            vertexIDs: baseBox.vertices.map(\.id),
            transform: WindmillBuilder.makeTranslationMatrix(SIMD3<Double>(0.5, 0.0, 0.0)),
            pivot: .zero
        ).get().mesh
        try commit(.replaceMesh(meshID: crateMeshID, newMesh: shifted, label: "Align Crate Half to Mirror Plane"))

        // Inset +Z front face and extrude recessed panel inward
        guard let frontFace = WindmillBuilder.findFaceID(in: shifted, matchingNormal: SIMD3<Double>(0, 0, 1)) else {
            throw WindmillBuilderError.verificationFailed("Crate +Z face not found.")
        }
        let inset = try shifted.insetFaces(faceIDs: [frontFace], thickness: 0.16, depth: 0.0).get()
        try commit(.replaceMesh(meshID: crateMeshID, newMesh: inset.mesh, label: "Inset Crate Front Panel"))

        let innerFace = inset.remap.selectedResult.first
            ?? WindmillBuilder.findSmallestFaceID(in: inset.mesh, matchingNormal: SIMD3<Double>(0, 0, 1))
        guard let innerFace else {
            throw WindmillBuilderError.verificationFailed("Crate inset face not found.")
        }
        let extruded = try inset.mesh.extrudeRegion(faceIDs: [innerFace], distance: -0.10).get().mesh
        try commit(.replaceMesh(meshID: crateMeshID, newMesh: extruded, label: "Extrude Crate Recess"))

        // Bevel outer +X vertical corners
        let outerRightEdges = WindmillBuilder.findEdges(in: extruded) { v0, v1 in
            v0.x > 0.99 && v1.x > 0.99 && abs(v0.y - v1.y) > 0.5
        }
        let beveled: MeshHandle
        if !outerRightEdges.isEmpty {
            beveled = try extruded.bevelEdges(edgeIDs: outerRightEdges, width: 0.06, segments: 2).get().mesh
            try commit(.replaceMesh(meshID: crateMeshID, newMesh: beveled, label: "Bevel Crate Corners"))
        } else {
            beveled = extruded
        }

        // Mark seams on top face boundary, LSCM unwrap & pack
        let finalCrateMesh: MeshHandle
        if let topFace = WindmillBuilder.findFaceID(in: beveled, matchingNormal: SIMD3<Double>(0, 1, 0)),
           let fRec = beveled.findFace(id: topFace) {
            let cBuf = beveled.corners
            let seamEdges = (0..<Int(fRec.cornerCount)).map { cBuf[Int(fRec.cornerStart) + $0].edgeID }
            let seamed = try beveled.setEdgeFlags(edgeIDs: seamEdges, setFlags: UInt32(PG_EDGE_SEAM.rawValue)).get().mesh
            let unwrapped = try seamed.uvUnwrapLSCM().get().mesh
            finalCrateMesh = try unwrapped.uvPackIslands(textureSize: 2048, paddingPixels: 4).get().mesh
            try commit(.replaceMesh(meshID: crateMeshID, newMesh: finalCrateMesh, label: "Unwrap & Pack Crate UVs"))
        } else {
            finalCrateMesh = beveled
        }

        // Keep live Mirror modifier on Crate stack
        let mirrorMod = ModifierSpec(
            name: "Symmetry Mirror",
            enabled: true,
            kind: .mirror(axis: .x, weldCenter: true, weldTolerance: 1e-4, bisect: false)
        )
        try commit(.addModifier(objectID: crateID, modifier: mirrorMod))

        let eval = ModifierStackEvaluator.evaluate(baseMesh: finalCrateMesh, modifiers: [mirrorMod], quality: .full)
        guard eval.isValid else {
            throw WindmillBuilderError.verificationFailed("StarterProp Mirror modifier failed evaluation.")
        }

        // Camera & key light
        let camID = ObjectID()
        let camObj = SceneObject(
            id: camID,
            name: "PropCamera",
            collectionID: rootCol,
            parentID: nil,
            childOrder: history.committedSnapshot.objectOrder.count,
            transform: CameraMath.cameraWorldTransform(
                eye: SIMD3<Double>(3.2, 2.4, 4.2),
                target: SIMD3<Double>(0.0, 0.8, 0.0)
            ),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 36.0), nearClip: 0.05, farClip: 200.0))
        )
        try commit(.addObject(object: camObj))

        let lightID = ObjectID()
        let lightObj = SceneObject(
            id: lightID,
            name: "KeyLight",
            collectionID: rootCol,
            parentID: nil,
            childOrder: history.committedSnapshot.objectOrder.count,
            transform: Transform(
                translation: SIMD3<Double>(4.0, 6.0, 4.0),
                rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(-45.0, 35.0, 0.0)),
                scale: SIMD3<Double>(1, 1, 1)
            ),
            kind: .light(LightData(kind: .directional, color: SIMD3<Double>(1.0, 0.98, 0.95), intensity: 5.0, castsShadows: true))
        )
        try commit(.addObject(object: lightObj))

        try commit(.updateRenderSettings(RenderSettings(
            width: 1920,
            height: 1080,
            samplesPerPixel: 4,
            transparentBackground: false,
            activeCameraID: camID,
            activeClipID: nil
        )))

        return StarterPropBuildResult(
            history: history,
            crateID: crateID,
            cameraID: camID,
            keyLightID: lightID,
            commandLog: log
        )
    }
}

// MARK: - Sandbox-Safe LocalFileSystem Fallback (matches RenderJobRunner.swift:336)

/// Delegates every operation directly to `LocalFileSystem`, falling back to POSIX
/// `FileManager.attributesOfFileSystem` only when sandboxed CacheDelete XPC reports `0` available bytes.
public final class TestLocalFileSystem: StorageFileSystem {
    private let base = LocalFileSystem()

    public init() {}

    public func readData(at url: URL) throws -> Data { try base.readData(at: url) }
    public func writeData(_ data: Data, to url: URL) throws { try base.writeData(data, to: url) }
    public func createDirectory(at url: URL, withIntermediateDirectories: Bool) throws {
        try base.createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories)
    }
    public func removeItem(at url: URL) throws { try base.removeItem(at: url) }
    public func replaceItem(at destinationURL: URL, withItemAt sourceURL: URL) throws {
        try base.replaceItem(at: destinationURL, withItemAt: sourceURL)
    }
    public func itemExists(at url: URL) -> Bool { base.itemExists(at: url) }
    public func attributes(at url: URL) throws -> FileAttributes { try base.attributes(at: url) }
    public func fileIdentity(at url: URL) throws -> FileIdentity { try base.fileIdentity(at: url) }
    public func fsync(at url: URL) throws { try base.fsync(at: url) }
    public func isSymlink(at url: URL) throws -> Bool { try base.isSymlink(at: url) }
    public func contentsOfDirectory(at url: URL) throws -> [URL] { try base.contentsOfDirectory(at: url) }

    public func availableSpaceBytes(at url: URL) throws -> UInt64 {
        let reported = try base.availableSpaceBytes(at: url)
        if reported > 0 { return reported }
        var probe = url
        let fm = FileManager.default
        while !fm.fileExists(atPath: probe.path) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        if let attrs = try? fm.attributesOfFileSystem(forPath: probe.path),
           let freeNum = attrs[.systemFreeSize] as? NSNumber,
           freeNum.int64Value > 0 {
            return freeNum.uint64Value
        }
        return reported
    }
}
