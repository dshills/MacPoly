"""Verify relocated native Godot scenes against the original Q04 Windmill schedules."""
import argparse
import json
from pathlib import Path
import shutil
import struct
import tempfile

import consumers
from fixtures import digest, write_json
from godot_import import GODOT, convert, run_script


def hierarchy(source):
    data = source.read_bytes()
    length, = struct.unpack_from("<I", data, 12)
    doc = json.loads(data[20:20 + length])
    paths = set()

    def visit(index, prefix):
        node = doc["nodes"][index]
        path = prefix + node["name"]
        if path in paths:
            raise ValueError("Duplicate node path: " + path)
        paths.add(path)
        for child in node.get("children", []):
            visit(child, path + "/")

    for index in doc["scenes"][doc.get("scene", 0)]["nodes"]:
        visit(index, "")
    return paths


def check_failures(source, godot):
    with tempfile.TemporaryDirectory(prefix="mp-godot-errors-") as tmp:
        folder = Path(tmp)
        damaged, output = folder / "invalid.glb", folder / "invalid.scn"
        payload = b'{"images":[{"uri":"../texture.png"}]}   '
        damaged.write_bytes(struct.pack("<4sIII4s", b"glTF", 2, 20 + len(payload), len(payload), b"JSON") + payload)
        for path, executable, reason in ((damaged, godot, "embedded textures"),
                                         (source, "/usr/bin/false", "Godot import failed")):
            try:
                convert(path, output, executable)
            except ValueError as error:
                if reason not in str(error):
                    raise
            else:
                raise ValueError("Unsafe or failed conversion was accepted")
            if set(folder.iterdir()) != {damaged}:
                raise ValueError("Failed conversion left files behind")


def run(inputs, output, godot):
    output.mkdir(parents=True, exist_ok=False)
    check_failures(inputs / "Windmill.glb", godot)
    results = {}
    for case in ("Windmill", "Orbit", "FollowPath"):
        source = inputs / (case + ".glb")
        packed = output / (case + ".scn")
        original = digest(source)
        frames = consumers.schedule(source)
        receipt = convert(source, packed, godot)
        with tempfile.TemporaryDirectory(prefix="mp-godot-replay-") as tmp:
            project = Path(tmp)
            shutil.copyfile(packed, project / "relocated.scn")
            write_json(project / "schedule.json", frames)
            run_script(godot, project, "godot_replay.gd")
            observed = json.loads((project / "samples.json").read_text())
        write_json(output / (case + "-samples.json"), observed)
        if set(observed["paths"]) != hierarchy(source) | {"AnimationPlayer"}:
            raise ValueError("Hierarchy changed: " + case)
        required = {"Rotor"} if case == "Windmill" else {"Rotor", "Tower"}
        if any(observed["keys"].get(name) != 481 for name in required):
            raise ValueError("Missing 240 Hz tracks: " + case)
        try:
            convert(source, packed, godot)
        except FileExistsError:
            pass
        else:
            raise ValueError("Replacement of an existing destination was allowed")
        if original != digest(source) or receipt["sourceSHA256"] != original or receipt["sceneSHA256"] != digest(packed):
            raise ValueError("Input or delivery changed: " + case)
        result = consumers.summarize(case, frames, observed)
        results[case] = dict(result, delivery=receipt)
        print(case, result["status"], result["sampleCount"], "samples", result["worst"])
    write_json(output / "summary.json", results)
    return all(report["status"] == "pass" for report in results.values())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, required=True, help="Ordinary GLB exports from motion.py")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--godot", default=GODOT)
    args = parser.parse_args()
    raise SystemExit(int(not run(args.input, args.output, args.godot)))
