import PolyCore
import PolyEvaluation
import SwiftUI

/// Poses for the hands of a character: ready ones, three sliders, and a grip that closes around an object.
struct HandSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @State private var side = HandRequest.Side.both
    @State private var pose = HandPose.Ready.relaxed
    @State private var toward: HandPose.Ready?
    @State private var amount = 0.5
    @State private var curl = 0.0
    @State private var spread = 0.0
    @State private var thumb = 0.0
    @State private var grip: ObjectID?
    @State private var movesWrist = true
    @State private var grasp = HandGrasp.auto
    @State private var isBusy = false
    @State private var note: String?

    private var rig: SkeletonResource? {
        guard object.hair == nil, object.garment == nil, let id = object.kind.meshData?.skinBinding?.skeletonID, let rig = editor.snapshot.skeletons[id], (try? HandPosing.hands(of: rig)) != nil else { return nil }
        return rig
    }

    var body: some View {
        if let rig {
            StudioSection("Hands", systemImage: "hand.raised", identifier: "macpoly.inspector.hands") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Side", selection: $side) { ForEach(HandRequest.Side.allCases, id: \.self) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Which hand").accessibilityIdentifier("macpoly.hands.side")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 8) {
                        ForEach(HandPose.Ready.allCases, id: \.self) { ready in
                            StudioSymbolTile(title: ready.title, symbol: ready.symbol, height: 34, chosen: pose == ready, help: ready.hint) {
                                pose = ready
                                (curl, spread, thumb) = (0, 0, 0)
                                grip = nil
                                apply(rig.id, lays: true)
                            }
                            .accessibilityIdentifier("macpoly.hands.pose.\(ready.rawValue)")
                        }
                    }
                    slider("Curl", curl, "Opens or closes the fingers", rig.id) { curl = $0 }
                    slider("Spread", spread, "Presses the fingers together or fans them out", rig.id) { spread = $0 }
                    slider("Thumb", thumb, "Out to the side, or in over the palm", rig.id) { thumb = $0 }
                    HStack {
                        Picker("Blend Toward", selection: Binding(get: { toward }, set: { toward = $0; apply(rig.id) })) {
                            Text("Nothing").tag(HandPose.Ready?.none)
                            ForEach(HandPose.Ready.allCases.filter { $0 != pose }, id: \.self) { Text($0.title).tag(Optional($0)) }
                        }
                        .accessibilityIdentifier("macpoly.hands.toward")
                    }
                    if toward != nil {
                        StudioSlider(title: "Amount", value: amount, range: 0...1, dragging: { editor.sharing.drag($0, in: editor) }, format: { "\(Int(($0 * 100).rounded()))%" }) { amount = $0; apply(rig.id) }
                    }
                    Divider()
                    HStack {
                        Picker("Close Around", selection: $grip) {
                            Text("Choose…").tag(ObjectID?.none)
                            ForEach(things(rig.id), id: \.id) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .accessibilityIdentifier("macpoly.hands.grip")
                        Button("Close") { apply(rig.id) }.disabled(grip == nil)
                            .help("Each finger closes until it touches, and stays on it in every clip").accessibilityIdentifier("macpoly.hands.close")
                    }
                    Picker("Hold With", selection: $grasp) { ForEach(HandGrasp.allCases, id: \.self) { Text($0.title).tag($0) } }.disabled(grip == nil)
                        .help("By itself, a hand takes thin things such as cards and flowers between its fingertips, and closes around all others").accessibilityIdentifier("macpoly.hands.grasp")
                    Toggle("Bring the Palm to It", isOn: $movesWrist).disabled(grip == nil && pose != .hip)
                        .help("What the hand carries settles into the palm. To anything else the hand moves with its arm, such as the second hand on a hammer, or a hand on the hip.").accessibilityIdentifier("macpoly.hands.wrist")
                    if let note { StudioHint(note) } else { StudioHint("Attach the object to one hand, or bring a hand near it, then close. With both hands, the second one goes to it as well.") }
                }
                .disabled(object.locked || isBusy)
                .overlay { if isBusy { ProgressView().controlSize(.small) } }
            }
        }
    }

    /// What a hand can hold, with what it carries already first.
    private func things(_ rig: SkeletonID) -> [SceneObject] {
        let all = editor.snapshot.objects.values.filter { $0.kind.meshData != nil && $0.kind.meshData?.skinBinding?.skeletonID != rig && $0.hair == nil }
        return all.sorted { ($0.isAttachedToBone ? 0 : 1, $0.name) < ($1.isAttachedToBone ? 0 : 1, $1.name) }
    }

    private func slider(_ title: String, _ value: Double, _ help: String, _ rig: SkeletonID, _ set: @escaping (Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: -1...1, dragging: { editor.sharing.drag($0, in: editor) }, format: { "\(Int(($0 * 100).rounded()))%" }) { value in
            set(value)
            if grip == nil { apply(rig) }
        }
        .help(help).accessibilityIdentifier("macpoly.hands.\(title.lowercased())")
    }

    /// `lays` brings a hand to the hip with its arm. After that, the sliders only change the fingers.
    private func apply(_ rig: SkeletonID, lays: Bool = false) {
        note = nil
        let lays = lays && pose == .hip && toward == nil && movesWrist
        let request = HandRequest(skeletonID: rig, side: side, pose: grip == nil ? pose : .hold, toward: toward, amount: amount, curl: curl, spread: spread, thumb: thumb, gripID: grip, movesWrist: grip == nil ? lays : movesWrist, clipID: lays ? editor.activeClip?.id : nil, grasp: grasp), scene = editor.committedSnapshot
        guard grip != nil || lays else {
            do { _ = editor.commit(try HandPosing.command(for: request, in: editor.snapshot).command) } catch { note = error.localizedDescription }
            return
        }
        // Feeling around an object takes a moment, and the window stays free meanwhile.
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let made = try await Task.detached(priority: .userInitiated) { try HandPosing.command(for: request, in: scene) }.value
                guard editor.committedSnapshot.revision == scene.revision else { note = "The scene changed meanwhile. Try again."; return }
                _ = editor.commit(made.command)
                let count = made.touching.values.reduce(0, +)
                note = made.notes.first ?? "\(count) \(count == 1 ? "finger touches" : "fingers touch") \(lays ? "the body" : "it")."
            } catch { note = error.localizedDescription }
        }
    }
}

private extension HandPose.Ready {
    var symbol: String {
        switch self {
        case .rest: "hand.raised"
        case .relaxed: "hand.wave"
        case .open: "hand.raised.fingers.spread"
        case .fist: "hand.raised.fill"
        case .point: "hand.point.up.left"
        case .hip: "figure.arms.open"
        case .hold: "hammer"
        case .pinch: "hand.pinch"
        }
    }
    var hint: String {
        switch self {
        case .rest: "The flat hand, as it was built"
        case .relaxed: "Hangs at ease"
        case .open: "Fingers fanned out"
        case .fist: "Closed, with the thumb outside"
        case .point: "The index finger points"
        case .hip: "Rests on the hip"
        case .hold: "Around a handle"
        case .pinch: "Thumb and index finger meet, the others stay loose"
        }
    }
}
