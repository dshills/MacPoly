"""Build a standalone, camera-matched replay from two MacPoly pose captures."""
import base64
import csv
import json
import sys
from pathlib import Path


def rows(path):
    with (path / "motion.csv").open() as file:
        return {int(row["frame"]): row for row in csv.DictReader(file) if float(row["support"]) == 0}


def png(path, case, frame):
    raw = (path / f"{case}-{frame:03d}.png").read_bytes()
    return "data:image/png;base64," + base64.b64encode(raw).decode()


a, b, out = map(Path, sys.argv[1:4])
before, after = rows(a), rows(b)
if before.keys() != after.keys() or not {15, 26, 38, 73, 105}.issubset(before):
    raise ValueError("Capture the same pose frames from each build")
data = []
for i in sorted(before):
    vals = [round(float(row[i]["volumeDeltaML"]), 1) for row in (before, after)]
    data.append([i, [png(a, 0, i), png(a, 1, i), png(b, 1, i)], [0] + vals])

html = """<!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><title>MacPoly · Rest shape under motion</title><style>
body{background:#111924;color:#edf3f7;font:16px system-ui;margin:2vw auto;padding:0 3vw;max-width:1180px}
article{border-radius:10px;background:#223241;overflow:hidden;min-width:0}img{width:100%;display:block;background:linear-gradient(135deg,#47596d,#182432)}section{display:grid;grid-template-columns:repeat(3,1fr);gap:1vw}
h1{letter-spacing:-.04em;margin:6px 0;font-size:clamp(24px,3.75vw,42px)}small{letter-spacing:.14em;text-transform:uppercase;color:#7cd9bb}h2,output{font-size:clamp(12px,1.7vw,19px);display:block;padding:10px 5%;margin:0;font-variant-numeric:tabular-nums}output{color:#86dfbe}article:nth-child(2) output{color:#ffd49d}button,select{background:#25415a;color:white;border:0;border-radius:6px;font:inherit;padding:7px 12px;cursor:pointer}button:hover{background:#396782}input{width:100%;accent-color:#7cd9bb;margin:16px 0}p,footer{color:#c2cfda;line-height:1.5}nav{display:flex;gap:8px;align-items:center;flex-wrap:wrap}footer{margin-top:1em;font-size:14px}#at{margin-left:auto}.single section{display:block;max-width:480px;margin:auto}.single article:not(.chosen){display:none}</style>
<small>MacPoly · Body dynamics</small><h1>Rest shape under motion</h1><p>Compare the same fitted character at the same instant. Switch to a single view and use 1, 2 or 3 to see the difference in place.</p>
<section><article><h2>1 · Motion off</h2><img alt="Motion off"><output></output></article><article><h2>2 · M4</h2><img alt="Original response"><output></output></article><article><h2>3 · M5</h2><img alt="Updated response"><output></output></article></section>
<input type=range min=0 aria-label="Pose"><nav><button id=play>Play</button><select aria-label="Speed" id=speed><option value=1>Normal</option><option value=.5>Half speed</option><option value=.25>Quarter speed</option></select><button data-p=15>Stop</button><button data-p=26>Turn</button><button data-p=38>Lean</button><button data-p=73>Recline</button><button data-p=105>Settle</button><select id=mode aria-label="Comparison"><option value=0>Side by side</option><option value=1>Motion off</option><option value=2>M4</option><option value=3>M5</option></select><span id=at></span></nav>
<footer>Signed change in mesh volume compared with motion off, across both moving regions. A positive number means expansion and a negative number means compression. This estimates the difference between two model surfaces. It does not measure human tissue.</footer>
<script>
const data=DATA,get=k=>document.querySelector(k), slider=get('input'),pics=document.querySelectorAll('img'),numbers=document.querySelectorAll('output'),n=data.length;
let playing=false,at=0,prev=-1,last=performance.now();
slider.max=n-1;
function show(i){if(i===prev)return;prev=i;slider.value=i;const [f,src,v]=data[i];pics.forEach((p,j)=>{p.src=src[j];numbers[j].textContent=(v[j]>0?'+':'')+v[j].toFixed(1)+' mL'});get('#at').textContent='Frame '+f}
function play(b){playing=b;get('#play').textContent=b?'Pause':'Play'}
function seek(i){play(false);at=(i+n)%n;show(at)}
function mode(k){get('#mode').value=k;document.body.classList.toggle('single',k>0);document.querySelectorAll('article').forEach((el,i)=>el.classList.toggle('chosen',i+1===k))}
get('#mode').onchange=e=>mode(+e.target.value);slider.oninput=e=>seek(+e.target.value);get('#play').onclick=()=>play(!playing);
document.querySelectorAll('[data-p]').forEach(el=>el.onclick=()=>seek(data.findIndex(r=>r[0]===+el.dataset.p)));
onkeydown=e=>{if(e.target.matches('input,select'))return;if('0123'.includes(e.key))mode(+e.key);if(e.key==='ArrowLeft'||e.key==='ArrowRight'){e.preventDefault();seek(prev+(e.key==='ArrowLeft'?-1:1))}};
function frame(now){if(playing){at=(at+Math.min(100,now-last)*.03*get('#speed').value)%n;show(Math.floor(at))}last=now;requestAnimationFrame(frame)}
if(n!==106){get('#speed').hidden=true;get('#play').hidden=true;get('#at').title='Ten sampled frames'}
seek(data.findIndex(r=>r[0]===73));requestAnimationFrame(frame)</script></html>"""
out.write_text(html.replace('DATA',json.dumps(data,separators=(',',':'))))
print(out,len(data),out.stat().st_size)
