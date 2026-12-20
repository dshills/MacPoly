// Q15. Paint a four-tile speaker cloth, bake a relief, reopen and deliver an atlas.
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyExchange
import PolyGeometry

typealias V = SIMD3<Double>
private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

struct Radio {
    var scene = DocumentSnapshot.makeEmpty(name: "Daybreak")
    let size: Int
    let panel = ObjectID()
    mutating func finish(_ name: String, _ rgb: V, _ metallic: Double, _ roughness: Double) -> MaterialID {
        let m = MaterialResource(name: name, baseColorFactor: SIMD4(rgb, 1), metallicFactor: metallic,
                                 roughnessFactor: roughness, doubleSided: true)
        scene.materials[m.id] = m
        return m.id
    }

    @discardableResult
    mutating func add(_ name: String, _ kind: ObjectKind, at p: V, _ angles: V = .zero, parent: ObjectID? = nil,
                      id: ObjectID = ObjectID(), hidden: Bool = false, transform: Transform? = nil) -> ObjectID {
        let root = scene.rootCollectionID
        let tr = transform ?? Transform(translation: p, rotation: .fromEulerXYZDegrees(angles))
        scene.objects[id] = SceneObject(id: id, name: name, collectionID: root, parentID: parent,
            childOrder: scene.objectOrder.count, transform: tr, viewportVisible: !hidden, renderVisible: !hidden, kind: kind)
        scene.collections[root]?.objectIDs.append(id)
        scene.objectOrder.append(id)
        return id
    }

    @discardableResult
    mutating func part(_ name: String, _ mesh: MeshHandle, _ material: MaterialID, _ p: V, _ angles: V = .zero,
                       parent: ObjectID? = nil, mods: [ModifierSpec] = [], id: ObjectID = ObjectID(),
                       hidden: Bool = false) -> ObjectID {
        scene.meshes[mesh.meshID] = mesh
        scene.meshNames[mesh.meshID] = name
        let data = MeshObjectData(meshID: mesh.meshID, materialSlots: [material], modifiers: mods)
        return add(name, .mesh(data), at: p, angles, parent: parent, id: id, hidden: hidden)
    }

    @discardableResult
    mutating func box(_ name: String, _ size: V, _ material: MaterialID, _ p: V,
                      edge: Double = 0, angles: V = .zero, parent: ObjectID? = nil) -> ObjectID {
        let mods = edge > 0 ? [ModifierSpec(kind: .bevel(width: edge, segments: 3, filter: .angle, angleDegrees: 30))] : []
        return part(name, .cube(size: size), material, p, angles, parent: parent, mods: mods)
    }

    mutating func disc(_ name: String, _ r: Double, _ h: Double, _ material: MaterialID, _ p: V,
                       _ angles: V = .zero, parent: ObjectID? = nil) {
        part(name, .cylinder(radius: r, height: h, segments: r > 0.5 ? 112 : 36), material, p, angles, parent: parent)
    }

