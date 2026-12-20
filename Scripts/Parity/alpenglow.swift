// Alpenglow Express. Two vector passes and an advected, separately baked gas field.
import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyMetal
import PolyJobs

@main enum Express {
    static func main() throws {
        let out = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let count = Int(CommandLine.arguments[2])!
        let first = count == 1 ? 27 : 0
        func url(_ path:String) -> URL { out.appendingPathComponent(path) }
        let sky = try DrawingVectors.readSVG(url("Valley.svg"))
        var train = try DrawingVectors.readSVG(url("Express.svg"))
        precondition(count == 1 || count == 48)
        train.end = 47
        for i in train.layers.indices {
            let name = train.layers[i].name
            if name == "Trestle" {
                // The camera follows the engine. Rail travel equals the circumference
                // of the 59-pixel driver once per 24 frames.
                let travel = Double(train.end) * 2 * Double.pi * 59 / 24
                var last = train.layers[i].exposures[0]
                train.layers[i].exposures[0].interpolation = .linear
                last.frame = train.end
                for j in last.strokes.indices {
                    for k in last.strokes[j].points.indices {
                        last.strokes[j].points[k].position.x += travel
                    }
                }
                train.layers[i].exposures.append(last)
                continue
            }
            guard name == "Wheels" || name == "Drive" else { continue }
            let rest = train.layers[i].exposures[0].strokes
            let centers = [452.0,567.0,682.0]
            train.layers[i].exposures = (0...train.end).map { frame in
                let a = -Double.pi * Double(frame)/12
                var pose = rest
                for j in pose.indices {
                    let x = centers[min(2,j/13)]
                    for k in pose[j].points.indices {
                        let p = rest[j].points[k].position
                        let u = p.x-x, v = p.y-486
                        if name == "Wheels" {
                            pose[j].points[k].position = [x+cos(a)*u-sin(a)*v,486+sin(a)*u+cos(a)*v,0]
                        } else {
                            pose[j].points[k].position += [-sin(a)*24,(cos(a)-1)*24,0]
                        }
                    }
                }
                return DrawingExposure(frame:frame,interpolation:.linear,strokes:pose)
            }

        }
        try sky.encoded().write(to:url("Valley.mpdraw"))
        try train.encoded().write(to:url("Express.mpdraw"))
        train = try DrawingProject.load(url("Express.mpdraw"))
        print("Imported",sky.layers.count,train.layers.count,"layers")
        try DrawingVectors.pdf(train,frames:[0,6,12,18]).write(to:url("WheelStudy.pdf"))
        try DrawingVectors.svg(train,frame:12).write(to:url("Turn.svg"))
        var settings = FluidSettings.plume(resolution:32)
        settings.source = .init(center:[0.282,0.52,0.5],radius:0.052,rate:3.6)
        settings.turbulence = 3.9
        settings.buoyancy = 1.25
        settings.burnRate = 0
        settings.seed = 918
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        let solver = try FluidSimulation(settings:settings)
        let cache = try SimulationCache(directory:url("Plume"))
        let noise = GasDetailSettings(factor:3,strength:1.4,wavelength:2.8,renewal:2.4,seed:730)
        try encoder.encode(settings).write(to:url("Steam.json"))
        try encoder.encode(noise).write(to:url("Noise.json"))
        let detail = try GasDetailBake(base:cache,fluid:solver,settings:noise)
        let end = first+count-1
        let base = try cache.bake(solver,through:end)
        let baked = try detail.bake(through:end)
        print("Computed base and detail frames",base.statistics.computedFrames,baked.statistics.computedFrames)
        func doubled(_ input:DrawingProject) -> DrawingProject {
            var output = input
            output.width *= 2
            output.height *= 2
            for i in output.materials.indices { output.materials[i].width *= 2 }
            for i in output.layers.indices {
                for j in output.layers[i].exposures.indices {
                    var strokes = output.layers[i].exposures[j].strokes
                    for k in strokes.indices {
                        for m in strokes[k].points.indices { strokes[k].points[m].position *= 2 }
                    }
                    output.layers[i].exposures[j].strokes = strokes
                }
            }
            return output
        }
        let backdrop = try DrawingRenderer.render(doubled(sky),frame:0)
        let foreground = doubled(train)
        func read(_ film:LinearFilm, _ id:String) throws -> [Float] {
            guard case .float(let values) = film.channels["ViewLayer.Combined."+id] else {
                throw DrawingError("Missing floating-point color plane.")
            }
            return values
        }
        let w = sky.width, h = sky.height
        var frames = [URL]()
        for i in first...end {
            try autoreleasepool {
                let steam = try detail.read(frame:i).volume().preview(width:w,height:h)
                let alpha = try read(steam,"A")
                var plate = backdrop
                // The light catching the moving mist warms toward the horizon.
                for (key,color) in [("R",Float(1)),("G",0.83),("B",0.68)] {
                    var values = try read(backdrop,key)
                    for j in values.indices {
                        let scaledRow = j/(2*w)
                        let source = (scaledRow/2)*w+(j%(2*w))/2
                        let a = min(0.96,alpha[source]*1.24)
                        values[j] = values[j]*(1-a)+color*a
                    }
                    plate.channels["ViewLayer.Combined."+key] = .float(values)
                }
                let high = try DrawingRenderer.render(foreground,frame:i,plate:plate)
                var combined = LinearFilm(width:w,height:h)
                for key in ["R","G","B","A"] {
                    let source = try read(high,key)
                    var plane = [Float](repeating:0,count:w*h)
                    for j in plane.indices {
                        let top = (j/w)*4*w + (j%w)*2, bottom = top + 2*w
                        plane[j] = (source[top]+source[top+1]+source[bottom]+source[bottom+1])*0.25
                    }
                    combined.channels["ViewLayer.Combined."+key] = .float(plane)
                }
                let frame = url(String(format:"Express-%04d.png",i))
                try CompositeIO.write(combined,to:frame)
                frames.append(frame)
            }
        }
        if frames.count > 1 {
            let output = try MovieEncoder.encodeFrames(frames,request:.init(outputURL:url("Express.mp4"),
                format:.mp4H264,width:w,height:h,fps:24))
            print(output.frameCount,"frames",output.sha256)
        }
    }
}
