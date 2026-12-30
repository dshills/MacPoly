import SwiftUI
import simd
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

private struct StudioFingerHandles: NSViewRepresentable {
    let session: CharacterStudioSession
    let focus: Bool
    func makeNSView(context: Context) -> StudioFingerCanvas { StudioFingerCanvas() }
    func updateNSView(_ view: StudioFingerCanvas, context: Context) {
        view.session = session
        view.pins = session.fingerPins
        view.selected = session.digit
        view.segment = session.segment
        view.only = session.handTrial?.cue.only ?? (focus ? session.digit : nil)
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
    }
}

final class StudioFingerCanvas: NSView {
    struct Handle {
        let digit: HandModel.Finger
        let segment: Int
        let joint, center: NSPoint
    }
    weak var session: CharacterStudioSession?
    var pins = [[SIMD2<Double>]]()
    var selected = HandModel.Finger.index
    var only: HandModel.Finger?
    var segment = 1
    private var drag: (x: CGFloat, scale: CGFloat)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // Stable digit order, independent of selection. A click never moves its
    // own target. Fan crowded joints out on successively larger rings.
    var handles: [Handle] {
        var result = [Handle]()
        for digit in HandModel.Finger.allCases where only == nil || only == digit {
            guard pins.indices.contains(digit.rawValue) else { continue }
            for (i, uv) in pins[digit.rawValue].enumerated() {
                let joint = NSPoint(x: uv.x * bounds.width, y: uv.y * bounds.height)
                let origin = NSPoint(x: max(18, min(bounds.width - 18, joint.x)),
                                     y: max(48, min(bounds.height - 72, joint.y)))
                var center = origin
                for step in 0...192 {
                    let radius = step == 0 ? 0 : 16 + 9 * ((step - 1) / 12)
                    let angle = CGFloat(step) * .pi / 6
                    center = NSPoint(x: origin.x + cos(angle) * CGFloat(radius), y: origin.y + sin(angle) * CGFloat(radius))
                    guard center.y >= 48, center.y <= bounds.height - 72, center.x >= 18, center.x <= bounds.width - 18 else { continue }
                    if result.allSatisfy({ hypot($0.center.x - center.x, $0.center.y - center.y) >= 32 }) { break }
                }
                result.append(Handle(digit: digit, segment: i, joint: joint, center: center))
            }
        }
        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor(srgbRed: 0.37, green: 0.91, blue: 0.79, alpha: 1)
        let ink = NSColor(srgbRed: 0.06, green: 0.1, blue: 0.14, alpha: 1)
        let dots = handles
        func disk(_ p: NSPoint, _ r: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: 2*r, height: 2*r))
        }
        let path = NSBezierPath()
        for (i, dot) in dots.filter({ $0.digit == selected }).enumerated() {
            if i == 0 { path.move(to: dot.joint) } else { path.line(to: dot.joint) }
        }
        ink.setStroke(); path.lineWidth = 4; path.stroke()
        accent.setStroke(); path.lineWidth = 2; path.stroke()
        for dot in dots where dot.joint != dot.center {
            let leader = NSBezierPath()
            leader.move(to: dot.joint)
            leader.line(to: dot.center)
            ink.setStroke(); leader.lineWidth = 3; leader.stroke()
            (dot.digit == selected ? accent : NSColor.white).setStroke()
            leader.lineWidth = 1; leader.stroke()
            ink.setFill(); disk(dot.joint, 3).fill()
        }
        for dot in dots {
            let active = dot.digit == selected
            let hot = active && dot.segment == segment
            let circle = disk(dot.center, active ? 11 : 7)
            (hot ? accent : ink).setFill()
            circle.fill()
            (hot ? ink : active ? accent : NSColor.white).setStroke()
            circle.lineWidth = 1.8; circle.stroke()
            if hot { accent.setStroke(); disk(dot.center, 14).stroke() }
            if active {
                let label = String(dot.segment + 1) as NSString
                let style: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 12),
                                                              .foregroundColor: hot ? ink : accent]
                let size = label.size(withAttributes: style)
                label.draw(at: NSPoint(x: dot.center.x - size.width/2, y: dot.center.y - size.height/2), withAttributes: style)
            }
        }
    }

    override func resetCursorRects() {
        for dot in handles {
            addCursorRect(NSRect(x: dot.center.x - 14, y: dot.center.y - 14, width: 28, height: 28), cursor: .resizeLeftRight)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let hit = handles.first(where: { hypot(p.x - $0.center.x, p.y - $0.center.y) <= 15 }),
              session?.beginBend(hit.digit, segment: hit.segment) == true else { return }
        window?.makeFirstResponder(self)
        drag = (event.locationInWindow.x, event.modifierFlags.contains(.shift) ? 0.25 : 1)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        session?.bend(by: (event.locationInWindow.x - drag.x) * drag.scale)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        finish(false)
    }

    private func finish(_ cancel: Bool) {
        guard drag != nil else { return }
        drag = nil
        session?.endBend(cancel: cancel)
    }
    override func cancelOperation(_ sender: Any?) { finish(true) }
    override func resignFirstResponder() -> Bool { finish(true); return super.resignFirstResponder() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish(true) } else { super.keyDown(with: event) }
    }
}

/// Only load the four preview images here. Opening a full scene happens on demand.
private struct StudioStarterGallery: View {
    @Bindable var session: CharacterStudioSession
    @State private var hovered: StudioStarter?
    private let mint = Color(red: 0.37, green: 0.91, blue: 0.79)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("CHARACTER STUDIO", systemImage: "person.crop.square.stack")
                    .font(.system(size: 12, weight: .semibold)).tracking(1.7).foregroundStyle(mint)
                Spacer()
                Button(session.image == nil ? "Full-body presets" : "Back to draft", systemImage: "figure.stand") {
                    session.choosingPortrait = false
                }
                .accessibilityIdentifier("studio.bodyPresets")
                .disabled(session.loadingPortrait != nil)
                .controlSize(.large)
            }
            Spacer(minLength: 20)
            Text("Start with a portrait")
                .font(.system(size: 34, weight: .semibold, design: .rounded))
            Text("Choose a face to open a new project with editable features, hair and animation.")
                .foregroundStyle(.secondary).font(.system(size: 15)).padding(.top, 6)
            HStack(spacing: 16) {
                ForEach(StudioStarter.featured, id: \.self) { starter in
                    card(starter)
                }
            }
            .padding(.vertical, 26)
            HStack(spacing: 10) {
                if let starter = session.loadingPortrait {
                    ProgressView().controlSize(.small)
                    Text("Opening \(starter.title)…")
                } else if !session.starterError.isEmpty {
                    Label(session.starterError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else {
                    Label("Each portrait opens in its own window. Your current project stays open.", systemImage: "macwindow.on.rectangle")
                }
            }.font(.callout).foregroundStyle(.secondary).frame(minHeight: 32)
            Spacer(minLength: 12)
        }
        .padding(.horizontal, 40).padding(.vertical, 26)
        .frame(maxWidth: 1280, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
    }

    private func card(_ starter: StudioStarter) -> some View {
        let present = starter.project != nil
        let highlight = hovered == starter || session.loadingPortrait == starter
        return Button {
            Task { await session.newPortrait(starter) }
        } label: {
            VStack(spacing: 0) {
                Color(white: 0.22).aspectRatio(0.8, contentMode: .fit)
                    .overlay {
                        if let url = starter.preview, let image = NSImage(contentsOf: url) {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: "person.crop.square").font(.largeTitle)
                        }
                    }.clipped()
                HStack {
                    Text(starter.title).font(.system(size: 19, weight: .medium))
                    Spacer()
                    if present {
                        Image(systemName: "arrow.up.right").foregroundStyle(highlight ? mint : Color.secondary)
                    } else { Text("Unavailable").font(.caption) }
                }.padding(.horizontal, 16).frame(height: 54)
            }
            .background(Color(white: highlight ? 0.22 : 0.16))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(highlight ? mint : .white.opacity(0.10), lineWidth: highlight ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!present || session.loadingPortrait != nil)
        .accessibilityLabel("New " + starter.title)
        .accessibilityIdentifier("studio.new" + starter.title)
        .onHover { inside in
            if inside { hovered = starter } else if hovered == starter { hovered = nil }
        }
    }
}

struct CharacterStudioView: View {
    @Bindable var session: CharacterStudioSession
    @State private var scenePortrait: StudioScenePortrait?

    init(session: CharacterStudioSession, initialPortrait: StudioScenePortrait? = nil) {
        self.session = session
        _scenePortrait = State(initialValue: initialPortrait)
    }
    @State private var dragStart: Int?
    @State private var group = "Face"
    @State private var facePage = "Front"
    @State private var eyesOpen = false
    @State private var eyeSide = "Linked"
    @State private var layerName = "Fringe"
    @State private var hairPage = "Guides"
    @State private var lockSide = "Linked"
    @State private var handle = "Tip"
    @State private var guide = 0
    @State private var fitSurface = "Fabric"
    private var handPage: String { session.handPage }
    @State private var keyPage = "Gesture"
    @State private var jointPage = "Arms"
    private var digit: HandModel.Finger { session.digit }
    @State private var focusDigit = false
    private var left: Bool { session.leftHand }
    private let accent = Color(red: 0.37, green: 0.91, blue: 0.79)
    private let panel = Color(red: 0.098, green: 0.116, blue: 0.148)
    private var draft: StudioCharacter { session.recipe }
    private typealias Section = CharacterStudioSession.Section

