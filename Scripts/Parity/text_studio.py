"""Compare the actual Blender TEXT_EDITOR and native inert .blend → .macpoly conversion."""
import argparse
import json
import os
from pathlib import Path
import platform
import struct
import subprocess


def invalid_inputs(work):
    # Only patch this probe's own plain 5.3 fixture. All fields are owner-scoped.
    raw = (work / "Plain.blend").read_bytes()
    if not raw.startswith(b"BLENDER17-01v0503"):
        raise ValueError("Expected Blender 5.3")
    offset, text = 17, False
    while offset + 32 <= len(raw):
        code, _, address, length, count = struct.unpack_from("<4sIQQQ", raw, offset)
        offset += 32
        if code != b"DATA":
            text = code[:2] == b"TX"
        elif text and length == 40 and count == 1:  # DNA TextLine, len after four pointers
            for name, pos, field in [("Cycle", offset, struct.pack("<Q", address)),
                                     ("Length", offset + 32, struct.pack("<i", -1)),
                                     ("Byte", raw.index(b"import bpy\0"), b"\xff")]:
                changed = raw[:pos] + field + raw[pos + len(field):]
                (work / f"{name}.blend").write_bytes(changed)
            return
        offset += length
    raise RuntimeError("Missing line record")


def main():
    here = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=here.parents[1])
    parser.add_argument("--products", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--before", type=Path, help="Optional older CLI without text-blocks.v1")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    options = parser.parse_args()
    work, products = options.output.resolve(), options.products.resolve()
    work.mkdir(parents=True, exist_ok=False)
    profile = work / "profile"
    profile.mkdir()
    env = dict(os.environ, HOME=str(profile), BLENDER_USER_RESOURCES=str(profile), TMPDIR=str(profile))
    subprocess.run([options.blender.resolve(), "-b", "--factory-startup", "--disable-autoexec", "-t", "1",
                    "--python-exit-code", "1", "--python", here / "text_studio_blender.py"],
                   cwd=work, env=env, check=True, timeout=90)
    invalid_inputs(work)
    subprocess.run(["xcrun", "swiftc", "-j", "1", "-parse-as-library", "-swift-version", "6",
                    "-target", f"{platform.machine()}-apple-macos15.0", "-module-cache-path", work / "cache",
                    "-I", products, "-I", options.repo.resolve() / "Sources/PolyGeometry/include", "-L", products,
                    "-lPolyExchange", "-lPolyStorage", "-lPolyEvaluation", "-lPolyAutomation", "-lPolyCore", "-lPolyGeometry",
                    "-lc++", "-lz", here / "text_studio.swift", "-o", work / "probe"], check=True, timeout=120)
    subprocess.run([work / "probe"], env=dict(env, PATH=""), cwd=work, check=True, timeout=90)
    result = json.loads((work / "result.json").read_text())
    if options.before:
        check = subprocess.run([options.before.resolve(), "validate", "Plain.macpoly", "--json"],
                               cwd=work, env=env, capture_output=True, text=True, timeout=60)
        error = json.loads(check.stdout)["errors"][0]
        if check.returncode != 4 or error["code"] != "doc.unsupported_required_features" or "text-blocks.v1" not in error["message"]:
            raise RuntimeError("Older reader did not reject the text feature")
        result["priorReader"] = error["code"]
    (work / "comparison.json").write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    print(work / "comparison.json")


if __name__ == "__main__":
    main()
