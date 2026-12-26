"""Standalone, offline review of the original and the native MacPoly renders."""
import argparse
from base64 import b64encode
from pathlib import Path


def media(path, kind):
    return "data:" + kind + ";base64," + b64encode(path.read_bytes()).decode("ascii")


def pair(element, original, left, right, caption):
    was = media(original, "image/png")
    return (f'<div class="compare"><div class="pair">{element}'
            f'<img class="old" alt="{left} · {caption}" src="{was}"></div>'
            f'<label>{left}<input type="range" min="0" max="100" value="50" '
            f'aria-label="Compare {left} and {right} · {caption}">{right}</label></div>')


def gallery(reference, out, starter=None, previous=None, *, compare_art=False, compare_starter=False):
    # All images are unaltered. Only fixed strings go into HTML.
    views = [
        ("Stand", out/"Garden.png", "Hammer Stand · Garden camera"),
        ("Face", out/"Portrait.png", "Hammer Stand · Portrait camera"),
        ("Guard", out/"Duel.png", "Challenge · Duel camera"),
        ("Stride", out/"March.png", "Hammer Walk · March camera"),
        ("Art", reference, "Original illustration")]
    if starter is not None:
        preview = starter/"UI/figure-match.png"
        if not preview.is_file():
            preview = starter/"UI/figure-picture.png"
        views = [
            ("Art", reference, "Original illustration"),
            ("Fit", preview, "From Picture · MacPoly preview"),
            ("Rig", starter/"Walk.mp4", "Fitted starter · Saved rig in motion"),
            ("Dress", out/"Garden.png", "Custom costume and garden · MacPoly"),
            ("Face", out/"Portrait.png", "Custom model · Portrait"),
        ]
        if (starter/"Picture Pose.png").is_file():
            views.insert(2, ("Pose", starter/"Picture Pose.png", "Picture Pose · Editable starter"))
        if (starter/"Portrait.png").is_file():
            views.insert(3, ("Look", starter/"Portrait.png", "Fitted starter · Face controls"))
    if (out/"Expression.mp4").is_file():
        views.append(("Blink", out/"Expression.mp4", "Hammer Stand · Eyelids, brows and smile"))
    if (out/"Walk.mp4").is_file():
        views.append(("Walk", out/"Walk.mp4", "Hammer Walk · 3D motion loop"))
    target = out/"Garden.png"
    if compare_starter:
        if compare_art:
            raise ValueError("Choose one model to compare with the illustration.")
        if starter is None or not (starter/"Picture Pose.png").is_file():
            raise ValueError("The starter comparison needs a saved Picture Pose.png.")
        target = starter/"Picture Pose.png"
    return render(views, target, out, reference, starter, previous, compare_art, compare_starter)


def carry_gallery(reference, out):
    views = [
        ("Stand", out/"Stand.png", "Shoulder Carry · Editable 3D figure"),
        ("Art", reference, "Original illustration"),
        ("Fit", out/"Original.png", "Picture Pose · Before adding the carry clips"),
        ("Grip", out/"Portrait.png", "Right hand · Handle and fingers"),
        ("Idle", out/"Stand.mp4", "Shoulder Carry · Breathing loop"),
        ("Walk", out/"Walk.mp4", "Carry Walk · Moving with the mallet"),
    ]
    return render(views, out/"Stand.png", out, reference, compare_starter=True)