    var body: some View {
        Group {
            if session.choosingPortrait {
                StudioStarterGallery(session: session)
            } else {
                workspace.onAppear { if session.image == nil { session.refresh() } }
            }
        }
        .frame(minWidth: 940, minHeight: 630)
        .background(panel)
        .preferredColorScheme(.dark)
        .tint(accent)
        .disabled(session.busy)
        .sheet(item: $scenePortrait) { StudioScenePortraitView(portrait: $0, owner: session.owner) }
        .onChange(of: draft.face.style) { group = "Face" }
        .onChange(of: draft.layers) { session.chooseCombLayer() }
        .onChange(of: draft.strandHair != nil) { session.combMirror = false }
        .onChange(of: draft.wearsHair) { session.combMirror = false }
        .onChange(of: hairPage) { session.combMirror = false }
        .onChange(of: session.section) { session.combMirror = false }
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            header.disabled(session.previewingKey || session.draggingMarker)
            Divider()
            HStack(spacing: 0) {
                rail.frame(width: 172).disabled(session.hemTrial != nil || session.editingKey || session.checkingPoseClothing || session.draggingMarker)
                Divider()
                stage
                Divider()
                inspector.frame(width: 326).disabled(session.draggingMarker && session.cameraLocked)
            }
            Divider()
            status
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: "person.crop.square.stack").foregroundStyle(accent).font(.title2)
            Text("Character Studio").font(.system(size: 16, weight: .semibold))
            Divider().frame(height: 22)
            Button("Open", systemImage: "folder") { session.open() }
                .accessibilityIdentifier("studio.open")
            Button("Save", systemImage: "square.and.arrow.down") { session.save() }
                .disabled(session.reviewingFit)
                .accessibilityIdentifier("studio.save")
            if session.hasStarters {
                Button("Portraits…") {
                    session.playing = false
                    session.starterError = ""
                    session.choosingPortrait = true
                }
                .disabled(session.reviewingFit || session.editingKey)
                .accessibilityIdentifier("studio.portraits")
                .help("Choose a starting portrait without replacing this draft.")
            }
            if let editor = session.owner?.state, StudioScenePortrait.target(in: editor) != nil {
                Button("Scene portrait…", systemImage: "person.crop.rectangle") {
                    do {
                        let portrait = try StudioScenePortrait(editor)
                        session.playing = false
                        scenePortrait = portrait
                    } catch { session.error = error.localizedDescription }
                }.accessibilityIdentifier("studio.scenePortrait")
                .disabled(session.reviewingFit || session.editingKey)
                .help("Edit the existing figure in the open scene without rebuilding it from a draft.")
            }
            Spacer()
            if let omitted = session.omittedPerformances {
                Text(omitted).font(.callout).lineLimit(1).foregroundStyle(.orange)
                    .help(omitted + ". Select that motion to include its poses in the scene or GLB.")
            }
            Button("Undo", systemImage: "arrow.uturn.backward") { session.undo() }
                .disabled(!session.canUndo).labelStyle(.iconOnly).help("Undo Studio edit")
                .accessibilityIdentifier("studio.undo")
            Button("Redo", systemImage: "arrow.uturn.forward") { session.redo() }
                .disabled(!session.canRedo).labelStyle(.iconOnly).help("Redo Studio edit")
                .accessibilityIdentifier("studio.redo")
            Divider().frame(height: 22)
            Button("Export GLB…", systemImage: "shippingbox") { session.exportGLB() }
                .disabled(session.reviewingFit)
                .accessibilityIdentifier("studio.export")
            Button { session.insert() } label: {
                Label("Add to Scene", systemImage: "plus").fontWeight(.semibold)
                    .foregroundStyle(Color.black.opacity(0.86)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(accent, in: RoundedRectangle(cornerRadius: 8))
            }.disabled(session.reviewingFit).accessibilityIdentifier("studio.insert")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20).frame(height: 58)
    }

    private func heading(_ title: String) -> some View {
        Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.35)
            .foregroundStyle(.secondary)
    }

    private var rail: some View {
        VStack(alignment: .leading, spacing: 5) {
            heading("Character").padding(.bottom, 4)
            TextField("Name", text: session.field(\.name))
                .textFieldStyle(.plain).font(.title2.weight(.medium)).accessibilityLabel("Character name")
            Menu {
                ForEach(StudioCharacter.Preset.allCases) { preset in
                    Button("\(preset.rawValue) · \(StudioCharacter(preset).face.style == .natural ? "Natural" : "Stylized")") {
                        session.choosePreset(preset)
                        group = "Face"
                    }
                }
            } label: { Label("Presets", systemImage: "square.grid.2x2") }
            .padding(.bottom, 8)
            Divider()
            heading("Edit").padding(.vertical, 6)
            ForEach(Section.allCases) { item in
                let chosen = item == session.section
                Button {
                    session.select(item)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).frame(width: 19)
                        Text(item.rawValue)
                        Spacer()
                    }
                    .font(.system(size: 13, weight: chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? accent : .white.opacity(0.77))
                    .padding(.horizontal, 9).frame(height: 32)
                    .background(chosen ? accent.opacity(0.115) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("studio.\(item.rawValue)")
            }
            Spacer(minLength: 6)
            Divider()
            heading("Rig").padding(.vertical, 5)
            stat("Joints", "\(session.joints)")
            stat("Morphs", "\(session.keys)")
            stat("Vertices", session.vertices.formatted())
        }.padding(15)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }.font(.system(size: 12))
    }

    private var stage: some View {
        GeometryReader { g in
            let size = session.editingFingers ? min(g.size.width, g.size.height)
                : session.portrait ? min(g.size.width * 1.36, g.size.height + 16) : min(g.size.width * 1.22, g.size.height - 38)
            ZStack {
                RadialGradient(colors: [Color(red: 0.32, green: 0.40, blue: 0.47), Color(red: 0.115, green: 0.146, blue: 0.19)],
                               center: .init(x: 0.46, y: 0.35), startRadius: 10, endRadius: g.size.height * 0.83)
                if let image = session.image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high)
                        .frame(width: size, height: size).offset(y: 8)
                        .shadow(color: .black.opacity(0.2), radius: 20, y: 12)
                        .accessibilityLabel("Character preview")
                } else if session.error.isEmpty {
                    ProgressView("Building \(draft.name)…")
                }
                if session.editingFigure && session.hemTrial == nil && !session.hideWidthMarkers {
                    StudioBodyMap(session: session, draft: draft, part: session.bodyPart, locks: session.bodyLocks,
                                  readings: session.updating ? [:] : session.bodyDimensions,
                                  dragging: session.draggingBody != nil, projected: session.widthMarkers)
                        .frame(width: size, height: size).offset(y: 8)
                }
                if session.editingFingers {
                    StudioFingerHandles(session: session, focus: focusDigit)
                        .frame(width: size, height: size).offset(y: 8)
                }
                if session.portraitLocked {
                    StudioPortraitHandles(session: session)
                        .frame(width: size, height: size).offset(y: 8)
                }
                if (session.activeRange == nil ? session.fitRegion != nil : session.activeRange?.point != nil) && !session.portrait && !session.updating {
                    Circle().stroke(.black.opacity(0.55), lineWidth: 3).frame(width: 44, height: 44)
                        .overlay(Circle().stroke(accent, lineWidth: 1.5)).offset(y: 8).allowsHitTesting(false)
                }
                VStack {
                    HStack {
                        if let trial = session.hemTrial {
                            Text("\(draft.motion.title) · F\(session.bodySample) · \(trial.after ? "Adjusted" : "Current")")
                                .monospacedDigit().padding(.horizontal, 13).padding(.vertical, 7)
                                .background(.black.opacity(0.55), in: Capsule())
                        } else if session.cameraLocked {
                            Label(session.editingFingers ? (left ? "Left hand" : "Right hand") + " · " + session.fingerView : session.editingFigure ? "Front · Body shape" : session.editingProfile ? "Profile sculpt" : "Front sculpt", systemImage: "lock.fill")
                                .padding(.horizontal, 13).padding(.vertical, 7)
                                .background(.black.opacity(0.5), in: Capsule())
                        } else {
                            Picker("Framing", selection: $session.portrait) {
                                Text(session.armTrial != nil ? "Wrist" : (session.activeRange == nil ? session.focusPoint : session.activeRange?.point) != nil ? "Contact" : (session.inspectionFrame == nil ? "Full body" : "Garment")).tag(false)
                                Text(session.armTrial != nil ? "Full body" : session.showingDepth ? "Torso" : session.poseTimeline ? (session.poseRegion.lowerBody ? "Legs & feet" : "Upper body") : session.section == .hands ? "Hand" : "Portrait").tag(true)
                            }.pickerStyle(.segmented).labelsHidden().frame(width: session.poseTimeline ? 188 : 158)
                                .onChange(of: session.portrait) { session.refresh() }
                            Spacer()
                            Menu("View") {
                                if session.allowsPortraitMaterials {
                                    Toggle("Show portrait materials", isOn: Binding(
                                        get: { session.portraitMaterials },
                                        set: { session.portraitOverride = $0; session.refresh() }
                                    ))
                                    .help("Compare the preview without changing the saved character.")
                                    .accessibilityIdentifier("studio.portraitMaterials")
                                    Divider()
                                }
                                ForEach([0, 45, 90, 180, -90, -45], id: \.self) { value in
                                    Button("\(value)°") { session.angle = value; session.refresh() }
                                }
                            }.fixedSize()
                        }
                    }
                    if let region = session.fitRegion, !session.portrait,
                       let review = session.motionReview, let frame = session.inspectionFrame {
                        let row = (session.showingFit ? review.after : review.before).timeline[frame]
                        let hit = (fitSurface == "Trim" ? row.trim : row.fabric)[region]
                        let gap = hit.map { String(format: "  ·  %.2f mm", $0.gap) } ?? ""
                        Text(region.rawValue + "  ·  " + fitSurface.lowercased() + " gap this frame" + gap)
                            .foregroundStyle(accent).padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.black.opacity(0.6), in: Capsule())
                    }
                    if session.checkingPoseClothing, let piece = session.sourcePiece {
                        Text("\(piece.name) · \(session.showingFit ? "Adjusted" : "Source") · F\(session.clothingFrame)")
                            .monospacedDigit().padding(.horizontal, 14).padding(.vertical, 7)
                            .background(.black.opacity(0.55), in: Capsule())
                    } else if session.poseTimeline && session.timelineReady {
                        Text("\(session.poseRegion.title) · \(draft.motion.title) · F\(session.timelineFrame) · \(poseStatus)")
                            .monospacedDigit().padding(.horizontal, 14).padding(.vertical, 7)
                            .background(.black.opacity(0.55), in: Capsule())
                    }
                    if session.handTimeline && session.timelineReady {
                        Text("\(left ? "Left" : "Right") · \(draft.motion.title) · F\(session.timelineFrame) · \(handStatus)")
                            .monospacedDigit().padding(.horizontal, 14).padding(.vertical, 7)
                            .background(.black.opacity(0.55), in: Capsule())
                    }
                    if let frame = session.inspectionFrame {
                        Text("\(draft.motion.title) · Frame \(frame) · \(session.showingFit ? "After" : "Before")")
                            .monospacedDigit().padding(.horizontal, 14).padding(.vertical, 7)
                            .background(.black.opacity(0.55), in: Capsule())
                    }
                    Spacer()
                    if session.hemTrial != nil {
                        EmptyView()
                    } else if session.cameraLocked {
                        Label(session.editingFingers ? "← Open   ·   Bend →   ·   ⇧ Fine   ·   Esc Cancel" : "Drag sideways   ·   ⇧ Fine   ·   Esc Cancel", systemImage: "arrow.left.and.right")
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .background(.black.opacity(0.58), in: Capsule())
                    } else {
                        HStack(spacing: 12) {
                            Button { turn(-15) } label: { Image(systemName: "rotate.left") }.help("Rotate left")
                            Text("\(session.angle)°").monospacedDigit().frame(width: 44)
                            Button { turn(15) } label: { Image(systemName: "rotate.right") }.help("Rotate right")
                            Divider().frame(height: 16)
                            Button { magnify(-0.1) } label: { Image(systemName: "minus.magnifyingglass") }.help("Zoom out")
                            Button { session.angle = 0; session.zoom = 1; session.refresh() } label: {
                                Image(systemName: "viewfinder")
                            }.help("Front view")
                            Button { magnify(0.1) } label: { Image(systemName: "plus.magnifyingglass") }.help("Zoom in")
                        }
                        .buttonStyle(.plain).padding(.vertical, 10).padding(.horizontal, 17)
                        .background(.black.opacity(0.46), in: Capsule())
                    }
                }.padding(18).opacity(session.editingFigure && session.hemTrial == nil && session.hideWidthMarkers ? 0 : 1)
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6).onChanged { drag in
                guard !session.cameraLocked else { return }
                if dragStart == nil { dragStart = session.angle }
                session.angle = ((dragStart ?? 0) + Int(drag.translation.width / 2)) % 360
                session.refresh()
            }.onEnded { _ in dragStart = nil }, including: session.cameraLocked ? .subviews : .all)
        }
    }

    private func magnify(_ delta: Double) {
        session.zoom = max(0.65, min(2.5, session.zoom + delta))
        session.refresh()
    }

    private func turn(_ delta: Int) {
        session.angle = (session.angle + delta) % 360
        session.refresh()
    }

    private var status: some View {
        HStack(spacing: 10) {
            if session.busy || session.updating { ProgressView().controlSize(.small) }
            else { Circle().fill(session.error.isEmpty ? accent : .orange).frame(width: 7, height: 7) }
            if !session.error.isEmpty { Text(session.error).foregroundStyle(.orange).textSelection(.enabled) }
            else if session.editingFigure && session.draggingBody != nil { Text("Preview · Release to refit clothes") }
            else if session.editingFigure && session.updating { Text("Updating dressed figure…") }
            else if session.hemTrial != nil { Text("Hem preview · Apply or cancel before saving") }
            else if !session.notice.isEmpty { Text(session.notice) }
            else if session.updating { Text("Updating preview…") }
            else if session.editingFingers { Text("Select a joint and drag sideways") }
            else if session.cameraLocked { Text("Camera locked · Drag a landmark") }
            else { Text("Drag to orbit") }
            Spacer()
            Text(draft.face.style == .natural ? "Natural" : "Stylized")
            Divider().frame(height: 14)
            Text("\(Int((draft.height * 100).rounded())) cm").monospacedDigit()
            Divider().frame(height: 14)
            Text(draft.detail.title + " detail")
        }.font(.system(size: 12)).foregroundStyle(.secondary)
            .padding(.horizontal, 17).padding(.vertical, 10).frame(minHeight: 36)
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(session.section.rawValue).font(.system(size: 19, weight: .semibold))
                Spacer()
                if session.section == .face {
                    Menu("Face preset") {
                        Button("Natural") { session.field(\.face).wrappedValue = FaceShape(); group = "Face" }
                        Divider()
                        ForEach(FaceShape.Preset.allCases) { preset in
                            Button(preset.title) { session.field(\.face).wrappedValue = preset.face }
                        }
                    }.fixedSize()
                }
            }.padding(17)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: session.reviewingFit ? 9 :
                        (session.section == .hands || session.section == .body ? 12 : 15)) {
                    switch session.section {
                    case .body:
                        if let trial = session.hemTrial { hemReview(trial) }
                        else { proportions }
                    case .hands:
                        if session.editingFingers, let gesture = session.fingerPose { bendPanel(gesture) }
                        else { hands }
                    case .face: facial
                    case .expression: expression
                    case .surface: surfaces
                    case .hair: grooming
                    case .outfit: outfit
                    case .pose:
                        if session.confirmingFit, let review = session.rangeReview {
                            confirmPanel(review)
                        } else if let review = session.activeRange {
                            rangePanel(review)
                        } else if session.checkingPoseClothing {
                            poseClothing
                        } else {
                            poseMode
                            if session.poseTimeline { poseKeysPanel }
                            else if session.animated { motion } else { posture }
                        }
                    }
                }.padding(17)
            }.id(inspectorPage)
        }
    }

    private func slider(_ title: String, _ path: WritableKeyPath<StudioCharacter, Double>,
                        _ range: ClosedRange<Double> = 0...1) -> some View {
        row(title, session.field(path), range)
    }

    private func row(_ title: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>, degrees: Bool = false, cm: Bool = false) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: cm ? "%.1f cm" : degrees ? "%.1f°" : "%.2f", binding.wrappedValue))
                    .monospacedDigit().foregroundStyle(accent)
            }
            Slider(value: binding, in: range, onEditingChanged: session.editing)
                .controlSize(.small).accessibilityLabel(title).accessibilityIdentifier("studio.control.\(title)")
        }
    }

    private func tabs(_ titles: [String], _ selected: Binding<String>, _ id: String) -> some View {
        HStack(spacing: 4) {
            ForEach(titles, id: \.self) { title in
                Button { selected.wrappedValue = title } label: {
                    let chosen = selected.wrappedValue == title
                    Text(title).font(.system(size: 12, weight: chosen ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.9)
                        .frame(minWidth: title == "Performance" ? 88 : nil, maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(chosen ? Color.black : Color.white)
                        .background(chosen ? accent : .white.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).accessibilityIdentifier("studio.\(id).\(title)")
            }
        }
    }

    private typealias Part = StudioCharacter.BodyFeature

    @ViewBuilder private var proportions: some View {
        tabs(["Shape", "Sliders", "Dynamics"], Binding(get: { session.bodyPage }, set: { page in
            if page != "Shape" && session.editingFigure { session.editFigure(false) }
            if page != "Shape" && session.showingDepth { session.showBodyMap(profile: false) }
            session.bodyPage = page
        }), "bodyMode")
        if session.bodyPage == "Shape" { shapePanel }
        else if session.bodyPage == "Dynamics" { StudioBodyDynamicsView(session: session) }
        else { proportionSliders }
    }

    private func partSlider(_ part: Part, _ label: String) -> some View {
        let locked = session.bodyLocks.contains(part)
        return row(label, session.bodyField(part), part.range)
            .disabled(locked).overlay(alignment: .topTrailing) {
                if locked { Image(systemName: "lock.fill").font(.caption).padding(.trailing, 36) }
            }
    }

    private func hemReview(_ trial: StudioHemTrial) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Label("Inner hem", systemImage: "scissors").font(.title3.bold())
            Text("Give the thighs room by pulling the inner fold toward the rim. The outer edge and hem height stay fixed.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Move up to").fontWeight(.medium)
                Spacer()
                Button { session.updateHem(amount: trial.amount - 1) } label: { Image(systemName: "minus") }
                    .disabled(trial.amount == 0).accessibilityLabel("Reduce hem room").accessibilityIdentifier("studio.hemLess")
                Text("\(trial.amount) mm").monospacedDigit().foregroundStyle(accent).frame(minWidth: 44)
                Button { session.updateHem(amount: trial.amount + 1) } label: { Image(systemName: "plus") }
                    .disabled(trial.amount == StudioCharacter.hemRange.upperBound).accessibilityLabel("Increase hem room")
                    .accessibilityIdentifier("studio.hemMore")
                Button("Reset") { session.updateHem(amount: 0) }.accessibilityIdentifier("studio.hemReset")
            }.controlSize(.small)
            tabs(["Current", "Adjusted"], Binding(get: { trial.after ? "Adjusted" : "Current" },
                set: { session.updateHem(after: $0 == "Adjusted") }), "hemView")
            tabs(["Right", "Front", "Left"], Binding(get: { trial.angle < 0 ? "Right" : trial.angle > 0 ? "Left" : "Front" },
                set: { session.updateHem(angle: $0 == "Right" ? -45 : $0 == "Left" ? 45 : 0) }), "hemAngle")
            HStack {
                Text(draft.motion.title).fontWeight(.medium)
                Spacer()
                Text("Frame \(session.bodySample) / \(session.frameCount)").monospacedDigit()
            }
            Slider(value: Binding(get: { Double(session.bodySample) },
                                  set: { session.updateHem(frame: Int($0.rounded())) }),
                   in: 0...Double(max(1, session.frameCount)), step: 1)
                .disabled(session.frameCount == 0).accessibilityLabel("Hem preview frame")
            Divider()
            Text("Whole top · this frame only").fontWeight(.semibold)
            if let row = session.hemSample, !session.updating, session.error.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("Triangles")
                        Text("Current")
                        Text("Adjusted")
                    }.foregroundStyle(.secondary)
                    hemCounts("Trim", row.before.trim, row.after.trim)
                    hemCounts("Fabric", row.before.fabric, row.after.fabric)
                    hemCounts("Exposed ≈", row.before.exposed, row.after.exposed)
                }.monospacedDigit()
                Text(row.worse ? "Some counts increased. Check the other angles." :
                     "Crossings can be hidden. Exposure checks eight angles. Review other frames before applying.")
                    .font(.callout).foregroundStyle(row.worse ? Color.orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(session.updating ? "Checking this frame…" : session.error).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Cancel") { session.finishHem(apply: false) }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("studio.hemCancel")
                Spacer()
                Button("Apply hem") { session.finishHem(apply: true) }.buttonStyle(.borderedProminent)
                    .disabled(!trial.after || trial.amount == trial.original || session.updating ||
                              session.hemSample == nil || !session.error.isEmpty)
                    .accessibilityIdentifier("studio.hemApply")
            }
            Text("Applies to the rest cut and all motions. Undo restores the previous fold.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hemCounts(_ name: String, _ before: Int, _ after: Int) -> some View {
        GridRow {
            Text(name)
            Text("\(before)")
            Text("\(after)").foregroundStyle(after > before ? Color.orange : after < before ? accent : .primary)
        }
    }

    private var figurePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Drag either dot out to widen or in to narrow. Start with Shift for fine control. Escape cancels.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            ForEach(Part.figure) { part in
                let selected = session.bodyPart == part
                Button { session.bodyPart = part } label: {
                    HStack(spacing: 7) {
                        Image(systemName: session.bodyLocks.contains(part) ? "lock.fill" : "arrow.left.and.right")
                            .frame(width: 18)
                        Text(part.rawValue).fontWeight(.medium)
                        Spacer()
                        if let value = session.bodyDimensions[part], !session.updating, session.draggingBody == nil {
                            Text(String(format: "≈ %.1f cm", value * 100)).monospacedDigit()
                        } else { Text("—") }
                    }
                    .padding(10).background(selected ? accent.opacity(0.13) : .white.opacity(0.04),
                                            in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(selected ? accent : Color.primary)
                }.buttonStyle(.plain).accessibilityIdentifier("studio.width." + part.rawValue)
            }
            Text("Dots follow the body beneath clothing. Widths are estimated rest spans. Drag previews are approximate until release refits the outfit.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !session.updating && session.widthMarkers.count != Part.figure.count {
                Text("A marker is unavailable. Select its row and use the slider.").foregroundStyle(.orange)
            }
            HStack {
                Button(session.hideWidthMarkers ? "Show handles" : "Hide handles") { session.hideWidthMarkers.toggle() }
                    .accessibilityIdentifier("studio.figureMarkers")
                Spacer()
                Button("Done · Enable orbit") { session.editFigure(false) }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.figureDone")
            }
            Divider()
        }
    }

    private var shapePanel: some View {
        let part = session.bodyPart
        let locked = session.bodyLocks.contains(part)
        let value = draft[shape: part]
        let width = part.horizontal
        let depth = part.isDepth
        let busy = session.updating || !session.error.isEmpty
        let action = depth ? "Drag either end outward for more depth" :
            (width ? "Drag sideways to change width" : (part == .knee ? "Drag up or down to move both knees" : "Drag down to lengthen both arms"))
        let unit = depth ? "Depth" : width ? "Shape" : (part == .knee ? "Ankle to hip" : "Length")
        let amount = width ? String(format: "%+.3f", value) : String(format: "%.1f%%", value * 100)
        return VStack(alignment: .leading, spacing: 10) {
            tabs(["Front", "Profile"], Binding(get: { depth ? "Profile" : "Front" },
                set: { session.showBodyMap(profile: $0 == "Profile") }), "shapeView")
            HStack {
                Label(depth ? "Front to back" : "Mirrored", systemImage: "arrow.left.and.right").foregroundStyle(accent)
                Spacer()
                Text("Rest pose · cm").foregroundStyle(.secondary)
            }.font(.callout)
            if session.editingFigure {
                figurePanel
            } else {
                if !depth {
                    Button("Edit on figure", systemImage: "scope") { session.editFigure(true) }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.figureEdit")
                }
                StudioBodyMap(session: session, draft: draft, part: part, locks: session.bodyLocks,
                              readings: busy ? [:] : session.bodyDimensions, dragging: session.draggingBody != nil)
                    .frame(height: depth ? 270 : 344).frame(maxWidth: .infinity)
                    .background(.black.opacity(0.23), in: RoundedRectangle(cornerRadius: 10))
            }
            HStack(spacing: 8) {
                if session.editingFigure {
                    Text(part.rawValue).fontWeight(.semibold)
                } else {
                    Picker("Feature", selection: $session.bodyPart) {
                        ForEach(depth ? Part.profile : Part.front) { p in Text(p.rawValue).tag(p) }
                    }.labelsHidden().fixedSize().accessibilityIdentifier("studio.bodyFeature")
                }
                Spacer()
                Button { session.toggleBodyLock() } label: {
                    Label(locked ? "Locked" : "Lock", systemImage: locked ? "lock.fill" : "lock.open")
                }.accessibilityIdentifier("studio.bodyLock")
                Button("Reset") { session.setBody(part, part.neutral) }
                    .disabled(locked || value == part.neutral).accessibilityIdentifier("studio.resetPart")
            }.controlSize(.small)
            HStack {
                Text(unit)
                Text(amount).fontWeight(.medium).foregroundStyle(accent)
                Spacer()
                if let start = session.startAmount {
                    Text(String(format: "Δ %+.3f", value - start)).foregroundStyle(.orange)
                } else if !busy, let length = session.bodyDimensions[part] {
                    Text((width ? "≈ " : "") + String(format: "%.1f cm", length * 100)).fontWeight(.medium)
                } else { Text(busy ? "Updating…" : "Unavailable").foregroundStyle(.secondary) }
            }.monospacedDigit()
            HStack(spacing: 9) {
                Button { session.setBody(part, value - 0.001) } label: { Image(systemName: "minus") }
                    .disabled(value <= part.range.lowerBound).accessibilityLabel("Decrease by 0.001")
                Slider(value: session.bodyField(part), in: part.range, onEditingChanged: session.editing)
                    .accessibilityLabel(part.rawValue).accessibilityIdentifier("studio.shapeAmount")
                Button { session.setBody(part, value + 0.001) } label: { Image(systemName: "plus") }
                    .disabled(value >= part.range.upperBound).accessibilityLabel("Increase by 0.001")
                    .accessibilityIdentifier("studio.shapePlus")
            }.controlSize(.small).disabled(locked)
            Text(locked ? "Unlock to edit this setting." : (session.draggingBody == nil ? action : "Release to apply · Esc to cancel"))
                .foregroundStyle(locked ? Color.orange : accent).font(.callout)
            if depth {
                tabs(["Neutral", draft.motion.title], Binding(
                    get: { session.animated ? draft.motion.title : "Neutral" },
                    set: { session.showProfileMotion($0 != "Neutral") }), "profilePreview")
                if session.animated {
                    HStack {
                        Text("F\(session.bodySample) / \(session.frameCount)").monospacedDigit()
                        Slider(value: Binding(get: { Double(session.bodySample) },
                                              set: { session.scrubProfile(Int($0.rounded())) }),
                               in: 0...Double(max(1, session.frameCount)), step: 1)
                            .disabled(session.frameCount == 0).accessibilityLabel("Profile frame")
                    }.font(.callout)
                }
                Text("Diagram only. Depth ≈ sampled skin span. Width and height stay fixed.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if !session.editingFigure {
                Text("Diagram only. Widths ≈ sampled body spans. Arms use joint lengths. Knees are measured from the sole.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if session.editingFigure && draft.fittings.outerwear != .none {
                Button { session.reviewHem() } label: {
                    Label("Review hem in motion", systemImage: "scissors")
                    Spacer()
                    Text("\(draft.hemRoomMM) mm").monospacedDigit()
                }.disabled(draft.motionFit != nil || session.updating).accessibilityIdentifier("studio.hemReview")
                if draft.motionFit != nil {
                    Text("Reset the outerwear fit in Wardrobe to edit the fold on this cut.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if draft.hasGarmentFit {
                Text("Reshaping clears the motion fit. Undo restores it.").font(.callout).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private var proportionSliders: some View {
        Picker("Detail", selection: session.field(\.detail)) {
            Text("Medium").tag(CharacterBody.Detail.medium)
            Text("High").tag(CharacterBody.Detail.high)
        }.pickerStyle(.segmented)
        heading("Proportions")
        HStack(spacing: 16) {
            slider("Height (m)", \.height, StudioCharacter.heights)
            slider("Build", \.width, StudioCharacter.widths)
        }
        HStack(spacing: 16) {
            slider("Head share", \.head, draft.headRange)
            slider("Leg share", \.legs, draft.legRange)
        }
        Divider()
        heading("Limb proportions")
        partSlider(.upperArm, "Upper arm length")
        partSlider(.forearm, "Forearm length")
        partSlider(.knee, "Knee height")
            .help("Fraction of the distance from ankle to hip. The feet stay planted.")
        HStack {
            stat("Arm", String(format: "%.1f cm", session.arm * 100))
            Divider()
            stat("Leg", String(format: "%.1f cm", session.leg * 100))
        }
        Button("Reset limbs") {
            var copy = draft
            for part in Part.front where !part.isWidth && !session.bodyLocks.contains(part) {
                copy[shape: part] = part.neutral
            }
            session.edit(copy)
        }.accessibilityIdentifier("studio.resetLimbs")
        Divider()
        heading("Torso")
        HStack(spacing: 16) {
            partSlider(.shoulders, "Shoulders")
            partSlider(.chest, "Chest")
        }
        HStack(spacing: 16) {
            partSlider(.waist, "Waist")
            partSlider(.hips, "Hips")
        }
        heading("Front-to-back depth")
        ForEach(Part.profile) { part in partSlider(part, part.rawValue) }
        slider("Muscle definition", \.tone)
    }

    @ViewBuilder private var hands: some View {
        HStack {
            ForEach([true, false], id: \.self) { side in
                Button {
                    session.chooseHand(left: side)
                } label: {
                    Text(side ? "Left hand" : "Right hand").frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(left == side ? accent.opacity(0.18) : .white.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(left == side ? accent : .white)
                }.buttonStyle(.plain).disabled(session.handTrial != nil).accessibilityIdentifier(side ? "studio.left" : "studio.right")
            }
        }
        let pose: WritableKeyPath<StudioCharacter, HandPose.Ready?> = left ? \.fittings.leftHand : \.fittings.rightHand
        let fingers: WritableKeyPath<StudioCharacter, StudioCharacter.Fingers> = left ? \.controls.left : \.controls.right
        if handPage != "Keys" { poseMode }
        tabs(["Gesture", "Fingers", "Keys", "Shape"], Binding(get: { handPage }, set: session.switchHandPage), "handPage")
            .disabled(session.handTrial != nil)
        if handPage == "Keys" {
            handKeysPanel
        } else if handPage == "Shape" {
            handShape
        } else {
            handControls(pose, fingers)
        }
    }

    @ViewBuilder private func handControls(_ pose: WritableKeyPath<StudioCharacter, HandPose.Ready?>,
                                           _ fingers: WritableKeyPath<StudioCharacter, StudioCharacter.Fingers>) -> some View {
        handPose("Gesture", pose)
        if handPage == "Gesture" || draft[keyPath: pose] == nil {
            HStack {
                ForEach([HandPose.Ready.relaxed, .fist, .point, .open], id: \.self) { choice in
                    Button(choice.title) { session.field(pose).wrappedValue = choice }
                        .accessibilityIdentifier("studio.gesture.\(choice.rawValue)")
                }
            }
        }
        if handPage == "Fingers", let choice = draft[keyPath: pose] {
            fingerControls(session.field(fingers), choice)
        } else {
            Group {
                slider("Finger curl", fingers.appending(path: \.curl), -1...1)
                slider("Spread", fingers.appending(path: \.spread), -1...1)
                slider("Thumb", fingers.appending(path: \.thumb), -1...1)
            }.disabled(draft[keyPath: pose] == nil)
            let edited = HandModel.Finger.allCases.filter { draft[keyPath: fingers].customized($0) }
            if !edited.isEmpty {
                Text("Edited fingers · " + edited.map(\.bone).joined(separator: ", ")).font(.callout).foregroundStyle(accent)
            }
        }
        HStack {
            Button(left ? "Copy to right" : "Copy to left") {
                var copy = draft
                if left {
                    copy.fittings.rightHand = copy.fittings.leftHand
                    copy.controls.right = copy.controls.left
                } else {
                    copy.fittings.leftHand = copy.fittings.rightHand
                    copy.controls.left = copy.controls.right
                }
                session.edit(copy)
            }.disabled(draft[keyPath: pose] == nil)
            Button("Reset hand") {
                var copy = draft
                copy[keyPath: pose] = nil
                copy[keyPath: fingers] = .init()
                session.edit(copy)
            }.accessibilityIdentifier("studio.resetHand")
        }
        Text(handPage == "Fingers" && draft[keyPath: pose] != nil
             ? "Edited angles stay fixed when the gesture changes. Reset the finger to follow the gesture again."
             : "Choose a gesture to adjust the fingers. From clip follows the motion on this side.")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func timelineTransport(_ prefix: String) -> some View {
        let frame = session.timelineReady ? session.timelineFrame : 0
        let last = max(1, session.frameCount)
        return HStack(spacing: 6) {
            Button { session.seekTimeline(0) } label: { Image(systemName: "backward.end.fill") }
                .accessibilityLabel("First frame").accessibilityIdentifier("studio.\(prefix)Start")
            Button { session.seekTimeline(session.timelineFrame - 1) } label: { Image(systemName: "chevron.left") }
                .disabled(frame == 0).accessibilityLabel("Previous frame").accessibilityIdentifier("studio.\(prefix)Prev")
            Slider(value: Binding(get: { Double(session.timelineReady ? session.timelineFrame : 0) }, set: { session.seekTimeline(Int($0.rounded())) }),
                   in: 0...Double(last), step: 1)
                .accessibilityLabel(prefix == "face" || prefix == "eyes" ? "Expression frame" : prefix == "pose" ? "Pose frame" : "Hand frame").accessibilityIdentifier("studio.\(prefix)Scrub")
            Button { session.seekTimeline(session.timelineFrame + 1) } label: { Image(systemName: "chevron.right") }
                .disabled(frame >= last).accessibilityLabel("Next frame").accessibilityIdentifier("studio.\(prefix)Next")
            Button { session.seekTimeline(last) } label: { Image(systemName: "forward.end.fill") }
                .accessibilityLabel("Last frame").accessibilityIdentifier("studio.\(prefix)End")
        }.controlSize(.small).disabled(!session.timelineReady)
    }

    private func cueTitle(_ cue: StudioCharacter.HandCue) -> String {
        (cue.gesture?.title ?? "Source") + (cue.only.map { " · \($0.bone) only" } ?? "")
    }

    private var handStatus: String {
        if session.showingHandSource { return "Source clip" }
        if session.destinationTaken { return "Occupied · saved pose" }
        if let trial = session.handTrial { return "Preview · " + cueTitle(trial.cue) }
        if let key = session.handKey { return cueTitle(key.cue) }
        if session.handKeys.isEmpty || session.timelineFrame == 0 {
            return (left ? draft.fittings.leftHand : draft.fittings.rightHand)?.title ?? "From clip"
        }
        return "Playback"
    }

    private var handStrip: some View {
        let last = max(1, session.frameCount)
        let frame = session.timelineFrame
        return VStack(spacing: 5) {
            ForEach([true, false], id: \.self) { side in
                let points = draft.handKeys(left: side, last: last)
                let color = side == left ? accent : Color.white.opacity(0.6)
                HStack(spacing: 7) {
                    Text(side ? "L" : "R").font(.caption.bold()).foregroundStyle(color)
                        .frame(width: 12)
                    GeometryReader { g in
                        let scale = (g.size.width - 12) / Double(last)
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.14)).frame(height: 3)
                            ForEach(points, id: \.frame) { point in
                                Image(systemName: point.cue.gesture == nil ? "diamond" : "diamond.fill")
                                    .font(.system(size: 10, weight: .bold)).foregroundStyle(color)
                                    .opacity(session.handTrial?.start == point.frame && left == side ? 0.35 : 1)
                                    .position(x: 6 + Double(point.frame) * scale, y: 8)
                            }
                            if session.handTrial != nil && side == left && !session.destinationTaken {
                                Image(systemName: "diamond.fill").font(.system(size: 12)).foregroundStyle(.orange)
                                    .position(x: 6 + Double(frame) * scale, y: 8)
                            }
                            Rectangle().fill(.orange).frame(width: 2, height: 16)
                                .position(x: 6 + Double(frame) * scale, y: 8)
                        }.frame(height: 16)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            if session.handTrial == nil && left != side { session.chooseHand(left: side) }
                            let target = Int(((drag.location.x - 6) / max(scale, 0.1)).rounded())
                            if frame != target { session.seekTimeline(target) }
                        })
                    }.frame(height: 16)
                }
            }
        }.padding(8).background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
    }

    private var handKeysPanel: some View {
        let keys = session.handKeys
        let trial = session.handTrial
        let frame = session.timelineFrame
        let selected = session.handKey != nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Motion", selection: session.field(\.motion)) {
                    ForEach(StudioCharacter.motions) { move in
                        let marked = draft.keyedHands(left: left).contains(move)
                        Text(move.title + (marked ? " ◆" : "")).tag(move)
                    }
                }.labelsHidden().fixedSize().disabled(session.previewingKey)
                Spacer()
                Text(session.timelineReady ? "Frame \(frame) / \(session.frameCount)" : "Preparing…")
                    .fontWeight(.medium).monospacedDigit()
                Button { session.playing.toggle(); session.refresh() } label: {
                    Image(systemName: session.playing ? "pause.fill" : "play.fill").frame(width: 15)
                }.disabled(!session.timelineReady || trial != nil).accessibilityLabel(session.playing ? "Pause" : "Play")
                    .accessibilityIdentifier("studio.handPlay")
            }
            handStrip
            timelineTransport("hand")
            if let trial {
                HStack {
                    let moving = trial.replacing && trial.start != frame
                    Text(session.destinationTaken ? "Frame occupied" :
                         moving ? "F\(trial.start) → F\(frame)" : (trial.replacing ? "Edit" : "New") + " · F\(frame)")
                        .foregroundStyle(session.destinationTaken ? Color.orange : accent).fontWeight(.medium)
                    Spacer()
                    Button("Cancel", action: session.cancelHandKey).keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("studio.cancelKey")
                    Button(moving ? "Move key" : "Apply key", action: session.applyHandKey)
                        .buttonStyle(.borderedProminent).disabled(session.destinationTaken)
                        .accessibilityIdentifier("studio.applyKey")
                }
                handKeyEditor(trial.cue)
            } else if session.showingHandSource {
                Label("Original \(left ? "left" : "right") hand", systemImage: "eye")
                    .font(.headline).foregroundStyle(accent)
                Text("Use source replaces this hand’s keys on \(draft.motion.title) with two source keys. Your static gesture and other motions stay intact.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Back to my keys", action: session.compareHandSource).accessibilityIdentifier("studio.handSource")
                    Button("Use source", action: session.useHandSource).accessibilityIdentifier("studio.useSource")
                }
            } else {
                HStack {
                    Text(handStatus).font(.headline).foregroundStyle(accent)
                    Spacer()
                    Text("\(keys.count) / \(StudioCharacter.maxHandKeys) keys").font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    ForEach(keys, id: \.frame) { point in
                        Button { session.seekTimeline(point.frame) } label: {
                            Text("\(point.frame)").font(.callout.monospacedDigit().bold())
                                .frame(maxWidth: .infinity).padding(.vertical, 7)
                                .background(point.frame == frame ? accent : .white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                                .foregroundStyle(point.frame == frame ? Color.black : .white)
                        }.buttonStyle(.plain).help(cueTitle(point.cue))
                            .accessibilityLabel("Frame \(point.frame), " + cueTitle(point.cue))
                            .accessibilityIdentifier("studio.cue.\(point.frame)")
                    }
                }
                HStack {
                    Button(selected ? "Edit key" : "Add key") {
                        session.digit = session.handKey?.cue.only ?? .index
                        keyPage = session.handKey?.cue.only == nil ? "Gesture" : "Fingers"
                        session.beginHandKey()
                    }.buttonStyle(.borderedProminent)
                        .disabled(!selected && keys.count == StudioCharacter.maxHandKeys)
                        .accessibilityIdentifier("studio.editKey")
                    Button("Delete") { session.removeHandKeys(all: false) }
                        .disabled(!selected).accessibilityIdentifier("studio.deleteKey")
                    Button(left ? "Clear left" : "Clear right") { session.removeHandKeys(all: true) }
                        .disabled(keys.isEmpty).accessibilityIdentifier("studio.clearKeys")
                }.disabled(session.playing || !session.timelineReady)
                Divider()
                Button("Compare source clip", systemImage: "eye", action: session.compareHandSource)
                    .disabled(!session.timelineReady).accessibilityIdentifier("studio.handSource")
                Text("Select a frame to add a gesture. To retime a key, edit it and scrub to an empty frame.")
                Text("Hollow diamonds follow the clip. Clearing this side restores its static gesture or original motion. GLB saves baked joint motion. Keep the recipe to edit keys.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func handKeyEditor(_ cue: StudioCharacter.HandCue) -> some View {
        let settings = session.trialField(\.fingers, fallback: StudioCharacter.Fingers())
        let scope = session.trialField(\.only, fallback: HandModel.Finger?.none)
        HStack(spacing: 5) {
            ForEach([HandPose.Ready.fist, .point, .open], id: \.self) { choice in
                Button(choice.title) { session.chooseKeyGesture(choice) }
                    .accessibilityIdentifier("studio.key.\(choice.rawValue)")
            }
            Button("Source") { session.chooseKeyGesture(nil) }.accessibilityIdentifier("studio.keySource")
        }
        HStack {
            Picker("Gesture", selection: Binding(get: { cue.gesture }, set: session.chooseKeyGesture)) {
                Text("Source clip").tag(HandPose.Ready?.none)
                ForEach(HandPose.Ready.allCases.filter { $0 != .hip }, id: \.self) { pose in
                    Text(pose.title).tag(Optional(pose))
                }
            }.labelsHidden().fixedSize()
            Spacer()
            Toggle("\(digit.bone) only", isOn: Binding(get: { scope.wrappedValue != nil }, set: { flag in
                scope.wrappedValue = flag ? digit : nil
            })).accessibilityIdentifier("studio.oneFinger")
        }
        if let choice = cue.gesture {
            if cue.only == nil {
                tabs(["Gesture", "Fingers"], $keyPage, "keyPage")
            } else {
                Text("Only the selected digit changes. Other fingers keep their motion.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if keyPage == "Fingers" || cue.only != nil {
                fingerControls(settings, choice)
            } else {
                row("Finger curl", settings.curl, -1...1)
                row("Spread", settings.spread, -1...1)
                row("Thumb", settings.thumb, -1...1)
                Text("Choosing a gesture resets this key’s angles. Use Fingers to fine-tune a joint.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        } else {
            fingerSelector(settings)
            Text("Samples the original motion at this frame, even if you set a static gesture.")
                .foregroundStyle(.secondary)
        }
    }

    private func fingerSelector(_ settings: Binding<StudioCharacter.Fingers>) -> some View {
        let selected = digit
        return HStack(spacing: 2) {
            ForEach(HandModel.Finger.allCases, id: \.self) { finger in
                Button {
                    session.digit = finger
                    if !session.editingFingers && session.handTrial?.cue.only != nil {
                        session.trialField(\.only, fallback: HandModel.Finger?.none).wrappedValue = finger
                    }
                } label: {
                    VStack(spacing: 4) {
                        Text(finger.bone).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        Capsule().fill(settings.wrappedValue.customized(finger) ? accent : .white.opacity(0.12)).frame(height: 2)
                    }.frame(maxWidth: .infinity).padding(.top, 7)
                        .background(selected == finger ? accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .foregroundStyle(selected == finger ? accent : .white)
                }.buttonStyle(.plain)
                    .disabled(session.editingFingers && session.handTrial?.cue.only != nil && session.handTrial?.cue.only != finger)
                    .accessibilityIdentifier("studio.digit.\(finger.bone)")
            }
        }
    }

    @ViewBuilder private func fingerControls(_ settings: Binding<StudioCharacter.Fingers>, _ choice: HandPose.Ready) -> some View {
        if !session.editingFingers {
            Button("Edit joints on hand", systemImage: "hand.point.up.left") { focusDigit = false; session.editFingers(true) }
                .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.editFingers")
                .disabled((session.animated && session.handTrial == nil) || session.destinationTaken)
            if session.animated && session.handTrial == nil {
                Text("Choose Standing pose to edit the static hand, or edit a motion key.").foregroundStyle(.secondary)
            }
        }
        let selected = digit
        if !session.editingFingers { fingerSelector(settings) }
        HStack {
            heading((left ? "Left " : "Right ") + selected.bone)
            Spacer()
            Button("Reset finger") { settings.wrappedValue.reset(selected) }
                .disabled(!settings.wrappedValue.customized(selected)).accessibilityIdentifier("studio.resetDigit")
        }
        let labels = selected == .thumb ? ["Opposition", "Across palm", "Middle bend", "Tip bend"]
                                        : ["Knuckle bend", "Middle bend", "Tip bend", "Side angle"]
        ForEach(0..<4, id: \.self) { i in
            let base = settings.wrappedValue.defaults(selected, pose: choice)[i]
            let binding = Binding<Double>(get: { settings.wrappedValue[selected, axis: i] ?? base }, set: { angle in
                settings.wrappedValue[selected, axis: i] = abs(angle - base) < 0.00001 ? nil : angle
            })
            row(labels[i], binding, StudioCharacter.Fingers.limits(selected, axis: i), degrees: true)
                .foregroundStyle(session.editingFingers && session.bendAxis == i ? accent : Color.primary)
        }
    }

    @ViewBuilder private func bendPanel(_ pose: HandPose.Ready) -> some View {
        let settings = session.fingerSettings
        let axis = session.bendAxis
        let angle = settings.wrappedValue[digit, axis: axis] ?? settings.wrappedValue.defaults(digit, pose: pose)[axis]
        let limits = StudioCharacter.Fingers.limits(digit, axis: axis)
        let names = [digit == .thumb ? "Oppose" : "Knuckle", "Middle", "Tip"]
        HStack {
            Label(left ? "Left hand" : "Right hand", systemImage: "hand.raised").font(.headline)
            Spacer()
            Button(session.handTrial == nil ? "Done" : "Back to key") { session.editFingers(false) }
                .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.doneFingers")
        }
        if let trial = session.handTrial {
            Text("\(draft.motion.title) · F\(session.timelineFrame) · \(trial.cue.only.map { $0.bone + " only" } ?? "Whole hand")")
                .font(.headline).foregroundStyle(accent)
            Text("Preview draft. Return to the key to apply or cancel.").foregroundStyle(.secondary)
        } else {
            Text("Standing pose · \(pose.title)").foregroundStyle(.secondary)
        }
        tabs(["Back", "Oblique", "Side"], $session.fingerView, "fingerView")
        if session.handTrial?.cue.only == nil {
            Button(focusDigit ? "Show all dots" : "Show just \(digit.bone) dots",
                   systemImage: focusDigit ? "eye" : "scope") { focusDigit.toggle() }
                .accessibilityIdentifier("studio.focusDigit")
        }
        Divider()
        fingerSelector(settings)
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Button { session.segment = i } label: {
                    Text("\(i + 1)  \(names[i])").font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(session.segment == i ? accent : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(session.segment == i ? Color.black : Color.white)
                }.buttonStyle(.plain).accessibilityIdentifier("studio.segment.\(i)")
            }
        }
        HStack(alignment: .firstTextBaseline) {
            Text(String(format: "%.1f°", angle)).font(.title.bold().monospacedDigit()).foregroundStyle(accent)
            Spacer()
            Text("\(Int(limits.lowerBound))° to \(Int(limits.upperBound))°").foregroundStyle(.secondary)
            Button("Reset joint") { settings.wrappedValue[digit, axis: axis] = nil }
                .disabled(settings.wrappedValue[digit, axis: axis] == nil).accessibilityIdentifier("studio.resetJoint")
        }
        Text("Drag a dot sideways to bend. Lines point to overlapping joints. Start with Shift for fine control.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Divider()
        fingerControls(settings, pose)
    }

    @ViewBuilder private var handShape: some View {
        heading("Shape · both hands")
        slider("Hand size", \.hand.size, 0.6...1.6)
        slider("Finger length", \.hand.fingerLength, 0.7...1.4)
        slider("Finger width", \.hand.fingerThickness, 0.7...1.4)
        slider("Knuckles", \.hand.knuckles, 0...2)
        slider("Nail length", \.hand.nails, 0...3)
    }

    private var poseStatus: String {
        if session.showingPoseSource { return "Original motion" }
        if session.poseDestinationTaken { return "Occupied · saved pose" }
        if session.poseTrial != nil { return session.poseSample.isSource ? "Preview · Source" : "Preview" }
        if session.poseKey != nil { return session.poseSample.isSource ? "Source key" : "Key" }
        return session.poseSample.isSource ? "Source" : "Between keys"
    }

    private var poseRegionGrid: some View {
        let lower = session.poseRegion.lowerBody
        let parts = StudioCharacter.PoseRegion.allCases.filter { $0.lowerBody == lower }
        return VStack(spacing: 7) {
            tabs(["Upper body", "Legs & feet"], Binding(get: { lower ? "Legs & feet" : "Upper body" }, set: { page in
                if lower != (page == "Legs & feet") { session.chooseRegion(lower ? .rightWrist : .leftLeg) }
            }), "posePage")
            poseButtons(parts, columns: lower ? 2 : 3)
        }.disabled(session.editingKey)
    }

    private func poseButtons(_ parts: [StudioCharacter.PoseRegion], columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 5) {
            ForEach(parts, id: \.self) { part in
                let selected = session.poseRegion == part
                let keys = draft.poseKeys(part, last: session.frameCount)
                Button { session.chooseRegion(part) } label: {
                    HStack(spacing: 3) {
                        Text(part.title).lineLimit(1).minimumScaleFactor(0.9)
                        if !keys.isEmpty {
                            Image(systemName: keys.contains { $0.frame == session.timelineFrame } ? "diamond.fill" : "diamond")
                                .font(.system(size: 8, weight: .bold))
                        }
                    }
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .foregroundStyle(selected ? Color.black : .white)
                    .background(selected ? accent : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).accessibilityIdentifier("studio.region.\(part.rawValue)")
                    .accessibilityValue("\(keys.count) keys")
            }
        }
    }

    @ViewBuilder private var stepReadout: some View {
        if let foot = session.footFrame {
            HStack {
                if foot.protected {
                    Label("Plant protected", systemImage: "lock.fill").foregroundStyle(.orange)
                } else if foot.limited {
                    Text("Step limited").foregroundStyle(.orange)
                } else if foot.influence < 1 {
                    Text(String(format: "%.0f%% blend", foot.influence * 100))
                } else {
                    Text("Ankle lift")
                }
                Spacer()
                Text(String(format: "%+.1f cm", foot.delta.y * 100)).monospacedDigit().foregroundStyle(accent)
            }
            .font(.callout.weight(.medium))
            .opacity(session.updating ? 0.6 : 1)
        }
    }

    private var poseStrip: some View {
        let last = max(1, session.frameCount)
        let frame = session.timelineFrame
        return GeometryReader { g in
            let scale = (g.size.width - 20) / Double(last)
            ZStack {
                Capsule().fill(.white.opacity(0.15)).frame(height: 3).padding(.horizontal, 10)
                if session.poseRegion.lowerBody {
                    Path { path in
                        for (i, foot) in session.footTrack.enumerated() where foot.protected {
                            let x = 10 + Double(i) * scale
                            path.addRect(CGRect(x: x - scale * 0.5, y: 25, width: scale, height: 3))
                        }
                    }.fill(Color.orange.opacity(0.85))
                }
                ForEach(session.poseKeys, id: \.frame) { key in
                    Image(systemName: key.cue.isSource ? "diamond" : "diamond.fill")
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(accent)
                        .opacity(session.poseTrial?.start == key.frame ? 0.3 : 1)
                        .position(x: 10 + Double(key.frame) * scale, y: 16)
                }
                if session.poseTrial != nil && !session.poseDestinationTaken {
                    Image(systemName: "diamond.fill").font(.system(size: 12)).foregroundStyle(.orange)
                        .position(x: 10 + Double(frame) * scale, y: 16)
                }
                Rectangle().fill(.orange).frame(width: 2, height: 22)
                    .position(x: 10 + Double(frame) * scale, y: 16)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                let time = Int(((event.location.x - 10) / max(scale, 0.1)).rounded())
                if time != frame { session.seekTimeline(time) }
            })
        }.frame(height: 32).background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 6))
    }

    private typealias Piece = StudioCharacter.PoseClothing.Piece
    private typealias Zone = StudioCharacter.Clearance.Region

    private func clothingMetrics(_ piece: Piece, trial: Piece?) -> some View {
        func count(_ title: String, _ old: Int, _ new: Int?) -> some View {
            GridRow {
                Text(title).foregroundStyle(.secondary)
                Text("\(old)")
                if let new { Text("\(new)").foregroundStyle(new > old ? Color.orange : accent) }
            }
        }
        return Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text("Crossed triangles").gridColumnAlignment(.leading)
                Text("Source")
                if trial != nil { Text("Trial").foregroundStyle(accent) }
            }.fontWeight(.semibold)
            count("Fabric", piece.fabric.crossed, trial?.fabric.crossed)
            count("Trim", piece.trim.crossed, trial?.trim.crossed)
            count("Intersection mm", Int(piece.lengthMM.rounded()), trial.map { Int($0.lengthMM.rounded()) })
            Divider()
            count("Inside samples", piece.fabric.inside + piece.trim.inside, trial.map { $0.fabric.inside + $0.trim.inside })
            count("Near · 0 to <5 mm", piece.fabric.near + piece.trim.near, trial.map { $0.fabric.near + $0.trim.near })
        }.monospacedDigit().padding(12)
            .frame(maxWidth: .infinity).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
            .help("Transverse intersections with the complete posed body. Length sums all triangle pairs. Inside and near use signed vertex samples.")
    }

    private func clothingZones(_ piece: Piece, trial: Piece?) -> some View {
        let garment = piece.kind == .jacket || piece.kind == .shirt
        let zones: [Zone] = garment ? Zone.allCases : [.left, .right]
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Locate crossings").fontWeight(.medium)
                Spacer()
                Button("Full body") { session.focusClothing(nil) }
                    .controlSize(.small).accessibilityIdentifier("studio.clothFull")
            }
            LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 7) {
                ForEach(zones, id: \.self) { zone in
                    let chosen = session.fitRegion == zone
                    let n = piece.regions[zone]?.count ?? 0
                    let after = trial.map { $0.regions[zone]?.count ?? 0 }
                    Button { session.focusClothing(zone) } label: {
                        HStack(spacing: 4) {
                            Text(garment ? zone.rawValue : (zone == .left ? "Left" : "Right"))
                            Spacer(minLength: 0)
                            Text(after.map { "\(n)→\($0)" } ?? "\(n)").monospacedDigit()
                        }.font(.callout).lineLimit(1).minimumScaleFactor(0.82)
                            .padding(.horizontal, 9).padding(.vertical, 7)
                            .foregroundStyle(chosen ? accent : .white)
                            .background(chosen ? accent.opacity(0.16) : .white.opacity(0.065), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).disabled(n == 0)
                        .accessibilityIdentifier("studio.clothZone." + zone.rawValue)
                }
            }
            Toggle("Adjust only the selected area", isOn: Binding(get: { session.fitLocal },
                set: { session.changeShift(session.shiftMM, local: $0) }))
                .disabled(session.fitRegion == nil).accessibilityIdentifier("studio.clothLocal")
        }
    }

    private var inspectorPage: String {
        if session.section == .expression && eyesOpen { return eyeTiming ? "eyeKeys" : "eyes" }
        if session.section == .hair { return draft.strandHair != nil ? "strands" : "hair" + hairPage }
        if session.confirmingFit { return "confirmFit" }
        if session.activeRange != nil { return "motionRange" }
        return session.section.rawValue + (!session.reviewingFit && !session.checkingPoseClothing ? "" : ".review")
    }

    private typealias Sweep = StudioClothingRange

    // Draw measured frames only. A gap is unmeasured, including when a
    // partial run is stopped or a sparse scan is expanded to the full clip.
    private func rangeChart(_ review: StudioRangeReview) -> some View {
        let rows = review.table.rows, metric = review.metric
        let last = review.table.last, selected = review.current.number
        let peak = rows.reduce(1.0) { max($0, metric.value($1.source), metric.value($1.adjusted ?? $1.source)) }
        return GeometryReader { layout in
            Canvas { ctx, size in
                let dx = size.width / CGFloat(last + 1)
                let width = max(1, min(7, dx * 0.84))
                let h = size.height - 12
                func bar(_ x: CGFloat, _ value: Double, _ color: Color) {
                    let height = max(1, h * value / peak)
                    ctx.fill(Path(CGRect(x: x, y: h - height, width: width / 2, height: height)), with: .color(color))
                }
                for item in rows {
                    let center = (CGFloat(item.number) + 0.5) * dx
                    let increased = metric.increased(item)
                    bar(center - width / 2, metric.value(item.source), .white.opacity(0.6))
                    if let after = item.adjusted {
                        bar(center, metric.value(after), increased ? .orange : accent)
                    }
                    if increased {
                        ctx.fill(Path(ellipseIn: CGRect(x: center - 2, y: h + 3, width: 4, height: 4)), with: .color(.orange))
                    }
                    if item.number == selected {
                        let box = CGRect(x: center - width / 2 - 1, y: 1, width: width + 2, height: h + 9)
                        ctx.stroke(Path(box), with: .color(.white), lineWidth: 1)
                    }
                }
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let target = Int(drag.location.x / max(layout.size.width, 1) * CGFloat(last + 1))
                    if let item = rows.min(by: { abs($0.number - target) < abs($1.number - target) }),
                       item.number != selected { session.seekClothing(item, debounce: true) }
                })
        }.frame(height: 55).padding(6).background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 7))
    }

    private func rangeControls(_ review: StudioRangeReview) -> some View {
        let frames = review.frames, pending = review.pending.count
        let count = review.table.rows.count, total = review.table.last + 1
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                ForEach(Sweep.Coverage.allCases, id: \.self) { mode in
                    let selected = mode == review.coverage
                    Button { review.setCoverage(mode) } label: {
                        Text(mode.rawValue).frame(maxWidth: .infinity).padding(.vertical, 6)
                            .foregroundStyle(selected ? .black : .white)
                            .background(selected ? accent : .white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain).disabled(review.running).accessibilityIdentifier("studio.scan." + mode.rawValue)
                }
            }
            Group {
                switch review.coverage {
                case .keys: Text("F\(review.table.anchor) + keyed joints · \(frames.count) frames")
                case .sampled: Text("Keys + up to 9 samples · \(frames.count) frames")
                case .all: Text("Every whole frame · F0–\(total - 1)")
                }
            }.font(.callout).foregroundStyle(.secondary)
            HStack {
                Text("\(count) / \(total) checked").monospacedDigit().fontWeight(.medium)
                Spacer()
                if review.running {
                    Button("Stop") { review.stop() }.accessibilityIdentifier("studio.scanStop")
                } else if pending > 0 {
                    Button(review.stopped ? "Resume" : "Check \(pending) more") { session.scanClothing() }
                        .accessibilityIdentifier("studio.scanRun")
                } else {
                    Text(review.unseen == 0 ? "Full clip" : "\(review.unseen) unseen").foregroundStyle(accent)
                }
            }
            ProgressView(value: Double(count), total: Double(total)).tint(accent)
            if !review.failure.isEmpty { Text(review.failure).foregroundStyle(.orange) }
            else if review.stopped { Text("Stopped · partial results retained").foregroundStyle(.orange).font(.callout) }
        }
    }

    private func rangeNavigation(_ review: StudioRangeReview) -> some View {
        let metric = review.metric, cursor = review.cursor, row = review.current
        let rows = review.table.rows
        let warnings = review.worse.count
        let number = { (v: Double) in String(format: metric == .length ? "%.2f" : "%.0f", v) }
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Menu(metric.rawValue) {
                    ForEach(Sweep.Metric.allCases, id: \.self) { m in
                        let count = review.table.worse(m).count
                        Button(m.rawValue + (count > 0 ? " · \(count) ↑" : "")) {
                            review.metric = m
                            let warning = review.worse.first
                            session.seekClothing(warning ?? review.table.peak(m, adjusted: session.showingFit), increase: warning != nil)
                        }
                    }
                }.fixedSize().accessibilityIdentifier("studio.scanMetric")
                Spacer()
                Button("Peak") {
                    session.seekClothing(review.table.peak(metric, adjusted: session.showingFit))
                }.accessibilityIdentifier("studio.scanPeak").help("Most on the displayed cut")
                if review.trial != nil {
                    Button("Worse \(warnings)") { session.seekClothing(review.nextIncrease(), increase: true) }
                        .disabled(warnings == 0).foregroundStyle(warnings == 0 ? Color.secondary : .orange)
                        .accessibilityIdentifier("studio.scanWorse").help("Largest increase first, then each worse frame")
                }
            }
            rangeChart(review)
            HStack {
                Button { session.seekClothing(rows[max(0, cursor - 1)]) } label: { Image(systemName: "chevron.left") }
                    .disabled(cursor == 0).accessibilityLabel("Previous checked frame").accessibilityIdentifier("studio.scanPrev")
                Text("F\(row.number)").bold()
                Text(number(metric.value(row.source))).foregroundStyle(.secondary)
                if let trial = row.adjusted {
                    Text("→ " + number(metric.value(trial))).foregroundStyle(metric.increased(row) ? Color.orange : accent)
                }
                Spacer()
                Button(review.closeUp ? "Full" : "Focus") {
                    review.closeUp.toggle()
                    session.seekClothing(row)
                }.accessibilityIdentifier("studio.scanFocus")
                Button { session.seekClothing(rows[min(cursor + 1, rows.count - 1)]) } label: { Image(systemName: "chevron.right") }
                    .disabled(cursor == rows.count - 1).accessibilityLabel("Next checked frame").accessibilityIdentifier("studio.scanNext")
            }.monospacedDigit().controlSize(.small)
            if let area = review.region {
                let garment = row.source.kind == .shirt || row.source.kind == .jacket
                let title = garment ? area.rawValue : area == .left ? "Left" : "Right"
                Text("Focus · \(title) · F\(row.number)").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func riskSummary(_ review: StudioRangeReview) -> some View {
        let table = review.table, crossed = table.worse(.crossed).count
        let fabric = table.worse(.fabric).count, trim = table.worse(.trim).count
        let areas = table.rows.filter(\.regionalIncrease).count
        let inside = table.worse(.inside).count, length = table.worse(.length).count
        return VStack(alignment: .leading, spacing: 5) {
            Label("Frames with increases", systemImage: "exclamationmark.triangle")
                .fontWeight(.semibold).foregroundStyle(crossed + fabric + trim + areas + inside + length > 0 ? Color.orange : Color.secondary)
            Text("All \(crossed)  ·  Fabric \(fabric)  ·  Trim \(trim)")
            Text("Area \(areas)  ·  Inside \(inside)  ·  Length \(length)")
            if review.unseen > 0 {
                Text("\(review.unseen) frames unchecked").foregroundStyle(.orange).fontWeight(.medium)
            }
        }.font(.callout).monospacedDigit().padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
    }

    private func rangePanel(_ review: StudioRangeReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Motion review", systemImage: "chart.bar").font(.title3.bold())
                Spacer()
                Text("\(draft.motion.title) · F\(review.current.number)").monospacedDigit().foregroundStyle(accent)
            }
            HStack {
                Text(review.current.source.name).fontWeight(.medium)
                Spacer()
                if review.trial != nil {
                    Button("Source") { session.compareClothing(false) }.foregroundStyle(session.showingFit ? Color.white : accent)
                        .accessibilityIdentifier("studio.clothSource")
                    Button("Adjusted") { session.compareClothing(true) }.foregroundStyle(session.showingFit ? accent : Color.white)
                        .accessibilityIdentifier("studio.clothAdjusted")
                }
            }
            rangeControls(review)
            Divider()
            rangeNavigation(review)
            if review.trial != nil {
                riskSummary(review)
                Text("Orange marks increases. Drag to checked frames. Peak follows the displayed cut.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Drag to checked frames. Choose a frame to start fitting there.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Cancel") { session.closeClothing() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("studio.clothCancel")
                Button("Edit fit") { session.leaveRange() }.accessibilityIdentifier("studio.scanBack")
                Spacer()
                if review.trial == nil {
                    Button("Fit at F\(review.current.number)") { session.fitHere() }
                        .accessibilityIdentifier("studio.scanHere")
                } else {
                    Button("Apply…") { session.reviewApply() }
                        .disabled(!session.canReviewFit).accessibilityIdentifier("studio.scanApply")
                }
            }
        }
    }

    private func confirmPanel(_ review: StudioRangeReview) -> some View {
        let count = review.table.rows.count
        return VStack(alignment: .leading, spacing: 14) {
            Text("Apply to \(review.current.source.name.lowercased())?").font(.title3.bold())
            Text("\(draft.motion.title) · \(count) of \(review.table.last + 1) frames checked").fontWeight(.medium)
            riskSummary(review)
            if let first = review.table.worse(.crossed).first {
                Button("Inspect F\(first.number) · +\(Int(first.change(.crossed))) crossings") {
                    session.confirmingFit = false
                    session.reviewRange()
                    review.metric = .crossed
                    session.seekClothing(first, increase: true)
                }.accessibilityIdentifier("studio.scanInspect")
            }
            Text("This changes the garment across all poses and clips. Covered skin is included. Unchecked motion and between-frame contacts can differ.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Back to motion review") {
                session.confirmingFit = false
                session.reviewRange()
            }.accessibilityIdentifier("studio.scanReturn")
            HStack {
                Button("Cancel") { session.closeClothing() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("studio.clothCancel")
                Spacer()
                Button("Apply to garment") { session.closeClothing(apply: true) }
                    .disabled(!session.canReviewFit)
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.clothApply")
            }
        }
    }

    private var poseClothing: some View {
        let trial = session.attemptedFit ? session.clothing?.trial : nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Clothing fit", systemImage: "tshirt").font(.title3.bold())
                Spacer()
                Text("\(draft.motion.title) · F\(session.timelineFrame)").foregroundStyle(accent).monospacedDigit()
            }
            if let report = session.clothing, let piece = session.sourcePiece {
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        if report.pieces.count == 1 {
                            Text(piece.name).font(.headline)
                        } else {
                            Menu(piece.name) {
                                ForEach(report.pieces, id: \.kind) { item in
                                    Button("\(item.name) · \(item.crossed)") { session.choosePiece(item.kind) }
                                }
                            }.fixedSize()
                        }
                        Spacer()
                        Button("Source") { session.compareClothing(false) }
                            .foregroundStyle(session.showingFit ? Color.white : accent)
                            .accessibilityIdentifier("studio.clothSource")
                        Button("Adjusted") { session.compareClothing(true) }
                            .disabled(trial == nil).foregroundStyle(session.showingFit ? accent : Color.white)
                            .accessibilityIdentifier("studio.clothAdjusted")
                    }
                    clothingMetrics(piece, trial: trial)
                    clothingZones(piece, trial: trial)
                    HStack {
                        Text("Max shift").fontWeight(.medium)
                        Slider(value: Binding(get: { session.shiftMM },
                            set: { session.changeShift($0, local: session.fitLocal) }), in: 1...10, step: 1)
                            .accessibilityLabel("Maximum additional shift in millimeters")
                            .accessibilityIdentifier("studio.clothShift")
                        Text("\(Int(session.shiftMM)) mm").monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                    if let trial {
                        Text("\(piece.crossed) → \(trial.crossed) crossed  ·  \(String(format: "%.2f", report.maximumMM)) mm peak shift")
                            .foregroundStyle(accent).monospacedDigit()
                    } else if session.attemptedFit {
                        Text("No improvement within these limits. Try another area, shift or frame.").foregroundStyle(.orange)
                    } else if piece.crossed == 0 {
                        Text("No transverse crossings at this frame.").foregroundStyle(accent)
                    }
                }.disabled(session.checkingFit)
            }
            if session.checkingFit {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(session.clothing == nil ? "Checking this pose…" : "Testing across the motion…")
                }
            }
            if !session.checkingFit, session.sourcePiece != nil {
                Button { session.reviewRange() } label: {
                    Label("Review motion range", systemImage: "chart.bar").frame(maxWidth: .infinity)
                }.accessibilityIdentifier("studio.clothRange")
            }
            HStack {
                Button("Cancel") { session.closeClothing() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("studio.clothCancel")
                Spacer()
                if trial != nil {
                    Button("Apply…") { session.reviewApply() }
                        .disabled(!session.canReviewFit)
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.scanApply")
                } else if let piece = session.sourcePiece {
                    Button("Preview adjustment") { session.checkClothing(adjust: true) }
                        .disabled(session.checkingFit || piece.crossed == 0 || session.attemptedFit || draft[fit: piece.kind]?.clip != nil)
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.clothPreview")
                }
            }
            Text(session.sourcePiece.flatMap { draft[fit: $0.kind]?.clip } == nil
                 ? "Counts include covered skin. Areas follow the rig. Apply changes this garment in every pose. Other frames can get worse."
                 : "Counts include covered skin. Reset the clip fit in Wardrobe before a rest adjustment.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var poseKeysPanel: some View {
        let region = session.poseRegion
        let frame = session.timelineFrame
        let selected = session.poseKey != nil
        let keys = session.poseKeys
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Picker("Motion", selection: session.field(\.motion)) {
                    ForEach(StudioCharacter.motions) { move in
                        Text(move.title + (draft.keyedPoses.contains(move) ? " ◆" : "")).tag(move)
                    }
                }.labelsHidden().fixedSize().disabled(session.previewingKey)
                Spacer()
                Text(session.timelineReady ? "Frame \(frame) / \(session.frameCount)" : "Preparing…")
                    .fontWeight(.medium).monospacedDigit()
                Button { session.playing.toggle(); session.refresh() } label: {
                    Image(systemName: session.playing ? "pause.fill" : "play.fill").frame(width: 15)
                }.disabled(!session.timelineReady || session.editingKey)
                    .accessibilityLabel(session.playing ? "Pause" : "Play").accessibilityIdentifier("studio.posePlay")
            }
            if draft.fittings.outerwear != .none || draft.fittings.boots || draft.fittings.gloves {
                Button { session.checkClothing() } label: {
                    Label("Check clothing at this frame", systemImage: "tshirt").frame(maxWidth: .infinity)
                }.disabled(!session.timelineReady || session.previewingKey || session.playing)
                    .accessibilityIdentifier("studio.clothCheck")
            }
            poseRegionGrid
            HStack {
                Text(region.title).font(.headline)
                Spacer()
                Text("\(keys.count) / \(StudioCharacter.maxPoseKeys) keys").font(.callout).foregroundStyle(.secondary)
            }
            poseStrip
            timelineTransport("pose")
            if region.lowerBody { stepReadout }
            if let trial = session.poseTrial {
                HStack {
                    let move = trial.replacing && trial.start != frame
                    Text(session.poseDestinationTaken ? "Frame occupied" :
                         move ? "F\(trial.start) → F\(frame)" : (trial.replacing ? "Edit" : "New") + " · F\(frame)")
                        .foregroundStyle(session.poseDestinationTaken ? Color.orange : accent).fontWeight(.semibold)
                    Spacer()
                    Button("Cancel", action: session.cancelPoseKey).keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("studio.poseCancel")
                    Button(move ? "Move key" : "Apply key", action: session.applyPoseKey)
                        .buttonStyle(.borderedProminent).disabled(session.poseDestinationTaken)
                        .accessibilityIdentifier("studio.poseApply")
                }
                HStack {
                    heading("Offset from clip")
                    Spacer()
                    Button("Use source here", action: session.zeroPoseKey).accessibilityIdentifier("studio.poseZero")
                }
                ForEach(region.axes, id: \.self) { axis in
                    row(axis.label, session.poseField(axis), region.limits(axis), degrees: !axis.isLength, cm: axis.isLength)
                }
                Text(session.poseDestinationTaken ? "Choose an empty frame to preview this edit." :
                     "Scrub to change the key’s time. Zero offsets follow the clip at that frame.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                if !keys.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(keys, id: \.frame) { key in
                            Button { session.seekTimeline(key.frame) } label: {
                                Text("\(key.frame)").font(.callout.monospacedDigit().bold())
                                    .frame(maxWidth: .infinity).padding(.vertical, 7)
                                    .foregroundStyle(key.frame == frame ? Color.black : .white)
                                    .background(key.frame == frame ? accent : .white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                            }.buttonStyle(.plain).accessibilityIdentifier("studio.poseCue.\(key.frame)")
                                .accessibilityLabel("\(region.title) frame \(key.frame)")
                        }
                    }
                }
                if session.showingPoseSource {
                    Label("Original \(region.title.lowercased())", systemImage: "eye")
                        .font(.headline).foregroundStyle(accent)
                    Text("Only this region’s offsets are muted. Clear them to keep the source motion.")
                    HStack {
                        Button("Back to keys", action: session.comparePoseSource).accessibilityIdentifier("studio.poseSource")
                        Button("Clear region") { session.removePoseKeys(all: true) }
                            .disabled(session.playing).accessibilityIdentifier("studio.poseClear")
                    }
                } else {
                    HStack {
                        Button(selected ? "Edit key" : "Add key", action: session.beginPoseKey)
                            .buttonStyle(.borderedProminent)
                            .disabled(!selected && keys.count >= StudioCharacter.maxPoseKeys)
                            .accessibilityIdentifier("studio.poseEdit")
                        Button("Delete") { session.removePoseKeys(all: false) }
                            .disabled(!selected).accessibilityIdentifier("studio.poseDelete")
                        Button("Clear region") { session.removePoseKeys(all: true) }
                            .disabled(keys.isEmpty).accessibilityIdentifier("studio.poseClear")
                    }.disabled(!session.timelineReady || session.playing)
                    HStack {
                        heading("Offset from clip")
                        Spacer()
                        Text(poseStatus).foregroundStyle(accent).font(.callout)
                    }
                    ForEach(region.axes, id: \.self) { axis in
                        stat(axis.label, String(format: axis.isLength ? "%+.1f cm" : "%+.1f°", session.poseSample[axis]))
                    }
                    Button("Compare source", systemImage: "eye", action: session.comparePoseSource)
                        .disabled(keys.isEmpty || !session.timelineReady).accessibilityIdentifier("studio.poseSource")
                    Text(keys.isEmpty ? "Choose a frame, then add a key for this region. Finger and expression keys stay independent." :
                         "Select a numbered key to edit it. Scrub while editing to move it. Hollow diamonds follow the source.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if region.lowerBody {
                Text(stepHelp).font(.callout).foregroundStyle(.secondary)
            } else if region == .leftArm || region == .rightArm {
                Text("Elbow bend stops at straight or 150°. Check clothing after moving an arm.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var stepHelp: String {
        if session.footTrack.contains(where: { $0.protected }) {
            return "Orange marks protect estimated contact. Edit in the gaps. Offsets fade near landing."
        }
        if session.poseRegion == .leftFoot || session.poseRegion == .rightFoot {
            return "Raise the heel with positive pitch or the toes with negative pitch. Check the sole from the side."
        }
        return "Lift before moving forward or sideways. Travel fades below 2 cm of lift and stops at leg reach."
    }

    private var poseMode: some View {
        HStack(spacing: 5) {
            ForEach([false, true], id: \.self) { playingClip in
                Button {
                    session.showClip(playingClip)
                } label: {
                    let selected = !session.poseTimeline && playingClip == session.animated
                    Text(session.section == .pose ? (playingClip ? "Clip" : "Standing") : (playingClip ? "Clip · \(draft.motion.title)" : "Standing pose"))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(selected ? accent.opacity(0.16) : .white.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(selected ? accent : .white)
                }.buttonStyle(.plain).accessibilityIdentifier(playingClip ? "studio.clip" : "studio.standing")
            }
            if session.section == .pose {
                Button(action: session.openPoseKeys) {
                    Text("Pose keys").frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(session.poseTimeline ? accent.opacity(0.16) : .white.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(session.poseTimeline ? accent : .white)
                }.buttonStyle(.plain).accessibilityIdentifier("studio.poseKeys")
            }
        }.disabled(session.editingKey)
    }

    @ViewBuilder private var posture: some View {
        tabs(["Arms", "Spine", "Legs"], $jointPage, "joints")
        if jointPage == "Arms" {
            heading("Left arm")
            angle("Left arm lift", \.stance.leftArm, 0...140)
            angle("Left forearm angle", \.stance.leftForearm, -75...175)
            angle("Left wrist bend", \.stance.joints.left.wristBend, -55...55)
            angle("Left wrist roll", \.stance.joints.left.wristRoll, -85...85)
            heading("Right arm")
            angle("Right arm lift", \.stance.rightArm, 0...140)
            angle("Right forearm angle", \.stance.rightForearm, -75...175)
            angle("Right wrist bend", \.stance.joints.right.wristBend, -55...55)
            angle("Right wrist roll", \.stance.joints.right.wristRoll, -85...85)
            Button("Mirror left arm") {
                var copy = draft
                copy.stance.rightArm = copy.stance.leftArm
                copy.stance.rightForearm = copy.stance.leftForearm
                copy.stance.joints.right.wristBend = copy.stance.joints.left.wristBend
                copy.stance.joints.right.wristRoll = copy.stance.joints.left.wristRoll
                session.edit(copy)
            }
        } else if jointPage == "Spine" {
            heading("Head")
            angle("Head turn", \.stance.joints.headTurn, -65...65)
            angle("Head nod", \.stance.joints.headNod, -30...35)
            angle("Head tilt", \.stance.tilt, -18...18)
            heading("Torso")
            angle("Chest turn", \.stance.joints.chestTurn, -38...38)
            angle("Forward lean", \.stance.joints.lean, -18...28)
        } else {
            slider("Foot spacing", \.stance.stance, 0.10...0.36)
            heading("Left leg")
            legControls("Left", \.stance.joints.left)
            heading("Right leg")
            legControls("Right", \.stance.joints.right)
            Text("Step and lift use leg lengths. Raising a foot bends that knee.").font(.callout).foregroundStyle(.secondary)
        }
        Button("Reset pose") { session.field(\.posture).wrappedValue = nil }
            .disabled(draft.posture == nil).accessibilityIdentifier("studio.resetPose")
        Text("A custom pose adds a separate Picture Pose clip to the scene and GLB.")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func angle(_ label: String, _ path: WritableKeyPath<StudioCharacter, Double>, _ range: ClosedRange<Double>) -> some View {
        row(label, session.field(path), range, degrees: true)
    }

    @ViewBuilder private func legControls(_ side: String, _ path: WritableKeyPath<StudioCharacter, PicturePose.Articulation.Side>) -> some View {
        HStack(spacing: 16) {
            slider("\(side) step", path.appending(path: \.step), -0.35...0.45)
            slider("\(side) lift", path.appending(path: \.lift), 0...0.4)
        }
        angle("\(side) ankle pitch", path.appending(path: \.pitch), -22...38)
        angle("\(side) foot turn", path.appending(path: \.toeOut), -20...35)
    }

    private func setting(_ key: FaceShape.Setting) -> Binding<Double> {
        Binding(get: { draft.face[key] }, set: { value in
            var face = draft.face
            face[key] = value
            session.field(\.face).wrappedValue = face
        })
    }

    @ViewBuilder private var portraitTools: some View {
        let profile = session.editingProfile
        let paired = session.contourSide == "Linked"
        let left = session.contourSide == "Left"
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "scope").foregroundStyle(accent)
                Text(profile ? "Profile sculpt" : "Front sculpt").fontWeight(.semibold)
                Spacer()
                Label("Locked", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
            }
            Text(profile
                 ? "Drag right to bring a feature forward, left to move it back. Start with Shift for fine control. Escape cancels."
                 : "Drag the dots sideways on the face. Hold Shift as you start for fine control. Escape cancels.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if let pin = session.activePin {
                let label = (pin.left ? "Left " : "Right ") + (pin.cheek ? "cheek" : "jaw")
                let feature = pin == .nose ? "Nose depth" : "Chin depth"
                Text(profile ? feature : paired ? "Both " + (pin.cheek ? "cheeks" : "jaw sides") : label)
                    .foregroundStyle(accent).fontWeight(.medium)
            }
            if !profile {
                HStack {
                    ForEach([-35, 0, 35], id: \.self) { angle in
                        Button(angle == 0 ? "Front" : "\(angle)°") { session.turnPortrait(angle) }
                            .disabled(session.angle == angle || session.sculpting)
                    }
                }
                if draft.portraitStudy == true {
                    Toggle("Drag cheeks in depth", isOn: $session.depthDrag)
                    Picker("Pin for drag", selection: $session.heldCheek) {
                        ForEach(["Neither", "Left", "Right"], id: \.self) { Text($0) }
                    }.disabled(session.sculpting)
                    Text("Drag out to increase. Linked mirrors a cheek drag except on the pinned side.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle("Clay view", isOn: Binding(get: { session.clayFace }, set: { value in
                session.clayFace = value
                session.refresh()
            }))
            if profile && session.portraitMarks.values.contains(where: { $0.occluded }) {
                Text("Hollow dots track points behind the surface. You can still drag them.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if draft.wearsHair {
                Button(session.hidePortraitHair ? "Show hair" : "Hide hair in preview",
                       systemImage: session.hidePortraitHair ? "eye" : "eye.slash") { session.togglePortraitHair() }
                    .accessibilityIdentifier("studio.portraitHair")
            }
            if !session.updating && session.portraitMarks.count < (profile ? 2 : 4) {
                Text(draft.wearsHair && !session.hidePortraitHair
                     ? "Hidden landmark? Try hiding hair or use a slider."
                     : "Some landmarks are hidden. Use the sliders below.")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(12).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
        if profile {
            row("Nose depth", session.field(\.faceDepth.nose), -1...1)
            row("Chin depth", session.field(\.faceDepth.chin), -1...1)
            Text("Depth adds to the existing shape. Zero keeps the original profile.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Reset both depths") { session.field(\.faceDepth).wrappedValue = .init() }
                .disabled(draft.faceDepth == .init()).accessibilityIdentifier("studio.profileReset")
        } else if paired {
            if draft.portraitStudy == true {
                row("Left depth", session.field(\.[contour: true].cheekDepth), -1...1)
                row("Right depth", session.field(\.[contour: false].cheekDepth), -1...1)
            }
            row("Cheek fullness", setting(.cheeks), -1...1)
            row("Jaw width", setting(.jaw), -1...1)
            Text("Linked changes the shared shape and keeps both side offsets. A shared shape change clears garment fits.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            row("Cheek prominence", session.field(\.[contour: left].cheek), -1...1)
            if draft.portraitStudy == true {
                row("Cheek depth", session.field(\.[contour: left].cheekDepth), -1...1)
            }
            row("Jaw contour", session.field(\.[contour: left].jaw), -1...1)
            Button("Reset " + session.contourSide.lowercased() + " side") { session.resetContour() }
                .disabled(draft[contour: left] == .init()).accessibilityIdentifier("studio.contourReset")
            Text("L and R follow the character. Drag either side to select it.").foregroundStyle(.secondary)
                .font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        Button("Done · Enable orbit") { session.editPortrait(false) }
            .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.portraitDone")
    }

    @ViewBuilder private var facial: some View {
        tabs(["Front", "Profile"], Binding(get: { facePage }, set: { page in
            if session.editingPortrait { session.editPortrait(false) }
            facePage = page
            session.angle = page == "Profile" ? -90 : 0
            session.portrait = true
            session.zoom = 1
            session.refresh()
        }), "facePage")
        if draft.supportsPortraitMaterials && !session.editingPortrait {
            Toggle("Natural portrait study", isOn: Binding(get: { draft.portraitStudy == true }, set: { enabled in
                session.field(\.portraitStudy).wrappedValue = enabled ? true : nil
            })).accessibilityIdentifier("studio.portraitStudy")
            if draft.portraitStudy == true {
                Text("Use Portrait materials for fine skin and brows. Switching off the study also clears its cheek depth offsets.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        let independent = facePage == "Front" && session.contourSide != "Linked"
        if !session.editingPortrait {
            Button(facePage == "Profile" ? "Edit on profile" : "Edit on face", systemImage: "scope") {
                session.editPortrait(true, profile: facePage == "Profile")
            }.buttonStyle(.borderedProminent).accessibilityIdentifier("studio.portraitEdit")
        }
        if facePage == "Front" {
            tabs(["Linked", "Left", "Right"], $session.contourSide, "contourSide")
        }
        if session.editingPortrait {
            portraitTools
        } else {
            StudioFaceMap(face: session.field(\.face), profile: facePage == "Profile", editing: session.editing, session: session)
                .id(facePage)
        }
        if independent && !session.editingPortrait {
            let left = session.contourSide == "Left"
            HStack {
                Text("\(session.contourSide) • Rest shape").fontWeight(.semibold)
                Spacer()
                Button("Reset \(session.contourSide)") { session.resetContour() }
                    .disabled(draft[contour: left] == .init())
                    .accessibilityIdentifier("studio.contourReset")
            }
            row("Cheek prominence", session.field(\.[contour: left].cheek), -1...1)
            row("Jaw contour", session.field(\.[contour: left].jaw), -1...1)
            Text("Sides follow the character. Linked keeps both offsets. Escape cancels a drag.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if !session.editingPortrait {
            if draft.hasContours {
                HStack {
                    Text("Side offsets retained").font(.caption)
                    Spacer()
                    Button("Clear both offsets") {
                        var copy = draft
                        copy[contour: true] = .init()
                        copy[contour: false] = .init()
                        session.edit(copy)
                    }.accessibilityIdentifier("studio.contourClear")
                }
            } else if facePage == "Front" {
                Text("Shape both sides, or select a side to sculpt cheek and jaw.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            sharedFeatures
        }
    }

    @ViewBuilder private var sharedFeatures: some View {
        let groups = FaceShape.groups.filter { draft.face.style == .anime || $0.title != "Brows" }
        Picker("Features", selection: $group) {
            ForEach(groups, id: \.title) { item in Text(item.title).tag(item.title) }
        }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
        let settings = groups.first(where: { $0.title == group })?.settings ?? groups[0].settings
        ForEach(settings.filter { draft.face.supportedSettings.contains($0) }) { key in
            row(key.title, setting(key), -1...1).help(key.help)
        }
    }

    private var eyeTiming: Bool { session.performing && eyesOpen }

    private func currentEye(_ left: Bool) -> StudioCharacter.EyeCue {
        eyeTiming ? session.eyeSample(left: left) : draft.baseEye(left: left)
    }

    private var eyeKeyStrip: some View {
        let keys = session.eyeKeys
        let frame = session.timelineFrame
        let left = session.eyeLeft
        let selected = session.eyeSelected
        let ready = session.timelineReady && !session.playing
        let full = keys.count >= StudioCharacter.maxEyeKeys
        let sample = session.eyeSample(left: left)
        let other = draft.eyeKeys(left: !left, last: session.frameCount)
        let canMatch = other.count < StudioCharacter.maxEyeKeys || other.contains { $0.frame == frame }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Motion", selection: session.field(\.motion)) {
                    ForEach(StudioCharacter.motions) { move in
                        Text(move.title + (draft.keyedEyes.contains(move) ? " ◆" : "")).tag(move)
                    }
                }.labelsHidden().fixedSize()
                Spacer()
                Text(session.timelineReady ? "F\(frame) / \(session.frameCount)" : "Preparing…").monospacedDigit()
                Button { session.playing.toggle(); session.refresh() } label: {
                    Image(systemName: session.playing ? "pause.fill" : "play.fill")
                }.disabled(!session.timelineReady).accessibilityIdentifier("studio.eyesPlay")
            }
            timelineTransport("eyes")
            tabs(["Left", "Right"], Binding(get: { session.eyeLeft ? "Left" : "Right" },
                set: { session.eyeLeft = $0 == "Left" }), "keyEye")
            HStack(spacing: 4) {
                if keys.isEmpty { Text("No keys on this eye").foregroundStyle(.secondary) }
                ForEach(keys, id: \.frame) { key in
                    Button { session.seekTimeline(key.frame) } label: {
                        Text("\(key.frame)").font(.callout).monospacedDigit().frame(minWidth: 22).padding(3)
                            .background(key.frame == frame ? accent : .white.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
                            .foregroundStyle(key.frame == frame ? .black : .white)
                    }.buttonStyle(.plain).accessibilityIdentifier("studio.eyeKey.\(key.frame)")
                }
                Spacer(minLength: 0)
                Text("\(keys.count)/\(StudioCharacter.maxEyeKeys)").font(.callout).foregroundStyle(.secondary)
            }.frame(height: 23)
            HStack(spacing: 6) {
                Button("Add key") { session.changeEye(.add(sample), left: left) }
                    .buttonStyle(.borderedProminent).disabled(selected || full).accessibilityIdentifier("studio.eyeAdd")
                Button("Copy") { session.copyEye() }.accessibilityIdentifier("studio.eyeCopy")
                Button(selected ? "Replace" : "Paste") {
                    if let source = session.copiedEye { session.setEye(source.cue, left: left) }
                }.disabled(session.copiedEye == nil || (!selected && full)).accessibilityIdentifier("studio.eyePaste")
                Button("Remove") { session.changeEye(.delete, left: left) }
                    .disabled(!selected).accessibilityIdentifier("studio.eyeRemove")
            }.controlSize(.small).disabled(!ready)
            HStack {
                Text(selected ? "Edit \(left ? "L" : "R") · F\(frame)" : "Add a key to edit")
                    .fontWeight(.semibold).foregroundStyle(selected ? accent : Color.secondary)
                Spacer()
                if let copy = session.copiedEye {
                    Text("Copy · \(copy.motion.title) \(copy.left ? "L" : "R")\(copy.frame)").foregroundStyle(.secondary)
                }
            }.font(.callout)
            HStack(spacing: 6) {
                Button(left ? "Link L → R" : "Link R → L") { session.setEye(sample, left: !left) }
                    .disabled(!selected || !canMatch).accessibilityIdentifier("studio.eyeLink")
                    .help("Copy the selected key to the other eye at this frame only")
                Button("Use base") { session.setEye(draft.baseEye(left: left), left: left) }
                    .disabled(!selected).accessibilityIdentifier("studio.eyeBase")
                Button(left ? "Clear L" : "Clear R") { session.changeEye(.clear, left: left) }
                    .disabled(keys.isEmpty).accessibilityIdentifier("studio.eyeClear")
            }.controlSize(.small).disabled(!ready)
        }
    }

    private var eyeEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            gazePad
            HStack {
                Button("↖  Glance") { aim([-0.70, 0.42]) }.accessibilityIdentifier("studio.eyeGlanceL")
                Spacer()
                Button("Center") { aim(.zero) }.accessibilityIdentifier("studio.eyeCenter")
                Spacer()
                Button("Glance  ↗") { aim([0.70, 0.42]) }.accessibilityIdentifier("studio.eyeGlanceR")
            }
            fineEye("Left / right", 0)
            fineEye("Down / up", 1)
            fineEye("Squint", 2)
        }
    }

    private var timedEyes: some View {
        VStack(alignment: .leading, spacing: 10) {
            eyeKeyStrip
            eyeEditor.disabled(!session.eyeSelected || session.playing)
            Text("L and R are the character’s sides. Positive X aims to their left. Link copies this frame only. Use base resets this key. Clear removes this eye’s keys on this clip.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let warning = session.omittedPerformances { Text(warning).font(.callout).foregroundStyle(.orange) }
        }
    }

    // Linking is explicit. Merely selecting an eye never changes the recipe.
    private var editEye: Bool? {
        if eyeTiming { return session.eyeLeft }
        if eyeSide == "Right" { return false }
        if eyeSide == "Left" || draft.look(left: true) != draft.look(left: false)
            || draft[.squint, left: true] != draft[.squint, left: false] { return true }
        return nil
    }

    private var eyeSelection: Binding<String> {
        Binding(get: { editEye.map { $0 ? "Left" : "Right" } ?? "Linked" }, set: { mode in
            if mode == "Linked", let left = editEye {
                var copy = draft
                copy.look(copy.look(left: left))
                copy[.squint, left: !left] = copy[.squint, left: left]
                session.edit(copy)
            }
            eyeSide = mode
        })
    }

    private func eyeValue(_ axis: Int) -> Binding<Double> {
        let side = editEye, left = side ?? true
        return Binding(get: {
            let cue = currentEye(left)
            return axis == 2 ? cue.squint : cue.gaze[axis]
        }, set: { value in
            if eyeTiming {
                guard session.eyeSelected else { return }
                var cue = session.eyeSample(left: left)
                if axis == 2 { cue.squint = value } else { cue.gaze[axis] = value }
                session.setEye(cue, left: left)
                return
            }
            var copy = draft
            if axis == 2 {
                if let side { copy[.squint, left: side] = value }
                else { copy.fittings.squint = value; copy.controls.squintSide = 0 }
            } else {
                var point = copy.look(left: left)
                point[axis] = value
                copy.look(point, left: side)
            }
            session.edit(copy)
        })
    }

    private func aim(_ point: SIMD2<Double>) {
        session.aimEye(point, left: editEye)
    }

    private var gazePad: some View {
        GeometryReader { box in
            let pad = CharacterStudioSession.GazePad(box.size)
            let mid = pad.mid, rx = pad.rx, ry = pad.ry
            let active = editEye ?? true
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.28))
                Path { path in
                    for scale in [-1.0, -0.5, 0, 0.5, 1] {
                        let x = mid.x + scale * rx, y = mid.y + scale * ry
                        path.move(to: .init(x: x, y: 14))
                        path.addLine(to: .init(x: x, y: mid.y + ry))
                        path.move(to: .init(x: 14, y: y))
                        path.addLine(to: .init(x: mid.x + rx, y: y))
                    }
                }.stroke(.white.opacity(0.12), lineWidth: 1)
                Circle().stroke(.white.opacity(0.55)).frame(width: 10, height: 10)
                let gap = currentEye(true).gaze - currentEye(false).gaze
                let close = abs(gap.x * rx) < 22 && abs(gap.y * ry) < 22
                ForEach([!active, active], id: \.self) { left in
                    let v = currentEye(left).gaze
                    let color = left ? accent : Color.orange
                    let both = gap == .zero
                    if left == active || !both {
                        let x = pad.point(v).x, y = pad.point(v).y
                        Path { path in
                            path.move(to: mid)
                            path.addLine(to: CGPoint(x: x, y: y))
                        }.stroke(color.opacity(0.65), lineWidth: 1.5)
                        let offset = !both && close && left != active ? (x > mid.x ? -30.0 : 30.0) : 0.0
                        if offset != 0 {
                            Path { path in
                                path.move(to: .init(x: x, y: y))
                                path.addLine(to: .init(x: x + offset, y: y))
                            }.stroke(color, lineWidth: 1)
                            Circle().fill(color).frame(width: 4, height: 4).position(x: x, y: y)
                        }
                        Text(both ? "LR" : left ? "L" : "R").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.black).frame(width: 21, height: 21).background(color, in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: left == active ? 2 : 0))
                            .position(x: x + offset, y: y)
                    }
                }
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    session.dragEye(drag.location, in: box.size, left: editEye)
                }.onEnded { _ in session.editing(false) })
                .onDisappear { session.editing(false) }
        }.frame(height: eyeTiming ? 105 : 146)
    }

    private func fineEye(_ title: String, _ axis: Int) -> some View {
        let value = eyeValue(axis), minimum = axis == 2 ? 0.0 : -1.0
        return VStack(spacing: 2) {
            HStack(spacing: 7) {
                Text(title)
                Spacer()
                Button { value.wrappedValue = max(minimum, value.wrappedValue - 0.01) } label: { Image(systemName: "minus") }
                    .accessibilityIdentifier("studio.eyeMinus\(axis)").accessibilityLabel("Decrease " + title)
                Text(String(format: "%.2f", value.wrappedValue)).foregroundStyle(accent)
                    .monospacedDigit().frame(width: 41)
                Button { value.wrappedValue = min(1, value.wrappedValue + 0.01) } label: { Image(systemName: "plus") }
                    .accessibilityIdentifier("studio.eyePlus\(axis)").accessibilityLabel("Increase " + title)
            }
            Slider(value: value, in: minimum...1, onEditingChanged: session.editing)
                .controlSize(.small).accessibilityLabel(title).accessibilityIdentifier("studio.eyeSlider\(axis)")
        }
    }

    private var eyePanel: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("Gaze & squint", systemImage: "eye").font(.title3.bold())
                Spacer()
                Text(draft.face.style == .natural ? "Natural" : "Illustrated").foregroundStyle(accent)
            }
            tabs(["Linked", "Left", "Right"], eyeSelection, "eyeSide")
            Text(editEye == nil ? "Both eyes move together." : "Linked copies the selected eye to both sides.")
                .font(.callout).foregroundStyle(.secondary)
            eyeEditor
            Divider()
            HStack {
                Button(editEye.map { $0 ? "Reset left" : "Reset right" } ?? "Reset both") {
                    var copy = draft
                    copy.resetEyes(left: editEye)
                    session.edit(copy)
                }.accessibilityIdentifier("studio.eyeReset")
                Spacer()
                Text("± 0.01").monospacedDigit().foregroundStyle(.secondary)
            }
            Text("Drag in front view. L and R are the character’s sides. Use Eye keys for timed changes. Blink keys still close the lids.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var expression: some View {
        tabs(["Base", "Eyes", "Eye keys", "Performance"], Binding(get: {
            if session.performing { return eyesOpen ? "Eye keys" : "Performance" }
            return eyesOpen ? "Eyes" : "Base"
        }, set: { page in
            eyesOpen = page == "Eyes" || page == "Eye keys"
            session.faceMode(page == "Performance" || page == "Eye keys")
        }), "faceMode")
        if eyeTiming {
            timedEyes
        } else if session.performing {
            faceTimeline
        } else if eyesOpen {
            eyePanel
        } else {
            baseExpression
            Text("Base values apply to the standing pose and unkeyed motions. Add timed changes in Performance.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var faceTimeline: some View {
        let keys = session.faceKeys
        let frame = session.timelineReady ? session.timelineFrame : 0
        let selected = session.faceKey != nil
        let last = max(1, session.frameCount)
        let editable = selected && !session.playing
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Picker("Motion", selection: session.field(\.motion)) {
                    ForEach(StudioCharacter.motions) { move in
                        Text(move.title + (draft.keyedMotions.contains(move) ? " ◆" : "")).tag(move)
                    }
                }.labelsHidden().fixedSize()
                Spacer()
                if session.timelineReady {
                    Text("Frame \(frame) / \(last)").fontWeight(.medium).monospacedDigit()
                } else {
                    Text("Preparing…").foregroundStyle(.secondary)
                }
                Button { session.playing.toggle(); session.refresh() } label: {
                    Image(systemName: session.playing ? "pause.fill" : "play.fill").frame(width: 15)
                }.disabled(!session.timelineReady).accessibilityLabel(session.playing ? "Pause" : "Play")
                    .accessibilityIdentifier("studio.facePlay")
            }
            faceGraph(keys, frame: frame, last: last)
            timelineTransport("face")
            HStack(spacing: 5) {
                if keys.isEmpty {
                    Text("No poses yet · \(StudioCharacter.maxFaceKeys) available").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(keys, id: \.frame) { point in
                    Button { session.seekTimeline(point.frame) } label: {
                        Text("\(point.frame)").monospacedDigit().frame(minWidth: 22).padding(4)
                            .background(point.frame == frame ? accent : .white.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
                            .foregroundStyle(point.frame == frame ? .black : .white)
                    }.buttonStyle(.plain).font(.callout).accessibilityLabel("Pose at frame \(point.frame)")
                        .accessibilityIdentifier("studio.faceKey.\(point.frame)")
                }
            }.frame(height: 23)
            HStack(spacing: 7) {
                Button("Add pose") { session.changeFace(.add(session.faceSample)) }
                    .buttonStyle(.borderedProminent).disabled(selected || keys.count >= StudioCharacter.maxFaceKeys)
                    .accessibilityIdentifier("studio.faceAdd")
                Button("Copy") { session.copyFace() }.accessibilityIdentifier("studio.faceCopy")
                Button(selected ? "Replace" : "Paste") {
                    if let source = session.copiedFace {
                        session.changeFace(selected ? .replace(source.pose) : .add(source.pose))
                    }
                }.disabled(session.copiedFace == nil || (!selected && keys.count >= StudioCharacter.maxFaceKeys))
                    .accessibilityIdentifier(selected ? "studio.faceReplace" : "studio.facePaste")
                Button("Delete") { session.changeFace(.delete) }.disabled(!selected)
                    .accessibilityIdentifier("studio.faceDelete")
            }.controlSize(.small).disabled(!session.timelineReady || session.playing)
            if let source = session.copiedFace {
                Text("\(selected ? "Replace with" : "Paste from") \(source.motion.title) frame \(source.frame)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Text(session.playing ? "Playing" : selected ? "Edit pose · \(frame)" : "Between poses")
                    .fontWeight(.semibold).foregroundStyle(selected ? accent : .white)
                Spacer()
                Text("\(keys.count) / \(StudioCharacter.maxFaceKeys)").foregroundStyle(.secondary).monospacedDigit()
            }
            if !selected && !session.playing {
                Text(keys.count >= StudioCharacter.maxFaceKeys ? "Delete a pose to free a slot." : "Add a pose here to edit these values.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Group {
                facePair("Smile", \.smileL, \.smileR)
                facePair("Eyelid", \.lidL, \.lidR)
                facePair("Brow", \.browL, \.browR, -1...1)
                row("Jaw", session.faceField(\.jaw), 0...1)
                HStack {
                    Button("Blink") {
                        var pose = session.faceSample
                        pose.lidL = 1; pose.lidR = 1
                        session.changeFace(.replace(pose))
                    }.accessibilityIdentifier("studio.faceBlink")
                    Button("Grin") {
                        var pose = session.faceSample
                        pose.smileL = 1; pose.smileR = 0.7; pose.jaw = 0.55
                        session.changeFace(.replace(pose))
                    }.accessibilityIdentifier("studio.faceGrin")
                    Button("Use base") { session.changeFace(.replace(draft.baseFacePose)) }
                        .accessibilityIdentifier("studio.faceBase")
                }.controlSize(.small)
            }.disabled(!editable)
            Toggle("Fitted teeth", isOn: session.field(\.teeth)).accessibilityIdentifier("studio.faceTeeth")
            Text("Poses override automatic blinks on this clip. Inner brow lift and jaw opening are shared. Teeth move with the jaw.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Speed changes retime poses. Only \(draft.motion == .idle ? "Idle" : draft.motion.title + " and Idle") deliver facial animation. GLB bakes the morphs.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func facePair(_ title: String, _ left: WritableKeyPath<StudioCharacter.FacePose, Double>,
                          _ right: WritableKeyPath<StudioCharacter.FacePose, Double>,
                          _ range: ClosedRange<Double> = 0...1) -> some View {
        HStack(spacing: 14) {
            row("\(title) L", session.faceField(left), range)
            row("\(title) R", session.faceField(right), range)
        }
    }

    private func faceGraph(_ keys: [StudioCharacter.FaceKey], frame: Int, last: Int) -> some View {
        let poses = (0...last).map { draft.facePose(frame: $0, last: last) }
        let warm = Color(red: 1, green: 0.74, blue: 0.38)
        return VStack(spacing: 5) {
            HStack(spacing: 10) {
                Label("Smile", systemImage: "minus").foregroundStyle(accent)
                Label("Eyelid", systemImage: "minus").foregroundStyle(warm)
                Spacer()
                Text("L solid · R dashed").foregroundStyle(.secondary)
            }.font(.caption)
            GeometryReader { bounds in
                Canvas { context, size in
                    let width = max(1, size.width - 16)
                    func x(_ i: Int) -> CGFloat { 8 + width * CGFloat(i) / CGFloat(last) }
                    for i in 0...8 {
                        var line = Path()
                        let u = 8 + width * CGFloat(i) / 8
                        line.move(to: CGPoint(x: u, y: 6))
                        line.addLine(to: CGPoint(x: u, y: size.height - 5))
                        context.stroke(line, with: .color(.white.opacity(0.08)))
                    }
                    func curve(_ key: KeyPath<StudioCharacter.FacePose, Double>, _ color: Color, _ dashed: Bool) {
                        var path = Path()
                        for (i, point) in poses.enumerated() {
                            let y = 8 + (size.height - 24) * (1 - point[keyPath: key])
                            let p = CGPoint(x: x(i), y: y)
                            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                        }
                        context.stroke(path, with: .color(color.opacity(dashed ? 0.78 : 1)),
                                       style: StrokeStyle(lineWidth: 1.6, dash: dashed ? [4, 3] : []))
                    }
                    curve(\.smileL, accent, false)
                    curve(\.smileR, accent, true)
                    curve(\.lidL, warm, false)
                    curve(\.lidR, warm, true)
                    context.fill(Path(CGRect(x: x(frame) - 1, y: 2, width: 2, height: size.height - 4)), with: .color(.white))
                    for point in keys {
                        let a = x(point.frame), b = size.height - 7
                        var diamond = Path()
                        diamond.addLines([CGPoint(x: a-4, y: b), CGPoint(x: a, y: b-4), CGPoint(x: a+4, y: b), CGPoint(x: a, y: b+4)])
                        diamond.closeSubpath()
                        context.fill(diamond, with: .color(point.frame == frame ? .white : accent))
                    }
                }.background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        let index = Int(((event.location.x - 8) / max(1, bounds.size.width - 16) * Double(last)).rounded())
                        if index != session.timelineFrame { session.seekTimeline(index) }
                    })
            }.frame(height: 62)
        }
    }

    @ViewBuilder private var baseExpression: some View {
        heading("Mouth")
        pair("Smile", .smile)
        slider("Open jaw", \.jaw)
        heading("Eyes")
        pair("Blink", .eyelid)
        slider("Brows", \.brows, -1...1)
        if draft.face.style == .anime {
            pair("Squint", .squint)
            if draft.look(left: true) == draft.look(left: false) {
                slider("Gaze left / right", \.gaze, -1...1)
                slider("Gaze down / up", \.fittings.lookUp, -1...1)
            } else {
                Button("Edit separate gaze") { eyesOpen = true }
            }
        }
        Toggle("Fitted teeth", isOn: session.field(\.teeth))
        Toggle("Blink during motion", isOn: session.field(\.autoBlink))
        Button("Neutral expression") {
            var copy = draft
            copy.smile = 0; copy.brows = 0; copy.blink = 0; copy.jaw = 0; copy.resetEyes()
            copy.fittings.asymmetricSmile = 0; copy.fittings.wink = 0
            session.edit(copy)
        }
    }

    private func pair(_ title: String, _ pair: StudioCharacter.Pair) -> some View {
        HStack(spacing: 13) {
            slider("\(title) L", \.[pair, left: true])
            slider("\(title) R", \.[pair, left: false])
        }
    }

    private func tint(_ title: String, _ path: WritableKeyPath<StudioCharacter, SIMD3<Double>>) -> some View {
        ColorPicker(title, selection: Binding(get: {
            let c = draft[keyPath: path]
            return Color(.sRGBLinear, red: c.x, green: c.y, blue: c.z)
        }, set: { color in
            let c = color.resolve(in: EnvironmentValues())
            let rgb = SIMD3(Double(c.linearRed), Double(c.linearGreen), Double(c.linearBlue))
            session.field(path).wrappedValue = simd_clamp(rgb, .zero, .one)
        }), supportsOpacity: false)
    }

    @ViewBuilder private var surfaces: some View {
        if draft.supportsPortraitMaterials {
            Toggle("Portrait materials", isOn: Binding(
                get: { session.recipe.portraitMaterials == true },
                set: { session.savePortraitMaterials($0) }
            ))
            .accessibilityIdentifier("studio.savePortraitMaterials")
            Text(draft.wearsHair && draft.strandHair != nil
                 ? "Save detailed eyes and skin with the character. Windblown strands are set in Hair."
                 : "Save detailed eyes, skin and supported hair with the character. GLB uses fitted locks instead of strands.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
        }
        heading("Complexion")
        tint("Skin", \.skin)
        slider("Roughness", \.roughness)
        slider("Subsurface scattering", \.scatter)
        Divider()
        heading("Eyes")
        tint("Iris color", \.eyes)
        if draft.face.style == .anime {
            row("Iris size", setting(.iris), -1...1)
            row("Catchlights", setting(.highlight), -1...1)
        }
    }

    @ViewBuilder private var grooming: some View {
        Toggle("Fitted hair", isOn: session.field(\.wearsHair))
        if hairPage != "Comb" || draft.layers == nil || draft.strandHair != nil { tint("Hair color", \.hair) }
        if draft.wearsHair { StudioStrandControls(session: session) }
        if draft.wearsHair && draft.strandHair == nil {
            Picker("Style", selection: session.field(\.layers)) {
                Text("Sculpted").tag(LayeredCut?.none)
                ForEach(LayeredCut.allCases) { cut in Text(cut.title).tag(Optional(cut)) }
            }
            if draft.layers != nil {
                if hairPage != "Comb" { slider("Fringe over eyes", \.fringe) }
                tabs(["Guides", "Comb", "Finish"], $hairPage, "hairPage")
                if hairPage == "Comb" {
                    if let layer = session.combTarget {
                        combPanel(layer)
                    } else {
                        Text("Fitting guides…").foregroundStyle(.secondary)
                    }
                } else if hairPage == "Finish" {
                    slider("Highlight position", \.fittings.tones.shineHeight)
                    slider("Shine", \.fittings.tones.shineStrength)
                    slider("Root shade", \.fittings.tones.darkness)
                    slider("Swing", \.swing)
                    slider("Stiffness", \.stiffness)
                } else if let layer = session.hairLayers.first(where: { $0.name == layerName }) ?? session.hairLayers.first {
                    groom(layer)
                }
            } else {
                Button("Use Layered cut for combing") {
                    session.field(\.layers).wrappedValue = .layered
                    hairPage = "Comb"
                }.accessibilityIdentifier("studio.combLayered")
                Picker("Cut", selection: session.field(\.cut)) {
                    ForEach(HairStyle.Cut.allCases) { cut in Text(cut.title).tag(cut) }
                }
                slider("Length", \.length, 0.3...3)
                slider("Volume", \.volume, 0.3...2.5)
                slider("Part", \.part, -1...1)
                slider("Curl", \.curl)
            }
        }
    }

    private func combPanel(_ layer: HairLayer) -> some View {
        let indices = Set(layer.guides.indices)
        let chosen = session.combSelection.intersection(indices)
        let side = session.combSide(layer)
        let groom = draft[groom: layer.name]
        let both = layer.isMirrored && session.combMirror
        let protected = chosen.contains(where: groom.isLocked)
        let lengths = chosen.map { Int((100 * groom.lengthScale($0, side: side)).rounded()) }
        let low = lengths.min() ?? 0, high = lengths.max() ?? 0
        let changed = chosen.contains { i in
            groom.combed(i, side: side) || (both && groom.combed(i, side: side == .left ? .right : .left))
        }
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Picker("Layer", selection: Binding(get: { layer.name }, set: { session.chooseCombLayer($0) })) {
                    ForEach(session.combLayers, id: \.name) { item in Text(item.name).tag(item.name) }
                }.labelsHidden()
                tabs(["Front", "Profile"], $session.combView, "combView").frame(width: 124)
            }
            if layer.isMirrored {
                HStack {
                    tabs(["Left", "Right"], Binding(get: { session.combRight ? "Right" : "Left" },
                        set: { session.combRight = $0 == "Right" }), "combSide").frame(width: 152)
                    Spacer()
                    Toggle("Mirror edits", isOn: $session.combMirror)
                        .accessibilityIdentifier("studio.combMirror")
                }
            }
            HStack(spacing: 6) {
                Text("\(chosen.count)/\(indices.count) selected").foregroundStyle(accent).fontWeight(.semibold)
                Button(protected ? "Unlock" : "Lock") {
                    session.setGuideLock(!protected, layer: layer, indices: chosen)
                }.disabled(chosen.isEmpty).accessibilityIdentifier("studio.combLock")
                    .help("Protect the selected guide numbers on both sides. The roots still follow the head.")
                Spacer()
                Button("All") { session.combSelection = indices }.accessibilityIdentifier("studio.combAll")
                Button("None") { session.combSelection = [] }.accessibilityIdentifier("studio.combNone")
            }.controlSize(.small)
            ForEach(Array(stride(from: 0, to: indices.count, by: 9)), id: \.self) { start in
                HStack(spacing: 4) {
                    ForEach(start..<min(start + 9, indices.count), id: \.self) { i in
                        Button { session.toggleGuide(i) } label: {
                            HStack(spacing: 1) {
                                Text("\(i + 1)")
                                if groom.isLocked(i) { Image(systemName: "lock.fill").font(.caption2) }
                            }.fontWeight(.semibold).frame(maxWidth: 44).frame(height: 24)
                                .foregroundStyle(chosen.contains(i) ? Color.black : Color.white)
                                .background(chosen.contains(i) ? accent : .white.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
                        }.buttonStyle(.plain).accessibilityIdentifier("studio.combGuide.\(i)")
                    }
                }
            }
            StudioCombMap(session: session, layer: layer, grooming: groom, side: side, selection: chosen,
                          profile: session.combView == "Profile")
                .frame(height: 202).accessibilityLabel("Fitted lock guides")
            tabs(["Sweep", "Length"], $session.combTool, "combTool")
            HStack(spacing: 6) {
                Text(chosen.isEmpty ? "Select tips" : low == high ? "Length \(low)%" : "\(low)–\(high)%")
                    .monospacedDigit()
                Spacer()
                Button("−5%") { session.changeComb(length: -0.05) }.accessibilityIdentifier("studio.combShorter")
                Button("+5%") { session.changeComb(length: 0.05) }.accessibilityIdentifier("studio.combLonger")
                Button(both ? "Reset both" : "Reset") { session.changeComb(reset: true) }
                    .disabled(!changed).accessibilityIdentifier("studio.combReset")
            }.controlSize(.small).disabled(chosen.isEmpty || protected)
            if protected {
                Text("Unlock or deselect protected guides to edit this selection.").font(.callout).foregroundStyle(.orange)
            }
            Text(session.combTool == "Length" ? "Drag up to grow or down to trim. Guide length 65–145%. Esc cancels." :
                "Click tips to select. Drag on the map to comb. Dashed lines show the original. Esc cancels.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if both {
                Text("Edits affect both sides. Existing differences stay.").font(.callout).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private func groom(_ layer: HairLayer) -> some View {
        let index = max(0, min(guide, layer.guides.count - 1))
        let original = draft.layers?.validationLayers.first { $0.name == layer.name } ?? layer
        let adjustment = session.field(\.[groom: layer.name])
        let locked = adjustment.wrappedValue.isLocked(index)
        let split = original.isMirrored && original.kind == .locks
        let side = split ? StudioCharacter.Groom.Side(rawValue: lockSide) ?? .linked : .linked
        let canBend = original.guides.indices.contains(index) && original.guides[index].count > 2
        let isBend = handle == "Bend" && canBend
        let offset = session.field(\.[groom: layer.name][guide: index, side: side, bend: isBend])
        let selection = Binding<String>(get: { layer.name }, set: {
            layerName = $0; guide = 0; lockSide = "Linked"; handle = "Tip"
        })
        Picker("Layer", selection: selection) {
            ForEach(session.hairLayers, id: \.name) { item in Text(item.name).tag(item.name) }
        }
        HStack {
            ForEach(["Fringe", "Side Locks"], id: \.self) { name in
                if session.hairLayers.contains(where: { $0.name == name }) {
                    Button(name) { selection.wrappedValue = name }.accessibilityIdentifier("studio.layer.\(name)")
                }
            }
            Spacer()
            if !layer.guides.isEmpty {
                Button {
                    session.setGuideLock(!locked, layer: layer, indices: [index])
                } label: {
                    Image(systemName: locked ? "lock.fill" : "lock.open")
                }.accessibilityIdentifier("studio.guideLock")
                    .accessibilityLabel(locked ? "Unlock guide" : "Lock guide")
                    .help("Lock the tip, bend and comb on both sides. Head fitting and layer settings stay live.")
                Stepper("Guide \(index + 1)/\(layer.guides.count)",
                        value: Binding(get: { index }, set: { guide = $0 }), in: 0...(layer.guides.count - 1))
                    .disabled(layer.guides.count == 1)
            }
        }
        if !layer.guides.isEmpty {
            if split { tabs(["Linked", "Left", "Right"], $lockSide, "lockSide") }
            if canBend { tabs(["Tip", "Bend"], $handle, "lockHandle") }
            StudioTipPad(tip: offset, bend: isBend, editing: session.editing)
                .disabled(locked)
                .id("\(layer.name)-\(index)-\(side.rawValue)-\(isBend)")
            row(isBend ? "Bend depth" : "Tip depth", offset.z, -0.5...0.5).disabled(locked)
            HStack {
                Button("Reset handle") { offset.wrappedValue = .zero }.disabled(locked || offset.wrappedValue == .zero)
                    .accessibilityIdentifier("studio.resetHandle")
                Button("Reset layer") { adjustment.wrappedValue = .init() }
                    .disabled(adjustment.wrappedValue == .init() || adjustment.wrappedValue.lockedGuides != nil)
            }
            if adjustment.wrappedValue.lockedGuides != nil {
                Text("Unlock all guides before resetting the layer.").font(.callout).foregroundStyle(.secondary)
            }
            if split {
                Text("Linked moves the pair. Left and Right add offsets on the character’s own side.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        ForEach(HairLayerSetting.all.filter { $0.kinds.contains(layer.kind) }) { setting in
            let value = Binding<Double>(get: {
                adjustment.wrappedValue.numbers[setting.key] ?? setting.get(original)
            }, set: { newValue in
                var copy = draft
                let number = setting.isWhole ? newValue.rounded() : newValue
                copy[groom: layer.name].numbers[setting.key] = number == setting.get(original) ? nil : number
                do {
                    try copy.validate()
                    adjustment.wrappedValue = copy[groom: layer.name]
                } catch { session.notice = error.localizedDescription }
            })
            row(setting.title, value, setting.range).help(setting.words)
        }
    }

    private func contactPlot(_ check: StudioCharacter.MotionReview, frame: Int) -> some View {
        let before = check.before.timeline, after = check.after.timeline
        let trim = fitSurface == "Trim"
        let a = before.map { trim ? $0.trimInside : $0.inside }
        let b = after.map { trim ? $0.trimInside : $0.inside }
        let peak = Double(max(1, a.max() ?? 0, b.max() ?? 0))
        let span = Double(max(1, before.count - 1))
        let increases = before.indices.filter { after[$0].trimInside > before[$0].trimInside }
        let fabricIncreases = before.indices.filter { after[$0].inside > before[$0].inside }
        return VStack(spacing: 5) {
            HStack {
                tabs(["Fabric", "Trim"], $fitSurface, "fitSurface").frame(width: 118)
                Spacer()
                Text("Inside")
                Text("\(a[frame])").foregroundStyle(.orange)
                Text("→")
                Text("\(b[frame])").foregroundStyle(b[frame] <= a[frame] ? accent : .orange)
            }.font(.callout).monospacedDigit()
            GeometryReader { bounds in
                Canvas { context, size in
                    func line(_ points: [Int], color: Color) {
                        var path = Path()
                        for (i, point) in points.enumerated() {
                            let x = size.width * Double(i) / span
                            let y = (size.height - 6) * (1 - Double(point) / peak) + 3
                            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        context.stroke(path, with: .color(color), lineWidth: 1.6)
                    }
                    line(a, color: .orange)
                    line(b, color: accent)
                    let x = size.width * Double(frame) / span
                    context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(.white))
                }
                .background(.black.opacity(0.18)).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let index = Int((span * drag.location.x / max(1, bounds.size.width)).rounded())
                    if frame != index { session.compareFit(session.showingFit, frame: index) }
                })
                .help("Drag to inspect any frame. Orange is before fitting and green is after.")
            }.frame(height: 46)
            if !fabricIncreases.isEmpty || !increases.isEmpty {
                HStack(spacing: 8) {
                    Text("More inside").foregroundStyle(.secondary)
                    ForEach(["Fabric", "Trim"], id: \.self) { surface in
                        let frames = surface == "Fabric" ? fabricIncreases : increases
                        if let first = frames.first {
                            Button {
                                fitSurface = surface
                                session.compareFit(session.showingFit, frame: frames.first { $0 > frame } ?? first)
                            } label: {
                                Label("\(surface) \(frames.count)f", systemImage: "arrow.right.circle")
                            }.buttonStyle(.plain).foregroundStyle(.orange)
                                .help("Jump to the next frame with more \(surface.lowercased()) intersections.")
                                .accessibilityIdentifier(surface == "Fabric" ? "studio.fabricIncrease" : "studio.trimIncrease")
                        }
                    }
                }.font(.callout)
            }
        }
    }

    private func fitRegions(_ check: StudioCharacter.MotionReview) -> some View {
        let trim = fitSurface == "Trim"
        let result = session.showingFit ? check.after : check.before
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Worst \(fitSurface.lowercased()) gap across clip").fontWeight(.medium)
                Spacer()
                if session.fitRegion != nil {
                    Button("Show all") { session.focusFit(nil, trim: trim) }
                        .buttonStyle(.plain).foregroundStyle(accent).accessibilityIdentifier("studio.fitOverview")
                }
            }.font(.callout)
            LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 6) {
                ForEach(StudioCharacter.Clearance.Region.allCases, id: \.self) { region in
                    let peak = result.lowest(region, trim: trim)
                    let selected = session.fitRegion == region
                    Button { session.focusFit(region, trim: trim) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(region.rawValue).fontWeight(.medium)
                            if let peak {
                                Text(String(format: "%.1f mm  ·  F%d", peak.gap, peak.frame))
                                    .foregroundStyle(peak.gap < -0.01 ? Color.orange : accent).monospacedDigit()
                            } else { Text("No samples").foregroundStyle(.secondary) }
                        }
                        .font(.callout).padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(selected ? accent.opacity(0.14) : .white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? accent : .clear))
                    }.buttonStyle(.plain).disabled(peak == nil)
                        .accessibilityIdentifier("studio.fitRegion." + region.rawValue)
                        .help("Jump to the lowest gap and zoom in. Regions follow the strongest skin joint.")
                }
            }
        }
        .onChange(of: fitSurface) { if session.fitRegion != nil { session.focusFit(nil, trim: trim) } }
    }

    @ViewBuilder private func fitComparison(_ check: StudioCharacter.MotionReview) -> some View {
        let before = check.before, after = check.after
        let frame = session.inspectionFrame ?? 0
        let proposed = check.fit != nil
        let refining = check.sourceFit != nil
        let applied = draft.motionFit != nil && !refining
        HStack {
            heading(refining ? "Refine saved fit" : (applied ? "Current fit" : "Fit through motion"))
            Spacer()
            Text(draft.motion.title).foregroundStyle(accent)
        }
        Text("\(before.frames) frames  ·  \(before.samples) fabric samples").font(.callout).foregroundStyle(.secondary)
        if proposed {
            tabs(["Before", "After"], Binding(get: { session.showingFit ? "After" : "Before" },
                                             set: { session.compareFit($0 == "After") }), "review")
        }
        Group {
            if before.timeline.indices.contains(frame) && after.timeline.indices.contains(frame) {
                contactPlot(check, frame: frame)
            }
            fitRegions(check)
            HStack {
                Button { session.compareFit(session.showingFit, frame: frame - 1) } label: { Image(systemName: "chevron.left") }
                    .disabled(frame == 0).accessibilityLabel("Previous frame")
                Text("Frame \(frame)").monospacedDigit()
                Button { session.compareFit(session.showingFit, frame: frame + 1) } label: { Image(systemName: "chevron.right") }
                    .disabled(frame == before.frames - 1).accessibilityLabel("Next frame").accessibilityIdentifier("studio.fitNext")
                Spacer()
                Button("Lowest gap") {
                    let result = session.showingFit ? after : before
                    let trim = result.timeline.min { $0.trimMinimum < $1.trimMinimum }
                    session.compareFit(session.showingFit, frame: fitSurface == "Trim" ? trim?.number : result.worstFrame)
                }.accessibilityIdentifier("studio.fitWorst")
            }
        }
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 5) {
            GridRow {
                Text("All frames").gridColumnAlignment(.leading)
                Text("Before")
                Text(proposed ? "After" : "Trial").foregroundStyle(proposed ? accent : .orange)
            }.fontWeight(.semibold)
            difference("Fabric inside", before.inside, after.inside)
            difference("Under 5 mm", before.tight, after.tight)
            difference("Fabric gap", before.minimum, after.minimum)
            difference("Trim inside", before.trimInside, after.trimInside)
            if before.trimSamples > 0 { difference("Trim gap", before.trimMinimum, after.trimMinimum) }
        }.monospacedDigit()
        if let fit = draft.motionFit, !refining {
            Text("Original cut vs. \(fit.amount, format: .percent.precision(.fractionLength(0))) of the saved fit.")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            Text("\(before.betweenFrames) held out · Inside \(before.betweenInside) → \(after.betweenInside)")
                .font(.callout).foregroundStyle(.secondary)
        }
        if let bind = after.bind {
            let pose = after.standing.map { "  ·  Standing pose \($0.inside + $0.trimInside)" } ?? ""
            Text("Rest \(bind.inside + bind.trimInside) inside" + pose)
                .font(.callout).foregroundStyle(.secondary)
        }
        Text(String(format: "Shift from cut   %.2f mm mean  ·  %.2f max", check.averageMM, check.largestMM))
            .font(.callout).monospacedDigit()
        Text(proposed ? "Negative gaps can still clip. Check other motions separately."
             : "Trial rejected. Check trim, the standing pose or the cut.")
            .font(.callout).foregroundStyle(.secondary)
        HStack {
            if proposed && !applied {
                Button(refining ? "Replace fit" : "Apply fit") { session.acceptMotionFit() }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.acceptMotionFit")
            }
            Button(applied ? "Back" : "Cancel") { session.cancelFit() }
                .keyboardShortcut(.cancelAction).accessibilityIdentifier("studio.leaveMotionFit")
        }
    }

    private func difference(_ label: String, _ a: Int, _ b: Int) -> some View {
        GridRow { Text(label); Text(a.formatted()); Text(b.formatted()).foregroundStyle(b <= a ? accent : .orange) }
    }

    private func difference(_ label: String, _ a: Double, _ b: Double) -> some View {
        GridRow {
            Text(label)
            Text(String(format: "%.1f mm", a))
            Text(String(format: "%.1f mm", b)).foregroundStyle(b >= a ? accent : .orange)
        }
    }

    private typealias Wear = StudioCharacter.WearReview

    private func wearTimeline(_ review: Wear, _ row: Wear.Frame) -> some View {
        let peak = max(1, review.rows.map { max($0.before.crossed, $0.after.crossed) }.max() ?? 0)
        return GeometryReader { g in
            let dx = g.size.width / CGFloat(review.last + 1)
            let height = g.size.height
            Canvas { canvas, _ in
                for r in review.rows {
                    let x = (CGFloat(r.number) + 0.5) * dx
                    let width = max(1.5, min(7, dx * 0.78))
                    if r.number == row.number {
                        canvas.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: height)), with: .color(.white))
                    }
                    for (n, color) in [(r.before.crossed, Color.gray), (r.after.crossed, r.worse ? Color.orange : accent)] {
                        let h = CGFloat(n) * (height - 9) / CGFloat(peak)
                        let y = height - h
                        canvas.fill(Path(CGRect(x: x - width/2, y: y, width: width, height: h)), with: .color(color))
                    }
                    if r.worse {
                        canvas.fill(Path(ellipseIn: CGRect(x: x-1.7, y: 1, width: 3.4, height: 3.4)), with: .color(.orange))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                let n = event.location.x / dx - 0.5
                if let r = review.rows.min(by: { abs(CGFloat($0.number) - n) < abs(CGFloat($1.number) - n) }),
                   r.number != row.number { session.inspectWear(r) }
            })
        }.frame(height: 58)
    }

    @ViewBuilder private func wearPanel(_ review: Wear, _ row: Wear.Frame) -> some View {
        let full = review.rows.count == review.last + 1
        let flagged = review.warnings
        let source = row.before, trial = row.after
        let index = review.rows.firstIndex { $0.number == row.number } ?? 0
        let from = review.rows.reduce(0) { $0 + $1.before.crossed }
        let to = review.rows.reduce(0) { $0 + $1.after.crossed }
        HStack {
            heading("Dressed fit")
            Spacer()
            Text(draft.motion.title + "  ·  F\(row.number)").foregroundStyle(accent)
        }
        tabs(["Before", "After"], Binding(get: { session.showingFit ? "After" : "Before" },
                                        set: { session.compareWear($0 == "After") }), "wear")
            .disabled(review.fit == nil)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(full ? "All \(review.rows.count) frames" : "Sample · \(review.rows.count) / \(review.last + 1)")
                Spacer()
                Text("\(from) → \(to)").monospacedDigit().foregroundStyle(accent)
            }.fontWeight(.medium)
            HStack {
                Text("Crossed triangles")
                Spacer()
                Text("● Before").foregroundStyle(.secondary)
                Text("● Trial").foregroundStyle(accent)
            }.font(.caption)
            wearTimeline(review, row)
            HStack {
                Button { session.inspectWear(review.rows[max(0, index-1)]) } label: { Image(systemName: "chevron.left") }
                    .disabled(index == 0).accessibilityLabel("Previous checked frame")
                Button("Peak") { session.inspectWear(review.peak) }.accessibilityIdentifier("studio.wearPeak")
                Button("Most exposed") { session.inspectWear(review.exposedPeak) }.accessibilityIdentifier("studio.wearExposed")
                Button { session.inspectWear(review.rows[min(index+1, review.rows.count-1)]) } label: { Image(systemName: "chevron.right") }
                    .disabled(index == review.rows.count-1).accessibilityLabel("Next checked frame")
            }.controlSize(.small)
            if let first = flagged.first {
                Button {
                    session.inspectWear(flagged.first { $0.number > row.number } ?? first)
                } label: {
                    Label("Frames with increases · \(flagged.count)  ›", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }.buttonStyle(.plain).accessibilityIdentifier("studio.wearWarning")
            }
        }.padding(11).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 5) {
            GridRow {
                Text("Frame \(row.number)").gridColumnAlignment(.leading)
                Text("Before")
                Text("Trial").foregroundStyle(accent)
            }.fontWeight(.medium)
            difference("Fabric crossed", source.fabric, trial.fabric)
            difference("Trim crossed", source.trim, trial.trim)
            difference("Exposed", source.exposed, trial.exposed)
            GridRow { Text("Near · < 5 mm"); Text("\(source.near)"); Text("\(trial.near)") }
        }.monospacedDigit()
        Text("Hidden skin is excluded. Exposed estimates visible crossings from 8 views. Near counts outside points.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text(String(format: "%d points  ·  %.1f mm max  ·  Trim pinned", review.moved, review.maximumMM))
            .font(.callout).monospacedDigit()
        if !full {
            Button("Check all \(review.last + 1) frames") { session.reviewWear(allFrames: true) }
                .accessibilityIdentifier("studio.wearAll")
        }
        if review.fit == nil {
            Text("No net improvement within this limit. The original is unchanged.").foregroundStyle(.orange)
        } else {
            Text(flagged.isEmpty ? "Clip only. Neutral stays unchanged." : "Some contacts increase. Review the orange frames before applying.")
                .font(.callout).foregroundStyle(flagged.isEmpty ? accent : .orange)
        }
        HStack {
            Button("Cancel") { session.cancelFit() }.keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("studio.wearCancel")
            Spacer()
            if review.fit != nil {
                Button("Apply to " + draft.motion.title) { session.applyWear() }.buttonStyle(.borderedProminent)
                    .disabled(!session.showingFit || session.updating || !session.error.isEmpty)
                    .accessibilityIdentifier("studio.wearApply")
            }
        }
    }

    private func armPanel(_ trial: StudioCharacter.ArmAdjustment, frame: Int) -> some View {
        let last = session.frameCount, stops = session.armStops
        func change(_ field: WritableKeyPath<StudioCharacter.ArmAdjustment, Double>) -> Binding<Double> {
            Binding(get: { trial[keyPath: field] }, set: { degrees in
                var edit = trial
                edit[keyPath: field] = (degrees * 2).rounded() / 2
                session.adjustArm(edit)
            })
        }
        let lift = change(\.lift)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                heading("Arm clearance")
                Spacer()
                Text(draft.motion.title + "  ·  F\(frame)").monospacedDigit().foregroundStyle(accent)
            }
            tabs(["Left arm", "Right arm"], Binding(get: { trial.left ? "Left arm" : "Right arm" },
                set: { name in
                    var edit = trial
                    edit.left = name == "Left arm"
                    session.adjustArm(edit)
                }), "armSide")
            Text("Character’s side · offsets every frame of \(draft.motion.title). Finger keys and clothing stay intact.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            row("Arm lift", lift, -12...18, degrees: true)
            row("Wrist bend", change(\.bend), -24...24, degrees: true)
            HStack {
                Button("Lift +4°") { lift.wrappedValue = 4 }.accessibilityIdentifier("studio.armFour")
                Button("Lift +8°") { lift.wrappedValue = 8 }.accessibilityIdentifier("studio.armEight")
                Spacer()
                Button("Reset") {
                    var edit = StudioCharacter.ArmAdjustment()
                    edit.left = trial.left
                    session.adjustArm(edit)
                }.accessibilityIdentifier("studio.armReset")
            }.controlSize(.small)
            tabs(["Before", "After"], Binding(get: { session.showingFit ? "After" : "Before" },
                                            set: { session.compareWear($0 == "After") }), "arm")
                .disabled(trial.unchanged)
            HStack {
                Button("‹ Key") { session.seekArm(stops.last { $0 < frame } ?? 0) }.disabled(frame == 0)
                Spacer()
                Button("−1") { session.seekArm(frame-1) }.disabled(frame == 0).accessibilityIdentifier("studio.armPrev")
                Text("F\(frame)").frame(minWidth: 36).monospacedDigit()
                Button("+1") { session.seekArm(frame+1) }.disabled(frame == last).accessibilityIdentifier("studio.armNext")
                Spacer()
                Button("Key ›") { session.seekArm(stops.first { $0 > frame } ?? last) }.disabled(frame == last)
            }.controlSize(.small)
            if let review = session.wearReview, let row = session.wearFrame {
                armResults(review, row)
            } else {
                Slider(value: Binding(get: { Double(frame) }, set: { session.seekArm(Int($0)) }),
                       in: 0...Double(max(1, last)), step: 1).accessibilityLabel("Frame")
                Text("Check the dressed figure at every frame before applying. Adds endpoint keys where needed.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel") { session.cancelFit() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("studio.armCancel")
                Spacer()
                if session.wearReview != nil {
                    Button("Apply pose to " + draft.motion.title) { session.applyArm() }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.armApply")
                        .disabled(!session.showingFit || session.updating || !session.error.isEmpty)
                } else {
                    Button("Check all \(last + 1) frames") { session.reviewWear(allFrames: true) }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.armCheck")
                        .disabled(trial.unchanged || session.updating || !session.error.isEmpty)
                }
            }
        }
    }

    @ViewBuilder private func armResults(_ review: Wear, _ row: Wear.Frame) -> some View {
        let source = row.before, trial = row.after
        let count = review.rows.count
        let from = review.rows.reduce(0) { $0 + $1.before.crossed }
        let to = review.rows.reduce(0) { $0 + $1.after.crossed }
        let warnings = review.warnings
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(count) frames  ·  \(from) → \(to) crossed").monospacedDigit()
                Spacer()
                Button("Peak") {
                    if let peak = review.rows.max(by: { $0.before.arm < $1.before.arm }) { session.inspectWear(peak) }
                }.controlSize(.small).help("Most original forearm and hand crossings")
            }
            wearTimeline(review, row)
            if let first = warnings.first {
                Button {
                    session.inspectWear(warnings.first { $0.number > row.number } ?? first)
                } label: {
                    Label("Increases on \(warnings.count) frames  ›", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }.buttonStyle(.plain).accessibilityIdentifier("studio.armWarning")
            }
        }.padding(9).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text("F\(row.number) · Crossings").gridColumnAlignment(.leading)
                Text("Before")
                Text("After").foregroundStyle(accent)
            }.fontWeight(.medium)
            difference("Forearm + hand", source.arm, trial.arm)
            difference("All fabric", source.fabric, trial.fabric)
            difference("All trim", source.trim, trial.trim)
            difference("Exposed est.", source.exposed, trial.exposed)
        }.monospacedDigit()
        Text("Arm is a subset. Exposed estimates visibility from 8 views.").font(.callout)
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var clearance: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                heading("Motion fit")
                Spacer()
                Text(draft.motion.title).foregroundStyle(accent)
            }
            if !session.checkingFit {
                Button("Review arm clearance…", systemImage: "hand.raised") { session.startArmReview() }
                    .accessibilityIdentifier("studio.armStart")
            }
            if session.checkingFit {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Checking clearance…")
                    Spacer()
                    Button("Cancel") { session.cancelFit() }
                }
            } else if let fit = draft.motionFit, let clip = fit.clip {
                Label(clip.title + " fit applied", systemImage: "checkmark.circle").foregroundStyle(accent)
                Text("Only this motion uses the correction. Body, cut and motion changes clear it.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Reset clip fit") { session.field(\.motionFit).wrappedValue = nil }
                    .accessibilityIdentifier("studio.wearReset")
            } else if let fit = draft.motionFit {
                row("Fit strength", Binding(get: { draft.motionFit?.amount ?? 1 }, set: {
                    var copy = draft
                    copy.motionFit?.amount = $0
                    session.edit(copy)
                }), 0...1)
                Text(String(format: "Local correction · %.1f mm limit", fit.limitMM)).font(.callout)
                Text("Preview a replacement within the same limit. Your saved fit stays in place until you accept.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Refine fit") { fitSurface = "Fabric"; session.fitThroughMotion(refine: true) }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.refineFit")
                    Button("Check current fit") { fitSurface = "Fabric"; session.fitThroughMotion() }
                        .accessibilityIdentifier("studio.checkCurrentFit")
                }
                Button("Reset motion fit") { session.field(\.motionFit).wrappedValue = nil }
                    .accessibilityIdentifier("studio.resetMotionFit")
                Text("Changing the body, face shape or garment cut resets the fit.").font(.callout).foregroundStyle(.secondary)
            } else if let review = session.fitReview {
                let fit = review.current
                let option = review.proposal
                Text("\(fit.frames) poses · \(fit.samples) fabric samples").font(.callout).foregroundStyle(.secondary)
                Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 7) {
                    GridRow {
                        Text("Ease").gridColumnAlignment(.leading)
                        Text(String(format: "%.2f", fit.ease))
                        if let option { Text(String(format: "%.2f", option.ease)).foregroundStyle(accent) }
                    }.fontWeight(.semibold)
                    GridRow {
                        Text("Under 5 mm")
                        Text("\(fit.tight)")
                        if let option { Text("\(option.tight)").foregroundStyle(accent) }
                    }
                    GridRow {
                        Text("Inside body")
                        Text("\(fit.inside)")
                        if let option { Text("\(option.inside)").foregroundStyle(accent) }
                    }
                    GridRow {
                        Text("Min. gap")
                        Text(String(format: "%.1f mm", fit.minimum))
                        if let option { Text(String(format: "%.1f mm", option.minimum)).foregroundStyle(accent) }
                    }
                    GridRow {
                        Text("Trim inside")
                        Text("\(fit.trimInside)")
                        if let option { Text("\(option.trimInside)").foregroundStyle(accent) }
                    }
                }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                let whereWorst = fit.worstIsPose ? "standing pose" : "frame \(fit.worstFrame)"
                Button("Inspect lowest gap · " + whereWorst) { session.inspectFit() }
                    .accessibilityIdentifier("studio.inspectFit")
                if let option {
                    Button("Apply ease " + String(format: "%.2f", option.ease)) { session.applyFit() }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.applyFit")
                } else {
                    Text(fit.tight == 0 ? "All sampled fabric cleared 5 mm." : "No better fit in \(review.trials) settings.")
                }
                Text("Negative gaps flag possible clipping against the full body, including covered areas.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Back") { session.cancelFit() }
            } else {
                row("Limit per point (mm)", $session.maxShift, 2...16)
                Button("Review dressed fit", systemImage: "tshirt") { session.reviewWear(allFrames: false) }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.wearStart")
                Text("Check exposed contacts and preview a local correction for " + draft.motion.title + " only. Neutral stays unchanged.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                Text("Change the rest cut for all poses. This check includes covered skin.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Fit through motion", systemImage: "figure.walk.motion") {
                    fitSurface = "Fabric"
                    session.fitThroughMotion()
                }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.fitThroughMotion")
                Divider()
                Text("Compare ease on sample frames and the standing pose.").font(.callout).foregroundStyle(.secondary)
                Button("Check clearance", systemImage: "ruler") { session.measureFit() }
                    .accessibilityIdentifier("studio.measureFit")
            }
        }.padding(12).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var outfit: some View {
        if let progress = session.wearProgress {
            heading(session.armTrial == nil ? "Dressed fit" : "Arm clearance")
            Text("Checking " + draft.motion.title + " · skin and outerwear")
            ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
            HStack {
                Text(progress.total == 0 ? "Preparing…" : "\(progress.done) / \(progress.total) steps").monospacedDigit()
                Spacer()
                Button("Cancel") { session.cancelFit() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("studio.wearStop")
            }
        } else if let trial = session.armTrial {
            if let frame = session.inspectionFrame { armPanel(trial, frame: frame) }
            else {
                ProgressView("Preparing motion…")
                Button("Cancel") { session.cancelFit() }.keyboardShortcut(.cancelAction)
            }
        } else if let review = session.wearReview, let row = session.wearFrame {
            wearPanel(review, row)
        } else if let check = session.motionReview {
            fitComparison(check)
        } else {
            garments
        }
    }

    @ViewBuilder private var garments: some View {
        heading("Fitted layers")
        HStack(spacing: 4) {
            ForEach(StudioCharacter.Fittings.Outerwear.allCases, id: \.self) { layer in
                Button {
                    session.field(\.fittings.outerwear).wrappedValue = layer
                } label: {
                    Text(layer.rawValue.capitalized).frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(draft.fittings.outerwear == layer ? accent.opacity(0.18) : .white.opacity(0.045),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(draft.fittings.outerwear == layer ? accent : .white)
                }.buttonStyle(.plain).accessibilityIdentifier("studio.outerwear.\(layer.rawValue)")
            }
        }
        if draft.fittings.outerwear != .none {
            slider("Ease", \.fittings.ease)
            slider("Sleeves", \.fittings.sleeves)
            clearance
        }
        Toggle("Boots", isOn: session.field(\.fittings.boots))
        Toggle("Gloves", isOn: session.field(\.fittings.gloves))
        if draft.fittings.outerwear != .none || draft.fittings.boots || draft.fittings.gloves { tint("Trim", \.fittings.trim) }
        Divider()
        heading("Base clothing")
        Picker("Style", selection: session.field(\.outfit)) {
            ForEach(StudioCharacter.Outfit.allCases, id: \.self) { style in
                Text(style.rawValue.capitalized).tag(style)
            }
        }
        tint("Top", \.top)
        tint("Bottom", \.bottom)
        tint("Footwear", \.shoes)
        if draft.outfit == .pleated {
            heading("Pleated skirt")
            slider("Length", \.hem)
            slider("Flare", \.flare)
            slider("Drape", \.drape)
            Text("The fabric settles during fitting and follows the leg bones in motion.")
                .font(.callout).foregroundStyle(.secondary)
        } else if draft.outfit == .layered {
            heading("Layered skirt")
            Stepper("Tiers   \(draft.skirt.count)", value: session.field(\.skirt.count), in: 1...8)
            Picker("Edge", selection: session.field(\.skirt.edge)) {
                ForEach(Ruffle.Edge.allCases) { edge in Text(edge.title).tag(edge) }
            }
            tint("Edging", \.skirt.trim)
            slider("Length", \.skirt.length, 0.3...2)
            slider("Fullness", \.skirt.fullness, 1.1...4)
            slider("Flare", \.skirt.flare)
            slider("Gathers", \.skirt.gathers)
            slider("Swing", \.skirt.swing)
            if draft.skirt.swing > 0 { slider("Stiffness", \.skirt.stiffness) }
        }
    }

    @ViewBuilder private var motion: some View {
        Picker("Clip", selection: session.field(\.motion)) {
            ForEach(StudioCharacter.motions) { move in Text(move.title).tag(move) }
        }
        HStack {
            ForEach([HumanMove.idle, .wave, .point, .walk]) { move in
                Button(move.title) { session.field(\.motion).wrappedValue = move }
                    .accessibilityIdentifier("studio.motion.\(move.rawValue)")
            }
        }
        Picker("Style", selection: session.field(\.controls.style)) {
            ForEach(HumanMove.Style.allCases) { style in Text(style.title).tag(style) }
        }.pickerStyle(.segmented)
        slider("Speed", \.speed, 0.5...1.5)
        HStack {
            Button(session.playing ? "Pause" : "Play", systemImage: session.playing ? "pause.fill" : "play.fill") {
                session.playing.toggle()
                session.refresh()
            }.accessibilityIdentifier("studio.playback")
            Slider(value: Binding(get: { Double(session.step) }, set: {
                session.playing = false; session.step = Int($0); session.refresh()
            }), in: 0...24, step: 1).accessibilityLabel("Sample pose").accessibilityIdentifier("studio.scrub")
        }
        stat("Frame", "\(session.bodySample) / \(session.frameCount)")
        Divider()
        heading("Hand poses")
        handPose("Left", \.fittings.leftHand)
        handPose("Right", \.fittings.rightHand)
        Divider()
        heading("Rest measurements")
        stat("Shoulder to wrist", String(format: "%.1f cm", session.arm * 100))
        stat("Hip to ankle", String(format: "%.1f cm", session.leg * 100))
        Text("The selected motion and idle are included in the scene and GLB. Preview uses 24 intervals per clip.")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func handPose(_ side: String, _ key: WritableKeyPath<StudioCharacter, HandPose.Ready?>) -> some View {
        Picker(side, selection: session.field(key)) {
            Text("From clip").tag(HandPose.Ready?.none)
            ForEach(HandPose.Ready.allCases.filter { $0 != .hip }, id: \.self) { pose in
                Text(pose.title).tag(Optional(pose))
            }
        }
    }
}


/// The existing cut, comb edits and locks stay in the recipe while strands are active.
struct StudioStrandControls: View {
    let session: CharacterStudioSession
    private typealias Strands = StudioCharacter.StrandHair

    var body: some View {
        Toggle("Windblown strands", isOn: Binding(
            get: { session.recipe.strandHair != nil },
            set: { enabled in
                let field = session.field(\.strandHair)
                field.wrappedValue = enabled ? (field.wrappedValue ?? Strands()) : nil
            }
        ))
        .accessibilityIdentifier("studio.strands")
        if let style = session.recipe.strandHair {
            HStack {
                Button(session.playing ? "Pause" : "Play motion",
                       systemImage: session.playing ? "pause.fill" : "play.fill") {
                    session.animated = true
                    session.playing.toggle()
                    session.refresh()
                }
                .accessibilityIdentifier("studio.strands.play")
                Button("Side view") {
                    session.angle = 90
                    session.zoom = 1
                    session.portrait = true
                    session.refresh()
                }
                .accessibilityIdentifier("studio.strands.side")
            }
            control("Length", \.length, label: String(format: "%.1f cm", style.lengthMeters * 100))
            control("Density", \.density)
            control("Wind response", \.windResponse)
            control("Scalp coverage", \.scalpCoverage)
            Text("Length measures the free ends. Increase coverage to bring the hairline forward. Turn strands off to return to your cut and guides.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func control(_ title: String, _ path: WritableKeyPath<Strands, Double>, label: String? = nil) -> some View {
        let amount = Binding<Double>(get: {
            session.recipe.strandHair?[keyPath: path] ?? 0
        }, set: { newValue in
            guard var style = session.recipe.strandHair, session.recipe.wearsHair else { return }
            style[keyPath: path] = newValue
            session.field(\.strandHair).wrappedValue = style
        })
        let displayed = label ?? amount.wrappedValue.formatted(.percent.precision(.fractionLength(0)))
        return VStack(spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(displayed).monospacedDigit().foregroundStyle(.tint)
            }
            Slider(value: amount, in: 0...1, onEditingChanged: session.editing)
                .controlSize(.small).accessibilityLabel(title).accessibilityValue(displayed)
                .accessibilityIdentifier("studio.control.\(title)")
        }
    }
}

private struct StudioBodyMap: NSViewRepresentable {
    typealias Part = StudioCharacter.BodyFeature
    let session: CharacterStudioSession
    let draft: StudioCharacter
    let part: Part
    let locks: Set<Part>
    let readings: [Part: Double]
    let dragging: Bool
    var projected: [Part: StudioSoftwarePreview.WidthMarkers]?

    func makeNSView(context: Context) -> StudioBodyCanvas { StudioBodyCanvas() }
    func updateNSView(_ view: StudioBodyCanvas, context: Context) {
        view.session = session
        view.readings = readings
        view.projected = projected
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
    }
}

/// Front and profile diagrams with wider hit targets than the drawn markers. Use
/// window coordinates throughout a drag so the handle can move under it.
final class StudioBodyCanvas: NSView {
    typealias Part = StudioCharacter.BodyFeature
    weak var session: CharacterStudioSession?
    var readings = [Part: Double]()
    var projected: [Part: StudioSoftwarePreview.WidthMarkers]?
    private var fine = false
    private var origin: NSPoint?
    private var sign: CGFloat = 1
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private let mint = NSColor(srgbRed: 0.37, green: 0.91, blue: 0.79, alpha: 1)
    private let gold = NSColor(srgbRed: 1, green: 0.74, blue: 0.36, alpha: 1)
    private let ink = NSColor(srgbRed: 0.065, green: 0.08, blue: 0.115, alpha: 1)

    private var parts: [Part] {
        if let projected { return Part.figure.filter { projected[$0] != nil } }
        return session?.bodyPart.isDepth == true ? Part.profile : Part.front
    }

    func marker(_ part: Part, side: CGFloat) -> NSPoint {
        if let pair = projected?[part] {
            let uv = side < 0 ? pair.negative : pair.positive
            return NSPoint(x: uv.x * bounds.width, y: uv.y * bounds.height)
        }
        guard let d = session?.recipe else { return .zero }
        let build = min(1.14, max(0.89, d.width + 0.09))
        let elbow = 72 + 53 * d.controls.upperArm
        var dx: Double, y: Double
        switch part {
        case .chestDepth, .waistDepth, .hipDepth:
            let chest = part == .chestDepth, waist = part == .waistDepth
            let base = chest ? 44.0 : (waist ? 35.0 : 48.0)
            let shared = chest ? d.fittings.chest : (waist ? d.fittings.waist : d.fittings.hips)
            let radius = base * (1 + shared * 0.10) * (1 + d[shape: part] * 0.18)
            let center = bounds.midX - 17 + (chest ? 3 : waist ? 0 : -6)
            return NSPoint(x: center + side * radius, y: chest ? 91 : waist ? 154 : 216)
        case .shoulders: dx = (35 + 6 * d.fittings.shoulders) * build; y = 72
        case .chest: dx = (29 + 5 * d.fittings.chest) * build; y = 103
        case .waist: dx = (22 + 6 * d.fittings.waist) * build; y = 135
        case .hips: dx = (31 + 6 * d.fittings.hips) * build; y = 168
        case .upperArm: dx = 55; y = elbow
        case .forearm: dx = 67; y = elbow + 49 * d.controls.forearm
        case .knee: dx = 17; y = 319 - 146 * d.controls.knee
        }
        return NSPoint(x: bounds.midX + side * dx, y: y)
    }

    private func labelRect(_ part: Part) -> NSRect {
        let top: CGFloat = switch part {
        case .chestDepth: 71
        case .waistDepth: 134
        case .hipDepth: 196
        case .shoulders: 36
        case .chest: 83
        case .waist: 130
        case .hips: 177
        case .upperArm: 68
        case .forearm: 210
        case .knee: 269
        }
        if part.isDepth { return NSRect(x: bounds.maxX - 79, y: top, width: 73, height: 40) }
        return NSRect(x: part.isWidth ? 5 : bounds.width - 74, y: top, width: 69, height: 36)
    }

    private func target(_ p: NSPoint) -> (Part, CGFloat)? {
        var best: (Part, CGFloat)?
        var distance: CGFloat = 14
        for part in parts {
            for side: CGFloat in [-1, 1] {
                let m = marker(part, side: side)
                let d = hypot(m.x - p.x, m.y - p.y)
                if d < distance { best = (part, side); distance = d }
            }
        }
        return best
    }

    override func resetCursorRects() {
        for part in parts {
            let locked = session?.bodyLocks.contains(part) == true
            if projected == nil { addCursorRect(labelRect(part), cursor: .pointingHand) }
            for side: CGFloat in [-1, 1] {
                let m = marker(part, side: side)
                let rect = NSRect(x: m.x - 11, y: m.y - 11, width: 22, height: 22)
                addCursorRect(rect, cursor: locked ? .operationNotAllowed : part.horizontal ? .resizeLeftRight : .resizeUpDown)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let session, !session.busy else { return }
        let p = convert(event.locationInWindow, from: nil)
        origin = nil
        if let (part, side) = target(p) {
            window?.makeFirstResponder(self)
            session.beginBody(part)
            fine = projected != nil && event.modifierFlags.contains(.shift)
            if session.draggingBody != nil { origin = event.locationInWindow; sign = side }
        } else if projected == nil, let part = parts.first(where: { labelRect($0).contains(p) }) {
            session.bodyPart = part
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, let part = session?.draggingBody else { return }
        let p = event.locationInWindow
        let d = part.horizontal ? sign * (p.x - origin.x) : (part == .knee ? p.y - origin.y : origin.y - p.y)
        session?.dragBody(by: fine ? d * 0.25 : d)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard origin != nil else { return }
        mouseDragged(with: event)
        origin = nil
        session?.finishBody()
        needsDisplay = true
    }

    override func cancelOperation(_ sender: Any?) {
        origin = nil
        session?.finishBody(cancel: true)
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelOperation(nil) } else { super.keyDown(with: event) }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, origin != nil { cancelOperation(nil) }
        super.viewWillMove(toWindow: newWindow)
    }


    override func resignFirstResponder() -> Bool {
        if origin != nil { cancelOperation(nil) }
        return super.resignFirstResponder()
    }

    private func drawFigure(_ session: CharacterStudioSession) {
        for part in parts {
            let a = marker(part, side: -1), b = marker(part, side: 1)
            let selected = session.bodyPart == part
            let locked = session.bodyLocks.contains(part)
            let color = locked || session.draggingBody == part ? gold : selected ? mint : NSColor.white
            let span = NSBezierPath()
            span.move(to: a)
            span.line(to: b)
            ink.withAlphaComponent(0.55).setStroke()
            span.lineWidth = 3
            span.stroke()
            color.setStroke()
            span.setLineDash([4, 4], count: 2, phase: 0)
            span.lineWidth = 1.4
            span.stroke()
            let label = (part.rawValue + (locked ? " · Locked" : "")) as NSString
            let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                                                        .foregroundColor: color]
            let size = label.size(withAttributes: style)
            let center = NSPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
            let dy: CGFloat = b.x - a.x > size.width + 50 ? 0 : -21
            let rect = NSRect(x: center.x - size.width / 2 - 9, y: center.y - 12 + dy,
                              width: size.width + 18, height: 24)
            ink.withAlphaComponent(0.94).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
            label.draw(at: .init(x: rect.minX + 9, y: rect.midY - size.height / 2), withAttributes: style)
            for p in [a, b] {
                let dot = NSBezierPath(ovalIn: .init(x: p.x - 8, y: p.y - 8, width: 16, height: 16))
                (selected ? color : ink).setFill()
                dot.fill()
                (selected ? ink : color).setStroke()
                dot.lineWidth = 2
                dot.stroke()
                if selected {
                    color.setStroke()
                    let halo = NSBezierPath(ovalIn: .init(x: p.x - 11, y: p.y - 11, width: 22, height: 22))
                    halo.lineWidth = 2
                    halo.stroke()
                }
            }
        }
    }

    private func drawProfile(_ session: CharacterStudioSession) {
        let mid = bounds.midX - 17
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: mid + x, y: y) }
        let rear = marker(.chestDepth, side: -1), chest = marker(.chestDepth, side: 1)
        let back = marker(.waistDepth, side: -1), belly = marker(.waistDepth, side: 1)
        let seat = marker(.hipDepth, side: -1), hips = marker(.hipDepth, side: 1)
        let surface = NSBezierPath()
        surface.move(to: p(-41, 265))
        surface.curve(to: seat, controlPoint1: p(-42, 246), controlPoint2: .init(x: seat.x, y: 235))
        surface.curve(to: back, controlPoint1: .init(x: seat.x, y: 191), controlPoint2: .init(x: back.x, y: 171))
        surface.curve(to: rear, controlPoint1: .init(x: back.x, y: 127), controlPoint2: .init(x: rear.x, y: 114))
        surface.curve(to: p(-7, 42), controlPoint1: .init(x: rear.x, y: 55), controlPoint2: p(-6, 61))
        surface.curve(to: p(31, 24), controlPoint1: p(-23, -2), controlPoint2: p(28, -1))
        surface.line(to: p(35, 34))
        surface.line(to: p(30, 35))
        surface.line(to: p(26, 46))
        surface.line(to: p(14, 45))
        surface.curve(to: chest, controlPoint1: p(10, 62), controlPoint2: .init(x: chest.x, y: 65))
        surface.curve(to: belly, controlPoint1: .init(x: chest.x, y: 117), controlPoint2: .init(x: belly.x, y: 126))
        surface.curve(to: hips, controlPoint1: .init(x: belly.x, y: 178), controlPoint2: .init(x: hips.x, y: 192))
        surface.curve(to: p(26, 265), controlPoint1: .init(x: hips.x, y: 231), controlPoint2: p(32, 246))
        surface.close()
        let slate = NSColor(srgbRed: 0.49, green: 0.63, blue: 0.75, alpha: 1)
        slate.withAlphaComponent(0.26).setFill()
        surface.fill()
        slate.setStroke()
        surface.lineWidth = 1.5
        surface.stroke()
        let center = NSBezierPath()
        center.move(to: p(0, 58)); center.line(to: p(0, 260))
        center.setLineDash([3, 4], count: 2, phase: 0)
        center.stroke()
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: slate]
        ("Back" as NSString).draw(at: .init(x: 14, y: 19), withAttributes: small)
        ("Front →" as NSString).draw(at: .init(x: bounds.maxX - 65, y: 19), withAttributes: small)
        for part in Part.profile {
            let a = marker(part, side: -1), b = marker(part, side: 1)
            let selected = part == session.bodyPart, locked = session.bodyLocks.contains(part)
            let active = locked || session.draggingBody == part ? gold : mint
            let label = labelRect(part)
            let line = NSBezierPath()
            line.move(to: a); line.line(to: .init(x: label.minX - 5, y: b.y))
            active.withAlphaComponent(selected ? 1 : 0.43).setStroke()
            line.lineWidth = selected ? 2 : 1
            line.stroke()
            if selected {
                active.withAlphaComponent(0.13).setFill()
                NSBezierPath(roundedRect: label, xRadius: 6, yRadius: 6).fill()
            }
            let title = part == .hipDepth ? "Hips" : (part == .chestDepth ? "Chest" : "Waist")
            let reading = readings[part].map { String(format: "≈ %.1f", $0 * 100) } ?? "—"
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            for (i, text) in [title, locked ? "Locked" : reading].enumerated() {
                let r = NSRect(x: label.minX, y: label.minY + 3 + CGFloat(17 * i), width: label.width, height: 17)
                (text as NSString).draw(in: r, withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: i == 0 ? .semibold : .regular),
                        .foregroundColor: selected || locked ? active : NSColor.white, .paragraphStyle: para])
            }
            for pin in [a,b] {
                let dot = NSBezierPath(ovalIn: .init(x: pin.x - 6, y: pin.y - 6, width: 12, height: 12))
                (selected ? active : ink).setFill(); dot.fill()
                active.setStroke(); dot.lineWidth = 2; dot.stroke()
                if locked || selected {
                    (selected ? ink : active).setFill()
                    NSBezierPath(rect: .init(x: pin.x-3, y: pin.y-1, width: 6, height: 2)).fill()
                }
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let session else { return }
        if projected != nil { drawFigure(session); return }
        if session.bodyPart.isDepth { drawProfile(session); return }
        func offset(_ point: NSPoint, _ dx: CGFloat, _ dy: CGFloat) -> NSPoint {
            NSPoint(x: point.x + dx, y: point.y + dy)
        }
        let mid = bounds.midX, selected = session.bodyPart
        let active = session.draggingBody == nil ? mint : gold
        let surface = NSColor(srgbRed: 0.29, green: 0.39, blue: 0.48, alpha: 1)
        func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: mid + x, y: y) }
        func line(_ points: [NSPoint], _ color: NSColor, _ thickness: CGFloat = 1) {
            let path = NSBezierPath()
            path.move(to: points[0])
            for p in points.dropFirst() { path.line(to: p) }
            path.lineWidth = thickness; path.lineCapStyle = .round; path.lineJoinStyle = .round
            color.setStroke(); path.stroke()
        }
        func dot(_ p: NSPoint, _ r: CGFloat, _ color: NSColor) {
            color.setFill()
            NSBezierPath(ovalIn: .init(x: p.x-r, y: p.y-r, width: 2*r, height: 2*r)).fill()
        }
        for i in 1...10 {
            let y = CGFloat(i) * 32
            line([pt(-70,y), pt(70,y)], .white.withAlphaComponent(0.048))
        }
        line([pt(0,6), pt(0,333)], .white.withAlphaComponent(0.14))
        line([pt(-40,329),pt(40,329)], .white.withAlphaComponent(0.28))
        line([pt(0,46),pt(0,73)], surface, 18)
        let head = NSBezierPath(ovalIn: .init(x: mid-17, y: 11, width: 34, height: 43))
        surface.setFill(); head.fill()
        for side: CGFloat in [-1,1] {
            func p(_ dx: CGFloat, _ y: CGFloat) -> NSPoint { pt(side * dx,y) }
            func m(_ part: Part) -> NSPoint { marker(part, side: side) }
            let s = m(.shoulders), c = m(.chest), w = m(.waist), h = m(.hips)
            let e = m(.upperArm), wrist = m(.forearm), k = m(.knee)
            line([s,e], surface, 15)
            line([e,wrist], surface, 11)
            line([wrist,p(69,wrist.y+15)], surface, 9)
            line([p(16,172),k], surface, 22)
            line([k,p(20,262),p(21,318)], surface, 14)
            line([p(21,315),p(21,324),p(30,324)], surface, 10)
            let path = NSBezierPath()
            path.move(to: p(-0.5,50))
            path.curve(to: s, controlPoint1: p(9,63), controlPoint2: offset(s, -4*side, -12))
            path.curve(to: c, controlPoint1: offset(s, 2*side, 9), controlPoint2: offset(c, 2*side, -8))
            path.curve(to: w, controlPoint1: offset(c, 0, 12), controlPoint2: offset(w, 0, -12))
            path.curve(to: h, controlPoint1: offset(w, 0, 12), controlPoint2: offset(h, 0, -13))
            path.curve(to: p(-0.5,181), controlPoint1: offset(h, 0, 26), controlPoint2: p(9,185))
            path.close()
            surface.setFill(); path.fill()
            line([s,e,wrist], .white.withAlphaComponent(0.17))
            line([p(15,167),k,p(21,316)], .white.withAlphaComponent(0.17))
        }
        line([pt(0,55),pt(0,180)], .white.withAlphaComponent(0.15))
        for part in parts {
            let a = marker(part, side: -1), b = marker(part, side: 1)
            let hot = selected == part, locked = session.bodyLocks.contains(part)
            let tint = locked ? gold : hot ? active : NSColor.white
            let label = labelRect(part)
            let edge = NSPoint(x: part.isWidth ? label.maxX : label.minX, y: label.midY)
            let pin = part.isWidth ? a : b
            let corner = NSPoint(x: (pin.x + edge.x) / 2, y: pin.y)
            line([pin,corner,edge], tint.withAlphaComponent(hot ? 0.96 : 0.37),hot ? 1.6 : 1)
            if part.isWidth || part == .knee {
                line([a,b],tint.withAlphaComponent(hot ? 0.9 : 0.23),hot ? 2 : 1)
            }
            if hot || locked {
                tint.withAlphaComponent(hot ? 0.13 : 0.06).setFill()
                NSBezierPath(roundedRect: label,xRadius: 6,yRadius: 6).fill()
            }
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            func caption(_ str: String, _ dy: CGFloat, _ color: NSColor, _ font: NSFont) {
                let r = NSRect(x: label.minX, y: label.minY + dy, width: label.width, height: 16)
                (str as NSString).draw(in: r, withAttributes: [.font:font,.foregroundColor:color,.paragraphStyle:para])
            }
            caption(part.rawValue,3,tint,.systemFont(ofSize: 11, weight: hot ? .bold : .medium))
            let measure = readings[part].map { (part.isWidth ? "≈" : "") + String(format: "%.1f", $0 * 100) } ?? "—"
            caption(locked ? "Locked" : measure,18,hot || locked ? tint : .white.withAlphaComponent(0.73),
                    .monospacedDigitSystemFont(ofSize: 12, weight: .medium))
            for p in [a,b] {
                if hot { dot(p,11,tint.withAlphaComponent(0.23)) }
                dot(p,hot ? 7.5 : 5.5,ink)
                dot(p,hot ? 6 : 4,locked ? gold : hot ? active : mint)
                if locked { line([.init(x:p.x-2,y:p.y),.init(x:p.x+2,y:p.y)], ink, 2) }
                else if hot {
                    let dir = part.isWidth ? NSPoint(x:3,y:0) : NSPoint(x:0,y:3)
                    line([NSPoint(x:p.x-dir.x,y:p.y-dir.y),NSPoint(x:p.x+dir.x,y:p.y+dir.y)],ink,1.5)
                } else { dot(p,2,ink) }
            }
        }
    }
}

