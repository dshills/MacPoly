#!/usr/bin/env python3
"""Q34 mechanical delivery. Run with the app's matching Release products and a fresh output directory."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import random
import shutil
import struct
import subprocess

import consumers
from motion import mcp

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
NAMES = ("Rotor", "Tip", "Follower", "Ruby", "ShotCamera")
WIDTH, HEIGHT = 1920, 1080
FPS = 24
EYE, LOOK = (3.25,4.02,21.75), (1.72,2.84,0.55)
FOCAL = 61
POSE_FRAME = consumers.POSE_FRAME
TOL = consumers.PROFILE


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read(path):
    return json.loads(path.read_bytes())


def write(path, obj):
    path.write_text(json.dumps(obj, indent=2, sort_keys=True, allow_nan=False))


def run(*args, code=0, env=None):
    p = subprocess.run(args, env=env, capture_output=True, timeout=360)
    if p.returncode != code:
        raise ValueError(f"Expected {code}, got {p.returncode} in {args[:2]}\n{p.stderr[-1000:]}\n{p.stdout[-600:]}")
    return p.stdout


def command(cli, path, *args, code=0):
    reply = json.loads(run(cli,*args,"--json",code=code))
    require(reply["exitCode"] == code and (code != 0 or not reply["errors"]), f"Command failed: {reply['errors']}")
    write(path, reply)
    return reply


def exchanges(cli, package, root):
    schedules = {}
    details = {}
    for stem, extra in [("Bearing", []), ("Bearing-pose", ["--frame",str(POSE_FRAME)])]:
        for fmt in ("glb","usdz"):
            target = root / f"{stem}.{fmt}"
            prefix = root / f"{stem}-{fmt}"
            params = [package,"--format",fmt,*extra]
            report = command(cli, Path(str(prefix)+"-preflight.json"), "exchange","preflight",*params)["result"]["report"]
            expected = ({"lighting"} if fmt == "glb" else set()) | ({"animation"} if extra else set())
            require(not report["isBlocked"] and not report["errors"]
                    and set(report["requiredLossCodes"]) == expected, f"Unexpected loss in {target.name}")
            approve = []
            if expected:
                sentinel = Path(str(prefix)+"-refusal."+fmt)
                with sentinel.open("xb") as f:
                    f.write(b"prior-delivery")
                command(cli,Path(str(prefix)+"-refusal.json"),"exchange","export",*params,
                        "--output",sentinel,"--overwrite",code=4)
                require(sentinel.read_bytes() == b"prior-delivery", "Denied export changed existing delivery")
                approve = ["--allow-loss",",".join(sorted(expected))]
            exported = command(cli, Path(str(prefix)+"-export.json"), "exchange","export",*params,
                               "--output",target,*approve)["result"]["report"]
            # requiredLossCodes is encoded from a Swift Set. Its order can change between CLI processes.
            for item in [report,exported]:
                item["requiredLossCodes"] = sorted(item["requiredLossCodes"])
            require(exported == report, "Loss report changed during delivery")
            require(any("Track To" in line and "Follower" in line and "rotation" in line
                        for line in report["informationalNotes"]), "Baked control not identified")
            details[target.name] = dict(sha256=digest(target), report=report)
        glb = root / f"{stem}.glb"
        data = glb.read_bytes()
        size = struct.unpack_from("<I",data,12)[0]
        doc = json.loads(data[20:20+size])
        channels = {}
        for animation in doc.get("animations",[]):
            require(animation["name"] == "Turn", "Unexpected clip")
            for channel in animation["channels"]:
                node = doc["nodes"][channel["target"]["node"]]
                key = node["name"]+"."+channel["target"]["path"]
                index = animation["samplers"][channel["sampler"]]["input"]
                channels[key] = doc["accessors"][index]["count"]
        require(not channels if extra else {"Rotor.rotation","Follower.rotation"} <= channels.keys(),
                "Animated GLB channels differ from expected")
        details[glb.name]["channels"] = channels
        schedules[stem] = consumers.schedule(glb)
    write(root/"schedule.json",schedules)
    write(root/"losses.json",details)
    return details


def consume(root, blender, validator):
    profile = root / "consumer-home"
    profile.mkdir(exist_ok=False)
    run(blender,"-b","--factory-startup","--disable-autoexec","-t","1","--python-exit-code","1",
        "--python",HERE/"mechanical_consumer.py","--",root,env=dict(os.environ,HOME=str(profile)))
    run("node",HERE/"consumer_validate.cjs",validator,root,root)


def dot(a,b):
    return sum(x*y for x,y in zip(a,b))


def unit(a):
    return [x/math.hypot(*a) for x in a]


def delta(a,b):
    return [x-y for x,y in zip(a,b)]


def cross(a,b):
    return [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]


def affine(position, x, y, z=(0,0,1)):
    return [*x,0,*y,0,*z,0,*position,1]


def expected(frame):
    """Independent closed-form orbit, gauge bearing, tip offset and pinhole camera."""
    a = math.pi*frame/24
    x, y = [math.cos(a),math.sin(a),0], [-math.sin(a),math.cos(a),0]
    rotor, pivot = [0,3,1.25], [4.28,3,1.25]
    tip = [c + 2.25*v for c,v in zip(rotor,y)]
    axis = unit(delta(tip,pivot))
    right = [axis[1], -axis[0], 0]
    ruby = [c + 1.105*v for c,v in zip(pivot,axis)]
    back = unit(delta(EYE,LOOK))
    camera_x = unit(cross([0,1,0],back))
    return dict(Rotor=affine(rotor,x,y), Tip=affine(tip,x,y), Follower=affine(pivot,right,axis),
                Ruby=affine(ruby,right,axis), ShotCamera=affine(EYE,camera_x,cross(back,camera_x),back))


def errors(matrix, target):
    require(len(matrix) == 16 and all(math.isfinite(x) for x in matrix)
            and matrix[3::4] == [0,0,0,1], "Non-finite or invalid homogeneous transform")
    pos = math.dist(matrix[12:15],target[12:15])
    axes = [matrix[i:i+3] for i in range(0,12,4)]
    require(all(abs(math.hypot(*v)-1) < 1e-5 for v in axes)
            and abs(dot(axes[2],cross(axes[0],axes[1]))-1) < 1e-5, "Invalid scale or handedness")
    # Measure the full rotation, including roll, via the relative trace.
    trace = sum(dot(unit(axis), target[4*i:4*i+3]) for i,axis in enumerate(axes))
    degrees = math.degrees(math.acos(max(-1,min(1,(trace-1)/2))))
    return pos,degrees


def measure(samples, names=NAMES, pose=False, packet=False):
    frames = {s["frame"] for s in samples}
    require(frames == {POSE_FRAME} if pose else set(range(49)) <= frames, "Missing loop samples")
    maxima = {n:dict(mm=0,deg=0) for n in names}
    for sample in samples:
        f = sample["frame"]
        require(0 <= f <= 48, "Sample outside clip")
        target = expected(f)
        for name in names:
            pos,deg = errors(sample[("packet" if packet else "")+name],target[name])
            require(pos <= TOL["positionToleranceMeters"] and deg <= TOL["angularToleranceDegrees"],
                    f"{name} frame {f} position {pos*1000} mm and angle {deg}° exceed tolerance")
            maxima[name]["mm"] = max(pos*1000,maxima[name]["mm"])
            maxima[name]["deg"] = max(deg,maxima[name]["deg"])
    return dict(samples=len(samples),maximum=maxima)


def evaluate_mcp(cli, package, out):
    sequential = list(range(49))
    scrambled = sequential.copy()
    random.Random(318).shuffle(scrambled)
    calls = [("pose_evaluate", dict(clip="Turn",frame=f,object=n)) for f in sequential + scrambled for n in NAMES]
    replies = mcp(cli,package,calls)
    samples = []
    for index,f in enumerate(sequential+scrambled):
        row = dict(frame=f)
        for j,n in enumerate(NAMES):
            reply = replies[index*len(NAMES)+j]
            require(reply["frame"] == f and reply["name"] == n, "Incorrect MCP response")
            row[n] = reply["worldMatrixColumnMajor"]
            if n == "Follower":
                require(reply["rawWorldMatrixColumnMajor"][:12] == [1,0,0,0,0,1,0,0,0,0,1,0],
                        "Evaluation overwrote authored rotation")
        samples.append(row)
    write(out/"mcp.json",samples)
    return measure(samples)


def independent(out):
    results = {}
    schedules = read(out/"schedule.json")
    for stem,frames in schedules.items():
        frozen = stem.endswith("-pose")
        validation = read(out/f"{stem}-khronos.json")
        issues = validation["issues"]
        require(issues["numErrors"] == 0, "Invalid GLB")
        results[stem+"-validator"] = dict(version=validation["validatorVersion"], errors=0,
                                        warnings=issues["numWarnings"])
        for kind in ("blender","usd"):
            data = read(out/f"{stem}-{kind}.json")
            samples = data.pop("samples")
            require(set(frames) <= {s["frame"] for s in samples}, "Consumer skipped requested keys")
            if kind == "usd":
                names = data["channels"]
                require(not names if frozen else {"Rotor.xformOp:orient","Follower.xformOp:orient"} <= names.keys(),
                        "USD orientation channel missing")
            require(abs(data["cameraFOV"] - 2*math.atan(18/FOCAL)) < 1e-5, f"{kind} camera field of view changed")
            require(data["lights"] == (0 if kind == "blender" else 2), f"{kind} light count changed")
            results[stem+"-"+kind] = dict(**data, **measure(samples,pose=frozen))
    return results


def project(matrix, point):
    view = delta(point,matrix[12:15])
    scale = WIDTH*FOCAL/36 / -dot(view,matrix[8:11])
    return round(WIDTH/2 + scale*dot(view,matrix[:3])),round(HEIGHT/2 - scale*dot(view,matrix[4:7]))


def confirm_markers(frame, rgb):
    """Check the tracer annulus and pointer shaft at their predicted locations."""
    data = expected(frame)
    tip = data["Tip"][12:15]
    needle = data["Follower"]
    cx,cy = project(data["ShotCamera"], [tip[0],tip[1],tip[2]+0.17])
    sx,sy = project(data["ShotCamera"], [needle[i+12]+needle[i+4]*0.7 for i in range(3)])

    def red(x,y):
        index = (y*WIDTH+x)*3
        r,g,b = rgb[index:index+3]
        return r > 115 and r > 2*g and r > 2*b

    ring = sum(red(cx+round(14*math.cos(i*math.pi/8)), cy+round(14*math.sin(i*math.pi/8))) for i in range(16))
    shaft = sum(red(sx+x,sy+y) for x in range(-2,3) for y in range(-2,3))
    require(ring >= 12 and shaft >= 20, f"Unexpected tracer/needle in frame {frame}: {ring}/16 and {shaft}/25")
    return dict(frame=frame,ringHits=ring,shaftHits=shaft)


def movie(out):
    rendered = read(out/"render.json")
    require(rendered["exitCode"] == 0 and rendered["result"]["framesRendered"] == 48
            and rendered["result"]["framesFailed"] == 0 and rendered["result"]["framesReused"] == 0
            and rendered["documentHash"] == read(out/"native.json")["editedHash"], "Wrong or incomplete render")
    png = out / "Frames"
    entries = {e["frame"]:e for e in rendered["outputs"] if e["kind"] == "png"}
    require(set(entries) == set(range(48)), "Missing frame")
    for frame,entry in entries.items():
        require(digest(png/f"Turn-{frame:04d}.png") == entry["sha256"], "Frame digest mismatch")
    target = out/"Bearing.mp4"
    run("ffmpeg","-v","error","-framerate","24","-i",png/"Turn-%04d.png","-frames:v","48",
        "-c:v","libx264","-threads","2","-crf","15","-pix_fmt","yuv420p","-movflags","+faststart",target)
    count = json.loads(run("ffprobe","-v","error","-show_streams","-of","json",target))["streams"]
    require(len(count) == 1 and int(count[0]["nb_frames"]) == 48 and count[0]["r_frame_rate"] == "24/1"
            and count[0]["width"] == WIDTH and count[0]["height"] == HEIGHT, "Wrong movie timing or size")
    checks = []
    # Hash decoded pictures so metadata cannot make a duplicated frame appear unique.
    with subprocess.Popen(["ffmpeg","-v","error","-threads","2","-i",target,"-pix_fmt","rgb24",
                           "-f","rawvideo","pipe:1"],stdout=subprocess.PIPE) as proc:
        for f in range(48):
            rgb = proc.stdout.read(WIDTH*HEIGHT*3)
            require(len(rgb) == WIDTH*HEIGHT*3,"Short movie")
            checks.append({**confirm_markers(f,rgb), "sha256":hashlib.sha256(rgb).hexdigest()})
        require(proc.stdout.read(1) == b"" and proc.wait(timeout=20) == 0, "Movie decode failed")
    require(len({entry["sha256"] for entry in checks}) == 48, "Duplicate decoded image")
    write(out/"movie-frames.json",checks)
    shutil.copyfile(png/"Turn-0005.png",out/"Bearing.png")
    return dict(sha256=digest(target), frames=48, fps=FPS, size=[WIDTH,HEIGHT], distinctDecoded=48,
                minimumRingHits=min(v["ringHits"] for v in checks), minimumShaftHits=min(v["shaftHits"] for v in checks))


def secondary(root, blender, validator):
    stage = root / "stable"
    stage.mkdir(exist_ok=False)
    for name in ["schedule.json","Bearing.glb","Bearing.usdz","Bearing-pose.glb","Bearing-pose.usdz"]:
        shutil.copyfile(root/name,stage/name)
        require(digest(root/name) == digest(stage/name), "Different bytes for stable consumer")
    consume(stage, blender, validator)
    return independent(stage)


def native_checks(cli, root):
    native = read(root/"native.json")
    package = root/"Relocated/Bearing.macpoly"
    validation = command(cli,root/"validate.json","validate",package)
    require(validation["documentHash"] == native["editedHash"] and validation["result"]["valid"],
            "Reopened document differs from edited state")
    samples = []
    for f in range(49):
        answer = json.loads(run(cli,"inspect",package,"--clip","Turn","--frame",str(f),"--json"))
        require(answer["exitCode"] == 0 and answer["documentHash"] == native["editedHash"], "CLI document changed")
        pose = answer["result"]["pose"]
        require(pose["frame"] == f, "CLI frame mismatch")
        samples.append(dict(frame=f,**{o["name"]:o["worldMatrixColumnMajor"]
                                       for o in pose["objects"] if o["name"] in NAMES}))
    write(root/"inspect.json",samples)
    return dict(revisions=native["revisions"], sourceHash=native["sourceHash"], editedHash=native["editedHash"],
                packageManifest=digest(package/"manifest.json"), cli=measure(samples),
                editor=measure(native["samples"]), packet=measure(native["samples"],["Follower","Ruby"],packet=True),
                mcp=evaluate_mcp(cli,package,root))


def author(products, root):
    from fixtures import ROOT as repo, recipes
    original = recipes()["cases"]["windmill"]
    source = repo / original["source"]
    manifest = source / "manifest.json"
    require(digest(manifest) == original["manifestSHA256"], "Windmill recipe changed")
    executable = root / "author"
    run("xcrun","swiftc","-j","1","-target","arm64-apple-macos15.0","-swift-version","6","-parse-as-library",
        "-module-cache-path",root/"Modules","-I",products,"-I",repo/"Sources/PolyGeometry/include",
        "-L",products,"-lPolyStorage","-lPolyEvaluation","-lPolyCore","-lPolyGeometry","-lc++","-lz",
        HERE/"mechanical.swift","-o",executable)
    run(executable,source,root)
    require(digest(manifest) == original["manifestSHA256"], "Changed original Windmill")


def evidence(root, cli, exchange_cli, blender, stable):
    proof = dict(scope="Q34 mechanical demonstration, not a performance or release qualification",
                 cliSHA256=digest(cli),exchangeCLISHA256=digest(exchange_cli),
                 pinnedBlenderSHA256=digest(blender), exchange=read(root/"losses.json"),
                 checks=native_checks(cli,root), movie=movie(root), pinned=independent(root),
                 renderSeconds=read(root/"render.json")["result"]["elapsedSeconds"])
    if stable:
        require(digest(blender) != digest(stable), "Secondary Blender must be a distinct binary")
        proof["stableBlenderSHA256"] = digest(stable)
        proof["stable"] = independent(root/"stable")
    write(root/"proof.json",proof)
    return proof


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--products", type=Path, default=ROOT/".build/DerivedData/Build/Products/Release")
    p.add_argument("--blender",type=Path,default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    p.add_argument("--stable-blender",type=Path,help="Second Blender executable for an identical byte replay")
    p.add_argument("--validator",type=Path,default=ROOT/".build/parity/tools/node_modules/gltf-validator")
    p.add_argument("--output",type=Path,required=True)
    args = p.parse_args()
    root = args.output.resolve()
    root.mkdir(parents=True,exist_ok=False)
    cli = args.products.resolve()/"macpoly"
    blender = args.blender.resolve()
    stable = args.stable_blender.resolve() if args.stable_blender else None
    validator = args.validator.resolve()
    cli_hash = digest(cli)
    author(args.products.resolve(),root)
    package = root/"Relocated/Bearing.macpoly"
    command(cli,root/"render.json","render",package,"--clip","Turn","--range","0:47","--engine","raster",
            "--format","png","--output",root/"Frames","--samples","4","--width",str(WIDTH),"--height",str(HEIGHT))
    exchanges(cli,package,root)
    consume(root,blender,validator)
    if stable:
        secondary(root,stable,validator)
    evidence(root,cli,cli,blender,stable)
    require(digest(cli) == cli_hash, "CLI changed during the run")
    print(root/"proof.json",digest(root/"proof.json"))


if __name__ == "__main__":
    main()
