#!/usr/bin/env python3
"""Supplemental W01 curved sheet. A diagnostic, never a substitute for paired campaign.py."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
STAGES = ("mirror", "array", "subdivide", "stack", "edited", "applied")
BUILDS = {"5.3.0": "02f0899d78e3", "5.3.1": "6dba84d904e6"}


def check(ok, message):
    if not ok:
        raise ValueError(message)


def write(path, data):
    path.write_text(json.dumps(data, allow_nan=False, indent=2, sort_keys=True)+"\n")


def make_sheet(book, crease):
    import bpy
    import numpy as np
    # Same analytic surface and right-atlas offset as the P00 curved recipe.
    spec = book["cases"]["curved"]
    n,m = spec["quads"]
    sx,sz = spec["size"]
    u,v = np.meshgrid(np.arange(n+1)/n,np.arange(m+1)/m)
    x,z = (u.ravel()-0.5)*sx, (v.ravel()-0.5)*sz
    px = math.radians(book["seed"] % 360)
    pz = math.radians((book["seed"]*2654435761 % (1<<32)) % 360)
    fx,fz = 6*math.pi/sx, 4*math.pi/sz
    y = spec["height"] * (0.6*np.sin(x*fx+px)*np.cos(z*fz+pz) + 0.4*np.sin((x+z)*fx*0.5+pz))
    coords = np.column_stack([x+spec["translateX"],-z,y]).astype(np.float32)
    a = np.arange(len(x),dtype=np.int32).reshape(u.shape)[:-1,:-1].ravel()
    faces = np.column_stack([a,a+n+1,a+n+2,a+1])
    mesh = bpy.data.meshes.new("Curved")
    mesh.vertices.add(len(coords))
    mesh.vertices.foreach_set("co",coords.ravel())
    mesh.loops.add(faces.size)
    mesh.loops.foreach_set("vertex_index",faces.ravel())
    mesh.polygons.add(len(faces))
    mesh.polygons.foreach_set("loop_start",4*np.arange(len(faces),dtype=np.int32))
    mesh.update(calc_edges=True)
    check(not mesh.validate(),"Input required repair")
    uv = np.column_stack([u.ravel(),1-v.ravel()])[faces].astype(np.float32)
    uv[uv[:,:,0].min(axis=1)>=spec["seamU"],:,0] += 0.25
    mesh.uv_layers.new().uv.foreach_set("vector",uv.ravel())
    pairs = get(mesh.edges,"vertices",2,dtype=np.int32)
    edge_u = u.ravel()[pairs]
    mesh.edges.foreach_set("use_seam",(edge_u==spec["seamU"]).all(axis=1))
    if crease:
        attr = mesh.attributes.new("crease_edge","FLOAT","EDGE")
        attr.data.foreach_set("value",(edge_u==0.25).all(axis=1).astype(np.float32))
    mesh.update()
    return mesh


def get(domain, field, *shape, dtype=None):
    import numpy as np
    values = np.empty((len(domain),*shape),dtype=dtype or np.float32)
    domain.foreach_get(field,values.ravel())
    return values


def install(obj,stage):
    if stage in ("stack","mirror"):
        mirror = obj.modifiers.new("Mirror","MIRROR")
        mirror.use_mirror_merge = False
        mirror.use_axis = (True,False,False)
    if stage in ("stack","array"):
        array = obj.modifiers.new("Array","ARRAY")
        array.use_relative_offset = False
        array.use_constant_offset = True
        array.constant_offset_displace = (3,0,0)
        array.use_merge_vertices = False
        array.count = 4
    if stage in ("stack","subdivide"):
        sub = obj.modifiers.new("Subdivision","SUBSURF")
        sub.subdivision_type = "CATMULL_CLARK"
        sub.levels = 1
        sub.use_limit_surface = False
        sub.uv_smooth = "NONE"
        sub.boundary_smooth = "ALL"
        sub.use_creases = True


def reference(directory, book, crease):
    import bpy
    import numpy as np
    bpy.ops.wm.read_factory_settings(use_empty=True)
    source = make_sheet(book,crease)
    scene = bpy.context.scene
    rows = []
    for name in STAGES:
        if name not in ("edited","applied"):
            obj = bpy.data.objects.new("Grid",source)
            scene.collection.objects.link(obj)
            bpy.context.view_layer.update()
        start = time.perf_counter_ns()
        if name == "applied":
            # Equivalent to Apply All. Populate a genuine editable datablock and
            # replace the base before discarding the procedural stack.
            committed = bpy.data.meshes.new_from_object(evaluated,preserve_all_data_layers=True,depsgraph=graph)
            obj.data = committed
            obj.modifiers.clear()
            bpy.context.view_layer.update()
            mesh = obj.data
        else:
            if name == "edited":
                obj.modifiers["Mirror"].use_axis = (False,True,False)  # Native Z is Blender -Y.
            else:
                install(obj,name)
            graph = bpy.context.evaluated_depsgraph_get()
            evaluated = obj.evaluated_get(graph)
            mesh = evaluated.data
        counts = [len(d) for d in [mesh.vertices,mesh.edges,mesh.polygons,mesh.loops]]
        published = time.perf_counter_ns()
        xyz = get(mesh.vertices,"co",3).astype(np.float64)[:,[0,2,1]]
        xyz[:,2] *= -1
        uv = get(mesh.uv_layers.active.uv,"vector",2)
        uv[:,1] = 1-uv[:,1]
        sums = [*xyz.sum(axis=0),*uv.sum(axis=0,dtype=np.float64)]
        done = time.perf_counter_ns()
        rows.append(dict(name=name,publishNS=published-start,readNS=done-published,countVEFC=counts,readSums=sums))

        # Detailed readback and matching are excluded from both durations.
        flags = get(mesh.edges,"use_edge_sharp",dtype=np.bool_).astype(np.int32)
        flags += 2*get(mesh.edges,"use_seam",dtype=np.bool_)
        attr = mesh.attributes.get("crease_edge")
        if attr:
            weights = get(attr.data,"value")
            check(np.isin(weights,[0,1]).all(),"Nonbinary reference crease")
            flags += 4*(weights != 0)
        edges = np.column_stack([get(mesh.edges,"vertices",2,dtype=np.int32),flags])
        check((get(mesh.polygons,"loop_total",dtype=np.int32) == 4).all(),"Non-quad")
        faces = np.column_stack([get(mesh.loops,"vertex_index",dtype=np.int32).reshape(-1,4),
                                 get(mesh.polygons,"material_index",dtype=np.int32)])
        outgoing = edges[get(mesh.loops,"edge_index",dtype=np.int32),:2]
        check(np.array_equal(np.sort(outgoing,axis=1),np.sort(np.column_stack([
            faces[:,:4].ravel(), np.roll(faces[:,:4],-1,axis=1).ravel()]),axis=1)), "Wrong reference corner edge")
        normals = get(mesh.polygons,"normal",3).astype(np.float64)[:,[0,2,1]]
        normals[:,2] *= -1
        np.savez(directory/(name+".npz"),xyz=xyz,edges=edges,faces=faces,uv=uv.reshape(-1,4,2),normals=normals)
        if name not in ("stack","edited"):
            bpy.data.objects.remove(obj,do_unlink=True)
    write(directory/"reference.json",dict(version=bpy.app.version_string,build=bpy.app.build_hash.decode(),rows=rows))


def load_native(path):
    import numpy as np
    with path.open("rb") as stream:
        def array(dtype,*shape):
            return np.fromfile(stream,dtype=dtype,count=math.prod(shape)).reshape(shape)
        nv,ne,nf = map(int,array("<u4",3))
        data = dict(xyz=array("<f8",nv,3),edges=array("<i4",ne,3),faces=array("<i4",nf,5),
                    uv=array("<f4",nf,4,2),normals=array("<f8",nf,3))
        check(not stream.read(1),"Trailing native records")
        return data


def labels(xyz,edges):
    """Overlapping X copies and Z reflection rule out nearest-point matching.
    Partition the actual edge graph, then identify copies by integer X centre
    and sign of the Z/height moment. No UVs or seam flags participate.
    """
    import numpy as np
    parent = np.arange(len(xyz),dtype=np.int32)
    pairs = edges[:,:2]
    for _ in range(64):
        left,right = parent[pairs[:,0]],parent[pairs[:,1]]
        unequal = left != right
        if not unequal.any():
            break
        a,b = left[unequal],right[unequal]
        np.minimum.at(parent,np.maximum(a,b),np.minimum(a,b))
        while not np.array_equal(parent,parent[parent]):
            parent = parent[parent]
    else:
        raise ValueError("Component labelling failed")
    _,index,counts = np.unique(parent,return_inverse=True,return_counts=True)
    centre = np.bincount(index,xyz[:,0])/counts
    moment = np.bincount(index,xyz[:,1]*xyz[:,2])/counts
    check((np.abs(centre-centre.round())<1e-5).all() and (np.abs(moment)>1e-7).all(),"Ambiguous copy")
    token = 2*centre.round().astype(np.int32)+(moment>0)
    check(len(np.unique(token))==len(token),"Ambiguous component labels")
    return token[index],len(token)


def canonical(data,n,stage,crease):
    import numpy as np
    xyz,edges,faces,uv,normals = [data[k] for k in ("xyz","edges","faces","uv","normals")]
    check(np.isfinite(xyz).all() and np.isfinite(uv).all(),"Nonfinite vertex or corner value")
    for ids in (edges[:,:2],faces[:,:4]):
        check(ids.min()>=0 and ids.max()<len(xyz),"Invalid index")
    component,count = labels(xyz,edges)
    copies = {"mirror":2,"array":4,"subdivide":1}.get(stage,8)
    divisions = n if stage in ("mirror","array") else n*2
    check(count==copies,"Wrong connected component count")
    centres = {"mirror":[-2,2], "array":[2,5,8,11], "subdivide":[2],
               "stack":[-2,1,2,4,5,7,8,11]}.get(stage,[2,2,5,5,8,8,11,11])
    check((np.sort(np.unique(component)//2) == centres).all(),"Unexpected copy placement or stale first modifier")
    # Independently verify the atlas discontinuity and that only the vertical
    # centreline edges have both endpoints on it.
    low,high = np.full(len(xyz),np.inf),np.full(len(xyz),-np.inf)
    np.minimum.at(low,faces[:,:4],uv[:,:,0])
    np.maximum.at(high,faces[:,:4],uv[:,:,0])
    split = (high-low) > 1e-6
    check(split.sum() == copies*(divisions+1) and np.allclose(low[split],0.5,rtol=0,atol=1e-6)
          and np.allclose(high[split],0.75,rtol=0,atol=1e-6),"Missing or changed UV split")
    check(np.array_equal(split[edges[:,:2]].all(axis=1),(edges[:,2]&2)!=0),"Seam and atlas disagree")
    check([len(xyz),len(edges),len(faces)]==[copies*(divisions+1)**2,copies*2*divisions*(divisions+1),
                                             copies*divisions**2],"Unexpected topology counts")
    # Index only by the grid projection, retaining full precision for actual comparisons.
    grid = np.rint(xyz[:,[0,2]]*4096).astype(np.int32)
    groups = np.column_stack([component,grid])
    order = np.lexsort(groups.T)
    keys = groups[order]
    check((keys[1:]!=keys[:-1]).any(axis=1).all(),"Duplicate vertex within a component")
    inverse = np.empty(len(keys),dtype=np.int32)
    inverse[order] = np.arange(len(keys))
    pairs = np.sort(inverse[edges[:,:2]],axis=1)
    sorted_edges = np.column_stack([pairs,edges[:,2]])[np.lexsort(pairs.T)]
    check((sorted_edges[1:,:2]!=sorted_edges[:-1,:2]).any(axis=1).all(),"Duplicate edge")
    seams = int(np.count_nonzero(edges[:,2]&2))
    creases = int(np.count_nonzero(edges[:,2]&4))
    check(seams==copies*divisions and creases==int(crease)*copies*divisions,
          f"Edge propagation, seams={seams}, creases={creases}, expected length={copies*divisions}")
    rings = inverse[faces[:,:4]]
    cycle = (np.argmin(rings,axis=1)[:,None]+np.arange(4))%4
    rings = np.take_along_axis(rings,cycle,axis=1)
    uv = np.take_along_axis(uv,cycle[:,:,None],axis=1)
    rows = np.lexsort(rings.T)
    sorted_faces = np.column_stack([rings,faces[:,4]])[rows]
    check((sorted_faces[1:,:4]!=sorted_faces[:-1,:4]).any(axis=1).all(),"Duplicate face")
    lengths = np.linalg.norm(normals,axis=1)
    check((np.abs(lengths-1)<1e-4).all(),"Invalid normal length")
    return (keys,xyz[order],sorted_edges,sorted_faces,uv[rows],(normals/lengths[:,None])[rows],
            dict(components=count,seams=seams,creases=creases))


def compare(native,oracle):
    import numpy as np
    for index,name in [(0,"vertex keys"),(2,"edge incidence or flags"),(3,"winding or material slot"),(6,"counts")]:
        check(np.array_equal(native[index],oracle[index]),f"Different {name}")
    pos = float(np.linalg.norm(native[1]-oracle[1],axis=1).max())
    uv = float(np.linalg.norm(native[4]-oracle[4],axis=2).max())
    dot = (native[5]*oracle[5]).sum(axis=1)
    angle = math.degrees(math.acos(float(np.clip(dot.min(),-1,1))))
    check(pos<=1e-5 and uv<=1e-5 and angle<=0.1,f"Deviation position={pos} m UV={uv} normal={angle}°")
    return dict(maxPositionMeters=pos,maxUV=uv,maxNormalDegrees=angle,**native[6])


def verify(directory,n,crease):
    import numpy as np
    results = {}
    for name in STAGES:
        try:
            native = canonical(load_native(directory/(name+".mesh")),n,name,crease)
            with np.load(directory/(name+".npz")) as data:
                oracle = canonical(data,n,name,crease)
            results[name] = compare(native,oracle)
            del native,oracle
        except ValueError as e:
            raise ValueError(f"{name}: {e}") from e
    write(directory/"verified.json",results)


def summarize(native,blender,verified):
    check(BUILDS.get(blender["version"])==blender["build"],"Unrecognized Blender build")
    check([r["name"] for r in native]==[r["name"] for r in blender["rows"]]==list(STAGES),"Stage order")
    check(set(verified)==set(STAGES),"Missing verification")
    for side in (native,blender["rows"]):
        for event in side:
            check(event["publishNS"]>0 and event["readNS"]>0,"Invalid timing")
            check(len(event["readSums"])==5 and all(math.isfinite(x) for x in event["readSums"]),"Invalid consumer")
        check(side[-1]["readSums"]==side[-2]["readSums"],"Apply changed the evaluated mesh")
    for a,b in zip(native,blender["rows"]):
        check(a["countVEFC"]==b["countVEFC"],"Count mismatch")
        if a["name"]!="applied":
            check(a["counters"]==[1,0,1,0],"Unexpected resident result or missing materialization")
        nv,_,_,nc = a["countVEFC"]
        for x,y,count in zip(a["readSums"],b["readSums"],[nv,nv,nv,nc,nc]):
            check(abs(x-y)<=count*1e-5,"Consumer read different data")
    return dict(native=native,blender=blender,verified=verified)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--repo",type=Path,default=ROOT)
    p.add_argument("--products",type=Path)
    p.add_argument("--blender",type=Path,default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    p.add_argument("--output",required=True,type=Path)
    p.add_argument("--blocks",type=int,default=1,choices=range(1,51),metavar="N")
    p.add_argument("--blender-first",action="store_true")
    p.add_argument("--sizes",type=int,choices=(32,128),nargs="+",default=[32,128])
    p.add_argument("--crease",action="store_true",help="Add a fully creased vertical edge run at u=0.25.")
    args=p.parse_args()
    root = args.repo.resolve()
    products = args.products.resolve() if args.products else root/".build/DerivedData/Build/Products/Release"
    source = root/"Fixtures/Parity/Recipes/v1.json"
    book = json.loads(source.read_text())
    check(book["cases"]["curved"]["quads"]==[128,128],"Unexpected source recipe")
    out = args.output.resolve()
    out.mkdir(parents=True,exist_ok=False)
    paths = [HERE/"curved.py",HERE/"curved.swift",source,args.blender.resolve()]
    paths += [products/("libPoly"+lib+".a") for lib in ["Geometry","Evaluation","Core"]]

    def digest():
        return {path.name:hashlib.sha256(path.read_bytes()).hexdigest() for path in paths}

    identity = digest()
    report = dict(sha256=identity, crease=args.crease, cases=[],diagnosticOnly=True,
                  recipe=book["cases"]["curved"],seed=book["seed"])
    with tempfile.TemporaryDirectory(dir=out) as temp:
        work = Path(temp)
        native = work/"candidate"
        subprocess.run(["xcrun","swiftc","-O","-j","1","-target","arm64-apple-macos15.0","-swift-version","6",
                        "-module-cache-path",work/"cache","-I",products,"-I",root/"Sources/PolyGeometry/include",
                        "-L",products,"-lPolyEvaluation","-lPolyCore","-lPolyGeometry","-lc++","-lz",
                        HERE/"curved.swift","-o",native],check=True)
        for block in range(args.blocks):
            for n in args.sizes:
                recipe = dict(seed=book["seed"],cases=dict(curved=dict(book["cases"]["curved"],quads=[n,n])))
                order = ["blender","native"] if args.blender_first!=(block%2==1) else ["native","blender"]
                with tempfile.TemporaryDirectory(dir=work) as case:
                    folder = Path(case)
                    write(folder/"recipe.json",recipe)
                    env = {k:v for k,v in os.environ.items() if not k.startswith(("BLENDER_","PYTHON")) and k!="OCIO"}
                    env.update(HOME=case,TMPDIR=case,BLENDER_USER_RESOURCES=case)
                    with (out/f"{n}-{block}.log").open("x") as log:
                        for phase in [*order,"verify"]:
                            cmd = [native,folder] if phase=="native" else [
                                args.blender.resolve(),"-b","--factory-startup","--disable-autoexec","--python-exit-code","1",
                                "--python",HERE/"curved.py","--",folder,phase]
                            if args.crease:
                                cmd.append("--crease")
                            subprocess.run(cmd,cwd=case,env=env,stdout=log,stderr=subprocess.STDOUT,timeout=300,check=True)
                    observations = summarize(*(json.loads((folder/(key+".json")).read_text())
                                               for key in ["native","reference","verified"]))
                    report["cases"].append(dict(block=block,n=n,order=order,**observations))
    check(identity==digest(),"Candidate changed during comparison")
    write(out/"curved.json",report)
    print(out/"curved.json")


if __name__ == "__main__":
    if "--" in sys.argv:
        path,phase,*options = sys.argv[sys.argv.index("--")+1:]
        path = Path(path)
        book = json.loads((path/"recipe.json").read_text())
        if phase=="blender":
            reference(path,book,"--crease" in options)
        elif phase=="verify":
            verify(path,book["cases"]["curved"]["quads"][0],"--crease" in options)
        else:
            raise ValueError("Unknown Blender phase")
    else:
        main()