/// A fitted diagram, independent of the portrait camera. Its input lives in
/// window space, so a moving endpoint never becomes the next drag origin.
private struct StudioCombMap: NSViewRepresentable {
    let session: CharacterStudioSession
    let layer: HairLayer
    let grooming: StudioCharacter.Groom
    let side: StudioCharacter.Groom.Side
    let selection: Set<Int>
    let profile: Bool

    func makeNSView(context: Context) -> StudioCombCanvas { StudioCombCanvas() }
    func updateNSView(_ view: StudioCombCanvas, context: Context) {
        view.session = session
        view.selection = selection
        view.profile = profile
        view.lines = grooming.lines(in: layer, side: side)
        view.reference = grooming.uncombedLines(in: layer, side: side)
        view.needsDisplay = true
    }
}

final class StudioCombCanvas: NSView {
    weak var session: CharacterStudioSession?
    var lines = [[SIMD3<Double>]](), reference = [[SIMD3<Double>]]()
    var selection = Set<Int>()
    var profile = false
    private var origin: NSPoint?
    private var hit: Int?
    private var started = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private let mint = NSColor(srgbRed: 0.37, green: 0.91, blue: 0.79, alpha: 1)
    private let gold = NSColor(srgbRed: 1, green: 0.72, blue: 0.33, alpha: 1)
    private let ink = NSColor(srgbRed: 0.055, green: 0.072, blue: 0.102, alpha: 1)

