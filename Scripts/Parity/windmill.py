"""Record or verify T11 consumer observations for the shipped Windmill GLB."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct
import sys

from consumers import HERE, ROOT, reader_arguments, run_tools, summarize
from fixtures import digest

sys.path.insert(0, str(HERE.parent))
from validate_exchange import read_accessor_values

GLB = ROOT / "Examples/Windmill.glb"
TEXTURE = ROOT / "Fixtures/textures/blade_quadrants.png"
ENGINES = ("blender", "godot", "godot-default")
FRAMES = list(range(49))
ORACLE = FRAMES[::6]
# WindmillBuilder draws red, blue, amber, teal, then an upward arrow on a dark center line.
COLORS = [[214, 48, 43], [36, 107, 214], [235, 179, 36], [33, 168, 107],
          [243, 243, 243], [20, 20, 26]]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def inputs():
    paths = [GLB, TEXTURE, ROOT / "Fixtures/Parity/Recipes/reference-v1.json",
             HERE.parent / "validate_exchange.py"]
    paths.extend(HERE / name for name in ("windmill.py", "consumers.py", "consumer_path.py",
                 "fixtures.py", "consumer_validate.cjs", "consumer_blender.py", "consumer_godot.gd"))
    return {str(path.relative_to(ROOT)): digest(path) for path in paths}


def blade():
    """Read the reference from the same embedded GLB that both apps opened."""
    data = GLB.read_bytes()
    size, = struct.unpack_from("<I", data, 12)
    doc, binary = json.loads(data[20:20+size]), data[28+size:]
    node, = [n for n in doc["nodes"] if n["name"] == "Blade_0"]
    primitive, = doc["meshes"][node["mesh"]]["primitives"]
    pbr = doc["materials"][primitive["material"]]["pbrMetallicRoughness"]
    texture = doc["textures"][pbr["baseColorTexture"]["index"]]
    view = doc["bufferViews"][doc["images"][texture["source"]]["bufferView"]]
    offset = view.get("byteOffset", 0)
    require(hashlib.sha256(binary[offset:offset+view["byteLength"]]).hexdigest() == digest(TEXTURE),
            "Windmill blade image differs from the source texture")
    attrs = primitive["attributes"]
    attributes = [read_accessor_values(doc, binary, attrs[name])
                  for name in ("POSITION", "NORMAL", "TEXCOORD_0", "TANGENT")]
    require(len({len(a) for a in attributes}) == 1, "Incomplete vertex attributes")
    vertices = list(zip(*attributes))
    for _, normal, _, tangent in vertices:
        require(abs(math.hypot(*normal)-1) < 1e-5 and abs(math.hypot(*tangent[:3])-1) < 1e-5
                and abs(sum(x*y for x, y in zip(normal, tangent))) < 1e-5 and abs(tangent[3]) == 1,
                "Invalid blade normal or tangent")
    corners = [vertices[i][:3] for i, in read_accessor_values(doc, binary, primitive["indices"])]
    require(len(corners) == 36, "Expected a twelve triangle blade")
    return corners


def geometry(observation, reference, engine):
    require(observation["imageSize"] == [512, 512] and observation["colors"] == COLORS,
            f"{engine}: incorrect quadrant or arrow colors")
    require(abs(observation["metallic"]-.05) < 1e-5 and abs(observation["roughness"]-.45) < 1e-5,
            f"{engine}: unexpected blade material")
    bounds = observation["towerBounds"]
    require(len(bounds) == 2 and math.dist(bounds[0], [-1, 0, -1]) <= 1e-4
            and math.dist(bounds[1], [1, 4, 1]) <= 1e-4, f"{engine}: incorrect tower bounds")
    corners = observation["bladeCorners"]
    require(len(corners) == len(reference), f"{engine}: incomplete blade")
    # Godot uses clockwise front faces. Both APIs expose the triangles in file order.
    if engine.startswith("godot"):
        corners = [corners[i+j] for i in range(0, len(corners), 3) for j in (0, 2, 1)]
    errors = []
    for actual, expected in zip(corners, reference):
        require(len(actual) == 3, "Expected position, normal and UV")
        position, normal, uv = [math.dist(a, b) for a, b in zip(actual, expected)]
        require(position <= 1e-4 and normal <= 1e-4 and uv <= 1e-5,
                f"{engine}: blade corner position, normal or UV mismatch")
        errors.append((position, normal, uv))
    return {"corners": len(corners), "maxPositionMeters": max(row[0] for row in errors),
            "maxNormalDistance": max(row[1] for row in errors), "maxUVDistance": max(row[2] for row in errors),
            "towerBounds": bounds, "quadrantsAndArrow": observation["colors"]}


def evaluate(out):
    def read(name):
        return json.loads((out / name).read_text())

    require(read("schedule.json") == {"Windmill": FRAMES}, "Unexpected Windmill schedule")
    report = read("Windmill-khronos.json")
    issues = report["issues"]
    require(report["uri"] == GLB.name and not issues["truncated"]
            and issues["numErrors"] == issues["numWarnings"] == 0, "Khronos validation failed")
    reference = blade()
    observations = {}
    for engine in ENGINES:
        data = read(f"Windmill-{engine}.json")
        if engine.startswith("godot"):
            require(data["bakeFPS"] == (240 if engine == "godot" else "default"),
                    f"{engine}: wrong bake rate")
        # Sparse rotations can match all nine specified frames but drift between
        # them in Blender. Require the same tolerances throughout the entire turn.
        all_frames = summarize("Windmill", FRAMES, data)
        require(all_frames["status"] == "pass", f"{engine}: motion mismatch {all_frames['worst']}")
        samples = data["samples"]
        oracle = summarize("Windmill", ORACLE, dict(data, samples=samples[::6]))
        require(oracle["status"] == "pass", f"{engine}: T11 Tip or Rotor mismatch")
        xy = [(tip[0], tip[1]-3) for _, tip, _, _ in samples]
        steps = [math.degrees(math.atan2(x*v-y*u, x*u+y*v))
                 for (x, y), (u, v) in zip(xy, xy[1:])]
        require(all(0 < step < 15 for step in steps) and abs(sum(steps)-360) < .1,
                f"{engine}: discontinuous turn")
        observations[engine] = {"oracle": oracle, "allFrames": all_frames,
                                "stepDegrees": [min(steps), max(steps)],
                                "geometry": geometry(data["geometry"], reference, engine)}
    files = ["schedule.json", "Windmill-khronos.json"] + [f"Windmill-{e}.json" for e in ENGINES]
    return {"test": "T11", "schema": 1, "status": "pass", "inputSHA256": inputs(),
            "outputSHA256": {file: digest(out / file) for file in files},
            "khronos": {"version": report["validatorVersion"], "errors": issues["numErrors"],
                        "warnings": issues["numWarnings"], "infos": issues["numInfos"]},
            "oracleFrames": ORACLE, "consumers": observations}


def verify(out):
    expected = evaluate(out)
    require(json.loads((out / "receipt.json").read_text()) == expected, "Stale T11 receipt")
    return expected


def run(args):
    out = args.output.resolve()
    if not args.verify:
        out.mkdir(parents=True, exist_ok=True)
        require(not any(out.iterdir()), "Select an empty output directory for Windmill evidence")
        before = inputs()
        (out / "schedule.json").write_text(json.dumps({"Windmill": FRAMES}))
        run_tools(GLB.parent, out, args.blender, args.godot, args.validator.resolve(), "--windmill")
        result = evaluate(out)
        require(before == result["inputSHA256"], "Windmill inputs changed during measurement")
        (out / "receipt.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    result = verify(out)
    print("T11 Windmill passed Khronos and all 49 frames in both apps")
    for name, row in result["consumers"].items():
        worst = row["allFrames"]["worst"]
        print(f"{name}: max Tip error {worst['tipMM']['error']:.6f} mm, "
              f"Rotor error {worst['rotorDegrees']['error']:.6f} degrees")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    reader_arguments(parser)
    parser.add_argument("--verify", action="store_true", help="Recompute from stored measurements only")
    run(parser.parse_args())
