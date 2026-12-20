"""Q30. Generate two indexed material patches and compare actual decoded data in Blender."""
import argparse
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import sys

HERE = Path(__file__).resolve().parent
CODEC = "KHR_draco_mesh_compression"
NX, NY, SPLIT = 35, 17, 13


def make_input(run):
    binary = bytearray()
    views, accessors, primitives = [], [], []

    def store(rows, kind, component, token, bounds=False):
        while len(binary) % 4:
            binary.append(0)
        start = len(binary)
        for row in rows:
            binary.extend(struct.pack("<" + token * len(row), *row))
        entry = dict(bufferView=len(views), count=len(rows), type=kind, componentType=component)
        if bounds:
            entry.update(min=list(map(min, zip(*rows))), max=list(map(max, zip(*rows))))
        accessors.append(entry)
        views.append(dict(buffer=0, byteOffset=start, byteLength=len(binary) - start))
        return len(accessors) - 1

    for material, (left, right) in enumerate(((0, SPLIT), (SPLIT, NX))):
        points, tex, indices = [], [], []
        width = right - left + 1
        for y in range(NY + 1):
            for x in range(left, right + 1):
                u, v = x / NX, y / NY
                points.append((3*u - 0.45, 1.5*v - 0.25, 0.12 * math.sin(8*u + 3*v)))
                tex.append((u, v))
                if x < right and y < NY:
                    a = len(points) - 1
                    b, c, d = a+1, a+width, a+width+1
                    indices.extend((i,) for i in [a, b, d, d, c, a])
        primitives.append(dict(material=material,
                               attributes=dict(POSITION=store(points, "VEC3", 5126, "f", True),
                                               TEXCOORD_0=store(tex, "VEC2", 5126, "f")),
                               indices=store(indices, "SCALAR", 5123, "H")))
    source = dict(asset=dict(version="2.0"), scene=0, scenes=[dict(nodes=[0])], nodes=[dict(mesh=0)],
                  meshes=[dict(primitives=primitives)], materials=[dict(name="Gold"), dict(name="Blue")],
                  buffers=[dict(byteLength=len(binary), uri="panel.bin")], bufferViews=views, accessors=accessors)
    (run / "panel.gltf").write_text(json.dumps(source))
    (run / "panel.bin").write_bytes(binary)


def read_asset(file):
    if file.suffix == ".glb":
        data = file.read_bytes()
        length = struct.unpack_from("<I", data, 12)[0]
        return json.loads(data[20:20+length]), data[28+length:]
    else:
        root = json.loads(file.read_bytes())
        return root, (file.parent / root["buffers"][0]["uri"]).read_bytes()


def dense_streams(file):
    root, data = read_asset(file)
    for part in root["meshes"][0]["primitives"]:
        for attr in ("NORMAL", "TANGENT"):
            accessor = root["accessors"][part["attributes"][attr]]
            view = root["bufferViews"][accessor["bufferView"]]
            offset = view.get("byteOffset", 0)
            yield data[offset:offset + view["byteLength"]]


