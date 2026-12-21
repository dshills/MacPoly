"""Verify a local MacPoly Developer ID package and exercise a detached app copy."""
import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import struct
import subprocess
import tempfile

BINARIES = {
    "appExecutableSHA256": "MacPoly.app/Contents/MacOS/MacPoly",
    "cliExecutableSHA256": "MacPoly.app/Contents/Helpers/macpoly",
    "extensionWorkerSHA256": "MacPoly.app/Contents/Helpers/macpoly-extension-worker",
}
DEVELOPER_ID = ("anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
                "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists")
HDIUTIL = "/usr/bin/hdiutil"
CODESIGN = "/usr/bin/codesign"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1048576), b""):
            sha.update(block)
    return sha.hexdigest()


def read_manifest(directory, commit):
    report = json.loads((directory / "package-manifest.json").read_bytes())
    require(report["schemaVersion"] == "1.0" and report["architecture"] == "arm64"
            and report["minimumOS"] == "15.0", "Unexpected package schema or target")
    require(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", report["version"])
            and re.fullmatch(r"[0-9]+", report["build"]), "Invalid release version")
    require(re.fullmatch("[0-9a-f]{40}", commit) and report["gitCommit"] == commit, "Wrong package revision")
    require(report["signatureType"] == "developer_id" and report["hardenedRuntime"] is True,
            "Expected a hardened Developer ID package")
    require(type(report["notarized"]) is bool and type(report["gatekeeperVerified"]) is bool,
            "Invalid package verification flags")
    artifacts = report["artifacts"]
    image = artifacts["dmg"]
    require(set(artifacts) == set(BINARIES) | {"dmg"} and set(image) == {"filename", "bytes", "sha256"}
            and type(image["bytes"]) is int, "Unexpected artifact fields")
    name = f'MacPoly-{report["version"]}-arm64.dmg'
    require(image["filename"] == name, "Unexpected image filename")
    dmg = directory / name
    require(not dmg.is_symlink() and dmg.is_file() and dmg.stat().st_size == image["bytes"] > 0,
            "Missing image or mismatched size")
    hashes = {name: image["sha256"], **{path: artifacts[key] for key, path in BINARIES.items()}}
    require(all(re.fullmatch("[0-9a-f]{64}", value) for value in hashes.values()), "Malformed SHA-256")
    expected = [f"{value}  {path}" for path, value in hashes.items()]
    require((directory / (name + ".sha256")).read_text().splitlines() == expected[:1]
            and (directory / "checksums.sha256").read_text().splitlines() == expected,
            "Checksum sidecars disagree with the manifest")
    require(digest(dmg) == image["sha256"], "Image digest mismatch")
    return report


def run(*args, cwd=None, env=None, data=None, diagnostic=False):
    # Never include raw certificate descriptions, paths, or process environments in reports.
    result = subprocess.run(args, input=data, cwd=cwd, env=env, capture_output=True, timeout=180)
    require(result.returncode == 0, f"{Path(args[0]).name} failed with exit code {result.returncode}")
    return result.stderr if diagnostic else result.stdout


@contextmanager
def mounted(image, mount):
    mount.mkdir()
    attached = False
    try:
        reply = run(HDIUTIL, "attach", "-readonly", "-nobrowse", "-noautoopen",
                    "-mountpoint", mount, "-plist", image)
        attached = True
        locations = [Path(item["mount-point"]) for item in plistlib.loads(reply)["system-entities"]
                     if "mount-point" in item]
        require(locations == [mount] and mount.is_mount() and os.statvfs(mount).f_flag & os.ST_RDONLY,
                "Expected one read-only private mount")
        yield mount
    finally:
        if attached or mount.is_mount():
            try:
                run(HDIUTIL, "detach", mount)
            except (ValueError, subprocess.TimeoutExpired):
                if mount.is_mount():
                    run(HDIUTIL, "detach", "-force", mount)
            require(not mount.is_mount(), "Disk image did not detach")


