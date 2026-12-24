#!/usr/bin/env python3
"""check.py <macpoly> <package.macpoly>  Runs the example in every language and compares the scenes.

Also checks that the clients and their descriptions match this macpoly, that refused and failing scripts save
nothing, and that the project itself never changes. Uses no graphics.
"""
import hashlib
import json
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from functools import cache
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLI, PROJECT = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
ALLOW = "document.edit,mesh.read,mesh.edit,material.edit,modifier.edit"
LANGUAGES = {"py": "Python", "go": "Go", "ts": "TypeScript", "rs": "Rust", "cpp": "C++", "c": "C"}
BUFFERS = ["positions", "counts", "indices", "uvs", "materials"]


def digest(package):
    return {str(f.relative_to(package)): hashlib.sha256(f.read_bytes()).hexdigest() for f in sorted(package.rglob("*")) if f.is_file()}


def script(file, output, *arguments, allow=ALLOW):
    command = [CLI, "script", "run", file, "--project", PROJECT, "--output", output, "--libraries", ROOT / "Scripts", "--json"]
    if allow:
        command += ["--allow", allow]
    return subprocess.run([*command, "--", *arguments], capture_output=True, text=True, timeout=120)


def ask(package, *commands):
    request = json.dumps({"version": 1, "commands": commands})
    done = subprocess.run([CLI, "automate", package, "--request", "-", "--preview", "--json"], input=request, capture_output=True, text=True, timeout=60)
    assert done.returncode == 0, done.stdout
    return json.loads(done.stdout)["result"]["reply"]["results"]


@cache
def old_objects():
    return {o["id"] for o in ask(PROJECT, {"op": "objects.list", "count": 4096})[0]["objects"]}


def shape(package, named=True):
    """The new objects without their random IDs. Without names, a list in the order of the scene."""
    # Every question opens the project again, so ask about all objects at once.
    objects, listed_materials = ask(package, {"op": "objects.list", "count": 4096}, {"op": "materials.list", "count": 4096})
    listed = [o for o in objects["objects"] if o["id"] not in old_objects()]
    materials = {m["id"]: (m["name"], m["settings"]) for m in listed_materials["materials"]}
    def replies(questions):
        return [reply for i in range(0, len(questions), 512) for reply in ask(package, *questions[i:i + 512])]

    found = []
    for item, get in zip(listed, replies([{"op": "object.get", "id": o["id"]} for o in listed])):
        found.append((item["name"], {"place": [[round(x, 12) for x in get[k]] for k in ("translation", "rotation", "scale")], "hasMesh": "meshID" in get}))
    # Lights and cameras are objects too, and have only a place.
    solid = [(o["id"], made) for o, (_, made) in zip(listed, found) if made["hasMesh"]]
    details = replies([q for i, _ in solid for q in ({"op": "mesh.read", "id": i, "include": ["uvs", "materials"]}, {"op": "material.slots", "id": i},
                                                     {"op": "modifiers.list", "id": i})])
    for i, (_, made) in enumerate(solid):
        mesh, slots, modifiers = details[3 * i:3 * i + 3]
        made.update({"mesh": {k: mesh[k] for k in BUFFERS}, "materials": [materials[s] for s in slots["slots"] if s],
                     "modifiers": [(m["kind"], m["settings"]) for m in modifiers["modifiers"]]})
    return dict(found) if named else found


def studio(package):
    """What light.* made with MacPoly's tools."""
    new = {o["name"]: o["id"] for o in ask(package, {"op": "objects.list", "count": 4096})[0]["objects"] if o["id"] not in old_objects()}
    assert sorted(new) == ["Clay ball", "Window"], sorted(new)
    mesh, ball, light = ask(package, {"op": "mesh.read", "id": new["Clay ball"]}, *({"op": "object.get", "id": new[n]} for n in ("Clay ball", "Window")))
    return {k: mesh[k] for k in ("positions", "counts", "indices")}, *([[round(x, 6) for x in o[k]] for k in ("translation", "rotation", "scale")] for o in (ball, light))


