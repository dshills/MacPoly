// Read a single full-body Veyra PNG locally. Output normalized top-left
// coordinates, confidence scores and sRGB material swatches for MacPoly.
import Foundation
import ImageIO
import Vision
import UniformTypeIdentifiers

func refuse(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard CommandLine.arguments.count == 2,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, nil),
      CGImageSourceGetType(source) as String? == UTType.png.identifier,
      CGImageSourceGetCount(source) == 1,
      let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let w = metadata[kCGImagePropertyPixelWidth] as? Int, (128...4096).contains(w),
      let h = metadata[kCGImagePropertyPixelHeight] as? Int, (128...4096).contains(h),
      (metadata[kCGImagePropertyOrientation] as? Int ?? 1) == 1,
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
else { refuse("Supply one upright PNG with each side between 128 and 4096 pixels.") }
let request = VNDetectHumanBodyPoseRequest()
try VNImageRequestHandler(cgImage: image).perform([request])
guard let results = request.results, results.count == 1, let body = results.first else {
    refuse("Use a single front-facing figure with head and boots visible.")
}
let names: [(String, VNHumanBodyPoseObservation.JointName)] = [
    ("nose", .nose), ("neck", .neck), ("root", .root),
    ("leftHip", .leftHip), ("rightHip", .rightHip), ("leftKnee", .leftKnee), ("rightKnee", .rightKnee),
    ("leftAnkle", .leftAnkle), ("rightAnkle", .rightAnkle), ("leftShoulder", .leftShoulder),
    ("rightShoulder", .rightShoulder), ("leftElbow", .leftElbow), ("rightElbow", .rightElbow),
    ("leftWrist", .leftWrist), ("rightWrist", .rightWrist), ("leftEye", .leftEye), ("rightEye", .rightEye),
    ("leftEar", .leftEar), ("rightEar", .rightEar)
]
let all = try body.recognizedPoints(.all)
var joints = [String: [Double]]()
for (name, key) in names {
    if let point = all[key], point.confidence > 0 {
        joints[name] = [point.location.x, 1 - point.location.y, Double(point.confidence)]
    }
}

guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w,
                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let data = context.data else { refuse("Cannot read the reference colors.") }
context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
func swatch(_ x: Double, _ y: Double) -> String {
    let radius = max(1, h / 128)
    let col = max(radius, min(w - 1 - radius, Int(x * Double(w))))
    let row = max(radius, min(h - 1 - radius, Int(y * Double(h))))
    return "#" + (0..<3).map { channel in
        var values = [UInt8]()
        for j in (row-radius)...(row+radius) {
            for i in (col-radius)...(col+radius) {
                values.append(data.load(fromByteOffset: (j*w+i)*4+channel, as: UInt8.self))
            }
        }
        return String(format: "%02x", values.sorted()[values.count / 2])
    }.joined()
}

var colors = [String: String]()
if let nose = joints["nose"], let neck = joints["neck"], let hip = joints["root"],
   let thigh = joints["rightHip"], let knee = joints["rightKnee"], let boot = joints["rightAnkle"] {
    let face = neck[1] - nose[1]
    colors["skin"] = swatch(nose[0], nose[1] + 0.05 * face)
    colors["hair"] = swatch(nose[0] - 0.48 * face, nose[1] - 0.51 * face)
    colors["top"] = swatch(neck[0] * 0.7 + thigh[0] * 0.3, neck[1] * 0.65 + hip[1] * 0.35)
    colors["bottom"] = swatch((thigh[0] + knee[0]) / 2, thigh[1] * 0.42 + knee[1] * 0.58)
    colors["shoes"] = swatch(boot[0], boot[1] + 0.012)
}
let report: [String: Any] = ["width": w, "height": h, "joints": joints, "colors": colors]
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]))
