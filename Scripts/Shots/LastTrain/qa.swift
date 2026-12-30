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
        w.loadFileURL(d.appendingPathComponent("Last Train.html"),allowingReadAccessTo:d)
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
        try await check("dismiss();[document.title,selected,back.naturalWidth,...detail.map(n=>$('#'+n).naturalWidth)]")
        try await check("""
        (function(){
            const verify=(ok,name)=>{if(!ok)throw Error('Check failed: '+name)};
            verify(selected==='Midnight'&&detail.every(n=>$('#patch'+n).dataset.source===selected),'Street detail load');
            for(const [i,b] of buttons.entries()){
                b.click();verify(selected===b.dataset.scene&&zoom===1,'button');
                $('#pixels').click();verify(Math.abs(devicePixelRatio*scale-1)<0.001,'actual pixels')
                window.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowLeft'}));
                $('#fit').click();verify(tx===0 && ty===0 && zoom===1,'home')
                verify($('#open').href.endsWith(selected+'.png'),'PNG')
            }
            choose('Midnight')
            view.dispatchEvent(new WheelEvent('wheel',{deltaY:-520,clientX:475,clientY:325,cancelable:true}))
            verify(zoom>3&&tx>0&&ty>0,'cursor zoom')
            pointers.set(128,[10,20]);pointers.set(127,[110,20])
            let prior=zoom;let bounds=view.getBoundingClientRect()
            view.onpointermove({pointerId:127,clientX:bounds.left+bounds.width/2+210,clientY:bounds.top+bounds.height/2+20})
            verify(Math.abs(zoom-2*prior)<.001,'pinch geometry')
            pointers.clear()
            choose('Midnight')
            return 'Camera buttons, fit, 1:1, keyboard, wheel, PNG links, pinch calculation passed'
        })()
        """)
        try await rest(200)
        try await snap("init")
        try await check("adjust(4.85,-5,48);[zoom,tx,ty,document.querySelector('#Umbrella').style.transform]")
        try await snap("centre")
        try await check("choose('Midnight');adjust(4.55,-220,25);[zoom,tx,ty]")
        try await snap("left")
        try await check("buttons[2].click();$('#in').click();[zoom,selected]")
        try await snap("zoom")
        try await check("$('#fit').click();buttons[3].click();[zoom,selected]")
        w.frame=NSRect(x:0,y:0,width:393,height:852)
        try await rest(380)
        try await check("[back.naturalWidth,document.documentElement.scrollWidth,innerWidth,document.querySelector('nav').getBoundingClientRect().width]")
        try await snap("mobile")
        try await check("buttons[1].click();[selected,zoom]")
        try await snap("wide")
        try await check("[back.naturalWidth,back.naturalHeight]")
    }
}
