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
    public private(set) var head: Double, legs: Double, width: Double
    public private(set) var span: Double, sole: Double
    public let aspect: Double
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

// A single generation keeps the character together. The order is part of the
// sheet format. Only the front supplies colors, expression and pose handles.
extension FigureReference {
    public struct Turnaround: Sendable {
        public let views: [ImageResource]
        public let front: FigureReference
        public let fitted: FigureReference
        public let contributing: [Int]
        public let estimatedHips: Bool
        public static let titles = ["Front", "Side", "Back", "Turn"]
        public static let angles = [0, 90, 180, 135]
    }

    static func dividers(_ columns: [Int], height: Int) throws -> [Int] {
        let w = columns.count
        guard w >= 512, height >= 128 else {
            throw PolyCoreError.invalidOperation("Use a larger turnaround with four separate figures.")
        }
        var cuts = [0]
        for i in 1...3 {
            let center = i*w/4
            let range = (center-w/14)...(center+w/14)
            // Prefer the gap closest to each quarter. Keep a margin around hands.
            let cost = { (x: Int) -> Int in
                let ink = columns[(x-w/150)...(x+w/150)].reduce(0,+)
                return ink * 8 + abs(x-center)
            }
            guard let cut = range.min(by: { cost($0) < cost($1) }),
                  columns[cut] <= height/18 else {
                throw PolyCoreError.invalidOperation("Views overlap. Choose a sheet with clear gaps between figures.")
            }
            cuts.append(cut)
        }
        cuts.append(w)
        for (a,b) in zip(cuts,cuts.dropFirst()) {
            guard b-a >= 128, columns[a..<b].filter({$0 > height/5}).count > (b-a)/10 else {
                throw PolyCoreError.invalidOperation("Use four full figures on a plain light background, front first.")
            }
        }
        return cuts
    }

