import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation

/// Watch Escape only during this slider's mouse tracking. Ignore any
/// subsequent tracking samples until release, even outside the control.
private struct DynamicsSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let editing: (Bool) -> Void
    let cancel: () -> Void
    @State private var monitor: Any?
    @State private var initial: Double?
    @State private var cancelled = false

    private func finish() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if initial != nil && !cancelled { editing(false) }
        initial = nil
        cancelled = false
    }

    var body: some View {
        Slider(value: Binding(get: { value }, set: { if !cancelled { value = $0 } }), in: range, onEditingChanged: { active in
            guard active else { finish(); return }
            guard initial == nil else { return }
            initial = value
            editing(true)
            let window = NSApp.keyWindow
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.window === window, event.keyCode == 53, let original = initial else { return event }
                if !cancelled {
                    cancelled = true
                    value = original
                    cancel()
                }
                return nil
            }
        }).onDisappear { finish() }
    }
}

/// SwiftUI may publish several valid prefixes while the user types.
/// Keep them local until Return or focus loss. Escape drops the draft.
private struct DynamicsNumber: View {
    let title: String
    @Binding var value: Double
    @State private var draft: String?
    @FocusState private var focused: Bool

    private let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))

    private func commit() {
        guard let text = draft else { return }
        draft = nil
        if let number = try? format.parseStrategy.parse(text) { value = number }
    }

    var body: some View {
        TextField(title, text: Binding(get: { draft ?? format.format(value) }, set: { draft = $0 }))
            .textFieldStyle(.roundedBorder).frame(width: 70).multilineTextAlignment(.trailing)
            .focused($focused)
            .onSubmit { commit() }
            .onChange(of: focused) { _, active in if !active { commit() } }
            .onChange(of: value) { _, _ in draft = nil }
            .onExitCommand { draft = nil; focused = false }
    }
}

/// The same units and limits for a custom joint and a Studio profile.
struct BoneResponseEditor: View {
    @Binding var value: DynamicBone
    var editing: (Bool) -> Void = { _ in }
    var cancel: () -> Void = {}

    var defaults = DynamicBone()

    private func number(_ title: String, _ path: WritableKeyPath<DynamicBone, Double>,
                        _ range: ClosedRange<Double>, scale: Double = 1) -> some View {
        let field = Binding<Double>(get: { value[keyPath: path] * scale }, set: {
            if $0.isFinite { value[keyPath: path] = max(range.lowerBound, min(range.upperBound, $0)) / scale }
        })
        return VStack(spacing: 1) {
            HStack {
                Text(title)
                Spacer()
                DynamicsNumber(title: title, value: field)
            }
            DynamicsSlider(value: field, range: range, editing: editing, cancel: cancel)
                .accessibilityLabel(title).accessibilityIdentifier("studio.dynamics.\(title)")
        }.controlSize(.small)
    }

    var body: some View {
        number("Response (Hz)", \.frequency, 0.5...16)
        number("Damping ratio", \.damping, 0.1...3)
        number("Inertia", \.inertia, 0...2)
        number("Gravity response", \.gravityResponse, 0...2)
        number("Support", \.support, 0...1)
        DisclosureGroup("Travel and tilt") {
            number("X travel (mm)", \.travel.x, 0...500, scale: 1000)
            number("Y travel (mm)", \.travel.y, 0...500, scale: 1000)
            number("Z travel (mm)", \.travel.z, 0...500, scale: 1000)
            number("Tilt (°)", \.tiltDegrees, 0...60)
        }
        Button("Reset response") { value = defaults }
    }
}

enum DynamicsRegion: String {
    case chest, glutes, thighs, abdomen, waist, upperArms

    var upper: Bool { self == .abdomen || self == .waist || self == .upperArms }

    func present(in recipe: StudioCharacter) -> Bool {
        if self == .chest { return recipe.breastDynamics != nil }
        return upper ? recipe.upperBodyDynamics != nil : recipe.lowerBodyDynamics != nil
    }

    func mask(in recipe: StudioCharacter) -> [AnatomyMask.Stamp] {
        switch self {
        case .chest: recipe.breastDynamics?.mask ?? []
        case .abdomen: recipe.upperBodyDynamics?.abdomen.mask ?? []
        case .waist: recipe.upperBodyDynamics?.waist.mask ?? []
        case .upperArms: recipe.upperBodyDynamics?.upperArms.mask ?? []
        case .glutes: recipe.lowerBodyDynamics?.glutes.mask ?? []
        case .thighs: recipe.lowerBodyDynamics?.thighs.mask ?? []
        }
    }
}

