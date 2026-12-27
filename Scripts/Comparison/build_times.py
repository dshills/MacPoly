#!/usr/bin/env python3
"""Time isolated MacPoly Debug builds. Only fresh directories get a cold sample.

--name creates a private APFS copy under .build/build-times. --reuse-dir and
--interleave require completed runs with matching checkout and build inputs.
Interrupted runs retain their logs but cannot be reused. Reports are create-only.
Each run owns its materials cache. Debug helpers come from .build/ReferenceFigure/Generate.
Unset XCODE_XCCONFIG_FILE and MACPOLY_VEYRA_HELPER before benchmarking.
Use trusted local project files and patches. This is not a sandbox for build code.
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass, field
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import statistics
import subprocess
import sys
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
BUILD_ROOT = ROOT / ".build"
BENCH_ROOT = BUILD_ROOT / "build-times"
MARKER_NAME = ".macpoly-bench-isolated.json"
TOOL_ID = "Scripts/Comparison/build_times.py"
PREPARED_HELPER = Path(".build/ReferenceFigure/Generate")
MATERIALS_CACHE = Path("Library/Caches/MacPoly/Materials")
EXTERNAL_OVERRIDES = ("XCODE_XCCONFIG_FILE", "MACPOLY_VEYRA_HELPER")
PHASE_SETTINGS = ("HOME", "PYTHONDONTWRITEBYTECODE", "PYTHONPYCACHEPREFIX")

SLUG_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$")
APP_TARGET_REL = Path("Sources/MacPoly/BatchRename.swift")
CORE_TARGET_REL = Path("Sources/PolyCore/AnimationCurveEditing.swift")

APP_ANCHOR = '        if mode == .replace && find.isEmpty { return Preview(issue: "Enter the text to find.") }'
CORE_ANCHOR = "    func nearestValid(_ value: Double) -> Double {\n        switch self {"

SCENARIOS = ("unchanged", "appEdit", "polyCoreEdit")
EDITS = {"appEdit": APP_TARGET_REL, "polyCoreEdit": CORE_TARGET_REL}
TIMING_RE = re.compile(r"^(.+?)\s+\((\d+)\s+tasks?\)\s+\|\s+(\d+(?:\.\d+)?)\s+seconds?$")


def validate_slug(name: str) -> str:
    if not isinstance(name, str) or not SLUG_RE.fullmatch(name):
        raise ValueError(
            f"Invalid name {name!r}: must match {SLUG_RE.pattern} "
            "(alphanumeric start, only [A-Za-z0-9_-], max 64 chars, no path separators or '..')."
        )
    return name


def checked(path: Path, root: Path | None = None) -> Path:
    """Reject links at every component below the canonical checkout, even internal ones."""
    root = root or ROOT
    if ".." in path.parts or path == root or not path.is_relative_to(root):
        raise ValueError(f"Expected a child of {root}, got {path}")
    current = ROOT
    for part in path.relative_to(ROOT).parts:
        current /= part
        if current.is_symlink():
            raise ValueError(f"Linked benchmark path: {current}")
    return path


def regular(path: Path) -> Path:
    info = checked(path).stat()
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
        raise ValueError(f"Expected private regular file: {path}")
    return path


def ensure_bench_root() -> Path:
    checked(BENCH_ROOT).mkdir(parents=True, exist_ok=True)
    return BENCH_ROOT


def private_fd(path: Path, flags: int) -> int:
    """Open relative to directory handles so a swapped parent cannot redirect a write."""
    parts = checked(path, BUILD_ROOT).relative_to(ROOT).parts
    directory = os.open(ROOT, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        for name in parts[:-1]:
            child = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=directory)
            os.close(directory)
            directory = child
        return os.open(parts[-1], flags | os.O_NOFOLLOW, 0o600, dir_fd=directory)
    finally:
        os.close(directory)


def new_file(path: Path, data: bytes) -> None:
    # A second invocation must never truncate an earlier report or a linked destination.
    with os.fdopen(private_fd(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL), "wb") as stream:
        stream.write(data)


def write_json(path: Path, value: dict) -> None:
    new_file(path, (json.dumps(value, indent=2, sort_keys=True) + "\n").encode())


def validate_output_path(raw: Path) -> Path:
    path = checked(ROOT / raw, BUILD_ROOT)
    if path.exists() or (path.is_relative_to(BENCH_ROOT) and path.parent != BENCH_ROOT):
        raise ValueError(f"Refusing to overwrite a file or write inside a run: {path}")
    return path


def audit_generated(root: Path) -> None:
    """Xcode sometimes creates internal links. Never follow them out of the run."""
    def failed(error):
        raise error

    if not checked(root).exists():
        return
    # Xcode can hard-link two products within DerivedData. Account for every
    # name before permitting reuse, so writing one cannot change an outside file.
    links = {}
    for directory, dirs, files in os.walk(root, onerror=failed):
        for name in dirs + files:
            path = Path(directory) / name
            info = path.lstat()
            if stat.S_ISLNK(info.st_mode):
                if not path.resolve().is_relative_to(root):
                    raise ValueError(f"Generated link escapes {root}: {path}")
            elif stat.S_ISREG(info.st_mode) and info.st_nlink > 1:
                identity = (info.st_dev, info.st_ino)
                links[identity] = links.get(identity, info.st_nlink) - 1
    if any(links.values()):
        raise ValueError(f"Generated hard link escapes {root}")


def marker_source(scenario: str, marker: str | None) -> str:
    if scenario == "appEdit":
        if marker is None:
            return APP_ANCHOR
        return APP_ANCHOR + f'\n        let _benchAppMarker = "{marker}"; _ = _benchAppMarker'
    if marker is None:
        return CORE_ANCHOR
    return CORE_ANCHOR.replace(
        "switch self {", f'let _benchCoreMarker = "{marker}"; _ = _benchCoreMarker\n        return switch self {{'
    )


def replace_marker(text: str, scenario: str, old: str | None, new: str | None) -> str:
    anchor = marker_source(scenario, old)
    if text.count(anchor) != 1:
        raise ValueError(f"Expected one {scenario} anchor with the recorded marker")
    return text.replace(anchor, marker_source(scenario, new), 1)


def edit_source(repo: Path, scenario: str, old: str | None, new: str) -> None:
    path = regular(checked(repo / EDITS[scenario], BENCH_ROOT))
    # No truncation before the opened file and exact previous marker have been checked.
    fd = private_fd(path, os.O_RDWR)
    with os.fdopen(fd, "r+b") as stream:
        if os.fstat(fd).st_nlink != 1:
            raise ValueError(f"Shared edit target: {path}")
        updated = replace_marker(stream.read().decode(), scenario, old, new)
        stream.seek(0)
        stream.write(updated.encode())
        stream.truncate()


def root_inputs(root: Path):
    """Use the same allowlist for the copy and its digest, including the optional Debug helper."""
    for path in sorted(root.iterdir()):
        if root == ROOT and path.name == ".git":
            continue
        if path.name == ".build":
            # Embed macpoly CLI and Resources reads this file despite .build being ignored.
            # Include a non-executable copy too, so adding execute permission invalidates reuse.
            helper = checked(root / PREPARED_HELPER)
            if helper.exists():
                yield regular(helper)
        else:
            yield path


def tree_digest(root: Path, markers: dict | None = None) -> str:
    """Fingerprint actual copied inputs, including dirty/untracked files, outside timing.

    Remove only the exact marker insertions recorded for this run. Reject any other
    change, including a regenerated project or an edit elsewhere in a marked file.
    """
    digest = hashlib.sha256()
    marked = {path: key for key, path in EDITS.items() if key in (markers or {})}

    def visit(folder):
        entries = root_inputs(root) if folder == root else sorted(folder.iterdir())
        for path in entries:
            if path.is_symlink() or path.name.lower() == ".git":
                raise ValueError(f"Linked input or nested Git checkout: {path}")
            if path.name == ".DS_Store":
                continue
            if path.is_dir():
                visit(path)
                continue
            rel = path.relative_to(root)
            info = path.stat()
            if not stat.S_ISREG(info.st_mode) or (root != ROOT and info.st_nlink != 1):
                raise ValueError(f"Unsafe input: {path}")
            # Importing Scripts.build_identity from the embed phase can leave bytecode.
            # Keep link checks above, and hash real sources and bundled resources as usual.
            if rel.parent == Path("Scripts/__pycache__") and path.suffix == ".pyc":
                continue
            digest.update(os.fsencode(rel) + b"\0")
            digest.update(f"f{info.st_mode & 0o111}\0".encode())
            content = hashlib.sha256()
            with path.open("rb") as stream:
                if rel in marked:
                    scenario = marked[rel]
                    text = replace_marker(stream.read().decode(), scenario, markers[scenario], None)
                    content.update(text.encode())
                else:
                    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                        content.update(chunk)
            digest.update(content.digest())

    visit(root)
    return digest.hexdigest()


def clone_repo(src: Path, dst: Path) -> None:
    checked(dst, BENCH_ROOT).mkdir(exist_ok=False)
    for entry in root_inputs(src):
        target = checked(dst / entry.relative_to(src), dst)
        target.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["/bin/cp", "-cR", str(entry), str(target)], check=True)


def clean_environment() -> dict[str, str]:
    # XCODE_XCCONFIG_FILE can override even command-line settings, including output paths.
    # An explicit Veyra helper would bypass the fingerprinted, private copy.
    env = os.environ.copy()
    for name in EXTERNAL_OVERRIDES:
        if env.pop(name, ""):
            raise ValueError(f"Unset {name} before benchmarking")
    return env


def build_inputs(args) -> dict:
    env = clean_environment()
    return {
        "revision": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
        "sourceSHA256": tree_digest(ROOT),
        "xcode": subprocess.check_output(["xcodebuild", "-version"], cwd=ROOT, text=True, env=env).strip(),
        "scheme": args.scheme, "configuration": args.configuration,
        "jobs": args.jobs, "xcodebuildArgs": args.xcodebuild_arg,
    }


@dataclass
class Run:
    directory: Path
    provenance: dict
    markers: dict = field(default_factory=dict)
    logs: Path = field(init=False)
    samples: dict = field(default_factory=lambda: {name: [] for name in SCENARIOS})

    @property
    def repo(self):
        return self.directory / "repo"

    @property
    def derived(self):
        return self.directory / "DerivedData"

    @property
    def home(self):
        return checked(self.directory / "home", BENCH_ROOT)

    def environment(self) -> dict[str, str]:
        # make_materials.sh populates AND prunes this cache. Do not let a run reach
        # the developer's library or share a warm cache with another variant.
        home = self.home
        for folder in (home / MATERIALS_CACHE, home / "tmp", home / "pycache"):
            if not checked(folder).is_dir():
                raise ValueError(f"Missing private build directory: {folder}")
        env = clean_environment()
        env.update(HOME=str(home), TMPDIR=str(home / "tmp") + "/",
                   PYTHONDONTWRITEBYTECODE="1", PYTHONPYCACHEPREFIX=str(home / "pycache"))
        return env

    def verify(self):
        return verify_products(self.repo, self.derived, self.provenance["inputs"]["configuration"],
                               self.markers.get("appEdit"), self.markers.get("polyCoreEdit"),
                               env=self.environment())

    def check_snapshot(self):
        if tree_digest(checked(self.repo), self.markers) != self.provenance["preparedSHA256"]:
            raise ValueError(f"Benchmark clone changed: {self.repo}")

    def start(self, session: str, fresh: bool):
        self.logs = checked(self.directory / "logs" / session, BENCH_ROOT)
        self.logs.mkdir(exist_ok=False)
        if not fresh:
            # Consume readiness before the first write to a warmed clone. Another
            # invocation cannot claim this run until a successful finish restores it.
            ready = regular(self.directory / MARKER_NAME)
            ready.rename(self.logs / "previous.json")
            if self.state() != json.loads((self.logs / "previous.json").read_text()):
                raise ValueError("Run changed during validation")
        write_json(self.logs / "inputs.json", self.state())

    def state(self):
        return {"version": 3, "tool": TOOL_ID, "checkoutRoot": str(ROOT),
                "runInode": self.directory.stat().st_ino,
                "runDir": str(self.directory), "provenance": self.provenance, "markers": self.markers}


def fresh_run(args, inputs: dict) -> Run:
    slug = validate_slug(args.name)
    patch = regular(ROOT / args.patch).read_bytes() if args.patch else None
    prefix = slug + time.strftime("-%Y%m%d-%H%M%S-", time.gmtime())
    directory = Path(tempfile.mkdtemp(prefix=prefix, dir=ensure_bench_root()))
    run = Run(directory, {
        "slug": slug, "createdAt": time.time(), "inputs": inputs,
        "patch": str(args.patch) if args.patch else None,
        "patchSHA256": hashlib.sha256(patch).hexdigest() if patch is not None else None,
        "regenerated": args.regen_xcodegen,
    })
    print(f"Fresh run: {directory}", flush=True)
    (run.home / MATERIALS_CACHE).mkdir(parents=True)
    (run.home / "tmp").mkdir()
    (run.home / "pycache").mkdir()
    run.provenance["materialsCache"] = str(run.home / MATERIALS_CACHE)
    clone_repo(ROOT, run.repo)
    if tree_digest(run.repo) != inputs["sourceSHA256"]:
        raise ValueError("Source changed during clone")
    if patch is not None:
        new_file(directory / "applied.patch", patch)
        # Avoid discovering the enclosing source worktree. Git rejects escaping paths.
        env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
        env["GIT_CEILING_DIRECTORIES"] = str(directory)
        subprocess.run(["git", "apply", "--no-index", "-p1", "-"], cwd=run.repo,
                       input=patch, env=env, check=True)
        if args.regen_xcodegen:
            tree_digest(run.repo)  # Reject a newly linked project before regeneration.
            audit_generated(run.repo / ".build")
    if args.regen_xcodegen:
        subprocess.run(["xcodegen", "generate", "--spec", "project.yml"], cwd=run.repo,
                       env=run.environment(), check=True)
    run.provenance["preparedSHA256"] = tree_digest(run.repo)
    audit_generated(run.repo / ".build")
    run.derived.mkdir(exist_ok=False)
    (directory / "logs").mkdir(exist_ok=False)
    return run


def warmed_run(raw: str, inputs: dict) -> Run:
    bench = ensure_bench_root()
    path = Path(raw)
    directory = checked((bench if len(path.parts) == 1 else ROOT) / path, bench)
    if directory.parent != bench or not directory.is_dir():
        raise ValueError(f"Expected a direct run directory below {bench}")
    if checked(directory / ".git").exists():
        raise ValueError(f"Refusing a Git worktree: {directory}")
    state = json.loads(regular(directory / MARKER_NAME).read_text(encoding="utf-8"))
    if (not isinstance(state, dict) or state.get("version") != 3
            or not isinstance(state.get("markers"), dict) or not isinstance(state.get("provenance"), dict)):
        raise ValueError(f"Unsupported or incomplete run: {directory}")
    run = Run(directory, state["provenance"], state["markers"])
    if state != run.state() or set(run.markers) != set(EDITS):
        raise ValueError(f"Missing completed run for this checkout: {directory}")
    for key, kind in (("appEdit", "APP"), ("polyCoreEdit", "CORE")):
        if not re.fullmatch(rf"MACPOLY_BENCH_{kind}_[0-9a-f]{{32}}", str(run.markers[key])):
            raise ValueError(f"Invalid prior marker for {key}")
    validate_slug(run.provenance["slug"])
    if run.provenance["inputs"] != inputs:
        raise ValueError(f"Source, toolchain or build settings changed: {directory}")
    if run.provenance["patchSHA256"] is not None:
        patch = regular(directory / "applied.patch").read_bytes()
        if hashlib.sha256(patch).hexdigest() != run.provenance["patchSHA256"]:
            raise ValueError("Saved patch changed")
    for child in (run.repo, run.derived, directory / "logs"):
        if not checked(child).is_dir():
            raise ValueError(f"Missing run directory: {child}")
    run.check_snapshot()
    audit_generated(run.home)
    audit_generated(run.derived)
    audit_generated(run.repo / ".build")
    run.verify()
    return run


def parse_timing_summary(log_text: str) -> dict:
    """Xcode's task totals can overlap. They are never added to the wall clock."""
    summary = {}
    started = False
    finished = False
    for line in map(str.strip, log_text.splitlines()):
        if line == "Build Timing Summary":
            if started:
                raise ValueError("Multiple timing summaries")
            started = True
        elif started and line == "** BUILD SUCCEEDED **":
            finished = True
        elif started and not finished and line and not line.startswith("note:"):
            match = TIMING_RE.fullmatch(line)
            if not match or match[1] in summary:
                raise ValueError(f"Ambiguous timing row: {line}")
            summary[match[1]] = {"tasks": int(match[2]), "seconds": float(match[3])}
    if not summary or not finished:
        raise ValueError("Missing or incomplete build timing summary")
    return summary


