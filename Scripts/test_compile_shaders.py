"""Unit checks for staging offline shaders without the optional Metal toolchain."""
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import compile_shaders as shaders


class MetalTools(unittest.TestCase):
    def test_only_compiler_resolves_by_name(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            for name in ("metal", "metallib"):
                path = folder / name
                path.touch(mode=0o755)
            calls = [subprocess.CompletedProcess([], 1, stdout=""),
                     subprocess.CompletedProcess([], 0, stdout=str(folder / "metal")),
                     subprocess.CompletedProcess([], 0, stdout=b"-fmetal-math-mode")]
            with patch.object(shaders.shutil, "which", return_value="xcrun"), patch.object(
                    subprocess, "run", side_effect=calls):
                self.assertEqual(shaders.toolchain(), (folder / "metal", folder / "metallib"))


class StageShaders(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.resources = Path(temp.name)
        self.source = self.resources / "Shaders" / shaders.SOURCE.name
        self.source.parent.mkdir()
        self.data = shaders.SOURCE.read_bytes()
        self.source.write_bytes(self.data)
        self.exe = self.resources / "macpoly"
        self.exe.write_bytes(b"binary\0" + self.data + b"\0")
        self.out = self.resources / "MacPolyShaders.metallib"
        tools = patch.object(shaders, "toolchain", return_value=("metal", "metallib"))
        self.tools = tools.start()
        self.addCleanup(tools.stop)

    def test_missing_tools_preserve_runtime_fallback(self):
        self.tools.return_value = None
        shaders.stage(self.resources, [self.exe])
        self.assertFalse(self.out.exists())
        self.assertEqual(self.source.read_bytes(), self.data)

    def test_stale_or_nested_source_refused(self):
        helper = self.resources / "helper"
        for before, after in ((b"volume", b"\0"), (b"\0", b"more kernels\0")):
            helper.write_bytes(before + self.data + after)
            with self.assertRaisesRegex(ValueError, "helper"):
                shaders.stage(self.resources, [self.exe, helper])
        self.source.write_bytes(b"another build")
        with self.assertRaisesRegex(ValueError, "stale"):
            shaders.stage(self.resources, [self.exe])

    def test_existing_library_protected(self):
        self.out.write_bytes(b"prior")
        with self.assertRaisesRegex(ValueError, "existing"):
            shaders.stage(self.resources, [self.exe])
        self.assertEqual(self.out.read_bytes(), b"prior")

    def test_partial_link_does_not_publish(self):
        def fail_link(cmd, check):
            Path(cmd[-1]).write_bytes(b"partial")
            if cmd[0] == "metallib":
                raise subprocess.CalledProcessError(1, cmd)
        with patch.object(subprocess, "run", side_effect=fail_link), self.assertRaises(subprocess.CalledProcessError):
            shaders.stage(self.resources, [self.exe])
        self.assertEqual(set(self.resources.iterdir()), {self.source.parent, self.exe})

    def test_matches_runtime_math_and_language(self):
        def compile_stage(cmd, check):
            self.assertTrue(check)
            if cmd[0] == "metal":
                self.assertIn("-std=macos-metal2.4", cmd)
                self.assertIn("-fmetal-math-mode=safe", cmd)
                self.assertEqual(Path(cmd[cmd.index("-c") + 1]).read_bytes(), self.data)
            else:
                self.assertEqual(Path(cmd[1]).read_bytes(), b"metal")
            Path(cmd[-1]).write_bytes(cmd[0].encode())
        with patch.object(subprocess, "run", side_effect=compile_stage):
            shaders.stage(self.resources, [self.exe])
        self.assertEqual(self.out.read_bytes(), b"metallib")


if __name__ == "__main__":
    unittest.main()
