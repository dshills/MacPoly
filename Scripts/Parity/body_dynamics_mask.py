"""Offline, synchronized Studio frames and the native mask samples."""
import base64
import csv
import json
import sys
from pathlib import Path

folder, output = map(Path, sys.argv[1:3])
with (folder / "surface.csv").open() as file:
    rows = list(csv.DictReader(file))
frames = sorted({int(r["frame"]) for r in rows})
if frames != list(range(len(frames))) or len(rows) != len(frames) * 4 or len(frames) < 9:
    raise ValueError("A complete response sequence is required")
series = []
for case in range(4):
    samples = []
    for row in rows:
        if int(row["case"]) != case:
            continue
        i = int(row["frame"])
        assert i == len(samples)
        image = (folder / f"{case}-{i}.png").read_bytes()
        samples.append(["data:image/png;base64," + base64.b64encode(image).decode(),
                        *[round(float(row[k]), 3) for k in ("topR", "topL", "skinR", "skinL")]])
    series.append(samples)
peak = max(frames, key=lambda f: series[1][f][2])
for i in frames:
    assert series[1][i][1] == series[2][i][1]
    assert series[1][i][3] == series[2][i][3]
assert series[2][peak][2] < series[1][peak][2]
assert series[3][peak][1] < series[2][peak][1]
assert max(float(r["fixed"]) for r in rows) < 0.001
recipe = json.loads((folder / "Left.mpcharacter").read_text())
label = "Robin · High detail · Blouse" if recipe["detail"] == "high" else "Morgan · Medium detail · Shirt"
maps = json.loads((folder / "map.json").read_text())
page = """<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>MacPoly · Paint motion masks</title>
<style>
*{box-sizing:border-box}body{background:#101721;color:#eef4fb;margin:3vh auto;padding:0 3vw;max-width:1190px;font:16px/1.45 system-ui}
b{color:#7ee2ce;font-size:13px;letter-spacing:.14em;text-transform:uppercase}
h1{font-size:clamp(26px,3.7vw,45px);line-height:1.12;letter-spacing:-.045em;margin:5px 0}
p,footer{color:#bdcbd8;margin:10px 0 18px;max-width:950px}
nav{display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin:12px 0}
button,select{font:inherit;font-size:14px;color:white;background:#264056;border:none;border-radius:6px;cursor:pointer;padding:8px 12px}
button:hover,select:hover{background:#36536b}#play{min-width:75px;background:#76ddc8;color:#081619;font-weight:650}
input{flex:1;min-width:100px;accent-color:#79e5ce}output{font-variant-numeric:tabular-nums;min-width:88px}
main{display:grid;grid-template-columns:repeat(3,1fr);gap:1.3vw}
article{min-width:0;background:#1e2a39;border-radius:12px;overflow:hidden;border:1px solid #334354}
h2{font-size:clamp(12px,1.6vw,20px);margin:0;padding:.65em 5%;letter-spacing:-.025em}
img{width:100%;display:block;background:radial-gradient(ellipse at 48% 45%,#5a7682,#233548 82%)}
figure{margin:0;position:relative}canvas{display:block;width:42%;height:auto;margin:10px auto}
.values{display:flex;justify-content:space-around;text-align:center;font-size:clamp(10px,1.2vw,14px);padding-bottom:14px}
strong{display:block;color:#7ee2ce;font-size:clamp(12px,1.7vw,21px);font-variant-numeric:tabular-nums}
footer{font-size:14px;margin-top:14px}.single main{display:block;max-width:420px;margin:auto}
.single article:not(.chosen){display:none}
@media(max-width:600px){body{padding:0 2vw;font-size:14px}.values{flex-direction:column;gap:5px}h2{min-height:46px}canvas{width:70%}output{font-size:12px;min-width:62px}}
</style>
<b>MacPoly · Body dynamics · M6</b><h1>Paint where the shirt moves</h1>
<p>LABEL · The middle view pins the character’s left side, on your right. The last view mirrors that stroke. All three use the same jump and camera.</p>
<nav><button id="play">Play</button><button id="peak">Peak</button><select id="speed" aria-label="Playback speed"><option value="1">Normal</option><option value=".5">Half speed</option><option value=".25">Quarter speed</option></select>
<input id="seek" aria-label="Frame" type="range" min="0"><output id="time"></output></nav>
<main></main>
<nav><select id="mode" aria-label="Layout"><option value="all">Side by side</option><option value="0">Motion off</option><option value="1">M5 original</option><option value="2">Paint left</option><option value="3">Mirror</option></select>
<select id="surface" aria-label="Measurement"><option value="1">Garment movement</option><option value="3">Skin movement</option></select><button id="off">Show motion off first</button></nav>
<footer>Teal retains the original influence. Dark blue pins the surface to the original chest weights. The figures show maximum movement in each region relative to motion off at the same frame, in millimeters. They measure the surface, including the soft edge of each brush stroke. Use the arrow keys to step or 0–3 for an individual view.</footer>
<script>
const series=SERIES,maps=MAPS,peak=PEAK,n=series[0].length;
const get=s=>document.getElementById(s),titles=['Motion off','M5 original','Paint left','Mirror stroke'];
let position=peak,playing=false,last=performance.now(),shown=-1,base=1;
get('seek').max=n-1;
const cards=titles.map((title,k)=>{
 const el=document.createElement('article');
 el.innerHTML='<h2>'+title+'</h2><figure><img alt="'+title+'"></figure><canvas width="384" height="192" aria-label="Influence map"></canvas><div class="values"><span>Right<strong></strong></span><span>Left<strong></strong></span></div>';
 document.querySelector('main').append(el);
 const ctx=el.querySelector('canvas').getContext('2d');
 maps[k].forEach((row,j)=>row.forEach((v,i)=>{if(v<0)return;ctx.fillStyle='rgb(33,'+(48+v*.6)+','+(77+v*.43)+')';ctx.fillRect(i*4,j*4,4,4)}));
 return {el,img:el.querySelector('img'),nums:el.querySelectorAll('strong')};
});
function layout(){
 const mode=get('mode').value,all=mode==='all';
 document.body.classList.toggle('single',!all);
 cards.forEach(({el},k)=>{el.hidden=all?k!==base&&k<2:k!==+mode;el.classList.toggle('chosen',k===+mode)});
}
function show(i,force=false){
 if(shown===i&&!force)return;shown=i;get('seek').value=i;get('time').textContent='Frame '+i;
 const v=+get('surface').value;
 cards.forEach(({img,nums},k)=>{const row=series[k][i];img.src=row[0];nums.forEach((s,j)=>s.textContent=row[v+j].toFixed(2)+' mm')});
}
function play(b){playing=b;get('play').textContent=b?'Pause':'Play'}
function seek(i){play(false);position=(i+n)%n;show(position)}
function tick(now){if(playing){position=(position+Math.min(100,now-last)*.03*get('speed').value)%n;show(Math.floor(position))}last=now;requestAnimationFrame(tick)}
get('seek').oninput=e=>seek(+e.target.value);get('peak').onclick=()=>seek(peak);
get('play').onclick=()=>play(!playing);get('mode').onchange=layout;
get('surface').onchange=()=>show(shown,true);
get('off').onclick=()=>{base=1-base;get('mode').value='all';get('off').textContent=base?'Show motion off first':'Show M5 first';layout()};
onkeydown=e=>{if(e.target.matches('input,select'))return;
if(/^[0-3]$/.test(e.key)){get('mode').value=e.key;layout()}
if(e.key==='ArrowLeft'||e.key==='ArrowRight'){e.preventDefault();seek(shown+(e.key==='ArrowLeft'?-1:1))}};
layout();show(peak);requestAnimationFrame(tick);
</script></html>"""
page = page.replace("LABEL", label).replace("PEAK", str(peak)).replace("MAPS", json.dumps(maps))
output.write_text(page.replace("SERIES", json.dumps(series, separators=(",", ":"))))
print(output.name, "peak frame", peak, "right and left garment mm", [s[peak][1:3] for s in series])
for k in range(4):
    group = [r for r in rows if int(r["case"]) == k]
    print(k, "inside", sum(int(r["inside"]) for r in group), "added", sum(int(r["added"]) for r in group),
          "worst new gap mm", min(float(r["worstNewMM"]) for r in group))
