"""Read only the GLB, USDZ and sample times. No native-evaluator inputs."""
import hashlib
import json
import math
from pathlib import Path
import sys
import zipfile

import bpy
from pxr import Usd, UsdGeom, UsdShade


TEXTURED = ("SisalCloth", "ScaleGlass", "IDPlate")
TRACK = ("TuningKnob", "Needle", "SisalCloth", "Tip")
NAMES = {*TEXTURED, *TRACK, "Cabinet"}
PARENTS = dict(Cabinet="Radio", SisalCloth="Radio", ScaleGlass="ControlPanel", IDPlate="Radio",
               TuningKnob="Tuning", Needle="ControlPanel", Tip="Radio", Tuning="ControlPanel", ControlPanel="Radio")


def xyz(v):
    return [v.x, v.z, -v.y]  # Blender world to Y-up metres.


def corners(points):
    return [[min(v), max(v)] for v in zip(*points)]


def blender(path, times):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps, scene.render.fps_base = 24, 1
    usd = path.suffix == ".usdz"
    if usd:
        # Keep the named Xforms. Blender's default merges them into "Mesh.001", etc.
        status = bpy.ops.wm.usd_import(filepath=str(path), merge_parent_xform=False,
                                      import_textures_mode="IMPORT_PACK")
    else:
        status = bpy.ops.import_scene.gltf(filepath=str(path))
    if "FINISHED" not in status:
        raise ValueError("Blender refused " + path.name)
    for name, parent in PARENTS.items():
        if scene.objects[name].parent != scene.objects[parent]:
            raise ValueError("Lost parent of " + name)
    objects = {k: scene.objects[k].children[0] if usd else scene.objects[k] for k in NAMES}
    scene.frame_set(0)
    textures = {}
    for name in TEXTURED:
        obj = objects[name]
        mat = obj.data.materials[0]
        shader, = [node for node in mat.node_tree.nodes if node.type == "BSDF_PRINCIPLED"]
        binding, = shader.inputs["Base Color"].links
        image = binding.from_node.image
        uv = obj.data.uv_layers.active
        loops = [[*xyz(obj.matrix_world @ obj.data.vertices[loop.vertex_index].co), *uv.data[i].uv]
                 for i, loop in enumerate(obj.data.loops)]
        textures[name] = dict(sha256=hashlib.sha256(image.packed_file.data).hexdigest(),
                              material=mat.name, size=list(image.size), corners=loops)
    samples = []
    bounds = {}
    for t in times:
        scene.frame_set(math.floor(t), subframe=t % 1)
        samples.append(dict(time=t, **{k: xyz(objects[k].matrix_world.translation) for k in TRACK}))
        if t % 24 == 0:
            obj = objects["Cabinet"]
            matrix = obj.matrix_world
            bounds[str(t)] = corners(xyz(matrix @ v.co) for v in obj.data.vertices)
    return dict(textures=textures, samples=samples, bounds=bounds, meshes=sum(o.type == "MESH" for o in scene.objects),
                fps=scene.render.fps/scene.render.fps_base)


def openusd(path, times):
    stage = Usd.Stage.Open(str(path))
    if (UsdGeom.GetStageUpAxis(stage), UsdGeom.GetStageMetersPerUnit(stage)) != ("Y", 1):
        raise ValueError("Unexpected USD space")
    if (stage.GetStartTimeCode(), stage.GetEndTimeCode(), stage.GetTimeCodesPerSecond()) != (0, 96, 24):
        raise ValueError("Unexpected USD timebase")
    objects = {o.GetName(): o for o in stage.Traverse() if o.GetName() in NAMES | PARENTS.keys()}
    for name,parent in PARENTS.items():
        if objects[name].GetParent().GetName() != parent:
            raise ValueError("Lost parent of " + name)
    meshes = {k: UsdGeom.Mesh(objects[k].GetChild("Mesh")) for k in NAMES}
    textures = {}
    cache = UsdGeom.XformCache(Usd.TimeCode(0))
    with zipfile.ZipFile(path) as archive:
        for name in TEXTURED:
            mesh = meshes[name]
            prim = mesh.GetPrim()
            material, _ = UsdShade.MaterialBindingAPI(prim).ComputeBoundMaterial()
            shader = UsdShade.Shader(material.ComputeSurfaceSource()[0])
            texture_node = shader.GetInput("diffuseColor").GetConnectedSource()[0]
            asset = texture_node.GetInput("file").Get()
            if not asset.resolvedPath:
                raise ValueError("Unresolved USDZ texture")
            image = archive.read(asset.path)
            matrix = cache.GetLocalToWorldTransform(prim)
            points = mesh.GetPointsAttr().Get()
            st = UsdGeom.PrimvarsAPI(prim).GetPrimvar("st")
            uv = st.ComputeFlattened()
            indices = mesh.GetFaceVertexIndicesAttr().Get()
            if st.GetInterpolation() not in ("vertex", "faceVarying"):
                raise ValueError("Unexpected UV interpolation")
            loops = [[*matrix.Transform(points[i]), *uv[k if st.GetInterpolation() == "faceVarying" else i]]
                     for k, i in enumerate(indices)]
            textures[name] = dict(sha256=hashlib.sha256(image).hexdigest(), material=material.GetPrim().GetName(),
                                  corners=loops)
    samples = []
    bounds = {}
    for t in times:
        cache = UsdGeom.XformCache(Usd.TimeCode(t))
        world = {k: cache.GetLocalToWorldTransform(m.GetPrim()) for k,m in meshes.items()}
        samples.append(dict(time=t, **{k:list(world[k].ExtractTranslation()) for k in TRACK}))
        if t % 24 == 0:
            bounds[str(t)] = corners(world["Cabinet"].Transform(p) for p in meshes["Cabinet"].GetPointsAttr().Get(t))
    return dict(textures=textures, samples=samples, bounds=bounds, meshes=sum(o.IsA(UsdGeom.Mesh) for o in stage.Traverse()),
                fps=stage.GetFramesPerSecond())


source, target = (Path(p) for p in sys.argv[sys.argv.index("--")+1:])
data = dict(blender=bpy.app.version_string, build=bpy.app.build_hash.decode(), usd=list(Usd.GetVersion()), cases={})
for stem,times in json.loads((source/"schedule.json").read_text()).items():
    glb, usd = source/(stem+".glb"), source/(stem+".usdz")
    data["cases"][stem] = dict(glb=blender(glb, times), usdz=blender(usd, times), openusd=openusd(usd, times))
target.write_text(json.dumps(data, allow_nan=False, sort_keys=True))
