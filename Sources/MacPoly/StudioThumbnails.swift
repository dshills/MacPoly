import AppKit
import Observation
import simd
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyMetal

/// Small pictures of shapes, materials and skies, drawn by the app's own renderer.
/// One is drawn at a time away from the main thread, and each is kept until the app quits.
@MainActor
@Observable
final class StudioThumbnails {
    static let shared = StudioThumbnails()

    enum Subject: Sendable {
        /// Clay in a deep tone stands out on a light tile, and in a pale tone on a dark one.
        case mesh(@Sendable () throws -> MeshHandle, deep: Bool = false)
        /// One shape of a face, seen from the front and framed around the part that changes.
        case shape(@Sendable () throws -> MeshHandle, around: BoundingBox3d, slots: [MaterialResource?], images: [ImageID: PolyCore.ImageResource])
        case material(MaterialResource, images: [ImageID: PolyCore.ImageResource] = [:])
        case sky(EnvironmentPreset)
        /// Two balls, one matte and one like a mirror, that show what light a world gives.
        case world(EnvironmentSettings, images: [ImageID: PolyCore.ImageResource])
        case scene(@Sendable () throws -> DocumentSnapshot)
        /// A scene that fills a tile of this shape, width by height, such as a standing person on a tall one.
        case filling(@Sendable () throws -> DocumentSnapshot, aspect: Double)
        /// A scene with one ball, seen as closely as a material.
        case ball(@Sendable () throws -> DocumentSnapshot)
    }

    private var pictures: [String: NSImage] = [:]
    private var failed: Set<String> = []
    @ObservationIgnored private var requested: Set<String> = []
    /// The newest finished picture of something that keeps changing, such as a material being edited.
    @ObservationIgnored private var newest: [String: String] = [:]
    @ObservationIgnored private var waiting: [(key: String, group: String?, subject: Subject)] = []
    @ObservationIgnored private var isDrawing = false
    @ObservationIgnored private let artist = Artist()

    /// False once a picture is ready or cannot be drawn.
    func isPending(_ key: String) -> Bool { pictures[key] == nil && !failed.contains(key) }

    func picture(_ key: String, group: String? = nil) -> NSImage? {
        pictures[key] ?? group.flatMap { newest[$0] }.flatMap { pictures[$0] }
    }

    /// Draws the picture unless it exists, is waiting or has failed before. What was asked for last is
    /// drawn first, so scrolling through a long list fills in the part on screen.
    ///
    /// Pictures in one `group` show the same thing at different times. Only the newest is drawn and kept.
    func request(_ key: String, group: String? = nil, _ subject: () -> Subject) {
        guard requested.insert(key).inserted else { return }
        if let group {
            for old in waiting where old.group == group { requested.remove(old.key) }
            waiting.removeAll { $0.group == group }
        }
        waiting.append((key, group, subject()))
        guard !isDrawing else { return }
        isDrawing = true
        Task {
            while let next = waiting.popLast() {
                do {
                    let image = try await artist.draw(next.subject)
                    if image == nil { failed.insert(next.key) }
                    if let image {
                        pictures[next.key] = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
                        if let group = next.group {
                            if let old = newest.updateValue(next.key, forKey: group), old != next.key {
                                pictures[old] = nil
                                requested.remove(old)
                            }
                        }
                    }
                } catch {
                    failed.insert(next.key)
                    #if DEBUG
                    print("No picture for \(next.key): \(error)")
                    #endif
                }
            }
            isDrawing = false
        }
    }

    /// The picture an asset is kept with.
    func assetPicture(_ target: AssetTarget, in scene: DocumentSnapshot) async throws -> PolyCore.ImageResource {
        let subject: Subject
        if target.kind == .material {
            guard let material = scene.materials[MaterialID(target.id)] else { throw LibraryError("This material is gone.") }
            subject = .material(material, images: scene.images)
        } else if target.kind == .world {
            subject = .world(scene.environment, images: scene.images)
        } else {
            subject = .scene {
                var shown = try AssetExtract(target, from: scene).snapshot
                if target.kind == .pose, shown.objects.isEmpty { try shown.showBones() }
                return shown
            }
        }
        guard let image = try await artist.draw(subject, side: 384) else { throw LibraryError("There is nothing to see.") }
        return try .assetPicture(image)
    }

