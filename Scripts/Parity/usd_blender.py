"""Writes USD fixtures and measures USD files with the USD library inside Blender.

Blender --background --factory-startup --python-exit-code 1 --python Scripts/Parity/usd_blender.py -- write Fixtures/Parity/usd
Blender --background --factory-startup --python-exit-code 1 --python Scripts/Parity/usd_blender.py -- examples Examples Fixtures/Parity/usd/examples.json
"""
import json
import os
import struct
import sys
import tempfile
import zlib

import numpy
from pxr import Gf, Sdf, Usd, UsdGeom, UsdLux, UsdShade, UsdUtils, Vt


def measure(path):
    """Mesh count and world bounds in metres with Y up, from the points themselves."""
    stage = Usd.Stage.Open(path)
    # Files with motion only are read where they start.
    stage.SetEditTarget(stage.GetSessionLayer())
    for prim in stage.Traverse():
        for attribute in prim.GetAuthoredAttributes():
            if attribute.GetNumTimeSamples() and attribute.Get(Usd.TimeCode.Default()) is None:
                attribute.Set(attribute.Get(Usd.TimeCode.EarliestTime()))
    unit = UsdGeom.GetStageMetersPerUnit(stage)
    up = UsdGeom.GetStageUpAxis(stage)
    places = UsdGeom.XformCache(Usd.TimeCode.Default())
    low, high, count, points = [1e30] * 3, [-1e30] * 3, 0, 0
    for prim in Usd.PrimRange(stage.GetPseudoRoot(), Usd.TraverseInstanceProxies()):
        if not prim.IsA(UsdGeom.Mesh):
            continue
        count += 1
        values = UsdGeom.Mesh(prim).GetPointsAttr().Get(Usd.TimeCode.Default())
        points += len(values)
        matrix = places.GetLocalToWorldTransform(prim)
        # Bounds of placed boxes are looser than bounds of placed points, so place every point.
        block = numpy.array(values, dtype=float)
        placed = (numpy.c_[block, numpy.ones(len(block))] @ numpy.array(matrix))[:, :3] * unit
        if up == "Z":
            placed = placed[:, [0, 2, 1]] * [1, 1, -1]
        low = [min(a, b) for a, b in zip(low, placed.min(axis=0).tolist())]
        high = [max(a, b) for a, b in zip(high, placed.max(axis=0).tolist())]
    return {"meshes": count, "points": points, "low": low, "high": high}


def picture(path, color):
    """A 2 by 2 PNG."""
    def part(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\0" + bytes(color) * 2 for _ in range(2))
    with open(path, "wb") as file:
        file.write(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", 2, 2, 8, 2, 0, 0, 0))
                   + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b""))


def box(stage, path, size=1.0):
    mesh = UsdGeom.Mesh.Define(stage, path)
    s = size / 2
    mesh.CreatePointsAttr([(x * s, y * s, z * s) for z in (-1, 1) for y in (-1, 1) for x in (-1, 1)])
    mesh.CreateFaceVertexCountsAttr([4] * 6)
    mesh.CreateFaceVertexIndicesAttr([0, 2, 3, 1, 4, 5, 7, 6, 0, 1, 5, 4, 2, 6, 7, 3, 0, 4, 6, 2, 1, 3, 7, 5])
    mesh.CreateSubdivisionSchemeAttr("none")
    normals = [(0, 0, -1), (0, 0, 1), (0, -1, 0), (0, 1, 0), (-1, 0, 0), (1, 0, 0)]
    mesh.CreateNormalsAttr([n for n in normals for _ in range(4)])
    mesh.SetNormalsInterpolation("faceVarying")
    maps = UsdGeom.PrimvarsAPI(mesh)
    st = maps.CreatePrimvar("UVMap", Sdf.ValueTypeNames.TexCoord2fArray, "faceVarying")
    st.Set([(0, 0), (1, 0), (1, 1), (0, 1)])
    st.SetIndices(Vt.IntArray([0, 1, 2, 3] * 6))
    return mesh


def surface(stage, path, files):
    material = UsdShade.Material.Define(stage, path)
    material.CreateInput("shine", Sdf.ValueTypeNames.Float).Set(0.35)
    shader = UsdShade.Shader.Define(stage, path + "/Surface")
    shader.CreateIdAttr("UsdPreviewSurface")
    shader.CreateInput("clearcoat", Sdf.ValueTypeNames.Float).ConnectToSource(material.GetInput("shine"))
    reader = UsdShade.Shader.Define(stage, path + "/Reader")
    reader.CreateIdAttr("UsdPrimvarReader_float2")
    reader.CreateInput("varname", Sdf.ValueTypeNames.String).Set("UVMap")
    links = {"color": [("diffuseColor", "rgb", Sdf.ValueTypeNames.Color3f)],
             "packed": [("roughness", "g", Sdf.ValueTypeNames.Float), ("metallic", "b", Sdf.ValueTypeNames.Float)],
             "bump": [("normal", "rgb", Sdf.ValueTypeNames.Normal3f)],
             "glow": [("emissiveColor", "rgb", Sdf.ValueTypeNames.Color3f)]}
    for name, file in files.items():
        texture = UsdShade.Shader.Define(stage, f"{path}/{name}")
        texture.CreateIdAttr("UsdUVTexture")
        texture.CreateInput("file", Sdf.ValueTypeNames.Asset).Set(file)
        texture.CreateInput("wrapS", Sdf.ValueTypeNames.Token).Set("clamp")
        texture.CreateInput("wrapT", Sdf.ValueTypeNames.Token).Set("mirror")
        texture.CreateInput("st", Sdf.ValueTypeNames.Float2).ConnectToSource(reader.ConnectableAPI(), "result")
        if name == "color":
            texture.CreateInput("scale", Sdf.ValueTypeNames.Float4).Set((0.5, 0.25, 1, 1))
        for key, channel, kind in links[name]:
            shader.CreateInput(key, kind).ConnectToSource(texture.ConnectableAPI(), channel)
    material.CreateSurfaceOutput().ConnectToSource(shader.ConnectableAPI(), "surface")
    return material


