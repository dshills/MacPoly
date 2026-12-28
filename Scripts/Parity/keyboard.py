"""Local Q33 keyboard smoke. Build the Debug MacPoly app first, then run with python3."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def build_probe(derived, work, source):
    products = derived / "Build/Products/Debug"
    objects = (derived / "Build/Intermediates.noindex/MacPoly.build/Debug/MacPoly.build"
               / "Objects-normal/arm64/MacPoly.LinkFileList")
    if not objects.is_file():
        raise ValueError("Build MacPoly in Debug for arm64 before running an AppKit probe")
    paths = [Path(line) for line in objects.read_text().splitlines() if line]
    # Use the same typechecked code as the debug app. Replace only its @main.
    names = {path.name for path in paths}
    required = {"MacPolyApp.o", "KeyframeBrowser.o", "NodeGraphEditorView.o", "DocumentEditorState.o"}
    if not required <= names or not all(path.is_file() and path.suffix == ".o" for path in paths):
        raise ValueError("Missing Debug application objects. Regenerate the project and rebuild the MacPoly app.")
    inputs = work / "input.list"
    inputs.write_text("".join(f"{path}\n" for path in paths if path.name != "MacPolyApp.o"))
    exe = work / source.stem
    subprocess.run([
        "xcrun", "swiftc", "-j", "2", "-swift-version", "6", "-target", "arm64-apple-macos15.0",
        "-parse-as-library", "-module-name", "KeyboardSmoke", "-I", products, "-L", products,
        "-I", ROOT / "Sources/PolyGeometry/include", "-Xlinker", "-filelist", "-Xlinker", inputs,
        "-lPolyMCP", "-lPolyJobs", "-lPolyMetal", "-lPolyExchange", "-lPolyEvaluation", "-lPolyStorage",
        "-lPolyAutomation", "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz", "-framework", "SceneKit", "-framework",
        "ModelIO", "-framework", "ImageIO", "-framework", "Security", source,
        "-o", exe,
    ], check=True, timeout=120)
    return exe


def run(derived):
    with tempfile.TemporaryDirectory(prefix="macpoly-keyboard-") as temp:
        work = Path(temp)
        exe = build_probe(derived, work, Path(__file__).with_suffix(".swift"))
        env = dict(os.environ, MACPOLY_ISOLATED_DEFAULTS="1")
        result = subprocess.run([exe], check=True, timeout=30, env=env, text=True, stdout=subprocess.PIPE)
        payload = json.loads(result.stdout)
        if payload.get("keyboardSmoke") != "pass" or not payload.get("localOnly"):
            raise ValueError("Unexpected keyboard smoke output")
        return payload


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--derived-data", type=Path,
                        default=os.getenv("MACPOLY_DERIVED_DATA", ROOT / ".build/DerivedData"))
    try:
        print(json.dumps(run(parser.parse_args().derived_data.resolve()), indent=2))
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Keyboard smoke failed: {error}\n")