def render(views, target, out, reference, starter=None, previous=None, compare_art=False, compare_starter=False):
    tabs, frames = [], []
    for label, path, caption in views:
        tabs.append(label)
        if path.suffix == ".mp4":
            element = f'<video playsinline loop muted controls aria-label="{caption}" src="{media(path,"video/mp4")}"></video>'
        elif label == "Art" and (compare_art or compare_starter):
            caption = ("Original illustration and editable starter" if compare_starter
                       else "Original illustration and fitted 3D character")
            # The model is already embedded in another tab. Reuse those
            # exact pixels and keep the source illustration untouched.
            element = pair('<img data-model alt="Fitted 3D character">', path, "Art", "3D", caption)
        else:
            marker = " data-stand" if path == target else ""
            element = f'<img{marker} alt="{caption}" src="{media(path,"image/png")}">'
            if label == "Pose" and (starter/"Base.png").is_file():
                element = pair(element, starter/"Base.png", "Base", "Outfit", caption)
            elif label == "Look" and (starter/"Classic.png").is_file():
                element = pair(element, starter/"Classic.png", "Classic", "Edited", caption)
            elif label == "Pose" and (starter/"Adjusted.png").is_file():
                element = pair(element, starter/"Adjusted.png", "Arms", "Hands", caption)
            elif previous is not None and path.parent == out and path != reference:
                element = pair(element, previous/path.name, "Earlier", "Latest", caption)
        frames.append(f'<figure>{element}<figcaption>{caption}</figcaption></figure>')
    buttons = "".join(f'<button aria-pressed="{str(i==0).lower()}">{name}</button>' for i,name in enumerate(tabs))
    return '''<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Alice · MacPoly</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#1c121b;color:#fff3dc;font:15px system-ui}
main{margin:auto;max-width:920px;text-align:center;padding:14px 8px}
header{display:flex;align-items:center;justify-content:space-between;padding:0 8px 12px}
h1{font:italic 32px Georgia,serif;margin:0}span{font-size:11px;text-transform:uppercase;letter-spacing:.15em;color:#eebc94}
figure{margin:0}figure:not(:first-of-type){display:none}
img,video{width:100%;object-fit:contain;height:calc(100vh - 178px);height:calc(100svh - 178px);min-height:245px}
figcaption{color:#debfb5;padding:8px;font-size:13px}
nav{display:flex;gap:3px;max-width:540px;margin:4px auto}
button{flex:1;color:#f6d9c2;background:#3a2734;border:0;border-radius:7px;font:inherit;font-size:clamp(12px,3.3vw,15px);padding:0 2px;min-height:44px;cursor:pointer}
[aria-pressed=true]{background:#f2c995;color:#3a1d27}
.compare{--split:50%}
.pair{position:relative;display:inline-block;max-width:100%;vertical-align:top}
.pair img:first-child{width:auto;max-width:100%}
.pair img{display:block;height:calc(100vh - 222px);height:calc(100svh - 222px)}
.old{position:absolute;inset:0;clip-path:inset(0 0 0 var(--split))}
.pair:after{content:"";position:absolute;left:var(--split);width:1px;inset-block:0;background:#ffe0aa}
label{display:flex;align-items:center;gap:12px;margin:auto;max-width:440px;color:#f4c8a2;font-size:13px}
input{flex:1;min-width:0;height:40px;accent-color:#eebc94;cursor:ew-resize}
@media(max-width:460px){
main:has(nav button:nth-child(8)) nav{display:grid;grid-template-columns:repeat(5,1fr)}
main:has(nav button:nth-child(8)) :is(img,video){height:calc(100svh - 226px)}
main:has(nav button:nth-child(8)) .pair img{height:calc(100svh - 270px)}
}
</style>
<main><header><h1>Alice</h1><span>MacPoly · Pose study</span></header>
''' + "".join(frames) + '<nav aria-label="View">' + buttons + '''</nav></main>
<script>
const buttons=[...document.querySelectorAll("button")],figures=[...document.querySelectorAll("figure")];
for(const image of document.querySelectorAll("img[data-model]")){
image.src=document.querySelector("img[data-stand]").src;
}
let current=0;
function show(i){
current=(i+buttons.length)%buttons.length;
figures.forEach((f,k)=>{
const active=k===current;f.style.display=active?"block":"none";
buttons[k].setAttribute("aria-pressed",String(active));
const video=f.querySelector("video");
if(video){if(active)video.play().catch(()=>{});else video.pause()}
})}
buttons.forEach((b,i)=>b.onclick=()=>show(i));
for(const slider of document.querySelectorAll(".compare input")){
    slider.oninput=()=>slider.closest(".compare").style.setProperty("--split",slider.value+"%");
}
document.addEventListener("keydown",e=>{
if(e.target.tagName==="VIDEO"||e.target.tagName==="INPUT")return;
if(e.key==="ArrowLeft"||e.key==="ArrowRight"){show(current+(e.key==="ArrowLeft"?-1:1));buttons[current].focus()}
});
</script></html>'''


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path, help="Directory produced by fit.py --alice")
    parser.add_argument("--starter", type=Path, help="Include a native preview and walk from this directory in a separate Compare.html.")
    parser.add_argument("--previous", type=Path, help="Compare matched still cameras with an earlier Alice fit using a slider.")
    comparison = parser.add_mutually_exclusive_group()
    comparison.add_argument("--compare-starter", action="store_true", help="Compare the illustration directly to the native Picture Pose.")
    comparison.add_argument("--compare-art", action="store_true", help="Slide from the source illustration to the fitted Garden pose on the Art tab.")
    parser.add_argument("--save-as", type=Path, help="Write a new offline review here instead of the default location.")
    args = parser.parse_args()
    if args.compare_starter and (args.starter is None or not (args.starter/"Picture Pose.png").is_file()):
        parser.error("--compare-starter needs --starter with a saved Picture Pose.png")
    html = gallery(args.source, args.output, args.starter, args.previous,
                   compare_art=args.compare_art, compare_starter=args.compare_starter)
    destination = args.save_as or (args.starter/"Compare.html" if args.starter is not None else args.output/"Alice.html")
    with destination.open("x", encoding="utf-8") as file:
        file.write(html)
