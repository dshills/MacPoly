// Compare renders in sRGB. The paired center crop stays at native resolution.
import CoreGraphics
import Foundation
import ImageIO

enum ProofError: Error { case imageRead, sizeChanged, output }
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let flags = CGImageAlphaInfo.premultipliedLast.rawValue
func load(_ file: String) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw ProofError.imageRead }
    return image
}
func bitmap(_ w: Int, _ h: Int) throws -> CGContext {
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: w * 4, space: space, bitmapInfo: flags) else { throw ProofError.output }
    return ctx
}
let args = CommandLine.arguments
let images = try [load(args[1]), load(args[2])]
let w = images[0].width, h = images[0].height
let detail = min(512, w / 2, h)
let strip = try bitmap(detail * 2 + 2, detail)
var pixels = [[UInt8]]()
for (i, image) in images.enumerated() {
    guard image.width == w && image.height == h else { throw ProofError.sizeChanged }
    let ctx = try bitmap(w, h)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let data = ctx.data, let crop = image.cropping(to: CGRect(x: (w-detail)/2, y: (h-detail)/2,
                                                                 width: detail, height: detail)) else { throw ProofError.imageRead }
    pixels.append(Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w*h*4)))
    strip.draw(crop, in: CGRect(x: i * (detail + 2), y: 0, width: detail, height: detail))
}
guard let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[3]) as CFURL, "public.png" as CFString, 1, nil),
      let proof = strip.makeImage() else { throw ProofError.output }
CGImageDestinationAddImage(dest, proof, nil)
guard CGImageDestinationFinalize(dest) else { throw ProofError.output }
var error = 0.0, square = 0.0, changed = 0
for i in stride(from: 0, to: w*h*4, by: 4) {
    var worst = 0
    for c in 0..<3 {
        let delta = abs(Int(pixels[0][i+c]) - Int(pixels[1][i+c]))
        error += Double(delta)
        square += Double(delta*delta)
        worst = max(worst, delta)
    }
    if worst > 10 { changed += 1 }
}
let n = Double(w*h*3)
let metrics = ["similarity": 1 - error / (n*255), "rmse": sqrt(square / n), "fractionOver10": Double(changed)/Double(w*h)]
print(String(decoding: try JSONSerialization.data(withJSONObject: metrics, options: .sortedKeys), as: UTF8.self))