    public static func turnaround(_ image: ImageResource) throws -> Turnaround {
        guard !image.isMissingOrCorrupt,
              let source = CGImageSourceCreateWithData(image.encodedBytes as CFData,nil),
              let meta = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              (meta[kCGImagePropertyOrientation] as? Int ?? 1) == 1,
              let w = meta[kCGImagePropertyPixelWidth] as? Int, (512...4096).contains(w),
              let h = meta[kCGImagePropertyPixelHeight] as? Int, (128...4096).contains(h),
              w >= h, let sheet = CGImageSourceCreateImageAtIndex(source,0,nil),
              let bitmap = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo:0),
              let buffer = bitmap.data?.assumingMemoryBound(to:UInt8.self) else {
            throw PolyCoreError.invalidOperation("Choose a landscape sheet up to 4096 pixels wide.")
        }
        let rect = CGRect(x:0,y:0,width:w,height:h)
        bitmap.setFillColor(gray:1, alpha:1)
        bitmap.fill(rect)
        bitmap.draw(sheet,in:rect)
        var ink = Array(repeating:0,count:w)
        for y in 0..<h {
            for x in 0..<w where buffer[y*w+x] < 210 { ink[x] += 1 }
        }
        let cuts = try dividers(ink,height:h)
        var views = [ImageResource]()
        var measurements = [Self.Observation]()
        var outlines = [Int:Outline]()
        var frontPixels: CGImage?
        for i in 0..<4 {
            try Task.checkCancellation()
            let width = cuts[i+1]-cuts[i]
            let data = NSMutableData()
            guard let crop = sheet.cropping(to:CGRect(x:cuts[i],y:0,width:width,height:h)),
                  let writer = CGImageDestinationCreateWithData(data,"public.png" as CFString,1,nil) else {
                throw PolyCoreError.invalidOperation("Could not separate the reference views.")
            }
            CGImageDestinationAddImage(writer,crop,nil)
            guard CGImageDestinationFinalize(writer) else {
                throw PolyCoreError.invalidOperation("Could not save a reference view.")
            }
            views.append(ImageResource(name:Turnaround.titles[i],format:.png,width:width,height:h,encodedBytes:data as Data))
            outlines[i] = Outline(crop)
            if i == 0 { frontPixels = crop; continue }
            let request = VNDetectHumanBodyPoseRequest()
            try VNImageRequestHandler(cgImage:crop).perform([request])
            guard let results = request.results, results.count == 1,
                  let found = try results.first?.recognizedPoints(.all) else { continue }
            var points = [Mark:SIMD2<Double>]()
            for mark in Mark.allCases {
                if let p = found[mark.joint], p.confidence >= 0.35 {
                    points[mark] = [p.location.x, 1-p.location.y]
                }
            }
            measurements.append(.init(view:i, marks:points, aspect:Double(width)/Double(h)))
        }
        let front: Self
        var estimated = false
        do { front = try read(views[0]) }
        catch PolyCoreError.invalidOperation where outlines[0] != nil {
            guard let first = frontPixels, let outline = outlines[0] else { throw PolyCoreError.invalidOperation("Missing front view.") }
            front = try standing(first,outline:outline,aspect:Double(first.width)/Double(h))
            estimated = true
        }
        var (fitted, used) = front.consensus(measurements)
        if let original = outlines[0] {
            var legs = [fitted.legs,fitted.legs]
            for i in 1..<4 {
                guard let o = outlines[i], abs((o.bottom-o.crown)-(original.bottom-original.crown)) < 0.1 else { continue }
                let estimate = (o.bottom-o.waist)/(o.bottom-o.crown)-0.087
                guard abs(estimate-front.legs) < 0.07 else { continue }
                legs.append(estimate)
                if i == 2, original.shoulderWidth > 0.12 {
                    let ratio = o.shoulderWidth/original.shoulderWidth
                    if (0.8...1.2).contains(ratio) {
                        fitted.width = min(1.8,max(0.60,fitted.width*(1+ratio)*0.5))
                    }
                }
                if !used.contains(i) { used.append(i) }
            }
            fitted.legs = min(0.60,0.779-fitted.head,max(0.25,legs.reduce(0,+)/Double(legs.count)))
        }
        return Turnaround(views:views,front:front,fitted:fitted,contributing:used.sorted(),estimatedHips:estimated)
    }

    // Use the actual crown, boot line and waist indentation when a skirt
    // conceals the hips. Never infer pose handles from a silhouette.
    struct Outline {
        let crown, bottom, waist, shoulderWidth: Double
        init?(_ pixels: CGImage) {
            let w = pixels.width, h = pixels.height
            guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                      space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0),
                  let p = ctx.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
            let frame = CGRect(x:0,y:0,width:w,height:h)
            ctx.setFillColor(gray:1,alpha:1)
            ctx.fill(frame)
            ctx.draw(pixels,in:frame)
            var widths = [Int](repeating:0,count:h)
            for y in 0..<h {
                var run = 0
                for x in 0..<w {
                    run = p[y*w+x] < 210 ? run+1 : 0
                    widths[y] = max(widths[y],run)
                }
            }
            guard let top = widths.firstIndex(where: { $0 > w/20 }),
                  let base = widths.lastIndex(where: { $0 > w/20 }), base-top > h/2 else { return nil }
            let span = base-top
            crown = Double(top)/Double(h)
            bottom = Double(base)/Double(h)
            func band(_ a:Int,_ b:Int) -> ClosedRange<Int> { (top+span*a/100)...(top+span*b/100) }
            let radius = max(1,span/100)
            let smoothed = band(32,42).map { i in widths[(i-radius)...(i+radius)].reduce(0,+) }
            guard let narrow = smoothed.min(), narrow > 0 else { return nil }
            let center = smoothed.indices.filter { smoothed[$0] <= narrow+narrow/20 }
            waist = Double(band(32,42).lowerBound + center.reduce(0,+)/center.count)/Double(h)
            shoulderWidth = Double(widths[band(17,24)].sorted().dropFirst(span/40).first ?? 0)/Double(span)
        }
    }

    static func standing(_ pixels:CGImage, outline:Outline, aspect:Double) throws -> Self {
        let request = VNDetectHumanBodyPoseRequest()
        try VNImageRequestHandler(cgImage:pixels).perform([request])
        guard let people = request.results, people.count == 1, let person = people.first else {
            throw PolyCoreError.invalidOperation("The first view needs a clear face and both shoulders.")
        }
        let raw = try person.recognizedPoints(.all)
        var points = [Mark:SIMD3<Double>]()
        for key in Mark.allCases {
            if let p = raw[key.joint], p.confidence >= 0.35 {
                points[key] = [p.location.x,1-p.location.y,Double(p.confidence)]
            }
        }
        guard let neck = points[.neck], let a = points[.leftShoulder], let b = points[.rightShoulder] else {
            throw PolyCoreError.invalidOperation("Use a front view with both shoulders visible.")
        }
        let span = outline.bottom-outline.crown
        let hip = outline.waist + span*0.087
        let center = neck.x, half = abs(a.x-b.x)*0.28
        points[.hips] = [center,hip,1]
        for side in [-1.0,1.0] {
            let x = center + half*side
            points[side > 0 ? .leftHip : .rightHip] = [x,hip,1]
            points[side > 0 ? .leftKnee : .rightKnee] = [x,(hip+outline.bottom)*0.5,1]
            points[side > 0 ? .leftAnkle : .rightAnkle] = [x,outline.bottom-span*0.065,1]
        }
        var result = try Self(points:points,aspect:aspect)
        result.sole = outline.bottom
        result.span = span
        if let a = points[.leftEye], let b = points[.rightEye] {
            result.head = min(0.23,max(0.10,(a.y+b.y-2*outline.crown)/span))
        }
        result.legs = min(0.60,0.779-result.head,max(0.25,(outline.bottom-hip)/span))
        if let palette = Palette(pixels) {
            result.colors = result.swatches(palette)
            result.palette = palette
        }
        return result
    }

    struct Observation {
        let view: Int
        let marks: [Mark: SIMD2<Double>]
        let aspect: Double
    }

    // Normalize each view to its shoulder-to-ankle distance. A profile often
    // hides one leg. Never interpret foreshortening as narrower shoulders.
    func consensus(_ measurements: [Observation]) -> (Self,[Int]) {
        var fit = self, used = [0]
        let neck = marks[.neck]!.y, hip = marks[.hips]!.y
        let ankle = (marks[.leftAnkle]!.y + marks[.rightAnkle]!.y)/2
        var hips = [hip,hip], widths = [width,width], eyes = [(marks[.leftEye]!.y + marks[.rightEye]!.y)/2]
        for m in measurements {
            let ankles = [Mark.leftAnkle,.rightAnkle].compactMap { m.marks[$0]?.y }
            guard let n = m.marks[.neck]?.y, let r = m.marks[.hips]?.y, !ankles.isEmpty else { continue }
            let length = ankles.reduce(0,+)/Double(ankles.count)-n
            guard length > 0.4, (0.75...1.25).contains(length/(ankle-neck)) else { continue }
            let scale = (ankle-neck)/length
            let projected = neck + (r-n)*scale
            guard abs(projected-hip) < span*0.08 else { continue }
            hips.append(projected)
            used.append(m.view)
            if let a = m.marks[.leftEye] ?? m.marks[.rightEye] {
                let y = neck + (a.y-n)*scale
                if abs(y-eyes[0]) < span*0.024 { eyes.append(y) }
            }
            if m.view == 2, let l = m.marks[.leftShoulder], let r = m.marks[.rightShoulder] {
                let estimate = abs(l.x-r.x)*m.aspect*scale/span/0.206
                if abs(estimate-width) < 0.22 { widths.append(estimate) }
            }
        }
        guard used.count > 1 else { return (self,used) }
        func average(_ values:[Double]) -> Double { values.reduce(0,+)/Double(values.count) }
        fit.width = min(1.8,max(0.6,average(widths)))
        fit.head = min(0.23,max(0.10,head + (eyes[0]-average(eyes))*1.5/span))
        fit.legs = min(0.60,0.779-fit.head,max(0.25,(sole-average(hips))/span))
        return (fit,used)
    }
}
