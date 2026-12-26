import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import Vision

/// Measurements from a standing figure. Image coordinates start at the upper left.
/// Depth and hidden surfaces come from CharacterBody, never from the pixels.
public struct FigureReference: Sendable {
    public enum Mark: String, CaseIterable, Sendable {
        case nose, neck, hips, leftEye, rightEye, leftShoulder, rightShoulder
        case leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle

        case leftElbow, rightElbow, leftWrist, rightWrist

        public static let armHandles: [Mark] = [.leftElbow, .leftWrist, .rightElbow, .rightWrist]
        var required: Bool { !Self.armHandles.contains(self) }

        var joint: VNHumanBodyPoseObservation.JointName {
            switch self {
            case .leftElbow: .leftElbow
            case .rightElbow: .rightElbow
            case .leftWrist: .leftWrist
            case .rightWrist: .rightWrist
            case .nose: .nose
            case .neck: .neck
            case .hips: .root
            case .leftEye: .leftEye
            case .rightEye: .rightEye
            case .leftShoulder: .leftShoulder
            case .rightShoulder: .rightShoulder
            case .leftHip: .leftHip
            case .rightHip: .rightHip
            case .leftKnee: .leftKnee
            case .rightKnee: .rightKnee
            case .leftAnkle: .leftAnkle
            case .rightAnkle: .rightAnkle
            }
        }
    }

    public static let defaultHeight = 1.72
    public let head: Double, legs: Double, width: Double
    public let span: Double, sole: Double
    private let aspect: Double
    public var pose: PicturePose? { pose(moving: [:]) }
    public let marks: [Mark: SIMD2<Double>]
    public private(set) var colors: [CharacterBody.Part: SIMD3<Double>] = [:]

    public static func read(_ image: ImageResource) throws -> Self {
        guard !image.isMissingOrCorrupt, let source = CGImageSourceCreateWithData(image.encodedBytes as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, (128...4096).contains(w),
              let h = info[kCGImagePropertyPixelHeight] as? Int, (128...4096).contains(h),
              (info[kCGImagePropertyOrientation] as? Int ?? 1) == 1,
              let pixels = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PolyCoreError.invalidOperation("Choose an upright picture with each side between 128 and 4096 pixels.")
        }
        let request = VNDetectHumanBodyPoseRequest()
        try Task.checkCancellation()
        try VNImageRequestHandler(cgImage: pixels).perform([request])
        try Task.checkCancellation()
        guard let results = request.results, results.count == 1, let person = results.first else {
            throw PolyCoreError.invalidOperation("Choose a picture of one person standing with their whole body visible.")
        }
        let found = try person.recognizedPoints(.all)
        var points = [Mark: SIMD3<Double>]()
        for mark in Mark.allCases {
            if let p = found[mark.joint] {
                points[mark] = [p.location.x, 1-p.location.y, Double(p.confidence)]
            }
        }
        var result = try Self(points: points, aspect: Double(w)/Double(h))
        if let palette = Palette(pixels) {
            result.colors = result.swatches(palette)
            result.palette = palette
        }
        return result
    }

    init(points: [Mark: SIMD3<Double>], aspect: Double) throws {
        var marks = [Mark: SIMD2<Double>]()
        for mark in Mark.allCases {
            guard let p = points[mark], p.isFinite, p.z >= (mark.required ? 0.35 : 0.45), (0...1).contains(p.x), (0...1).contains(p.y) else {
                if !mark.required { continue }
                throw PolyCoreError.invalidOperation("Use a clearer front view with both eyes, shoulders, hips, knees and ankles visible.")
            }
            marks[mark] = [p.x, p.y]
        }
        self.aspect = aspect
        self.marks = marks
        func mid(_ a: Mark, _ b: Mark) -> Double { (marks[a]!.y + marks[b]!.y)/2 }
        let eyes = mid(.leftEye, .rightEye), neck = marks[.neck]!.y, hip = marks[.hips]!.y
        let knee = mid(.leftKnee, .rightKnee), ankle = mid(.leftAnkle, .rightAnkle)
        guard eyes < neck, neck < hip, hip < knee, knee < ankle, ankle-eyes >= 0.46 else {
            throw PolyCoreError.invalidOperation("Choose a standing pose that fills most of the picture, from head to feet.")
        }
        // Vision's neck lies near the shoulder line. Allow for the chin
        // and neck between the lower half of the face and the shoulders.
        let crown = max(0, eyes - (neck-eyes)*0.75)
        sole = min(1, ankle + (ankle-knee)*0.46)
        span = sole-crown
        let shoulders = abs(marks[.leftShoulder]!.x - marks[.rightShoulder]!.x)*aspect
        guard shoulders.isFinite, shoulders >= 0.09*span else {
            throw PolyCoreError.invalidOperation("Use a picture with both shoulders facing the camera.")
        }
        head = min(0.23, max(0.10, 2*(eyes-crown)/span))
        legs = min(0.60, 0.779-head, max(0.25, (sole-hip)/span))
        width = min(1.80, max(0.60, shoulders/span/0.206))
    }