    private struct Map {
        let center: CGPoint
        let scale: CGFloat
    }
    private var frozen: Map?
    private var map: Map {
        if let frozen { return frozen }
        var area = CGRect.null
        for line in reference + lines {
            for p in line {
                area = area.union(CGRect(x: profile ? p.z : p.x, y: p.y, width: 0.001, height: 0.001))
            }
        }
        guard !area.isNull else { return Map(center: .zero, scale: 1) }
        let scale = max(1, min((bounds.width - 60) / max(0.6, area.width),
                               (bounds.height - 40) / max(0.65, area.height)))
        return Map(center: CGPoint(x: bounds.midX - area.midX * scale, y: bounds.midY + area.midY * scale), scale: scale)
    }

    private func point(_ p: SIMD3<Double>, _ map: Map) -> CGPoint {
        CGPoint(x: map.center.x + (profile ? p.z : p.x) * map.scale, y: map.center.y - p.y * map.scale)
    }

    // A front projection can put several different locks on the same
    // pixel. Keep the fitted ends fixed and move only their labels.
    private var labels: [CGPoint] {
        let t = map, box = bounds.insetBy(dx: 11, dy: 11)
        let ends = lines.map { point($0.last ?? .zero, t) }
        var placed = [CGPoint]()
        for p in ends {
            var best = p, cost = CGFloat.infinity
            for ring in 0...6 {
                let r = CGFloat(ring * 11)
                for k in 0..<(ring == 0 ? 1 : 16) {
                    let angle = CGFloat(k) * .pi / 8
                    let q = CGPoint(x: p.x + r * cos(angle), y: p.y + r * sin(angle))
                    guard box.contains(q), placed.allSatisfy({ hypot($0.x - q.x, $0.y - q.y) >= 22 }) else { continue }
                    let covered = ends.filter { hypot($0.x - q.x, $0.y - q.y) < 12 && $0 != p }.count
                    let score = r + CGFloat(covered * 30) + abs(p.y - q.y) * 0.25
                    if score < cost { best = q; cost = score }
                }
                if cost <= r + 11 { break }
            }
            placed.append(best)
        }
        return placed
    }

