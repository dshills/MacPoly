import AppKit
import PolyCore
import PolyExchange
import simd
import SwiftUI
import Vision

/// Zoom into the same picture used for the body. Vision handles a clear portrait,
/// while a stylized face can always be traced from the two body-pose eye anchors.
@MainActor
struct PortraitFitButton: View {
    let session: FigureReferenceSession
    @State private var crop: PortraitCrop?

    var body: some View {
        HStack {
            Button(session.look.landmarks == nil ? "Fit face…" : "Adjust face…", systemImage: "face.dashed") {
                if let image = session.illustration, let fit = session.fit,
                   let next = PortraitCrop(image, fit: fit, face: session.look.face) {
                    session.picking = nil
                    session.playing = false
                    session.look.portrait = true
                    session.look.angle = 0
                    crop = next
                } else { session.error = "Use a larger reference with both eyes visible." }
            }
            .accessibilityIdentifier("macpoly.figureReference.fitFace")
            .popover(item: $crop) { portrait in
                PortraitPins(crop: portrait, starting: session.look.landmarks, face: session.look.preset?.face ?? .init()) { marks in
                    session.look.landmarks = marks
                    crop = nil
                }
            }
            if session.look.landmarks != nil {
                Button("Reset fit") { session.look.landmarks = nil }.controlSize(.small)
            }
        }
    }
}

private struct PortraitCrop: Identifiable {
    typealias P = SIMD2<Double>
    let id = UUID()
    let image: CGImage
    let anchors: FaceLandmarks

    init?(_ source: NSImage, fit: FigureReference, face: FaceShape) {
        guard let bitmap = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let a = fit.marks[.leftEye], let b = fit.marks[.rightEye] else { return nil }
        let size = P(Double(bitmap.width), Double(bitmap.height))
        let center = (a + b) * size / 2
        let length = fit.span * fit.head * size.y
        let box = CGRect(x: center.x - 0.56 * length, y: center.y - 0.35 * length,
                         width: 1.12 * length, height: 1.12 * length).integral
            .intersection(CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
        guard box.width > 12, box.height > 12, let crop = bitmap.cropping(to: box) else { return nil }
        image = crop
        let offset = P(box.minX, box.minY)
        let left = (a.x < b.x ? a : b) * size - offset, right = (a.x < b.x ? b : a) * size - offset
        let axis = right - left
        guard simd_length(axis) >= 2 else { return nil }
        var pins = FaceLandmarks.project(face, height: length)
        let origin = (pins.leftEye + pins.rightEye) / 2
        let along = simd_normalize(axis), down = P(-along.y, along.x)
        func placed(_ p: P) -> P {
            center - offset + along * (p.x - origin.x) + down * (p.y - origin.y)
        }
        for mark in PortraitPin.allCases {
            if let p = mark.read(pins) { mark.write(placed(p), to: &pins) }
        }
        pins.leftEye = left
        pins.rightEye = right
        anchors = pins
    }

    nonisolated func detected() throws -> FaceLandmarks? {
        let request = VNDetectFaceLandmarksRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        guard request.results?.count == 1, let obs = request.results?.first, let features = obs.landmarks else { return nil }
        func points(_ region: VNFaceLandmarkRegion2D?) -> [P] {
            guard let region else { return [] }
            return region.normalizedPoints.map { q in
                let x = obs.boundingBox.minX + Double(q.x) * obs.boundingBox.width
                let y = obs.boundingBox.minY + Double(q.y) * obs.boundingBox.height
                return P(x * Double(image.width), (1 - y) * Double(image.height))
            }
        }
        let eyes = [points(features.leftEye), points(features.rightEye)]
        let lips = points(features.outerLips), edge = points(features.faceContour)
        guard eyes.allSatisfy({ $0.count >= 4 }), lips.count >= 4, edge.count > 6 else { return nil }
        let centers = eyes.map { $0.reduce(P.zero, +) / Double($0.count) }
        let i = centers[0].x > centers[1].x ? 0 : 1
        let eye = eyes[i]
        guard let chin = edge.max(by: { $0.y < $1.y }),
              let nose = points(features.noseCrest).max(by: { $0.y < $1.y }),
              let l = lips.min(by: { $0.x < $1.x }), let r = lips.max(by: { $0.x < $1.x }) else { return nil }
        let side = edge.filter { $0.x > chin.x }
        let cheek = side.max { $0.x < $1.x }
        let jaw = side.min { abs($0.y - l.y) < abs($1.y - l.y) }
        let result = FaceLandmarks(leftEye: centers[1 - i], rightEye: centers[i], chin: chin, nose: nose,
                                   mouthLeft: l, mouthRight: r, cheek: cheek ?? anchors.cheek, jaw: jaw ?? anchors.jaw,
                                   innerEye: eye.min { $0.x < $1.x }, outerEye: eye.max { $0.x < $1.x },
                                   upperLid: eye.min { $0.y < $1.y }, lowerLid: eye.max { $0.y < $1.y },
                                   upperLip: lips.min { $0.y < $1.y }, lowerLip: lips.max { $0.y < $1.y })
        return (try? result.fitted(to: .init())) == nil ? nil : result
    }
}

private enum PortraitPin: String, CaseIterable {
    case leftEye = "Left eye", rightEye = "Right eye", nose = "Nose tip", chin = "Chin"
    case mouthLeft = "Left corner", mouthRight = "Right corner"
    case cheek = "Cheek contour", jaw = "Jaw contour"
    case innerEye = "Inner corner", outerEye = "Outer corner", upperLid = "Upper lid", lowerLid = "Lower lid"
    case upperLip = "Top lip", lowerLip = "Bottom lip"

