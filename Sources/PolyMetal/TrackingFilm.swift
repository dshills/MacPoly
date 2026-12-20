import Foundation
import PolyCore
import PolyEvaluation
import simd

public extension TrackingImage {
    init(film: LinearFilm) throws {
        let area = FilmRegion(x:0,y:0,width:film.width,height:film.height)
        let source = try CompositePlanes(film,.init("Plate")).tile(area)
        let luma = source.pixels.map { $0.x * 0.2126 + $0.y * 0.7152 + $0.z * 0.0722 }
        try self.init(width:film.width,height:film.height,luma:luma)
    }
}

/// Distorted camera plate is the common drawing, tracking and compositing
/// domain. The scene camera renders a centered rectilinear intermediate.
public enum TrackingFilm {
    private typealias Pixel = SIMD4<Float>
    private typealias Point = SIMD2<Double>

    public static func stabilize(_ film: LinearFilm, warp: TrackingWarp) throws -> LinearFilm {
        try resample(film,camera:warp.lens) { try warp.map($0) }
    }

    public static func rectify(_ plate: LinearFilm, camera: TrackingCamera) throws -> LinearFilm {
        try resample(plate,camera:camera) { camera.distorted(($0 - camera.center)/camera.focal) }
    }

    public static func distortRender(_ rectilinear: LinearFilm, camera: TrackingCamera) throws -> LinearFilm {
        try resample(rectilinear,camera:camera) { camera.center + camera.focal * (try camera.normalized($0)) }
    }

    private static func resample(_ source: LinearFilm, camera: TrackingCamera,
                                 coordinate: (Point) throws -> Point) throws -> LinearFilm {
        try camera.validate()
        let w = camera.width, h = camera.height
        guard w == source.width, h == source.height else { throw TrackingError("Match the film and plate dimensions.") }
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes:w*h*48))
        defer { lease.release() }
        let tile = try CompositePlanes(source,.init("Plate")).tile(.init(x:0,y:0,width:w,height:h))
        func pixel(_ x: Int, _ y: Int) -> Pixel {
            x >= 0 && y >= 0 && x < w && y < h ? tile.pixels[y*w+x] : .zero
        }
        var result = [Pixel](repeating:.zero,count:w*h)
        for y in 0..<h {
            try Task.checkCancellation()
            for x in 0..<w {
                let q = try coordinate([Double(x)+0.5,Double(y)+0.5]) - 0.5
                guard q.x > -1, q.y > -1, q.x < Double(w), q.y < Double(h) else { continue }
                let i = Int(floor(q.x)), j = Int(floor(q.y))
                let dx = Float(q.x-Double(i)), dy = Float(q.y-Double(j))
                let a = pixel(i,j)*(1-dx) + pixel(i+1,j)*dx
                let b = pixel(i,j+1)*(1-dx) + pixel(i+1,j+1)*dx
                result[y*w+x] = a*(1-dy) + b*dy
            }
        }
        return CompositeIO.film(width:w,height:h,pixels:result)
    }

    public static func matte(_ project: TrackingProject, frame: Int) throws -> LinearFilm {
        try project.validate()
        let w = project.camera.width, h = project.camera.height
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes:w*h*20))
        defer { lease.release() }
        var mask = [Float](repeating:0,count:w*h)
        for entry in project.masks {
            let shape = try entry.evaluated(in:project,frame:frame)
            let vertices = shape.vertices
            var lo = Point(Double(w),Double(h)), hi = Point.zero
            for point in vertices {
                guard simd_length_squared(point) <= 1e18 else { throw TrackingError("Mask warp exceeded the plate bounds.") }
                lo = simd_min(lo,point)
                hi = simd_max(hi,point)
            }
            let feather = max(shape.feather,0.5)
            let x0 = max(0,Int(floor(lo.x-feather))), x1 = min(w,Int(ceil(hi.x+feather)))
            let y0 = max(0,Int(floor(lo.y-feather))), y1 = min(h,Int(ceil(hi.y+feather)))
            guard x0 < x1, y0 < y1 else { continue }
            for y in y0..<y1 {
                try Task.checkCancellation()
                for x in x0..<x1 {
                    let p = Point(Double(x)+0.5,Double(y)+0.5)
                    var previous = vertices[vertices.count-1]
                    var inside = false
                    var distance = Double.infinity
                    for current in vertices {
                        let d = current - previous
                        if (current.y > p.y) != (previous.y > p.y),
                           p.x < previous.x + d.x*(p.y-previous.y)/d.y { inside.toggle() }
                        let t = min(1,max(0,simd_dot(p-previous,d)/max(1e-16,simd_length_squared(d))))
                        distance = min(distance,simd_distance_squared(p,previous+d*t))
                        previous = current
                    }
                    let signed = inside ? sqrt(distance) : -sqrt(distance)
                    let alpha = Float(shape.opacity * min(1,max(0,0.5+signed/(2*feather))))
                    mask[y*w+x] = max(mask[y*w+x],alpha)
                }
            }
        }
        var result = LinearFilm(width:w,height:h,metadata:["macpoly/alpha":"premultiplied","macpoly/workingSpace":"Linear Rec.709"])
        for lane in ["R","G","B","A"] { result.channels["ViewLayer.Combined." + lane] = .float(mask) }
        result.channels["ViewLayer.Mask.Z"] = .float(mask)
        return result
    }
}