extension CharacterStudioSession {
    func addNaturalDynamics() throws {
        guard !busy, !previewingKey, recipe.hasMissingDynamics else { return }
        edit(try recipe.applyingDynamicsPreset(.naturalV1))
    }

    /// The gesture stays local to the map until release. A single validated
    /// edit then owns the undo step, including any affected clip fit.
    func applyAnatomyMask(_ stamps: [AnatomyMask.Stamp]?, to origin: StudioCharacter,
                          region: DynamicsRegion = .chest) throws {
        guard !busy, !previewingKey, recipe == origin,
              region.present(in: origin) else {
            throw PolyCoreError.invalidOperation("The draft changed. Try painting again.")
        }
        let changes = ["mask": stamps]
        if region == .chest {
            edit(try origin.applyingBreastDynamicsPatch(JSONEncoder().encode(changes)))
        } else if region.upper {
            edit(try origin.applyingUpperBodyDynamicsPatch(JSONEncoder().encode([region.rawValue: changes])))
        } else {
            edit(try origin.applyingLowerBodyDynamicsPatch(JSONEncoder().encode([region.rawValue: changes])))
        }
    }
}

/// Front-facing region map. The character's left is screen right.
/// Always show the retained fraction, independent of the natural falloff.
private struct AnatomyMaskEditor: View {
    @Bindable var session: CharacterStudioSession
    var region = DynamicsRegion.chest
    typealias Stamp = AnatomyMask.Stamp
    @State private var mirror = true
    @State private var left = true
    @State private var x = 0.0
    @State private var y = 0.0
    @State private var radius = 0.65
    @State private var influence = 0.0
    @State private var pending = [Stamp]()
    @State private var origin: StudioCharacter?
    @State private var monitor: Any?
    @State private var cancelled = false
    @State private var message = ""

    private var identifier: String { region == .chest ? "studio.dynamics" : "studio.\(region.upper ? "upper" : "lower").\(region.rawValue)" }

    private var saved: [Stamp] { region.mask(in: session.recipe) }
    private var field: AnatomyMask.Field? { try? AnatomyMask.Field(saved + pending) }
    private var stamp: Stamp {
        Stamp(side: mirror ? .both : (left ? .left : .right), x: x, y: y, radius: radius, value: influence)
    }

    private func apply(_ items: [Stamp]?, to original: StudioCharacter) {
        do {
            try session.applyAnatomyMask(items, to: original, region: region)
            message = ""
        } catch { message = error.localizedDescription }
    }

    private func finish(commit: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if commit, !cancelled, let origin, !pending.isEmpty {
            apply(region.mask(in: origin) + pending, to: origin)
        }
        origin = nil
        pending = []
        monitor = nil
        cancelled = false
    }

