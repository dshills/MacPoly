"""Stage the raster library before signing. The embedded Swift source remains the fallback."""
import argparse
import mmap
import os
import shutil
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Sources/PolyMetal/Shaders/MacPolyShaders.metal"


def toolchain():
    # Some Xcode installations resolve only one tool by name. Use a matching
    # pair from one directory and exclude compiler shims without safe math.
    if not shutil.which("xcrun"):
        return None
    for tool in ("metallib", "metal"):
        result = subprocess.run(["xcrun", "--sdk", "macosx", "-f", tool],
                                capture_output=True, text=True)
        if result.returncode or not result.stdout.strip():
            continue
        directory = Path(result.stdout.strip()).parent
        compiler, linker = directory / "metal", directory / "metallib"
        if not all(p.is_file() and os.access(p, os.X_OK) for p in (compiler, linker)):
            continue
        probe = subprocess.run([compiler, "--help"], capture_output=True)
        if not probe.returncode and b"-fmetal-math-mode" in probe.stdout:
            return compiler, linker
    return None


def compile_surfaces(library, archive):
    """Build against this exact library. Exit 77 means archiving is unavailable."""
    helper = library.parent / "compile-pipelines"
    subprocess.run(["xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library",
                    "-swift-version", "6", "-target", "arm64-apple-macos15.0",
                    ROOT / "Sources/PolyMetal/SurfacePipeline.swift",
                    ROOT / "Scripts/compile_pipelines.swift", "-o", helper], check=True)
    result = subprocess.run([helper, library, archive], check=False)
    if result.returncode == 77:
        print("Metal pipeline archiving unavailable. Keeping the compiled shader library.")
        return False
    result.check_returncode()
    if archive.is_symlink() or not archive.is_file() or not archive.stat().st_size:
        raise ValueError("Missing or empty Metal surface archive")
    return True


def stage(resources, executables):
    output = resources / "MacPolyShaders.metallib"
    surfaces = resources / "MacPolySurfaces.metallib"
    for path in (output, surfaces, resources / "default.metallib"):
        if path.exists() or path.is_symlink():
            raise ValueError(f"Unexpected existing shader library at {path}")
    tools = toolchain()
    if tools is None:
        print("Metal tools unavailable. Keeping runtime shader compilation.")
        return
    # --skip-build can reuse an older binary. Never pair that with newer shader bindings.
    source = (resources / "Shaders" / SOURCE.name).read_bytes()
    if not source or source != SOURCE.read_bytes():
        raise ValueError("Bundled shader is stale. Rebuild before packaging.")
    # The volume variant also contains this text, surrounded by other kernels.
    literal = b"\0" + source + b"\0"
    for executable in executables:
        with executable.open("rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as binary:
            if binary.find(literal) < 0:
                raise ValueError(f"Raster shader does not match {executable}. Rebuild before packaging.")
    compiler, linker = tools
    with tempfile.TemporaryDirectory(dir=resources) as work:
        # Compile exactly the bytes checked above, even if a source edit races packaging.
        snapshot = Path(work) / SOURCE.name
        snapshot.write_bytes(source)
        air = snapshot.with_suffix(".air")
        library = Path(work) / output.name
        subprocess.run([compiler, "-std=macos-metal2.4", "-fmetal-math-mode=safe",
                        "-mmacosx-version-min=15.0", "-c", snapshot, "-o", air], check=True)
        subprocess.run([linker, air, "-o", library], check=True)
        if library.stat().st_size == 0:
            raise ValueError("Empty Metal library")
        archive = Path(work) / surfaces.name
        archived = compile_surfaces(library, archive)
        library.rename(output)
        if archived:
            try:
                archive.rename(surfaces)
            except OSError:
                output.unlink()
                raise
    print(f"Staged {output.name} ({output.stat().st_size} bytes)")
    if archived:
        print(f"Staged {surfaces.name} ({surfaces.stat().st_size} bytes)")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("resources", type=Path)
    parser.add_argument("executables", type=Path, nargs="+")
    args = parser.parse_args()
    stage(args.resources, args.executables)