def start(file, folder):
    """Runs one of the first examples in a folder of its own, from an empty project."""
    folder.mkdir()
    copy = folder / file.name
    copy.write_bytes(file.read_bytes())
    command = [CLI, "script", "run", copy, "--output", folder / "made.macpoly", "--libraries", ROOT / "Scripts", "--json",
               "--allow", ALLOW + ",tools.run", "--files", folder]
    return subprocess.run(command, capture_output=True, text=True, timeout=300)


def main():
    # The clients are written from these files, so an old file would make old clients look current.
    for file, options in {"scripting-v1.json": [], "tools-v1.json": ["--tools"]}.items():
        built = subprocess.run([CLI, "script", "describe", *options], capture_output=True, check=True, timeout=60).stdout
        assert built == (ROOT / "Schemas" / file).read_bytes(), f"Schemas/{file} is old. Write it with: macpoly script describe {' '.join(options)}"
    subprocess.run([sys.executable, ROOT / "Scripts/scripting/generate.py", "--check"], check=True)
    before = digest(PROJECT)
    with tempfile.TemporaryDirectory() as place, ThreadPoolExecutor(4) as pool:
        place = Path(place)
        crash = place / "crash.py"
        crash.write_text("import macpoly\nwith macpoly.script('Crash', needs=['document.edit']) as scene:\n    scene.add('Half', 'cube')\n    raise RuntimeError('stop here')\n")
        jobs = {**{kind: pool.submit(script, ROOT / f"Examples/Scripting/stool.{kind}", place / f"{kind}.macpoly", "4") for kind in LANGUAGES},
                **{f"light {kind}": pool.submit(script, ROOT / f"Examples/Scripting/light.{kind}", place / f"light-{kind}.macpoly", allow="document.edit,tools.run")
                   for kind in LANGUAGES},
                # Without a project, and from a copy, because hero writes a file beside itself.
                **{f"{name}.{kind}": pool.submit(start, ROOT / f"Examples/Scripting/{name}.{kind}", place / f"{name}-{kind}")
                   for name in ("crates", "hero") for kind in ("py", "ts")},
                "no tools": pool.submit(script, ROOT / "Examples/Scripting/light.py", place / "no tools.macpoly"),
                "refused": pool.submit(script, ROOT / "Examples/Scripting/stool.py", place / "refused.macpoly", allow="document.edit"),
                "crash": pool.submit(script, crash, place / "crash.macpoly")}
        done = {name: job.result() for name, job in jobs.items()}
        for name in LANGUAGES:
            assert done[name].returncode == 0, (name, done[name].stdout, done[name].stderr)
            assert "Made a stool with 4 legs" in done[name].stderr
        scenes = list(pool.map(shape, [place / f"{kind}.macpoly" for kind in LANGUAGES]))
        assert sorted(scenes[0]) == ["Leg 1", "Leg 2", "Leg 3", "Leg 4", "Seat"], sorted(scenes[0])
        for kind, scene in zip(LANGUAGES, scenes):
            assert scene == scenes[0], f"{LANGUAGES[kind]} built a different scene"
        for kind in LANGUAGES:
            light = done[f"light {kind}"]
            assert light.returncode == 0 and "light 1 selected" in light.stderr, (kind, light.stdout, light.stderr)
        studios = list(pool.map(studio, [place / f"light-{kind}.macpoly" for kind in LANGUAGES]))
        for kind, made in zip(LANGUAGES, studios):
            assert made == studios[0], f"{LANGUAGES[kind]} got something else from the tools"
        for name, words in (("crates", "Made 10 crates"), ("hero", "robin.glb")):
            for kind in ("py", "ts"):
                made = done[f"{name}.{kind}"]
                assert made.returncode == 0 and words in made.stderr + made.stdout, (name, kind, made.stdout, made.stderr)
        # What a script needs is read from its text, so a refused one never starts and only MacPoly speaks.
        refused = json.loads(done["refused"].stdout)["errors"][0]["message"]
        assert "not allowed to use mesh.read" in refused and "It was not run." in refused, refused
        assert "stop here" in done["crash"].stderr, done["crash"]
        for name in ("refused", "crash", "no tools"):
            assert done[name].returncode == 3 and not (place / f"{name}.macpoly").exists(), done[name]
    assert digest(PROJECT) == before, "The project changed"
    print(", ".join(LANGUAGES.values()) + " built the same stool and used the same tools. Refused and failing scripts saved nothing.")


if __name__ == "__main__":
    main()
