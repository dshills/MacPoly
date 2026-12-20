"""Q30 foreign file, profile, publication and approval checks."""
from pathlib import Path
import hashlib
import json
import subprocess
import sys

cli = Path(sys.argv[1]).resolve()
folder = Path(sys.argv[2]).resolve()


def invoke(*args, expected=0):
    process = subprocess.run([cli, *args, "--json"], stdout=subprocess.PIPE, check=False)
    envelope = json.loads(process.stdout)
    if process.returncode != expected or envelope["exitCode"] != expected:
        raise ValueError((args, process.returncode, envelope["errors"]))
    return envelope


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


profiles = invoke("exchange", "profiles")["result"]["profiles"]
if len({(p["format"], p["direction"]) for p in profiles}) != 26:
    raise ValueError("Incomplete profile matrix.")
report = {}
for ext in ("glb", "gltf", "obj", "usd", "usda", "usdc", "usdz"):
    incoming, package = folder / ("Foreign." + ext), folder / ("Input-" + ext + ".macpoly")
    original = digest(incoming)
    operation = ("exchange", "import", incoming, "--output", package)
    if ext == "gltf":
        invoke(*operation, expected=3)
        if package.exists():
            raise ValueError("An unapproved external file was published.")
    result = invoke(*operation, "--root", folder)
    bounds = invoke("inspect", package)["result"]["bounds"]
    if bounds != {"valid": True, "min": [1, 1.5, 3.75], "max": [3, 2.5, 4.25]} or original != digest(incoming):
        raise ValueError((ext, bounds))
    report[ext] = {"source": original, "bounds": bounds, "warnings": result["warnings"]}
    if ext == "gltf":
        manifest = package / "manifest.json"
        previous = digest(manifest)
        invoke(*operation, "--root", folder, expected=5)
        if previous != digest(manifest):
            raise ValueError("Failed import overwrote existing package.")
        target = folder / "Copy.obj"
        target.write_text("preserve")
        params = (package, "--format", "obj", "--sidecars")
        check = invoke("exchange", "preflight", *params)["result"]["report"]
        export = ("exchange", "export", *params, "--overwrite", "--output", target)
        invoke(*export, expected=4)
        if target.read_text() != "preserve":
            raise ValueError("Unapproved export overwrote destination.")
        invoke(*export, "--allow-loss", ",".join(check["requiredLossCodes"]))
        if "mtllib " not in target.read_text():
            raise ValueError("Approved export missing material library.")
(folder / "incoming.json").write_text(json.dumps(report, indent=2))
print("Q30 independent input passed", len(report), "formats")
