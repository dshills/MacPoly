import AppKit
import PolyCore
import PolyEvaluation
import PolyExchange
import SwiftUI

struct PictureWardrobeButton: View {
    let session: FigureReferenceSession
    @State private var open = false

    var body: some View {
        Button(session.look.wardrobe == nil ? "Fit hair and skirt…" : "Adjust hair and skirt…",
               systemImage: "ruler") {
            session.playing = false
            session.picking = nil
            open = true
        }
        .popover(isPresented: $open) {
            if let fit = session.fit, let image = session.illustration {
                WardrobeEditor(session: session, fit: fit, image: image)
            }
        }
        .disabled(session.fit == nil || session.illustration == nil || session.building)
        .accessibilityIdentifier("macpoly.figureReference.wardrobe")
    }
}

private struct WardrobeEditor: View {
    let session: FigureReferenceSession
    let fit: FigureReference
    let image: NSImage
    @Environment(\.dismiss) private var dismiss
    @State private var tip: SIMD2<Double>
    @State private var hem: SIMD2<Double>
    @State private var useHair: Bool
    @State private var useSkirt: Bool
    @State private var cut: LayeredCut?
    @State private var curl: Double
    @State private var dye = true

    init(session: FigureReferenceSession, fit: FigureReference, image: NSImage) {
        self.session = session
        self.fit = fit
        self.image = image
        let old = session.look.wardrobe
        let eyes = ((fit.marks[.leftEye] ?? [0.5, 0.12]) + (fit.marks[.rightEye] ?? [0.5, 0.12])) / 2
        let hip = fit.marks[.hips] ?? [0.5, 0.5]
        let head = fit.head * fit.span
        _tip = State(initialValue: old?.hairTip ?? [min(0.94, eyes.x + head * 0.56 / fit.aspect), eyes.y + 1.25 * head])
        _hem = State(initialValue: old?.hem ?? [min(0.94, hip.x + 0.15 * fit.span / fit.aspect), (hip.y + fit.sole) / 2])
        _useHair = State(initialValue: old == nil || old?.hairTip != nil)
        _useSkirt = State(initialValue: old == nil ? session.look.skirt != nil : old?.hem != nil)
        _curl = State(initialValue: old?.curl ?? 0)
        _cut = State(initialValue: old != nil || session.look.hair != .layered ? session.look.hair : nil)
    }

    private func handle(_ title: String, _ position: Binding<SIMD2<Double>>, _ color: Color, _ size: CGSize) -> some View {
        let point = position.wrappedValue
        return Circle().fill(color)
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            .frame(width: 14, height: 14)
            .shadow(radius: 2)
            .frame(width: 32, height: 32)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("wardrobeImage")).onChanged { event in
                guard size.width > 0, size.height > 0 else { return }
                position.wrappedValue = [min(1, max(0, event.location.x / size.width)),
                                         min(1, max(0, event.location.y / size.height))]
            })
            .accessibilityLabel(title)
            .position(x: point.x * size.width, y: point.y * size.height)
    }

    private func apply(_ shape: NewFigure.Wardrobe) {
        var look = session.look
        look.wardrobe = shape
        look.portrait = false
        if let hair = shape.hair { look.hair = cut ?? hair }
        if shape.skirt != nil, look.skirt == nil {
            look.skirt = .layeredSkirt
            look.bareLegs = true
        }
        if dye { look.colors.merge(shape.colors) { _, measured in measured } }
        session.look = look
        dismiss()
    }

    var body: some View {
        let measure = Result { try fit.wardrobe(hairTip: useHair ? tip : nil, hem: useSkirt ? hem : nil, curl: curl) }
        HStack(spacing: 20) {
            Image(nsImage: image).resizable().scaledToFit()
                .overlay {
                    GeometryReader { proxy in
                        if useHair { handle("Hair tip", $tip, .teal, proxy.size) }
                        if useSkirt { handle("Skirt hem", $hem, .orange, proxy.size) }
                    }.coordinateSpace(name: "wardrobeImage")
                }
                .frame(width: 242, height: 376)
            VStack(alignment: .leading, spacing: 10) {
                Text("Match the outline").font(.headline)
                Text("Drag either dot just inside the edge. The other side mirrors it.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Hair tip", isOn: $useHair).tint(.teal)
                Picker("Style", selection: $cut) {
                    Text("From length").tag(LayeredCut?.none)
                    ForEach(LayeredCut.allCases) { Text($0.title).tag(Optional($0)) }
                }.disabled(!useHair)
                Slider(value: $curl, in: 0...1) { Text("Curl") }.disabled(!useHair)
                Toggle("Skirt hem", isOn: $useSkirt).tint(.orange)
                Text("Choose an outer bottom corner. Adds a tiered skirt to a base outfit.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                Toggle("Take colors from picture", isOn: $dye)
                switch measure {
                case .failure(let error):
                    Text(error.localizedDescription).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .success(let shape):
                    HStack {
                        ForEach([CharacterBody.Part.hair, .top, .bottom], id: \.self) { part in
                            if let rgb = shape.colors[part] {
                                Circle().fill(Color(.sRGBLinear, red: rgb.x, green: rgb.y, blue: rgb.z))
                                    .frame(width: 18, height: 18)
                                Text(part == .bottom ? "Skirt" : part.title).font(.caption)
                            }
                        }
                    }.opacity(dye ? 1 : 0.4)
                }
                Spacer(minLength: 0)
                HStack {
                    if session.look.wardrobe != nil {
                        Button("Clear fit") {
                            session.look.wardrobe = nil
                            dismiss()
                        }.help("Keep the colors and preset choices. Restore their standard sizes.")
                    }
                    Spacer()
                    Button("Cancel") { dismiss() }
                    Button("Fit") {
                        if case .success(let fit) = measure { apply(fit) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled((try? measure.get()) == nil)
                    .accessibilityIdentifier("macpoly.figureReference.wardrobe.apply")
                }
            }.frame(width: 224, height: 376)
        }.padding(18)
    }
}