    // A continuous print across the four tiles. V increases down the cloth.
    func printTile(_ tile: Int) throws -> ImageResource {
        var bytes = Data(count: size * size * 4)
        let left = Double((tile-1001)%10)
        let top = Double((tile-1001)/10)
        let apricot = V(254,193,112), coral = V(210,76,50), ivory = V(255,236,173)
        let near = V(13,50,56), teal = V(20,93,99), lake = V(35,128,135)
        func ridge(_ x: Double, _ seed: Double) -> Double {
            var y = 0.0
            for j in 1...6 {
                let n = exp2(Double(j))
                y += abs(sin(x*n*5.7+seed))*0.35/n
            }
            return y
        }
        bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            let out = buffer.bindMemory(to: UInt8.self)
            for i in 0..<size {
                let x = (left + (Double(i)+0.5)/Double(size))*0.5
                let far = 0.25 + ridge(x,3.4)
                let mid = 0.40 + ridge(x,1.85)
                let hill = 0.48 + ridge(x,0.82) + 0.12*sin(4*x)
                let slope = 0.65 + 0.22*sin(3.6*x) - 0.12*cos(6.9*x) + ridge(x,0.31)*0.42
                let foreground = 0.89 + ridge(x,2.6) - 0.20*cos(5.3*x)
                for j in 0..<size {
                    let y = (top + (Double(j)+0.5)/Double(size))*0.5
                    var col = coral + (apricot - coral) * min(1,1.95*y)
                    let sun = hypot((x-0.615)*1.46, y-0.325) < 0.211
                    if sun { col = ivory }
                    if y > far { col = V(183,72,63) }
                    if y > mid { col = V(101,61,78) }
                    if y > hill { col = teal }
                    if y > 0.68 {
                        col = lake + (teal - lake) * min(1,(y-0.68)*2.9)
                        let d = abs(x-0.615 + sin(floor(y*170)*35)*0.04)
                        if d < (0.13 - 0.21*(y-0.68)) && sin(256*y)>0.32 { col = apricot }
                    }
                    if y > slope && x < 0.48 { col = near }
                    if y > foreground { col = near }
                    for side in [0.0,1.0] {
                        let xx = abs(side-x)
                        if xx > 0.25 { continue }
                        let k = floor(xx*24)
                        let height = 0.12 + 0.31*abs(sin(3.47*k+1.1+side))
                        let base = (side == 0 ? 0.64 : 0.84) + xx*0.58
                        let t = (y-base)/height+1
                        let r = abs(xx*24-k-0.5)
                        if t >= 0 && t < 1.4 && (r < 0.055 || (t<1 && r < 0.61*t-0.16*floor(3*t)/3)) {
                            col = near
                        }
                    }
                    let weave = 0.952 + 0.031*cos(x*760) + 0.017*cos(y*510)
                    let index = (j*size+i)*4
                    for k in 0..<3 { out[index+k] = UInt8(clamping: Int(col[k]*weave)) }
                    out[index+3] = 255
                }
            }
        }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: bytes, width: size, height: size).get()
        return ImageResource(name: "Daybreak.\(tile).png", format: .png, width: size, height: size, encodedBytes: png)
    }

    // A flat cloth and a corresponding high resolution woven surface in XY.
    func cloth(_ detailed: Bool) throws -> MeshHandle {
        let nx = detailed ? 320 : 2, ny = detailed ? 220 : 2
        var points: [V] = [], indices: [UInt32] = [], uv: [SIMD2<Float>] = []
        for j in 0...ny {
            for i in 0...nx {
                let u = Double(i)/Double(nx), v = Double(j)/Double(ny)
                let z = detailed ? 0.0026 * cos(u*160*Double.pi)*cos(v*110*Double.pi) : 0
                points.append(V((u-0.5)*3.64, (0.5-v)*2.50, z))
                if i<nx && j<ny {
                    let a = UInt32(j*(nx+1)+i), b = a+UInt32(nx+1)
                    indices += [a,b,b+1,a+1]
                    for (x,y) in [(i,j),(i,j+1),(i+1,j+1),(i+1,j)] {
                        uv.append(SIMD2(Float(x)/Float(nx),Float(y)/Float(ny)))
                    }
                }
            }
        }
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: .init(repeating: 4, count: nx*ny),
                                               faceVertexIndices: indices, cornerUVs: uv).get().mesh
        if detailed { return mesh }
        let inset = 4 / Float(size)
        let dual = try mesh.addingUVLayer(name: "Cloth", coordinates: uv.map { $0 * (2-2*inset) + inset })
        let id = try require(dual.uvLayers.first { $0.name == "Cloth" }?.id)
        let active = try dual.activatingUVLayer(id)
        let seam = try active.setEdgeFlags(edgeIDs: [active.edges[0].id], setFlags: UInt32(PG_EDGE_SEAM.rawValue), clearFlags: 0).get().mesh
        return try seam.uvSetPins(cornerIDs: [seam.corners[0].id], pinned: true).get().mesh
    }
    func require<T>(_ x: T?) throws -> T {
        guard let x else { throw Failure("Missing authoring resource") }
        return x
    }

    mutating func radio() throws {
        let clay = finish("Saffron enamel", V(0.73,0.23,0.058),0.18,0.31)
        let teal = finish("Petrol blue",V(0.012,0.081,0.092),0.28,0.36)
        let brass = finish("Satin brass", V(0.85,0.48,0.16),0.81,0.24)
        let dark = finish("Rubber", V(0.009,0.017,0.024),0.04,0.6)
        let cream = finish("Ivory", V(0.94,0.79,0.55),0.06,0.32)
        let red = finish("Vermilion", V(0.88,0.037,0.01),0.15,0.25)
        let leather = finish("Cognac leather", V(0.25,0.048,0.014),0.0,0.5)
        let studio = finish("Studio", V(0.63,0.44,0.31),0,0.8)
        part("Cove", try ParametricMeshGenerators.studioCyclorama(width: 50,depth: 36,height: 26,curveRadius: 5),
             studio, .zero)
        box("Daybreak • FM",V(5.8,3.2,1.48),clay,V(0,1.8,0),edge:0.22)
        box("Bezel",V(5.49,2.91,0.18),brass,V(0,1.8,0.715),edge:0.075)
        box("Fascia",V(5.39,2.81,0.18),teal,V(0,1.8,0.739),edge:0.075)
        box("Speaker surround",V(3.74,2.6,0.052),brass,V(-0.67,1.8,0.835),edge:0.022)
        for s in [-1.0,1.0] {
            for z in [-0.38,0.38] {
                disc("Foot",0.2,0.24,dark,V(s*2.22,0.12,z))
                disc("Shoe",0.208,0.07,brass,V(s*2.22,0.188,z))
            }
            box("Handle post",V(0.12,0.82,0.29),brass,V(s*2.02,3.76,-0.14),edge:0.05)
            box("Handle shoe",V(0.32,0.13,0.48),teal,V(s*2.02,3.44,-0.14),edge:0.04)
            disc("Handle rivet",0.065,0.055,dark,V(s*2.02,4.065,0.025),V(90,0,0))
            disc("Ferrule",0.179,0.15,brass,V(s*1.72,4.06,-0.14),V(0,0,90))
        }
        disc("Carry bar",0.115,4.04,brass,V(0,4.06,-0.14),V(0,0,90))
        disc("Carry grip",0.18,3.29,leather,V(0,4.06,-0.14),V(0,0,90))
        for k in -15...15 {
            part("Grip rib", .torus(majorRadius: 0.174,minorRadius: 0.012,majorSegments: 32,minorSegments: 6),
                 leather, V(Double(k)*0.105,4.06,-0.14),V(0,0,90))
        }
        for i in 0..<5 {
            box("Band selector",V(0.27,0.14,0.4),i==0 ? red : cream,V(-1.4+Double(i)*0.34,3.46,0.38),edge:0.055)
        }
        let x = 1.94
        box("Dial frame",V(1.15,0.50,0.072),brass,V(x,2.83,0.86),edge:0.032)
        box("Tuning scale",V(1.07,0.42,0.076),dark,V(x,2.83,0.872),edge:0.034)
        for i in 0...24 {
            box("Scale division",V(0.013,i%4 == 0 ? 0.19:0.09,0.012),cream,V(x-0.47+Double(i)*0.039,2.84,0.914))
        }
        box("Tuning needle",V(0.036,0.36,0.02),red,V(x+0.135,2.83,0.924))
        for (y,r) in [(1.98,0.431),(1.01,0.32)] {
            let front = V(90,0,0)
            disc("Recess",r+0.033,0.072,dark,V(x,y,0.86),front)
            disc("Knurled edge",r,0.228,brass,V(x,y,0.962),front)
            disc("Ceramic knob",r*0.88,0.24,cream,V(x,y,0.989),front)
            disc("Dial insert",r*0.67,0.05,teal,V(x,y,1.10),front)
            box("Index",V(0.042,r*0.54,0.021),cream,V(x+0.067,y+0.125,1.13),angles:V(0,0,-28))
            for k in 0...20 {
                let a = Double(k)*13.5-135
                let rad = a*Double.pi/180
                let p = V(x+(r+0.094)*sin(rad), y+(r+0.094)*cos(rad),0.836)
                box("Dial tick",V(0.016,k%5==0 ? 0.08 : 0.04,0.014),cream,p,angles:V(0,0,-a))
            }
        }
        let material = finish("Woven print",V(1,1,1),0,0.73)
        let low = try cloth(false), high = try cloth(true)
        part("Daybreak • speaker cloth",low,material,V(-0.67,1.8,0.866),id:panel)
        part("Weave • bake source",high,cream,V(-0.67,1.8,0.866),hidden:true)
        let tiles = [1001,1002,1011,1012]
        let normal = try TileBakeBatch(target: low, source: high, highToLow: matrix_identity_double4x4,
                                      name: "Weave", map: .tangentNormal, resolution: size, tiles: tiles)
        guard normal.misses == 0, normal.overlaps == 0, normal.covered == (2*size-8)*(2*size-8) else {
            throw Failure("Coverage \(normal.covered) missed \(normal.misses) overlaps \(normal.overlaps)")
        }
        print("Covered \(normal.covered) pixels, no misses or overlaps")
        let colors = try tiles.map { try printTile($0) }
        let history = TransactionHistory(initialSnapshot: scene)
        func edit(_ command: DocumentCommand) throws {
            switch history.commit(command: command) {
            case .committed: break
            case .failed(let error): throw Failure("\(command.undoLabel) failed. \(error)")
            case .requiresConfirmation(let warning): throw Failure(warning.message)
            }
        }
        let extras = Dictionary(uniqueKeysWithValues: zip(tiles.dropFirst(),colors.dropFirst()))
        try edit(.applyMaterialTexture(objectID: panel, channel: .baseColor, image: colors[0],
                                       uvLayerID: low.activeUVLayerID, additionalTiles: extras))
        try edit(.applyMaterialTexture(objectID: panel, channel: .normal, image: normal.base,
                                       uvLayerID: low.activeUVLayerID, additionalTiles: normal.additionalTiles))
        let before = history.currentSnapshot
        let binding = try require(before.materials[material]?.baseColorTexture)
        let stroke = try TilePaintStroke(binding: binding, images: before.images)
        // A flock of swifts crosses the vertical tile boundary.
        for (cx,cy,s) in [(1.0,0.47,0.084),(0.81,0.35,0.054),(0.66,0.49,0.038),(1.15,0.30,0.035)] {
            for side in [-1.0,1.0] {
                var prior: SIMD2<Float>?
                for k in 0...22 {
                    let t = Double(k)/22
                    let xy = SIMD2<Float>(Float(cx+side*s*t), Float(cy-s*(1.8*t-1.25*t*t)))
                    let radius = max(0.6,Double(size)*s*(0.11-0.10*t))
                    try stroke.paint(from: prior, to: xy, brush: .init(color: SIMD4(0.08,0.14,0.17,1),
                        radiusPixels: Float(radius), strength: 1, hardness: 0.91))
                    prior = xy
                }
            }
        }
        guard stroke.touchedTiles == [1001,1002] else { throw Failure("Wrong brush tiles") }
        let patches = try stroke.patches()
        try edit(.paintTiles(objectID: panel, patches: patches))
        let painted = history.currentSnapshot
        _ = try history.undo().get()
        guard history.currentSnapshot.images == before.images else { throw Failure("Undo changed image bytes") }
        _ = try history.redo().get()
        guard history.currentSnapshot.images == painted.images else { throw Failure("Redo changed image bytes") }
        scene = painted
        print("Two tiles painted, \(patches.reduce(0) { $0 + $1.estimatedBytes }) bytes of undo")
        let camera = add("Studio",.camera(.init(projection: .perspective(focalLengthMM: 50))),
                          at: .zero,transform: CameraMath.cameraWorldTransform(eye: V(5.6,5.1,11.6),target: V(0,1.94,0)))
        scene.environment = .init(backgroundColor: V(0.98,0.91,0.84), exposureStops:-0.25,ambientIntensity:0.5)
        scene.renderSettings = .init(width: 1600, height: 1000, activeCameraID:camera)
        add("Key",.light(.init(kind:.directional,color:V(1,0.89,0.79),intensity:3.4)),at:.zero,
            transform:CameraMath.cameraWorldTransform(eye:V(-4,7,4),target:.zero))
    }

    mutating func deliver(_ dir: URL) throws {
        try radio()
        let url = dir.appendingPathComponent("Daybreak.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: url)
        let reopened = try PackageReader().read(at: url).snapshot
        let data = try require(reopened.objects[panel]?.kind.meshData)
        let mesh = try require(reopened.meshes[data.meshID])
        let matID = try require(data.materialSlots.first ?? nil)
        guard mesh.uvLayers.count == 2, mesh.activeUVLayerID != mesh.renderUVLayerID,
              try mesh.uvGetIslands().get().contains(where: { $0.pinned }),
              mesh.edges.contains(where: { $0.flags & UInt32(PG_EDGE_SEAM.rawValue) != 0 }),
              reopened.images.count == 8, reopened.images.allSatisfy({ scene.images[$0.key]?.sha256 == $0.value.sha256 }) else {
            throw Failure("Missing layer, pins, seams or tile data after reopen")
        }
        let before = reopened.semanticHash()
        let atlas = try reopened.atlasingUDIM2x2()
        guard let binding = atlas.materials[matID]?.baseColorTexture,
              binding.udimTiles == nil, atlas.images[binding.imageID]?.width == size * 2,
              reopened.semanticHash() == before else { throw Failure("Atlas conversion changed the source") }
        let output = try exportGLB(snapshot: atlas, options: .init(approvedLosses: [.lighting]))
        try output.data.write(to:dir.appendingPathComponent("Daybreak.glb"))
        print("PASS \(size)² × four color and four normal tiles, \(scene.objectOrder.count) objects")
    }
}

@main enum Author {
    static func main() {
        do { try run() }
        catch {
            print("FAIL \(error)")
            exit(1)
        }
    }
    static func run() throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        var radio = Radio(size: Int(CommandLine.arguments[2]) ?? 2048)
        try radio.deliver(dir)
    }
}
