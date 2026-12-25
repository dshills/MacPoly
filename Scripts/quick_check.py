#!/usr/bin/env python3
"""quick_check.py [folder] [--only Target ...] [--jobs 3]

Checks all Swift code of MacPoly, tests included, without a full build. It runs the type check and the compiler stage
after it, which finds errors such as overlapping access. It does not generate machine code, link or run tests, and it
does not look at C++ or Metal code, except that the app's copies of the shaders have to match the .metal files.

folder is a copy of the project, by default the one with this script. Targets, files and dependencies come from
project.yml, through xcodegen. Every module is made fresh in .build/quick-check, so nothing comes from an older build.
--only checks the named targets and the modules they need. The exit code is 0 only if every target is fine.
"""
import argparse, concurrent.futures as futures, fnmatch, json, os, re, shutil, subprocess, sys, time
from pathlib import Path


def swift_files(root, target):
    files = set()
    for source in target["sources"]:
        source = {"path": source} if isinstance(source, str) else source
        if source.get("buildPhase"): continue  # resources and headers
        path = root / source["path"]
        if not path.exists(): sys.exit(f"project.yml names {source['path']}, and it is not there.")
        for file in [path] if path.is_file() else path.rglob("*.swift"):
            inside = str(file.relative_to(path))
            if file.suffix != ".swift" or any(fnmatch.fnmatch(inside, p) for p in source.get("excludes") or []): continue
            if source.get("includes") and not any(fnmatch.fnmatch(inside, p) for p in source["includes"]): continue
            files.add(str(file.relative_to(root)))
    return sorted(files)


def shader_copies(root):
    """What is wrong with the shader texts inside Swift files. The app draws with those, and people edit the .metal files."""
    errors, folder = [], root / "Sources/PolyMetal"
    for metal, swift, exact in [("MacPolyShaders", "ShaderSources", False), ("MacPolyPathTracer", "PathTracerShaderSources", True)]:
        source = (folder / f"Shaders/{metal}.metal").read_text()
        copies = re.findall(r'= #"""\n(.*?)\n"""#', (folder / f"{swift}.swift").read_text(), re.S)
        if any(c == source or not exact and c.strip() == source.strip() for c in copies): continue
        copy = max(copies, key=len, default="")
        lines = [n for n, (a, b) in enumerate(zip(source.split("\n"), copy.split("\n")), 1) if a != b]
        where = f"from line {lines[0]}" if lines else f"only at the end, {len(source)} and {len(copy)} characters"
        errors.append(f"{swift}.swift differs from Shaders/{metal}.metal, {where}")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", nargs="?", default=Path(__file__).resolve().parent.parent, type=Path)
    parser.add_argument("--only", nargs="+", metavar="Target", default=[])
    parser.add_argument("--jobs", type=int, default=3, help="how many targets to check at the same time")
    options = parser.parse_args()
    root = options.folder.resolve()
    if not (root / "project.yml").is_file(): sys.exit(f"{root} has no project.yml.")
    project = json.loads(subprocess.run(["xcodegen", "dump", "--type", "json", "--spec", "project.yml"], cwd=root, check=True, capture_output=True, text=True).stdout)
    targets = {name: t for name, t in project["targets"].items() if swift_files(root, t)}
    needs = {name: [d["target"] for d in t.get("dependencies", []) if d.get("target") in targets] for name, t in targets.items()}
    if unknown := set(options.only) - set(targets): sys.exit(f"No Swift target is called {', '.join(sorted(unknown))}. There are {', '.join(sorted(targets))}.")
    wanted, queue = set(), list(options.only or targets)
    while queue:
        if (name := queue.pop()) not in wanted: wanted.add(name); queue += needs[name]

    out = root / ".build/quick-check"
    shutil.rmtree(out, ignore_errors=True); out.mkdir(parents=True)
    sdk = subprocess.run(["xcrun", "--sdk", "macosx", "--show-sdk-platform-path"], check=True, capture_output=True, text=True).stdout.strip() + "/Developer"
    system = project["options"]["deploymentTarget"]["macOS"]

    def check(name):
        """The errors of one target, or an empty list."""
        files, tests = swift_files(root, targets[name]), "bundle" in targets[name]["type"]
        command = ["nice", "-n", "10", "xcrun", "swiftc", "-swift-version", "6", "-D", "DEBUG", "-enable-testing", "-Onone", "-wmo", "-target", f"arm64-apple-macos{system}",
                   "-module-name", name, "-I", str(out), "-I", "Sources/PolyGeometry/include", "-emit-sil", "-o", "/dev/null"]
        if not any(os.path.basename(f) == "main.swift" for f in files): command.append("-parse-as-library")
        if tests: command += ["-F", sdk + "/Library/Frameworks", "-I", sdk + "/usr/lib"]
        elif any(name in needs[other] for other in wanted): command += ["-emit-module", "-emit-module-path", str(out / f"{name}.swiftmodule")]
        done = subprocess.run(command + files, cwd=root, capture_output=True, text=True)
        (out / f"{name}.log").write_text(done.stderr)
        if done.returncode == 0: return []
        return sorted(set(re.findall(r"^\S.*?\berror: .*$", done.stderr, re.M))) or [f"The compiler stopped with code {done.returncode}. See .build/quick-check/{name}.log"]

    drift = shader_copies(root)
    print("The app's copies of the shaders match." if not drift else "\n".join(drift), flush=True)
    begun, waiting, running, fine, bad = time.time(), set(wanted), {}, set(), set()
    with futures.ThreadPoolExecutor(options.jobs) as pool:
        while waiting or running:
            for name in sorted(waiting):
                if bad & set(needs[name]): print(f"{name}: not checked, because a module it needs has errors", flush=True); bad.add(name); waiting.discard(name)
                elif fine >= set(needs[name]): running[pool.submit(check, name)] = name; waiting.discard(name)
            if not running: continue
            for job in futures.wait(running, return_when=futures.FIRST_COMPLETED).done:
                name, errors = running.pop(job), job.result()
                (bad if errors else fine).add(name)
                print(f"{name}: {'%d errors' % len(errors) if errors else 'fine'} ({time.time() - begun:.0f} s)", *errors[:12], sep="\n  ", flush=True)
    print(f"{len(fine)} of {len(wanted)} targets are fine, {time.time() - begun:.0f} seconds.")
    sys.exit(1 if bad or drift else 0)


main()
