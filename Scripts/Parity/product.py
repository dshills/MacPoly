#!/usr/bin/env python3
"""Q34 native product delivery. Keep authoring and the GPU run separate if needed."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
DIMENSIONS = {"Original": 272, "Maree": 304}
TIME = [i/2 if i%2 else i//2 for i in range(193)]
W, H = 1280, 896
BUILDS = [("pinned", "5.3.0", "02f0899d78e3"), ("stable", "5.3.1", "6dba84d904e6")]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write(path, obj):
    path.write_text(json.dumps(obj, indent=2, sort_keys=True, allow_nan=False) + "\n")


def read(path):
    return json.loads(path.read_bytes())


def run(*args, code=0, timeout=360):
    p = subprocess.run(args, capture_output=True, timeout=timeout)
    if p.returncode != code:
        raise ValueError(f"Expected {code}, got {p.returncode} in {args[:2]}\n{p.stderr[-1000:]}\n{p.stdout[-700:]}")
    return p.stdout


def command(cli, path, *args, code=0):
    reply = json.loads(run(cli,*args,"--json",code=code,timeout=900))
    require(reply["exitCode"] == code and (code != 0 or not reply["errors"]), f"CLI failure {reply['errors']}")
    write(path, reply)
    return reply


def exchange(cli, root, name, package, expected_hash):
    validation = command(cli,root/(name+"-validation.json"),"validate",package)
    require(validation["documentHash"] == expected_hash, "Wrong native input")
    result = {"manifest":digest(package/"manifest.json")}
    for fmt in ["glb", "usdz"]:
        stem = name + "-" + fmt
        target = root / (name + "." + fmt)
        params = [package,"--format",fmt]
        report = command(cli,root/(stem+"-preflight.json"),"exchange","preflight",*params)["result"]["report"]
        expected = ["lighting"] if fmt == "glb" else []
        require(not report["isBlocked"] and not report["errors"] and report["requiredLossCodes"] == expected,
                f"Unexpected loss in {target.name}")
        permission = []
        if expected:
            sentinel = root/(name+"-refusal.glb")
            with sentinel.open("xb") as f:
                f.write(b"original")
            command(cli,root/(stem+"-refusal.json"),"exchange","export",*params,"--output",sentinel,
                    "--overwrite",code=4)
            require(sentinel.read_bytes() == b"original","Denied export changed prior delivery")
            permission = ["--allow-loss","lighting"]
        exported = command(cli,root/(stem+"-export.json"),"exchange","export",*params,"--output",target,*permission)
        require(exported["result"]["report"] == report and exported["documentHash"] == expected_hash,
                "Changed input or conversion report")
        result[fmt] = dict(approved=expected, notes=report["informationalNotes"], sha256=digest(target))
    return result


def native_checks(data):
    require(data["revisions"] == [0,1,2,1,2,0],"Unexpected revision history")
    a,b,c,d,e,f = data["hashes"]
    require(len({a,b,c}) == 3 and b == d and c == e == f, "Semantic history mismatch")
    require(data["widthMeters"] == [0.272,0.304,0.272,0.304,0.304], "Native cabinet mismatch")
    require(data["sources"] == 43 and data["partCount"] == 135 and data["refitCount"] == 16,
            "Incomplete editable product")
    require(set(data["images"]) == {"Sisal","Dials","Identification"}, "Missing image resource")


def rotate(t, p):
    """Millimetres to Y-up metres, 360° over 96 frames. Independent of exported key times."""
    x,y,z = p
    a = t*math.pi/48
    return [(x*math.cos(a)+z*math.sin(a))/1000, y/1000, (z*math.cos(a)-x*math.sin(a))/1000]


def landmarks(width):
    return dict(TuningKnob=(width/2-41,74,59), Needle=(width/2-51,121.5,55.3),
                SisalCloth=(-48,98,51.65), Tip=(-108,156,-52))


def texture_checks(images, textures, w):
    plates = {
        # origin signed U span, V span, Z in mm. Rear text reads left to right from behind.
        "SisalCloth": ("Sisal","Basket",896,-48,98,w-136,132,51.65),
        "ScaleGlass": ("Dials","Scale",512,w/2-64,131,84,42,54.3),
        "IDPlate": ("Identification","Plate",512,0,61,-72,36,-49),
    }
    require(textures.keys() == plates.keys(), "Missing textured part")
    for name,(image,material,h,x,y,du,dv,z) in plates.items():
        binding = textures[name]
        require(binding["sha256"] == images[image] and binding["material"] == material, "Texture remap on "+name)
        if "size" in binding:
            require(binding["size"] == [1024,h],"Texture resolution changed")
        corners = set()
        for a,b,c,u,v in binding["corners"]:
            require(u in (0,1) and v in (0,1), "UV escaped the plate")
            corners.add((u,v))
            position = rotate(0,(x+(u-0.5)*du,y+(v-0.5)*dv,z))
            require(math.dist([a,b,c],position)<1e-6, "UV orientation or panel dimensions changed on "+name)
        require(len(corners) == 4, "Incomplete print")


def measure(data, width, native):
    require(data["meshes"] == native["partCount"] and data["fps"] == 24, "Wrong mesh count or rate")
    require([s["time"] for s in data["samples"]] == TIME, "Sample schedule incomplete")
    errors = []
    for sample in data["samples"]:
        for k,p in landmarks(width).items():
            errors.append(math.dist(sample[k], rotate(sample["time"],p)))
    require(all(math.isfinite(d) and d < 1e-6 for d in errors), f"Motion drift {max(errors)}")
    observed = {}
    for time in range(0,97,24):
        bounds = data["bounds"][str(time)]
        x,z = (width/2,44) if time%48 == 0 else (44,width/2)
        expected = [[-x,x],[12,184],[-z,z]]
        require(len(bounds) == 3 and all(math.dist(a,[v/1000 for v in b]) < 1e-6 for a,b in zip(bounds,expected)),
                f"Wrong cabinet bounds at {time}")
        observed[str(time)] = (bounds[0][1]-bounds[0][0])*1000
    texture_checks(native["images"],data["textures"],width)
    return dict(maxPositionErrorMeters=max(errors), landmarks=len(errors), widthXmm=observed,
                textures=sorted(data["textures"]), meshes=data["meshes"])


def evidence(root, native):
    readers = {}
    for label,version,build in BUILDS:
        data = read(root/(label+".json"))
        require(data["blender"] == version and data["build"] == build, "Unexpected reference build")
        reader = dict(blender=version, build=build, openusd=data["usd"], cases={})
        for name,width in DIMENSIONS.items():
            result = data["cases"][name]
            require(set(result) == {"glb","usdz","openusd"}, "Reader missing")
            reader["cases"][name] = {kind:measure(case,width,native) for kind,case in result.items()}
        readers[label] = reader
    return readers


def build(args, cli, root):
    root.mkdir(parents=True,exist_ok=False)
    products = cli.parent
    identity = digest(cli)
    run("xcrun","swiftc","-j","1","-target","arm64-apple-macos15.0","-swift-version","6","-parse-as-library",
        "-module-cache-path",root/"Modules","-I",products,"-I",args.repo/"Sources/PolyGeometry/include",
        "-L",products,"-lPolyStorage","-lPolyEvaluation","-lPolyCore","-lPolyGeometry","-lc++","-lz",
        HERE/"product.swift","-o",root/"author")
    run(root/"author", root)
    native = read(root/"native.json")
    native_checks(native)
    paths = [root/"Original.macpoly", root/"Relocated/Maree.macpoly"]
    deliveries = {name:exchange(cli,root,name,package,native["hashes"][index+1])
                  for index,(name,package) in enumerate(zip(DIMENSIONS, paths))}
    write(root/"schedule.json", {k:TIME for k in DIMENSIONS})
    run("node",args.repo/"Scripts/Parity/consumer_validate.cjs",args.validator.resolve(),root,root)
    validations = {}
    for name in DIMENSIONS:
        validator = read(root/(name+"-khronos.json"))
        issues = validator["issues"]
        require(issues["numErrors"] == 0, "Invalid GLB")
        validations[name] = dict(version=validator["validatorVersion"], errors=0, warnings=issues["numWarnings"],
                                 codes=sorted({m["code"] for m in issues["messages"] if m["severity"] < 2}))
    for (label,_,_),blender in zip(BUILDS,[args.blender,args.stable_blender]):
        logs = run(blender.resolve(),"-b","--factory-startup","--disable-autoexec","-t","1","--python-exit-code","1",
                   "--python",HERE/"product_consumer.py","--",root,root/(label+".json"))
        (root/(label+".log")).write_bytes(logs)
    report = dict(cliSHA256=identity, studioManifest=digest(root/"Studio.macpoly/manifest.json"),
                  native=native, delivery=deliveries, validators=validations, consumers=evidence(root,native))
    require(digest(cli) == identity, "CLI changed during run")
    write(root/"product.json",report)


def projection(t, width, height, point):
    """Continuous pixel location using the authored lens and camera pose."""
    def sub(a,b):
        return [x-y for x,y in zip(a,b)]

    def dot(a,b):
        return sum(x*y for x,y in zip(a,b))

    def cross(a,b):
        return [a[i-2]*b[i-1] - a[i-1]*b[i-2] for i in range(3)]

    def unit(a):
        return [x / math.sqrt(dot(a,a)) for x in a]

    eye = (0.278,0.285,0.653)
    z = unit(sub(eye,(0,0.110,0)))
    x = unit(cross((0,1,0),z))
    y = cross(z,x)
    v = sub(rotate(t,point),eye)
    scale = (56/36)*width/(-dot(v,z))
    return width/2+scale*dot(v,x), height/2-scale*dot(v,y)


def switch_pixels(t, key_x, w, h):
    """Project the convex cap. Highlights often occupy its entire horizontal top."""
    points = []
    for level in range(6):
        # The loft uses 2.8 mm rounded corners and a 1.9 mm rolled lip.
        angle = min(level,5-level) * math.pi/4
        radius = 2.8 - 1.9*(1-math.sin(angle))
        y = 190 + (-1 if level < 3 else 1)*(5 - 1.9*(1-math.cos(angle)))
        for k in range(32):
            theta = k*math.pi/16
            x,z = math.cos(theta), math.sin(theta)
            p = (key_x + math.copysign(3.7,x) + radius*x, y, 20+math.copysign(5.2,z)+radius*z)
            points.append(projection(t,w,h,p))

    def chain(vertices):
        rim = []
        for p in vertices:
            while len(rim) >= 2:
                a,b = rim[-2:]
                if (b[0]-a[0])*(p[1]-a[1]) > (b[1]-a[1])*(p[0]-a[0]):
                    break
                rim.pop()
            rim.append(p)
        return rim[:-1]

    points.sort()
    rim = chain(points)+chain(reversed(points))
    edges = list(zip(rim,rim[1:]+rim[:1]))
    for j in range(math.floor(min(y for x,y in rim)),math.ceil(max(y for x,y in rim))):
        cuts = [x+(u-x)*(j+0.5-y)/(v-y) for (x,y),(u,v) in edges if min(y,v) <= j+0.5 < max(y,v)]
        if not cuts:
            continue
        for i in range(math.ceil(min(cuts)-0.5),math.ceil(max(cuts)-0.5)):
            require(0 <= i < w and 0 <= j < h, "Key out of frame")
            yield 3*(j*w+i)


def confirm(t, rgb, w=W, h=H):
    require(len(rgb) == w*h*3, f"Short image at {t}")

    def hits(mask):
        count = 0
        for index in mask:
            r,g,b = rgb[index:index+3]
            count += r >= 125 and r > 1.65*g and r > 2*b
        return count

    # In profile the two keys can overlap. Check only unambiguous pixels.
    left, right = (set(switch_pixels(t,x,w,h)) for x in (-40,40))
    power, ivory = hits(left-right), hits(right-left)
    require(power >= 4 and ivory < 4, f"Key check failed in {t}, power={power}, ivory={ivory}")
    return power


def verify_media(root):
    still, movie = root/"Maree.png", root/"Maree.mp4"
    for target,log,n in [(still,"still.json",1),(movie,"movie.json",96)]:
        render = read(root/log)
        result = render["result"]
        require(render["exitCode"] == 0 and result["framesRendered"] == n
                and result["framesFailed"] == 0 and result["framesReused"] == 0
                and render["documentHash"] == read(root/"studio.json")["documentHash"], "Incomplete or wrong render")
        require(any(o["sha256"] == digest(target) for o in render["outputs"]), "Wrong output file")
    require(struct.unpack(">II",still.read_bytes()[16:24]) == (1600,1120),"Wrong still resolution")
    rgb = run("ffmpeg","-v","error","-threads","2","-i",still,"-pix_fmt","rgb24","-f","rawvideo","pipe:1")
    hits = confirm(0,rgb,1600,1120)
    streams = json.loads(run("ffprobe","-v","error","-show_streams","-of","json",movie))["streams"]
    stream, = streams
    require(int(stream["nb_frames"]) == 96 and stream["r_frame_rate"] == "24/1" and stream["codec_name"] == "h264"
            and stream["width"] == W and stream["height"] == H, "Wrong movie timing, codec or size")
    frames = []
    with subprocess.Popen(["ffmpeg","-v","error","-threads","2","-i",movie,"-pix_fmt","rgb24","-f","rawvideo","pipe:1"],
                          stdout=subprocess.PIPE) as decoder:
        try:
            for t in range(96):
                rgb = decoder.stdout.read(W*H*3)
                frames.append(dict(frame=t, redKeyHits=confirm(t,rgb), sha256=hashlib.sha256(rgb).hexdigest()))
            require(decoder.stdout.read(1) == b"" and decoder.wait(timeout=30) == 0,"Movie decode failed")
        finally:
            if decoder.poll() is None:
                decoder.kill()
    require(len({f["sha256"] for f in frames}) == 96, "Repeated decoded picture")
    write(root/"pictures.json",frames)
    return dict(still=dict(size=[1600,1120],sha256=digest(still),redKeyHits=hits,engine="pathtracer",spp=96,bounces=4),
                turntable=dict(size=[W,H],sha256=digest(movie),frames=96,fps=24,engine="raster",samples=4,
                               codec="h264",distinctDecoded=96,minRedKeyHits=min(f["redKeyHits"] for f in frames)))


def render(cli,root):
    report = read(root/"product.json")
    studio = root/"Studio.macpoly"
    require(digest(cli) == report["cliSHA256"] and digest(studio/"manifest.json") == report["studioManifest"],
            "Products or studio changed. Use a fresh output directory.")
    command(cli,root/"studio.json","validate",studio)
    command(cli,root/"still.json","render",studio,"--clip","Turn","--frame","0","--output",root/"Maree.png",
            "--engine","pathtracer","--spp","96","--bounces","4","--width","1600","--height","1120")
    command(cli,root/"movie.json","render",studio,"--clip","Turn","--range","0:95","--output",root/"Maree.mp4",
            "--format","mp4","--engine","raster","--samples","4","--width",str(W),"--height",str(H))
    require(digest(cli) == report["cliSHA256"],"CLI changed during rendering")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo",type=Path,default=ROOT)
    parser.add_argument("--products",type=Path,default=ROOT/".build/DerivedData/Build/Products/Release")
    parser.add_argument("--validator",type=Path,default=ROOT/".build/parity/tools/node_modules/gltf-validator")
    parser.add_argument("--blender",type=Path,default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--stable-blender",type=Path,default=ROOT/".build/parity/p16-root/stable/Blender.app/Contents/MacOS/Blender")
    parser.add_argument("--output",type=Path,required=True)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--no-render",action="store_true",help="Author, exchange and verify. Leave GPU work for later.")
    modes.add_argument("--render-only",action="store_true",help="Use an existing verified product from --no-render.")
    modes.add_argument("--verify-only",action="store_true",help="Recheck an existing run including its decoded frames.")
    args = parser.parse_args()
    output = args.output.resolve()
    cli = args.products.resolve()/"macpoly"
    if not args.render_only and not args.verify_only:
        build(args,cli,output)
    if not args.no_render:
        if not args.verify_only:
            render(cli,output)
        report = read(output/"product.json")
        native_checks(report["native"])
        require(report["native"] == read(output/"native.json"), "Native observations changed")
        require(report["studioManifest"] == digest(output/"Studio.macpoly/manifest.json"), "Studio changed")
        require(report["consumers"] == evidence(output,report["native"]), "Reader observations changed")
        for name in DIMENSIONS:
            package = "Original.macpoly" if name == "Original" else "Relocated/Maree.macpoly"
            require(report["delivery"][name]["manifest"] == digest(output/package/"manifest.json"),
                    "Native delivery changed")
            for fmt in ["glb","usdz"]:
                require(digest(output/f"{name}.{fmt}") == report["delivery"][name][fmt]["sha256"], "Delivery changed")
        report["media"] = verify_media(output)
        if args.verify_only and (output/"evidence.json").is_file():
            require(report == read(output/"evidence.json"), "Recorded delivery no longer matches")
        else:
            write(output/"evidence.json",report)
    print(output)


if __name__ == "__main__":
    main()
