"""Offline, full-scale review of actual post-skin software renders and signed patch integrals."""
import base64
import csv
import json
from html import escape
import math
import sys
from pathlib import Path


def review(folder, dest, title):
    with (folder / "volume.csv").open() as f:
        rows = [{key: float(v) for key, v in row.items()} for row in csv.DictReader(f)]
    if not rows or not all(math.isfinite(v) for r in rows for v in r.values()):
        raise ValueError("Need a finite, non-empty frame report")
    for row in rows:
        i = int(row["frame"])
        for k in range(2):
            file = folder / f"{k}-{i}.png"
            row[str(k)] = base64.b64encode(file.read_bytes()).decode()
    template = """<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>MacPoly · STUDY</title>
<style>
:root{color-scheme:dark;font:16px system-ui;background:#101924;color:#f0f4f8}
*{box-sizing:border-box}body{max-width:900px;padding:20px;margin:auto}
header,.controls,.pair,.readout{display:flex;align-items:center;gap:12px}
header,.controls{justify-content:space-between;flex-wrap:wrap}
small{font-size:12px;letter-spacing:2px;text-transform:uppercase;color:#80ddcb;font-weight:700}
h1{font-size:clamp(23px,4vw,33px);margin:6px 0 12px}
figure{position:relative;flex:1;min-width:0;margin:0;background:#daebee;border-radius:14px;overflow:hidden}
img,canvas{display:block;width:100%}#overlay{position:absolute;inset:0}
figcaption{position:absolute;left:7px;top:7px;background:#101924ed;border-radius:15px;padding:5px 10px;font-size:13px}
.readout{margin:10px 0;align-items:stretch;flex-wrap:wrap;gap:3px}
.readout div{flex:1;min-width:120px;background:#203043;padding:10px;font-size:13px;color:#b8c6d4}
b{display:block;font-size:20px;color:white;font-variant-numeric:tabular-nums}
#bone{color:#ffba86}#cage{color:#80ddcb}
button{background:#2d4057;border:0;border-radius:8px;font:inherit;padding:8px 12px;cursor:pointer}
button[aria-pressed=true],#play{background:#80ddcb;color:#102336}
.controls{margin:8px 0;gap:8px}input{flex:1;min-width:85px;accent-color:#80ddcb}
p{line-height:1.45;font-size:14px;color:#c3ceda}svg{width:100%;display:block;background:#182739;border-radius:8px;cursor:pointer}
</style>
<header><small>MacPoly · M9 / Prototype</small><span id="frame"></span></header>
<h1>STUDY</h1>
<div class="pair"><figure><img id="before" alt="Original posed model"><figcaption>Bones</figcaption></figure>
<figure><img id="after" alt="Corrected posed model"><canvas width="420" height="512" id="overlay"></canvas><figcaption>Local cage</figcaption></figure></div>
<div class="controls"><button id="play">Play</button><input id="slider" aria-label="Frame" type="range" min="0">
<button id="peak">Peak</button><button id="mark" aria-pressed="false">Highlight changes</button></div>
<div class="readout"><div>Bone Δ<b id="bone"></b></div><div>Cage Δ<b id="cage"></b></div>
<div>Correction<b id="shift"></b></div><div>Rim drift<b id="rim"></b></div></div>
<svg viewBox="0 0 800 112" id="chart" role="img" aria-label="Absolute volume change over time"></svg>
<p id="summary"></p>
<p>Both panels use the same pose and camera. Each Δ measures signed volume change relative to motion off at that frame.
The graph compares absolute changes in the surface patch. Coral marks pixels that differ. Movement is shown at its original scale.
This research preview applies a correction after skinning. Scene and GLB delivery are disabled.</p>
<script>
const rows=DATA, $=id=>document.getElementById(id), slider=$('slider')
const end=rows.length-1,peak=rows.reduce((p,r,i)=>Math.abs(r.boneML)>Math.abs(rows[p].boneML)?i:p,0)
const max=k=>Math.max(...rows.map(r=>Math.abs(r[k]))), hi=Math.max(.001,max('boneML'),max('cageML'))
const x=i=>10+780*i/Math.max(1,end), y=v=>100-90*Math.abs(v)/hi
function curve(k,color){return '<polyline fill="none" stroke-width="3" stroke="'+color+'" points="'+rows.map((r,i)=>x(i)+','+y(r[k])).join(' ')+'"/>'}
$('chart').innerHTML=curve('boneML','#ffba86')+curve('cageML','#80ddcb')+'<path id="pointer" stroke="white" stroke-width="2"/>'
$('summary').textContent='Peak absolute change across '+rows.length+' samples changed from '+max('boneML').toFixed(2)+' to '+max('cageML').toFixed(2)+' mL. Select a point on the graph to inspect that pose.'
slider.max=end;slider.value=peak
let seq=0, timer=null, mark=false
const ctx=$('overlay').getContext('2d',{willReadFrequently:true})
async function draw(){
 const stamp=++seq,i=+slider.value,r=rows[i],a=$('before'),b=$('after')
 $('frame').textContent='Frame '+r.frame
 $('pointer').setAttribute('d','M'+x(i)+' 5 V106')
 $('bone').textContent=r.boneML.toFixed(2)+' mL'
 $('cage').textContent=r.cageML.toFixed(2)+' mL'
 $('shift').textContent=r.correctionMM.toFixed(2)+' mm'
 $('rim').textContent=r.rimMM.toFixed(3)+' mm'
 ctx.clearRect(0,0,420,512)
 a.src='data:image/png;base64,'+r[0];b.src='data:image/png;base64,'+r[1]
 if(!mark)return
 try{await Promise.all([a.decode(),b.decode()])}catch{return}
 if(stamp!==seq)return
 function pixels(img){ctx.drawImage(img,0,0);return ctx.getImageData(0,0,420,512)}
 const l=pixels(a).data,m=pixels(b),d=m.data
 for(let j=0;j<d.length;j+=4){
   const delta=Math.max(...[0,1,2].map(k=>Math.abs(l[j+k]-d[j+k])))
   d[j]=255;d[j+1]=82;d[j+2]=55;d[j+3]=delta>2?175:0
 }
 ctx.putImageData(m,0,0)
}
function stop(){clearInterval(timer);timer=null;$('play').textContent='Play'}
$('play').onclick=()=>{if(timer){stop();return}$('play').textContent='Pause';timer=setInterval(()=>{slider.value=(+slider.value+1)%rows.length;draw()},105)}
$('peak').onclick=()=>{stop();slider.value=peak;draw()}
$('mark').onclick=()=>{mark=!mark;$('mark').setAttribute('aria-pressed',mark);draw()}
$('chart').onclick=e=>{stop();slider.value=Math.round((800*e.offsetX/$('chart').clientWidth-10)/780*end);draw()}
slider.oninput=()=>{stop();draw()};draw()
</script></html>"""
    dest.write_text(template.replace("STUDY", escape(title)).replace("DATA", json.dumps(rows, separators=(",", ":"))))
    print(dest, len(rows), "frames")


if __name__ == "__main__":
    review(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3])