def target_events(log_text: str) -> dict:
    """Diagnostic headings by target. Xcode prints several SwiftCompile lines per task."""
    events = {}
    for line in log_text.splitlines():
        kind = line.partition(" ")[0]
        if kind not in ("SwiftCompile", "CompileSwiftSources", "SwiftEmitModule", "CompileC",
                        "Ld", "Libtool", "PhaseScriptExecution", "CodeSign"):
            continue
        if kind == "SwiftCompile" and not re.search(r"\sCompiling(?:\\|\s)", line):
            continue
        match = re.search(r"\(in target '([^']+)'", line)
        if match:
            bucket = events.setdefault(kind, {})
            bucket[match[1]] = bucket.get(match[1], 0) + 1
    return events


def run_xcodebuild(run: Run, scenario: str, index: int, position: int = 1) -> dict:
    inputs = run.provenance["inputs"]
    log_path = checked(run.logs / f"{scenario}-{index}.log", BENCH_ROOT)
    env = run.environment()
    cmd = [
        "xcodebuild", "-project", str(checked(run.repo / "MacPoly.xcodeproj")),
        "-scheme", inputs["scheme"], "-configuration", inputs["configuration"],
        "-derivedDataPath", str(checked(run.derived)), "-jobs", str(inputs["jobs"]),
        "-showBuildTimingSummary", "build", *inputs["xcodebuildArgs"],
        # Xcode constructs a separate environment for shell phases from build settings.
        *(f"{name}={env[name]}" for name in PHASE_SETTINGS), "MACPOLY_VEYRA_HELPER=",
    ]
    load_before = os.getloadavg()[0]
    t0 = time.perf_counter()
    proc = subprocess.run(cmd, cwd=run.repo, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    elapsed = time.perf_counter() - t0
    load_after = os.getloadavg()[0]
    new_file(log_path, proc.stdout)
    result = {
        "round": index, "position": position, "wallSeconds": elapsed, "logPath": str(log_path),
        "loadAvg1mBefore": load_before, "loadAvg1mAfter": load_after,
        "returnCode": proc.returncode, "markers": dict(run.markers),
    }
    try:
        if proc.returncode:
            raise RuntimeError(f"xcodebuild failed ({proc.returncode})")
        log = proc.stdout.decode("utf-8", errors="replace")
        summary = result["timingSummary"] = parse_timing_summary(log)
        events = result["targetLogEvents"] = target_events(log)
        work = {k for k, row in summary.items() if row["tasks"] > 0}
        swift = {"SwiftCompile", "CompileSwiftSources"}
        rebuild = swift | {"SwiftEmitModule", "CompileC", "Ld", "Libtool"}
        if scenario == "unchanged" and rebuild.intersection(work | events.keys()):
            raise ValueError("Unchanged sample triggered compilation or linking")
        if scenario in EDITS and not swift.intersection(work):
            raise ValueError("Missing Swift compilation evidence for edit")
        result["verification"] = run.verify()
    except (ValueError, RuntimeError, AssertionError, OSError, subprocess.SubprocessError) as error:
        result["error"] = str(error)
        raise RuntimeError(f"Rejected {scenario} sample ({log_path}): {error}") from error
    finally:
        write_json(log_path.with_suffix(".json"), result)
    return result


def binary_contains(path: Path, marker: bytes) -> bool:
    if not path.is_file():
        return False
    return marker in path.read_bytes()


def verify_products(repo: Path, derived_data: Path, config: str,
                    expected_app_marker: str | None, expected_core_marker: str | None,
                    *, env: dict[str, str]) -> dict:
    products = checked(derived_data / "Build/Products" / config, derived_data)
    identity_proc = subprocess.run(
        [sys.executable, str(regular(repo / "Scripts/build_identity.py")), str(products)],
        cwd=repo, env=env, capture_output=True, text=True, check=True,
    )
    identity = json.loads(identity_proc.stdout)

    app_dir = products / "MacPoly.app"
    app_exec = app_dir / "Contents/MacOS/MacPoly"
    debug_dylib = app_dir / "Contents/MacOS/MacPoly.debug.dylib"
    cli_exec = products / "macpoly"
    embedded_cli = app_dir / "Contents/Helpers/macpoly"

    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app_dir)],
                   env=env, check=True, capture_output=True)

    app_binaries = [p for p in (app_exec, debug_dylib) if p.is_file()]
    result = {
        "productVersion": identity["productVersion"],
        "executableDigestsSHA256": identity["executableDigestsSHA256"],
        "cliMatchesEmbedded": identity["executableDigestsSHA256"]["cli"] == identity["executableDigestsSHA256"]["helper"],
        "appSignatureValid": True,
        "hasDebugDylib": debug_dylib.is_file(),
    }

    if expected_app_marker:
        b = expected_app_marker.encode("utf-8")
        found = any(binary_contains(p, b) for p in app_binaries)
        result["appMarkerPresent"] = found
        if not found:
            raise AssertionError(f"App marker {expected_app_marker!r} missing from {[str(p) for p in app_binaries]}")

    if expected_core_marker:
        b = expected_core_marker.encode("utf-8")
        in_app = any(binary_contains(p, b) for p in app_binaries)
        in_cli = binary_contains(cli_exec, b)
        in_embedded = binary_contains(embedded_cli, b)
        result["coreMarkerInApp"] = in_app
        result["coreMarkerInCLI"] = in_cli
        result["coreMarkerInEmbeddedCLI"] = in_embedded
        if not (in_app and in_cli and in_embedded):
            raise AssertionError(
                f"Core marker {expected_core_marker!r} missing: app={in_app} cli={in_cli} embedded={in_embedded}"
            )
    return result


