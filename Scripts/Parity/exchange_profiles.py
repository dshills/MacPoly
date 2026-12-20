"""Q30 independent consumers. Called in a fresh Blender process."""
from pathlib import Path
import json
import sys
import bpy
from pxr import Usd, UsdGeom, UsdShade

base = Path(sys.argv[-1]).resolve()
summary = {}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def near(point, expected, tolerance=1e-4):
    require(max(abs(a-b) for a, b in zip(point, expected)) < tolerance, (point, expected))


for ext in ("glb", "gltf", "obj"):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    asset = "Pane." + ext
    file = str(base / asset)
    result = bpy.ops.wm.obj_import(filepath=file) if ext == "obj" else bpy.ops.import_scene.gltf(filepath=file)
    require("FINISHED" in result, file)
    obj, = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    points = [obj.matrix_world @ v.co for v in obj.data.vertices]
    near([min(p[i] for p in points) for i in range(3)], (1, -4.25, 1.5))
    near([max(p[i] for p in points) for i in range(3)], (3, -3.75, 2.5))
    require(len(obj.data.uv_layers) == 1, "missing UV")
    if ext != "obj":
        require(obj.parent and obj.parent.matrix_world.determinant() < 0, "missing reflection")
    mat = obj.data.materials[0]
    shader = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    rgba = [*shader.inputs["Base Color"].default_value[:3], shader.inputs["Alpha"].default_value]
    near(rgba, (0.8, 0.3, 0.1, 0.6))
    summary[asset] = dict(rgba=rgba, vertices=len(points))
    if ext in ("glb", "gltf"):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        arm = "Arm." + ext
        require("FINISHED" in bpy.ops.import_scene.gltf(filepath=str(base / arm)), arm)
        obj, = [o for o in bpy.context.scene.objects if o.type == "MESH" and o.data.shape_keys]
        skeleton = obj.find_armature()
        require(skeleton and len(skeleton.data.bones) == 3, "missing skin")
        keys = obj.data.shape_keys.key_blocks
        require(len(keys) == 2 and abs(keys[1].value - 0.25) < 1e-5, "missing morph")
        summary[arm] = dict(joints=len(skeleton.data.bones), weight=keys[1].value)

for asset in ("Pane.usda", "Pane.usdc", "Pane.usd", "Pane.usdz", "Design.usda"):
    stage = Usd.Stage.Open(str(base / asset))
    require(UsdGeom.GetStageMetersPerUnit(stage) == 1 and UsdGeom.GetStageUpAxis(stage) == "Y", asset)
    if asset == "Pane.usd":
        require(len(stage.GetRootLayer().subLayerPaths) == 1, "missing sublayer")
    if asset == "Design.usda":
        variants = stage.GetDefaultPrim().GetVariantSets().GetVariantSet("design")
        require(variants.GetVariantNames() == ["Pane", "Wide"] and variants.GetVariantSelection() == "Wide", asset)
    prim, = [p for p in stage.Traverse() if p.IsA(UsdGeom.Mesh)]
    mat, _ = UsdShade.MaterialBindingAPI(prim).ComputeBoundMaterial()
    opacity = mat.GetPrim().GetChild("PreviewSurface").GetAttribute("inputs:opacity").Get()
    near([opacity], [0.6])
    cache = UsdGeom.BBoxCache(Usd.TimeCode.Default(), [UsdGeom.Tokens.default_])
    bounds = cache.ComputeWorldBound(prim).ComputeAlignedRange()
    near(bounds.GetMidpoint(), (2,2,4))
    near(bounds.GetSize(), (4 if asset == "Design.usda" else 2,1,0.5))
    summary[asset] = dict(prim=str(prim.GetPath()), size=list(bounds.GetSize()), opacity=opacity)
summary["blender"] = bpy.app.version_string
(base / "readback.json").write_text(json.dumps(summary, indent=2))
print("Q30 independent readback passed", len(summary)-1, "artifacts")

# Independent incoming assets, geometry and transforms specified in the
# consumer's native spaces. The companion CLI probe reimports each as a copy.
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.mesh.primitive_cube_add(size=2, location=(2, -4, 2), scale=(1, 0.25, 0.5))
bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
for suffix, mode in [("glb", "GLB"), ("gltf", "GLTF_SEPARATE")]:
    require("FINISHED" in bpy.ops.export_scene.gltf(filepath=str(base / ("Foreign." + suffix)),
            export_format=mode, export_animations=False), suffix)
require("FINISHED" in bpy.ops.wm.obj_export(filepath=str(base / "Foreign.obj")), "obj")
for ext in ["usd", "usdc", "usda"]:
    stage = Usd.Stage.CreateNew(str(base / ("Foreign." + ext)))
    UsdGeom.SetStageMetersPerUnit(stage, 1)
    UsdGeom.SetStageUpAxis(stage, "Y")
    triangle = UsdGeom.Mesh.Define(stage, "/Triangle")
    triangle.CreatePointsAttr([(1,1.5,3.75), (3,1.5,4.25), (1,2.5,4.25)])
    triangle.CreateFaceVertexCountsAttr([3])
    triangle.CreateFaceVertexIndicesAttr([0,1,2])
    triangle.CreateSubdivisionSchemeAttr("none")
    stage.SetDefaultPrim(triangle.GetPrim())
    stage.GetRootLayer().Save()
from pxr import UsdUtils
require(UsdUtils.CreateNewUsdzPackage(str(base / "Foreign.usda"), str(base / "Foreign.usdz")), "usdz")