    private actor Artist {
        private var renderer: OffscreenRenderer?
        private let evaluator = SceneEvaluator()

        func draw(_ subject: Subject, side: Int = 224) throws -> CGImage? {
            let renderer = try self.renderer ?? OffscreenRenderer()
            self.renderer = renderer
            var scene = DocumentSnapshot.makeEmpty(name: "Picture")
            var size = (width: side, height: side)
            var shading = ShadingMode.materialPreview
            var eye = SIMD3<Double>(0.52, 0.40, 0.82)
            var target = SIMD3<Double>.zero
            var lens = 60.0
            var margin = 1.02
            var transparent = true
            var part: BoundingBox3d?

            func add(_ mesh: MeshHandle, _ material: MaterialResource) {
                let object = SceneObject(name: "Subject", collectionID: scene.rootCollectionID,
                                         kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
                scene.meshes[mesh.meshID] = mesh
                scene.materials[material.id] = material
                scene.objects[object.id] = object
                scene.objectOrder.append(object.id)
            }

            switch subject {
            case .mesh(let make, let deep):
                add(try make(), MaterialResource(name: "Clay", baseColorFactor: deep ? SIMD4(0.075, 0.11, 0.18, 1) : SIMD4(0.62, 0.66, 0.74, 1),
                                                 metallicFactor: 0, roughnessFactor: 0.55))
            case .shape(let make, let region, let slots, let images):
                let mesh = try make()
                // A mesh without a material gets a warm tone, so that the face still reads as a face.
                let plain = MaterialResource(name: "Plain", baseColorFactor: SIMD4(0.86, 0.62, 0.50, 1), metallicFactor: 0, roughnessFactor: 0.5)
                let worn = slots.isEmpty ? [plain] : slots.map { $0 ?? plain }
                scene.images = images
                for material in worn { scene.materials[material.id] = material }
                let object = SceneObject(name: "Subject", collectionID: scene.rootCollectionID,
                                         kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: worn.map { $0.id })))
                scene.meshes[mesh.meshID] = mesh
                scene.objects[object.id] = object
                scene.objectOrder.append(object.id)
                eye = SIMD3(0.16, 0.05, 1)
                part = region
            case .material(let material, let images):
                scene.images = images
                add(MeshHandle.uvSphere(radius: 1, segments: 64, rings: 32), material)
                lens = 70
                margin = 0.66 // Bounds are a box around the ball, so the ball itself is smaller.
            case .scene(let make): scene = try make()
            case .filling(let make, let shape):
                scene = try make()
                eye = SIMD3(0.30, 0.16, 1)
                size = shape < 1 ? (Int(Double(side) * shape), side) : (side, Int(Double(side) / shape))
            case .ball(let make):
                scene = try make()
                lens = 70
                margin = 0.66
            case .world(let environment, let images):
                scene.environment = environment
                scene.images = images
                add(MeshHandle.uvSphere(radius: 1, segments: 64, rings: 32),
                    MaterialResource(name: "Matte", baseColorFactor: SIMD4(0.7, 0.7, 0.7, 1), metallicFactor: 0, roughnessFactor: 0.7))
                let mirror = MeshHandle.uvSphere(radius: 0.6, segments: 64, rings: 32), chrome = MaterialResource(name: "Mirror", metallicFactor: 1, roughnessFactor: 0.04)
                let ball = SceneObject(name: "Mirror", collectionID: scene.rootCollectionID, transform: Transform(translation: SIMD3(0.9, -0.4, 0.9)),
                                       kind: .mesh(MeshObjectData(meshID: mirror.meshID, materialSlots: [chrome.id])))
                scene.meshes[mirror.meshID] = mirror
                scene.materials[chrome.id] = chrome
                scene.objects[ball.id] = ball
                scene.objectOrder.append(ball.id)
                shading = .sceneLit
                transparent = false
                lens = 50
                margin = 0.8
            case .sky(let preset):
                scene.environment.preset = preset
                scene.environment.hdriVisibleInBackground = true
                size = (256, 144)
                shading = .sceneLit
                transparent = false
                eye = .zero
                target = SIMD3(0.35, 0.16, -1)
                lens = 18
            }
            let aspect = Double(size.width) / Double(size.height)
            if case .sky = subject {} else {
                let bounds = part ?? evaluator.evaluate(snapshot: scene, frame: 0).sceneBounds
                guard bounds.isValid else { return nil }
                target = bounds.center
                let half = CameraMath.verticalFOVRadians(focalLengthMM: lens, aspectRatio: aspect) / 2
                var reach = max(simd_length(bounds.extents) / 2, 0.01) * margin / sin(half)
                var isFilled = false
                if case .shape = subject { isFilled = true }
                if case .filling = subject { isFilled = true }
                if isFilled {
                    // Seen from the front, a face can fill the picture.
                    reach = max(bounds.extents.y, bounds.extents.x / aspect, 0.01) / 2 * 1.12 / tan(half) + bounds.extents.z / 2
                }
                eye = target + simd_normalize(eye) * reach
            }
            let distance = simd_length(eye - target)
            let camera = CameraOverride.lookAt(eye: eye, target: target, projection: .perspective(focalLengthMM: lens),
                                               near: max(distance * 0.01, 0.01), far: distance * 4 + 100, aspectRatio: aspect)
            let packet = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: aspect)
            let output = try renderer.renderFrame(
                packet: packet,
                settings: RenderSettings(width: size.width, height: size.height, transparentBackground: transparent),
                shadingMode: shading)
            guard let source = CGImageSourceCreateWithData(output.pngData as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
    }
}

