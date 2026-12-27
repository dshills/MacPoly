#!/usr/bin/env python3
"""Disposable build_times.py regression fixtures. Never invoke Xcode or a real product."""
from contextlib import redirect_stderr, redirect_stdout
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import build_times as bench

PATCH = b"""diff --git a/setting b/setting
--- a/setting
+++ b/setting
@@ -1 +1 @@
-before
+after
"""
SUMMARY = "Build Timing Summary\n\n{}\n\n** BUILD SUCCEEDED **\n"
COMPILE = "SwiftCompile (1 task) | 4.664 seconds"
HEADINGS = r"""SwiftCompile normal arm64 (in target 'MacPoly' from project 'MacPoly')
SwiftCompile normal arm64 Compiling\ BatchRename.swift /repo/BatchRename.swift (in target 'MacPoly' from project 'MacPoly')
SwiftCompile normal arm64 /repo/BatchRename.swift (in target 'MacPoly' from project 'MacPoly')
"""


class Accounting(unittest.TestCase):
    def test_task_count_comes_from_summary(self):
        log = HEADINGS + SUMMARY.format(COMPILE)
        self.assertEqual(bench.target_events(log), {"SwiftCompile": {"MacPoly": 1}})
        self.assertEqual(bench.parse_timing_summary(log)["SwiftCompile"]["tasks"], 1)

    def test_incomplete_or_ambiguous_summary(self):
        for log in ("", SUMMARY.format(""), SUMMARY.format("broken"),
                    SUMMARY.format(COMPILE) * 2, SUMMARY.format(COMPILE + "\n" + COMPILE), "Build Timing Summary\n" + COMPILE):
            with self.subTest(log=log), self.assertRaises(ValueError):
                bench.parse_timing_summary(log)

    def test_missing_buckets_are_not_zero(self):
        samples = [{"wallSeconds": 2, "timingSummary": {"Ld": {"tasks": i, "seconds": 3 * i}}}
                   for i in (1, 2)]
        samples.append({"wallSeconds": 1, "timingSummary": {}})
        self.assertEqual(bench.summarize_runs(samples)["buckets"]["Ld"],
                         {"medianTasks": 1.5, "observations": 2, "medianSeconds": 4.5})

    def test_pair_before_taking_median(self):
        paired = bench.paired_summary([10, 20, 100], [9, 10, 99])
        self.assertEqual(paired["medianChangePercent"], -10)
        self.assertEqual(paired["deltasSeconds"], [-1, -10, -1])


