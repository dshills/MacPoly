// Q27 held-out probe. Build against PolyCore and PolyEvaluation per
// docs/PARITY_TRACKING.md. The plate generator has its own projection math.
import Foundation
import PolyCore
import PolyEvaluation
import simd

let width = 240, height = 160
let referenceFocal = 210.0
let cx = 120.0, cy = 80.0
let radial = -0.025
let lens = TrackingCamera(width:width,height:height,focal:referenceFocal,radial:[radial,0])
var project = try TrackingProject(camera:lens,rate:RationalRate(24_000,1001),sourceName:"Survey")
let survey: [SIMD3<Double>] = {
    var survey: [SIMD3<Double>] = []
    for j in 0..<4 {
        for i in 0..<5 {
            let depth = 4.0 + 0.4*Double((3*i+j*2)%5)
            let x = Double(i-2)*42*depth/referenceFocal
            let y = (1.5-Double(j))*34*depth/referenceFocal
            survey.append([x,y,-depth])
        }
    }
    return survey
}()
func projected(_ point: SIMD3<Double>, _ frame: Int) -> SIMD2<Double> {
    let t = 2*Double.pi*Double(frame)/240
    let yaw = 0.021*sin(2*t)
    let x = point.x - 0.13*sin(t)
    let y = point.y - 0.085*sin(3*t)
    let z = point.z - 0.055*sin(4*t)
    let depth = -sin(yaw)*x - cos(yaw)*z
    let a = (cos(yaw)*x - sin(yaw)*z)/depth
    let b = -y/depth
    let f = referenceFocal*(1+radial*(a*a+b*b))
    return [cx+f*a,cy+f*b]
}
func image(_ frame: Int) throws -> TrackingImage {
    var pixels = [Float](repeating:0.02,count:width*height)
    for (i,p) in survey.enumerated() {
        if i == 7 && (88...91).contains(frame) { continue }
        let center = projected(p,frame)
        let gain = 0.7 + 0.17*sin(Double(frame)*0.06)
        for y in Int(center.y)-6...Int(center.y)+6 {
            for x in Int(center.x)-6...Int(center.x)+6 {
                let dx = Double(x)+0.5-center.x
                let dy = Double(y)+0.5-center.y
                pixels[y*width+x] += Float(gain * exp(-(dx*dx+dy*dy)/4.5))
            }
        }
    }
    return try TrackingImage(width:width,height:height,luma:pixels)
}
for (index,p) in survey.enumerated() {
    let heldOut = [0,4,15,19].contains(index)
    let marker = TrackingMarker(name:"L\(index)",position:p,heldOut:heldOut,
                                samples:[.init(frame:0,pixel:projected(p,0))])
    project.markers.append(marker)
}
let start = ProcessInfo.processInfo.systemUptime
let first = try image(0)
for frame in 1..<240 {
    let plate = try image(frame)
    try plate.track(&project,template:first,reference:0,frame:frame,radius:5,search:3)
}
let poses = try TrackingSolver.solve(project,frames:0...239)
var errors = [Double]()
for pose in poses {
    for i in [0,4,15,19] {
        let point = survey[i]
        let solved = try lens.project(point,pose:pose.transform)
        errors.append(simd_distance(SIMD2(solved.x,solved.y),projected(point,pose.frame)))
    }
}
errors.sort()
let median = errors[errors.count/2]
let p95 = errors[Int(ceil(Double(errors.count)*0.95))-1]
let hidden = (88...91).allSatisfy { project.markers[7].sample(at:$0) == nil }
let recovered = project.markers[7].sample(at:92) != nil
let coverage = project.markers.reduce(0) { $0 + $1.samples.count }
guard errors.count == 960, median <= 0.5, p95 <= 1.5, hidden, recovered,
      coverage == 20*240-4 else {
    throw TrackingError("Held-out regression failed. median=\(median) p95=\(p95) hidden=\(hidden) recovered=\(recovered) count=\(coverage)")
}
let result: [String:Any] = [
    "frames":poses.count,"heldOutSamples":errors.count,"medianPixels":median,"p95Pixels":p95,
    "worstPixels":errors.last!,"observations":coverage,"occludedSamples":4,
    "reacquired":recovered,"seconds":ProcessInfo.processInfo.systemUptime-start
]
print(String(decoding:try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self))