/// Shows a picture when it is ready, and the item's symbol until then.
struct StudioThumbnail: View {
    let key: String
    var group: String?
    let symbol: String
    var fills = false
    let subject: () -> StudioThumbnails.Subject

    var body: some View {
        ZStack {
            if let image = StudioThumbnails.shared.picture(key, group: group) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: fills ? .fill : .fit)
            } else {
                Image(systemName: symbol).font(.system(size: 20, weight: .light)).foregroundStyle(.tertiary)
                    .symbolEffect(.pulse, isActive: StudioThumbnails.shared.isPending(key))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
        .onAppear { StudioThumbnails.shared.request(key, group: group, subject) }
        .onChange(of: key) { StudioThumbnails.shared.request(key, group: group, subject) }
    }
}

/// A picture with its name below it. Used wherever something can be picked by how it looks.
struct StudioTile: View {
    @Environment(\.studioColors) private var colors
    let title: String
    let key: String
    var group: String?
    let symbol: String
    var height: CGFloat = 68
    var fills = false
    var chosen = false
    var help = ""
    /// Narrow tiles give long names a second line.
    var lines = 1
    /// How dark the tile is behind the picture. Pale shapes need more of it on a light panel.
    var backdrop = 0.055
    let subject: () -> StudioThumbnails.Subject
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                StudioThumbnail(key: key, group: group, symbol: symbol, fills: fills, subject: subject)
                    .padding(fills ? 0 : 4)
                    .frame(height: height)
                    .background(Color.primary.opacity(backdrop + (hovering ? 0.055 : 0)))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(chosen ? colors.accent : Color.primary.opacity(hovering ? 0.22 : 0.07), lineWidth: chosen ? 2.5 : 1)
                    }
                Text(title).font(.system(size: 11, weight: chosen ? .semibold : .medium)).minimumScaleFactor(0.8)
                    .lineLimit(lines, reservesSpace: lines > 1).multilineTextAlignment(.center)
                    .foregroundStyle(chosen || hovering ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help.isEmpty ? title : help)
        .accessibilityLabel(title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

extension DocumentSnapshot {
    /// Solid bones for the picture of an armature that no mesh wears yet.
    mutating func showBones() throws {
        guard let rig = skeletons.values.first else { return }
        let worlds = SkinningEvaluator.evaluateSkeleton(rig).jointWorldMatrices
        let material = MaterialResource(name: "Bones", baseColorFactor: SIMD4(0.86, 0.74, 0.55, 1), metallicFactor: 0, roughnessFactor: 0.45)
        var points = [SIMD3<Double>](), corners = [UInt32]()
        for bone in rig.joints {
            guard let world = worlds[bone.id] else { continue }
            let length = max(bone.boneLength, 0.01), width = length * 0.12, base = UInt32(points.count)
            let shape: [SIMD3<Double>] = [.zero, SIMD3(width, length * 0.16, 0), SIMD3(0, length * 0.16, width), SIMD3(-width, length * 0.16, 0),
                                         SIMD3(0, length * 0.16, -width), SIMD3(0, length, 0)]
            points += shape.map { let p = world * SIMD4($0, 1); return SIMD3(p.x, p.y, p.z) }
            for side in 0..<UInt32(4) {
                let a = base + 1 + side, b = base + 1 + (side + 1) % 4
                corners += [base, a, b, base + 5, b, a]
            }
        }
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 3, count: corners.count / 3), faceVertexIndices: corners).get().mesh
        let object = SceneObject(name: "Bones", collectionID: rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
        meshes[mesh.meshID] = mesh
        materials[material.id] = material
        objects[object.id] = object
        objectOrder.append(object.id)
    }
}