def require_draco(file):
    root, _ = read_asset(file)
    if CODEC not in root["extensionsRequired"] or CODEC not in root["extensionsUsed"]:
        raise ValueError("Missing required Draco extension")
    primitives = root["meshes"][0]["primitives"]
    if len(primitives) != 2:
        raise ValueError("Material partitions changed")
    for part in primitives:
        mapping = part["extensions"][CODEC]["attributes"]
        if mapping != {"POSITION": 0, "TEXCOORD_0": 1}:
            raise ValueError("Wrong compressed attribute map")
        for index in [part["indices"]] + [part["attributes"][channel] for channel in mapping]:
            if "bufferView" in root["accessors"][index]:
                raise ValueError("Unexpected fallback geometry")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("run", type=Path)
    parser.add_argument("cli", type=Path)
    parser.add_argument("--blender", default="/Applications/Blender.app/Contents/MacOS/Blender")
    args = parser.parse_args()
    run, cli = args.run.resolve(), args.cli.resolve()
    run.mkdir()
    make_input(run)
    doc = run / "panel.macpoly"

    def exchange(*tokens):
        proc = subprocess.run([cli, "exchange", *tokens, "--json"], text=True, capture_output=True)
        if proc.returncode:
            raise RuntimeError(proc.stderr + proc.stdout)
        return json.loads(proc.stdout)

    exchange("import", run / "panel.gltf", "--root", run, "--output", doc)
    outputs = []
    for fmt, bits in [("glb", None), ("glb", 14), ("gltf", 14), ("glb", 20)]:
        output = run / f"panel-{bits or 'raw'}.{fmt}"
        profile = ["--format", fmt] + (["--draco-bits", str(bits)] if bits else [])
        report = exchange("preflight", doc, *profile)
        if bits and not any(w["code"] == "GLB_DRACO_QUANTIZATION" for w in report["warnings"]):
            raise RuntimeError("No quantization warning")
        exchange("export", doc, *profile, "--output", output, "--allow-loss", "lighting")
        if bits:
            require_draco(output)
            if list(dense_streams(output)) != list(dense_streams(run / outputs[0])):
                raise RuntimeError("Normal or tangent data changed")
            exchange("import", output, "--root", run, "--output", run / (output.name + ".macpoly"))
        outputs.append(output.name)
    modules = HERE.parents[1] / ".build/parity/tools/node_modules"
    node_path = os.pathsep.join([os.getenv("NODE_PATH", ""), str(modules)])
    subprocess.run(["node", HERE / "exchange_profiles.cjs", run, *outputs],
                   check=True, env=dict(os.environ, NODE_PATH=node_path))
    profile = run / "profile"
    profile.mkdir()
    subprocess.run([args.blender, "--background", "--threads", "1", "--disable-autoexec", "--factory-startup",
                    "--python-exit-code", "1", "--python", Path(__file__).resolve(), "--", run, *outputs],
                   check=True, env=dict(os.environ, HOME=str(profile), TMPDIR=str(profile),
                                        BLENDER_USER_RESOURCES=str(profile)))


def verify_in_blender(run, files):
    import bpy

    def load(name):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        imported = bpy.ops.import_scene.gltf(filepath=str(run / name))
        if "FINISHED" not in imported or len(bpy.data.meshes) != 1:
            raise RuntimeError(name)
        mesh = bpy.data.meshes[0]
        if len(mesh.polygons) != 2*NX*NY or len(mesh.uv_layers) != 1 or len(mesh.materials) != 2:
            raise RuntimeError("Mesh count, UVs or materials changed")
        indices = [(p.material_index, tuple(p.vertices)) for p in mesh.polygons]
        return (indices, [tuple(v.co) for v in mesh.vertices],
                [tuple(v.uv) for v in mesh.uv_layers[0].data],
                [tuple(n.vector) for n in mesh.corner_normals])

    def delta(a, b):
        if len(a) != len(b):
            raise RuntimeError("Attribute length changed")
        return max(abs(i-j) for x, y in zip(a, b) for i, j in zip(x, y))

    result = {"version": bpy.app.version_string}
    indices, vertices, tex, normals = load(files[0])
    raw = (run / files[0]).stat().st_size
    for name in files[1:]:
        bits = int(Path(name).stem.split("-")[1])
        triangles, points, uv, corner_normals = load(name)
        if indices != triangles:
            raise RuntimeError("Indices, winding or material assignments changed")
        p, t, n = delta(vertices, points), delta(tex, uv), delta(normals, corner_normals)
        allowance = 0.5 / (2**bits - 1)
        # Blender stores custom corner normals relative to a quantized geometric basis.
        # Validate the actual exported float streams bit-for-bit in dense_streams too.
        if p > 3*allowance + 1e-6 or t > allowance + 1e-6 or n > 0.001:
            raise RuntimeError((name, p, t, n))
        joined = {}
        for expected, value in zip(vertices, points):
            if joined.setdefault(expected, value) != value:
                raise RuntimeError("Crack across shared points")
        if name.endswith(".glb") and (run / name).stat().st_size >= raw:
            raise RuntimeError("No size reduction on the panel fixture")
        result[name] = dict(triangles=len(triangles), position=p, uv=t, normal=n)
    result["bytes"] = {name: (run / name).stat().st_size for name in files if name.endswith(".glb")}
    (run / "draco.json").write_text(json.dumps(result, indent=2))


if __name__ == "__main__":
    if "--" in sys.argv:
        arguments = sys.argv[sys.argv.index("--") + 1:]
        verify_in_blender(Path(arguments[0]), arguments[1:])
    else:
        main()