class Harness(unittest.TestCase):
    def setUp(self):
        tmp = bench.checked(bench.BUILD_ROOT / "tmp")
        tmp.mkdir(parents=True, exist_ok=True)
        scratch = tempfile.TemporaryDirectory(prefix="build-times-test-", dir=tmp)
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()
        self.build = self.root / ".build"
        self.runs = self.build / "build-times"
        roots = patch.multiple(bench, ROOT=self.root, BUILD_ROOT=self.build, BENCH_ROOT=self.runs)
        roots.start()
        self.addCleanup(roots.stop)
        self.build.mkdir()
        self.patch = self.build / "candidate.patch"
        self.patch.write_bytes(PATCH)
        for rel, text in [(bench.APP_TARGET_REL, bench.APP_ANCHOR), (bench.CORE_TARGET_REL, bench.CORE_ANCHOR),
                          ("setting", "before"), ("Scripts/build_identity.py", "# never executed"),
                          ("MacPoly.xcodeproj/project.pbxproj", "project")]:
            path = self.root / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text + "\n")
        self.bad_build = None
        self.build_count = 0
        self.build_environments = []
        # Never use ambient build overrides in a fixture, including on CI.
        environment = patch.dict(os.environ, {"XCODE_XCCONFIG_FILE": "", "MACPOLY_VEYRA_HELPER": ""})
        environment.start()
        self.addCleanup(environment.stop)
        self.revision = "a" * 40
        self.toolchain = "fixture"
        self.real_run = subprocess.run
        stub = patch.object(subprocess, "run", side_effect=self.stub_command)
        stub.start()
        self.addCleanup(stub.stop)

    def stub_command(self, cmd, **kwargs):
        # Only allow file operations on the tiny private fixture. No fallback to Xcode.
        cwd = Path(kwargs.get("cwd", self.root))
        self.assertTrue(cwd.resolve().is_relative_to(self.root))
        if cmd == ["git", "rev-parse", "HEAD"]:
            output = self.revision
        elif cmd == ["xcodebuild", "-version"]:
            output = self.toolchain
        elif cmd[0] == "/bin/cp":
            src, dst = map(Path, cmd[-2:])
            if src != self.root / ".build/ReferenceFigure/Generate":
                self.assertEqual(src.parent, self.root)
            self.assertTrue(dst.resolve().is_relative_to(self.runs))
            if sys.platform == "darwin":
                return self.real_run(cmd, **kwargs)
            (shutil.copytree if src.is_dir() else shutil.copyfile)(src, dst)
            output = None
        elif cmd[:2] == ["git", "apply"]:
            self.assertTrue(cwd.is_relative_to(self.runs))
            return self.real_run(cmd, **kwargs)
        elif cmd[0] == "xcodegen":
            (cwd / "MacPoly.xcodeproj/project.pbxproj").write_text("regenerated\n")
            output = None
        elif cmd[0] == "xcodebuild":
            self.assertEqual(cwd.parent / "DerivedData", Path(cmd[cmd.index("-derivedDataPath") + 1]))
            self.assertTrue(cwd.is_relative_to(self.runs))
            self.build_environments.append((cwd.parent, kwargs.get("env", {}), cmd))
            return self.fake_build(cmd, cwd)
        elif cmd[0] == sys.executable and cmd[1].endswith("/Scripts/build_identity.py"):
            output = json.dumps({"productVersion": "fixture", "executableDigestsSHA256": {
                "cli": "equal", "helper": "equal"}})
        elif cmd[0] == "/usr/bin/codesign":
            output = b""
        else:
            self.fail(f"Unexpected subprocess {cmd}")
        return subprocess.CompletedProcess(cmd, 0, stdout=output)

    def fake_build(self, cmd, repo):
        self.build_count += 1
        products = repo.parent / "DerivedData/Build/Products/Debug"
        app = products / "MacPoly.app/Contents"
        binary = app / "MacOS/MacPoly"
        core = (repo / bench.CORE_TARGET_REL).read_bytes()
        body = (repo / bench.APP_TARGET_REL).read_bytes() + core
        changed = not binary.exists() or binary.read_bytes() != body
        if self.bad_build != "stale":
            for file, data in ((binary, body), (products / "macpoly", core), (app / "Helpers/macpoly", core)):
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(data)
        row = COMPILE if changed or self.bad_build == "recompile" else "PhaseScriptExecution (2 tasks) | 0.2 seconds"
        if self.bad_build == "missing-task":
            row = "PhaseScriptExecution (1 task) | 0.1 seconds"
        raw = b"raw\xff\r\n" + SUMMARY.format(row).encode()
        return subprocess.CompletedProcess(cmd, 1 if self.bad_build == "fail" else 0, stdout=raw)

    def invoke(self, *args):
        with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
            bench.main(["--repeats", "1", *map(str, args)])

    def fresh(self, name="fixture", *options):
        before = set(self.runs.glob("*"))
        self.invoke("--name", name, *options)
        directory, = set(self.runs.glob("*")) - before
        return directory

    def test_fresh_reuse_provenance_and_preservation(self):
        directory = self.fresh("candidate", "--patch", self.patch, "--regen-xcodegen")
        report, = directory.glob("report-*.json")
        original = report.read_bytes()
        first = json.loads(original)
        self.assertEqual(first["mode"], "fresh")
        self.assertIn("cold", first["scenarios"])
        self.assertEqual(first["provenance"]["patchSHA256"], hashlib.sha256(PATCH).hexdigest())
        self.assertEqual(first["provenance"]["inputs"]["revision"], self.revision)
        self.assertTrue(first["provenance"]["regenerated"])
        self.assertEqual((directory / "repo/setting").read_text(), "after\n")
        self.assertEqual((self.root / "setting").read_text(), "before\n")
        self.assertEqual((directory / "applied.patch").read_bytes(), PATCH)
        self.patch.write_text("unrelated replacement")
        self.invoke("--reuse-dir", directory.name)
        other, = set(directory.glob("report-*.json")) - {report}
        reuse = json.loads(other.read_bytes())
        self.assertEqual(reuse["mode"], "reuse")
        self.assertNotIn("cold", reuse["scenarios"])
        self.assertEqual(reuse["provenance"], first["provenance"])
        self.assertEqual(reuse["patch"], str(self.patch))
        for scenario in bench.SCENARIOS:
            sample = reuse["scenarios"][scenario]["runs"][0]
            self.assertTrue(sample["verification"]["coreMarkerInEmbeddedCLI"])
            self.assertTrue(sample["verification"]["appMarkerPresent"])
        self.assertEqual(report.read_bytes(), original)
        self.assertEqual(self.build_count, 7)
        self.assertEqual(len(list(directory.glob("logs/*/*.log"))), 7)
        self.assertEqual((self.root / bench.APP_TARGET_REL).read_text(), bench.APP_ANCHOR + "\n")

    def test_rotated_pairs_with_same_slug_and_distinct_inputs(self):
        a = self.fresh("same")
        b = self.fresh("same", "--patch", self.patch)
        self.invoke("--interleave", a, b, "--repeats", 2)
        path, = self.runs.glob("interleaved-*.json")
        report = json.loads(path.read_text())
        self.assertIsNone(report["provenance"][a.name]["patch"])
        self.assertIsNotNone(report["provenance"][b.name]["patch"])
        self.assertEqual(len(report["paired"][b.name]["appEdit"]["deltasSeconds"]), 2)
        for key in bench.SCENARIOS:
            samples = report["variants"][a.name][key]["runs"]
            self.assertEqual([v["position"] for v in samples], [1, 2])
        with self.assertRaises(SystemExit):
            self.invoke("--interleave", a, a)

    def test_invalid_options_and_traversal_before_build(self):
        for value in ("", ".", "..", "a/b", "a" * 65, "-escape", "white space"):
            with self.assertRaises(ValueError):
                bench.validate_slug(value)
        for args in (("--name", "a", "--skip-cold"), ("--interleave", "a", "b", "--patch", self.patch),
                     ("--reuse-dir", "a", "--regen-xcodegen"), ("--interleave", "a"),
                     ("--name", "a", "--repeats", "0"), ("--name", "a", "--xcodebuild-arg", "clean"),
                     ("--name", "a", "--xcodebuild-arg", "SYMROOT=/outside"),
                     ("--name", "a", "--out", self.root / "setting"), ("--reuse-dir", "../escape"),
                     ("--name", "a", "--patch", "../bad.patch"), ("--name", "a", "--out", self.patch)):
            with self.subTest(args=args), self.assertRaises((ValueError, SystemExit)):
                self.invoke(*args)
        self.assertEqual(self.build_count, 0)
        self.assertEqual(self.patch.read_bytes(), PATCH)

    def test_external_links_and_nonprivate_edits(self):
        directory = self.fresh()
        outside = self.build / "outside"
        outside.mkdir()
        victim = outside / "private"
        victim.write_text("untouched")
        for rel in ("logs", "repo/Sources/MacPoly", "repo/Sources/PolyCore/AnimationCurveEditing.swift",
                    "DerivedData/Build", "repo/.build", bench.MARKER_NAME):
            with self.subTest(rel=rel):
                dest = directory / rel
                backup = dest.with_name(dest.name + "-saved")
                if dest.exists():
                    dest.rename(backup)
                dest.symlink_to(outside if rel != bench.MARKER_NAME else victim)
                with self.assertRaises(ValueError):
                    self.invoke("--reuse-dir", directory)
                dest.unlink()
                if backup.exists():
                    backup.rename(dest)
        target = directory / "repo" / bench.APP_TARGET_REL
        os.link(target, outside / "other")
        with self.assertRaises(ValueError):
            bench.edit_source(directory / "repo", "appEdit", None, "never")
        with self.assertRaises(ValueError):
            self.invoke("--reuse-dir", directory)
        self.assertEqual(victim.read_text(), "untouched")
        self.assertEqual(self.build_count, 4)

    def test_missing_sentinel_git_checkout_and_changed_inputs(self):
        directory = self.fresh()
        unmarked = self.runs / "unmarked"
        unmarked.mkdir()
        with self.assertRaises(FileNotFoundError):
            self.invoke("--reuse-dir", unmarked)
        for name in (".git", "repo/.git"):
            (directory / name).write_text("gitdir: elsewhere")
            with self.assertRaises(ValueError):
                self.invoke("--reuse-dir", directory)
            (directory / name).unlink()
        for options in (("--jobs", "2"), ("--configuration", "Release"), ("--scheme", "Other"),
                        ("--xcodebuild-arg", "SOME_SETTING=NO")):
            with self.assertRaises(ValueError):
                self.invoke("--reuse-dir", directory, *options)
        for attr in ("revision", "toolchain"):
            with patch.object(self, attr, "changed"), self.assertRaises(ValueError):
                self.invoke("--reuse-dir", directory)
        for path in (self.root / "setting", directory / "repo/MacPoly.xcodeproj/project.pbxproj",
                     directory / "repo" / bench.CORE_TARGET_REL):
            original = path.read_bytes()
            path.write_bytes(original + b"drift")
            with self.assertRaises(ValueError):
                self.invoke("--reuse-dir", directory)
            path.write_bytes(original)
        self.assertEqual(self.build_count, 4)

    def test_failures_preserve_raw_output_and_invalidate_readiness(self):
        for failure in ("fail", "recompile", "stale", "missing-task"):
            with self.subTest(failure=failure):
                self.bad_build = None
                directory = self.fresh()
                self.bad_build = failure
                with self.assertRaises(RuntimeError):
                    self.invoke("--reuse-dir", directory, "--skip-cold")
                self.assertFalse((directory / bench.MARKER_NAME).exists())
                with self.assertRaises(FileNotFoundError):
                    self.invoke("--reuse-dir", directory)
                rejected, = [p for p in directory.glob("logs/*/*.json") if "error" in json.loads(p.read_text())]
                self.assertTrue(rejected.with_suffix(".log").read_bytes().startswith(b"raw\xff\r\n"))

    def test_output_and_marker_writes_remain_private(self):
        target = self.root / bench.APP_TARGET_REL
        saved = target.read_bytes()
        with self.assertRaises(ValueError):
            bench.edit_source(self.root, "appEdit", None, "never")
        self.assertEqual(saved, target.read_bytes())
        redirect = self.build / "link"
        redirect.symlink_to(self.root)
        with self.assertRaises(ValueError):
            bench.new_file(redirect / "setting", b"never")
        with self.assertRaises(FileExistsError):
            bench.new_file(self.patch, b"never")
        self.assertEqual(self.patch.read_bytes(), PATCH)
        with self.assertRaises(ValueError):
            self.invoke("--name", "a", "--out", redirect / "report")
        with self.assertRaises(ValueError):
            self.invoke("--name", "a", "--patch", redirect / "setting")
        self.assertEqual(self.build_count, 0)

    def test_nested_generated_aliases_and_saved_patch_drift(self):
        directory = self.fresh("candidate", "--patch", self.patch)
        derived = directory / "DerivedData"
        inside = derived / "private"
        inside.write_text("local")
        os.link(inside, derived / "also-local")
        bench.audit_generated(derived)
        os.link(inside, self.build / "shared")
        with self.assertRaisesRegex(ValueError, "hard link"):
            self.invoke("--reuse-dir", directory)
        (self.build / "shared").unlink()
        (directory / "applied.patch").write_bytes(b"modified")
        with self.assertRaisesRegex(ValueError, "Saved patch"):
            self.invoke("--reuse-dir", directory)
        self.assertEqual(self.build_count, 4)

    def test_preflight_rejects_stale_products_and_incomplete_metadata(self):
        directory = self.fresh()
        ready = directory / bench.MARKER_NAME
        state = json.loads(ready.read_text())
        ready.write_text(json.dumps({"version": 1}))
        with self.assertRaises(ValueError):
            self.invoke("--reuse-dir", directory)
        ready.write_text(json.dumps(state))
        helper = directory / "DerivedData/Build/Products/Debug/MacPoly.app/Contents/Helpers/macpoly"
        helper.write_bytes(b"stale")
        with self.assertRaisesRegex(AssertionError, "embedded=False"):
            self.invoke("--reuse-dir", directory)
        self.assertEqual(self.build_count, 4)

    def test_external_overrides_are_rejected_before_xcode_or_mutation(self):
        for name in ("XCODE_XCCONFIG_FILE", "MACPOLY_VEYRA_HELPER"):
            with self.subTest(name=name), patch.dict(os.environ, {name: str(self.patch)}):
                with patch.object(subprocess, "run", side_effect=AssertionError("unexpected subprocess")):
                    with self.assertRaisesRegex(ValueError, name):
                        self.invoke("--name", "blocked")
        for name in ("XCODE_XCCONFIG_FILE", "MACPOLY_VEYRA_HELPER", "HOME", "PYTHONPYCACHEPREFIX",
                     "PYTHONDONTWRITEBYTECODE"):
            with self.subTest(name=name), self.assertRaises(SystemExit):
                self.invoke("--name", "blocked", "--xcodebuild-arg", name + "=YES")
        self.assertFalse(self.runs.exists())
        directory = self.fresh()
        ready = directory / bench.MARKER_NAME
        prior = ready.read_bytes()
        with patch.dict(os.environ, {"XCODE_XCCONFIG_FILE": str(self.patch)}):
            with self.assertRaisesRegex(ValueError, "XCODE_XCCONFIG_FILE"):
                self.invoke("--reuse-dir", directory)
        self.assertEqual(ready.read_bytes(), prior)
        self.assertEqual(self.build_count, 4)

    def test_phase_environment_and_materials_are_private_per_run(self):
        outer_home = self.build / "outside"
        outer_home.mkdir()
        with patch.dict(os.environ, {"HOME": str(outer_home), "PYTHONPYCACHEPREFIX": str(outer_home)}):
            a = self.fresh("a")
            b = self.fresh("b")
            self.invoke("--interleave", a, b)
            self.assertEqual(os.environ["HOME"], str(outer_home))
        self.assertEqual(len(self.build_environments), 14)
        for directory, env, cmd in self.build_environments:
            self.assertNotIn("XCODE_XCCONFIG_FILE", env)
            self.assertFalse(env.get("MACPOLY_VEYRA_HELPER"))
            self.assertEqual(env["PYTHONDONTWRITEBYTECODE"], "1")
            for name in ("HOME", "PYTHONDONTWRITEBYTECODE", "PYTHONPYCACHEPREFIX"):
                self.assertIn(name + "=" + env[name], cmd)
            for name in ("HOME", "PYTHONPYCACHEPREFIX", "TMPDIR"):
                self.assertTrue(Path(env[name]).resolve().is_relative_to(directory))
            home = Path(env["HOME"])
            self.assertEqual(home, directory / "home")
            cache = home / "Library/Caches/MacPoly/Materials"
            self.assertTrue(cache.is_dir())
        self.assertFalse(list(outer_home.iterdir()))
        cache = a / "home/Library/Caches/MacPoly/Materials"
        cache.rename(cache.with_name("saved"))
        cache.symlink_to(outer_home)
        with self.assertRaises(ValueError):
            self.invoke("--reuse-dir", a)
        self.assertEqual(self.build_count, 14)

    def test_embed_bytecode_does_not_mask_input_changes(self):
        original_build = self.fake_build

        def embedding(cmd, repo):
            cache = repo / "Scripts/__pycache__"
            cache.mkdir(exist_ok=True)
            (cache / "build_identity.cpython-39.pyc").write_text(str(self.build_count))
            return original_build(cmd, repo)

        with patch.object(self, "fake_build", side_effect=embedding):
            directory = self.fresh()
            self.invoke("--reuse-dir", directory)
        repo = directory / "repo"
        cache = repo / "Scripts/__pycache__"
        bytecode = cache / "build_identity.cpython-39.pyc"
        bytecode.unlink()
        bytecode.symlink_to(self.patch)
        with self.assertRaises(ValueError):
            self.invoke("--reuse-dir", directory)
        bytecode.unlink()
        for path in (cache / "input.py", repo / "Scripts/build_identity.py"):
            with self.subTest(path=path):
                path.write_text("changed")
                with self.assertRaisesRegex(ValueError, "clone changed"):
                    self.invoke("--reuse-dir", directory)
                path.unlink()
        self.assertEqual(self.build_count, 7)

    def test_prepared_helper_is_the_only_copied_build_input(self):
        helper = self.build / "ReferenceFigure/Generate"
        helper.parent.mkdir()
        helper.write_bytes(b"fixture")
        helper.chmod(0o755)
        (self.build / "Libraries").mkdir()
        (self.build / "Libraries/ignored").write_text("generated")
        directory = self.fresh()
        clone = directory / "repo/.build/ReferenceFigure/Generate"
        self.assertEqual(clone.read_bytes(), b"fixture")
        self.assertTrue(os.access(clone, os.X_OK))
        self.assertFalse(clone.samefile(helper))
        self.assertFalse((directory / "repo/.build/Libraries/ignored").exists())
        for target in (clone, helper):
            with self.subTest(target=target):
                target.write_bytes(b"changed")
                with self.assertRaises(ValueError):
                    self.invoke("--reuse-dir", directory)
                target.write_bytes(b"fixture")
                target.chmod(0o644)
                with self.assertRaises(ValueError):
                    self.invoke("--reuse-dir", directory)
                target.unlink()
                with self.assertRaises(ValueError):
                    self.invoke("--reuse-dir", directory)
                target.write_bytes(b"fixture")
                target.chmod(0o755)
        self.assertEqual(self.build_count, 4)
        self.invoke("--reuse-dir", directory)
        self.assertEqual(self.build_count, 7)

    def test_new_or_linked_debug_helper_blocks_reuse(self):
        run = self.fresh()
        helper = run / "repo/.build/ReferenceFigure/Generate"
        helper.parent.mkdir(parents=True, exist_ok=True)
        helper.write_bytes(b"unrecorded")
        helper.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "clone changed"):
            self.invoke("--reuse-dir", run)
        outside = self.build / "ReferenceFigure"
        outside.symlink_to(helper.parent)
        with self.assertRaisesRegex(ValueError, "Linked"):
            self.invoke("--name", "other")
        self.assertEqual(self.build_count, 4)

    def test_incomplete_cold_build_is_not_warm(self):
        self.bad_build = "fail"
        with self.assertRaises(RuntimeError):
            self.invoke("--name", "aborted")
        directory, = self.runs.iterdir()
        self.assertFalse((directory / bench.MARKER_NAME).exists())
        self.assertEqual(len(list(directory.glob("logs/*/cold-1.log"))), 1)


if __name__ == "__main__":
    unittest.main(verbosity=2)
