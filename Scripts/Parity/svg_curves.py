"""Compare editable SVG control data with analytic controls and Blender 5.3.1."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
DIMS = {
    "physical": ('width="160mm" height="90mm"', 0.160/640),
    "pixel": ('width="640" height="360"', 0.0254/90)
}
ART = """<svg xmlns="http://www.w3.org/2000/svg" {dimensions} viewBox="0 0 640 360">
  <g transform="translate(14 12) scale(1.2)">
    <path id="Plate" fill="#557799" d="M20 50 C 30 5 100 10 120 50 L120 90 L20 90 Z M180 40h60v50h-60z"/>
    <path id="Rail" fill="none" stroke="#22CC55" stroke-width="3" d="M 20 190 c 40 -30 70 40 110 20 C180 180 210 180 290 200"/>
  </g>
</svg>
"""
# For each path give source knots and explicit handles in SVG user coordinates.
CONTROLS = {
    ("Plate",0): (True, [(20,50),(120,50),(120,90),(20,90)], {(0,"outgoing"):(30,5),(1,"incoming"):(100,10)}),
    ("Plate",1): (True, [(180,40),(240,40),(240,90),(180,90)], {}),
    ("Rail",0): (False, [(20,190),(130,210),(290,200)], {(0,"outgoing"):(60,160),(1,"incoming"):(90,230),
        (1,"outgoing"):(180,180),(2,"incoming"):(210,180)})
}


def check(condition, error):
    if not condition:
        raise ValueError(error)


def save(path, obj):
    path.write_text(json.dumps(obj,indent=2,sort_keys=True,allow_nan=False)+"\n")


def blender(folder):
    import bpy
    check((bpy.app.version_string,bpy.app.build_hash.decode()) == ("5.3.1","6dba84d904e6"), "Expected pinned Blender")
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete()
    for case in DIMS:
        status = bpy.ops.import_curve.svg(filepath=str(folder/(case+".svg")))
        check(status == {"FINISHED"},"import_curve.svg")
        output = {}
        for obj in bpy.context.scene.objects:
            check(obj.type == "CURVE" and obj.name not in output,"expected named curves")
            def position(p):
                return list(obj.matrix_world @ p)
            splines = []
            for s in obj.data.splines:
                check(s.type == "BEZIER","Blender flattened a curve")
                splines.append(dict(closed=s.use_cyclic_u, points=[
                    dict(position=position(k.co),incoming=position(k.handle_left),outgoing=position(k.handle_right))
                    for k in s.bezier_points]))
            output[obj.name] = dict(splines=splines,colors=[list(m.diffuse_color) for m in obj.data.materials])
        save(folder/(case+"-blender.json"),output)
        for obj in list(bpy.context.scene.objects):
            bpy.data.objects.remove(obj,do_unlink=True)


def difference(a,b):
    check(len(a)==len(b),"dimension mismatch")
    return max(abs(x-y) for x,y in zip(a,b))


def color(rgb):
    def linear(x):
        return x/12.92 if x <= .04045 else ((x+.055)/1.055)**2.4
    return [linear(c/255) for c in rgb]+[1]


def native(cli,folder,case):
    source = folder/(case+".svg")
    package = folder/(case+".macpoly")
    args = [cli,"exchange","import",source,"--svg-curves","--output",package,"--json"]
    def run(*cmd):
        proc = subprocess.run(cmd,capture_output=True,timeout=60,text=True)
        check(proc.returncode == 0,proc.stdout+proc.stderr)
        return json.loads(proc.stdout)
    imported = run(*args)
    validated = run(cli,"validate",package,"--json")
    check(not validated["errors"] and imported["documentHash"],"native validation")
    refused = subprocess.run(args,capture_output=True,text=True,timeout=60)
    check(refused.returncode != 0 and json.loads(refused.stdout)["errors"],"destination must remain exclusive")
    check(run(cli,"validate",package,"--json")["documentHash"] == validated["documentHash"],"destination changed")
    scene = json.loads((package/"scene.json").read_text())
    objects = sorted(scene["objects"],key=lambda item: item["childOrder"])
    check(len(objects) == len(scene["geometrySources"]) == len(CONTROLS),"missing editable contour")
    for obj in objects:
        curve = scene["geometrySources"][obj["meshID"]]["curve"]
        check(curve["basis"] == "bezier","flattened native path")
        material = json.loads((package/"materials"/(obj["materialSlots"][0]+".json")).read_text())
        yield obj["name"],curve,material["baseColorFactor"]


def compare(cli,folder,case,unit):
    ref = json.loads((folder/(case+"-blender.json")).read_text())
    check(set(ref)=={"Plate","Rail"} and len(ref["Plate"]["splines"])==2 and len(ref["Rail"]["splines"])==1,
          "Blender multipart structure")
    records = list(native(cli,folder,case))
    metrics = dict(checkedKnots=0,checkedExplicitHandles=0,blenderVsNativeMeters=0,
                   maxNativeAnalyticMeters=0,maxFillLinearError=0,maxNativeStrokeLinearError=0)
    for (key,(closed,knots,handles)),(label,native_curve,native_color) in zip(CONTROLS.items(),records):
        name,part = key
        check(name in label,"path identity")
        other = ref[name]["splines"][part]
        check(closed == other["closed"] == native_curve["cyclic"] == native_curve["fill"],"close/fill mismatch")
        points = native_curve["points"]
        check(len(points)==len(knots)==len(other["points"]),"point count")
        if closed:
            fill = color((85,119,153))
            metrics["maxFillLinearError"] = max(metrics["maxFillLinearError"],difference(native_color,fill),
                                               difference(ref[name]["colors"][0],fill))
        else:
            metrics["maxNativeStrokeLinearError"] = difference(native_color,color((34,204,85)))
            check(abs(native_curve["bevelRadius"] - 1.8*unit)<1e-11,"stroke scale")
        metrics["checkedKnots"] += len(knots)
        metrics["checkedExplicitHandles"] += len(handles)
        for (i,attr),(x,y) in {(i,"position"):p for i,p in enumerate(knots)}.items() | handles.items():
            exact = [(x*1.2+14)*unit,(360-y*1.2-12)*unit,0]
            native_point = points[i][attr]
            metrics["maxNativeAnalyticMeters"] = max(metrics["maxNativeAnalyticMeters"],difference(native_point,exact))
            metrics["blenderVsNativeMeters"] = max(metrics["blenderVsNativeMeters"],
                                                    difference(other["points"][i][attr],native_point))
    check(metrics["maxNativeAnalyticMeters"] < 1e-11,metrics)
    check(metrics["blenderVsNativeMeters"] < 2.5e-5,metrics)
    check(max(metrics["maxFillLinearError"],metrics["maxNativeStrokeLinearError"])<1e-6,metrics)
    metrics["blenderStrokeMaterialCount"] = len(ref["Rail"]["colors"])
    return metrics


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli",type=Path,default=ROOT/".build/DerivedData/Build/Products/Release/macpoly")
    parser.add_argument("--blender",type=Path,default=ROOT/".build/parity/p16-root/stable/Blender.app/Contents/MacOS/Blender")
    parser.add_argument("--output",type=Path,required=True)
    args = parser.parse_args()
    out, cli = args.output.resolve(), args.cli.resolve()
    out.mkdir(parents=True,exist_ok=False)
    for case,(dimensions,_) in DIMS.items():
        (out/(case+".svg")).write_text(ART.format(dimensions=dimensions))
    with (out/"blender.log").open("wb") as log:
        subprocess.run([args.blender.resolve(),"-b","--factory-startup","--disable-autoexec","-t","1",
                        "--python-exit-code","1","--python",Path(__file__).resolve(),"--",out],
                       stdout=log,stderr=subprocess.STDOUT,check=True,cwd=out,timeout=90)
    report = dict(blender="5.3.1 6dba84d904e6",operator="import_curve.svg",sizing="90 dpi and mm",
                  tests={case:compare(cli,out,case,unit) for case,(_,unit) in DIMS.items()})
    report["sha256"] = {p.name:hashlib.sha256(p.read_bytes()).hexdigest()
                        for p in [cli,Path(__file__).resolve(),out/"physical.svg",out/"pixel.svg"]}
    report["validatedAndRefusedOverwrite"] = True
    (out/"invalid.svg").write_text('<svg viewBox="0 0 50 50"><path d="M0 0L50 0L50 50L0 50Z M10 10h20v10h-20Z"/></svg>')
    destination = out/"rejected.macpoly"
    refusals = {}
    for path,extra in [("invalid.svg",[]),("physical.svg",["--svg-curves"]),("pixel.svg",["--root",str(out)]),
                       ("other.ply",[])]:
        command = [cli,"exchange","import",out/path,"--svg-curves","--output",destination,"--json",*extra]
        proc = subprocess.run(command,capture_output=True,timeout=60,text=True)
        code = json.loads(proc.stdout)["errors"][0]["code"]
        check(proc.returncode != 0 and not destination.exists(), "failed import changed destination")
        if path != "invalid.svg":
            check(code == "cli.exchange.arguments","flag did not fail during argument validation")
        refusals[path] = code
    report["refusals"] = refusals
    save(out/"report.json",report)
    print(out/"report.json")


if __name__ == "__main__":
    if "--" in sys.argv:
        blender(Path(sys.argv[-1]))
    else:
        main()
