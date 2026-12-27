import Foundation
import PolyCore
import PolyEvaluation

// Offline replay of evaluated parent and child channels. The browser interpolates no physics.
var scene = DocumentSnapshot.makeEmpty()
let rig = SkeletonResource.makeTwoBoneRig(upperLength: 0.1, lowerLength: 0.08)
scene.skeletons[rig.id] = rig
let points: [(Double, Double)] = [(0,0), (0.5,0), (1,0.18), (2,0.18), (2.5,0), (3.5,0)]
let keys = points.map { Keyframe(tick: TimeClock.secondsToTicks($0.0), value: .vec3([$0.1,0,0]), interpolation: .linear) }
let clip = AnimationClip(name: "Stop", fps: 60, endFrame: 210, tracks: [
    AnimationTrack(target: .jointTranslation(rig.id, rig.joints[0].id), keyframes: keys)])
scene.clips[clip.id] = clip
let tip = rig.joints[2].id
var rows = [[Double]]()
for support in [0.0, 0.5, 1.0] {
    var settings = DynamicBone()
    settings.support = support
    let motion = try DynamicMotion(scene: scene, rigID: rig.id, clipID: clip.id, controls: [.init(tip, settings: settings)])
    let command = try motion.baked(in: scene)
    let bake = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    var offsets = [Double]()
    for i in 0...420 {
        let tick = TimeClock.secondsToTicks(Double(i) / 120)
        let pose = AnimationEvaluator.evaluate(snapshot: bake, clipID: bake.renderSettings.activeClipID, tick: tick)
        if rows.isEmpty && support == 0 { rows.append([]) }
        if support == 0 { rows[0].append(1000 * (pose.jointTranslations[rig.joints[0].id]?.x ?? 0)) }
        guard let offset = pose.jointTranslations[tip] else { fatalError("Missing baked position") }
        offsets.append(offset.x * 1000)
    }
    rows.append(offsets)
}
let json = String(decoding: try JSONEncoder().encode(rows), as: UTF8.self)
print("""
<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>MacPoly · Dynamic bone study</title>
<style>
*{box-sizing:border-box}body{background:#10161e;color:#f6f6f4;font:16px system-ui;margin:0 auto;max-width:960px;padding:4vw}
main{background:#18222d;border:1px solid #344554;padding:4%;border-radius:16px}
h1{font-size:clamp(25px,4.5vw,40px);letter-spacing:-.04em;margin:10px 0}p{color:#b9c8d4;line-height:1.5}b{font-size:12px;letter-spacing:.18em;color:#79dec5}canvas{width:100%;display:block}button,select{padding:9px 13px;border-radius:8px;background:#293946;color:white;font:inherit;border:1px solid #526370}button{cursor:pointer}nav{display:flex;gap:12px;flex-wrap:wrap;align-items:center}input{width:100%;accent-color:#7cdac9}output{font-variant-numeric:tabular-nums;color:#ffbf70;font-weight:bold}small{color:#a4b9c8}
</style>
<b>MACPOLY　/　MOTION STUDY 01</b><h1>What happens at a sudden stop?</h1>
<p>The parent travels 180 mm, stops, then returns. The child follows on a damped spring. Watch the orange point cross the dashed rest line and settle.</p>
<main><nav><button id="toggle">Pause</button><button id="stopAt">First stop</button>
<select id="speed" aria-label="Speed"><option value="1">Real time</option><option value=".25">Quarter speed</option></select>
<select id="support" aria-label="Support"><option value="1">Free</option><option value="2">50% support</option><option value="3">Fixed</option></select></nav>
<canvas id="view" width="1500" height="760"></canvas>
<input id="time" type="range" min="0" max="420" value="0" aria-label="Sample">
<nav><output id="reading"></output><small id="peak"></small></nav></main>
<p>Recorded from a MacPoly animation bake. Each setting replays 421 measured samples. The drawing shows the last two joints at the same scale in both axes. The lower graph magnifies the horizontal offset.</p>
<script>
const rows=\(json), c=view.getContext("2d")
c.scale(2,2)
let t=0,playing=true,last=performance.now()
function line(a,b,d,e,color,w=1){c.beginPath();c.moveTo(a,b);c.lineTo(d,e);c.strokeStyle=color;c.lineWidth=w;c.stroke()}
function dot(x,y,r,color){c.beginPath();c.arc(x,y,r,0,2*Math.PI);c.fillStyle=color;c.fill()}
function label(s,x,y,col='#aec0cd'){c.fillStyle=col;c.font='16px system-ui';c.fillText(s,x,y)}
const amber='#ffbf70',green='#79dec5'
function draw(){
 const i=Math.round(t),data=rows[+support.value],x=150+rows[0][i]*2.5,u=x+data[i]*2.5
 c.clearRect(0,0,750,380)
 for(let j=0;j<10;j++)line(150+j*50,27,150+j*50,248,'#253744')
 line(80,36,670,36,'#435566',4);c.setLineDash([5,5]);line(x,36,x,235,'#d5e7e2',2);c.setLineDash([])
 line(x,36,u,236,'#71929b',7);dot(x,36,11,green);dot(u,236,15,amber)
 label('Parent',x+20,28,green);label('Child',u+23,233,amber)
 line(35,319,715,319,'#516572');label('Offset',35,282)
 for(let j=1;j<=420;j++)line(35+(j-1)*680/420,319-data[j-1]*5,35+j*680/420,319-data[j]*5,j<=i?amber:'#718497',2)
 const cursor=35+i*680/420;line(cursor,265,cursor,372,green);dot(cursor,319-data[i]*5,5,green)
 reading.textContent=(i/120).toFixed(2)+' s　'+data[i].toFixed(2)+' mm'
 peak.textContent='Peak '+Math.max(...data.map(Math.abs)).toFixed(2)+' mm';time.value=i
}
function play(p){playing=p;toggle.textContent=p?'Pause':'Play'}
toggle.onclick=()=>play(!playing);stopAt.onclick=()=>{play(false);t=120;draw()}
time.oninput=()=>{play(false);t=+time.value;draw()};support.onchange=draw
function step(now){if(playing){t=(t+Math.min(100,now-last)*.12*(+speed.value))%420;draw()}last=now;requestAnimationFrame(step)}
draw();requestAnimationFrame(step)
</script></html>
""")
