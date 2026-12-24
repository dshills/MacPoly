"""Writes USD fixtures and measures USD files with the USD library inside Blender.

Blender --background --factory-startup --python-exit-code 1 --python Scripts/Parity/usd_blender.py -- write Fixtures/Parity/usd
Blender --background --factory-startup --python-exit-code 1 --python Scripts/Parity/usd_blender.py -- motion Fixtures/Parity/usd
Blender --background --factory-startup --python-exit-code 1 --python Scripts/Parity/usd_blender.py -- examples Examples Fixtures/Parity/usd/examples.json
"""
import json
import math
import os
import struct
import sys
import tempfile
import zlib

import numpy
from pxr import Gf, Sdf, Usd, UsdGeom, UsdLux, UsdShade, UsdSkel, UsdUtils, Vt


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


def deformed(stage, times):
    """World positions of every mesh point at each time, worked out by the USD library itself."""
    unit, up = UsdGeom.GetStageMetersPerUnit(stage), UsdGeom.GetStageUpAxis(stage)
    result = {}
    for time in times:
        cache, places = UsdSkel.Cache(), UsdGeom.XformCache(time)
        for prim in Usd.PrimRange(stage.GetPseudoRoot(), Usd.TraverseInstanceProxies()):
            if prim.IsA(UsdSkel.Root):
                cache.Populate(UsdSkel.Root(prim), Usd.TraverseInstanceProxies())
        found = []
        for prim in Usd.PrimRange(stage.GetPseudoRoot(), Usd.TraverseInstanceProxies()):
            if not prim.IsA(UsdGeom.Mesh):
                continue
            points = UsdGeom.Mesh(prim).GetPointsAttr().Get(time)
            matrix = places.GetLocalToWorldTransform(prim)
            query = cache.GetSkinningQuery(prim)
            if query:
                bones = UsdSkel.BindingAPI(prim).GetInheritedSkeleton()
                skeleton = cache.GetSkelQuery(bones)
                if query.HasBlendShapes():
                    weights = query.GetBlendShapeMapper().Remap(skeleton.GetAnimQuery().ComputeBlendShapeWeights(time))
                    shapes = UsdSkel.BlendShapeQuery(UsdSkel.BindingAPI(prim))
                    parts, indices, subs = shapes.ComputeSubShapeWeights(weights)
                    shapes.ComputeDeformedPoints(parts, indices, subs, shapes.ComputeBlendShapePointIndices(), shapes.ComputeSubShapePointOffsets(), points)
                if query.HasJointInfluences():
                    assert query.ComputeSkinnedPoints(skeleton.ComputeSkinningTransforms(time), points, time)
                    # The query of an instance knows only the shared original, which has no place in the scene.
                    matrix = places.GetLocalToWorldTransform(bones.GetPrim())
            block = numpy.array(points, dtype=float)
            placed = (numpy.c_[block, numpy.ones(len(block))] @ numpy.array(matrix))[:, :3] * unit
            if up == "Z":
                placed = placed[:, [0, 2, 1]] * [1, 1, -1]
            found.append({"name": prim.GetName(), "points": [round(v, 7) for v in placed.flatten().tolist()]})
        result[str(time)] = found
    return result