    func tip(_ i: Int) -> CGPoint { labels[i] }

    override func draw(_ dirtyRect: NSRect) {
        ink.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        let transform = map
        NSColor.white.withAlphaComponent(0.055).setFill()
        for x in stride(from: 12, to: Int(bounds.width), by: 16) {
            for y in stride(from: 12, to: Int(bounds.height), by: 16) {
                NSRect(x: x, y: y, width: 2, height: 2).fill()
            }
        }
        func line(_ data: [SIMD3<Double>], _ color: NSColor, _ width: CGFloat, dotted: Bool = false) {
            guard let first = data.first else { return }
            let path = NSBezierPath()
            path.move(to: point(first, transform))
            for p in data.dropFirst() { path.line(to: point(p, transform)) }
            if dotted { path.setLineDash([3, 4], count: 2, phase: 0) }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.lineWidth = width
            color.setStroke()
            path.stroke()
        }
        let order = lines.indices.sorted { !selection.contains($0) && selection.contains($1) }
        for i in order {
            if selection.contains(i), reference.indices.contains(i), lines[i] != reference[i] {
                line(reference[i], gold.withAlphaComponent(0.85), 1.6, dotted: true)
            }
            let active = selection.contains(i)
            let color = active ? mint : NSColor.lightGray
            let p = point(lines[i][0], transform)
            line(lines[i], color.withAlphaComponent(active ? 1 : 0.6), active ? 2.7 : 1.4)
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)).fill()
        }
        let centers = labels
        for i in order {
            let end = point(lines[i].last!, transform)
            guard centers[i] != end else { continue }
            let color = selection.contains(i) ? mint : NSColor.lightGray
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)).fill()
            let leader = NSBezierPath()
            leader.move(to: end)
            leader.line(to: centers[i])
            color.withAlphaComponent(0.75).setStroke()
            leader.stroke()
        }
        for i in order {
            let p = centers[i]
            let active = selection.contains(i)
            let circle = NSBezierPath(ovalIn: NSRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18))
            (active ? mint : NSColor.darkGray).setFill()
            circle.fill()
            (active ? NSColor.white : NSColor.gray).setStroke()
            circle.stroke()
            let label = "\(i + 1)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .bold),
                                                        .foregroundColor: active ? ink : NSColor.white]
            let size = label.size(withAttributes: attrs)
            label.draw(at: CGPoint(x: p.x - size.width / 2, y: p.y - size.height / 2), withAttributes: attrs)
        }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) {
        guard let session, !session.busy else { return }
        window?.makeFirstResponder(self)
        frozen = map
        origin = event.locationInWindow
        let p = convert(event.locationInWindow, from: nil)
        var nearest: CGFloat = 14
        hit = nil
        for (i, q) in labels.enumerated() {
            let d = hypot(q.x - p.x, q.y - p.y)
            if d < nearest { hit = i; nearest = d }
        }
        if nearest > 10 {
            for i in lines.indices {
                let q = point(lines[i].last!, map), d = hypot(q.x - p.x, q.y - p.y)
                if d < nearest { hit = i; nearest = d }
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, let session, let frozen else { return }
        let dx = event.locationInWindow.x - origin.x, dy = event.locationInWindow.y - origin.y
        if !started {
            guard hypot(dx, dy) >= 2 else { return }
            started = true
            if let hit, !selection.contains(hit) { session.combSelection = [hit] }
            session.beginComb()
        }
        guard session.combing else { return }
        if session.combTool == "Length" {
            session.changeComb(length: dy / 160)
        } else {
            let delta = profile ? SIMD3<Double>(0, dy, dx) : SIMD3<Double>(dx, dy, 0)
            session.changeComb(sweep: delta / frozen.scale)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard origin != nil else { return }
        mouseDragged(with: event)
        if !started, let hit { session?.toggleGuide(hit) }
        end(cancel: false)
    }

    private func end(cancel: Bool) {
        origin = nil; frozen = nil; started = false; hit = nil
        session?.finishComb(cancel: cancel)
        needsDisplay = true
    }

    override func cancelOperation(_ sender: Any?) { end(cancel: true) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelOperation(nil) } else { super.keyDown(with: event) }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, origin != nil { end(cancel: true) }
        super.viewWillMove(toWindow: newWindow)
    }
}

private struct StudioTipPad: View {
    @Binding var tip: SIMD3<Double>
    let bend: Bool
    let editing: (Bool) -> Void
    @GestureState private var dragging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(bend ? "Bend the guide between root and tip" : "Drag to position the tip").foregroundStyle(.secondary)
            GeometryReader { box in
                let w = box.size.width, h = box.size.height
                let x = 9 + CGFloat(tip.x + 0.5) * (w - 18)
                let y = 9 + CGFloat(0.5 - tip.y) * (h - 18)
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.23))
                    Path { path in
                        path.move(to: CGPoint(x: w / 2, y: 0))
                        path.addLine(to: CGPoint(x: w / 2, y: h))
                        path.move(to: CGPoint(x: 0, y: h / 2))
                        path.addLine(to: CGPoint(x: w, y: h / 2))
                    }.stroke(.white.opacity(0.20), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    Circle().fill(.tint).frame(width: 13, height: 13).position(x: x, y: y)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).updating($dragging) { _, active, _ in active = true }.onChanged { drag in
                    guard w > 18, h > 18 else { return }
                    editing(true)
                    let dx = Double((drag.location.x - 9) / (w - 18)) - 0.5
                    let dy = 0.5 - Double((drag.location.y - 9) / (h - 18))
                    tip = [min(0.5, max(-0.5, dx)), min(0.5, max(-0.5, dy)), tip.z]
                }.onEnded { _ in editing(false) })
                .onChange(of: dragging) { if !dragging { editing(false) } }
            }.frame(height: 100)
            .accessibilityLabel(bend ? "Guide bend offset" : "Guide tip offset")
            .accessibilityRepresentation {
                Slider(value: $tip.x, in: -0.5...0.5) { Text("Sideways") }.accessibilityIdentifier("studio.guideX")
                Slider(value: $tip.y, in: -0.5...0.5) { Text("Height") }.accessibilityIdentifier("studio.guideY")
            }
        }.font(.callout)
    }
}

