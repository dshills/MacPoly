import CoreML
import Foundation
import ImageIO
import Vision
import simd

for path in CommandLine.arguments.dropFirst() {
  let u = URL(fileURLWithPath: path)
  guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
    let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
  else { throw CocoaError(.fileReadCorruptFile) }
  let req = VNDetectFaceLandmarksRequest()
  for (stage, devices) in try req.supportedComputeStageDevices {
    guard
      let cpu = devices.first(where: {
        if case .cpu = $0 { return true }
        return false
      })
    else {
      throw CocoaError(.featureUnsupported)
    }
    req.setComputeDevice(cpu, for: stage)
  }
  try VNImageRequestHandler(cgImage: image).perform([req])
  guard let f = req.results?.first, let l = f.landmarks else {
    throw CocoaError(.fileReadCorruptFile)
  }
  func pts(_ region: VNFaceLandmarkRegion2D?) -> [[Double]] {
    (region?.pointsInImage(imageSize: CGSize(width: image.width, height: image.height)) ?? []).map {
      [Double($0.x), Double(image.height) - Double($0.y)]
    }
  }
  let marks: [String: [[Double]]] = [
    "lp": pts(l.leftPupil), "rp": pts(l.rightPupil), "brow": pts(l.leftEyebrow) + pts(l.rightEyebrow), "left": pts(l.leftEye), "right": pts(l.rightEye),
  ]
  print(path + " " + String(decoding: try JSONEncoder().encode(marks), as: UTF8.self))
}
