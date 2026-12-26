"""Refresh the free JPG material index from ambientCG API v3."""
import hashlib
import json
import re
from polyhaven_catalog import embed, request

SOURCE = "https://ambientcg.com/api/v3/assets"
INCLUDE = "title,url,tags,dimensions,maps,downloads,thumbnails,releaseDate"


def generate(items):
    rows = []
    for item in sorted(items, key=lambda row: row["id"]):
        key = item["id"]
        if not re.fullmatch("[A-Za-z0-9]+", key) or item["url"] != "https://ambientcg.com/a/" + key:
            raise ValueError(key)
        sizes = {}
        for d in item["downloads"]:
            match = re.fullmatch(r"([124])K-JPG", d["attributes"])
            if not match or d["extension"] != "zip" or not 0 < d["size"] <= 256 << 20:
                continue
            if d["url"] != f'https://ambientcg.com/get?file={key}_{d["attributes"]}.zip':
                raise ValueError("Unexpected download URL for " + key)
            sizes[match[1]] = d["size"]
        if "color" not in item["maps"] or not sizes:
            continue
        dims = [item["dimensions"][axis] / 100 for axis in ("width", "height")]  # cm to m
        if not all(0.0001 <= x <= 1000 for x in dims):
            dims = []
        preview = item["thumbnails"]["256-PNG"]
        if not preview.startswith("https://acg-media.struffelproductions.com/"):
            raise ValueError(preview)
        category = re.split(r" [0-9]{3}", item["title"], 1)[0]
        # The v3 API publishes sizes but no digest. Key the revision on the
        # published date and the metadata which affects the extracted material.
        fingerprint = json.dumps([sizes, dims, sorted(item["maps"])], sort_keys=True).encode()
        revision = item["releaseDate"] + "-" + hashlib.sha256(fingerprint).hexdigest()[:20]
        rows.append(dict(id=key, name=item["title"], category=category, sizes=sizes,
                         tags=[t for t in item["tags"] if not t.isdecimal()], dimensions=dims,
                         thumbnail=preview, revision=revision))
    embed(rows, "AmbientCG", SOURCE, "ambientcg_catalog.py")


if __name__ == "__main__":
    items = []
    while True:
        page = request(f"{SOURCE}?type=material&sort=alphabet&limit=500&offset={len(items)}&include={INCLUDE}")
        items.extend(page["assets"])
        if len(items) == page["totalResults"]:
            break
        if not page["assets"] or len(items) > page["totalResults"]:
            raise ValueError("Incomplete ambientCG catalog")
    generate(items)