    typealias P = SIMD2<Double>
    private var main: WritableKeyPath<FaceLandmarks, P>? {
        switch self {
        case .leftEye: \.leftEye
        case .rightEye: \.rightEye
        case .chin: \.chin
        case .nose: \.nose
        case .mouthLeft: \.mouthLeft
        case .mouthRight: \.mouthRight
        default: nil
        }
    }
    private var detail: WritableKeyPath<FaceLandmarks, P?>? {
        switch self {
        case .cheek: \.cheek
        case .jaw: \.jaw
        case .innerEye: \.innerEye
        case .outerEye: \.outerEye
        case .upperLid: \.upperLid
        case .lowerLid: \.lowerLid
        case .upperLip: \.upperLip
        case .lowerLip: \.lowerLip
        default: nil
        }
    }
    func read(_ pins: FaceLandmarks) -> P? {
        if let main { return pins[keyPath: main] }
        return detail.flatMap { pins[keyPath: $0] }
    }
    func write(_ point: P, to pins: inout FaceLandmarks) {
        if let main { pins[keyPath: main] = point }
        if let detail { pins[keyPath: detail] = point }
    }
}

private struct PortraitPins: View {
    let crop: PortraitCrop
    let starting: FaceLandmarks?
    let face: FaceShape
    let apply: (FaceLandmarks) -> Void
    @State private var pins: FaceLandmarks?
    @State private var tab = 0
    @State private var note = "Looking for face landmarks…"
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private var visible: [PortraitPin] {
        switch tab {
        case 1: [.innerEye, .outerEye, .upperLid, .lowerLid]
        case 2: [.mouthLeft, .mouthRight, .upperLip, .lowerLip]
        default: [.leftEye, .rightEye, .nose, .chin, .cheek, .jaw]
        }
    }

    var body: some View {
        let scale = 390.0 / Double(max(crop.image.width, crop.image.height))
        let width = Double(crop.image.width) * scale, height = Double(crop.image.height) * scale
        VStack(alignment: .leading, spacing: 10) {
            Text("Match the face").font(.title2.bold())
            Text(note).foregroundStyle(.secondary)
            Picker("Features", selection: $tab) {
                Text("Outline").tag(0)
                Text("Eye").tag(1)
                Text("Lips").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            ZStack(alignment: .topLeading) {
                Image(decorative: crop.image, scale: 1).resizable()
                if let current = pins {
                    ForEach(visible, id: \.self) { pin in
                        if let p = pin.read(current) {
                            Circle().stroke(.white, lineWidth: 2).frame(width: 11, height: 11)
                                .background(.teal.opacity(0.4), in: Circle()).shadow(radius: 2)
                                .frame(width: 19, height: 19).contentShape(Circle())
                                .help(pin.rawValue).accessibilityLabel(pin.rawValue)
                                .position(x: min(width, max(0, p.x * scale)), y: min(height, max(0, p.y * scale)))
                                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("facePins")).onChanged { value in
                                    var next = current
                                    let x = max(0, min(width, value.location.x)), y = max(0, min(height, value.location.y))
                                    pin.write([x / scale, y / scale], to: &next)
                                    pins = next
                                    problem = nil
                                })
                        }
                    }
                }
            }.frame(width: width, height: height).coordinateSpace(name: "facePins")
                .frame(maxWidth: .infinity)
            Text(["Mark both eyes, nose tip, chin, right cheek and jaw.",
                  "Mark both corners and lids of the eye on the right.",
                  "Mark both mouth corners and the top and bottom lips."][tab])
            if let problem { Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Fit to picture") {
                    guard let pins else { return }
                    do { _ = try pins.fitted(to: face); apply(pins) }
                    catch { problem = error.localizedDescription }
                }.disabled(pins == nil).buttonStyle(.borderedProminent)
            }
        }.padding(18).frame(width: 432)
        .task {
            if let starting {
                pins = starting
                note = "Drag any point to refine the previous fit."
            } else {
                let result = await Task.detached(priority: .userInitiated) { [crop] in try? crop.detected() }.value
                pins = result ?? crop.anchors
                note = result == nil ? "Estimated from the eyes. Adjust all three tabs." : "Detected on this Mac. Drag points to refine."
            }
        }
    }
}
