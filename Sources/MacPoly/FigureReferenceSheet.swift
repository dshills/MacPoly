import simd
import AppKit
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyMetal
import PolyStorage
import SwiftUI

@MainActor
extension DocumentEditorState {
    func chooseFigureReference() {
        guard personMayEdit() else { return }
        let panel = NSOpenPanel()
        panel.title = "Character from Picture"
        panel.prompt = "Preview"
        panel.message = "Choose a full-length illustration or photo of one person facing forward."
        panel.allowedContentTypes = ReferenceImageFile.types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        figureReference = FigureReferenceSession(source: .file(url))
    }
}

/// The preview has its own scene and renderer. Closing the sheet discards
/// both, and even a failed import leaves the open document unchanged.
@MainActor @Observable
final class FigureReferenceSession: Identifiable {
    enum Source: Sendable {
        case veyra
        case file(URL)
        case reference(ReferencePicture, PolyCore.ImageResource)
    }
    struct Look: Equatable, Sendable {
        enum Pose: Sendable { case stand, picture, walk }
        var pose = Pose.stand
        var hands = NewFigure.PictureHands()
        var corrections = [FigureReference.Mark: SIMD2<Double>]()
        var walking: Bool { pose == .walk }
        var mallet = false
        var carries: Bool { mallet && pose != .picture }
        var motion: HumanMove {
            if carries { return walking ? .carryWalk : .shoulderCarry }
            return walking ? .walk : .idle
        }
        var angle = 30
        var step = 3
        var height = FigureReference.defaultHeight
        var head = 0.135
        var legs = 0.5
        var width = 1.0
        var muscleTone = 0.55
        var preset: FaceShape.Preset? = .classic
        var landmarks: FaceLandmarks?
        var face: FaceShape {
            let base = preset?.face ?? FaceShape(.natural)
            return (try? landmarks?.fitted(to: base)) ?? base
        }
        var expression = FaceLook.calm
        var intensity = 0.65
        var activeExpression: FaceLook { preset == nil || intensity == 0 ? .calm : expression }
        var strength: Double { activeExpression == .calm ? 0 : intensity }
        var portrait = false
        var hair = LayeredCut.layered
        var wardrobe: NewFigure.Wardrobe?
        var bareLegs = false
        var skirt: NewFigure.Skirt?
        var colors = [CharacterBody.Part: SIMD3<Double>]()

        var geometry: Self {
            var copy = self
            copy.step = 0
            copy.angle = 0
            copy.portrait = false
            copy.expression = .calm
            copy.intensity = 0
            copy.pose = .stand
            copy.mallet = false
            copy.hands = .init()
            copy.corrections = [:]
            return copy
        }

        var rig: Self {
            var copy = geometry
            copy.colors = [:]
            if copy.preset != nil { copy.preset = .classic; copy.landmarks = nil }
            return copy
        }
    }
    private(set) var source: Source
    let draft: VeyraDraft?
    var name: String
    var look = Look()
    private(set) var beforeAlice: Look?
    var playing = false
    var picking: CharacterBody.Part?

    func pickColor(at point: SIMD2<Double>) {
        guard !building, let part = picking, let color = fit?.color(at: point) else { return }
        look.colors[part] = color
        picking = nil
    }


    func toggleAlice() {
        guard fit != nil, !building else { return }
        playing = false
        picking = nil
        if let previous = beforeAlice {
            look = previous
            beforeAlice = nil
            return
        }
        beforeAlice = look
        // Try the illustrated proportions without losing the original fit.
        var next = look
        next.head = 0.124
        next.legs = 0.60
        next.landmarks = nil
        next.preset = .atelier
        next.expression = .smirk
        next.intensity = 0.32
        next.hair = .ribbonBraids
        next.wardrobe = nil
        next.skirt = .storybook
        next.bareLegs = true
        next.mallet = true
        next.angle = 0
        next.portrait = false
        next.pose = .stand
        next.hands = .init(left: .hip, right: .hold)
        next.colors[.top] = [0.162, 0.009, 0.024]
        next.colors[.bottom] = [0.888, 0.624, 0.418]
        next.colors[.shoes] = [0.082, 0.025, 0.016]
        next.colors[.eyes] = [0.246, 0.485, 0.631]
        next.colors[.lips] = [0.38, 0.01, 0.027]
        next.colors[.hair] = [0.604, 0.25, 0.07]
        look = next
    }

    var keepPicture = true
    private(set) var fit: FigureReference?
    private(set) var resource: PolyCore.ImageResource?
    private(set) var illustration: NSImage?
    private(set) var sheet: FigureReference.Turnaround?
    private(set) var panels: [NSImage?] = []
    var original: NSImage? {
        guard picking == nil, !look.portrait, look.pose != .picture,
              let i = FigureReference.Turnaround.angles.firstIndex(of: look.angle),
              panels.indices.contains(i) else { return illustration }
        return panels[i] ?? illustration
    }
    private(set) var preview: CGImage?
    private(set) var showing: Look?
    private(set) var building = false
    var error: String?
    @ObservationIgnored private let previewer = FigurePreview()

