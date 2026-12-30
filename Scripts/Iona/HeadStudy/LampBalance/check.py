"""Compare saved projects by content, permitting just the intended lamp edits."""
import hashlib
import json
from pathlib import Path
import sys


def scene_and_lights(package):
    scene = json.loads((package / "scene.json").read_bytes())
    lights = {}
    for obj in scene["objects"]:
        if obj["kind"] != "light" or obj["name"][:2] not in ("01", "02", "03", "04", "05"):
            continue
        light = obj["light"]
        props = [light.pop("intensity")]
        if obj["name"][:2] in ("01", "02"):
            pose = obj["transform"]
            props.extend([light.pop("areaWidth"), light.pop("areaHeight"),
                          pose.pop("translation"), pose.pop("rotation")])
        lights[obj["name"]] = props
    return scene, lights


def assets(package):
    folders = ("meshes", "images", "materials", "clips")
    files = [package / "render.json"]
    for folder in folders:
        files.extend((package / folder).rglob("*"))
    return {p.relative_to(package): hashlib.sha256(p.read_bytes()).digest()
            for p in files if p.is_file()}


source, output = map(Path, sys.argv[1:])
for name in ("Kenji", "Priya", "Amara", "Evan"):
    a, b = (root / "Projects" / (name + ".macpoly") for root in (source, output))
    old, before = scene_and_lights(a)
    new, after = scene_and_lights(b)
    assert old == new, name
    assert len(before) == 5 and before.keys() == after.keys()
    assert all(before[k] != after[k] for k in before)
    assert [after[k][0] for k in sorted(after)] == [3.12, 3.9, 2, 1, 1.15]
    assert after["01  Softbox"][1:4] == [0.35, 0.81, [-0.68, 0.35, 0.25]]
    assert after["02  Bounce"][1:4] == [0.55, 0.52, [0.18, 0.10, 0.70]]
    assert assets(a) == assets(b), name
    print(name, "unchanged outside lamp settings, including all assets, clips and render settings")