    private func dab(_ location: CGPoint, size: CGSize) {
        if origin == nil {
            origin = session.recipe
            left = location.x >= size.width / 2
            let window = NSApp.keyWindow
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.window === window, event.keyCode == 53 else { return event }
                cancelled = true
                pending = []
                return nil
            }
            message = ""
        }
        guard !cancelled else { return }
        let r = min(size.width / 4, size.height / 2) - 3
        guard r > 0 else { return }
        let u = (location.x - size.width * (left ? 0.75 : 0.25)) / r * (left ? 1.0 : -1.0)
        let v = (size.height / 2 - location.y) / r
        guard u*u + v*v <= 1 else { return }
        let start = pending.last
        let dx = u - (start?.x ?? u), dy = v - (start?.y ?? v)
        let distance = hypot(dx, dy)
        if start != nil && distance < radius * 0.2 { return }
        let steps = max(1, Int(ceil(distance / (radius * 0.45))))
        guard saved.count + pending.count + steps <= AnatomyMask.capacity else {
            cancelled = true
            pending = []
            message = "The stroke exceeds 256 marks. Undo a stroke or clear the mask."
            return
        }
        for i in 1...steps {
            x = min(1, max(-1, u - dx * Double(steps - i) / Double(steps)))
            y = min(1, max(-1, v - dy * Double(steps - i) / Double(steps)))
            pending.append(stamp)
        }
    }

    private var map: some View {
        let sample = field
        return GeometryReader { proxy in
            Canvas { context, size in
                let r = min(size.width / 4, size.height / 2) - 3
                guard r > 0, let sample else { return }
                for side in [false, true] {
                    let center = CGPoint(x: size.width * (side ? 0.75 : 0.25), y: size.height / 2)
                    let circle = Path(ellipseIn: CGRect(x: center.x-r, y: center.y-r, width: r*2, height: r*2))
                    let n = 36
                    let step = r*2 / Double(n)
                    var paint = context
                    paint.clip(to: circle)
                    for row in 0..<n {
                        for col in 0..<n {
                            let u = (Double(col) + 0.5) / Double(n) * 2 - 1
                            let v = 1 - (Double(row) + 0.5) / Double(n) * 2
                            let amount = sample.influence(left: side, x: side ? u : -u, y: v)
                            let rect = CGRect(x: center.x-r + Double(col)*step, y: center.y-r + Double(row)*step,
                                              width: step + 0.5, height: step + 0.5)
                            let color = Color(red: 0.13, green: 0.19 + 0.6*amount, blue: 0.30 + 0.43*amount)
                            paint.fill(Path(rect), with: .color(color))
                        }
                    }
                    context.stroke(circle, with: .color(.secondary), lineWidth: 1)
                    if side == left || mirror {
                        let point = CGPoint(x: center.x + (side ? x : -x)*r, y: center.y - y*r)
                        let d = radius*r
                        let outline = Path(ellipseIn: CGRect(x: point.x-d, y: point.y-d, width: d*2, height: d*2))
                        paint.stroke(outline, with: .color(.black.opacity(0.6)), lineWidth: 2)
                        paint.stroke(outline, with: .color(.white), lineWidth: 1)
                        paint.fill(Path(ellipseIn: CGRect(x: point.x-2, y: point.y-2, width: 4, height: 4)), with: .color(.white))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { dab($0.location, size: proxy.size) }
                .onEnded { _ in finish(commit: true) })
            .accessibilityLabel("Paired \(region.rawValue) influence map")
            .accessibilityIdentifier("\(identifier).mask.map")
        }
        .aspectRatio(2, contentMode: .fit)
        .onDisappear { finish(commit: false) }
    }

    private func control(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        let limited = Binding(get: { value.wrappedValue }, set: { number in
            if number.isFinite { value.wrappedValue = min(range.upperBound, max(range.lowerBound, number)) }
        })
        return HStack {
            Text(title)
            Slider(value: limited, in: range).accessibilityLabel(title)
            DynamicsNumber(title: title, value: limited)
        }
    }

    private func readout(_ side: Bool) -> some View {
        let value = field?.influence(left: side, x: x, y: y) ?? 0
        return Text("\(side ? "Left" : "Right") · \(Int((100 * value).rounded()))%")
            .monospacedDigit().frame(maxWidth: .infinity)
    }

    var body: some View {
        DisclosureGroup("Paint motion mask") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Drag inside either region. Release to update the dressed preview. Escape cancels the stroke.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack { readout(false); readout(true) }
                map
                HStack {
                    Label("Pinned", systemImage: "circle.fill").foregroundStyle(Color(red: 0.32, green: 0.44, blue: 0.60))
                    Spacer()
                    Label("Original", systemImage: "circle.fill").foregroundStyle(.teal)
                }.font(.caption)
                Toggle("Mirror strokes", isOn: $mirror)
                    .accessibilityIdentifier("\(identifier).mask.mirror")
                control("Radius", $radius, 0.08...2)
                control("Influence", $influence, 0...1)
                HStack {
                    Button("Pin") { influence = 0 }
                    Button("Soften") { influence = 0.5 }
                    Button("Restore") { influence = 1 }
                }
                DisclosureGroup("Exact position") {
                    if !mirror {
                        Picker("Side", selection: $left) {
                            Text("Right").tag(false)
                            Text("Left").tag(true)
                        }.pickerStyle(.segmented)
                    }
                    control("Outward", $x, -1...1)
                    control("Up", $y, -1...1)
                    Button("Apply at point") { apply(saved + [stamp], to: session.recipe) }
                        .accessibilityIdentifier("\(identifier).mask.point")
                }
                HStack {
                    Button("Clear mask") { apply(nil, to: session.recipe) }
                        .disabled(saved.isEmpty).accessibilityIdentifier("\(identifier).mask.clear")
                    Spacer()
                    Text("\(saved.count + pending.count) / \(AnatomyMask.capacity)").monospacedDigit()
                }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            }.controlSize(.small)
        }
    }
}

