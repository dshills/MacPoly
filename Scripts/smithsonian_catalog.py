"""Rebuild the offline museum index using public metadata, not model downloads.

Requires Python 3 and duckdb. See docs/SMITHSONIAN.md for scope and attribution.
"""
from collections import Counter
import hashlib
import json
import re
import subprocess
from urllib.parse import quote, unquote

import duckdb

from polyhaven_catalog import AGENT, ROOT, embed

MIRROR = "https://huggingface.co/datasets/hugging-3d/smithsonian-open-access-3d"
REVISION = "5440d125d315272083a991c232d1158eb2038932"
CACHE = ROOT / ".build/Smithsonian"
# SHA-256 digests of the metadata shards at the pinned revision.
SHARDS = [
    "fb59986352352ce0d7ef28c1dedc333b27bd355805056a70efcb0aaa8df17c69",
    "fdb556807d0d7ac80ddf00c65fad5b377249044423065e51f0337c0bbba21f0c",
    "20a54b682e3d60cfe49f4452a603ecb7c936e108e0a2c338511cb58c7bb2b21d",
    "7ee8d5109dda09f948683e93710f3626cc6d6b518ae639ae44fe7d8838294eb1",
    "c95089e2250c03102faf77f146821fdf70d6ba37336630d62829b51c354e3294",
    "9049bedf6c3d989cd552e5cf5be5cc3e6b8e28bdf152cb354f767a4b093c399f",
    "ebc723c556c1141f943d6295f1e2d594b92ff82a0c5585ba324490a628e819c7",
    "b14ad86f26505cac3f41306f6476dceb836362bc74bcb3252f0698b658c32025",
    "94f464d4f3f22391d0290bcd4361c0693ea04947cd593c139a37fb26833e1830",
    "86f712d0b22fc5c83acac51e87c826004ecfc0c0d4f99468cc27097d35a5aae6",
    "0d6f697bc3b2d445c034dcac79a4401a100b776676c32d5cb456c7e28a548bbf",
    "788c58d62b4133155feaedc83cd664af8892508f04e7bdf25cb3f0811648f3eb",
]
COLLECTIONS = {
    "NASM": "Air and Space", "NMAH": "American History", "CHNDM": "Design",
    "NMAAHC": "African American History and Culture", "NMAfA": "African Art",
    "FSG": "Asian Art", "SAAM": "American Art", "NPG": "Portraits",
    "SAO": "Astronomy", "NMNHPALEO": "Fossils", "NMNHEDUCATION": "Natural History",
    "NMNHENTO": "Insects", "NMNHBOTANY": "Botany", "OFEO-SG": "Gardens",
    "NMNHMAMMALS": "Mammals", "NMNHFISHES": "Fish", "NMNHINV": "Invertebrates",
    "DPO": "Natural History",
}
SCALES = {"m": 1, "cm": 0.01, "mm": 0.001, "in": 0.0254}
# Older objects sometimes have multiple packages or unhelpfully similar names.
LABELS = {
    "d8c636ce": "Space Shuttle Discovery (OV-103)", "d8c6457e": "Apollo 11 Command Module · Exterior",
    "57d30b85": "Pergolesi side chair", "ff607e3c": "English side chair, 1750–60",
    "d8c642d6": "Abraham Lincoln · Hands", "c02c239d": "Abraham Lincoln · Life mask",
    "95e603a6": "Andrew Jackson · Silver medal", "341c96cd": "Woolly mammoth",
    "106e215b": "Megalodon", "d8c623be": "Triceratops horridus",
    "a18922b9": "Davenport electric motor · US patent 132",
}
# Specific questionable scale labels and the Apollo interior with conflicting units.
EXCLUDE = {"d8c63e8a", "57b37e00", "d9b6756d", "d8c62f94", "c3a1b002", "c3d10433", "571330ee"}


def inputs():
    CACHE.mkdir(parents=True, exist_ok=True)
    files = []
    for i, digest in enumerate(SHARDS):
        path = CACHE / f"train-{i:05}.parquet"
        if not path.exists():
            url = f"{MIRROR}/resolve/{REVISION}/metadata/train-{i:05}-of-{len(SHARDS):05}.parquet"
            subprocess.run(["curl", "-fsSL", "--proto", "=https", "--max-filesize", "40000000",
                            "--max-time", "120", "--retry", "2", "-A", AGENT, "-o", path, url], check=True)
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError(f"Unexpected metadata shard: {path}")
        files.append(str(path))
    return files


