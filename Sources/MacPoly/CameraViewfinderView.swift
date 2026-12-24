import PolyCore
import PolyEvaluation
import SwiftUI
import simd

extension CameraGuide {
    var title: String {
        switch self {
        case .thirds: "Thirds"
        case .center: "Center"
        case .diagonals: "Diagonals"
        case .actionSafe: "Safe Action"
        case .titleSafe: "Safe Titles"
        }
    }

    var symbol: String {
        switch self {
        case .thirds: "grid"
        case .center: "plus"
        case .diagonals: "xmark"
        case .actionSafe: "rectangle"
        case .titleSafe: "rectangle.inset.filled"
        }
    }

    var help: String {
        switch self {
        case .thirds: "Put what matters where the lines cross"
        case .center: "Marks the middle of the picture"
        case .diagonals: "Lines from corner to corner"
        case .actionSafe: "Screens may cut off what is outside"
        case .titleSafe: "Keep words inside"
        }
    }
}

/// The edge of the picture, a darker surround, guides and the point in focus.
struct CameraViewfinderOverlay: View {
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let id = editor.cameraView.active(in: editor), case .camera(let data)? = editor.snapshot.objects[id]?.kind {
            let view = data.viewfinder
            GeometryReader { area in
                let frame = Self.frame(in: area.size, pictureAspect: editor.snapshot.renderSettings.aspectRatio)
                ZStack {
                    if data.showSafeFrame {
                        Path { path in
                            path.addRect(CGRect(origin: .zero, size: area.size))
                            path.addRect(frame)
                        }
                        .fill(.black.opacity(view.surround), style: FillStyle(eoFill: true))
                        Path(frame).stroke(.black.opacity(0.45), lineWidth: 3)
                        Path(frame).stroke(.white.opacity(0.55), lineWidth: 1)
                        corners(frame).stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    }
                    guides(view.guides, in: frame).stroke(.black.opacity(0.35), lineWidth: 2.5)
                    guides(view.guides, in: frame).stroke(.white.opacity(0.6), lineWidth: 1)
                    if let mark = editor.cameraView.focusMark, let place = place(mark.point, in: area.size) {
                        FocusMark(color: colors.accent, still: reduceMotion).id(mark.id).position(place)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Camera view")
            .accessibilityIdentifier("macpoly.viewport.viewfinder")
        }
    }

    static func frame(in size: CGSize, pictureAspect: Double) -> CGRect {
        guard size.width > 1, size.height > 1 else { return .zero }
        let part = CameraOptics.viewfinderFrame(pictureAspect: pictureAspect, viewAspect: size.width / size.height)
        let width = size.width * part.x, height = size.height * part.y
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    private func place(_ point: SIMD3<Double>, in size: CGSize) -> CGPoint? {
        guard let camera = editor.currentPacket?.activeCamera else { return nil }
        let clip = camera.viewProjMatrix * SIMD4(point, 1)
        guard clip.w > 0 else { return nil }
        return CGPoint(x: (clip.x / clip.w + 1) / 2 * size.width, y: (1 - clip.y / clip.w) / 2 * size.height)
    }

    private func corners(_ frame: CGRect) -> Path {
        let arm = min(22, frame.width / 8)
        return Path { path in
            for (x, y, dx, dy) in [(frame.minX, frame.minY, 1.0, 1.0), (frame.maxX, frame.minY, -1, 1),
                                   (frame.minX, frame.maxY, 1, -1), (frame.maxX, frame.maxY, -1, -1)] {
                path.move(to: CGPoint(x: x + dx * arm, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + dy * arm))
            }
        }
    }

    private func guides(_ guides: Set<CameraGuide>, in frame: CGRect) -> Path {
        Path { path in
            func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
                path.move(to: CGPoint(x: frame.minX + frame.width * x0, y: frame.minY + frame.height * y0))
                path.addLine(to: CGPoint(x: frame.minX + frame.width * x1, y: frame.minY + frame.height * y1))
            }
            if guides.contains(.thirds) {
                for part in [1.0 / 3, 2.0 / 3] { line(part, 0, part, 1); line(0, part, 1, part) }
            }
            if guides.contains(.diagonals) { line(0, 0, 1, 1); line(1, 0, 0, 1) }
            if guides.contains(.center) {
                let arm = 0.03, tall = arm * frame.width / max(frame.height, 1)
                line(0.5 - arm, 0.5, 0.5 + arm, 0.5); line(0.5, 0.5 - tall, 0.5, 0.5 + tall)
            }
            for guide in guides {
                guard let part = guide.safeFraction else { continue }
                path.addRoundedRect(in: frame.insetBy(dx: frame.width * (1 - part) / 2, dy: frame.height * (1 - part) / 2),
                                    cornerSize: CGSize(width: 4, height: 4))
            }
        }
    }
}

/// Four brackets that close on the point in focus and fade.
private struct FocusMark: View {
    let color: Color
    let still: Bool
    @State private var settled = false
    @State private var gone = false

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [18, 26], dashPhase: 9))
            .frame(width: 44, height: 44)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .scaleEffect(settled || still ? 1 : 1.7)
            .opacity(gone ? 0 : 1)
            .task {
                withAnimation(still ? nil : .spring(duration: 0.3)) { settled = true }
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.easeOut(duration: 0.4)) { gone = true }
            }
    }
}

