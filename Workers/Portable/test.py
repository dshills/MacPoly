"""A self-contained asymmetric chart and refusal suite for the portable reader."""
import copy
import hashlib
import json
import platform
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest

BINARY = Path(sys.argv.pop(1)).resolve()
IDENTITY = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]


def digest(data):
    return hashlib.sha256(data).hexdigest()


class NvidiaProbe(unittest.TestCase):
    def test_no_driver_overrides(self):
        call = subprocess.run([BINARY, "--probe-nvidia", "driver.so"], capture_output=True, timeout=10)
        self.assertEqual(call.returncode, 2)
        self.assertFalse(call.stdout)

    @unittest.skipIf(sys.platform == "linux" and platform.machine() == "x86_64",
                     "Do not touch actual CUDA devices during CI")
    def test_unsupported_platform(self):
        call = subprocess.run([BINARY, "--probe-nvidia"], capture_output=True, timeout=10)
        self.assertEqual(call.returncode, 1)
        report = json.loads(call.stdout)
        self.assertEqual(report["status"], "UNSUPPORTED_PLATFORM")
        self.assertIs(report["enabled"], False)
        self.assertIs(report["qualified"], False)
        self.assertIn("Linux", report["reason"])


class Diagnostic(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(dir=".")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.output = self.root / "film.rgba"
        (self.root / "blobs").mkdir()
        # The translated triangle covers (1.5,1.5), (13.5,1.5), (1.5,13.5)
        # in the 16 x 16 film. The texture is asymmetric to detect either flip.
        self.scene = dict(
            version=1, profile="surface-1", shot='A: "test"', frame=12, tick="9007199254740993",
            fps=[24000, 1001], width=16, height=16, samples=64, bounces=4, transparent=True,
            camera=dict(view=IDENTITY, projection=[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, -2, -1, 0, 0, -2, 0],
                        focalMM=18, near=1, far=2),
            environment=[0.25, 0, 2], lights=[dict(position=[1, 2, 3], color=[1, 1, 1], intensity=50)],
            materials=[dict(color=[1, 0.5, 1], texture=dict(width=2, height=2, rgba=self.blob(
                bytes([255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 128, 255, 0, 0, 0, 255]))))],
            meshes=[dict(count=3, triangles=1,
                         positions=self.blob(struct.pack("<9f", -1.96875, 1.21875, -1.5,
                                                         0.28125, 1.21875, -1.5,
                                                         -1.96875, -1.03125, -1.5)),
                         normals=self.blob(struct.pack("<3f", 0, 0, 1) * 3),
                         uvs=self.blob(struct.pack("<6f", 0, 0, 1, 0, 0, 1)),
                         indices=self.blob(struct.pack("<3I", 0, 1, 2)))],
            instances=[dict(mesh=0, material=0, transform=IDENTITY[:12] + [0.75, 0, 0, 1])])

    def blob(self, data):
        key = digest(data)
        (self.root / "blobs" / key).write_bytes(data)
        return key

    def invoke(self, scene, expect_success=True):
        data = scene if isinstance(scene, bytes) else json.dumps(scene, sort_keys=True, separators=(",", ":")).encode()
        (self.root / "scene.json").write_bytes(data)
        result = subprocess.run([BINARY, self.root, self.output], capture_output=True, timeout=10)
        if not expect_success:
            self.assertEqual(result.returncode, 1, result)
            self.assertFalse(self.output.exists())
            return
        self.assertEqual(result.returncode, 0, result)
        film = self.output.read_bytes()
        self.output.unlink()
        self.assertEqual(len(film), 16 * 16 * 16)
        self.assertEqual(json.loads(result.stdout), {
            "sceneSHA256": digest(data), "filmSHA256": digest(film), "diagnostic": "albedo",
            **{k: scene[k] for k in ("tick", "frame", "fps", "width", "height")}})
        return lambda x, y: struct.unpack_from("<4f", film, 16 * (16 * y + x))

    def test_inspect_before_upload(self):
        manifest = self.root / "scene.json"
        files = {path.name: path.stat().st_size for path in (self.root / "blobs").iterdir()}
        (self.root / "blobs").rename(self.root / "offline")
        def inspect():
            manifest.write_text(json.dumps(self.scene, sort_keys=True, separators=(",", ":")))
            return subprocess.run([BINARY, "distributed", "inspect", manifest], capture_output=True, timeout=10)
        self.assertEqual(json.loads(inspect().stdout), dict(scene=digest(manifest.read_bytes()),
                                                          filmBytes=4096, blobs=files))
        self.scene["lights"] *= 17
        self.assertEqual(inspect().returncode, 1)
        self.scene["lights"] = []
        self.scene["meshes"][0]["indices"] = self.scene["meshes"][0]["positions"]
        self.assertEqual(inspect().returncode, 1)

    def test_project(self):
        pixel = self.invoke(self.scene)
        self.assertEqual(pixel(4, 4), (1, 0, 0, 1))
        self.assertEqual(pixel(10, 4), (0, 0.5, 0, 1))
        self.assertAlmostEqual(pixel(4, 10)[2], 0.2158605)
        self.assertEqual(pixel(7, 4), (0.5, 0.25, 0, 1))
        self.assertEqual(pixel(14, 14), (0, 0, 0, 0))
        self.scene["transparent"] = False
        self.assertEqual(self.invoke(self.scene)(14, 14), (0.25, 0, 2, 1))

    def test_depth(self):
        self.scene["materials"].append(dict(color=[0.25, 0.5, 0.75]))
        other = copy.deepcopy(self.scene["instances"][0])
        self.scene["instances"].append(other)
        other["material"] = 1
        other["transform"][14] = -0.25
        self.assertEqual(self.invoke(self.scene)(4, 4), (1, 0, 0, 1))
        other["transform"][14] = 0.25
        self.assertEqual(self.invoke(self.scene)(4, 4), (0.25, 0.5, 0.75, 1))

    def test_refusals(self):
        for path, value in [
            (["version"], 2), (["profile"], "unsupported"), (["extra"], True), (["width"], 4097),
            (["samples"], -1), (["transparent"], 1), (["tick"], "001"), (["fps"], [121, 1]),
            (["shot"], "\n"), (["camera", "projection"], IDENTITY), (["camera", "near"], -1),
            (["lights", 0, "intensity"], float("inf")), (["environment"], [-1, 0, 0]),
            (["meshes", 0, "count"], 4), (["meshes", 0, "indices"], self.blob(struct.pack("<3I", 0, 1, 3))),
            (["meshes", 0, "uvs"], self.blob(struct.pack("<f", float("nan")) * 6)),
            (["meshes", 0, "positions"], "../" + "0" * 61), (["meshes", 0, "normals"], "f" * 64),
            (["instances", 0, "transform", 0], 0), (["instances", 0, "mesh"], 1),
            (["materials", 0, "shader"], "unsupported"), (["materials", 0, "texture", "height"], 1234)
        ]:
            with self.subTest(path=path):
                scene = copy.deepcopy(self.scene)
                node = scene
                for key in path[:-1]:
                    node = node[key]
                node[path[-1]] = value
                self.invoke(scene, False)
        canonical = json.dumps(self.scene, sort_keys=True, separators=(",", ":")).encode()
        self.invoke(b'{"bounces":2,' + canonical[1:], False)
        self.invoke(canonical + b" ", False)
        self.invoke(canonical.replace(b'"near":1', b'"near":1.0'), False)

    def test_blob_integrity(self):
        normal = self.root / "blobs" / self.scene["meshes"][0]["normals"]
        alternate = self.root / "substitute"
        normal.rename(alternate)
        normal.symlink_to(alternate.resolve())
        self.invoke(self.scene, False)
        normal.unlink()
        normal.write_bytes(bytes(36))
        self.invoke(self.scene, False)


if __name__ == "__main__":
    unittest.main()
