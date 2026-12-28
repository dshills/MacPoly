"""Exercise the native Blender inspection and Cancel path without showing a window."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from keyboard import ROOT, build_probe


def require(ok, message):
    if not ok:
        raise RuntimeError(str(message))


def run(derived, blender, work):
    cli = derived / "Build/Products/Debug/macpoly"
    # Apple's Python can set SDKROOT to an older Command Line Tools SDK.
    # Compile the probe with the selected Xcode's SDK, as the app build does.
    os.environ["SDKROOT"] = subprocess.check_output(
        ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True, timeout=15).strip()
    probe = build_probe(derived, work, Path(__file__).with_suffix(".swift"))
    fixture = Path(__file__).with_name("blend_shared_slots.py").resolve()
    env = dict(os.environ, HOME=str(work), CFFIXED_USER_HOME=str(work), TMPDIR=str(work),
               MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_RECOVERY_DIR=str(work / "Recovery"),
               MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_OFFSCREEN="1",
               BLENDER_USER_RESOURCES=str(work / "Blender"), OMP_NUM_THREADS="1")

    def call(*args, code=0, timeout=30):
        result = subprocess.run(args, cwd=work, env=env, text=True, capture_output=True, timeout=timeout)
        require(result.returncode == code, (args, result.returncode, result.stdout[-1200:], result.stderr[-1200:]))
        return result.stdout

    # Reuse the six-face linked fixture. This mode also creates a separate
    # edited copy. Keep both sources immutable while probing the application.
    call(blender, "-b", "--factory-startup", "--disable-autoexec", "--offline-mode", "-t", "1",
         "--python-exit-code", "1", "--python", fixture, "--", "Library", work, timeout=90)
    source, palette = work / "Library.blend", work / "Palette.blend"
    original = source.read_bytes()
    library = palette.read_bytes()
    inventory = json.loads(call(cli, "blend", "inspect", source))
    require(inventory["sourceSHA256"] == hashlib.sha256(original).hexdigest(), "CLI inspected another fixture")
    losses = inventory["conversionLosses"]
    for name, binding in (("Left", "slot 1 (DATA) “Green”"), ("Right", "slot 2 (OBJECT) “Border”"),
                          ("Right", "slot 4 (OBJECT) “Green”")):
        require(any(line.startswith(f"Object {name}, mesh Tile ") and binding in line for line in losses), losses)
    require(any("Right, mesh Tile, material slots 1, 3, 4" in line and "OBJECT to DATA" in line
                for line in losses), losses)
    call(cli, "blend", "convert", source, work / "Declined.macpoly", code=4)

    def files():
        return {p.relative_to(work): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in work.rglob("*.blend")}

    for online in (True, False):
        if not online:
            palette = palette.rename(work / "Palette.offline")
            require(json.loads(call(cli, "blend", "inspect", source)) == inventory, "Offline inventory changed")
        before = files()
        text = json.loads(call(probe, source))["inspection"]
        warning_text, separator, resources = text.partition("\n\n")
        require(separator and warning_text.splitlines() == losses, ("Different native review", text[:1400]))
        require(all(f"MA{name}  ·  ID  (linked)" in resources for name in ("Green", "Border")),
                "Missing linked resource rows")
        require(before == files() and original == source.read_bytes() and library == palette.read_bytes(),
                "Inspection modified a project or wrote a copy")
        require(not any(work.rglob("*.macpoly")), "Refusal or Cancel created a package")
    return dict(controller="inspectBlend", response="Cancel", alerts=2, activation=False,
                sourceSHA256=inventory["sourceSHA256"], conversionLosses=losses,
                offlineInventoryMatched=True, documentUnchanged=True, inputFilesUnchanged=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--derived-data", type=Path, default=os.getenv("MACPOLY_DERIVED_DATA", ROOT / ".build/DerivedData"))
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    with TemporaryDirectory(prefix="blend-inspect-", dir=ROOT / ".build") as temp:
        print(json.dumps(run(args.derived_data.resolve(), args.blender.resolve(), Path(temp)), indent=2, ensure_ascii=False))
