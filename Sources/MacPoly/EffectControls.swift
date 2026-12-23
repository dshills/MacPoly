import PolyCore
import PolyEvaluation
import SwiftUI

/// A look or a kind to choose: a card with a sentence before the first choice, a small tile after it. The same as in Physics.
struct EffectTile: View {
    @Environment(\.studioColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let line: String
    let symbol: String
    let compact: Bool
    let isChosen: Bool
    let identifier: String
    let action: () -> Void
    @State private var hovering = false

    private var isFilled: Bool { isChosen && isEnabled }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous)
        Button(action: action) {
            Group {
                if compact {
                    VStack(spacing: 4) {
                        Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).frame(height: 17)
                        Text(title).font(.system(size: 11, weight: isChosen ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .foregroundStyle(isFilled ? colors.onAccent : Color.primary.opacity(0.85))
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(colors.accent)
                            .frame(width: 32, height: 32)
                            .background(colors.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Text(title).font(.system(size: 13, weight: .semibold))
                        Text(line).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.leading).lineLimit(2, reservesSpace: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(isFilled ? colors.accent : Color.primary.opacity(isChosen ? 0.22 : hovering ? 0.11 : 0.055), in: shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(isChosen ? 0 : hovering ? 0.22 : 0.07), lineWidth: 1) }
            .opacity(isEnabled ? 1 : isChosen ? 0.75 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(line)
        .accessibilityLabel(title)
        .accessibilityHint(line)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// A name above a row of choices.
struct EffectChoices<Value: Hashable>: View {
    let title: String
    let values: [Value]
    let isChosen: (Value) -> Bool
    let name: (Value) -> String
    let line: (Value) -> String
    let identifier: (Value) -> String
    let choose: (Value) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12))
            HStack(spacing: 6) {
                ForEach(values, id: \.self) { value in
                    PhysicsChip(title: name(value), isChosen: isChosen(value)) { choose(value) }
                        .help(line(value))
                        .accessibilityHint(line(value))
                        .accessibilityIdentifier(identifier(value))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// Something that is under way, went wrong or needs a word. The same card as the physics run.
struct EffectCard<Actions: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    var isAlert = false
    let identifier: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12.5, weight: .semibold))
                    StudioHint(detail)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifier)
            if Actions.self != EmptyView.self { HStack(spacing: 8) { actions } }
        }
        .controlSize(.small)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isAlert ? tint.opacity(0.13) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// How the scene's particles are doing and what to do about it.
struct ParticleRunCard: View {
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    private var state: ParticleRunState { editor.effects.state(in: editor.snapshot) }

    private var tint: Color {
        switch state {
        case .waiting, .solving: colors.accent
        case .stopped: .orange
        case .ready: .green
        case .failed: .red
        }
    }

    private var isAlert: Bool { switch state { case .stopped, .failed: true; default: false } }

    var body: some View {
        EffectCard(symbol: state.symbol, tint: tint, title: state.title, detail: state.detail, isAlert: isAlert, identifier: "macpoly.particles.status") {
            switch state {
            case .solving(let done):
                ProgressView(value: done).frame(minWidth: 80).accessibilityLabel("Solving particles").accessibilityIdentifier("macpoly.particles.progress")
                Text(ParticleRunState.percent(done)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                Button("Cancel") { editor.effects.stopParticles() }
                    .help("Stops solving. What is ready stays, and so do the settings.")
                    .accessibilityIdentifier("macpoly.particles.cancel")
            case .stopped:
                Button { editor.effects.resumeParticles() } label: { Label("Go On", systemImage: "arrow.clockwise") }
                    .buttonStyle(.studioPrimary).help("Solves the rest").accessibilityIdentifier("macpoly.particles.resume")
            case .failed(let failure):
                if let id = failure.objectID, let object = editor.snapshot.objects[id], editor.selection.selectedObjectIDs != [id] {
                    Button { editor.selectForPhysics(id) } label: { Text("Select \(object.name)").lineLimit(1).truncationMode(.middle) }
                        .help("Shows the object whose particles could not be solved").accessibilityIdentifier("macpoly.particles.selectProblem")
                }
                Button("Try Again") { editor.effects.resumeParticles() }.accessibilityIdentifier("macpoly.particles.retry")
            case .waiting, .ready:
                Button { editor.playEffects() } label: { Label("Play", systemImage: "play.fill") }
                    .buttonStyle(.studioPrimary).help("Plays from the first frame").accessibilityIdentifier("macpoly.particles.play")
            }
        }
    }
}

/// Color over a particle's life, with the editor of the color ramp node. A drag or a visit to the color panel is one undo step.
struct LifeColorEditor: View {
    let stops: [ParticleEmitter.ColorStop]
    let set: @MainActor ([ParticleEmitter.ColorStop]) -> Void
    @State private var draft: ShaderColorRamp?
    @State private var later: Task<Void, Never>?

    var body: some View {
        MaterialRampEditor(ramp: draft ?? LifeCurve.ramp(stops), blend: .linear) { ramp, phase in
            later?.cancel()
            later = nil
            draft = ramp
            switch phase {
            case .moving: break
            case .done: apply(ramp)
            case .streaming:
                // The color panel never says that it is done.
                later = Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    if !Task.isCancelled { apply(ramp) }
                }
            }
        }
        .onChange(of: stops) { if later == nil { draft = nil } }
        .onDisappear { if later != nil, let draft { later?.cancel(); apply(draft) } }
    }

    private func apply(_ ramp: ShaderColorRamp) {
        later = nil
        draft = nil
        let next = LifeCurve.stops(ramp)
        if next != stops { set(next) }
    }
}

/// Size over a particle's life. Click the line to add a point, drag points to shape it.
struct LifeSizeEditor: View {
    let points: [SIMD2<Double>]
    let set: @MainActor ([SIMD2<Double>]) -> Void
    @Environment(\.studioColors) private var colors
    @State private var held: (points: [SIMD2<Double>], index: Int)?
    @State private var chosen: Int?

    private var shown: [SIMD2<Double>] { held?.points ?? points }
    /// The curve may go higher than it was set here.
    private var top: Double { max(1.5, (points.map(\.y).max() ?? 1) * 1.1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { box in
                let size = box.size
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.055))
                    Path { path in
                        path.move(to: place([0, 1], size))
                        path.addLine(to: place([1, 1], size))
                    }
                    .stroke(Color.primary.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    area(size).fill(colors.accent.opacity(0.16))
                    line(size).stroke(colors.accent, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                    ForEach(shown.indices, id: \.self) { i in handle(i, size) }
                }
                .contentShape(Rectangle())
                .onTapGesture { at in add(at: Double(at.x / max(1, size.width))) }
                .coordinateSpace(name: "lifeSize")
            }
            .frame(height: 64)
            HStack(spacing: 6) {
                Text("Birth")
                Spacer()
                Button("Add Point", systemImage: "plus") { add(at: LifeCurve.widestGap(points)) }.disabled(points.count >= LifeCurve.limit)
                Button("Remove Point", systemImage: "minus") { remove() }.disabled(chosen.map { !points.indices.contains($0) } ?? true)
                Spacer()
                Text("End")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Size over life")
        .accessibilityIdentifier("macpoly.particles.sizeCurve")
    }

    private func place(_ p: SIMD2<Double>, _ size: CGSize) -> CGPoint { CGPoint(x: p.x * size.width, y: (1 - p.y / top) * size.height) }

    private func line(_ size: CGSize) -> Path {
        Path { path in
            path.move(to: place([0, LifeCurve.value(shown, at: 0)], size))
            for point in shown { path.addLine(to: place(point, size)) }
            path.addLine(to: place([1, LifeCurve.value(shown, at: 1)], size))
        }
    }

    private func area(_ size: CGSize) -> Path {
        var path = line(size)
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.addLine(to: CGPoint(x: 0, y: size.height))
        path.closeSubpath()
        return path
    }

    private func handle(_ i: Int, _ size: CGSize) -> some View {
        Circle().fill(i == chosen ? colors.accent : Color(nsColor: .windowBackgroundColor))
            .overlay(Circle().strokeBorder(colors.accent, lineWidth: 2))
            .frame(width: 10, height: 10)
            .padding(5)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("lifeSize"))
                .onChanged { drag in
                    chosen = i
                    guard held != nil || hypot(drag.translation.width, drag.translation.height) >= 1 else { return }
                    let to = SIMD2(Double(drag.location.x / max(1, size.width)), (1 - Double(drag.location.y / max(1, size.height))) * top)
                    held = (LifeCurve.moving(points, i, to: to, top: top), i)
                }
                .onEnded { _ in
                    let next = held?.points
                    held = nil
                    if let next, next != points { set(next) }
                })
            .position(place(shown[i], size))
            .accessibilityElement()
            .accessibilityLabel("Point \(i + 1) of \(shown.count)")
            .accessibilityValue("\(Int((shown[i].y * 100).rounded())) percent size at \(Int((shown[i].x * 100).rounded())) percent of life")
            .accessibilityAddTraits(i == chosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { chosen = i }
            .accessibilityAdjustableAction { way in
                set(LifeCurve.moving(points, i, to: points[i] + [0, way == .increment ? 0.05 : -0.05], top: 100))
            }
    }

    private func add(at x: Double) {
        guard let next = LifeCurve.adding(points, at: x) else { return }
        chosen = next.index
        set(next.points)
    }

    private func remove() {
        guard let i = chosen, points.indices.contains(i) else { return }
        chosen = nil
        var next = points
        next.remove(at: i)
        set(next)
    }
}