private struct DynamicsPairEditor: View {
    @Bindable var session: CharacterStudioSession
    let region: DynamicsRegion
    @Binding var profile: LowerBodyDynamics.Profile
    let defaults: DynamicBone
    @State private var left = true

    private func change(_ update: (inout LowerBodyDynamics.Profile) -> Void) {
        var value = profile
        update(&value)
        profile = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Enable this pair", isOn: Binding(get: { profile.enabled }, set: { flag in change { $0.enabled = flag } }))
            AnatomyMaskEditor(session: session, region: region)
            if profile.right == nil {
                Button("Unlink left and right") { change { $0.right = $0.left } }
            } else {
                Picker("Side", selection: $left) {
                    Text("Left").tag(true)
                    Text("Right").tag(false)
                }.pickerStyle(.segmented)
                Button(left ? "Link using left" : "Link using right") {
                    change {
                        if !left, let right = $0.right { $0.left = right }
                        $0.right = nil
                    }
                    left = true
                }
            }
            BoneResponseEditor(value: Binding(get: { left ? profile.left : profile.right ?? profile.left },
                set: { value in change { if left || $0.right == nil { $0.left = value } else { $0.right = value } } }),
                editing: session.editing, cancel: session.cancelDynamicsGesture,
                defaults: defaults)
                .id(left)
        }
    }
}

private struct UpperBodyEditor: View {
    @Bindable var session: CharacterStudioSession
    @State private var region = DynamicsRegion.abdomen
    private var settings: UpperBodyDynamics { session.recipe.upperBodyDynamics ?? .init() }

    private func field<T>(_ key: WritableKeyPath<UpperBodyDynamics, T>) -> Binding<T> {
        Binding(get: { settings[keyPath: key] }, set: { value in
            var copy = settings
            copy[keyPath: key] = value
            session.field(\.upperBodyDynamics).wrappedValue = copy
        })
    }

    private var path: WritableKeyPath<UpperBodyDynamics, UpperBodyDynamics.Profile> {
        switch region {
        case .upperArms: \.upperArms
        case .waist: \.waist
        default: \.abdomen
        }
    }

    private func slider(_ title: String, _ path: WritableKeyPath<UpperBodyDynamics, Double>) -> some View {
        let value = field(path)
        let limited = Binding(get: { value.wrappedValue }, set: { if $0.isFinite { value.wrappedValue = min(1,max(0,$0)) } })
        return VStack(spacing: 1) {
            HStack { Text(title); Spacer(); DynamicsNumber(title: title, value: limited) }
            DynamicsSlider(value: limited, range: 0...1, editing: session.editing, cancel: session.cancelDynamicsGesture)
                .accessibilityLabel(title)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.recipe.upperBodyDynamics == nil {
                Button("Add Upper Body Dynamics") { session.field(\.upperBodyDynamics).wrappedValue = .init() }
                    .disabled(session.recipe.detail == .lowPoly)
                    .accessibilityIdentifier("studio.upper.add")
            } else {
                Toggle("Upper body motion", isOn: field(\.enabled)).accessibilityIdentifier("studio.upper.enabled")
                Picker("Breathing", selection: field(\.breathing)) {
                    Text("Follow Idle pose").tag(UpperBodyDynamics.Breathing.followPose)
                    Text("Hold expansion").tag(UpperBodyDynamics.Breathing.hold)
                    Text("Off").tag(UpperBodyDynamics.Breathing.off)
                }
                Text("Follow uses the existing Idle pose. Hold keeps a steady expansion. Both leave the source keys and spring response intact.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                slider("Breath amount", \.breathAmount).disabled(settings.breathing == .off)
                Toggle("Arm and torso contact", isOn: field(\.armContact))
                slider("Fitted top support", \.garmentSupport).disabled(session.recipe.fittings.outerwear == .none)
                Picker("Region", selection: $region) {
                    Text("Abdomen").tag(DynamicsRegion.abdomen)
                    Text("Waist").tag(DynamicsRegion.waist)
                    Text("Upper arms").tag(DynamicsRegion.upperArms)
                }
                if region == .upperArms {
                    Text("In the mask, Outward runs from shoulder to elbow with the arms extended.")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }
                DynamicsPairEditor(session: session, region: region, profile: field(path),
                                   defaults: UpperBodyDynamics()[keyPath: path].left).id(region)
                Button("Remove upper body setup") { session.field(\.upperBodyDynamics).wrappedValue = nil }
            }
        }
    }
}

private struct LowerBodyEditor: View {
    @Bindable var session: CharacterStudioSession
    @State private var region = DynamicsRegion.glutes
    private var settings: LowerBodyDynamics { session.recipe.lowerBodyDynamics ?? .init() }
    private var profile: LowerBodyDynamics.Profile { region == .glutes ? settings.glutes : settings.thighs }

