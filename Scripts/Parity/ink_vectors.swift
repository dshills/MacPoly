import Foundation
import PolyCore
import PolyExchange

private func ink(_ name: String, _ r: Int, _ g: Int, _ b: Int, _ width: Double) -> DrawingMaterial {
    func c(_ x: Int) -> Float { ColorService.sRGBToLinear(Float(x)/255) }
    return DrawingMaterial(name:name, color:[c(r),c(g),c(b),1], width:width)
}

@main enum InkProbe {
    static func main() throws {
        let mode = CommandLine.arguments[1]
        let out = URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
        func url(_ name: String) -> URL { out.appendingPathComponent(name) }
        func emit(_ payload: Data, _ name: String) throws {
            try DrawingVectors.publish(payload,to:url(name))
        }
        if mode == "return" {
            let edited = try DrawingVectors.readSVG(url("blender.svg"))
            try emit(edited.encoded(),"return.mpdraw")
            try emit(DrawingVectors.svg(edited,frame:0),"return.svg")
            return
        }
        var border = ink("Orange",255,85,0,6)
        border.fill = ink("Blue",85,119,153,0).color
        let green = ink("Green",34,204,85,8)
        let panel = DrawingStroke(material:border.id, points:[
            .init([60,30,0]),.init([430,30,0]),.init([430,150,0]),.init([60,150,0])],closed:true)
        var signal = DrawingStroke(material:green.id, points:[
            .init([100,230,0]),.init([130,210,0]),.init([250,275,0]),.init([550,200,0])])
        let start = DrawingExposure(frame:0, interpolation:.linear,strokes:[signal])
        for i in signal.points.indices { signal.points[i].position.y += 60 }
        var drawing = DrawingProject(width:640,height:360,rate:try RationalRate(24),start:0,end:2,layers:[
            DrawingLayer(name:"Panel",exposures:[.init(frame:0,strokes:[panel])]),
            DrawingLayer(name:"Signal",exposures:[start,.init(frame:2,strokes:[signal])])
        ],materials:[border,green])
        try emit(drawing.encoded(),"native.mpdraw")
        drawing = try DrawingProject.load(url("native.mpdraw"))
        try emit(DrawingVectors.svg(drawing,frame:0),"native.svg")
        try emit(DrawingVectors.pdf(drawing,frames:[0,1,2]),"native.pdf")
        drawing.layers[1].exposures[0].strokes[0].points = [
            .init([100,250,0],pressure:0.1),.init([500,250,0],pressure:1)]
        drawing.materials[1].width = 32
        try emit(DrawingVectors.svg(drawing,frame:0),"pressure.svg")
        try emit(DrawingVectors.pdf(drawing,frames:[0]),"pressure.pdf")
    }
}
