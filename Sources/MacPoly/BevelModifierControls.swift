import PolyCore
import SwiftUI

/// Settings of a Bevel modifier. The three that shape most bevels come first.
struct BevelModifierControls: View {
    let unit: LengthUnit
    let width: Double, segments: Int, filter: BevelFilter, angle: Double, shape: BevelShape
    /// Corners that had to differ from the choice.
    let note: String?
    let change: (ModifierKind) -> Void
    @State private var showsMore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Round", selection: Binding(get: { shape.points }, set: { points in
                // A corner cut has no pointed variant.
                set { $0.points = points; if points && $0.corner == .point { $0.corner = .smooth } }
            })) {
                Text("Edges").tag(false)
                Text("Corners").tag(true)
            }
            .pickerStyle(.segmented)
            .help("Round the edges, or cut only the corners where they meet.")
            .accessibilityIdentifier("macpoly.modifier.bevel.round")
            .shared("bevel.shape.points")
            number("Width (\(unit.symbol))", unit.fromMeters(width), in: 0.005...max(0.4, width), id: "width",
                   shown: { unit.fromMeters($0) }) { set(width: unit.toMeters($0)) }
                .help("Distance from the old edge or corner.")
                .shared("bevel.width")
            Stepper("Segments: \(segments)", value: Binding(get: { segments }, set: { set(segments: $0) }), in: BevelShape.segmentRange)
                .help("Faces across the curve.")
                .accessibilityIdentifier("macpoly.modifier.bevel.segments")
                .shared("bevel.segments")
            number("Profile", shape.profile, in: 0...1, id: "profile", shown: { $0 }) { value in set { $0.profile = value } }
                .help("0 is hollow, 0.25 straight, 0.5 round and 1 square.")
                .disabled(segments < 2)
                .shared("bevel.shape.profile")
            if let note {
                Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("macpoly.modifier.bevel.note")
            }
            if shape.earlierCorners {
                Button("Use Rounder Corners") { change(.bevel(width: width, segments: segments, filter: filter, angleDegrees: angle, shape: .init())) }
                    .help("This bevel comes from an earlier project and keeps the corners it had there.")
                    .accessibilityIdentifier("macpoly.modifier.bevel.rounder")
            }
            DisclosureGroup(isExpanded: $showsMore) {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Where", selection: Binding(get: { filter }, set: { set(filter: $0) })) {
                        Text("Everywhere").tag(BevelFilter.all)
                        Text("Above an Angle").tag(BevelFilter.angle)
                        Text("Sharp Edges").tag(BevelFilter.sharp)
                        Text("Weighted Edges").tag(BevelFilter.weight)
                    }
                    .help("Which edges take part.")
                    .accessibilityIdentifier("macpoly.modifier.bevel.filter")
                    .shared("bevel.filter")
                    if filter == .weight {
                        Text("Select edges in Edit mode and give them a Bevel Weight. Each edge then takes that share of the width.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if filter == .angle {
                        number("Angle (°)", angle, in: 0...180, id: "angle", shown: { $0 }) { set(angle: $0) }
                            .help("Edges that bend at least this much take part.")
                            .shared("bevel.angleDegrees")
                    }
                    Picker("Corner", selection: Binding(get: { shape.corner }, set: { corner in set { $0.corner = corner } })) {
                        ForEach(MeshBevelCorner.allCases.filter { !shape.points || $0 != .point }, id: \.self) { Text($0.title).tag($0) }
                    }
                    .help("How strips meet where three or more edges come together.")
                    .accessibilityIdentifier("macpoly.modifier.bevel.corner")
                    .shared("bevel.shape.corner")
                }
                .padding(.top, 4)
            } label: {
                // On the group the identifier would replace those of the controls inside.
                Text("More").contentShape(Rectangle()).onTapGesture { showsMore.toggle() }
                    .accessibilityIdentifier("macpoly.modifier.bevel.more")
            }
        }
        .font(.caption)
    }

    private func set(width: Double? = nil, segments: Int? = nil, filter: BevelFilter? = nil, angle: Double? = nil, _ edit: (inout BevelShape) -> Void = { _ in }) {
        var next = shape
        edit(&next)
        change(.bevel(width: width ?? self.width, segments: segments ?? self.segments, filter: filter ?? self.filter,
                      angleDegrees: angle ?? self.angle, shape: next))
    }

    private func number(_ title: String, _ value: Double, in range: ClosedRange<Double>, id: String, shown: (Double) -> Double,
                        apply: @escaping (Double) -> Void) -> some View {
        let binding = Binding(get: { value }, set: { if $0 != value { apply($0) } })
        return HStack {
            Text(title).lineLimit(1).fixedSize()
            Slider(value: binding, in: shown(range.lowerBound)...shown(range.upperBound)).accessibilityLabel(title)
            TextField(title, value: binding, format: .number.precision(.fractionLength(0...4)))
                .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 62)
                .accessibilityLabel(title)
                .accessibilityIdentifier("macpoly.modifier.bevel.\(id)")
        }
    }
}
