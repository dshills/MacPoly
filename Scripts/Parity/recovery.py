#!/usr/bin/env python3
"""Q34 local compatibility and recovery probe. Never pass a corpus original to a reader."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve()
ROOT = HERE.parents[2]
sys.path.insert(0, str(ROOT / "Scripts"))
import build_identity

# SHA-256 over the stripped, otherwise verbatim upstream notices.
LICENSES = {
    "meshoptimizer": "7fd9ee4808b44ab0ae0dec13765ede6e66ceb97f1a9ac20907ecffa2386a3435",
    "zstd": "2caa041c7859b01cfe525cdbf729bdc440b2e07e1a5273b2d01d4ef13c62ac69",
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def version(value):
    require(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", value), f"Invalid version {value}")
    return tuple(map(int, value.split(".")))


def digest(path):
    return build_identity.digest(path)


def tree(path):
    """Include file names, types and bytes, without following symbolic links."""
    require(path.is_dir() and not path.is_symlink(), f"Expected package directory {path}")
    records = []
    for member in sorted(path.rglob("*")):
        name = member.relative_to(path).as_posix()
        require(not member.is_symlink(), f"Refusing symlink in corpus {name}")
        if member.is_file():
            records.append([name, digest(member)])
        else:
            require(member.is_dir(), f"Unexpected file type {name}")
            records.append([name, "directory"])
    return hashlib.sha256(json.dumps(records).encode()).hexdigest()


def run(*command):
    return subprocess.run(command, text=True, capture_output=True, timeout=300)


def probe(runner, *args):
    p = run(runner, *args)
    require(p.returncode == 0, f"Recovery helper exit {p.returncode}: {p.stderr[-600:]}")
    return json.loads(p.stdout)


def validate(cli, package):
    p = run(cli, "validate", package, "--json")
    require(p.returncode in (0, 3, 4), f"Unexpected CLI exit {p.returncode}: {p.stderr[-400:]}")
    answer = json.loads(p.stdout)
    require(answer.get("command") == "validate" and answer["exitCode"] == p.returncode,
            "CLI status disagrees with structured response")
    result = answer.get("result") or {}
    if not p.returncode:
        require(answer["status"] == "ok" and not answer["errors"] and result["valid"]
                and result["evaluationPassed"] and result["resourceHealthy"]
                and re.fullmatch(r"[0-9a-f]{64}", answer["documentHash"]), "Incomplete validation")
    return dict(exit=p.returncode, errors=dict(Counter(e["code"] for e in answer["errors"])),
                warnings=dict(Counter(e["code"] for e in answer["warnings"])),
                hash=answer["documentHash"], message=(answer["errors"] or [{}])[0].get("message"))


def check_notices(notices, binaries):
    text = notices.read_text()
    blocks = {hashlib.sha256(block.strip().encode()).hexdigest(): block.strip().encode()
              for block in re.findall(r"```text\n(.*?)```", text, flags=re.S)}
    for codec, pin in LICENSES.items():
        require(pin in blocks, f"Missing or modified {codec} notice")
        for binary in binaries:
            require(blocks[pin] in binary.read_bytes(), f"Missing {codec} attribution in {binary.name}")
    return dict(sha256=digest(notices), verified=sorted(LICENSES))


def build_probe(products, repo, temp):
    binary = temp / "probe"
    cmd = ["xcrun", "swiftc", "-j", "1", "-parse-as-library", "-target", "arm64-apple-macos15.0",
           "-swift-version", "6", "-module-cache-path", temp / "Modules", "-I", products,
           "-I", repo / "Sources/PolyGeometry/include", "-L", products, "-lPolyStorage",
           "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz", HERE.with_suffix(".swift"), "-o", binary]
    p = run(*cmd)
    require(p.returncode == 0, p.stderr[-900:])
    return binary


def read(path):
    return json.loads(path.read_bytes())


def write(path, value):
    path.write_text(json.dumps(value, separators=(",", ":"), sort_keys=True))


def provisional(base, destination):
    shutil.copytree(base, destination)
    manifest = destination / "manifest.json"
    meta = read(manifest)
    meta.update(major=0, minor=9)
    scene = destination / "scene.json"
    data = read(scene)
    data["units"] = data.pop("displayUnit")
    data["activeCamera"] = data.pop("activeCameraID")
    write(scene, data)
    for item in meta["inventory"]:
        if item["path"] == "scene.json":
            item.update(bytes=scene.stat().st_size, sha256=digest(scene))
    write(manifest, meta)


def refusal_matrix(cli, library, linked, readers, candidate_floor, runner, temp):
    cases = {
        "futureReader": (4, "doc.unsupported_minimum_reader"),
        "futureSchema": (4, "doc.unsupported_major_version"),
        "unknownFeature": (4, "doc.unsupported_required_features"),
        "hiddenFeature": (3, "doc.schema_validation_failed"),
        "sameSizeDamage": (3, "doc.inventory_mismatch"),
        "truncation": (3, "doc.inventory_mismatch"),
        "symlink": (3, "doc.symlink_rejected"),
    }
    results = {}
    for mode, (code, expected) in cases.items():
        package = temp / (mode + ".macpoly")
        # Corrupt a 1.0 fixture so older readers must reach the damaged member.
        # Only the declaration-stripping control needs a genuine newer feature.
        shutil.copytree(linked if mode == "hiddenFeature" else library, package)
        manifest = package / "manifest.json"
        scene = package / "scene.json"
        meta = read(manifest)
        if mode == "futureReader":
            meta["minimumReaderVersion"] = "999.0.0"
        elif mode == "futureSchema":
            meta["major"] = 999
        elif mode == "unknownFeature":
            meta["requiredFeatures"] = ["future.v99"]
        elif mode == "hiddenFeature":
            meta.update(minimumReaderVersion="1.0.0", requiredFeatures=[])
        elif mode == "sameSizeDamage":
            scene.write_bytes(b" " + scene.read_bytes()[1:])
        elif mode == "truncation":
            scene.write_bytes(scene.read_bytes()[:-1])
        elif mode == "symlink":
            external = temp / "outside.json"
            scene.rename(external)
            before = digest(external)
            scene.symlink_to("../outside.json")
        write(manifest, meta)
        before_tree = tree(package) if mode != "symlink" else None
        result = validate(cli, package)
        refusal = probe(runner, "reject", package, temp / (mode + "-copy"))
        require(refusal["blocked"], "Migration published damaged package")
        require(result["exit"] == code and expected in result["errors"], f"Incorrect {mode} result {result}")
        if mode == "futureReader":
            require(f"(current version is {candidate_floor})" in result["message"], "Candidate reader mismatch")
        outcomes = {}
        for floor, binary in readers.items():
            refusal = validate(binary, package)
            if mode == "hiddenFeature" and version(floor) < version("1.11.0") and not refusal["exit"]:
                # Old schemas cannot recognize this undeclared future field.
                outcomes[floor] = "accepted stripped declaration"
                continue
            require(refusal["exit"] == code and expected in refusal["errors"],
                    f"Unexpected {mode} handling by reader {floor}")
            if mode == "futureReader":
                require(f"(current version is {floor})" in refusal["message"], f"Reader mismatch {floor}")
            outcomes[floor] = expected
        if mode == "symlink":
            require(scene.is_symlink() and digest(external) == before, "Changed symlink target")
        if before_tree:
            require(tree(package) == before_tree, "Rejection changed damaged input")
        results[mode] = dict(candidate=expected, readers=outcomes)
    return results


def check_matrix(destination, readers, minimum):
    rows = {}
    for floor, binary in readers.items():
        result = validate(binary, destination)
        if version(floor) < version(minimum):
            require(result["exit"] == 4 and "doc.unsupported_minimum_reader" in result["errors"],
                    f"{floor} did not refuse a {minimum} package")
            result["outcome"] = "refused newer reader floor"
        else:
            result["outcome"] = "validated" if result["exit"] == 0 else "historical failure"
        result.pop("message")
        rows[floor] = result
    return rows


def exercise(cli, readers, runner, source, item, scratch, restore):
    baseline = tree(source)
    destination = scratch / "Input.macpoly"
    shutil.copytree(source, destination)
    require(tree(destination) == baseline, "Inconsistent package copy")
    manifest = read(destination / "manifest.json")
    minimum = manifest["minimumReaderVersion"]
    item.update(originalSHA256=baseline, minimumReader=minimum, features=manifest["requiredFeatures"])
    record = validate(cli, destination)
    item["candidate"] = record
    require(not record["exit"], f"Validation failed: {record['errors']}")
    item["readers"] = check_matrix(destination, readers, minimum)
    if restore:
        target = scratch / "restore"
        latest = probe(runner, "prepare", destination, target)
        require(latest["sourceHash"] == record["hash"] and latest["latestRevision"] == 3,
                "Missing latest draft before interruption")
        result = probe(runner, "resume", destination, target)
        item["recovery"] = result
        require(result["sourceHash"] == record["hash"] and result["fallback"]
                and result["recoveredRevision"] == 2, "Checkpoint content differs from CLI")
        if manifest["major"] == 0:
            require(result["migration"] == "0.9", "Missing 0.9 migration")
        for name, field in [("Migrated", "sourceHash"), ("Recovered", "recoveredHash")]:
            path = target / (name + ".macpoly")
            header = read(path / "manifest.json")
            require(header["minimumReaderVersion"] == minimum and header["requiredFeatures"] == manifest["requiredFeatures"]
                    and header["documentUUID"] != manifest["documentUUID"], "Lost features or reused identity")
            reopened = validate(cli, path)
            require(not reopened["exit"] and reopened["hash"] == result[field], f"{name} CLI reopen mismatch")
            item[name.lower() + "Hash"] = reopened["hash"]
        item["afterCopy"] = check_matrix(target / "Migrated.macpoly", readers, minimum)
        for floor, before in item["readers"].items():
            after = item["afterCopy"][floor]
            if before["exit"] == 0:
                require(after["exit"] == 0 and before["hash"] == after["hash"],
                        f"Reader {floor} saw different content after migration")
        require(validate(cli, destination) == record, "Original no longer validates after recovery")
    require(tree(destination) == baseline and tree(source) == baseline, "Source package changed")
    item["preserved"] = True


def campaign(args, report, temp):
    repo = args.corpus.resolve()
    products = args.products.resolve()
    cli = args.cli.resolve() if args.cli else products / "macpoly"
    runner = args.probe.resolve() if args.probe else build_probe(products, repo, temp)
    readers = {}
    for entry in args.reader:
        floor, path = entry.split("=", 1)
        version(floor)
        require(floor not in readers, "Duplicate reader")
        readers[floor] = Path(path).resolve()
    report["readers"] = {floor: digest(path) for floor, path in readers.items()}
    report["scriptSHA256"] = digest(HERE)
    report["swiftSHA256"] = digest(HERE.with_suffix(".swift"))
    binaries = [cli]
    notices = ROOT / "docs/NOTICES.md"
    config = build_identity.configured_version()
    if args.cli:
        build_identity.check_cli(cli, config["productVersion"])
        report["identity"] = dict(config, standaloneCLI=digest(cli), bundledApp="not tested")
    else:
        report["identity"] = build_identity.product_identity(products)
        app = products / "MacPoly.app/Contents"
        require(digest(app / "Resources/Docs/NOTICES.md") == digest(notices), "Stale bundled notices")
        binaries.append(app / "MacOS/MacPoly")
    report["notices"] = check_notices(notices, binaries)
    report["probeSHA256"] = digest(runner)
    fixture = temp / "seed"
    seed = probe(runner, "fixture", fixture)
    config_text = (ROOT / "Config/Version.xcconfig").read_text()
    schema = [int(re.search(rf"^MACPOLY_SCHEMA_{key} *=[ ]*(\d+) *$", config_text, re.M)[1])
              for key in ("MAJOR", "MINOR")]
    require(seed["version"] == config["productVersion"] and seed["build"] == config["productBuild"]
            and seed["schema"] == schema, "Recovery helper does not match product settings")
    report["candidateReader"] = seed["reader"]
    report["schema"] = schema
    require(seed["links"] == 1 and all(version(v) < version(seed["reader"]) for v in readers), "Reader order")
    library = fixture / "Library.macpoly"
    linked = fixture / "Linked.macpoly"
    manifest = read(linked / "manifest.json")
    require(manifest["minimumReaderVersion"] == "1.11.0" and manifest["requiredFeatures"] == ["asset-libraries.v1"]
            and manifest["appVersion"] == seed["version"]
            and [manifest["major"], manifest["minor"]] == schema, "Unexpected fixture manifest")
    report["rejections"] = refusal_matrix(cli, library, linked, readers, seed["reader"], runner, temp)
    legacy = temp / "Legacy.macpoly"
    provisional(library, legacy)
    examples = sorted((repo / "Examples").rglob("*.macpoly"))
    milestones = sorted((repo / "docs/milestones").rglob("*.macpoly"))
    require(examples and milestones, "Expected examples and milestones")
    report["corpus"] = dict(examples=len(examples), milestones=len(milestones))
    for source in [legacy, linked, *milestones, *examples]:
        key = source.name if source in [legacy, linked] else str(source.relative_to(repo))
        print(key, flush=True)
        row = report["packages"][key] = {}
        try:
            with TemporaryDirectory(dir=temp) as scratch:
                exercise(cli, readers, runner, source, row, Path(scratch), source not in examples)
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
            report["failures"][key] = str(exc)
    require(all(digest(path) == report["readers"][floor] for floor, path in readers.items()),
            "Historical reader changed during run")
    require(digest(cli) == report["identity"].get("standaloneCLI",
            report["identity"].get("executableDigestsSHA256", {}).get("cli")), "Candidate binary changed")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--products", type=Path, default=ROOT / ".build/DerivedData/Build/Products/Release")
    p.add_argument("--reader", action="append", required=True, help="Historical reader VERSION=/path/to/macpoly")
    p.add_argument("--cli", type=Path, help="Standalone candidate executable. Skips app and helper checks.")
    p.add_argument("--probe", type=Path, help="Prebuilt recovery.swift from matching candidate libraries")
    p.add_argument("--corpus", type=Path, default=ROOT)
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    require(not any(part.endswith(".macpoly") for part in args.output.resolve().parts),
            "Choose an output outside all source packages")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    state = dict(scope="Q34 local compatibility only", packages={}, failures={})
    with args.output.open("x") as output:
        try:
            with TemporaryDirectory(prefix="q34-") as temp:
                campaign(args, state, Path(temp))
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
            state["failures"]["setup"] = str(exc)
        finally:
            rows = state["packages"].values()
            state["historicalResults"] = dict(Counter(r["outcome"] for item in rows
                for key in ("readers", "afterCopy") for r in item.get(key, {}).values()))
            state["preserved"] = sum(row.get("preserved", False) for row in rows)
            state["restores"] = sum("recovery" in row for row in rows)
            json.dump(state, output, sort_keys=True, indent=2)
    print("report SHA256", digest(args.output))
    print(state["historicalResults"], state["failures"])
    return 1 if state["failures"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