/// The few things that matter while looking through a camera, right above the picture.
struct CameraViewfinderBar: View {
    let editor: DocumentEditorState
    let id: ObjectID
    let camera: CameraData
    @Environment(\.studioColors) private var colors

    /// Small windows drop the numbers first, then the words.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(words: true, numbers: true)
            bar(words: true, numbers: false)
            bar(words: false, numbers: true)
            bar(words: false, numbers: false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Camera view")
    }

    private func bar(words: Bool, numbers: Bool) -> some View {
        let focusing = editor.cameraView.focusing == id
        return HStack(spacing: 2) {
            button(focusing ? "Click What Should Be Sharp" : "Set Focus", "scope", on: focusing, words: words || focusing,
                   help: "Click something in the picture. It stays sharp and the rest blurs.", id: "macpoly.viewfinder.setFocus") {
                if focusing { editor.cameraView.stopChoosing(in: editor) } else { editor.cameraView.chooseFocus(for: id, in: editor) }
            }
            if !focusing {
                Menu {
                    ForEach(CameraGuide.allCases, id: \.self) { guide in
                        Toggle(isOn: Binding(get: { camera.viewfinder.guides.contains(guide) }, set: { _ in toggle(guide) })) {
                            Label(guide.title, systemImage: guide.symbol)
                        }
                    }
                    Divider()
                    Button("Add Background…") { editor.cameraView.chooseBackdrop(for: id, in: editor) }
                } label: { label("Guides", "grid", on: !camera.viewfinder.guides.isEmpty, words: words) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("Lines that help to compose the picture")
                    .accessibilityIdentifier("macpoly.viewfinder.guides")
                button("Move with View", camera.lockedToView ? "lock.fill" : "move.3d", on: camera.lockedToView, words: words,
                       help: "Orbit, pan and zoom move the camera", id: "macpoly.viewfinder.moveWithView") {
                    editor.runCameraCommand("moveWithView")
                }
                if numbers {
                    Text(readout).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        .padding(.leading, 6).padding(.trailing, 8)
                        .accessibilityIdentifier("macpoly.viewfinder.readout")
                }
                let name = editor.snapshot.objects[id]?.name ?? "the camera"
                Button { editor.toggleActiveSceneCameraView() } label: {
                    Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("You are looking through “\(name)”. Click to look around freely.")
                .accessibilityLabel("Stop looking through \(name)").accessibilityIdentifier("macpoly.viewfinder.leave")
            }
        }
        .padding(3)
        .studioGlassPanel(cornerRadius: 10, elevated: false)
    }

    var readout: String {
        var parts: [String] = []
        if let length = editor.currentPacket?.activeCamera.focalLengthMM { parts.append("\(Int(length.rounded())) mm") }
        if let focus = camera.optics.focus, focus.isEnabled {
            let live = editor.currentPacket?.activeCamera.optics.focus
            parts.append(CameraFocusControls.stop(live?.fStop ?? focus.fStop))
            parts.append(editor.snapshot.displayUnit.spoken(live?.distance ?? focus.distance))
        }
        return parts.joined(separator: "   ")
    }

    private func toggle(_ guide: CameraGuide) {
        var next = camera
        if next.viewfinder.guides.remove(guide) == nil { next.viewfinder.guides.insert(guide) }
        _ = editor.commit(.updateCamera(objectID: id, camera: next))
    }

    private func button(_ title: String, _ symbol: String, on: Bool, words: Bool, help: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(title, symbol, on: on, words: words) }
            .buttonStyle(.plain).help(help)
            .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier(id)
    }

    private func label(_ title: String, _ symbol: String, on: Bool, words: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .medium))
            if words { Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1).fixedSize() }
        }
        .foregroundStyle(on ? colors.onAccent : Color.primary.opacity(0.85))
        .padding(.horizontal, 8).frame(height: 24)
        .background(on ? colors.accent : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}
