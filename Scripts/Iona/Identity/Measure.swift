import Foundation
import ImageIO
import Vision

for file in CommandLine.arguments.dropFirst(2) {
  try autoreleasepool {
    let url = URL(fileURLWithPath: file)
    let im = CGImageSourceCreateImageAtIndex(
      CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
    let job = VNDetectFaceLandmarksRequest()
    try VNImageRequestHandler(cgImage: im).perform([job])
    guard let fs = job.results, fs.count == 1, let f = fs.first, let m = f.landmarks else {
      print("No marks", url.lastPathComponent)
      return
    }
    var record = [String: [[Double]]]()
    func add(_ name: String, _ r: VNFaceLandmarkRegion2D?) {
      record[name] = r?.pointsInImage(imageSize: CGSize(width: im.width, height: im.height)).map {
        [$0.x, Double(im.height) - $0.y]
      }
    }
    add("left", m.leftEye)
    add("right", m.rightEye)
    add("lip", m.outerLips)
    add("mouth", m.innerLips)
    add("edge", m.faceContour)
    add("ridge", m.noseCrest)
    add("nose", m.nose)
    add("lb", m.leftEyebrow)
    add("rb", m.rightEyebrow)
    add("lp", m.leftPupil)
    add("rp", m.rightPupil)
    record["info"] = [[Double(im.width), Double(im.height), f.yaw?.doubleValue ?? 0]]
    let w = im.width
    let h = im.height
    let ctx = CGContext(
      data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(im, in: CGRect(x: 0, y: 0, width: w, height: h))
    let pixels = ctx.data!.assumingMemoryBound(to: UInt8.self)
    func rgb(_ x: Int, _ y: Int) -> SIMD3<Double> {
      let k = 4 * (min(h - 1, max(y, 0)) * w + min(w - 1, max(x, 0)))
      return SIMD3(Double(pixels[k]), Double(pixels[k + 1]), Double(pixels[k + 2]))
    }
    if file.contains("-Side.") {
      var trace = [Double]()
      for y in 0..<h {
        var l = 0.0
        for x in 1..<w * 2 / 3 {
          let c = rgb(x, y)
          if c.x - c.z > 18 && c.x - c.y > 6 && c.x > 78 && rgb(x + 2, y).x - rgb(x + 2, y).z > 17 {
            l = Double(x)
            break
          }
        }
        trace.append(l)
      }
      record["trace"] = [trace]
    }
    print(url.lastPathComponent, record["info"]!)
    try JSONEncoder().encode(record).write(
      to: URL(
        fileURLWithPath: CommandLine.arguments[1] + "/"
          + url.deletingPathExtension().lastPathComponent + ".json"))
  }
}
