import Foundation
import PolyCore
import PolyEvaluation
import simd

public extension FigureReference {
    /// Use either side of a frontal subject. Mark one hair tip and/or one
    /// outer bottom corner of a skirt, in upright top-left image coordinates.
    func wardrobe(hairTip: SIMD2<Double>? = nil, hem: SIMD2<Double>? = nil,
                  curl: Double = 0) throws -> NewFigure.Wardrobe {
        try measuringWardrobe(hairTip: hairTip, hem: hem, curl: curl, sampleColor: color(at:))
    }

    internal func measuringWardrobe(hairTip: SIMD2<Double>?, hem: SIMD2<Double>?, curl: Double,
                                    sampleColor: (SIMD2<Double>) -> SIMD3<Double>?) throws -> NewFigure.Wardrobe {
        guard let left = marks[.leftEye], let right = marks[.rightEye],
              let neck = marks[.neck], let hips = marks[.hips] else {
            throw PolyCoreError.invalidOperation("Use a front view with the eyes, shoulders and hips visible.")
        }
        func point(_ p: SIMD2<Double>) -> Bool { (0...1).contains(p.x) && (0...1).contains(p.y) }
        var locks: SIMD2<Double>?, skirt: SIMD2<Double>?
        var swatches = [CharacterBody.Part: SIMD3<Double>]()
        func sample(_ part: CharacterBody.Part, _ point: SIMD2<Double>, toward center: SIMD2<Double>) {
            // Move slightly inward to avoid antialiased boundaries. Use the
            // middle sample of each channel so a stitch cannot set the dye.
            // Avoid letting a button strip, zipper or center seam dye the shirt.
            let offset = 0.032 * span / aspect
            let columns: [Double] = part == .top ? [-offset, 0, offset] : [0]
            var values = [SIMD3<Double>]()
            for dx in columns {
                for t in [0.025, 0.05, 0.075, 0.10, 0.125] {
                    let p = point + (center - point) * t + SIMD2(dx,0)
                    if (0...1).contains(p.x), let value = sampleColor(p) { values.append(value) }
                }
            }
            if !values.isEmpty {
                func median(_ channel: Int) -> Double { values.map { $0[channel] }.sorted()[values.count / 2] }
                swatches[part] = [median(0), median(1), median(2)]
            }
        }
        if let hairTip {
            let eyes = (left + right) * 0.5
            let side = abs(hairTip.x - eyes.x) * aspect
            guard point(hairTip), hairTip.y > eyes.y, hairTip.y < sole, side > 0.012 * span else {
                throw PolyCoreError.invalidOperation("Move Hair below the eyes and away from the middle of the face.")
            }
            locks = SIMD2(side, hairTip.y - eyes.y) / (span * head)
            sample(.hair, hairTip, toward: eyes)
        }
        if let hem {
            let side = abs(hem.x - hips.x) * aspect
            guard point(hem), hem.y > hips.y, hem.y < sole, side > 0.05 * span else {
                throw PolyCoreError.invalidOperation("Move Hem to an outer corner between hips and feet.")
            }
            skirt = SIMD2(side, sole - hem.y) / span
            sample(.bottom, hem, toward: hips)
            sample(.top, neck * 0.45 + hips * 0.55, toward: neck)
        }
        return try NewFigure.Wardrobe(hairTip: hairTip, locks: locks, hem: hem, skirt: skirt, colors: swatches, curl: curl)
    }
}
