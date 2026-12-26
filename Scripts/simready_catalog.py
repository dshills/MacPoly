"""Refresh the embedded SimReady selection on macOS, without downloading geometry.
Review the revision and the id, name and category of each row in SimReadyCatalog.swift
before running python3 Scripts/simready_catalog.py. Unverified entries abort the update.
"""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile

CATALOG = Path(__file__).resolve().parents[1] / "Sources/PolyJobs/SimReadyCatalog.swift"


def fetch(url, destination):
    subprocess.run(["curl", "-fsSL", "--proto", "=https", "--max-filesize", "2097152",
                    "--max-time", "30", "--retry", "2", "-o", destination, url], check=True)


def row(revision, asset, name, category):
    base = f"{asset}/simready_usd/"
    endpoint = f"https://huggingface.co/api/datasets/nvidia/simready-assets/tree/{revision}/{base[:-1]}?recursive=true"
    with tempfile.TemporaryDirectory() as temp:
        listing = Path(temp) / "listing.json"
        fetch(endpoint, listing)
        tree = json.loads(listing.read_text())
        files = {}
        for entry in tree:
            if entry["type"] != "file":
                continue
            path = entry["path"].removeprefix(base)
            if path.startswith("source_assets/") or ".thumbs" in path.split("/"):
                continue
            if not path.endswith((".usd", ".usda", ".usdc", ".png", ".jpg", ".jpeg")):
                continue
            if not re.fullmatch(r"[A-Za-z0-9_-][A-Za-z0-9_.-]*(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*", path):
                raise ValueError(path)
            files[path] = (entry["size"], entry["lfs"]["oid"])
        root, = [path for path in files if "/" not in path]
        if root not in (f"sm_{asset}_01.usd", f"sm_{asset}_01.usda"):
            raise ValueError(root)
        if not any(e["path"] == f"{base}.thumbs/256x256/{root}.png" for e in tree):
            raise ValueError(f"No preview for {asset}")
        scene = Path(temp) / root
        fetch(f"https://huggingface.co/datasets/nvidia/simready-assets/resolve/{revision}/{base}{root}", scene)
        if hashlib.sha256(scene.read_bytes()).hexdigest() != files[root][1]:
            raise ValueError(f"Unexpected root layer for {asset}")
        text = subprocess.check_output(["/usr/bin/usdcat", scene], text=True, timeout=10)
    if not all(re.search(pattern, text) for pattern in (
            r'asset_license = "CC-BY[ -]4\.0"', r'author = "NVIDIA"', r'metersPerUnit = 1\n', r'upAxis = "Z"')):
        raise ValueError(f"Review authorship, license and units for {asset}")
    x, y, z = map(float, re.search(r"float3 asset_extents = \((.+?)\)", text)[1].split(","))
    size = sum(item[0] for item in files.values())
    if size + 6 * files.get("payloads/geometries.usd", (0,))[0] > 512 << 20:
        raise ValueError(f"Package likely exceeds USD import budget for {asset}")
    manifest = "".join(f"{path}\t{n}\t{sha}\n" for path, (n, sha) in sorted(files.items()))
    digest = hashlib.sha256(manifest.encode()).hexdigest()
    fields = [asset, name, category, root.split(".")[-1], x, z, y, size, digest]
    return "        .init(" + ", ".join(json.dumps(f, ensure_ascii=False) for f in fields) + "),"


if __name__ == "__main__":
    text = CATALOG.read_text()
    revision = re.search('static let revision = "([0-9a-f]{40})"', text)[1]
    selection = re.findall(r'^        \.init\("(\w+)", "([^"]+)", "([^"]+)"', text, re.MULTILINE)
    if not selection or len(selection) != text.count(".init("):
        raise ValueError("Invalid catalog row")
    entries = [row(revision, *asset) for asset in selection]
    CATALOG.write_text(text[:text.index("        .init(")] + "\n".join(entries) + "\n    ]\n}\n")