    /// Only the four arm handles may move. A correction must not change
    /// the fitted proportions, colors or original observations.
    public func pose(moving corrections: [Mark: SIMD2<Double>]) -> PicturePose? {
        var marks = self.marks
        for (key, p) in corrections {
            guard Mark.armHandles.contains(key), (0...1).contains(p.x), (0...1).contains(p.y) else { return nil }
            marks[key] = p
        }
        let scale = SIMD2(aspect, -1) / span
        func arm(_ shoulder: Mark, _ elbow: Mark, _ wrist: Mark) -> PicturePose.Arm? {
            guard let e = marks[elbow], let w = marks[wrist] else { return nil }
            return PicturePose.Arm(upper: (e - marks[shoulder]!) * scale, lower: (w - e) * scale)
        }
        let gaze = (marks[.leftEye]! - marks[.rightEye]!) * scale
        if gaze.x > 0.01, marks[.leftShoulder]!.x > marks[.rightShoulder]!.x,
           let l = arm(.leftShoulder, .leftElbow, .leftWrist), let r = arm(.rightShoulder, .rightElbow, .rightWrist) {
            let feet = (marks[.leftAnkle]!.x - marks[.rightAnkle]!.x) * scale.x
            return PicturePose(left: l, right: r, tiltDegrees: atan2(gaze.y, gaze.x) * 180 / .pi, stanceWidth: feet)
        }
        return nil
    }

    /// Retain the same color-managed bitmap for the sheet's eyedropper.
    /// No image decoding or allocation of a new canvas on pointer movement.
    struct Palette: Sendable {
        let w: Int, h: Int
        private let rgba: [UInt8]

        init?(_ image: CGImage) {
            let scale = min(1, 1024/Double(max(image.width, image.height)))
            w = max(1, Int(Double(image.width)*scale))
            h = max(1, Int(Double(image.height)*scale))
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4*w,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            rgba = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: h*w*4))
        }

        /// A small median ignores hot pixels but fits inside a lip or an iris.
        /// Never take a neighbor when a manual pick lands on clear pixels.
        func sample(_ p: SIMD2<Double>, automatic: Bool = false) -> SIMD3<Double>? {
            guard (0..<1.0).contains(p.x), (0..<1.0).contains(p.y) else { return nil }
            let radius = automatic ? max(1, h/140) : 1
            let x = Int(p.x*Double(w)), y = Int(p.y*Double(h))
            guard automatic || rgba[(y*w+x)*4+3] >= 200 else { return nil }
            var color = SIMD3<Double>.zero
            for c in 0..<3 {
                var values = [Float]()
                for row in max(0,y-radius)...min(h-1,y+radius) {
                    for col in max(0,x-radius)...min(w-1,x+radius) {
                        let i = (row*w+col)*4, alpha = rgba[i+3]
                        if alpha >= 200 { values.append(Float(rgba[i+c])/Float(alpha)) }
                    }
                }
                guard !values.isEmpty else { return nil }
                color[c] = Double(ColorService.sRGBToLinear(values.sorted()[values.count/2]))
            }
            return color
        }
    }

    private var palette: Palette?
    public func color(at point: SIMD2<Double>) -> SIMD3<Double>? { palette?.sample(point) }

    func swatches(_ palette: Palette) -> [CharacterBody.Part: SIMD3<Double>] {
        var result = [CharacterBody.Part: SIMD3<Double>]()
        func sample(_ part: CharacterBody.Part, _ p: SIMD2<Double>) {
            result[part] = palette.sample(p, automatic: true)
        }
        let nose = marks[.nose]!, neck = marks[.neck]!, hip = marks[.rightHip]!
        let face = neck.y - nose.y
        sample(.skin, nose)
        sample(.hair, nose - SIMD2(0.48*face, 0.51*face))
        sample(.top, neck*0.68 + hip*0.32)
        sample(.bottom, hip*0.73 + marks[.rightKnee]!*0.27)
        sample(.shoes, marks[.rightAnkle]! + SIMD2(0, 0.012))
        return result
    }
}
