"""Rebuild embedded metadata from the pinned CC0 archives. See docs/GAME_PROVIDERS.md."""
import argparse
import base64
import hashlib
import itertools
import json
import re
import textwrap
import zipfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMMIT = "910146fb1a9e598f9eafd3bf0fa6ef8294d5f693"
KITS = {
    "animated-characters-protagonists": "Characters",
    "animated-characters-retro": "Characters",
    "animated-characters-survivors": "Characters",
    "mini-forest": "Fantasy",
    "mini-dungeon": "Fantasy",
    "mini-arcade": "Arcade",
    "mini-arena": "Action",
    "car-kit": "Vehicles",
    "castle-kit": "Fantasy",
    "fantasy-town-kit": "Fantasy",
    "pirate-kit": "Pirates",
    "platformer-kit": "Platformer",
    "space-kit": "Space",
    "survival-kit": "Survival",
}


def sha(data):
    return hashlib.sha256(data).hexdigest()


def metadata(data):
    assert data[:8] == b'glTF\x02\0\0\0' and int.from_bytes(data[8:12], 'little') == len(data)
    assert data[16:20] == b'JSON'
    scene = json.loads(data[20:20 + int.from_bytes(data[12:16], 'little')])
    assert all('uri' not in item for key in ('images', 'buffers') for item in scene.get(key, []))
    return scene


def transform(point, node):
    """glTF TRS. The selected models have no matrix transforms."""
    assert "matrix" not in node
    p = [s * x for s, x in zip(node.get("scale", [1] * 3), point)]
    x, y, z, w = node.get("rotation", [0, 0, 0, 1])
    rotation = [[1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w)],
                [2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w)],
                [2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)]]
    return [t + sum(a*b for a, b in zip(row, p)) for t, row in zip(node.get("translation", [0] * 3), rotation)]


def dimensions(scene):
    """Approximate rest bounds in metres, using transformed position accessor bounds."""
    points = []

    def visit(index, ancestors):
        node = scene["nodes"][index]
        path = [node] + ancestors
        if "mesh" in node:
            for part in scene["meshes"][node["mesh"]]["primitives"]:
                accessor = scene["accessors"][part["attributes"]["POSITION"]]
                for p in itertools.product(*zip(accessor["min"], accessor["max"])):
                    for step in path:
                        p = transform(p, step)
                    points.append(p)
        for child in node.get("children", []):
            visit(child, path)

    for root in scene["scenes"][scene.get("scene", 0)]["nodes"]:
        visit(root, [])
    result = [round(max(axis)-min(axis), 6) for axis in zip(*points)]
    return result if len(result) == 3 and min(result) > 0 else []


def kenney(archive):
    root = "tge-assets-" + COMMIT + "/"
    with zipfile.ZipFile(archive) as source:
        assert source.comment.decode() == COMMIT
        assert "CC0" in source.read(root+"LICENSE").decode()
        kits = {kit['id']: kit for kit in json.loads(source.read(root+"catalog.json"))["packs"]}
        for key, category in KITS.items():
            kit = kits[key]
            assert kit['license'] == 'CC0-1.0' and kit['author'] == 'Kenney'
            assert kit['url'] == 'https://kenney.nl/assets/' + key
            for model in kit['models']:
                identifier = model["id"]
                pack, slug = identifier.split("/")
                assert pack == key and re.fullmatch("[a-z0-9_-]+", slug)
                assert model["file"] == f"packs/{identifier}.glb"
                assert model["thumb"] == f"packs/{key}/thumbs/{slug}.webp"
                assert source.getinfo(root + model['thumb']).file_size > 0
                data = source.read(root + model["file"])
                # Some catalog sizes predate GLB padding changes. Measure the pinned files directly.
                scene = metadata(data)
                clips = [a['name'] for a in scene.get('animations', [])]
                yield dict(id=identifier, name=model['name'], category=category, pack=kit['name'],
                           dimensions=dimensions(scene), bytes=len(data), digest=sha(data),
                           rigged=bool(scene.get('skins')), clips=clips)


def generate(folder):
    rows = list(kenney(folder / "source.zip"))
    assert len({row['id'] for row in rows}) == len(rows)
    raw = json.dumps(rows, separators=(',', ':')).encode()
    encoded = base64.b64encode(zlib.compress(raw, level=9)).decode()
    lines = textwrap.indent('\n'.join(textwrap.wrap(encoded, 112)), '        ')
    first = (folder / "ual.glb").read_bytes()
    assert sha(first) == "69591853d817488edaa8fd9bf8fc1d821eaeaf789f8627b3cd23b41c4ed67997"
    assert sha((folder / "ual2.zip").read_bytes()) == "4008ea208a604773a2b2177d965f0f5d3195498b5bf838c3f5785d68e95f2a68"
    with zipfile.ZipFile(folder / "ual2.zip") as archive:
        base = "Universal Animation Library 2[Standard]/"
        assert b'CC0' in archive.read(base + 'License.txt')
        second = archive.read(base + "Unreal-Godot/UAL2_Standard.glb")
    clips = [[clip["name"] for clip in metadata(data)['animations']] for data in (first, second)]
    assert all(len(set(names)) == 43 for names in clips)
    poses = []
    for pack, ids in [("ual1", ["mannequin"] + clips[0]), ("ual2", ["mannequin-female"] + clips[1])]:
        for name in ids:
            image = (folder / "poses" / pack / (name + ".webp")).read_bytes()
            assert image[8:12] == b"WEBP" and len(image) < 16 << 10
            poses.append(dict(id=f"{pack}/{name}", image=base64.b64encode(image).decode()))
    preview_json = json.dumps(poses, separators=(',', ':')).encode()
    previews = base64.b64encode(zlib.compress(preview_json, level=9)).decode()
    pose_lines = textwrap.indent('\n'.join(textwrap.wrap(previews, 112)), '        ')
    return f'''// Generated by Scripts/game_pack_catalog.py. CC0 metadata from Kenney and Quaternius.
// See docs/GAME_PROVIDERS.md for mirrors, licenses and version pins.
extension KenneyProvider {{
    static let revision = "{COMMIT}"
    static let records = OnlineAssetTransfer.records(Record.self, """
{lines}
        """, length: {len(raw)})
}}

extension QuaterniusProvider {{
    static let firstClips = {json.dumps(clips[0])}
    static let secondClips = {json.dumps(clips[1])}
    static let poses = OnlineAssetTransfer.records(Pose.self, """
{pose_lines}
        """, length: {len(preview_json)})
}}
'''


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, help="Folder containing source.zip, ual.glb and ual2.zip")
    args = parser.parse_args()
    (ROOT / "Sources/PolyJobs/GamePackCatalog.swift").write_text(generate(args.folder))
