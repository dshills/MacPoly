"""Bake an embedded MacPoly GLB at 240 Hz into a new, self-contained Godot .scn."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
GODOT = os.environ.get("GODOT", "/Applications/Godot.app/Contents/MacOS/Godot")


def run_script(godot, project, script):
    # Never run someone's project configuration or autoloads during conversion.
    (project / "project.godot").write_text('config_version=5\n[application]\nconfig/name="MacPoly delivery"\n')
    command = [godot, "--headless", "--path", project, "--log-file", project / "godot.log",
               "--script", HERE / script]
    process = subprocess.run(command, cwd=project, env=dict(os.environ, HOME=str(project)),
                             capture_output=True, text=True, timeout=180)
    if process.returncode:
        raise ValueError("Godot import failed: " + (process.stderr or process.stdout).strip())


def convert(source, output, godot=GODOT):
    source, output = Path(source).resolve(strict=True), Path(output).absolute()
    if source.suffix.lower() != ".glb" or output.suffix.lower() != ".scn":
        raise ValueError("Choose a MacPoly GLB source and a new .scn destination")
    if output.exists() or output.is_symlink():
        raise FileExistsError(f"Choose a new destination: {output}")
    data = source.read_bytes()
    if len(data) < 20:
        raise ValueError("Missing GLB header")
    magic, version, size, length, kind = struct.unpack_from("<4sIII4s", data)
    if (magic, version, size, kind) != (b"glTF", 2, len(data), b"JSON") or length > size - 20:
        raise ValueError("Expected a GLB 2.0 file")
    asset = json.loads(data[20:20 + length])
    if not isinstance(asset, dict):
        raise ValueError("Invalid GLB document")
    for key in ("buffers", "images", "animations"):
        items = asset.get(key, [])
        if not isinstance(items, list) or any(not isinstance(item, dict) for item in items):
            raise ValueError(f"Invalid GLB {key}")
        if any("uri" in item for item in items):
            raise ValueError("Export embedded textures and buffers before conversion")
    with tempfile.TemporaryDirectory(dir=output.parent, prefix=".macpoly-godot-") as tmp:
        stage = Path(tmp)
        (stage / "source.glb").write_bytes(data)
        run_script(godot, stage, "godot_import.gd")
        receipt = json.loads((stage / "receipt.json").read_text())
        packed = stage / "delivery.scn"
        if receipt.get("bakeFPS") != 240 or not receipt.get("paths") or not packed.stat().st_size:
            raise ValueError("Incomplete import")
        if len(receipt["clips"]) != len(asset.get("animations", [])):
            raise ValueError("Godot changed the number of animation clips")
        receipt["sourceSHA256"] = hashlib.sha256(data).hexdigest()
        receipt["sceneSHA256"] = hashlib.sha256(packed.read_bytes()).hexdigest()
        # Atomic publication. If another writer wins the race, preserve their file.
        os.link(packed, output)
    return receipt


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--godot", default=GODOT)
    args = parser.parse_args()
    try:
        print(json.dumps(convert(args.source, args.output, args.godot), indent=2))
    except (OSError, ValueError, subprocess.TimeoutExpired) as error:
        parser.error(str(error))