def verify_bundle(root, report, image=None):
    app = root / "MacPoly.app"
    contents = app / "Contents"
    require(not app.is_symlink() and app.is_dir(), "Missing or linked application")
    run(CODESIGN, "--verify", "--deep", "--strict", "-R", "=" + DEVELOPER_ID, app)
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == "com.macpoly.MacPoly"
            and info["CFBundleShortVersionString"] == report["version"]
            and info["CFBundleVersion"] == report["build"]
            and info["LSMinimumSystemVersion"] == report["minimumOS"], "Bundle metadata mismatch")
    detail = run(CODESIGN, "-dvv", app, diagnostic=True).decode()
    team = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", detail, re.M)
    require(team, "Missing Developer ID team")
    requirement = f'={DEVELOPER_ID} and certificate leaf[subject.OU] = "{team[1]}"'
    if image is not None:
        run(CODESIGN, "--verify", "--strict", "-R", requirement, image)
    for key, member in BINARIES.items():
        path = root / member
        require(path.resolve() == path and path.is_file() and digest(path) == report["artifacts"][key],
                "Binary is missing, linked or mismatched: " + key)
        require(b"arm64" in run("/usr/bin/lipo", "-archs", path).split(), "Missing arm64 slice")
        target = app if key == "appExecutableSHA256" else path
        run(CODESIGN, "--verify", "--strict", "-R", requirement, target)
        flags = run(CODESIGN, "-dvv", target, diagnostic=True).decode()
        require(re.search(r"flags=0x[0-9a-f]+\([^)]*\bruntime\b", flags), "Hardened runtime missing")
        xml = run(CODESIGN, "--display", "--entitlements", "-", "--xml", target)
        entitlements = plistlib.loads(xml) if xml else {}
        if key == "extensionWorkerSHA256":
            require("Identifier=com.macpoly.ExtensionWorker" in flags.splitlines()
                    and set(entitlements) == {"com.apple.security.app-sandbox"}
                    and entitlements["com.apple.security.app-sandbox"] is True,
                    "Unexpected worker identifier or sandbox entitlements")
        else:
            require(entitlements == {}, "Unexpected app or CLI entitlements")


def smoke(root, version):
    cli = root / BINARIES["cliExecutableSHA256"]
    examples = root / "MacPoly.app/Contents/Resources/Examples"
    home = root / "home"
    home.mkdir()
    env = dict(HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(home), PATH="/usr/bin:/bin")

    def invoke(*args, data=None):
        return run("/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)",
                   cli, *args, cwd=home, env=env, data=data)

    def checked(command, *args):
        reply = json.loads(invoke(command, *args, "--json"))
        require(reply["status"] == "ok" and reply["exitCode"] == 0 and not reply["errors"],
                "Failed CLI command: " + command)
        return reply

    def validate(package):
        reply = checked("validate", package)
        require(all(reply["result"][k] is True for k in ("valid", "evaluationPassed", "resourceHealthy")),
                "Invalid example or copy")
        require(re.fullmatch("[0-9a-f]{64}", reply["documentHash"]), "Malformed document hash")
        return reply["documentHash"]

    require(invoke("--version").decode().strip() == "macpoly " + version, "CLI version mismatch")
    source = examples / "Windmill.macpoly"
    originals = {path.name: validate(path) for path in (source, examples / "ArticulatedRobot.macpoly")}
    saved = home / "Copy.macpoly"
    requests = [
        ("initialize", dict(protocolVersion="2025-03-26", capabilities={}, clientInfo=dict(name="smoke", version="1"))),
        ("tools/call", dict(name="scene_save", arguments=dict(path=str(saved), saveCopy=True))),
    ]
    data = "".join(json.dumps(dict(jsonrpc="2.0", method=op, id=i, params=params)) + "\n"
                   for i, (op, params) in enumerate(requests, 1))
    lines = invoke("mcp", "--file", source, data=data.encode()).splitlines()
    replies = {r["id"]: r["result"] for r in map(json.loads, lines)}
    require(replies[1]["serverInfo"]["version"] == version and replies[2]["isError"] is False
            and json.loads((saved / "manifest.json").read_bytes())["appVersion"] == version, "Save copy failed")
    saved_hash = validate(saved)
    require(saved_hash == originals[source.name], "Save copy changed the document")
    glb, png = home / "Copy.glb", home / "Copy.png"
    export = checked("export", saved, "--format", "glb", "--allow-loss", "lighting", "--output", glb)
    require(export["documentHash"] == saved_hash and export["result"]["exportedClips"] == 1
            and export["outputs"][0]["sha256"] == digest(glb)
            and struct.unpack_from("<4sII", glb.read_bytes()) == (b"glTF", 2, glb.stat().st_size),
            "GLB validation failed")
    render = checked("render-tiles", saved, "--engine", "cpu", "--width", "32", "--height", "32",
                     "--spp", "1", "--bounces", "2", "--no-denoise", "--output", png)
    require(render["documentHash"] == saved_hash and render["result"]["engine"] == "cpu"
            and render["outputs"][0]["bytes"] == png.stat().st_size
            and png.read_bytes()[:24] == b"\x89PNG\r\n\x1a\n" + struct.pack(">I4sII", 13, b"IHDR", 32, 32),
            "CPU render validation failed")
    return dict(examples=originals, savedDocument=saved_hash, glbSHA256=digest(glb), cpu32PNG=digest(png))


