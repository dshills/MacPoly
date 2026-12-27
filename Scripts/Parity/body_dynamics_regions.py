"""Make an offline, interactive comparison using the actual software captures."""
import base64
import csv
import json
import sys
from pathlib import Path

folder, output = map(Path, sys.argv[1:3])
with (folder / "surface.csv").open() as file:
    rows = list(csv.DictReader(file))
labels = list(dict.fromkeys(r["case"] for r in rows))
times = sorted({int(r["frame"]) for r in rows})
upper = "abdomenMM" in rows[0]
keys = (["abdomenMM", "waistMM", "armLMM", "armRMM", "topMM", "fixedMM"] if upper
        else ["leftMM", "rightMM", "beltMM", "fixedMM"])
names = (["Abdomen", "Waist", "Left arm", "Right arm", "Top", "Fixed points"] if upper
         else ["Left", "Right", "Belt", "Fixed points"])
series = []
for k, label in enumerate(labels):
    data = []
    for row in rows:
        if row["case"] != label:
            continue
        i = int(row["frame"])
        image = (folder / f"{k}-{i}.png").read_bytes()
        data.append(dict(frame=i, image=base64.b64encode(image).decode(),
                         mm=[float(row[key]) for key in keys]))
    if [d["frame"] for d in data] != times or len(times) < 2:
        raise ValueError("Incomplete capture sequence")
    series.append(data)