private struct StudioSculptPin: View {
    @Bindable var portrait: StudioScenePortrait
    let pin: StudioScenePortrait.SurfacePin
    let index: Int
    @GestureState private var travel: CGFloat?
    @State private var hovering = false

    var body: some View {
        let locked = portrait.locked.contains(index)
        let value = min(1, max(0, portrait.values[index] + Double(travel ?? 0) / 120))
        let label = locked ? "Locked" : value.formatted(.percent.precision(.fractionLength(0)))
        let active = hovering || travel != nil
        let selected = pin.name == portrait.activePin
        Button { portrait.select(pin) } label: {
            ZStack {
                Circle().fill(selected || active ? Color.orange : Color.black.opacity(0.48))
                    .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
                    .frame(width: active ? 18 : 14, height: active ? 18 : 14)
                Image(systemName: locked ? "lock.fill" : "arrow.left.and.right")
                    .font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
            }.frame(width: 24, height: 24).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .updating($travel) { gesture, distance, _ in
                distance = locked ? 0 : gesture.translation.width
            }
            .onEnded { portrait.select(pin, translation: Double($0.translation.width)) })
        .onHover { hovering = $0 }
        .overlay {
            if active {
                Text(pin.name + "   " + label).font(.caption.bold()).monospacedDigit()
                    .fixedSize().padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.regularMaterial, in: Capsule())
                    .offset(x: pin.x < 0.22 ? 62 : (pin.x > 0.78 ? -62 : 0), y: pin.y < 0.15 ? 28 : -28)
                    .allowsHitTesting(false)
            }
        }
        .zIndex(active ? 1 : 0)
        .accessibilityLabel(pin.name)
        .accessibilityValue(label)
        .accessibilityIdentifier("studio.profile.pin." + pin.id)
    }
}

