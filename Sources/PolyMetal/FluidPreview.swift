import Foundation
import PolyCore
import PolyEvaluation
import simd

public extension FluidState {
    func preview(width: Int, height: Int) throws -> LinearFilm {
        try volume().preview(width: width, height: height)
    }
}

public extension SparseVolume {
    /// Orthographic front preview through the named density, temperature and
    /// flame fields. Integrate emission and extinction into linear premultiplied
    /// RGBA so the result can feed a compositor without a PNG conversion.
    func preview(width: Int, height: Int) throws -> LinearFilm {
        try validate()
        guard (1...4096).contains(width), (1...4096).contains(height) else {
            throw SimulationCacheError("Volume preview dimensions must be 1–4096.")
        }
        let n = resolution
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: n*n*n*16 + width*height*32))
        defer { lease.release() }
        let water = grids["density"]?.units == "fraction"
        let density = try scalar("density")
        let zero = [Float](repeating: 0, count: density.count)
        let heat = grids["temperature"] == nil ? zero : try scalar("temperature")
        let flame = grids["flame"] == nil ? zero : try scalar("flame")
        let pitch = Float(spacing)
        let size = Float(min(width, height))
        let scale = Float(n) / size
        var result = [SIMD4<Float>](repeating: .zero, count: width*height)
        for row in 0..<height {
            try Task.checkCancellation()
            let v = (Float(height-row)-0.5 - (Float(height)-size)*0.5)*scale
            guard v >= 0, v < Float(n) else { continue }
            let y = max(0,v-0.5), y0 = Int(y), y1 = min(n-1,y0+1), fy = y-Float(y0)
            for column in 0..<width {
                let u = (Float(column)+0.5 - (Float(width)-size)*0.5)*scale
                guard u >= 0, u < Float(n) else { continue }
                let x = max(0,u-0.5), x0 = Int(x), x1 = min(n-1,x0+1), fx = x-Float(x0)
                var transmittance: Float = 1
                var color = SIMD3<Float>.zero
                for k in 0..<n {
                    let a = n*(y0+n*k), b = n*(y1+n*k)
                    func sample(_ field: [Float]) -> Float {
                        let lo = field[a+x0]*(1-fx) + field[a+x1]*fx
                        let hi = field[b+x0]*(1-fx) + field[b+x1]*fx
                        return lo*(1-fy) + hi*fy
                    }
                    let d = max(0, sample(density))
                    let burn = max(0,sample(flame))
                    if d == 0 && burn == 0 { continue }
                    let absorb = 1 - expf(-pitch * ((water ? 1.9 : 8) * d + burn))
                    let tint = water ? SIMD3<Float>(0.06,0.37,0.71) : SIMD3<Float>(0.56,0.59,0.63)
                    let light = tint * (0.5 + 0.5*v/Float(n))
                    let emission = SIMD3<Float>(4,1.15,0.12) * (burn*max(0,sample(heat))*0.005)
                    color += (light*absorb + emission*pitch)*transmittance
                    transmittance *= 1-absorb
                    if transmittance < 1e-5 { break }
                }
                result[row*width+column] = SIMD4(color,1-transmittance)
            }
        }
        var film = LinearFilm(width: width, height: height, metadata: [
            "macpoly/workingSpace":"Linear Rec.709", "macpoly/alpha":"premultiplied",
            "macpoly/frame":String(frame), "macpoly/voxelMeters":String(spacing)
        ])
        film.setRGBA("ViewLayer.Combined", result)
        return film
    }
}
