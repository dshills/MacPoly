import Foundation
import WebKit
import AppKit

@main
struct Check {
    @MainActor static func main() async throws {
        let fm=FileManager.default
        let folder=URL(fileURLWithPath:fm.currentDirectoryPath)
        let d=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true,relativeTo:folder)
        let _ = NSApplication.shared
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let w=WKWebView(frame:NSRect(x:0,y:0,width:1180,height:850),configuration:config)
        w.loadFileURL(d.appendingPathComponent("Compare.html"),allowingReadAccessTo:d)
        func rest(_ ms:UInt64) async throws {try await Task.sleep(nanoseconds:ms*1000000)}
        func check(_ js:String) async throws {
            let result = try await w.evaluateJavaScript(js)
            print(result ?? "nil")
        }
        func snap(_ s:String) async throws {
            try await rest(520)
            let image=try await w.takeSnapshot(configuration:nil)
            let rep=NSBitmapImageRep(data:image.tiffRepresentation!)!
            try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("qa-"+s+".png"))
        }
        try await rest(1150)
        for _ in 0..<50 {
            if !w.isLoading {break}
            try await rest(200)
        }
        for width in [1180,393] {
            w.frame=NSRect(x:0,y:0,width:width,height:852)
            for i in 0..<6 {
                try await check("nav.children[\(i)].click(); current")
                try await rest(310)
                try await check("""
                (function(){
                 if (!Array.from(document.images).every(el=>el.naturalWidth===({Priya:1280,Umbrella:1600,Supper:1920}[regions[current][0]]))) throw Error("Image size")
                 if (document.documentElement.scrollWidth>innerWidth) throw Error("Viewport")
                 for (const p of [0,100,39]) {
                    bar.value=p
                    bar.dispatchEvent(new Event('input'))
                    if (Math.abs(by("edge").getBoundingClientRect().x-frame.getBoundingClientRect().x-frame.clientWidth*p/100)>1) throw Error("Slide")
                 }
                 return 'ok'
                })()
                """)
                if i==0 || i==2 {try await snap("compare-\(width)-\(i)")}
            }
        }
    }
}