// The divider clips two existing images. Its position stays local to this view,
// outside StudioScenePortrait.View and the render and edit histories.
private struct StudioPhotoComparison: View {
    let photo, preview: CGImage
    let profile: Bool
    @State private var reference: StudioPhotoAlignment.Face?
    @State private var alignment: StudioPhotoAlignment?
    @State private var measured: CGImage?
    @State private var separate = false
    @State private var divider: CGFloat = 0.5

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(photoTitle, systemImage: "photo")
                Spacer()
                Label("Portrait", systemImage: "person.crop.square")
            }
            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).frame(height: 36)
            .overlay {
                if measured !== preview {
                    ProgressView().controlSize(.small)
                } else if alignment != nil {
                    Button(separate ? "Split view" : "Side by side") { separate.toggle() }
                        .controlSize(.small)
                        .help("Switch between the aligned split and both uncropped views.")
                        .accessibilityIdentifier("studio.profile.compareLayout")
                }
            }
            if !separate, let alignment, let measured {
                split(alignment, image: measured)
                    .opacity(measured === preview ? 1 : 0.55)
            } else {
                HStack(spacing: 4) {
                    ForEach([photo, preview], id: \.self) { image in
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .task(id: ObjectIdentifier(preview)) {
            if reference == nil {
                let face = await StudioPhotoAlignment.Face.measure(photo, profile: profile)
                guard !Task.isCancelled else { return }
                reference = face
            }
            if let reference {
                let face = await StudioPhotoAlignment.Face.measure(preview, profile: profile)
                guard !Task.isCancelled else { return }
                alignment = face.flatMap { StudioPhotoAlignment(photo: reference, portrait: $0, profile: profile) }
            }
            measured = preview
        }
    }

    private var photoTitle: String {
        if !separate, alignment?.mirror == true { return "Side · mirrored" }
        return profile ? "Side photo" : "Front photo"
    }

    private func split(_ alignment: StudioPhotoAlignment, image: CGImage) -> some View {
        GeometryReader { proxy in
            let crop = alignment.crop
            let scale = min(proxy.size.width / crop.width, proxy.size.height / crop.height)
            let width = crop.width * scale, height = crop.height * scale
            let x = width * divider
            ZStack(alignment: .topLeading) {
                aligned(image, alignment.portrait, crop, scale, mirror: false)
                aligned(photo, alignment.photo, crop, scale, mirror: alignment.mirror)
                    .mask(alignment: .leading) { Rectangle().frame(width: x) }
                Rectangle().fill(.white.opacity(0.9)).frame(width: 1, height: height)
                    .shadow(color: .black.opacity(0.7), radius: 1)
                    .position(x: x, y: height / 2)
                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(.black.opacity(0.72), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.7)))
                    .position(x: min(width - 18, max(18, x)), y: height - 26)
            }
            .frame(width: width, height: height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if width > 0 { divider = min(1, max(0, value.location.x / width)) }
            })
            .help("Drag across the aligned views to reveal the photo or the portrait.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Photo and portrait divider")
            .accessibilityValue("\(Int((divider * 100).rounded()))% photo")
            .accessibilityIdentifier("studio.profile.divider")
            .accessibilityAdjustableAction { direction in
                divider = min(1, max(0, divider + (direction == .increment ? 0.1 : -0.1)))
            }
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
    }

    private func aligned(_ image: CGImage, _ face: StudioPhotoAlignment.Face,
                         _ crop: CGRect, _ scale: CGFloat, mirror: Bool) -> some View {
        let factor = scale / face.height
        let eye = UnitPoint(x: face.eye.x / face.size.width, y: face.eye.y / face.size.height)
        return Image(decorative: image, scale: 1).resizable().interpolation(.high)
            .frame(width: face.size.width * factor, height: face.size.height * factor)
            .rotationEffect(.radians(-face.roll), anchor: eye)
            .scaleEffect(x: mirror ? -1 : 1, y: 1, anchor: eye)
            .offset(x: -crop.minX * scale - face.eye.x * factor, y: -crop.minY * scale - face.eye.y * factor)
            .frame(width: crop.width * scale, height: crop.height * scale, alignment: .topLeading)
    }
}

struct StudioScenePortraitView: View {
    @Bindable var portrait: StudioScenePortrait
    weak var owner: StudioWindowController?
    @State private var attachment: Task<Void, Never>?
    private enum Reference { case off, front, side }
    @State private var reference = Reference.off
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingNumber: Int?
    private let gold = Color(red: 0.95, green: 0.75, blue: 0.54)

