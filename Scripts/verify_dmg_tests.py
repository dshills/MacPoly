"""Local receipt and cleanup tests. No disk devices, signing identities or apps required."""
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

import verify_dmg as verifier


class ReceiptTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        self.image = self.folder / "MacPoly-9.6.0-arm64.dmg"
        self.image.write_bytes(b"test")
        checksum = verifier.digest(self.image)
        self.receipt = dict(schemaVersion="1.0", architecture="arm64", minimumOS="15.0",
                            version="9.6.0", build="960", gitCommit="a" * 40, signatureType="developer_id",
                            hardenedRuntime=True, notarized=False, gatekeeperVerified=False,
                            artifacts=dict.fromkeys(verifier.BINARIES, "b" * 64))
        self.receipt["artifacts"]["dmg"] = dict(filename=self.image.name, bytes=4, sha256=checksum)
        line = f"{checksum}  {self.image.name}\n"
        self.image.with_suffix(".dmg.sha256").write_text(line)
        (self.folder / "checksums.sha256").write_text(line + "".join(
            "b" * 64 + "  " + member + "\n" for member in verifier.BINARIES.values()))

    def read(self):
        (self.folder / "package-manifest.json").write_text(json.dumps(self.receipt))
        return verifier.read_manifest(self.folder, "a" * 40)

    def test_wrong_candidate(self):
        self.assertEqual(self.receipt, self.read())
        for field, invalid in (("gitCommit", "f" * 40), ("signatureType", "ad_hoc"),
                               ("hardenedRuntime", 1), ("architecture", "x86_64"), ("notarized", "false")):
            with self.subTest(field=field), patch.dict(self.receipt, {field: invalid}), self.assertRaises(ValueError):
                self.read()

    def test_image_path_and_tampering(self):
        image = self.receipt["artifacts"]["dmg"]
        with patch.dict(image, filename="../" + self.image.name), self.assertRaises(ValueError):
            self.read()
        self.image.write_bytes(b"fake")
        with self.assertRaisesRegex(ValueError, "digest"):
            self.read()

    def test_worker_checksum(self):
        self.receipt["artifacts"]["extensionWorkerSHA256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "sidecars"):
            self.read()

    def test_detach_on_failure(self):
        mount = self.folder / "mount"
        reply = plistlib.dumps({"system-entities": [{"mount-point": str(mount)}]})
        with patch.object(verifier, "run", return_value=reply) as run:
            with self.assertRaisesRegex(ValueError, "read-only"):
                with verifier.mounted(self.image, mount):
                    self.fail("An ordinary directory was treated as a read-only mount")
            self.assertEqual(run.call_args.args, (verifier.HDIUTIL, "detach", mount))


if __name__ == "__main__":
    unittest.main()