peak = max(range(len(times)), key=lambda t: max(series[1][t]["mm"]))
seat = "Seat" in labels
title = "Lift, sit and stand" if seat else "Walking in a skirt" if "--skirt" in sys.argv else "Jump and landing" if "--jump" in sys.argv else "Running stride"
# Distances are read directly from native paired surface evaluations.
html = """<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>MacPoly · TITLE</title>
<style>
*{box-sizing:border-box}body{margin:auto;background:#101922;color:#eef4f9;font:15px system-ui;max-width:820px;padding:20px}
header,.controls,section{display:flex;align-items:center;gap:10px;flex-wrap:wrap}header{justify-content:space-between}
h1{font-size:clamp(24px,5vw,36px);margin:4px 0 12px}small{letter-spacing:2px;color:#73dacc;font-weight:600}
figure{margin:0;flex:1;min-width:0;position:relative;overflow:hidden;background:linear-gradient(#e4eaee,#c5d5dd);border-radius:14px}
figcaption{position:absolute;top:8px;left:8px;background:#101922cf;color:white;font-size:13px;padding:5px 10px;border-radius:18px}
img,canvas{width:100%;display:block}canvas{position:absolute;inset:0;height:100%;pointer-events:none}
button,select{font:inherit;border:0;border-radius:8px;padding:8px 12px;background:#2d404e;color:inherit}
button[aria-pressed=true],#play{background:#86e3d0;color:#09252c}button,select,input{cursor:pointer}
.controls{margin:14px 0}input{flex:1;min-width:70px;accent-color:#84e0cd}
.count{font-variant-numeric:tabular-nums}section.stats{gap:1px;border-radius:12px;background:#40505b;overflow:hidden}
.stats div{background:#20303e;padding:10px;flex:1;min-width:100px;color:#bbcfdf;font-size:13px}
b{display:block;font-size:21px;color:white;font-variant-numeric:tabular-nums}p{line-height:1.55;color:#bbcfdf;font-size:14px}
</style>
<header><small>MACPOLY &nbsp; / &nbsp; MILESTONE</small><span>Studio software preview</span></header>
<h1>TITLE</h1>
<section><figure><img alt="Motion disabled" id="off"><figcaption>Off</figcaption></figure>
<figure><img alt="Selected response" id="on"><canvas width="WIDTH" height="HEIGHT" id="diff"></canvas><figcaption id="caption"></figcaption></figure></section>
<div class="controls"><button id="play">Play</button><input type="range" id="time" min="0" aria-label="Source frame"><span class="count" id="frame"></span></div>
<div class="controls"><select aria-label="Right panel" id="mode"></select><button id="mark" aria-pressed="false">Highlight changes</button><button id="peak">Peak</button></div>
<section class="stats" id="stats"></section>
<p>Each value is the largest movement in millimetres relative to the same pose with REGION motion off. Left and right are the character’s. The highlight shows changed pixels in coral. It does not enlarge the motion. Playback is slowed for inspection.</p>
<p>NOTE</p>
<script>
const series=SERIES, labels=LABELS, peak=PEAK, $=id=>document.getElementById(id)
const time=$('time'),mode=$('mode'),off=$('off'),on=$('on'),diff=$('diff'),ctx=diff.getContext('2d',{willReadFrequently:true})
let loop=null, mark=false, seq=0
time.max=series[0].length-1; time.value=peak
labels.forEach((x,i)=>{if(i)mode.add(new Option(x,i))})
async function draw(){
 let current=++seq,i=+time.value,k=+mode.value,s=series[k][i]
 $('caption').textContent=labels[k]; $('frame').textContent='Frame '+s.frame
 $('stats').innerHTML=s.mm.map((v,j)=>'<div>'+FIELDS[j]+'<b>'+v.toFixed(2)+'</b></div>').join('')
 off.src='data:image/png;base64,'+series[0][i].image;on.src='data:image/png;base64,'+s.image
 ctx.clearRect(0,0,diff.width,diff.height);if(!mark)return
 try{await Promise.all([off.decode(),on.decode()])}catch(e){return}if(current!==seq)return
 function pixels(img){ctx.clearRect(0,0,diff.width,diff.height);ctx.drawImage(img,0,0);return ctx.getImageData(0,0,diff.width,diff.height)}
 const a=pixels(off).data,b=pixels(on),p=b.data
 for(let j=0;j<p.length;j+=4){
  let d=0;for(let n=j;n<j+4;n++)d=Math.max(d,Math.abs(a[n]-p[n]))
  p[j]=255;p[j+1]=76;p[j+2]=40;p[j+3]=Math.min(220,d*14)
 }ctx.putImageData(b,0,0)
}
function stop(){clearInterval(loop);loop=null;$('play').textContent='Play'}
$('play').onclick=()=>{if(loop){stop();return}$('play').textContent='Pause';loop=setInterval(()=>{time.value=(+time.value+1)%series[0].length;draw()},110)}
$('mark').onclick=()=>{mark=!mark;$('mark').setAttribute('aria-pressed',mark);draw()}
$('peak').onclick=()=>{stop();time.value=peak;draw()};time.oninput=()=>{stop();draw()};mode.onchange=draw;draw()
</script></html>"""
note = ("Select Seat to compare the 45 cm support plane against free motion at frames 34–43. The scripted pose is stored in the scene. The recipe contains settings only."
        if seat else "Select Left pinned to isolate the opposite leg. Mirrored pins both pairs. The original gait and clothing rig are unchanged.")
if upper:
    title = "Reach and twist" if "--reach" in sys.argv else "Running stride" if "--run" in sys.argv else "Quiet breathing"
    if "Hold" in labels:
        note = ("Follow reads the existing chest motion. Hold keeps the expansion steady while the springs "
                "still respond. Inertia only removes the breathing input. The source pose always plays.")
    else:
        note = ("Contact reduces movement near the other surface. Free removes the arm contact rule. "
                "Left arm pinned keeps the torso and right arm active.")
html = (html.replace("MILESTONE", "M8" if upper else "M7")
        .replace("WIDTH", "424" if upper else "390").replace("HEIGHT", "504" if upper else "552")
        .replace("REGION", "upper body" if upper else "lower body").replace("FIELDS", json.dumps(names)))
output.write_text(html.replace("TITLE", title).replace("NOTE", note).replace("LABELS", json.dumps(labels))
                  .replace("PEAK", str(peak)).replace("SERIES", json.dumps(series)))
print(title, len(times), "frames", output)