    var body: some View {
        let request = portrait.view
        VStack(spacing: 0) {
            HStack {
                Label(portrait.name, systemImage: "person.crop.square").font(.title2.weight(.medium))
                Text(portrait.lighting.map { $0.label + " preview" } ?? "Scene portrait").foregroundStyle(.secondary)
                Spacer()
                if portrait.usesIonaControls {
                    Toggle("Hide hair", isOn: $portrait.hideHair)
                        .toggleStyle(.button).accessibilityIdentifier("studio.profile.hideHair")
                        .help("Inspect the hairline and silhouette without the fitted hair. Preview only.")
                    Toggle("Clay", isOn: $portrait.clay)
                        .toggleStyle(.button).accessibilityIdentifier("studio.profile.clay")
                        .help("Inspect skin and lips under the shot lighting without pigment or texture. Preview only.")
                }
                if !portrait.angleCameras.isEmpty {
                    Toggle("Three views", isOn: $portrait.threeViews)
                        .toggleStyle(.button).accessibilityIdentifier("studio.profile.angles")
                        .help("Compare the front, three-quarter and profile views at this frame. Refine uses 32 samples on the large view.")
                }
                if portrait.isStudy {
                    quickPreview.disabled(portrait.refined).opacity(portrait.refined ? 0.5 : 1)
                }
                Toggle("Original", isOn: $portrait.comparing)
                    .toggleStyle(.button).accessibilityIdentifier("studio.profile.original")
                Toggle(portrait.isStudy ? "Refine" : "Path trace", isOn: $portrait.refined)
                    .toggleStyle(.button).accessibilityIdentifier("studio.profile.refine")
            }.padding(16)
            Divider()
            HStack(spacing: 0) {
                ZStack {
                    Color.black.opacity(0.55)
                    VStack(spacing: 6) {
                        portraitPreview
                        if portrait.threeViews {
                            angleStrip.disabled(portrait.displayed != request)
                        }
                    }
                    if portrait.displayed != request && portrait.problem == nil {
                        ProgressView().padding(14).background(.regularMaterial, in: Circle())
                    }
                }
                Divider()
                controls.frame(width: 296).padding(20)
            }
            Divider()
            HStack {
                if portrait.attachingBody {
                    ProgressView().controlSize(.small)
                    Text("Fitting the neck, hair and walk…")
                } else if portrait.stale {
                    Text("Scene changed. Close and reopen the portrait.").foregroundStyle(.orange)
                } else if portrait.numberIndex != nil {
                    Text("Confirm the value or cancel it before applying.").foregroundStyle(gold)
                } else if portrait.pendingPhotos {
                    Text("Fit or clear the selected files in Photo fit before applying.").foregroundStyle(gold)
                } else if let message = portrait.problem {
                    Text(message).foregroundStyle(.orange).lineLimit(2).help(message)
                } else if portrait.poseCount > 0 {
                    Text("Apply \(portrait.poseCount) face edits across \(portrait.stagedPoses.count) frames in one step.")
                        .foregroundStyle(gold)
                } else {
                    Text("Apply to the open project in one undo step. The Studio draft stays separate.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if portrait.offersBody {
                    Button("Add body") {
                        attachment = Task {
                            if await portrait.addBody() {
                                dismiss()
                                owner?.window?.makeKeyAndOrderFront(nil)
                            }
                        }
                    }
                    .disabled(!portrait.canAttachBody)
                    .accessibilityIdentifier("studio.profile.addBody")
                    .help(portrait.changed ? "Apply your portrait edits first." : "Fit a clothed body and a walking take to this portrait in one undo step.")
                }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply to Scene") {
                    if portrait.apply() { dismiss() }
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .disabled(!portrait.ready).accessibilityIdentifier("studio.profile.apply")
            }.padding(16)
        }
        .frame(width: portrait.usesIonaControls ? 855 : 810, height: portrait.usesIonaControls ? 712 : 608)
        .background(Color(white: 0.115)).preferredColorScheme(.dark).tint(gold)
        .disabled(portrait.attachingBody)
        .interactiveDismissDisabled(portrait.attachingBody)
        .onDisappear { attachment?.cancel() }
        .task(id: request) { await portrait.preview(request) }
    }

    private var referencePhoto: CGImage? {
        guard portrait.photoPage else { return nil }
        switch reference {
        case .off: return nil
        case .front: return portrait.frontPhoto
        case .side: return portrait.sidePhoto
        }
    }

    @ViewBuilder private var portraitPreview: some View {
        if let referencePhoto, let image = portrait.image, portrait.orbit == nil {
            StudioPhotoComparison(photo: referencePhoto, preview: image, profile: reference == .side)
                .id(ObjectIdentifier(referencePhoto))
        } else {
            standardPreview
        }
    }

    private var standardPreview: some View {
        HStack(spacing: 4) {
            if let referencePhoto {
                Image(decorative: referencePhoto, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topLeading) {
                        Text(reference == .front ? "Front photo" : "Side photo")
                            .font(.caption.weight(.medium)).padding(6)
                            .background(.black.opacity(0.7), in: Capsule()).padding(8)
                    }
            }
            if let image = portrait.image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .overlay {
                        GeometryReader { size in
                            if portrait.orbit != nil {
                                Color.clear.contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 3).onEnded { portrait.orbitDrag($0.translation) })
                                    .accessibilityLabel("Drag to orbit the portrait")
                            }
                            ForEach(portrait.pins) { pin in
                                if let index = portrait.keys.firstIndex(where: { $0.name == pin.name }) {
                                    StudioSculptPin(portrait: portrait, pin: pin, index: index)
                                        .position(x: pin.x * size.size.width, y: pin.y * size.size.height)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func compareButton(_ choice: Reference, _ title: String, enabled: Bool) -> some View {
        Toggle(title, isOn: Binding(get: { reference == choice }, set: { compare($0 ? choice : .off) }))
            .toggleStyle(.button).disabled(!enabled)
            .accessibilityIdentifier("studio.profile.compare" + title)
            .help("Compare this photo with the portrait. Drag the divider when the faces align.")
    }

    private func compare(_ choice: Reference) {
        reference = choice
        guard choice != .off, portrait.orbit == nil else { return }
        // Only follow a known camera rig. Preserve custom viewpoints and orbits.
        if let camera = choice == .front ? portrait.angleCameras.first : portrait.angleCameras.last {
            portrait.camera = camera
        }
    }

    private func photoButton(side: Bool) -> some View {
        let selected = side ? portrait.sidePhoto : portrait.frontPhoto
        let label = side ? "Side" : "Front"
        return Button { portrait.choosePhoto(side: side) } label: {
            HStack(spacing: 7) {
                if let selected {
                    Image(decorative: selected, scale: 1).resizable().scaledToFit().frame(width: 47, height: 58)
                } else {
                    Image(systemName: "photo.badge.plus").font(.title2).frame(width: 47, height: 58)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).bold()
                    Text(selected == nil ? "Choose…" : "Replace…").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 4).frame(maxWidth: .infinity)
        }
        .disabled(!portrait.canChoosePhoto)
        .accessibilityIdentifier(side ? "studio.profile.side" : "studio.profile.front")
    }

    @ViewBuilder private var photoControls: some View {
        HStack { photoButton(side: false); photoButton(side: true) }
        if portrait.frontPhoto != nil || portrait.sidePhoto != nil {
            HStack {
                Label("Compare", systemImage: "rectangle.split.2x1")
                Spacer()
                compareButton(.front, "Front", enabled: portrait.frontPhoto != nil)
                compareButton(.side, "Side", enabled: portrait.sidePhoto != nil)
            }
        }
        HStack {
            Button(portrait.photoIndices.isEmpty ? "Fit photos" : "Refit photos") {
                Task { await portrait.fitPhotos() }
            }
            .buttonStyle(.borderedProminent).disabled(!portrait.canFit)
            .accessibilityIdentifier("studio.profile.fit")
            if portrait.loading { ProgressView().controlSize(.small) }
            Spacer()
            Button("Clear files") {
                reference = .off
                portrait.discardPhotos()
            }
            .accessibilityIdentifier("studio.profile.clearFiles")
            .disabled(portrait.loading || (portrait.frontPhoto == nil && portrait.sidePhoto == nil && portrait.photoError == nil))
            .help("Remove the local references. Keep the current shape settings.")
        }
        if let message = portrait.photoError {
            Text(message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        if portrait.photoIndices.isEmpty {
            Text("Choose two photos of the same person with a relaxed expression. Look straight ahead in one and turn fully sideways in the other.")
            Text("Fit eyes, nose, mouth and jaw on this Mac. Only the editable shapes are saved.")
                .foregroundStyle(.secondary)
        } else {
            ForEach(portrait.photoIndices, id: \.self) { index in control(index) }
            HStack {
                Button(portrait.isStudy ? "Base" : "Iona") { for i in portrait.photoIndices { portrait.set(i, 0) } }
                    .accessibilityIdentifier("studio.profile.base")
                    .help("Zero the unlocked photo weights. Keep your sculpt edits.")
                Button("Full fit") { for i in portrait.photoIndices { portrait.set(i, 1) } }
                    .accessibilityIdentifier("studio.profile.full")
                Spacer()
                Button("Reset unlocked") { portrait.reset() }
                    .accessibilityIdentifier("studio.profile.resetFit")
                    .help("Restore the saved weights on unlocked regions.")
            }.disabled(portrait.comparing || portrait.loading || portrait.stale)
            if !portrait.locked.isDisjoint(with: portrait.photoIndices) {
                Text("Unlock all four photo shapes to refit.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var angleStrip: some View {
        HStack(spacing: 16) {
            ForEach(portrait.angleCameras.indices, id: \.self) { i in
                let id = portrait.angleCameras[i]
                let current = portrait.camera == id
                Button {
                    portrait.camera = id
                } label: {
                    VStack(spacing: 3) {
                        ZStack {
                            Color.black
                            if let image = portrait.images[id] {
                                Image(decorative: image, scale: 1).resizable().scaledToFit()
                            }
                        }
                        .frame(width: 88, height: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(current ? gold : .clear, lineWidth: 2))
                        Text(["Front", "Three-quarter", "Profile"][i])
                            .font(.caption.weight(.medium)).foregroundStyle(current ? gold : .white)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("studio.profile.angle.\(i)")
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
        .padding(.vertical, 7)
    }

    private func orbitSlider(_ name: String, _ key: WritableKeyPath<StudioPortraitOrbit, Double>,
                             _ range: ClosedRange<Double>, _ state: StudioPortraitOrbit) -> some View {
        let zoom = key == \.zoom
        return HStack(spacing: 5) {
            Text(name).frame(width: 67, alignment: .leading)
            Slider(value: Binding(get: { state[keyPath: key] }, set: { v in portrait.orbit?[keyPath: key] = v }),
                   in: range, step: zoom ? 0.01 : 1)
                .accessibilityLabel(name).accessibilityIdentifier("studio.profile.orbit." + name)
            Text(zoom ? state.zoom.formatted(.percent.precision(.fractionLength(0))) : "\(Int(state[keyPath: key]))°")
                .monospacedDigit().frame(width: 46, alignment: .trailing)
        }
    }

    private var quickPreview: some View {
        HStack(spacing: 3) {
            previewChoice("Scene", .scene, "scene", "Use the scene display settings in the raster preview.")
            previewChoice("Film", .film, "film", "Smooth edges and roll off highlights in the raster preview.")
            if portrait.canTracePreview {
                previewChoice("Traced", .traced, "traced", "Trace eight samples through the eyes, skin and hair. Uses the scene lights and native denoising.")
            }
        }
    }

    private func previewChoice(_ label: String, _ value: StudioPortraitFilm.Preview, _ key: String, _ help: String) -> some View {
        let selected = portrait.quick == value
        return Button {
            portrait.quick = value
        } label: {
            Text(label).fontWeight(selected ? .semibold : .regular)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .foregroundStyle(selected ? Color.black : Color.primary)
                .background(selected ? gold : Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("studio.profile." + key)
        .accessibilityValue(selected ? "Selected" : "")
        .help(help)
    }

    private var filmControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Finish").foregroundStyle(.secondary)
                Spacer()
                Button("Native") { portrait.finish = nil }
                    .disabled(portrait.finish == nil)
                    .accessibilityIdentifier("studio.profile.finish.native")
                ForEach(PortraitFinish.allCases, id: \.self) { option in
                    Button(option == .oidnAgx ? "Both" : option.label) { portrait.finish = option }
                        .disabled(portrait.finish == option)
                        .help(option.label)
                        .accessibilityIdentifier("studio.profile.finish." + option.rawValue)
                }
            }
            HStack {
                Toggle("1024 × 1280", isOn: $portrait.fullSize)
                    .accessibilityIdentifier("studio.profile.fullSize")
                Spacer()
                Button("Save PNG…") {
                    guard let image = portrait.image, portrait.displayed == portrait.view else { return }
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.png]
                    panel.nameFieldStringValue = "Portrait.png"
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    do {
                        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                            throw PolyCoreError.invalidOperation("Could not encode the portrait.")
                        }
                        try data.write(to: url, options: .atomic)
                    } catch { NSApp.presentError(error) }
                }
                .disabled(portrait.displayed != portrait.view || portrait.image == nil || portrait.problem != nil)
                .accessibilityIdentifier("studio.profile.savePicture")
            }
        }
        .help("Preview and PNG only. OIDN removes noise. AgX replaces the display transform. Both use local Blender 5.3 libraries.")
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("VIEW").font(.caption.bold()).foregroundStyle(gold)
                Spacer()
                if portrait.canOrbit {
                    if portrait.orbit != nil {
                        Button("Reset") { portrait.orbit = StudioPortraitOrbit() }
                            .accessibilityIdentifier("studio.profile.orbitReset")
                    }
                    Button(portrait.orbit == nil ? "Orbit" : "Exit orbit") { portrait.toggleOrbit() }
                        .accessibilityIdentifier("studio.profile.orbit")
                        .help("Drag the image to turn around the head. Preview only.")
                }
            }
            if let orbit = portrait.orbit {
                VStack(spacing: 2) {
                    orbitSlider("Turn", \.yaw, -180...180, orbit)
                    orbitSlider("Elevation", \.pitch, -50...50, orbit)
                    orbitSlider("Zoom", \.zoom, 0.65...2.5, orbit)
                }
            } else {
                Picker("Camera", selection: Binding(get: { portrait.camera }, set: { id in
                    if !portrait.angleCameras.contains(id) { portrait.threeViews = false }
                    portrait.camera = id
                })) {
                    ForEach(portrait.cameras, id: \.self) { id in
                        Text(portrait.original.objects[id]?.name ?? "Camera").tag(id)
                    }
                }.accessibilityIdentifier("studio.profile.camera")
            }
            if portrait.span.lowerBound < portrait.span.upperBound {
                HStack {
                    Text("Frame \(portrait.frame)").monospacedDigit().frame(width: 86, alignment: .leading)
                    Slider(value: Binding(get: { Double(portrait.frame) }, set: { portrait.frame = Int($0) }),
                           in: Double(portrait.span.lowerBound)...Double(portrait.span.upperBound), step: 1)
                        .accessibilityLabel("Frame")
                }
            }
            let recent = portrait.reviewFrames
            if recent.count > 1 {
                HStack(spacing: 8) {
                    Image(systemName: "film").foregroundStyle(gold)
                        .accessibilityLabel("Reviewed frames")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(recent, id: \.self) { frame in
                                Button(String(frame)) { portrait.visit(frame) }
                                    .monospacedDigit()
                                    .disabled(frame == portrait.frame)
                                    .accessibilityIdentifier("studio.profile.visit." + String(frame))
                            }
                        }
                    }
                }.help("Return to a reviewed frame with this edit, camera and light.")
            }
            if portrait.refined { filmControls }
            if portrait.usesIonaControls && portrait.hasStudyLights {
                HStack(spacing: 5) {
                    Text("Light").foregroundStyle(.secondary)
                    Spacer()
                    Button("Scene") { portrait.lighting = nil }
                        .disabled(portrait.lighting == nil)
                        .accessibilityIdentifier("studio.profile.light.scene")
                    ForEach(StudioPortraitLighting.allCases, id: \.self) { light in
                        Button(light.label) { portrait.lighting = light }
                            .disabled(portrait.lighting == light)
                            .accessibilityIdentifier("studio.profile.light." + light.rawValue)
                    }
                }.help("Compare lamp intensity presets without switching takes. Preview only.")
            }
            Divider()
            if portrait.usesIonaControls {
                Picker("Portrait controls", selection: $portrait.page) {
                    Text("Sculpt").tag(StudioScenePortrait.Page.sculpt)
                    Text("Photo fit").tag(StudioScenePortrait.Page.photos)
                    Text("Appearance").tag(StudioScenePortrait.Page.appearance)
                    if portrait.appearance.strands != nil {
                        Text("Hair").tag(StudioScenePortrait.Page.hair)
                    }
                    if !portrait.expressions.isEmpty {
                        Text("Expression").tag(StudioScenePortrait.Page.expression)
                        if portrait.gazeControl != nil {
                            Text("Gaze").tag(StudioScenePortrait.Page.gaze)
                        }
                    }
                }.pickerStyle(.menu).accessibilityIdentifier("studio.profile.pages")
            } else if portrait.isStudy || portrait.initialSkin != nil || portrait.initialEyes != nil ||
                        portrait.initialProportions != nil || portrait.initialComplexion != nil ||
                        portrait.offersActing || portrait.initialHair != nil {
                Picker("Portrait controls", selection: $portrait.page) {
                    Text("Sculpt").tag(StudioScenePortrait.Page.sculpt)
                    if portrait.isStudy { Text("Photo fit").tag(StudioScenePortrait.Page.photos) }
                    if portrait.initialProportions != nil {
                        Text("Body").tag(StudioScenePortrait.Page.body)
                    }
                    if portrait.initialSkin != nil || portrait.initialComplexion != nil {
                        Text("Skin").tag(StudioScenePortrait.Page.skin)
                    }
                    if portrait.initialHair != nil {
                        Text("Hair").tag(StudioScenePortrait.Page.hair)
                    }
                    if portrait.offersActing {
                        Text("Acting").tag(StudioScenePortrait.Page.acting)
                    }
                    if portrait.initialEyes != nil {
                        Text("Eyes").tag(StudioScenePortrait.Page.eyes)
                    }
                }.pickerStyle(.menu).accessibilityIdentifier("studio.profile.pages")
            }
            if portrait.page == .acting, portrait.offersActing {
                actingControls(portrait.view.acting)
            } else if portrait.page == .body, let proportions = portrait.view.proportions {
                bodyControls(proportions)
            } else if portrait.page == .eyes, let eyes = portrait.view.eyes {
                eyeControls(eyes)
            } else if portrait.page == .skin {
                skinControls(portrait.view.skin)
            } else if portrait.page == .gaze, let eyes = portrait.gazeControl {
                gazeControls(eyes)
            } else if portrait.page == .expression {
                expressionControls
            } else if portrait.page == .hair, let hair = portrait.view.fittedHair {
                PortraitHairPanel(portrait: portrait, hair: hair)
            } else if portrait.page == .hair, let style = portrait.view.appearance.strands {
                ScrollView {
                    strandControls(style).padding(.trailing, 8)
                }
            } else if portrait.page == .appearance {
                ScrollView { appearanceControls.padding(.trailing, 8) }
            } else if portrait.photoPage {
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        if let message = portrait.photoConflict {
                            Label("Photo fit unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(gold)
                            Text(message).fixedSize(horizontal: false, vertical: true)
                        } else {
                            photoControls
                        }
                    }.padding(.trailing, 8)
                }
            } else {
                HStack {
                    if portrait.baseCount > 4 {
                        Picker("Face region", selection: $portrait.region) {
                            ForEach(portrait.regions, id: \.self) { area in Text(area.rawValue).tag(area) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("studio.profile.region")
                        if portrait.usesIonaControls {
                            Toggle("Pins", isOn: $portrait.showPins)
                                .toggleStyle(.button).accessibilityIdentifier("studio.profile.pins")
                                .help("Pick a feature or drag horizontally to adjust its paired shape.")
                        }
                    } else {
                        Text("FACE").font(.caption.bold()).foregroundStyle(gold)
                    }
                    Spacer()
                    Button("Reset unlocked") { portrait.reset() }
                        .help("Restore the unlocked controls in the selected region.")
                        .disabled(!portrait.canRestoreSculpt)
                        .accessibilityIdentifier("studio.profile.reset")
                }
                if portrait.baseCount > 4 {
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(portrait.sculptIndices, id: \.self) { index in control(index) }
                        }.padding(.trailing, 8)
                    }.id(portrait.region)
                } else {
                    ForEach(portrait.sculptIndices, id: \.self) { index in control(index) }
                }
                Text(portrait.showPins
                     ? "Click a pin to select its region. Drag left to reduce or right to increase the shape. Release to preview."
                     : "Lock a feature to protect its current value. Original shows the scene before this edit.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func eyeControls(_ material: StudioScenePortrait.EyeFinish) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Eye finish").font(.headline)
                    Spacer()
                    Button("Reset eyes") { portrait.resetEyes() }
                        .disabled(material == portrait.initialEyes)
                        .accessibilityIdentifier("studio.profile.eyes.reset")
                }
                ForEach(StudioScenePortrait.EyeControl.allCases, id: \.self) { field in
                    VStack(spacing: 4) {
                        HStack {
                            Text(field.rawValue)
                            Spacer()
                            Text(field.read(material), format: .number.precision(.fractionLength(3)))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: Binding(get: { field.read(portrait.view.eyes ?? material) },
                                              set: { portrait.setEye(field, $0) }),
                               in: field.range, step: 0.001)
                            .accessibilityLabel(field.rawValue)
                            .accessibilityIdentifier("studio.profile.eyes." + String(describing: field))
                    }
                }
                Text(material.hasCornea ? "Ray tracing shows the curved cornea. IOR bends light over the recessed iris. Roughness softens the reflections. Sclera brightness controls the whites." : "Ray tracing shows the light reflected across iris and pupil. IOR controls its strength. Higher roughness softens the reflection. Sclera brightness scales the tinted whites.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.trailing, 8)
        }.disabled(portrait.comparing || portrait.loading || portrait.stale)
    }

    private func signedSlider(_ title: String, _ id: String, _ value: Double,
                              set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(value, format: .number.precision(.fractionLength(2)))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { value }, set: set), in: -1...1, step: 0.025)
                .accessibilityLabel(title)
                .accessibilityIdentifier("studio.profile." + id)
        }
    }

    private func actingControls(_ acting: PortraitActing) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("New performance").font(.headline)
                    Spacer()
                    Button("Reset") { portrait.updateActing { $0 = PortraitActing() } }
                        .disabled(acting == PortraitActing())
                        .accessibilityIdentifier("studio.profile.acting.reset")
                }
                Text("Scrub the timeline to check the movement. Apply creates an editable take and keeps the original.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                signedSlider("Glance", "acting.glance", acting.glance) { value in
                    portrait.updateActing { $0.glance = value }
                }
                actingAmount("Blink", "blink", \.blink, acting)
                actingAmount("Smile", "smile", \.smile, acting)
                actingAmount("Breath", "breath", \.breath, acting)
                Divider()
                HStack {
                    Text("Speech cues").font(.headline)
                    Spacer()
                    if acting.speech.isEmpty {
                        Button("Try example") { portrait.updateActing { $0.speech = SpeechCues.example } }
                            .accessibilityIdentifier("studio.profile.acting.example")
                    } else {
                        Button("Clear") { portrait.updateActing { $0.speech = "" } }
                            .accessibilityIdentifier("studio.profile.acting.clear")
                    }
                }
                TextEditor(text: Binding(get: { portrait.view.acting.speech }, set: { text in
                    portrait.updateActing { $0.speech = text }
                }))
                .font(.system(.body, design: .monospaced)).frame(height: 122)
                .accessibilityLabel("Speech cues").accessibilityIdentifier("studio.profile.acting.speech")
                Text("One frame and sound per line, optionally followed by strength. Use REST to close the mouth. Cues animate the lips and jaw without audio.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.trailing, 8)
        }.disabled(portrait.comparing || portrait.loading || portrait.stale)
    }

    private func actingAmount(_ title: String, _ id: String, _ key: WritableKeyPath<PortraitActing, Double>,
                              _ acting: PortraitActing) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(acting[keyPath: key], format: .percent).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { acting[keyPath: key] }, set: { value in
                portrait.updateActing { $0[keyPath: key] = value }
            }), in: 0...1, step: 0.025)
            .accessibilityLabel(title)
            .accessibilityIdentifier("studio.profile.acting." + id)
        }
    }

    private func bodyControls(_ body: PortraitProportions) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Proportions").font(.headline)
                    Spacer()
                    Button("Reset body") { portrait.resetProportions() }
                        .disabled(body == portrait.initialProportions)
                        .accessibilityIdentifier("studio.profile.body.reset")
                }
                signedSlider("Shoulders", "body.shoulders", body.shoulders) { portrait.setProportion(\.shoulders, $0) }
                signedSlider("Chest", "body.chest", body.chest) { portrait.setProportion(\.chest, $0) }
                signedSlider("Waist", "body.waist", body.waist) { portrait.setProportion(\.waist, $0) }
                signedSlider("Hips", "body.hips", body.hips) { portrait.setProportion(\.hips, $0) }
                Text("The clothes follow the body. Zero restores the original width at each region.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.trailing, 8)
        }.disabled(portrait.comparing || portrait.loading || portrait.stale)
    }

    private func skinControls(_ material: MaterialResource?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(material?.name ?? "Complexion").font(.headline)
                    Spacer()
                    Button("Reset skin") { portrait.resetSkin() }
                        .disabled(material == portrait.initialSkin && portrait.view.complexion == portrait.initialComplexion
                                  && portrait.view.skinLightMode == portrait.initialSkinLightMode)
                        .accessibilityIdentifier("studio.profile.skin.reset")
                }
                if let mode = portrait.view.skinLightMode {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Relight skin").font(.subheadline)
                        Picker("Relight skin", selection: Binding(
                            get: { portrait.view.skinLightMode ?? mode },
                            set: { portrait.setSkinLightMode($0) })) {
                            Text("Source").tag(PortraitSkinLight.Mode.source)
                            Text("Even").tag(PortraitSkinLight.Mode.even)
                            Text("Detail").tag(PortraitSkinLight.Mode.detail)
                            Text("Soft lids").tag(PortraitSkinLight.Mode.softLids)
                        }
                        .labelsHidden().pickerStyle(.segmented)
                        .accessibilityIdentifier("studio.profile.skin.relight")
                        Text("Even reduces baked shadows. Detail preserves freckles and folds. Soft lids reduces shadows in the lid texture. Source restores the original.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let complexion = portrait.view.complexion {
                    signedSlider("Age", "skin.age", complexion.age) { portrait.setComplexion(\.age, $0) }
                    signedSlider("Skin tone", "skin.skinTone", complexion.skinTone) { portrait.setComplexion(\.skinTone, $0) }
                    Text("Move right to age the face or lighten the skin. Zero restores the starter setting.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let material {
                    if portrait.initialComplexion != nil { Divider() }
                    ForEach(StudioScenePortrait.SkinControl.allCases, id: \.self) { field in
                        VStack(spacing: 4) {
                            HStack {
                                Text(field.rawValue)
                                Spacer()
                                Text(field.read(material), format: .number.precision(.fractionLength(2)))
                                    .monospacedDigit().foregroundStyle(.secondary)
                            }
                            Slider(value: Binding(get: { field.read(portrait.view.skin ?? material) },
                                                  set: { portrait.setSkin(field, $0) }),
                                   in: field.range, step: 0.01)
                                .accessibilityLabel(field.rawValue)
                                .accessibilityIdentifier("studio.profile.skin." + String(describing: field))
                        }
                    }
                    Text("Use ray tracing to judge scattering and pore detail. Roughness scales the shine map across the face and lips.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.trailing, 8)
        }.disabled(portrait.comparing || portrait.loading || portrait.stale)
    }

    private func gazeControls(_ eyes: FaceControl) -> some View {
        let glance = Result { try portrait.proposedGlance() }
        let point = portrait.poseValue(eyes)
        let frames = portrait.stagedPoses.compactMap { $0.value[eyes.id] == nil ? nil : $0.key }.sorted()
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("AIM AT FRAME \(portrait.frame)").font(.caption.bold()).foregroundStyle(gold)
                    Spacer()
                    Button("Center") { portrait.pose(eyes.id, value: .zero) }
                        .accessibilityIdentifier("studio.profile.centerGaze")
                }
                GeometryReader { box in
                    let pad = CharacterStudioSession.GazePad(box.size)
                    ZStack {
                        RoundedRectangle(cornerRadius: 9).fill(.black.opacity(0.3))
                        Path { path in
                            for step in -2...2 {
                                let t = Double(step) / 2
                                path.move(to: pad.point([t, -1]))
                                path.addLine(to: pad.point([t, 1]))
                                path.move(to: pad.point([-1, t]))
                                path.addLine(to: pad.point([1, t]))
                            }
                        }.stroke(.white.opacity(0.14), lineWidth: 1)
                        Circle().stroke(.white.opacity(0.6)).frame(width: 9, height: 9)
                        if let point {
                            Path { path in
                                path.move(to: pad.mid)
                                path.addLine(to: pad.point(point))
                            }.stroke(gold.opacity(0.7), lineWidth: 1.5)
                            Circle().fill(gold).frame(width: 17, height: 17)
                                .overlay(Circle().stroke(.white, lineWidth: 2)).position(pad.point(point))
                        }
                    }.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged {
                            portrait.dragGaze($0.location, in: box.size)
                        })
                        .accessibilityLabel("Aim both eyes from the front")
                        .accessibilityIdentifier("studio.profile.aimGaze")
                }.frame(height: 144)
                if let point { expressionPad(eyes, point) }
                Divider()
                switch glance {
                case .success(let points):
                    Text("Start at \(points[0].frame), arrive at \(points[1].frame), hold to \(points[2].frame) and return at \(points[3].frame).")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Button("Make a glance") { portrait.stageGlance() }
                        .accessibilityIdentifier("studio.profile.glance")
                case .failure(let error):
                    Text(error.localizedDescription).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !frames.isEmpty {
                    HStack {
                        Text("Gaze keys").font(.caption.bold())
                        Spacer()
                        Button("Discard gaze") { portrait.discardGaze() }
                            .accessibilityIdentifier("studio.profile.discardGaze")
                    }
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(frames, id: \.self) { f in
                                Button(String(f)) { portrait.frame = f }
                                    .disabled(f == portrait.frame)
                                    .accessibilityIdentifier("studio.profile.gazeFrame." + String(f))
                            }
                        }
                    }
                }
            }.padding(.trailing, 8)
        }.disabled(point == nil || portrait.comparing || portrait.loading || portrait.stale)
    }

    private var expressionControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("KEY AT FRAME \(portrait.frame)").font(.caption.bold()).foregroundStyle(gold)
                Spacer()
                Button("Discard all") { portrait.discardPose() }
                    .disabled(portrait.poseCount == 0 || portrait.comparing)
                    .accessibilityIdentifier("studio.profile.discardPoses")
            }
            Text("Adjust a slider to stage a key. Apply to Scene saves all staged frames. Other takes keep their rest pose.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(portrait.expressions) { control in
                        if let point = portrait.poseValue(control) {
                            expressionPad(control, point)
                        }
                    }
                }.padding(.trailing, 8)
            }.disabled(portrait.comparing || portrait.loading || portrait.displayed?.frame != portrait.frame)
        }
    }

    private func expressionPad(_ control: FaceControl, _ point: SIMD2<Double>) -> some View {
        let keyed = portrait.stagedPoses[portrait.frame]?[control.id] != nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(control.name).fontWeight(.medium)
                if keyed { Image(systemName: "diamond.fill").foregroundStyle(gold) }
                Spacer()
                Button { portrait.discardPose(control.id) } label: { Image(systemName: "arrow.counterclockwise") }
                    .disabled(!keyed).accessibilityLabel("Discard " + control.name + " at this frame")
                    .accessibilityIdentifier("studio.profile.discard." + control.name)
            }
            ForEach(0..<2, id: \.self) { axis in
                let range = axis == 0 ? control.reach.x : control.reach.y
                if range.lowerBound < range.upperBound {
                    let title = axis == 0 ? "Horizontal" : "Vertical"
                    HStack {
                        Image(systemName: axis == 0 ? "arrow.left.and.right" : "arrow.up.and.down")
                            .frame(width: 18)
                        Slider(value: Binding(get: { point[axis] }, set: { value in
                            var target = portrait.poseValue(control) ?? point
                            target[axis] = value
                            portrait.pose(control.id, value: target)
                        }), in: range, step: 0.01)
                        .accessibilityLabel(control.name + " " + title)
                        .accessibilityIdentifier("studio.profile.pose." + control.name + "." + String(axis))
                        Text(point[axis].formatted(.percent.precision(.fractionLength(0))))
                            .monospacedDigit().frame(width: 50, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func strandTint(_ style: StudioPortraitAppearance.Strands, _ tint: StudioPortraitAppearance.Tint) -> some View {
        typealias RGB = SIMD3<UInt8>
        func color(_ c: RGB) -> Color {
            Color(.sRGB, red: Double(c.x) / 255, green: Double(c.y) / 255, blue: Double(c.z) / 255)
        }
        func put(_ roots: RGB, _ tips: RGB) {
            var next = style
            next.tint?.roots = roots
            next.tint?.tips = tips
            portrait.styleHair(next)
        }
        func well(_ label: String, roots: Bool) -> some View {
            ColorPicker(label, selection: Binding(get: { color(roots ? tint.roots : tint.tips) }, set: { value in
                let c = value.resolve(in: EnvironmentValues())
                let rgb = RGB(ColorService.linearToSRGB8(c.linearRed), ColorService.linearToSRGB8(c.linearGreen),
                              ColorService.linearToSRGB8(c.linearBlue))
                put(roots ? rgb : tint.roots, roots ? tint.tips : rgb)
            }), supportsOpacity: false)
            .accessibilityIdentifier(roots ? "studio.profile.hairRoots" : "studio.profile.hairTips")
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                well("Roots", roots: true)
                LinearGradient(colors: [color(tint.roots), color(tint.tips)], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 6).clipShape(Capsule())
                well("Tips", roots: false)
            }
            HStack {
                Button("Honey") { put([177, 147, 124], [255, 243, 225]) }
                    .accessibilityIdentifier("studio.profile.honey")
                Button("Copper") { put([126, 79, 61], [255, 167, 110]) }
                    .accessibilityIdentifier("studio.profile.copper")
                Spacer()
                Button("Clear tint") { put(.init(repeating: 255), .init(repeating: 255)) }
                    .disabled(tint == .init())
                    .accessibilityIdentifier("studio.profile.clearTint")
            }
            Text("The tint filters the existing hair color. White keeps it unchanged.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func strandControls(_ style: StudioPortraitAppearance.Strands) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("STRANDS").font(.caption.bold()).foregroundStyle(gold)
                Spacer()
                Button("Silky") {
                    var next = style
                    next.children = min(5, style.maxChildren)
                    next.clump = 0.625
                    next.flyaways = 0.06
                    next.luster = 0.65
                    portrait.styleHair(next)
                }.accessibilityIdentifier("studio.profile.silky")
                Button("Restore") {
                    if let saved = portrait.initialAppearance.strands { portrait.styleHair(saved) }
                }.disabled(style == portrait.initialAppearance.strands)
                .accessibilityIdentifier("studio.profile.hairRestore")
            }
            VStack(spacing: 5) {
                HStack {
                    Text("Density").fontWeight(.medium)
                    Spacer()
                    Text("+\(style.children) per guide").monospacedDigit()
                }
                Slider(value: Binding(get: { Double(style.children) }, set: { count in
                    var next = style
                    next.children = Int(count.rounded())
                    portrait.styleHair(next)
                }), in: 0...Double(max(1, style.maxChildren)), step: 1)
                .disabled(style.maxChildren == 0)
                .accessibilityLabel("Additional strands per guide")
                .accessibilityIdentifier("studio.profile.hairChildren")
                Text("\(style.guideCount) guides · up to \(style.count) fine strands")
                    .font(.caption).foregroundStyle(.secondary)
            }
            strandSlider("Grouping", "hairClump", style, \.clump)
            strandSlider("Flyaways", "hairFlyaways", style, \.flyaways)
            strandSlider("Luster", "hairLuster", style, \.luster, range: -1...1)
            if let tint = style.tint {
                strandTint(style, tint)
            } else {
                Text("To tint, restore the original unshared hair materials and strand maps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Grouping gathers the ends. Flyaways let individual strands stray. Luster changes the finish on both layers. Use ray tracing to check the highlights.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.disabled(portrait.comparing || portrait.loading)
    }

    private func strandSlider(_ title: String, _ key: String, _ style: StudioPortraitAppearance.Strands,
                              _ path: WritableKeyPath<StudioPortraitAppearance.Strands, Double>,
                              range: ClosedRange<Double> = 0...1) -> some View {
        let value = Binding<Double>(get: { style[keyPath: path] }, set: { value in
            var next = style
            next[keyPath: path] = value
            portrait.styleHair(next)
        })
        return VStack(spacing: 5) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer()
                Text(value.wrappedValue, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            Slider(value: value, in: range, step: 0.01)
                .accessibilityLabel(title).accessibilityIdentifier("studio.profile." + key)
        }
    }

    private func irisControls(_ rgb: SIMD3<Double>) -> some View {
        let choices: [(String, SIMD3<Double>)] = [
            ("Slate", [0.125, 0.172, 0.205]), ("Blue", [0.094, 0.229, 0.354]),
            ("Jade", [0.092, 0.20, 0.132]), ("Hazel", [0.204, 0.144, 0.052]),
            ("Amber", [0.256, 0.106, 0.028]), ("Umber", [0.095, 0.036, 0.019])
        ]
        func tint(_ c: SIMD3<Double>) -> Color {
            Color(.sRGBLinear, red: c.x, green: c.y, blue: c.z)
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Iris color").fontWeight(.medium)
                Spacer()
                ColorPicker("Iris color", selection: Binding(get: { tint(rgb) }, set: { color in
                    let c = color.resolve(in: EnvironmentValues())
                    portrait.tintIris(simd_clamp(SIMD3(Double(c.linearRed), Double(c.linearGreen), Double(c.linearBlue)), .zero, .one))
                }), supportsOpacity: false)
                .labelsHidden().disabled(portrait.irisLocked)
                .accessibilityIdentifier("studio.profile.irisColor")
                Button { portrait.irisLocked.toggle() } label: {
                    Image(systemName: portrait.irisLocked ? "lock.fill" : "lock.open")
                }
                .buttonStyle(.plain).foregroundStyle(portrait.irisLocked ? gold : Color.secondary)
                .accessibilityLabel(portrait.irisLocked ? "Unlock iris color" : "Lock iris color")
                .accessibilityIdentifier("studio.profile.lock.irisColor")
                Button {
                    if let c = portrait.initialAppearance.irisColor { portrait.tintIris(c) }
                } label: { Image(systemName: "arrow.counterclockwise") }
                .disabled(portrait.irisLocked || rgb == portrait.initialAppearance.irisColor)
                .accessibilityLabel("Restore iris color")
                .accessibilityIdentifier("studio.profile.restoreIris")
            }
            HStack(spacing: 12) {
                ForEach(choices.indices, id: \.self) { index in
                    let choice = choices[index]
                    Button { portrait.tintIris(choice.1) } label: {
                        Circle().fill(tint(choice.1)).frame(width: 28, height: 28)
                            .overlay(Circle().stroke(rgb == choice.1 ? gold : Color.white.opacity(0.25), lineWidth: 2))
                    }
                    .buttonStyle(.plain).help(choice.0).accessibilityLabel(choice.0)
                    .accessibilityIdentifier("studio.profile.iris." + choice.0)
                }
            }.disabled(portrait.irisLocked)
        }
    }

    private var appearanceControls: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("APPEARANCE").font(.caption.bold()).foregroundStyle(gold)
            ForEach(portrait.attributes, id: \.self) { item in
                let value = Binding<Double>(
                    get: { portrait.view.appearance[keyPath: item.path] },
                    set: { portrait.adjust(item, to: $0) })
                let locked = portrait.protectedAttributes.contains(item)
                let key = item.labels.key
                VStack(spacing: 5) {
                    HStack {
                        Text(item.rawValue).fontWeight(.medium)
                        Spacer()
                        Text(String(format: "%+.0f", value.wrappedValue * 100)).monospacedDigit()
                        Button {
                            if locked { portrait.protectedAttributes.remove(item) }
                            else { portrait.protectedAttributes.insert(item) }
                        } label: { Image(systemName: locked ? "lock.fill" : "lock.open") }
                        .buttonStyle(.plain).foregroundStyle(locked ? gold : Color.secondary)
                        .accessibilityLabel((locked ? "Unlock " : "Lock ") + item.rawValue)
                        .accessibilityIdentifier("studio.profile.lock." + key)
                        Button { portrait.adjust(item, to: 0) } label: { Image(systemName: "arrow.counterclockwise") }
                            .disabled(locked || value.wrappedValue == 0)
                            .accessibilityLabel("Zero " + item.rawValue)
                            .accessibilityIdentifier("studio.profile.zero." + key)
                    }
                    Slider(value: value, in: StudioPortraitAppearance.range, step: 0.01)
                        .disabled(locked)
                        .accessibilityLabel(item.rawValue).accessibilityIdentifier("studio.profile." + key)
                        .accessibilityValue(Text(String(format: "%+.0f", value.wrappedValue * 100)))
                    HStack {
                        Text(item.labels.low)
                        Spacer()
                        Text("0")
                        Spacer()
                        Text(item.labels.high)
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
            if portrait.appearance.hasLipFinish {
                Text("Lip tint changes pigment. Gloss changes how the lips catch the light. Both keep the original texture.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let iris = portrait.view.appearance.irisColor { irisControls(iris) }
            Button("Restore saved values") {
                if let iris = portrait.initialAppearance.irisColor { portrait.tintIris(iris) }
                for item in portrait.attributes {
                    portrait.adjust(item, to: portrait.initialAppearance[keyPath: item.path])
                }
            }.disabled(portrait.appearance == portrait.initialAppearance)
            Text("Zero returns to the fitted portrait. Age changes cheek and jaw fullness, skin lines and silver strands. Skin Tone keeps the texture and changes pigmentation.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.disabled(portrait.comparing || portrait.loading)
    }

    private func control(_ index: Int) -> some View {
        let key = portrait.keys[index]
        let protected = portrait.locked.contains(index)
        let value = Binding<Double>(get: { portrait.view.weights[index] }, set: { portrait.set(index, $0) })
        return VStack(spacing: 4) {
            HStack {
                Text(key.name).foregroundStyle(portrait.showPins && portrait.activePin == key.name ? gold : Color.primary)
                Spacer()
                if portrait.numberIndex == index {
                    Button { portrait.numberIndex = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel("Cancel value")
                        .accessibilityIdentifier("studio.profile.cancelNumber")
                } else {
                    Button {
                        portrait.enterNumber(index)
                    } label: {
                        HStack(spacing: 3) {
                            let amount = value.wrappedValue * (key.id == nil ? 1 : 100)
                            Text(amount.formatted(.number.precision(.fractionLength(0...3))) + (key.id == nil ? " mm" : "%"))
                                .monospacedDigit()
                            Image(systemName: "pencil").font(.caption)
                        }
                    }.buttonStyle(.plain).foregroundStyle(protected ? Color.secondary : gold)
                        .disabled(protected || portrait.comparing || portrait.loading || portrait.stale)
                        .accessibilityIdentifier("studio.profile.number.\(index)")
                        .accessibilityLabel("Enter " + key.name)
                        .help("Enter an exact value for " + key.name)
                }
                Button {
                    if protected { portrait.locked.remove(index) } else { portrait.locked.insert(index) }
                } label: { Image(systemName: protected ? "lock.fill" : "lock.open").frame(width: 18) }
                    .buttonStyle(.plain).foregroundStyle(protected ? gold : Color.secondary)
                    .disabled(portrait.loading || portrait.stale || portrait.comparing)
                    .accessibilityLabel((protected ? "Unlock " : "Lock ") + key.name)
                    .accessibilityIdentifier("studio.profile.lock.\(index)")
                Button { portrait.set(index, key.weight) } label: { Image(systemName: "arrow.counterclockwise") }
                    .disabled(protected || portrait.comparing || portrait.loading || portrait.stale || value.wrappedValue == key.weight)
                    .accessibilityLabel("Restore " + key.name)
            }
            if portrait.numberIndex == index {
                HStack(spacing: 5) {
                    TextField(key.name, text: $portrait.numberText)
                        .focused($editingNumber, equals: index).onAppear { editingNumber = index }
                        .onSubmit { portrait.acceptNumber(index) }
                        .onExitCommand { portrait.numberIndex = nil }
                        .accessibilityIdentifier("studio.profile.numberField")
                    Text(key.id == nil ? "184–210 mm" : (key.range.lowerBound < 0 ? "−100–100%" : "0–100%")).font(.caption)
                        .foregroundStyle(portrait.parsedNumber == nil ? Color.orange : .secondary)
                    Button("Set") { portrait.acceptNumber(index) }
                        .disabled(portrait.parsedNumber == nil)
                        .accessibilityIdentifier("studio.profile.setNumber")
                }
            } else {
                Slider(value: value, in: key.range, step: key.id == nil ? 0.1 : 0.01)
                    .disabled(protected || portrait.comparing || portrait.loading || portrait.stale)
                    .accessibilityLabel(key.name).accessibilityIdentifier("studio.profile.\(index)")
            }
        }
    }
}
