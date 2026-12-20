"""Q30 BVH. Compare every sample with analytic transforms and independent Blender readers."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
FRAMES = 17
# Name, parent, offset cm, translation channels, intrinsic Euler order and any End Site.
JOINTS = [
    ("Pelvis","",(7,83,-6),True,"ZXY",None),
    ("Spine","Pelvis",(0,31,1),False,"YXZ",None),
    ("Hand","Spine",(31,20,4),True,"XYZ",(9,-2,4)),
    ("Ankle","Pelvis",(-9,-69,3),False,"YZX",(1,-4,11)),
]


def check(value,message):
    if not value:
        raise ValueError(message)


def write(path,obj):
    path.write_text(json.dumps(obj,indent=2,sort_keys=True,allow_nan=False)+"\n")


def values(i,f):
    u = math.pi*f/8
    return [[f*2,4*math.sin(u),2*math.cos(u),20*math.sin(u),f-9,22*f],
            [f+11,15*math.sin(u),f/3],
            [1+math.sin(u),0.5*f,-2,7*f+3,14*math.cos(u),f-2],
            [12*math.cos(u),-5*f+20,15*math.sin(u)+4]][i]


def signal(out):
    def row(sequence):
        return " ".join(map(str,sequence))

    def emit(stream,parent,tab):
        for name,p,offset,translated,order,tip in JOINTS:
            if p!=parent:
                continue
            def line(text):
                stream.write(tab+text+"\n")
            line(("ROOT " if not parent else "JOINT ")+name)
            line("{")
            line("  OFFSET "+row(offset))
            t = "6 Xposition Yposition Zposition " if translated else "3 "
            line("  CHANNELS "+t+row(c+"rotation" for c in order))
            if tip:
                line("  End Site")
                line("  {")
                line("    OFFSET "+row(tip))
                line("  }")
            emit(stream,name,tab+"  ")
            line("}")

    with (out/"Signal.bvh").open("x") as f:
        f.write("HIERARCHY\n")
        emit(f,"","")
        f.write(f"MOTION\nFrames: {FRAMES}\nFrame Time: 0.04\n")
        for frame in range(FRAMES):
            fields = []
            for i,(_,_,offset,has_position,_,_) in enumerate(JOINTS):
                channel = values(i,frame)
                if has_position:
                    channel[:3] = [v+w for v,w in zip(offset,channel[:3])]
                fields.extend(channel)
            f.write(row(fields)+"\n")


def analytic():
    """Compose ordered axis matrices independently, in centimetres."""
    def dot(a,b):
        return sum(x*y for x,y in zip(a,b))

    def rotate(m,v):
        return [dot(row,v) for row in m]

    def multiply(a,b):
        return [[dot(row,column) for column in zip(*b)] for row in a]

    def rotation(axis,angle):
        i = "XYZ".index(axis)
        j,k = (i+1)%3,(i+2)%3
        r = [[0]*3 for _ in range(3)]
        r[i][i] = 1
        r[j][j] = r[k][k] = math.cos(math.radians(angle))
        r[k][j] = math.sin(math.radians(angle))
        r[j][k] = -r[k][j]
        return r

    def add(a,b):
        return [x+y for x,y in zip(a,b)]

    result = []
    for f in range(FRAMES):
        heads,rotations = {"":[0,0,0]}, {"":rotation("X",0)}
        frame = {}
        for i,(name,parent,offset,translated,order,tip) in enumerate(JOINTS):
            fields = values(i,f)
            local = add(offset,fields[:3]) if translated else offset
            head = heads[name] = add(heads[parent],rotate(rotations[parent],local))
            basis = rotations[parent]
            for axis,angle in zip(order,fields[-3:]):
                basis = multiply(basis,rotation(axis,angle))
            rotations[name] = basis
            frame[name] = [v/100 for v in head]+[v for column in zip(*basis) for v in column]
            if tip:
                frame[name].extend(v/100 for v in add(head,rotate(basis,tip)))
        result.append(frame)
    return result


def consume(out):
    import bpy
    from mathutils import Matrix
    result = dict(version=bpy.app.version_string,build=bpy.app.build_hash.decode(),cases={})
    change = Matrix(((1,0,0),(0,0,1),(0,-1,0)))
    for name in ("Signal","Y","Z"):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        scene.render.fps,scene.render.fps_base = 25,1
        z = name=="Z"
        status = bpy.ops.import_anim.bvh(filepath=str(out/(name+".bvh")),frame_start=1,
                                        target="ARMATURE",global_scale=1 if z else 0.01,rotate_mode="NATIVE",
                                        axis_forward="Y" if z else "-Z",axis_up="Z" if z else "Y")
        check("FINISHED" in status,"Blender refused "+name)
        rig = bpy.context.object
        bones = rig.pose.bones
        frames = []
        for i in range(1,FRAMES+1):
            scene.frame_set(i)
            sample = {}
            for bone in bones:
                # Convert the world-space rest-to-pose rotation into native +Y up.
                basis = change @ rig.matrix_world.to_3x3()
                matrix = basis @ bone.matrix.to_3x3() @ bone.bone.matrix_local.to_3x3().inverted() @ basis.inverted()
                head = change @ (rig.matrix_world @ bone.head)
                sample[bone.name] = list(head)+[v for column in matrix.col for v in column]
                if not bone.children:
                    sample[bone.name].extend(change @ (rig.matrix_world @ bone.tail))
            frames.append(sample)
        result["cases"][name] = dict(frames=frames,parents={b.name:b.parent.name if b.parent else "" for b in bones})
        if name=="Signal":
            status = bpy.ops.export_anim.bvh(filepath=str(out/"Blender.bvh"),check_existing=False,
                                             global_scale=1,frame_start=1,frame_end=FRAMES,rotate_mode="ZYX",
                                             root_transform_only=False)
            check("FINISHED" in status,"Blender refused BVH export")
    write(out/"consumer.json",result)


def measure(sample):
    expected = analytic()
    check(sample["parents"] == {n:p for n,p,*_ in JOINTS},"Hierarchy changed")
    check(len(sample["frames"])==FRAMES,"Wrong sample count")
    if "fps" in sample:
        check(sample["fps"]==25 and set(sample["keyCounts"])=={FRAMES},"Timing or key loss")
    head,angle,tail = [],[],[]
    for a,b in zip(expected,sample["frames"],strict=True):
        check(a.keys()==b.keys(),"Joint set changed")
        for name,m in a.items():
            q = b[name]
            check(len(m)==len(q) and all(math.isfinite(x) for x in q),"Invalid pose")
            head.append(math.dist(m[:3],q[:3]))
            if len(m)>12:
                tail.append(math.dist(m[12:],q[12:]))
            for i in (3,6,9):
                x,y=m[i:i+3],q[i:i+3]
                length = math.hypot(*y)
                check(abs(length-1)<1e-5,"Basis length changed")
                dot = sum(j*k for j,k in zip(x,y))/length
                angle.append(math.degrees(math.acos(min(1,max(-1,dot)))))
    check(max(head+tail)<=1e-4 and max(angle)<=0.01,"BVH motion outside tolerance")
    return dict(maxHeadMeters=max(head),maxEndSiteMeters=max(tail),maxAxisDegrees=max(angle),
                headSamples=len(head),endSiteSamples=len(tail),axisSamples=len(angle))


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def verify(args,folder):
    lib=args.products.resolve()
    exe=folder/"mocap"
    sources = [HERE/"mocap.swift",HERE/"mocap.py"]
    paths = sources+[lib/f"libPoly{module}.a" for module in ("Core","Evaluation","Geometry","Storage","Exchange")]
    ids={p.name:digest(p) for p in paths}
    subprocess.run(["xcrun","swiftc","-j","1","-target","arm64-apple-macos15.0","-swift-version","6",
                    "-module-cache-path",folder/"cache","-parse-as-library","-I",lib,"-I",args.repo.resolve()/"Sources/PolyGeometry/include",
                    sources[0],"-L",lib,"-lPolyExchange","-lPolyStorage","-lPolyEvaluation","-lPolyCore","-lPolyGeometry",
                    "-lc++","-lz","-o",exe],check=True,timeout=120)
    report=dict(libraryAndScriptSHA256=ids,frameRate=25,frames=FRAMES,readers={})
    for label,blender,version,build in [("pinned",args.blender,"5.3.0","02f0899d78e3"),
                                        ("stable",args.stable_blender,"5.3.1","6dba84d904e6")]:
        case=folder/label
        case.mkdir()
        signal(case)
        subprocess.run([exe,case,"Signal"],check=True,timeout=60)
        with tempfile.TemporaryDirectory(dir=folder) as tmp,(case/"blender.log").open("x") as log:
            env={k:v for k,v in os.environ.items() if not k.startswith(("BLENDER_","PYTHON")) and k!="OCIO"}
            env.update(HOME=tmp,TMPDIR=tmp,BLENDER_USER_RESOURCES=tmp)
            subprocess.run([blender.resolve(),"-b","--factory-startup","--disable-autoexec","-t","1","--python-exit-code","1",
                            "--python",HERE/"mocap.py","--",case],env=env,cwd=tmp,stdout=log,stderr=subprocess.STDOUT,
                           check=True,timeout=120)
        subprocess.run([exe,case,"Blender"],check=True,timeout=60)
        native=json.loads((case/"Signal-native.json").read_text())
        reverse=json.loads((case/"Blender-native.json").read_text())
        b=json.loads((case/"consumer.json").read_text())
        check((b["version"],b["build"])==(version,build),"Blender executable changed")
        check(set(b["cases"])=={"Signal","Y","Z"},"Missing consumer")
        check(all(len(take["keyCounts"])==6 for take in [native,native["Y"],native["Z"]]),"Dropped channel")
        check(len(reverse["keyCounts"])==8,"Blender export channel count")
        for name in ["Y","Z","Signal","Blender"]:
            lines=(case/(name+".bvh")).read_text().splitlines()
            check(f"Frames: {FRAMES}" in lines and any(s.startswith("Frame Time:") and float(s.split(":")[1])==0.04
                                                      for s in lines),"Output sample timing")
        results={n:measure(take) for n,take in {"toNative":native,"nativeY":native["Y"],"nativeZ":native["Z"],
                                                "fromBlender":reverse,**b["cases"]}.items()}
        report["readers"][label]=dict(blender=version,build=build,measurements=results,
                                       files={p.name:digest(p) for p in sorted(case.glob("*.bvh"))})
    check(ids=={p.name:digest(p) for p in paths},"Libraries changed during verification")
    write(folder/"mocap.json",report)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--products",type=Path,default=ROOT/".build/DerivedData/Build/Products/Release")
    parser.add_argument("--blender",type=Path,default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--stable-blender",type=Path,default=ROOT/".build/parity/p16-root/stable/Blender.app/Contents/MacOS/Blender")
    parser.add_argument("--output",required=True,type=Path)
    parser.add_argument("--repo",type=Path,default=ROOT)
    args=parser.parse_args()
    folder=args.output.resolve()
    folder.mkdir(parents=True,exist_ok=False)
    verify(args,folder)
    print(folder/"mocap.json")


if __name__=="__main__":
    if "--" in sys.argv:
        consume(Path(sys.argv[sys.argv.index("--")+1]))
    else:
        main()
