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
        self.archive = self.resources / "MacPolySurfaces.metallib"
        tools = patch.object(shaders, "toolchain", return_value=("metal", "metallib"))
        self.tools = tools.start()
        self.addCleanup(tools.stop)

    def test_missing_tools_preserve_runtime_fallback(self):
        self.tools.return_value = None
        shaders.stage(self.resources, [self.exe])
        self.assertFalse(self.out.exists())
        self.assertFalse(self.archive.exists())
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

    def test_existing_library_or_archive_protected(self):
        for path in (self.out, self.archive):
            with self.subTest(name=path.name):
                path.write_bytes(b"prior")
                with self.assertRaisesRegex(ValueError, "existing"):
                    shaders.stage(self.resources, [self.exe])
                self.assertEqual(path.read_bytes(), b"prior")
                path.unlink()

    def test_partial_link_does_not_publish(self):
        def fail_link(cmd, check):
            Path(cmd[-1]).write_bytes(b"partial")
            if cmd[0] == "metallib":
                raise subprocess.CalledProcessError(1, cmd)
        with patch.object(subprocess, "run", side_effect=fail_link), self.assertRaises(subprocess.CalledProcessError):
            shaders.stage(self.resources, [self.exe])
        self.assertEqual(set(self.resources.iterdir()), {self.source.parent, self.exe})

    def stage_with_mock_tools(self, status=0, archive_data=b"surfaces"):
        def compile_stage(cmd, check):
            target = Path(cmd[-1])
            self.assertEqual(target.parent.parent, self.resources)
            if cmd[0] == "metal":
                self.assertIn("-std=macos-metal2.4", cmd)
                self.assertIn("-fmetal-math-mode=safe", cmd)
                self.assertEqual(Path(cmd[cmd.index("-c") + 1]).read_bytes(), self.data)
            elif cmd[0] == "metallib":
                self.assertEqual(Path(cmd[1]).read_bytes(), b"metal")
            elif cmd[0] == "xcrun":
                self.assertEqual(cmd, ["xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library",
                                       "-swift-version", "6", "-target", "arm64-apple-macos15.0",
                                       shaders.ROOT / "Sources/PolyMetal/SurfacePipeline.swift",
                                       shaders.ROOT / "Scripts/compile_pipelines.swift",
                                       "-o", target.parent / "compile-pipelines"])
            else:
                self.assertFalse(check)
                self.assertEqual(cmd, [target.parent / "compile-pipelines",
                                       target.parent / self.out.name, target.parent / self.archive.name])
                self.assertEqual(cmd[0].read_bytes(), b"xcrun")
                self.assertEqual(cmd[1].read_bytes(), b"metallib")
                self.assertFalse(self.out.exists())
                self.assertFalse(self.archive.exists())
                if archive_data is not None:
                    target.write_bytes(archive_data)
                return subprocess.CompletedProcess(cmd, status)
            self.assertTrue(check)
            target.write_bytes(cmd[0].encode())
            return subprocess.CompletedProcess(cmd, 0)

        with patch.object(subprocess, "run", side_effect=compile_stage):
            shaders.stage(self.resources, [self.exe])

    def test_matches_runtime_math_and_language_and_stages_both_outputs(self):
        self.stage_with_mock_tools()
        self.assertEqual(self.out.read_bytes(), b"metallib")
        self.assertEqual(self.archive.read_bytes(), b"surfaces")
        self.assertEqual(set(self.resources.iterdir()), {self.source.parent, self.exe, self.out, self.archive})

    def test_no_gpu_keeps_library_and_discards_partial_archive(self):
        self.stage_with_mock_tools(status=77, archive_data=b"partial")
        self.assertEqual(self.out.read_bytes(), b"metallib")
        self.assertEqual(set(self.resources.iterdir()), {self.source.parent, self.exe, self.out})

    def test_partial_archive_failure_does_not_publish(self):
        with self.assertRaises(subprocess.CalledProcessError):
            self.stage_with_mock_tools(status=1, archive_data=b"partial")
        self.assertEqual(set(self.resources.iterdir()), {self.source.parent, self.exe})

    def test_failed_archive_rename_rolls_back_library(self):
        rename = Path.rename

        def fail_archive(path, destination):
            if destination == self.archive:
                raise OSError("archive rename failed")
            return rename(path, destination)

        with patch.object(Path, "rename", fail_archive), self.assertRaisesRegex(OSError, "archive rename"):
            self.stage_with_mock_tools()
        self.assertEqual(set(self.resources.iterdir()), {self.source.parent, self.exe})

    def test_missing_or_empty_archive_after_success_does_not_publish(self):
        for data in (None, b""):
            with self.subTest(data=data), self.assertRaisesRegex(ValueError, "archive"):
                self.stage_with_mock_tools(archive_data=data)
            self.assertEqual(set(self.resources.iterdir()), {self.source.parent, self.exe})


if __name__ == "__main__":
    unittest.main()