def verify(directory, commit):
    manifest = directory / "package-manifest.json"
    receipt_hash = digest(manifest)
    report = read_manifest(directory, commit)
    image = report["artifacts"]["dmg"]
    with tempfile.TemporaryDirectory(prefix="macpoly-verify-") as tmp:
        root = Path(tmp).resolve()
        # Attach a private copy, never reuse or detach someone else's active mount.
        dmg = root / image["filename"]
        shutil.copyfile(directory / dmg.name, dmg)
        require(digest(dmg) == image["sha256"], "Image changed during staging")
        run(HDIUTIL, "verify", dmg)
        run(CODESIGN, "--verify", "--strict", "-R", "=" + DEVELOPER_ID, dmg)
        with mounted(dmg, root / "mount") as volume:
            verify_bundle(volume, report, dmg)
            run("/usr/bin/ditto", volume / "MacPoly.app", root / "MacPoly.app")
        verify_bundle(root, report)
        result = smoke(root, report["version"])
        run(CODESIGN, "--verify", "--deep", "--strict", root / "MacPoly.app")
    require(digest(manifest) == receipt_hash, "Manifest changed during verification")
    return dict(status="pass", manifestSHA256=receipt_hash, scope="Local Developer ID install and offline CLI only",
                gitCommit=commit, version=report["version"], build=report["build"], artifacts=report["artifacts"],
                developerID=True, workerSandbox=True, readOnlyMountDetached=True, smoke=result,
                notarization="unverified", gatekeeper="unverified")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="Output directory from Scripts/package.sh")
    parser.add_argument("--commit", required=True, help="Expected full source commit")
    parser.add_argument("--output", required=True, type=Path, help="New JSON evidence file")
    args = parser.parse_args()
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    try:
        require(not args.output.exists(), "Choose a new verification report")
        verification = verify(args.directory.resolve(), args.commit)
        with args.output.open("x") as out:
            json.dump(verification, out, sort_keys=True, indent=2)
            out.write("\n")
        print("Local Developer ID verification and offline smoke passed.")
    except (OSError, subprocess.TimeoutExpired, KeyError, TypeError, IndexError, struct.error,
            plistlib.InvalidFileException) as error:
        parser.error("Invalid package or failed local verification (" + type(error).__name__ + ")")
    except ValueError as error:
        parser.error(str(error))
