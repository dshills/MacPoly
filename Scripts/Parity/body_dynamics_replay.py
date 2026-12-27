"""Turn the actual offscreen frames and measured rig data into one offline replay."""
from pathlib import Path
import base64
import html
import json
import sys

folder = Path(sys.argv[1])
samples = json.loads((folder / "samples.json").read_text())
count = len(samples[0])
assert len(samples) == 3 and all(len(row) == count for row in samples)
frames = []
for case in range(3):
    frames.append(["data:image/png;base64," + base64.b64encode(
        (folder / f"{case}-{i:03d}.png").read_bytes()).decode() for i in range(count)])
page = """<!doctype html><html lang="en"><meta charset="utf-8"><title>Body dynamics · MacPoly</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
*{box-sizing:border-box}body{margin:3vw auto;max-width:1250px;padding:0 3vw;background:#111921;color:#f1f4f7;font:16px system-ui}
h1{font-size:clamp(26px,3vw,42px);letter-spacing:-.045em;margin:6px 0}p,small{color:#aec0cb;line-height:1.55}
b{color:#76ddc7;font-size:13px;letter-spacing:.15em}section,nav{display:flex;gap:1.4vw}
article{flex:1;min-width:0;border-radius:12px;overflow:hidden;background:#23303b}
h2,output{padding:10px 5%;margin:0;font-size:clamp(12px,1.6vw,19px);display:block}output{color:#79dec5;font-variant-numeric:tabular-nums}
img{width:100%;display:block;background:linear-gradient(140deg,#485e70,#1a2630)}
nav{flex-wrap:wrap;align-items:center;margin:10px 0}button,select{color:inherit;background:#293946;border:1px solid #516173;padding:8px 14px;border-radius:7px;font:inherit;cursor:pointer}
input{accent-color:#79dec5;width:100%;margin:18px 0 4px}span{font-variant-numeric:tabular-nums}
</style>
<b>MACPOLY　/　MOTION STUDY 02</b><h1>Jump and landing</h1>
<p>One fitted shirt, one animated pose, three responses. The camera follows the chest equally in all views.</p>
<section><article><h2>Off</h2><img alt="Rigid"><output></output></article>
<article><h2>Natural</h2><img alt="Natural"><output></output></article>
<article><h2>65% support</h2><img alt="Supported"><output></output></article></section>
<input id="scrub" aria-label="Frame" type="range" min="0" value="0"><nav>
<button id="play">Pause</button><button id="peak">Peak offset</button>
<select id="speed" aria-label="Playback speed"><option value="1">Real time</option><option value=".5">Half speed</option><option value=".25">Quarter speed</option></select><span id="clock"></span></nav>
<small>Offsets measure the right control along the chest’s local Y axis relative to rest. They are not skin displacement. MacPoly software preview · 30 fps · no motion interpolation.</small>
<script>
const samples=SAMPLES,frames=FRAMES;
const get=id=>document.getElementById(id),imgs=document.querySelectorAll('img'),labels=document.querySelectorAll('output')
let n=samples[0].length,f=0,last=-1,running=true,then=performance.now()
get('scrub').max=n-1
function show(i){
 if(i===last)return
 last=i;get('scrub').value=i
 imgs.forEach((v,k)=>{v.src=frames[k][i];labels[k].textContent=samples[k][i].toFixed(1)+' mm'})
 get('clock').textContent='Frame '+i+' / '+(n-1)+'　'+(i/30).toFixed(2)+' s'
}
function play(v){running=v; get('play').textContent=v?'Pause':'Play'}
get('play').onclick=()=>play(!running)
get('scrub').oninput=e=>{play(false);f=+e.target.value;show(f)}
get('peak').onclick=()=>{play(false);const a=samples[1].map(Math.abs);f=a.indexOf(Math.max(...a));show(f)}
function step(t){if(running){f=(f+Math.min(100,t-then)*.03*(+get('speed').value))%n;show(Math.floor(f))}
 then=t;requestAnimationFrame(step)}
show(0);requestAnimationFrame(step)
</script></html>"""
if (folder / "title.txt").exists():
    page = page.replace("Jump and landing", html.escape((folder / "title.txt").read_text()))
Path(sys.argv[2]).write_text(page.replace("SAMPLES", json.dumps(samples)).replace("FRAMES", json.dumps(frames)))