    private func edit(_ update: (inout LowerBodyDynamics) -> Void) {
        var next = settings
        update(&next)
        session.field(\.lowerBodyDynamics).wrappedValue = next
    }

    private func change(_ update: (inout LowerBodyDynamics.Profile) -> Void) {
        edit { if region == .glutes { update(&$0.glutes) } else { update(&$0.thighs) } }
    }

    private func slider(_ title: String, range: ClosedRange<Double>, value: Double,
                        set: @escaping (Double) -> Void) -> some View {
        let field = Binding(get: { value }, set: { if $0.isFinite { set(min(range.upperBound, max(range.lowerBound, $0))) } })
        return VStack(spacing: 1) {
            HStack { Text(title); Spacer(); DynamicsNumber(title: title, value: field) }
            DynamicsSlider(value: field, range: range, editing: session.editing, cancel: session.cancelDynamicsGesture)
                .accessibilityLabel(title)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.recipe.lowerBodyDynamics == nil {
                Button("Add Lower Body Dynamics") { edit { $0 = .init() } }
                    .disabled(session.recipe.detail == .lowPoly)
                    .accessibilityIdentifier("studio.lower.add")
            } else {
                Toggle("Lower body motion", isOn: Binding(get: { settings.enabled }, set: { flag in edit { $0.enabled = flag } }))
                    .accessibilityIdentifier("studio.lower.enabled")
                Text("Switch off to compare the same pose. Fitted bottoms follow the body. Skirts keep their own swing.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                slider("Fitted bottom support", range: 0...1, value: settings.garmentSupport) { value in
                    edit { $0.garmentSupport = value }
                }.disabled(session.recipe.outfit != .fitted && session.recipe.outfit != .shorts)
                Toggle("Seat contact", isOn: Binding(get: { settings.seatHeight != nil },
                    set: { flag in edit { $0.seatHeight = flag ? 0.45 : nil } }))
                if let height = settings.seatHeight {
                    slider("Seat height (m)", range: 0.1...1.5, value: height) { value in edit { $0.seatHeight = value } }
                    Text("A horizontal support plane above the character’s floor. Turn off for free movement.")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }
                Picker("Region", selection: $region) {
                    Text("Glutes").tag(DynamicsRegion.glutes)
                    Text("Upper thighs").tag(DynamicsRegion.thighs)
                }.pickerStyle(.segmented)
                DynamicsPairEditor(session: session, region: region,
                                   profile: Binding(get: { profile }, set: { value in change { $0 = value } }),
                                   defaults: region == .glutes ? LowerBodyDynamics().glutes.left : LowerBodyDynamics().thighs.left).id(region)
                Button("Remove lower body setup") { session.field(\.lowerBodyDynamics).wrappedValue = nil }
            }
        }
    }
}

struct StudioBodyDynamicsView: View {
    @Bindable var session: CharacterStudioSession
    @State private var left = true
    private var settings: BreastDynamics { session.recipe.breastDynamics ?? .init() }

    private func change(_ operation: (inout BreastDynamics) -> Void) {
        var next = settings
        operation(&next)
        session.field(\.breastDynamics).wrappedValue = next
    }

    private func field<T>(_ path: WritableKeyPath<BreastDynamics, T>) -> Binding<T> {
        Binding(get: { settings[keyPath: path] }, set: { input in change { $0[keyPath: path] = input } })
    }

