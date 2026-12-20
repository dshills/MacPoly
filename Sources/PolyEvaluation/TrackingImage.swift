import Foundation
import PolyCore
import simd

/// Reacquire against a fixed template to avoid accumulating per-frame drift.
/// Correlation is invariant to a global offset and positive exposure gain.
public struct TrackingImage: Sendable {
    public let width: Int
    public let height: Int
    public let luma: [Float]

    public init(width: Int, height: Int, luma: [Float]) throws {
        guard (8...16384).contains(width), (8...16384).contains(height), width * height == luma.count,
              luma.allSatisfy(\.isFinite) else { throw TrackingError("Invalid tracking image.") }
        self.width = width
        self.height = height
        self.luma = luma
    }

    public func match(template: TrackingImage, at reference: SIMD2<Double>, near prediction: SIMD2<Double>,
                      frame: Int, radius: Int = 5, search: Int = 8, threshold: Double = 0.72) throws -> MarkerSample? {
        guard template.width == width, template.height == height, (2...32).contains(radius), (1...96).contains(search),
              (0...1).contains(threshold), simd_length_squared(reference) <= 1e12,
              simd_length_squared(prediction) <= 1e12 else { throw TrackingError("Check the tracking patch and search window.") }
        let rx = Int(floor(reference.x)), ry = Int(floor(reference.y))
        guard rx >= radius, ry >= radius, rx < width-radius, ry < height-radius else { return nil }
        let side = radius * 2 + 1
        var patch = [Double]()
        patch.reserveCapacity(side*side)
        var mean = 0.0
        for y in (ry-radius)...(ry+radius) {
            for x in (rx-radius)...(rx+radius) {
                let p = Double(template.luma[y*width+x])
                mean += p
                patch.append(p)
            }
        }
        mean /= Double(patch.count)
        var norm = 0.0
        for i in patch.indices { patch[i] -= mean; norm += patch[i] * patch[i] }
        guard norm > 1e-14 else { return nil }
        func score(_ x: Int, _ y: Int) -> Double {
            guard x >= radius, y >= radius, x < width-radius, y < height-radius else { return -1 }
            var sum = 0.0, squares = 0.0, dot = 0.0
            var index = 0
            for j in (y-radius)...(y+radius) {
                let start = j * width + x - radius
                for k in 0..<side {
                    let p = Double(luma[start+k])
                    sum += p
                    squares += p*p
                    dot += patch[index]*p
                    index += 1
                }
            }
            let variance = squares - sum * sum / Double(patch.count)
            return variance > 1e-14 ? min(1,dot / sqrt(norm * variance)) : -1
        }
        let centerX = Int(floor(prediction.x)), centerY = Int(floor(prediction.y))
        var best = -1.0, runnerUp = -1.0
        var bx = centerX, by = centerY
        let diameter = 2*search+1
        var scores = [Double]()
        scores.reserveCapacity(diameter*diameter)
        for y in centerY-search...centerY+search {
            try Task.checkCancellation()
            for x in centerX-search...centerX+search {
                let value = score(x,y)
                scores.append(value)
                if value > best { best = value; bx = x; by = y }
            }
        }
        guard best >= threshold else { return nil }
        for (i,value) in scores.enumerated() {
            let dx = centerX-search+i%diameter-bx, dy = centerY-search+i/diameter-by
            if dx*dx+dy*dy > 4 { runnerUp = max(runnerUp,value) }
        }
        guard best - runnerUp >= 0.012 else { return nil }
        func subpixel(_ left: Double, _ right: Double) -> Double {
            let curvature = 2*best - left - right
            guard curvature > 1e-8, left > -1, right > -1 else { return 0 }
            return max(-0.5,min(0.5,0.5*(right-left)/curvature))
        }
        let dx = subpixel(score(bx-1,by),score(bx+1,by))
        let dy = subpixel(score(bx,by-1),score(bx,by+1))
        let pixel = reference + SIMD2(Double(bx-rx)+dx,Double(by-ry)+dy)
        return MarkerSample(frame:frame,pixel:pixel,confidence:best)
    }

    /// Replace automatically detected samples on this frame. Missing and
    /// ambiguous observations remain absent. Short gaps can be reacquired.
    @discardableResult
    public func track(_ project: inout TrackingProject, template: TrackingImage, reference: Int, frame: Int,
                      radius: Int = 5, search: Int = 8, threshold: Double = 0.72) throws -> Int {
        guard frame > reference, reference >= 0, frame <= 10_000_000, width == project.camera.width,
              height == project.camera.height else { throw TrackingError("Choose a frame after the reference on the same plate.") }
        var matched = 0
        for i in project.markers.indices where project.markers[i].enabled {
            guard let seed = project.markers[i].sample(at:reference) else { continue }
            let marker = project.markers[i]
            guard let prior = marker.samples.last(where:{ $0.frame < frame }), frame - prior.frame <= 8 else { continue }
            var expected = prior.pixel
            if let previous = marker.sample(at:prior.frame-1) {
                expected += (prior.pixel-previous.pixel) * Double(frame-prior.frame)
            }
            let found = try match(template:template,at:seed.pixel,near:expected,frame:frame,
                                  radius:radius,search:search,threshold:threshold)
            if let found {
                project.markers[i].put(found)
                matched += 1
            } else if marker.sample(at:frame) != nil {
                project.markers[i].samples.removeAll { $0.frame == frame }
            }
        }
        return matched
    }
}