def summarize_runs(runs: list[dict]) -> dict:
    walls = [r["wallSeconds"] for r in runs]
    buckets = {}
    for key in sorted({k for r in runs for k in r["timingSummary"]}):
        present = [r["timingSummary"][key] for r in runs if key in r["timingSummary"]]
        buckets[key] = {
            "observations": len(present),
            "medianSeconds": statistics.median(row["seconds"] for row in present),
            "medianTasks": statistics.median(row["tasks"] for row in present),
        }
    return {
        "count": len(walls), "medianWallSeconds": statistics.median(walls),
        "minWallSeconds": min(walls), "maxWallSeconds": max(walls),
        "walls": walls, "buckets": buckets, "runs": runs,
    }


def paired_summary(baseline: list[float], candidate: list[float]) -> dict:
    if len(baseline) != len(candidate) or min(baseline) <= 0:
        raise ValueError("Invalid paired samples")
    deltas = [b - a for a, b in zip(baseline, candidate)]
    percentages = [100 * delta / a for delta, a in zip(deltas, baseline)]
    return {
        "deltasSeconds": deltas, "changesPercent": percentages,
        "medianDeltaSeconds": statistics.median(deltas),
        "medianChangePercent": statistics.median(percentages),
    }


def measure(args, runs: list[Run], session: str, output: Path) -> None:
    mode = "fresh" if args.name else "interleaved" if args.interleave else "reuse"
    for run in runs:
        run.start(session, mode == "fresh")
    report = {"mode": mode, "session": session, "repeats": args.repeats,
              "scheme": args.scheme, "configuration": args.configuration,
              "jobs": args.jobs, "xcodebuildArgs": args.xcodebuild_arg}
    if mode == "fresh":
        run = runs[0]
        if any(run.derived.iterdir()):
            raise ValueError("Cold build requires empty DerivedData")
        cold = run_xcodebuild(run, "cold", 1)
        print(f"Cold: {cold['wallSeconds']:.3f}s", flush=True)

    # Keep each pair at the same round index even when execution order rotates.
    for scenario in SCENARIOS:
        for index in range(1, args.repeats + 1):
            shift = (index - 1) % len(runs)
            for position, run in enumerate(runs[shift:] + runs[:shift], 1):
                if scenario in EDITS:
                    kind = "APP" if scenario == "appEdit" else "CORE"
                    marker = f"MACPOLY_BENCH_{kind}_{uuid.uuid4().hex}"
                    edit_source(run.repo, scenario, run.markers.get(scenario), marker)
                    run.markers[scenario] = marker
                sample = run_xcodebuild(run, scenario, index, position)
                run.samples[scenario].append(sample)
                print(f"{run.directory.name} {scenario} #{index}: {sample['wallSeconds']:.3f}s", flush=True)

    variants = {}
    for run in runs:
        run.check_snapshot()
        variants[run.directory.name] = {name: summarize_runs(run.samples[name]) for name in SCENARIOS}
    if mode == "interleaved":
        base, *others = variants
        report.update({
            "runDirs": list(variants), "variants": variants,
            "provenance": {r.directory.name: r.provenance for r in runs},
            "paired": {name: {sc: paired_summary(variants[base][sc]["walls"], variants[name][sc]["walls"])
                              for sc in SCENARIOS} for name in others},
        })
    else:
        run = runs[0]
        scenarios = variants[run.directory.name]
        if mode == "fresh":
            scenarios["cold"] = cold
        report.update({"name": run.provenance["slug"], "runDir": str(run.directory),
                       "patch": run.provenance["patch"], "provenance": run.provenance,
                       "scenarios": scenarios})
    checked(output.parent).mkdir(parents=True, exist_ok=True)
    write_json(output, report)
    for run in runs:
        write_json(run.directory / MARKER_NAME, run.state())
    print(f"Report: {output}", flush=True)