    private func slider(_ title: String, _ path: WritableKeyPath<BreastDynamics, Double>,
                        _ range: ClosedRange<Double> = -1...1) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(title)
                Spacer()
                Text(field(path).wrappedValue, format: .number.precision(.fractionLength(2))).monospacedDigit()
            }
            DynamicsSlider(value: field(path), range: range, editing: session.editing, cancel: session.cancelDynamicsGesture)
                .accessibilityLabel(title).accessibilityIdentifier("studio.dynamics.\(title)")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Body Dynamics").font(.headline)
            Button("Add Natural v1") {
                do { try session.addNaturalDynamics() }
                catch { session.error = error.localizedDescription }
            }
            .accessibilityIdentifier("studio.dynamics.naturalV1")
            .accessibilityHint("Add missing chest, lower body and upper body motion. Keep existing settings.")
            .disabled(!session.recipe.hasMissingDynamics || session.busy || session.previewingKey)
            Text(session.recipe.hasMissingDynamics
                 ? "Adds missing groups and keeps your existing settings, including groups switched off."
                 : "All three groups are configured. Adjust movement below.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            UpperBodyEditor(session: session)
            Divider()
            LowerBodyEditor(session: session)
            Divider()
            if session.recipe.breastDynamics == nil {
                Text("Add independent chest controls to a detailed adult character. Choose the resting shape and test it in a clip.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Add Breast Dynamics") { change { $0 = BreastDynamics() } }
                    .accessibilityIdentifier("studio.dynamics.add")
            } else {
                Toggle("Breast motion", isOn: field(\.enabled)).accessibilityIdentifier("studio.dynamics.enabled")
                Text("Switch motion off to compare the same cut. Shape changes apply to the body and fitted top.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("Rest shape") {
                    slider("Projection", \.shape.projection, 0...1)
                    slider("Spacing", \.shape.spacing)
                    slider("Vertical placement", \.shape.placement)
                    slider("Fullness", \.shape.fullness)
                    Button("Reset shape") { change { $0.shape = .init() } }
                }
                Group {
                    AnatomyMaskEditor(session: session)
                    Toggle("Arm contact", isOn: field(\.armContact))
                    slider("Garment support", \.garmentSupport, 0...1)
                        .disabled(session.recipe.fittings.outerwear == .none)
                    if session.recipe.fittings.outerwear == .none {
                        Text("Choose a fitted top in Wardrobe to apply garment support.").font(.caption)
                    }
                    if settings.right == nil {
                        Button("Unlink left and right") { change { $0.right = $0.left } }
                    } else {
                        Picker("Side", selection: $left) {
                            Text("Left").tag(true)
                            Text("Right").tag(false)
                        }.pickerStyle(.segmented)
                        Button(left ? "Link using left" : "Link using right") {
                            change {
                                if !left, let right = $0.right { $0.left = right }
                                $0.right = nil
                            }
                            left = true
                        }
                    }
                    BoneResponseEditor(value: Binding(get: { left ? settings.left : settings.right ?? settings.left },
                        set: { new in change { if left || $0.right == nil { $0.left = new } else { $0.right = new } } }),
                        editing: session.editing, cancel: session.cancelDynamicsGesture)
                        .id(left)
                }.disabled(!settings.enabled)
                Button("Remove setup") { session.field(\.breastDynamics).wrappedValue = nil }
            }
        }.accessibilityElement(children: .contain)
    }
}

struct RigDynamicsView: View {
    @Bindable var editor: DocumentEditorState
    let rigID: SkeletonID
    let joint: JointID
    @State private var settings = DynamicBone()
    @State private var job: Task<Void, Never>?
    @State private var message = ""

    var body: some View {
        DisclosureGroup("Dynamic bone") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Use a disconnected leaf joint. Bake creates a new clip and keeps the source keys.").font(.caption)
                BoneResponseEditor(value: $settings).disabled(job != nil)
                if job != nil {
                    Button("Cancel bake") { job?.cancel() }
                } else {
                    Button("Bake Dynamics to New Clip") { bake() }
                        .disabled(editor.activeClip == nil)
                }
                if !message.isEmpty { Text(message).font(.caption).textSelection(.enabled) }
            }
        }.onAppear {
            settings = editor.snapshot.skeletons[rigID]?.bodyDynamics?.first { $0.joint == joint }?.settings ?? .init()
        }.onDisappear { job?.cancel() }
    }

    private func bake() {
        guard let clip = editor.activeClip?.id else { return }
        let scene = editor.snapshot, id = rigID, driven = joint, input = settings
        let request = editor.history.request
        message = ""
        job = Task {
            defer { job = nil }
            let work = Task.detached(priority: .userInitiated) {
                try DynamicMotion.bakeCommand(in: scene, rigID: id, clipID: clip, joint: driven, settings: input)
            }
            do {
                let command = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                guard editor.history.accepts(request), !editor.hasActivePreview, editor.activePaintStroke == nil,
                      editor.activeClip?.id == clip else { message = "Scene changed. Bake again."; return }
                message = editor.commit(command) ? "Created an editable clip." : (editor.statusBannerMessage ?? "Could not bake.")
            } catch is CancellationError { message = "Bake cancelled." }
            catch { message = error.localizedDescription }
        }
    }
}