def curated(row):
    package, title, unit, owner, record_id, raw, url, size, digest, preview, stats, types, topics, classes = row
    key = package[:8]
    if unit not in COLLECTIONS or key in EXCLUDE:
        return None
    # Require CC0 on this exact 3D media record. A CC0 image, metadata record,
    # or license declaration on the hosting dataset alone is insufficient.
    record = json.loads(raw)["content"]["descriptiveNonRepeating"]
    media = next((m for m in record["online_media"]["media"] if m.get("id") == "3d_package:" + package), {})
    if media.get("type") != "3d_voyager" or media.get("usage", {}).get("access") != "CC0":
        return None
    base = f"https://3d-api.si.edu/content/document/3d_package:{package}/"
    file = next((f for f in media["resources"] if f.get("url") == url), None)
    if not file or not url.startswith(base + "resources/") or not url.endswith(".glb"):
        return None
    filename = unquote(url.split("/")[-1])
    if "/" in filename or "\\" in filename or not re.fullmatch("[0-9a-f]{64}", digest):
        raise ValueError(url)
    units = file["attributes"][0]["UNITS"]
    # This specific export is already in metres. Its 12.29 × 2.77 × 6.44
    # bounds agree with the item's museum dimensions, despite its cm tag.
    if key == "d8c62e5e":
        units = "m"
    scale = SCALES[units]
    dimensions = [round(v * scale, 6) for v in json.loads(stats)["bbox_extents"]]
    if len(dimensions) != 3 or min(dimensions) <= 0 or max(dimensions) > 50:
        return None
    if unit == "NMNHINV" and not 0.01 <= max(dimensions) <= 0.8:
        return None
    if unit == "NMNHPALEO" and key not in ("341c96cd", "d8c623be") and not 0.01 <= max(dimensions) <= 1:
        return None
    if not preview:
        preview = f"https://smithsonian-open-access.s3.us-west-2.amazonaws.com/3d/{package}/scene-image-medium.jpg"
    elif not preview.startswith(base):
        return None
    label = LABELS.get(key, title)
    tags = [unit, record_id, *types[:4], *topics[:6], *classes[:1]]
    if label != title:
        tags.append(title)
    category = COLLECTIONS[unit]
    if unit == "NMNHINV" and classes:
        group = classes[0]
        category = {"Anthozoa": "Corals", "Gastropoda": "Shells", "Bivalvia": "Shells"}.get(group, category)
        tags.append({"Asteroidea": "starfish", "Echinoidea": "sea urchin", "Malacostraca": "crustacean",
                     "Demospongiae": "sponge", "Hexactinellida": "glass sponge"}.get(group, "marine life"))
    if key in ("d8c623be", "1a090f67", "49a64b98", "68adcbc1"):
        tags.append("dinosaur")
    return dict(id=package, name=label, category=category, museum=owner,
                filename=quote(filename, safe="()-_."), bytes=size, digest=digest, thumbnail=preview,
                units=units, dimensions=dimensions, tags=list(dict.fromkeys(tags)))


def main():
    records = duckdb.connect().execute("""
        SELECT package_id, title, unit_code, data_source, record_id, record_json, mesh_url, size_bytes,
               sha256, preview_url, stats_json, object_type, topic, tax_class
        FROM read_parquet(?) WHERE media_usage_access = 'CC0' AND license = 'CC0-1.0'
          AND NOT draco_compressed AND mesh_source = 'download_low_resolution'
          AND gltf_textures > 0 AND size_bytes BETWEEN 1 AND 41943040 AND faces BETWEEN 1 AND 300000
        ORDER BY package_id
    """, [inputs()]).fetchall()
    items, names, groups = [], set(), Counter()
    for record in records:
        row = curated(record)
        if not row:
            continue
        category = row["category"]
        # Limit repeat scans and diversify the taxonomic groups, so a single
        # collection of hundreds of very similar shells does not dominate.
        group = record[-1][0] if record[2] == "NMNHINV" and record[-1] else ""
        if group and groups[group] >= 12:
            continue
        if (category, row["name"]) in names:
            continue
        names.add((category, row["name"]))
        groups[group] += 1
        items.append(row)
    def order(row):
        return (row["category"] not in ("Air and Space", "American History"), row["category"], row["name"])
    embed(sorted(items, key=order), "Smithsonian", MIRROR + "/tree/" + REVISION, "smithsonian_catalog.py")
    print(Counter(r["category"] for r in items), Counter(r["units"] for r in items))


if __name__ == "__main__":
    main()