def main(argv=None) -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--name", help="Slug for a fresh, unique run under .build/build-times/")
    mode.add_argument("--reuse-dir", help="Completed run directory for incremental scenarios only")
    mode.add_argument("--interleave", nargs="+", metavar="RUN_DIR", help="Compare two or more completed runs")
    mode.add_argument("--self-test", action="store_true", help="Run disposable fixtures without Xcode")
    parser.add_argument("--scheme", default="MacPoly")
    parser.add_argument("--configuration", default="Debug")
    parser.add_argument("--jobs", type=int, default=6)
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--patch", type=Path, help="Apply a local unified diff inside the fresh copy")
    parser.add_argument("--regen-xcodegen", action="store_true", help="Regenerate the fresh copy's project")
    parser.add_argument("--xcodebuild-arg", action="append", default=[],
                        help="Boolean build setting, e.g. SWIFT_ENABLE_EXPLICIT_MODULES=NO (repeatable)")
    parser.add_argument("--skip-cold", action="store_true", help="Accepted for compatibility with --reuse-dir")
    parser.add_argument("--out", type=Path, help="New JSON report path below .build/")
    args = parser.parse_args(argv)
    if args.self_test:
        subprocess.run([sys.executable, "-B", str(Path(__file__).with_name("test_build_times.py"))],
                       cwd=ROOT, check=True)
        return
    if args.jobs < 1 or args.repeats < 1:
        parser.error("jobs and repeats must be positive")
    if args.skip_cold and not args.reuse_dir:
        parser.error("--skip-cold requires --reuse-dir")
    if args.name is None and (args.patch or args.regen_xcodegen):
        parser.error("Patching and regeneration require a fresh --name")
    if args.interleave and len(args.interleave) < 2:
        parser.error("--interleave requires at least two runs")
    if any(not re.fullmatch(r"[A-Z][A-Z0-9_]*=(YES|NO)", arg) for arg in args.xcodebuild_arg):
        parser.error("Extra arguments must be boolean settings. Use a patch for other experiments.")
    reserved = {*EXTERNAL_OVERRIDES, *PHASE_SETTINGS, "TMPDIR"}
    if any(arg.partition("=")[0] in reserved for arg in args.xcodebuild_arg):
        parser.error("The benchmark owns its build environment and helper paths")
    if args.name is not None:
        validate_slug(args.name)
    validate_slug(args.configuration)
    validate_slug(args.scheme)
    session = time.strftime("%Y%m%d-%H%M%S-", time.gmtime()) + uuid.uuid4().hex
    output = validate_output_path(args.out) if args.out else None
    inputs = build_inputs(args)
    if args.name:
        runs = [fresh_run(args, inputs)]
    else:
        runs = [warmed_run(raw, inputs) for raw in (args.interleave or [args.reuse_dir])]
        if len({run.directory for run in runs}) != len(runs):
            parser.error("Duplicate run directory")
    if output is None:
        output = (BENCH_ROOT / f"interleaved-{session}.json" if args.interleave
                  else runs[0].directory / f"report-{session}.json")
    measure(args, runs, session, output)


if __name__ == "__main__":
    main()