def motion(folder):
    """Moving groups, two copies of a skinned character, shape keys, a zooming camera and a fading lamp."""
    stage = Usd.Stage.CreateInMemory()
    UsdGeom.SetStageMetersPerUnit(stage, 0.01)
    UsdGeom.SetStageUpAxis(stage, "Z")
    stage.SetTimeCodesPerSecond(48)
    stage.SetFramesPerSecond(24)
    stage.SetStartTimeCode(0)
    stage.SetEndTimeCode(96)
    keys = (0, 37, 96)
    UsdGeom.Xform.Define(stage, "/World")

    cart = UsdGeom.Xform.Define(stage, "/World/Cart")
    move, pivot, turn = cart.AddTranslateOp(), cart.AddTranslateOp(opSuffix="pivot"), cart.AddRotateXYZOp()
    pivot.Set((30, 0, 10))
    cart.AddTranslateOp(opSuffix="pivot", isInverseOp=True)
    for time, x in zip(keys, (0, 200, 50)):
        move.Set((x, 20, 0), time)
        turn.Set((x / 4, 10, x), time)
    box(stage, "/World/Cart/Body", 80).AddTranslateOp().Set((0, 0, 40))
    wheel = box(stage, "/World/Cart/Wheel", 30)
    spin = wheel.AddRotateYOp()
    for time, angle in zip(keys, (0, 300, 90)):
        spin.Set(angle, time)
    still = box(stage, "/World/Cart/Still", 20)
    still.AddTranslateOp().Set((0, 400, 0))
    still.SetResetXformStack(True)
    slide = UsdGeom.Xform.Define(stage, "/World/Slide").AddTransformOp()
    for time in range(0, 97, 2):
        slide.Set(Gf.Matrix4d().SetScale((1 + time / 96, 1, 1)) * Gf.Matrix4d().SetRotate(Gf.Rotation((1, 2, 3), time)) * Gf.Matrix4d().SetTranslate((0, -300, time)), time)
    box(stage, "/World/Slide/Block", 50)

    # The character. Its file lists joints, weights and motion in three different orders.
    hero = UsdSkel.Root.Define(stage, "/Library/Hero")
    stage.GetPrimAtPath("/Library").SetSpecifier(Sdf.SpecifierClass)
    rig = UsdSkel.Skeleton.Define(stage, "/Library/Hero/Rig")
    rig.AddTranslateOp().Set((0, 0, 5))
    rig.AddScaleOp().Set((2, 2, 2))
    joints = ["Hip", "Hip/Spine", "Hip/Spine/Head", "Hip/Arm"]
    rig.CreateJointsAttr(joints)
    rest = [Gf.Matrix4d().SetTranslate((0, 0, 10)), Gf.Matrix4d().SetRotate(Gf.Rotation((1, 0, 0), 10)) * Gf.Matrix4d().SetTranslate((0, 0, 20)),
            Gf.Matrix4d().SetTranslate((0, 0, 20)), Gf.Matrix4d().SetRotate(Gf.Rotation((0, 1, 0), 90)) * Gf.Matrix4d().SetTranslate((5, 0, 10))]
    bind = [rest[0], rest[1] * rest[0], rest[2] * rest[1] * rest[0], rest[3] * rest[0]]
    rig.CreateRestTransformsAttr(rest)
    rig.CreateBindTransformsAttr(bind)
    play = UsdSkel.Animation.Define(stage, "/Library/Hero/Play")
    play.CreateJointsAttr(["Hip/Arm", "Hip", "Hip/Spine"])
    play.CreateBlendShapesAttr(["Smile", "Wide"])
    moves, turns, sizes, amounts = play.CreateTranslationsAttr(), play.CreateRotationsAttr(), play.CreateScalesAttr(), play.CreateBlendShapeWeightsAttr()
    for time, a, w in zip(keys, (0, 70, -40), ((0, 1), (1, 0.25), (0.5, 0))):
        moves.Set([(5, 0, 10), (a / 10, 0, 10), (0, 0, 20)], time)
        quats = [Gf.Rotation(axis, angle).GetQuat() for axis, angle in (((0, 1, 0), 90 + a), ((0, 0, 1), a), ((1, 0, 0), a / 2))]
        turns.Set([Gf.Quatf(q) for q in quats], time)
        amounts.Set(Vt.FloatArray(w), time)
    sizes.Set([(1, 1, 1), (1, 1, 1), (1, 1, 1)])
    rows, sides = 9, 8
    points = [((4 + r % 2) * math.cos(2 * math.pi * s / sides), (4 + r % 2) * math.sin(2 * math.pi * s / sides), 7.5 * r) for r in range(rows) for s in range(sides)]
    skin = UsdGeom.Mesh.Define(stage, "/Library/Hero/Skin")
    skin.CreatePointsAttr(points)
    skin.CreateFaceVertexCountsAttr([4] * ((rows - 1) * sides))
    skin.CreateFaceVertexIndicesAttr([i for r in range(rows - 1) for s in range(sides)
                                      for i in (r * sides + s, r * sides + (s + 1) % sides, (r + 1) * sides + (s + 1) % sides, (r + 1) * sides + s)])
    skin.CreateSubdivisionSchemeAttr("none")
    skin.AddTranslateOp().Set((77, 0, 0))
    api = UsdSkel.BindingAPI.Apply(skin.GetPrim())
    api.CreateJointsAttr(["Hip/Spine/Head", "Hip/Spine", "Hip", "Hip/Arm"])
    api.CreateJointIndicesPrimvar(False, 3).Set([i for r in range(rows) for s in range(sides) for i in ((2, 1, 3) if r < 5 else (1, 0, 3))])
    api.CreateJointWeightsPrimvar(False, 3).Set([w for r in range(rows) for s in range(sides) for t in (r % 5 / 5,) for a in (0.2 if s == 0 else 0,)
                                                for w in ((1 - t) * (1 - a), t * (1 - a), a)])
    api.CreateGeomBindTransformAttr(Gf.Matrix4d().SetScale((1.1, 0.9, 1)) * Gf.Matrix4d().SetTranslate((1, 0, 0)))
    smile = UsdSkel.BlendShape.Define(stage, "/Library/Hero/Skin/Smile")
    smile.CreateOffsetsAttr([(3, 0, 1), (0, 4, 0)])
    smile.CreatePointIndicesAttr([5, 60])
    wide = UsdSkel.BlendShape.Define(stage, "/Library/Hero/Skin/Wide")
    wide.CreateOffsetsAttr([(x / 4, y / 4, 0) for x, y, _ in points])
    api.CreateBlendShapesAttr(["Wide", "Smile"])
    api.CreateBlendShapeTargetsRel().SetTargets([wide.GetPath(), smile.GetPath()])
    hat = box(stage, "/Library/Hero/Hat", 6)
    api = UsdSkel.BindingAPI.Apply(hat.GetPrim())
    api.CreateJointIndicesPrimvar(True, 1).Set([2])
    api.CreateJointWeightsPrimvar(True, 1).Set([1.0])
    api.CreateGeomBindTransformAttr(Gf.Matrix4d().SetTranslate((0, 0, 55)))
    api = UsdSkel.BindingAPI.Apply(hero.GetPrim())
    api.CreateSkeletonRel().SetTargets([rig.GetPath()])
    UsdSkel.BindingAPI.Apply(rig.GetPrim()).CreateAnimationSourceRel().SetTargets([play.GetPath()])
    for name, y in (("Hero", 0), ("Twin", 150)):
        copy = stage.DefinePrim("/World/" + name)
        copy.GetReferences().AddInternalReference("/Library/Hero")
        copy.SetInstanceable(name == "Twin")
        walk = UsdGeom.Xformable(copy).AddTranslateOp()
        walk.Set((300, y, 0), 0)
        walk.Set((300 - y, y, 0), 96)

    # Shape keys on a skeleton of one still joint, below something that moves.
    face = UsdSkel.Root.Define(stage, "/World/Cart/Face")
    stand = UsdSkel.Skeleton.Define(stage, "/World/Cart/Face/Stand")
    stand.CreateJointsAttr(["root"])
    stand.CreateRestTransformsAttr([Gf.Matrix4d(1)])
    stand.CreateBindTransformsAttr([Gf.Matrix4d(1)])
    talk = UsdSkel.Animation.Define(stage, "/World/Cart/Face/Talk")
    talk.CreateBlendShapesAttr(["Open"])
    for time, w in zip(keys, (0, 1, 0.25)):
        talk.CreateBlendShapeWeightsAttr().Set([w], time)
    UsdSkel.BindingAPI.Apply(stand.GetPrim()).CreateAnimationSourceRel().SetTargets([talk.GetPath()])
    mouth = box(stage, "/World/Cart/Face/Mouth", 10)
    api = UsdSkel.BindingAPI.Apply(mouth.GetPrim())
    api.CreateJointIndicesPrimvar(True, 1).Set([0])
    api.CreateJointWeightsPrimvar(True, 1).Set([1.0])
    api.CreateSkeletonRel().SetTargets([stand.GetPath()])
    shape = UsdSkel.BlendShape.Define(stage, "/World/Cart/Face/Mouth/Open")
    shape.CreateOffsetsAttr([(0, 0, 9)] * 2)
    shape.CreatePointIndicesAttr([0, 1])
    api.CreateBlendShapesAttr(["Open"])
    api.CreateBlendShapeTargetsRel().SetTargets([shape.GetPath()])

    lens = UsdGeom.Camera.Define(stage, "/World/Cart/Lens")
    lens.CreateHorizontalApertureAttr(24)
    lens.CreateFocalLengthAttr().Set(24, 0)
    lens.CreateFocalLengthAttr().Set(48, 96)
    lamp = UsdLux.SphereLight.Define(stage, "/World/Lamp")
    lamp.CreateIntensityAttr().Set(10, 0)
    lamp.CreateIntensityAttr().Set(30, 48)
    target = os.path.join(folder, "motion.usda")
    stage.GetRootLayer().Export(target)
    with open(os.path.join(folder, "motion.json"), "w") as file:
        json.dump(deformed(Usd.Stage.Open(target), (0, 10, 24, 37, 60, 96)), file, separators=(",", ":"))


def examples(folder, target):
    found = {}
    for name in sorted(os.listdir(folder)):
        if name.endswith(".usdz"):
            found[name] = measure(os.path.join(folder, name))
            print(name, found[name]["meshes"], flush=True)
    with open(target, "w") as file:
        json.dump(found, file, indent=1)


arguments = [os.path.abspath(a) if i else a for i, a in enumerate(sys.argv[sys.argv.index("--") + 1:])]
{"write": write, "motion": motion, "examples": examples}[arguments[0]](*arguments[1:])
