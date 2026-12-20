import tempfile
from pathlib import Path
import unittest
from unittest.mock import patch

import freeze


class FreezeTests(unittest.TestCase):
    def test_requires_paired_clean_build_and_identity(self):
        product = dict(productVersion="1.2.3", productBuild="42", executableDigestsSHA256={"cli": "a"*64})
        machine = dict(configuration="Release", architecture="arm64", gitCommit="a"*40, gitDirty=False)
        report = dict(**product, quickMode=False, machine=machine)
        freeze.validate_benchmark(report, machine["gitCommit"], product)
        for changed in [dict(quickMode=True), dict(productVersion="0"), dict(executableDigestsSHA256={}),
                        dict(machine=dict(machine, gitDirty=True)), dict(machine=dict(machine, gitCommit="b"*40)),
                        dict(machine=dict(machine, configuration="Debug"))]:
            with self.assertRaises(ValueError):
                freeze.validate_benchmark(dict(report, **changed), machine["gitCommit"], product)

    def test_verified_bytes_cannot_be_replaced(self):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder)
            source = output / "input"
            source.write_bytes(b"archive test")
            target = output / "products/app"
            freeze.copy_verified(source, target)
            with self.assertRaises(FileExistsError):
                freeze.copy_verified(source, target)
            link = output / "link"
            link.symlink_to(target)
            with self.assertRaises(ValueError):
                freeze.publish(output, dict(schema=1))
            link.unlink()
            fingerprint = freeze.publish(output, dict(schema=1))
            index = output / "candidate.json"
            self.assertEqual(fingerprint, freeze.digest(index))
            self.assertEqual(freeze.catalogue.load(index)["files"]["products/app"], freeze.digest(source))
            with self.assertRaises(FileExistsError):
                freeze.publish(output, dict(schema=1))

    def test_reference_rejects_drift_and_wrong_pin(self):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder)
            binary = output / "Blender"
            binary.write_bytes(b"fake executable")
            with patch.object(freeze.catalogue, "capture", side_effect=[{"v": 1}, {"v": 2}]):
                with self.assertRaisesRegex(ValueError, "Inconsistent"):
                    freeze.reference("stable", binary, output, output)
            with patch.object(freeze.catalogue, "capture", return_value={"v": 1}):
                with self.assertRaisesRegex(ValueError, "differs"):
                    freeze.reference("pinned", binary, output, output)
