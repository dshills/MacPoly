import PolyEvaluation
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

/// Two-view registration on the high-detail Iona cage. Only the resulting
/// sparse vertex offsets travel with the project. The photographs stay local.
public enum StudioPhotoFit {
    public static let names = ["Photo eyes", "Photo nose", "Photo mouth", "Photo jaw"]
    public static let maxBytes = 32 * 1024 * 1024
    private typealias P = SIMD2<Double>
    private typealias V = SIMD3<Double>

    private static func fail(_ message: String) -> PolyCoreError { .invalidOperation(message) }

    public static func read(_ data: Data) throws -> CGImage {
        guard data.count <= maxBytes, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              ["public.jpeg", "public.png", "public.heic", "public.tiff"].contains(type),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              min(width, height) >= 160, max(width, height) <= 32768,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary) else {
            throw fail("Choose a single JPEG, PNG, HEIC or TIFF photo up to 32 MB and at least 160 pixels on each side.")
        }
        return image
    }

    struct Marks {
        let left, right, lips, contour, ridge, wings: [SIMD2<Double>]
        let pupils, brows, seam: [SIMD2<Double>]
        init(_ image: CGImage, profile: Bool) throws {
            let request = VNDetectFaceLandmarksRequest()
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            let view = profile ? "side" : "front"
            guard let faces = request.results, faces.count == 1, let face = faces.first,
                  let marks = face.landmarks, let yaw = face.yaw?.doubleValue else {
                throw fail("Use a clear \(view) photo with one face, from forehead to chin.")
            }
            guard profile ? abs(yaw) >= 1.0 : abs(yaw) <= 0.35 else {
                throw fail(profile ? "Choose a full profile, facing left or right." : "Choose a photo looking straight at the camera.")
            }
            let box = face.boundingBox
            func points(_ region: VNFaceLandmarkRegion2D?, _ minimum: Int) throws -> [P] {
                guard let region, region.pointCount >= minimum else { throw fail("Cannot locate the eyes, nose, lips or chin in the \(view) photo.") }
                return region.normalizedPoints.map { p in
                    P((box.minX + p.x * box.width) * Double(image.width),
                      (1 - box.minY - p.y * box.height) * Double(image.height))
                }
            }
            // Older Iona fits can proceed without the optional landmarks.
            pupils = ((try? points(marks.leftPupil, 1)) ?? []) + ((try? points(marks.rightPupil, 1)) ?? [])
            brows = ((try? points(marks.leftEyebrow, 6)) ?? []) + ((try? points(marks.rightEyebrow, 6)) ?? [])
            seam = (try? points(marks.innerLips, 4)) ?? []
            left = try points(marks.leftEye, 4)
            right = try points(marks.rightEye, 4)
            lips = try points(marks.outerLips, 6)
            contour = try points(marks.faceContour, 10)
            ridge = try points(marks.noseCrest, 4)
            wings = try points(marks.nose, 4)
        }
    }

    // Inter-eye distance and eye-to-chin height together set front scale.
    // The profile uses its own scale and the nose-to-chin chord for lip relief.
    private static func measure(_ front: Marks, _ side: Marks) throws -> [Double] {
        func mean(_ a: [P]) -> P { a.reduce(.zero, +) / Double(a.count) }
        func span(_ a: [P], _ i: Int) -> Double { a.map { $0[i] }.max()! - a.map { $0[i] }.min()! }
        let line = mean(front.right) - mean(front.left)
        let width = hypot(line.x, line.y)
        guard width > 24, line.x > width * 0.85 else { throw fail("Use a larger, upright front view.") }
        let center = (mean(front.right) + mean(front.left)) / 2
        func level(_ point: P) -> P {
            let d = point - center
            return P(d.x * line.x + d.y * line.y, d.y * line.x - d.x * line.y) / width
        }
        let face = front.contour.map(level), mouth = front.lips.map(level), nose = front.wings.map(level)
        let height = face.map(\.y).max()!
        let scale = hypot(width, height)
        let eyes = [front.left.map(level), front.right.map(level)]
        let eyeWidth = (span(eyes[0], 0) + span(eyes[1], 0)) / 2
        let eyeHeight = (span(eyes[0], 1) + span(eyes[1], 1)) / 2
        let cheeks = face.filter { $0.y > height * 0.68 && $0.y < height * 0.86 }
        let eyeA = mean(side.left), eyeB = mean(side.right)
        let sign = mean(side.ridge).x < (eyeA.x + eyeB.x) / 2 ? 1.0 : -1.0
        func facing(_ p: P) -> P { P(sign * p.x, p.y) }
        let eye = facing(eyeA).x > facing(eyeB).x ? facing(eyeA) : facing(eyeB)
        let tip = side.ridge.map(facing).min { $0.x < $1.x }!
        let lip = side.lips.map(facing).min { $0.x < $1.x }!
        let bottom = side.contour.map(\.y).max()!
        let h = bottom - eye.y
        let near = P(tip.x + h * 0.15, bottom - h * 0.10)
        let chin = side.contour.map(facing).min { hypot($0.x - near.x, $0.y - near.y) < hypot($1.x - near.x, $1.y - near.y) }!
        let chord = chin - tip
        guard height > 45, h > 45, cheeks.count >= 2, span(cheeks, 0) > width,
              tip.y > eye.y, lip.y > tip.y, lip.y < chin.y, chord.y > h * 0.24,
              tip.x < eye.x, eyeHeight > 0.08 * eyeWidth else {
            throw fail("Use upright photos with open eyes, a relaxed mouth and a visible chin.")
        }
        let inset = ((lip.x - tip.x) * chord.y - (lip.y - tip.y) * chord.x) / (chord.x * chord.x + chord.y * chord.y)
        let values = [width / scale, eyeWidth / scale, eyeHeight / scale, span(nose, 0) / scale,
                      nose.map(\.y).max()! / height, span(mouth, 0) / scale, span(mouth, 1) / scale,
                      mean(mouth).y / height, span(cheeks, 0) / scale, span(face, 0) / scale,
                      (tip.y - eye.y) / h, chord.x / h, inset]
        guard values.allSatisfy(\.isFinite) else { throw fail("Incomplete facial landmarks.") }
        return values
    }

    // Reserve four identities per character so a second import replaces just
    // this fit. A user's key with the same name is never silently repurposed.
    public static func ids(_ person: ObjectID) -> [ShapeKeyID] {
        names.indices.map { index in
            var bytes = person.rawValue.uuid
            bytes.0 ^= 0xD5
            bytes.1 ^= UInt8(0xB0 + index)
            return ShapeKeyID(rawValue: UUID(uuid: bytes))
        }
    }

    /// The four photo keys are replaceable only as a complete independent set.
    public static func validatedKeys(in scene: DocumentSnapshot, person: ObjectID) throws -> [ShapeKey] {
        guard let body = scene.objects[person]?.kind.meshData else { throw fail("Choose a portrait mesh.") }
        let keys = ids(person)
        let occupied = body.shapeKeys.filter { keys.contains($0.id) || names.contains($0.name) }
        guard occupied.isEmpty || (occupied.count == 4 && occupied.allSatisfy({ key in
            keys.firstIndex(of: key.id) == names.firstIndex(of: key.name) && !key.isMuted && !key.isSolo &&
                key.basis == nil && key.area == nil && key.range == 0...1
        })), Set(occupied.map(\.id)).count == occupied.count, !body.shapeKeys.contains(where: \.isSolo),
        !body.shapeKeys.contains(where: { $0.basis.map(keys.contains) == true }),
        !body.faceControls.contains(where: { $0.links.contains { keys.contains($0.shapeKeyID) } }),
        !scene.clips.values.contains(where: { clip in clip.tracks.contains {
            if case let .shapeKeyWeight(id, key) = $0.target { return id == person && keys.contains(key) }
            return false
        }}), !((scene.propertyAnimation?.curves.map(\.target) ?? []) + (scene.propertyAnimation?.drivers.map(\.target) ?? [])).contains(where: { t in
            return t.owner == person.rawValue && t.channel == .shapeWeight && keys.contains { $0.rawValue == t.element }
        }) else { throw fail("Check for a renamed, linked, muted, animated or conflicting photo shape before refitting.") }
        return keys.compactMap { id in occupied.first { $0.id == id } }
    }

    public static func fit(in scene: DocumentSnapshot, person: ObjectID, front: CGImage, profile: CGImage) throws -> [ShapeKey] {
        guard !scene.isReadOnly, !scene.effectiveLocked(objectID: person),
              let body = scene.objects[person]?.kind.meshData, let mesh = scene.meshes[body.meshID],
              scene.objectsUsingMesh(body.meshID).count == 1 else {
            throw fail("Choose an editable, unlocked portrait with a unique mesh.")
        }
        _ = try validatedKeys(in: scene, person: person)
        let keys = ids(person)
        let study = StudioPortraitFoundation.studyControls(in: body.shapeKeys)
        if !study.isEmpty {
            return try PortraitLandmarks.fit(in: scene, person: person, controls: study,
                                             front: front, profile: profile)
        }
        guard StudioCranialDepth(in: scene, person: person) != nil else {
            throw fail("Choose a Head II portrait or an editable Iona master with fitted hair.")
        }
        try Task.checkCancellation()
        let a = try measure(Marks(front, profile: false), Marks(profile, profile: true))
        // Neutral calibration from Iona's Face and Silhouette cameras, using
        // the same landmarks. Clamp uncertain estimates in model millimetres.
        func bounded(_ v: Double, _ limit: Double) -> Double { min(limit, max(-limit, v)) }
        let spacing = bounded((a[0] - 0.51278) * 77, 3.2)
        let breadth = bounded(a[1] / 0.22964 - 1, 0.10)
        let opening = bounded(a[2] / 0.08769 - 1, 0.24)
        let wing = bounded(a[3] / 0.21070 - 1, 0.12)
        let noseY = bounded((0.45873 - a[4]) * 75 + (0.37593 - a[10]) * 15, 4.0)
        let projection = bounded((a[11] - 0.21162) * 47, 3.2)
        let lips = bounded(a[5] / 0.40746 - 1, 0.11)
        let fullness = bounded(a[6] / 0.14581 - 1, 0.18)
        let lipY = bounded((0.65607 - a[7]) * 90, 3.0)
        let lipZ = bounded((0.01145 - a[12]) * 47, 2.8)
        let jaw = bounded(a[8] / 0.70681 - 1, 0.08)
        let cheeks = bounded(a[9] / 1.05938 - 1, 0.06)
        let chin = bounded((0.21162 - a[11]) * 68, 2.8)

        var shifts = names.map { _ in [UInt64: V]() }
        func ramp(_ a: Double, _ b: Double, _ t: Double) -> Double {
            let q = min(1, max(0, (t - a) / (b - a)))
            return q * q * (3 - 2 * q)
        }
        let sculpt = body.shapeKeys.filter { ["Jaw contour","Nose projection","Lip projection"].contains($0.name) }
        for vertex in mesh.vertices {
            var p = (V(pgVec3d: vertex.position) - V(0, 1.4792, 0)) * 1000
            guard p.y > -2, p.y < 175, p.z > -10 else { continue }
            for k in sculpt { p += (k.vertexDeltas[vertex.id] ?? .zero) * (1000 * k.weight) }
            let x = abs(p.x), y = p.y, z = p.z, sign = p.x < 0 ? -1.0 : 1.0
            func offset(_ index: Int, _ v: V, _ blend: Double) {
                if blend > 0 && max(abs(v.x), abs(v.y), abs(v.z)) * blend > 0.00001 {
                    shifts[index][vertex.id] = v * (blend / 1000)
                }
            }
            // Move the orbital rim, white, iris, brows and lash roots as a
            // unit. Limit vertical compression so the original blink still seals.
            let eye = ramp(4, 17, x) * ramp(71, 51, x) * ramp(39, 60, z)
                * ramp(93, 110, y) * ramp(161, 142, y)
            let lid = ramp(103, 114, y) * ramp(141, 129, y)
            offset(0, V(sign * (spacing + (x - 32) * breadth), (y - 121) * opening * 0.54 * lid, 0), eye)
            let nose = ramp(27, 13, x) * ramp(61, 73, y) * ramp(122, 92, y) * ramp(81, 96, z)
            offset(1, V(p.x * wing, noseY, projection * ramp(91, 108, z)), nose)
            let mouth = ramp(40, 24, x) * ramp(29, 41, y) * ramp(70, 59, y) * ramp(64, 82, z)
            offset(2, V(p.x * lips, lipY + (y - 52) * fullness, lipZ * ramp(78, 94, z)), mouth)
            let pad = ramp(2, 12, y) * ramp(40, 24, y) * ramp(44, 22, x) * ramp(52, 80, z)
            let lower = ramp(3, 21, y) * ramp(116, 83, y) * ramp(24, 48, x) * ramp(-8, 31, z)
            let mix = ramp(47, 87, y)
            offset(3, V(p.x * lower * (jaw + mix * (cheeks - jaw)), 0, chin * pad), 1)
        }
        try Task.checkCancellation()
        guard shifts.allSatisfy({ !$0.isEmpty }) else { throw fail("The photo measurements already match this portrait.") }
        return names.indices.map { ShapeKey(id: keys[$0], name: names[$0], weight: 1, vertexDeltas: shifts[$0]) }
    }
}

extension StudioPhotoFit {
    public static func command(_ fit: [ShapeKey], for person: ObjectID, existing: [ShapeKey]) -> DocumentCommand {
        var combined = existing
        for key in fit {
            if let i = combined.firstIndex(where: { $0.id == key.id }) { combined[i] = key }
            else { combined.append(key) }
        }
        return .setShapeKeys(objectID: person, keys: combined, label: "Fit portrait from photos")
    }
}