    init(source: Source) {
        self.source = source
        if case .veyra = source { draft = VeyraDraft() } else { draft = nil }
        switch source {
        case .veyra: name = "Character"
        case .file(let url): name = String(url.deletingPathExtension().lastPathComponent.prefix(40))
        case .reference(let picture, _): name = String(picture.name.prefix(40))
        }
    }

    func generate() async {
        guard case .veyra = source, let draft, !draft.running else { return }
        draft.running = true
        defer { draft.running = false }
        error = nil
        do {
            let url = try await draft.generate()
            try Task.checkCancellation()
            await read(from: .file(url))
            guard fit != nil, !Task.isCancelled else { return }
            if draft.isAlice && !draft.turnaround {
                name = "Alice"
                toggleAlice()
            } else if fit?.pose != nil {
                look.pose = .picture
            }
            source = .file(url)
        } catch is CancellationError {
            self.error = nil
        } catch { self.error = error.localizedDescription }
    }

    func read() async { await read(from: source) }

    private func read(from source: Source) async {
        guard fit == nil else { return }
        do {
            let generatedSheet = draft?.turnaround == true
            let (image, result, views) = try await Task.detached(priority: .userInitiated) {
                let image: PolyCore.ImageResource
                switch source {
                case .veyra: throw CancellationError()
                case .file(let url): image = try ReferenceImageFile.load(from: url)
                case .reference(_, let original): image = original
                }
                if generatedSheet || (image.width > image.height && image.width >= 512) {
                    do {
                        let sheet = try FigureReference.turnaround(image)
                        return (sheet.views[0],sheet.fitted,Optional(sheet))
                    } catch {
                        if generatedSheet || Task.isCancelled { throw error }
                    }
                }
                return (image, try FigureReference.read(image),nil)
            }.value
            try Task.checkCancellation()
            resource = image
            sheet = views
            panels = views?.views.map { NSImage(data: $0.encodedBytes) } ?? []
            look.width = result.width
            if views != nil { look.angle = 0 }
            illustration = NSImage(data: image.encodedBytes)
            look.colors = result.colors
            look.head = result.head
            look.legs = result.legs
            fit = result
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func body(_ fit: FigureReference) -> CharacterBody {
        var body = CharacterBody(.realistic, height: look.height, head: look.head, legs: look.legs,
                                 width: look.width, detail: .medium, face: look.face, colors: look.colors)
        body.bareLegs = look.bareLegs
        body.muscleTone = look.muscleTone
        return body
    }

    func move(_ mark: FigureReference.Mark, to point: SIMD2<Double>) {
        guard !building, look.pose == .picture, let fit else { return }
        var next = look.corrections
        next[mark] = point
        guard fit.pose(moving: next) != nil else { return }
        // A hip pose owns that arm. Dragging it takes the wrist back
        // under the artist's control without changing the other hand.
        if mark == .leftWrist || mark == .leftElbow {
            if look.hands.left == .hip { look.hands.left = nil }
        } else if look.hands.right == .hip { look.hands.right = nil }
        look.corrections = next
    }

    func draw() async {
        guard let fit, look != showing else { return }
        let selection = look, body = body(fit)
        error = nil
        do {
            if showing?.geometry != selection.geometry {
                try await Task.sleep(for: .milliseconds(180))
            } else if selection.strength != showing?.strength ||
                        (selection.pose == .picture && selection.corrections != showing?.corrections) {
                try await Task.sleep(for: .milliseconds(70))
            }
            let picture = try await previewer.draw(selection, body: body, picture: fit.pose(moving: selection.corrections))
            guard !Task.isCancelled, selection == look else { return }
            preview = picture
            showing = selection
            if picture == nil { error = "Could not draw the preview." }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    func add(to editor: DocumentEditorState) async {
        guard let fit, let image = resource, picking == nil, !building, !title.isEmpty, editor.personMayEdit() else { return }
        playing = false
        building = true
        defer { building = false }
        let scene = editor.committedSnapshot, label = editor.uniqueObjectName(title), id = ObjectID()
        let body = body(fit), place = editor.freePlace(height: look.height), hair = look.hair, skirt = look.skirt
        let first = scene.clips.isEmpty
        let mallet = look.mallet, wardrobe = look.wardrobe
        let expression = look.activeExpression, intensity = look.strength
        let picturePose = look.pose == .picture || mallet ? fit.pose(moving: look.corrections) : nil
        let hands = picturePose != nil ? look.hands : .init()
        do {
            var picture: DocumentCommand?
            if case .file = source, keepPicture {
                let h = body.height/fit.span
                let size = ReferencePicture.size(imageWidth: image.width, imageHeight: image.height, height: h)
                let position = place + SIMD3(-size.x/2 - body.height*0.61, (fit.sole-0.5)*h, -0.25)
                let reference = ReferencePicture(name: String(label.prefix(40)), imageID: image.id, position: position,
                                                 size: size, opacity: 0.9, isLocked: true)
                var references = [(reference,image)]
                var x = position.x - size.x/2
                for view in sheet?.views.dropFirst() ?? [] {
                    let panel = ReferencePicture.size(imageWidth: view.width, imageHeight: view.height, height: h)
                    let name = String(label.prefix(32)) + " " + view.name
                    x -= 0.05 + panel.x/2
                    references.append((ReferencePicture(name:name,imageID:view.id,
                        position:SIMD3(x,position.y,position.z),size:panel,opacity:0.9,isLocked:true),view))
                    x -= panel.x/2
                }
                picture = try ReferencePicture.add(references, in: scene)
            }
            let made = try await Task.detached(priority: .userInitiated) {
                try NewFigure.add(body, name: label, objectID: id, at: place, hair: hair, skirt: skirt, wardrobe: wardrobe,
                                  picturePose: picturePose, pictureHands: hands, mallet: mallet,
                                  expression: expression, intensity: intensity, to: scene)
            }.value
            guard !Task.isCancelled, editor.figureReference === self, editor.personMayEdit() else { return }
            var activate: DocumentCommand?
            if first, let clip = (look.pose == .picture ? made.pictureClipID : nil) ?? made.moves.first(where: { $0.motion.move == look.motion })?.clipID {
                var settings = scene.renderSettings
                settings.activeClipID = clip
                activate = .updateRenderSettings(settings)
            }
            let commands: [DocumentCommand] = [.requireRevision(documentID: scene.documentID, revision: scene.revision),
                                                made.command, activate, picture, .selectObjects(ids: [id])].compactMap { $0 }
            guard editor.commit(.batch(commands: commands, label: "Add Character from Picture")) else {
                error = "Could not add the figure. Check the document and try again."
                return
            }
            editor.references.deselect()
            if editor.shadingMode == .solid { editor.shadingMode = .materialPreview; editor.reevaluateScene() }
            editor.frameSelection()
            editor.figureReference = nil
            if first, look.pose != .picture, !editor.isPlaying { editor.startPlayback() }
        } catch { self.error = error.localizedDescription }
    }
}

/// A camera turn or a timeline scrub needs a new view of the same rig.
/// Keep one view per pose and one angle of the walk while the sheet is open.
private actor FigurePreview {
    typealias Look = FigureReferenceSession.Look
    private let artist = PictureArtist()
    private var geometry: Look?
    private enum ViewPose: Hashable {
        case stand, picture, walk, carry, march

        init(_ look: Look) {
            switch look.pose {
            case .picture: self = .picture
            case .stand: self = look.carries ? .carry : .stand
            case .walk: self = look.carries ? .march : .walk
            }
        }
    }
    private var scenes: [ViewPose: DocumentSnapshot] = [:]
    private var angle: Int?
    private var portrait = false
    private var expression = FaceLook.calm
    private var strength = 0.0
    private var match: PicturePose?
    private var hands = NewFigure.PictureHands()
    private var measure: BodyMeasure?
    private var frames: [ViewPose: [Int: CGImage]] = [:]

    /// These temporary scenes contain one generated character. Repaint its
    /// sources and let the reducer follow the links for brows, roots and shine.
    /// No document materials or user-edited names enter this cache.
    private func recolored(_ scene: DocumentSnapshot, body: CharacterBody) throws -> DocumentSnapshot {
        var commands = [DocumentCommand]()
        let story = geometry?.skirt == .storybook
        func tint(_ id: MaterialID?, _ color: SIMD3<Double>?) {
            guard let id, let color, var material = scene.materials[id],
                  material.colorLink == nil, material.baseColorFactor != SIMD4(color, 1) else { return }
            material.baseColorFactor = SIMD4(color, 1)
            commands.append(.updateMaterial(material: material))
        }
        for object in scene.objects.values {
            guard let slots = object.kind.meshData?.materialSlots else { continue }
            if object.hair != nil {
                tint(slots.first ?? nil, body.colors[.hair])
            } else if let cloth = object.ruffle {
                tint(slots.first ?? nil, body.colors[story && cloth.over > 0 ? .top : .bottom])
            } else if var garment = object.garment {
                if garment.shirtShape == .blouse, let dress = body.colors[.bottom] {
                    garment = NewFigure.storybookBlouse(dressColor: dress)
                } else if garment.kind == .boots || garment.kind == .gloves {
                    garment.color = body.colors[.shoes] ?? garment.color
                } else {
                    continue
                }
                for (id, dye) in zip(slots, garment.tints) { tint(id, dye.color) }
            } else {
                // characterCommand names each material with the body and part.
                // Natural and illustrated faces have different slot orders.
                for id in slots.compactMap({ $0 }) {
                    guard let name = scene.materials[id]?.name,
                          let part = CharacterBody.Part.allCases.first(where: { name == "\(object.name) \($0.title)" }) else { continue }
                    tint(id, body.colors[story && part == .top ? .bottom : part])
                }
            }
        }
        guard !commands.isEmpty else { return scene }
        let change = DocumentCommand.batch(commands: commands, label: "Preview Colors")
        return try DocumentReducer.apply(command: change, to: scene, selection: .init()).get().snapshot
    }

    /// Follow the head when a stance lowers or tips it. Frame zero keeps
    /// the portrait camera steady for every step of a walk.
    private func portraitBounds(_ scene: DocumentSnapshot, body: CharacterBody) -> BoundingBox3d {
        let height = body.height * body.head
        var center = SIMD3(0, body.height - 0.54 * height, 0)
        if let rig = scene.skeletons.values.first, let bones = try? HumanBones(rig),
           let rest = rig.restWorldMatrices()[bones.head] {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: scene.renderSettings.activeClipID, frame: 0).pose
            let skeleton = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, inOwnSpace: true)
            if let moved = skeleton.jointWorldMatrices[bones.head] {
                center = (moved * rest.inverse).transformPoint(center)
            }
        }
        center.y -= 0.30 * height
        let radius = SIMD3(0.62, 0.98, 0.5) * height
        return BoundingBox3d(min: center - radius, max: center + radius)
    }

    func draw(_ look: Look, body: CharacterBody, picture: PicturePose?) async throws -> CGImage? {
        try Task.checkCancellation()
        if geometry != look.geometry {
            if geometry?.rig == look.rig {
                // The same face mesh and ID appear in all cached poses.
                // Compute vertex changes once and leave the fitted clothes,
                // hair and the hand contact solution alone.
                var change: DocumentCommand?
                if geometry?.face != look.face, let base = scenes[.stand],
                   let figure = base.objects.values.first(where: { $0.figure != nil }) {
                    change = try base.faceCommand(look.face, on: figure.id)
                }
                let repaint = geometry?.colors != look.colors
                scenes = try scenes.mapValues { scene in
                    var next = scene
                    if let change {
                        next = try DocumentReducer.apply(command: change, to: scene, selection: .init()).get().snapshot
                    }
                    return repaint ? try recolored(next, body: body) : next
                }
            } else {
                measure = nil
                scenes.removeAll()
            }
            geometry = look.geometry
            frames.removeAll()
        }
        if match != picture || hands != look.hands {
            match = picture
            hands = look.hands
            scenes[.picture] = nil
            frames[.picture] = nil
        }
        if angle != look.angle || portrait != look.portrait || expression != look.activeExpression || strength != look.strength {
            expression = look.activeExpression
            strength = look.strength
            portrait = look.portrait
            angle = look.angle
            frames.removeAll()
        }
        let key = ViewPose(look)
        let index = look.walking ? look.step : 0
        if let frame = frames[key]?[index] { return frame }

        // Keep a clean base even when the user changes the haircut
        // in Picture mode. A drag then only needs to solve one key.
        if scenes[.stand] == nil {
            let base = DocumentSnapshot.makeEmpty(name: "Preview")
            let moves: [HumanMove] = look.preset != nil ? [] : [.idle]
            let made = try NewFigure.add(body, name: "Preview", expressions: look.preset != nil, blinks: false,
                                         moves: .init(moves: moves), hair: look.hair, skirt: look.skirt, wardrobe: look.wardrobe, to: base)
            var result = try DocumentReducer.apply(command: made.command, to: base, selection: .init()).get().snapshot
            result.renderSettings.activeClipID = made.moves.first?.clipID
            scenes[.stand] = result
        }
        let scene: DocumentSnapshot
        if let cached = scenes[key] {
            scene = cached
        } else {
            guard let standing = scenes[.stand], let id = standing.skeletons.keys.first else { return nil }
            var result = standing
            if look.pose == .picture {
                guard let picture, let rig = standing.skeletons[id] else { return nil }
                if look.hands == .init() {
                    // The ordinary drag needs no tracks or undo history.
                    let bones = try HumanBones(rig)
                    let size = measure ?? BodyMeasure(bones, in: standing)
                    measure = size
                    let change = try picture.change(bones, height: body.height, size: size)
                    result.skeletons[id] = rig.applying(change)
                    result.renderSettings.activeClipID = nil
                } else {
                    let keyed = try look.hands.addingPose(picture, to: standing, skeletonID: id, height: body.height, name: "Preview")
                    result = keyed.snapshot
                    result.renderSettings.activeClipID = keyed.clipID
                }
            } else {
                let walk = try standing.humanMovesCommand(.init(moves: [look.motion]), skeletonID: id, name: "Preview")
                let command = try HairMotion.adding(to: walk.command, of: id, in: standing)
                result = try DocumentReducer.apply(command: command, to: standing, selection: .init()).get().snapshot
                if look.carries {
                    result = try CarryMotion.withMallet(for: id, moves: walk.moves, name: "Preview", height: body.height, in: result)
                }
                result.renderSettings.activeClipID = walk.moves.first?.clipID
            }
            scene = result
            scenes[key] = result
        }
        try Task.checkCancellation()
        let clip = scene.renderSettings.activeClipID.flatMap { scene.clips[$0] }
        let sample = look.walking ? look.step * (clip?.endFrame ?? 0) / 24 : 0
        let crop = look.portrait ? portraitBounds(scene, body: body) : nil
        let frame = try await artist.draw(.filling({
            try Task.checkCancellation()
            // Keep the cached poses neutral so that changing the look never
            // accumulates deformations or rebuilds the hair and clothing.
            guard look.activeExpression != .calm else { return scene }
            guard let id = scene.objects.values.first(where: { $0.figure != nil })?.id else {
                throw PolyCoreError.invalidOperation("Could not find the preview face.")
            }
            let change = try scene.faceLookCommand(look.activeExpression, amount: look.strength, on: id)
            return try DocumentReducer.apply(command: change, to: scene, selection: .init()).get().snapshot
        }, aspect: 0.64, frame: sample, azimuth: Double(look.angle), region: crop), side: 760)
        if geometry == look.geometry, angle == look.angle, portrait == look.portrait,
           expression == look.activeExpression, strength == look.strength,
           look.pose != .picture || (picture == match && look.hands == hands) {
            frames[key, default: [:]][index] = frame
        }
        return frame
    }
}

struct FigureReferenceSheet: View {
    let editor: DocumentEditorState
    @Bindable var session: FigureReferenceSession
    @Environment(\.studioColors) private var colors

    var body: some View {
        if case .veyra = session.source, let draft = session.draft {
            VeyraPrompt(editor: editor, session: session, draft: draft)
        } else {
            fitting
        }
    }

    private var fitting: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Character from Picture").font(.title2.weight(.semibold))
                Spacer()
                if session.fit != nil {
                    Button(session.beforeAlice == nil ? "Try Alice" : "Restore my look",
                           systemImage: session.beforeAlice == nil ? "sparkles" : "arrow.uturn.backward") {
                        session.toggleAlice()
                    }
                    .disabled(session.building)
                    .help("Try ribbon braids, a storybook dress and a fitted mallet. Restore returns to all your earlier settings.")
                    .accessibilityIdentifier("macpoly.figureReference.alice")
                    Button(session.look.portrait ? "Full figure" : "Compare faces",
                           systemImage: session.look.portrait ? "person" : "person.crop.square") {
                        session.picking = nil
                        session.look.portrait.toggle()
                    }
                    .disabled(session.building)
                    .accessibilityIdentifier("macpoly.figureReference.portrait")
                }
            }
            if let part = session.picking {
                Label("Click the original to set \(swatchTitle(part)). Drag to check a color first. Press Esc to cancel.", systemImage: "eyedropper")
                    .foregroundStyle(Color.accentColor)
            } else {
                if let sheet = session.sheet {
                    let views = sheet.contributing.map { FigureReference.Turnaround.titles[$0] }.joined(separator: ", ")
                    Text("Fit from " + views + (sheet.estimatedHips ? " · Hip height estimated from the silhouette. Check Legs." : ""))
                        .foregroundStyle(.secondary)
                } else {
                    Text("Adjust proportions and colors alongside your picture. Turn the preview to inspect the fit.")
                        .foregroundStyle(.secondary)
                }
            }
            if session.fit != nil {
                HStack(alignment: .top, spacing: 14) {
                    card("Original") {
                        if let image = session.original {
                            if session.look.portrait, let fit = session.fit,
                               let left = fit.marks[.leftEye], let right = fit.marks[.rightEye] {
                                portrait(image, eyes: (left + right) / 2, head: fit.span * fit.head)
                            } else {
                                Image(nsImage: image).resizable().scaledToFit()
                                    .overlay {
                                        if session.picking != nil {
                                            PictureSampler(session: session)
                                        } else if session.look.pose == .picture, let fit = session.fit {
                                            ArmHandles(session: session, fit: fit).disabled(session.building)
                                        }
                                    }
                            }
                        }
                    }
                    card("3D preview") {
                        if let image = session.preview {
                            Image(decorative: image, scale: 2).resizable().scaledToFit()
                        }
                        if (session.showing?.portrait != session.look.portrait || session.showing?.geometry != session.look.geometry || session.showing?.pose != session.look.pose ||
                            session.showing?.carries != session.look.carries ||
                            (session.look.pose == .picture && session.showing?.hands != session.look.hands)) && session.error == nil {
                            ProgressView().controlSize(.small).padding(10).background(.regularMaterial, in: Circle())
                        }
                    }
                    ScrollView { settings.padding(.trailing, 6) }.frame(width: 246, height: 392).disabled(session.building)
                }.task(id: session.look) { await session.draw() }
                previewControls.disabled(session.building)
                if session.look.portrait && session.look.preset != nil {
                    expressionControls.disabled(session.building)
                }
                if session.look.pose == .picture { pictureHands.disabled(session.building) }
            } else if session.error == nil {
                ProgressView("Reading the figure on this Mac…").frame(maxWidth: .infinity, minHeight: 200)
            }
            if let error = session.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                if let folder = session.draft?.folder {
                    Button("Show artwork", systemImage: "folder") { NSWorkspace.shared.open(folder) }
                }
                if session.building { ProgressView().controlSize(.small); Text("Preparing bones and moves…") }
                Spacer()
                Button(session.picking == nil ? "Cancel" : "Cancel Sample") {
                    if session.picking != nil { session.picking = nil } else { editor.figureReference = nil }
                }
                    .keyboardShortcut(.cancelAction).disabled(session.building)
                Button("Add Character") { Task { await session.add(to: editor) } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(session.fit == nil || session.title.isEmpty || session.building || session.picking != nil)
                    .accessibilityIdentifier("macpoly.figureReference.add")
            }
        }
        .padding(22).frame(width: 810)
        .background(colors.window)
        .interactiveDismissDisabled(session.building)
        .task { await session.read() }
    }

    /// The detected eyes are the midpoint of the head estimate. Show
    /// roughly two head heights on each side of the comparison.
    private func portrait(_ image: NSImage, eyes: SIMD2<Double>, head: Double) -> some View {
        GeometryReader { tile in
            let height = tile.size.height / (2.28 * head)
            let width = height * image.size.width / image.size.height
            let x = min(width - tile.size.width / 2, max(tile.size.width / 2, width * eyes.x))
            let y = min(height - tile.size.height / 2, max(tile.size.height / 2, height * (eyes.y + 0.30 * head)))
            let origin = CGPoint(x: tile.size.width / 2 - x, y: tile.size.height / 2 - y)
            Image(nsImage: image).resizable().frame(width: width, height: height)
                .offset(x: origin.x, y: origin.y)
            if session.picking != nil {
                PictureSampler(session: session, imageBounds: CGRect(origin: origin, size: CGSize(width: width, height: height)))
            }
        }
    }

    private func card<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.headline)
            ZStack { Color.primary.opacity(0.045); content() }
                .frame(width: 236, height: 367).clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.09)))
        }
    }

    private var previewControls: some View {
        HStack(spacing: 14) {
            Picker("View", selection: $session.look.angle) {
                Text("Front").tag(0)
                Text("¾").tag(session.sheet == nil ? 30 : 135)
                Text("Side").tag(90)
                Text("Back").tag(180)
            }.pickerStyle(.segmented).frame(width: 236)
            Picker("Pose", selection: $session.look.pose) {
                Text(session.look.mallet ? "Carry" : "Stand").tag(FigureReferenceSession.Look.Pose.stand)
                if session.fit?.pose != nil { Text("Picture").tag(FigureReferenceSession.Look.Pose.picture) }
                Text("Walk").tag(FigureReferenceSession.Look.Pose.walk)
            }.pickerStyle(.segmented).frame(width: 236)
                .onChange(of: session.look.pose) { _, _ in session.playing = false }
            if session.look.pose == .picture {
                HStack {
                    if session.look.portrait {
                        Button("Show arm handles") { session.look.portrait = false }.controlSize(.small)
                    } else {
                        Text("Drag elbows and wrists").font(.callout)
                    }
                    Button("Reset") { session.look.corrections = [:] }
                        .controlSize(.small).disabled(session.look.corrections.isEmpty)
                        .help("Reset arm positions from the picture")
                }.frame(width: 236)
            } else if session.look.walking {
                HStack {
                    Button(session.playing ? "Pause" : "Play", systemImage: session.playing ? "pause.fill" : "play.fill") {
                        session.playing.toggle()
                    }.labelStyle(.iconOnly).help(session.playing ? "Pause walk" : "Play walk")
                    Slider(value: Binding(get: { Double(session.look.step) }, set: {
                        session.playing = false
                        session.look.step = Int($0.rounded())
                    }), in: 0...23, step: 1).accessibilityLabel("Walk cycle")
                }.frame(width: 236)
                .task(id: session.playing) {
                    while session.playing && !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(65))
                        if !Task.isCancelled, session.playing, session.showing == session.look {
                            session.look.step = (session.look.step + 1) % 24
                        }
                    }
                }
            }
        }
    }

    private var expressionControls: some View {
        HStack(spacing: 14) {
            Picker("Expression", selection: $session.look.expression) {
                ForEach(FaceLook.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).frame(width: 310)
            .onChange(of: session.look.expression) { _, look in
                session.playing = false
                if look != .calm && session.look.intensity == 0 { session.look.intensity = 0.65 }
            }
            if session.look.expression != .calm {
                Slider(value: $session.look.intensity, in: 0...1, step: 0.01) {
                    Text("Strength")
                } onEditingChanged: { editing in
                    if editing { session.playing = false }
                }
                Text(session.look.intensity, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit().frame(width: 48, alignment: .trailing)
            }
            Spacer(minLength: 0)
        }
    }

    private var pictureHands: some View {
        HStack(spacing: 14) {
            // In a front view the figure's right hand is on screen left.
            hand("Right hand", $session.look.hands.right)
            hand("Left hand", $session.look.hands.left)
            HStack {
                Button("Swap hands", systemImage: "arrow.left.arrow.right") {
                    let hands = session.look.hands
                    session.look.hands = .init(left: hands.right, right: hands.left)
                }.disabled(session.look.hands.left == session.look.hands.right)
                Button("Clear") { session.look.hands = .init() }
                    .disabled(session.look.hands == .init())
                    .help("Clear both hand poses and keep the arm marks")
            }.frame(width: 236)
        }
    }

    private func hand(_ label: String, _ pose: Binding<HandPose.Ready?>) -> some View {
        Picker(label, selection: pose) {
            Text("Default").tag(HandPose.Ready?.none)
            ForEach(HandPose.Ready.allCases, id: \.self) { choice in
                Text(choice.title).tag(Optional(choice))
            }
        }
        .frame(width: 236)
        .help("On the Hip positions the whole arm. Drag its wrist to release it. Holding curls the fingers around an empty space.")
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Figure").font(.headline)
            TextField("Name", text: $session.name).accessibilityLabel("Character name")
            Picker("Face", selection: $session.look.preset) {
                Text("Natural").tag(FaceShape.Preset?.none)
                ForEach(FaceShape.Preset.allCases) { preset in
                    Text("Anime · " + preset.title).tag(Optional(preset))
                }
            }
            .help(session.look.preset?.help ?? "Natural proportions")
            .accessibilityIdentifier("macpoly.figureReference.face")
            PortraitFitButton(session: session)
            if session.look.preset != nil {
                Picker("Hair", selection: $session.look.hair) {
                    Text("Layered").tag(LayeredCut.layered)
                    Text("Twin braids").tag(LayeredCut.twinBraids)
                    Text("Ribbon braids").tag(LayeredCut.ribbonBraids)
                    Text("Flowing").tag(LayeredCut.flowing)
                    Text("High ponytail").tag(LayeredCut.highPonytail)
                }
            }
            HStack {
                Text("Height")
                Spacer()
                Text("\(session.look.height, specifier: "%.2f") m").monospacedDigit()
                Stepper("Height", value: $session.look.height, in: 1.2...2.4, step: 0.01).labelsHidden()
            }
            HStack {
                Text("Head")
                Slider(value: $session.look.head, in: 0.10...min(0.23, 0.779 - session.look.legs))
                    .accessibilityLabel("Head size")
                Text(session.look.head.formatted(.percent.precision(.fractionLength(1)))).monospacedDigit()
            }
            HStack {
                Text("Legs")
                Slider(value: $session.look.legs, in: 0.25...min(0.60, 0.779 - session.look.head))
                    .accessibilityLabel("Leg length")
                    .help("Height from the floor to the hip as a share of total height")
                Text(session.look.legs.formatted(.percent.precision(.fractionLength(1)))).monospacedDigit()
            }
            HStack {
                Text("Build")
                Slider(value: $session.look.width, in: 0.60...1.8).accessibilityLabel("Body width")
                Text(session.look.width.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
            }
            HStack {
                Text("Muscle tone")
                Slider(value: $session.look.muscleTone, in: 0...1).accessibilityLabel("Muscle tone")
                Text(session.look.muscleTone.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
            }
            // Apply this default only to a new picker choice. Restoring
            // a previous look must preserve the user's Bare legs override.
            Picker("Outfit", selection: Binding(get: { session.look.skirt }, set: { value in
                if value == .storybook, session.look.skirt != value { session.look.bareLegs = true }
                session.look.skirt = value
            })) {
                Text("Base").tag(NewFigure.Skirt?.none)
                Text("Tiered skirt").tag(NewFigure.Skirt?.some(.layeredSkirt))
                Text("Card skirt").tag(NewFigure.Skirt?.some(.cardSkirt))
                Text("Storybook dress").tag(NewFigure.Skirt?.some(.storybook))
            }
            .help("Storybook adds a collar, sleeves, bodice, belt, layered skirt, gloves and laced boots.")
            PictureWardrobeButton(session: session)
            HStack(spacing: 16) {
                Toggle("Bare legs", isOn: $session.look.bareLegs)
                Toggle("Mallet", isOn: $session.look.mallet)
                    .help("Carry and Walk fit the mallet to the right hand. Picture keeps both hands free.")
            }
            Divider()
            HStack {
                Text("Colors").font(.headline)
                Spacer()
                Menu {
                    ForEach(palette, id: \.self) { part in
                        Button(swatchTitle(part)) {
                            session.playing = false
                            session.picking = part
                        }
                    }
                } label: {
                    Label("Sample", systemImage: "eyedropper")
                }
                .fixedSize().controlSize(.small)
                .accessibilityIdentifier("macpoly.figureReference.sample")
                .help("Choose a color to take from the original picture.")
                Button("Reset") {
                    session.picking = nil
                    for part in palette { session.look.colors[part] = session.fit?.colors[part] }
                }.controlSize(.small).help("Restore the colors shown here")
            }
            HStack(spacing: 6) {
                ForEach(palette, id: \.self) { part in
                    VStack {
                        let title = swatchTitle(part)
                        ColorPicker(title, selection: swatch(part), supportsOpacity: false).labelsHidden()
                        Text(title).font(.caption).foregroundStyle(.secondary)
                    }.frame(width: session.look.portrait ? 54 : 41)
                }
            }
            if case .file = session.source { Toggle("Keep reference in project", isOn: $session.keepPicture) }
            Text(motionSummary)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var motionSummary: String {
        if session.look.mallet {
            return session.fit?.pose == nil ? "Seven moves including Carry and Carry Walk." :
                "Seven moves plus Picture Pose. Edit with Pose Bones."
        }
        return session.look.pose == .picture ? "Adds Picture Pose and five moves. Edit with Pose Bones." :
            "Five moves included. Use Pose Bones to change the stance."
    }

    private var palette: [CharacterBody.Part] {
        session.look.portrait ? [.skin, .hair, .eyes, .lips] : [.skin, .hair, .top, .bottom, .shoes]
    }

    private func swatchTitle(_ part: CharacterBody.Part) -> String {
        if session.look.skirt == .storybook {
            switch part {
            case .top: return "Train"
            case .bottom: return "Dress"
            case .shoes: return "Leather"
            default: break
            }
        }
        return part == .bottom && session.look.skirt != nil ? "Skirt" : part.title
    }

    private func swatch(_ part: CharacterBody.Part) -> Binding<Color> {
        Binding {
            let rgb = session.look.colors[part] ?? CharacterBody(detail: .medium, face: session.look.face, colors: session.look.colors).colors[part] ?? .zero
            return Color(.sRGBLinear, red: rgb.x, green: rgb.y, blue: rgb.z)
        } set: { value in
            let c = value.resolve(in: .init())
            session.look.colors[part] = simd_clamp(SIMD3(Double(c.linearRed), Double(c.linearGreen), Double(c.linearBlue)), .zero, .one)
        }
    }
}

/// Both views sample the original bitmap. Limit the hit area to the card
/// even when the portrait has been enlarged beyond it.
private struct PictureSampler: View {
    let session: FigureReferenceSession
    var imageBounds: CGRect?
    @State private var cursor: CGPoint?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let tile = CGRect(origin: .zero, size: size)
            let source = imageBounds ?? tile
            let point: (CGPoint) -> SIMD2<Double> = { p in
                [(p.x - source.minX) / max(1, source.width), (p.y - source.minY) / max(1, source.height)]
            }
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let p) = phase { cursor = p } else { cursor = nil }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { cursor = $0.location }
                    .onEnded {
                        cursor = nil
                        if tile.contains($0.location) { session.pickColor(at: point($0.location)) }
                    })
            if let cursor {
                let sample = session.fit?.color(at: point(cursor))
                let color = sample.map { Color(.sRGBLinear, red: $0.x, green: $0.y, blue: $0.z) }
                Circle()
                    .fill(color ?? .clear)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    .overlay { if color == nil { Image(systemName: "nosign").foregroundStyle(.white) } }
                    .frame(width: 30, height: 30)
                    .shadow(radius: 3)
                    .position(x: max(18, min(size.width - 18, cursor.x)), y: cursor.y < 44 ? cursor.y + 32 : cursor.y - 26)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The overlay gets the aspect-fitted image bounds, excluding any padding.
/// Coordinates stay normalized to the original, independent of Retina scale.
private struct ArmHandles: View {
    let session: FigureReferenceSession
    let fit: FigureReference

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ForEach(FigureReference.Mark.armHandles, id: \.self) { mark in
                if let point = session.look.corrections[mark] ?? fit.marks[mark] {
                    Circle()
                        .fill(session.look.corrections[mark] == nil ? Color.black.opacity(0.45) : Color.accentColor)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                        .frame(width: 11, height: 11)
                        .shadow(color: .black, radius: 1)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("figureReference"))
                            .onChanged { drag in
                                guard size.width > 0, size.height > 0 else { return }
                                session.move(mark, to: [drag.location.x / size.width, drag.location.y / size.height])
                            })
                        .accessibilityLabel(mark.rawValue)
                        .position(x: point.x * size.width, y: point.y * size.height)
                }
            }
        }.coordinateSpace(name: "figureReference")
    }
}