def write(folder):
    os.makedirs(folder, exist_ok=True)
    with tempfile.TemporaryDirectory() as temporary:
        os.chdir(temporary)
        for name, color in {"color": (200, 40, 20), "packed": (0, 128, 255), "bump": (128, 128, 255), "glow": (9, 200, 9)}.items():
            picture(name + ".png", color)

        # A part in its own binary layer, with its material and images.
        part = Usd.Stage.CreateNew("part.usdc")
        UsdGeom.SetStageMetersPerUnit(part, 0.01)
        UsdGeom.SetStageUpAxis(part, "Z")
        root = UsdGeom.Xform.Define(part, "/Part")
        part.SetDefaultPrim(root.GetPrim())
        mesh = box(part, "/Part/Block", 100)
        material = surface(part, "/Part/Looks/Painted", {n: f"./{n}.png" for n in ("color", "packed", "bump", "glow")})
        UsdShade.MaterialBindingAPI.Apply(mesh.GetPrim()).Bind(material)
        part.Save()

        # The scene: centimetres with Z up, every kind of transform, copies, colors and lights.
        stage = Usd.Stage.CreateNew("scene.usdc")
        UsdGeom.SetStageMetersPerUnit(stage, 0.01)
        UsdGeom.SetStageUpAxis(stage, "Z")
        world = UsdGeom.Xform.Define(stage, "/World")
        stage.SetDefaultPrim(world.GetPrim())
        world.AddTranslateOp().Set((10, 20, 30))
        world.AddRotateZOp().Set(30)

        turned = UsdGeom.Xform.Define(stage, "/World/Turned")
        turned.AddTranslateOp().Set((200, 0, 0))
        pivot = turned.AddTranslateOp(opSuffix="pivot")
        pivot.Set((50, 0, 0))
        turned.AddRotateXYZOp().Set((20, 35, 50))
        turned.AddScaleOp().Set((1, 2, 0.5))
        turned.AddTranslateOp(opSuffix="pivot", isInverseOp=True)
        box(stage, "/World/Turned/Mesh", 100)

        placed = UsdGeom.Xform.Define(stage, "/World/Placed")
        matrix = Gf.Matrix4d().SetScale((1.5, 1.5, 1.5)) * Gf.Matrix4d().SetRotate(Gf.Rotation((1, 1, 0), 40)) * Gf.Matrix4d().SetTranslate((0, 300, 40))
        placed.AddTransformOp().Set(matrix)
        inner = box(stage, "/World/Placed/Mesh", 80)
        inner.AddRotateZYXOp().Set((10, 20, 30))
        inner.CreateDisplayColorAttr([(0.2, 0.4, 0.6)])

        for index in range(3):
            copy = stage.DefinePrim(f"/World/Copy{index}", "Xform")
            copy.GetReferences().AddReference("./part.usdc")
            copy.SetInstanceable(True)
            UsdGeom.XformCommonAPI(copy).SetTranslate((-200 * index, -300, 0))

        moving = UsdGeom.Xform.Define(stage, "/World/Moving")
        op = moving.AddTranslateOp()
        op.Set((0, 0, 200), 1)
        op.Set((0, 0, 400), 24)
        mirrored = box(stage, "/World/Moving/Mirrored", 60)
        mirrored.CreateOrientationAttr("leftHanded")

        reset = box(stage, "/World/Moving/Reset", 20)
        reset.AddTranslateOp().Set((500, 0, 0))
        reset.SetResetXformStack(True)

        hidden = box(stage, "/World/Hidden", 10)
        hidden.CreateVisibilityAttr("invisible")
        UsdGeom.Sphere.Define(stage, "/World/Ball").CreateRadiusAttr(5)
        lens = UsdGeom.Camera.Define(stage, "/World/Lens")
        lens.CreateFocalLengthAttr(41.91)
        lens.CreateHorizontalApertureAttr(20.955)
        lens.CreateClippingRangeAttr((10, 100000))
        lamp = UsdLux.RectLight.Define(stage, "/World/Lamp")
        lamp.CreateWidthAttr(200)
        lamp.CreateHeightAttr(100)
        lamp.CreateIntensityAttr(3)
        lamp.CreateExposureAttr(2)
        stage.Save()

        target = os.path.join(folder, "layers.usdz")
        if os.path.exists(target):
            os.remove(target)
        assert UsdUtils.CreateNewUsdzPackage("scene.usdc", target)
        with open(os.path.join(folder, "expected.json"), "w") as file:
            json.dump({"layers.usdz": measure(target)}, file, indent=1)


def examples(folder, target):
    found = {}
    for name in sorted(os.listdir(folder)):
        if name.endswith(".usdz"):
            found[name] = measure(os.path.join(folder, name))
            print(name, found[name]["meshes"], flush=True)
    with open(target, "w") as file:
        json.dump(found, file, indent=1)


arguments = [os.path.abspath(a) if i else a for i, a in enumerate(sys.argv[sys.argv.index("--") + 1:])]
{"write": write, "examples": examples}[arguments[0]](*arguments[1:])
