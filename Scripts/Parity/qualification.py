#!/usr/bin/env python3
"""Offline P16 release adjudication. Reads evidence only and emits one JSON object."""
import argparse
import hashlib
import itertools
import json
import math
import os
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from datetime import datetime, timezone
from functools import lru_cache
from pathlib import Path, PurePosixPath
from random import Random
from statistics import median
from xml.parsers.expat import ExpatError

PINNED = ("5.3.0", "02f0899d78e3", "91bc59f0c184d35cd931c57c512d154e7f42e7da1c397fb7cc6768e0f1314754")
EXITS = {"qualified": 0, "failed": 1, "invalid": 2, "unverified": 3}
REFERENCES = ("pinned", "stable")
MACHINES = ("floor", "pro")
KINDS = ("positive", "negative", "roundtrip", "timing")
Q = tuple(f"Q{n:02}" for n in range(1, 35))
T = tuple(f"T{n:02}" for n in range(23))
DEMOS = ("mechanical", "asset", "character", "shot", "migration")
WALKS = ("keyboard", "voiceover", "trackpad", "tablet", "mouse", "mixed-display", "high-contrast",
         "two-window", "reduced-motion")
WORK = {
    "W01": [f"{model}.{op}.{mode}" for model in ("32", "128", "curved", "edited-stack")
            for op in ("mirror", "array", "subdivision") for mode in ("preview", "commit")],
    "W02": ["solid", "textured", "uncapped", "latency"],
    "W03": ["pick", "move", "brush", "uv", "timeline", "graph"],
    "W04": ["launch", "read", "write", "open", "save", "undo-redo", "fault", "close", "footprint"],
    "W05": [f"{count}.{op}" for count in ("100k", "1m") for op in
            ("evaluation", "density", "prototype", "material", "display", "pick", "realization", "export")],
    "W06": ["solve", "deform", "scrub", "play", "key", "export"],
    "W07": [f"{fixture}.{mode}.{stage}" for fixture in ("daylight", "product", "hair", "volume", "glass")
            for mode in ("realtime", "trace", "fallback")
            for stage in ("cold", "warm", "quality", "4k", "8k-tiled", "passes", "animation")],
    "W08": ["bake", "invalidate", "read", "preview", "composite", "proxy", "export", "cancel", "cleanup"],
    "W09": [f"{task}.{cohort}" for task in ("prop", "rig", "scatter", "shot", "track")
            for cohort in ("experienced", "new")],
}
REPORTS = ("notices", "compatibility", "upgrade", "rollback", "previous-release", "recovery", "inventory-diff",
           "known-issues", "reference-versions", "installation", "notarization", "signatures", "toolchain",
           "dependencies", "supported-scope", "prior-blockers", "physical-sessions", "offline-standard-account",
           "source-revision", "release-notes", "sanitizers", "clean-build", "malformed-corpus", "full-rerun")
REQUIRED = Q + T + tuple(WORK) + ("demos", "walks", "release", "inventory", "candidate", "review")
BUDGETS = {("W02", "solid"): 20, ("W02", "textured"): 40, ("W03", "pick"): 50, ("W03", "move"): 75,
           ("W03", "brush"): 33.4, ("W04", "launch"): 3000, ("W04", "open"): 5000,
           ("W04", "save"): 5000, ("W08", "cancel"): 250, ("W08", "cleanup"): 5000}
VISUAL = {"Q15", "Q16", "Q21", "Q22", "Q23", "Q24", "W07"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def string(value, field="string"):
    require(isinstance(value, str) and value.strip() and len(value) <= 4096, f"invalid {field}")
    return value


def identifier(value):
    require(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._@+-]{0,159}", string(value)), "invalid identifier")
    return value


def number(value, low=0):
    require(type(value) in (int, float) and math.isfinite(value) and low <= value <= 1e100, "invalid measurement")
    return value


def positive(value):
    require(number(value) > 0, "zero cost or denominator")
    return value


def integer(value, low=0):
    require(type(value) is int and value >= low, "invalid count")
    return value


def flag(value):
    require(type(value) is bool, "expected a boolean")
    return value


def timestamp(value):
    point = datetime.fromisoformat(string(value).replace("Z", "+00:00"))
    require(point.tzinfo is not None and point <= datetime.now(timezone.utc), "missing timezone or future date")
    return point


def sha(data):
    return hashlib.sha256(data).hexdigest()


def canonical(value):
    return json.dumps(value, ensure_ascii=True, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def valid_digest(value):
    require(re.fullmatch(r"[a-f0-9]{64}", string(value)), "invalid SHA-256")
    return value


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, f"duplicate JSON key {key}")
        result[key] = value
    return result


def decode(raw):
    require(raw, "empty JSON file")
    obj = json.loads(raw.decode("utf-8"), object_pairs_hook=unique)
    canonical(obj)
    require(isinstance(obj, dict), "expected a JSON object")
    return obj


class Archive:
    """Reject path aliases, links and modified bytes. Never run archived code."""
    def __init__(self, root):
        require(root.is_dir() and not root.is_symlink(), "archive must be a local directory")
        self.root = root.resolve()
        self.files = {}
        self.names = set()

    def path(self, name):
        path = PurePosixPath(string(name, "member path"))
        require(not path.is_absolute() and path.parts and ".." not in path.parts and str(path) == name
                and "\\" not in name and all(ord(c) >= 32 for c in name), f"unsafe member: {name}")
        current = self.root
        for component in path.parts:
            current = current / component
            require(not current.is_symlink(), f"symbolic link: {name}")
        return current

    def read(self, name, *, hashed=True, limit=128 << 20):
        path = self.path(name)
        if hashed:
            require(name in self.files, f"unregistered artifact {name}")
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as stream:
            initial = os.fstat(fd)
            require(stat.S_ISREG(initial.st_mode) and initial.st_size > 0, f"empty or nonregular member {name}")
            digest = hashlib.sha256()
            if limit:
                require(initial.st_size <= limit, f"oversized JSON or signature {name}")
                data = stream.read(initial.st_size+1)
                require(len(data) == initial.st_size, f"changed member {name}")
                digest.update(data)
            else:
                data = None
                for chunk in iter(lambda: stream.read(1 << 20), b""):
                    digest.update(chunk)
            final = os.fstat(fd)
            require((initial.st_size, initial.st_mtime_ns, initial.st_ctime_ns) ==
                    (final.st_size, final.st_mtime_ns, final.st_ctime_ns), f"member changed while reading {name}")
            if hashed:
                require(digest.hexdigest() == self.files[name], f"SHA-256 mismatch for {name}")
        return data

    def register(self, mapping):
        require(isinstance(mapping, dict), "files must be a map of relative paths to SHA-256")
        for name, digest in mapping.items():
            require(name not in ("candidate.json", "evidence.json") and not name.startswith("signatures/"),
                    f"reserved archive path {name}")
            require(name.casefold() not in self.names, f"duplicate member {name}")
            self.names.add(name.casefold())
            self.files[name] = valid_digest(digest)
            self.read(name, limit=0)

    def require_files(self, artifacts, keys):
        require(isinstance(artifacts, dict), "artifacts must be a map")
        for key in keys:
            require(artifacts[key] in self.files, f"unregistered {key} artifact")
        for path in artifacts.values():
            require(path in self.files, f"unregistered artifact {path}")


def percent(values, p):
    return sorted(values)[math.ceil(p * len(values) / 100)-1]


def distribution(values):
    return {"median": median(values), "p95": percent(values, 95), "p99": percent(values, 99), "max": max(values)}


@lru_cache(maxsize=4096)
def bounds(ratios):
    rng = Random(421)
    estimates = sorted(median(rng.choices(ratios, k=len(ratios))) for _ in range(10_000))
    return estimates[499], estimates[9499]


def paired(mac, ref):
    require(len(mac) == len(ref) and len(mac) >= 20, "need at least twenty complete pairs")
    ratios = tuple(positive(positive(a)/positive(b)) for a, b in zip(mac, ref))
    low, high = bounds(ratios)
    state = "failed" if low > 1 else "qualified" if high <= 1 else "unverified"
    tier = "stretch" if high <= .8 else "faster" if high <= .9 else "parity" if high <= 1 else None
    return dict(lower=low, upper=high, ratio=median(ratios), state=state, tier=tier,
                macpoly=distribution(mac), blender=distribution(ref))


def orders(count, seed):
    require(20 <= integer(count) <= 1000 and count % 2 == 0, "need an even 20...1000 paired blocks")
    result = ["MB", "BM"] * (count // 2)
    Random(integer(seed)).shuffle(result)
    return result


def expected_matrix():
    for machine in MACHINES:
        for gate in T:
            yield gate, machine, "native", "native", gate
        for walk in WALKS:
            yield "walks", machine, "native", "observed", walk
        for ref in REFERENCES:
            for gate in Q:
                for kind in KINDS:
                    yield gate, machine, ref, kind, "*"
            for gate, tasks in WORK.items():
                for task in tasks:
                    yield gate, machine, ref, "timing", task
            for demo in DEMOS:
                yield "demos", machine, ref, "delivery", demo


class Verdict:
    def __init__(self):
        self.problems = defaultdict(list)
        self.failures = defaultdict(list)
        self.metrics = {}
        self.identity = {}
        self.counts = Counter()
        self.observed = set()

    def missing(self, gate, reason):
        self.problems[gate].append(reason)

    def fail(self, gate, reason):
        self.failures[gate].append(reason)

    def finish(self):
        gates = {}
        for gate in REQUIRED:
            if gate not in ("candidate", "review") and self.counts[gate]:
                for prerequisite in ("candidate", "review"):
                    if self.problems[prerequisite] or self.failures[prerequisite] or not self.counts[prerequisite]:
                        self.missing(gate, f"{prerequisite} not qualified")
            failed, missing = self.failures[gate], self.problems[gate]
            if not self.counts[gate] and not missing:
                self.missing(gate, "no validated results")
            state = "failed" if failed else "unverified" if missing else "qualified"
            gates[gate] = dict(verdict=state, records=self.counts[gate],
                               failures=failed[:16], missing=missing[:16], missingCount=len(missing))
        states = Counter(row["verdict"] for row in gates.values())
        result = "failed" if states["failed"] else "unverified" if states["unverified"] else "qualified"
        return dict(schema=1, verdict=result, candidate=self.identity, summary=dict(states), gates=gates,
                    timing=self.metrics)


def local_build(archive, doc, verdict):
    """Cross-check freeze.py artifacts without running any archived programs."""
    products = verdict.identity["products"]
    helper = "products/MacPoly.app/Contents/Helpers/macpoly"
    worker = "products/MacPoly.app/Contents/Helpers/macpoly-extension-worker"
    if worker not in archive.files:
        verdict.missing("candidate", "independently signed extension worker missing")
    else:
        verdict.identity["workerSHA256"] = archive.files[worker]
    info = "products/MacPoly.app/Contents/Info.plist"
    report = "baseline/benchmark.json"
    if helper in archive.files:
        require(archive.files[helper] == products["cli"], "embedded CLI differs from the standalone executable")
    if info in archive.files:
        try:
            metadata = plistlib.loads(archive.read(info, limit=8 << 20))
        except (plistlib.InvalidFileException, ExpatError, ValueError, TypeError, OverflowError) as exc:
            raise ValueError("invalid application property list") from exc
        require(metadata["CFBundleShortVersionString"] == doc["version"] and
                metadata["CFBundleVersion"] == doc["build"], "app metadata differs from frozen candidate")
    if report not in archive.files:
        return
    baseline = decode(archive.read(report))
    machine = baseline["machine"]
    require(machine["configuration"] == "Release" and machine["architecture"] == "arm64" and
            baseline["quickMode"] is False and machine["gitDirty"] is False and
            machine["gitCommit"] == doc["commit"], "baseline revision, build or measurement mode differs")
    require(baseline["productVersion"] == doc["version"] and baseline["productBuild"] == doc["build"],
            "baseline version differs from candidate")
    expected = {"app": products["app"], "cli": products["cli"], "helper": archive.files[helper]}
    if worker in archive.files:
        expected["worker"] = archive.files[worker]
    require(baseline["executableDigestsSHA256"] == expected,
            "baseline executable digests do not match the frozen products")
    if "timestamp" in baseline:
        require(timestamp(baseline["timestamp"]) <= timestamp(doc["created"]), "baseline postdates freeze")
    verdict.identity["baselineSHA256"] = archive.files[report]


def candidate(archive, verdict, expected, stable_build):
    if not archive.path("candidate.json").is_file():
        verdict.missing("candidate", "candidate.json absent")
        return {}, {}
    raw = archive.read("candidate.json", hashed=False)
    doc = decode(raw)
    require(integer(doc["schema"]) == 1, "unsupported candidate version")
    fingerprint = sha(raw)
    if expected:
        require(valid_digest(expected) == fingerprint, "wrong candidate digest")
    else:
        verdict.missing("candidate", "supply the externally frozen --candidate-sha256")
    require(re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", string(doc["commit"])), "invalid revision")
    if flag(doc["dirty"]) or doc["configuration"] != "Release":
        verdict.missing("candidate", "qualification requires a clean Release build")
    timestamp(doc["created"])
    archive.register(doc["files"])
    verdict.identity = {"sha256": fingerprint, "commit": doc["commit"], "version": string(doc["version"]),
                        "created": doc["created"], "products": {}, "references": {}}
    products = doc.get("products", {})
    for key in ("app", "cli"):
        if key not in products:
            verdict.missing("candidate", f"missing {key} executable")
        else:
            verdict.identity["products"][key] = archive.files[products[key]]
    if len(products) >= 2 and "app" in products and "cli" in products:
        require(products["app"] != products["cli"], "identical executable paths")
    local_build(archive, doc, verdict)
    if not stable_build:
        verdict.missing("candidate", "confirm the then-stable Blender build with --stable-build")
    inventories = {}
    for role in REFERENCES:
        ref = doc.get("references", {}).get(role)
        if not ref:
            verdict.missing("candidate", f"{role} Blender absent")
            continue
        version, build = string(ref["version"]), identifier(ref["build"])
        if role == "pinned":
            require((version, build) == PINNED[:2], "stale original Blender reference")
        elif stable_build:
            require(build == stable_build, "stale current Blender build")
        if not ref.get("binary") or not ref.get("inventory"):
            verdict.missing("candidate", f"{role} binary or inventory not archived")
            continue
        obj = decode(archive.read(ref["inventory"]))
        require((obj["version"], obj["build"], obj["platform"]) == (version, build, "darwin")
                and isinstance(obj["entries"], dict) and obj["entries"], "inconsistent Blender inventory")
        if role == "pinned":
            require(sha(canonical(obj)) == PINNED[2], "pinned P00 reference inventory differs")
        inventories[role] = set(obj["entries"])
        verdict.identity["references"][role] = dict(version=version, build=build, sha256=archive.files[ref["binary"]],
                                                     inventory=archive.files[ref["inventory"]])
    verdict.counts["candidate"] += 1
    return doc, inventories


def check_machines(machines, verdict):
    require(isinstance(machines, dict), "invalid machine registration")
    for name in MACHINES:
        if name not in machines:
            verdict.missing("release", f"missing physical machine {name}")
            continue
        info = machines[name]
        for tag in ("id", "chip", "osBuild", "driver", "display", "thermal", "toolchain"):
            string(info[tag], tag)
        require(flag(info["physical"]) and flag(info["ac"]) and not flag(info["debugger"]) and
                not flag(info["lowPower"]) and flag(info["isolated"]) and flag(info["idle"]) and
                info["drawable"] == [1920, 1080] and positive(info["refreshHz"]) == 60 and
                positive(info["scale"]), "non-comparable machine configuration")
        if name == "floor":
            require(info["chip"] == "Apple M1" and integer(info["ramGiB"]) == 16 and info["macOSMajor"] == 15,
                    "floor tier requires physical M1 16 GiB on macOS 15")
        else:
            require(integer(info["cpuCores"]) >= 14 and integer(info["gpuCores"]) >= 20 and
                    integer(info["ramGiB"]) >= 64 and
                    (info["chip"] == "Apple M4 Pro" or string(info["equivalence"])), "unqualified Pro tier")
    if set(MACHINES).issubset(machines):
        require(machines["floor"]["id"] != machines["pro"]["id"], "one machine cannot stand in for both tiers")


def validate_coverage(archive, inventories, plan, coverage, verdict):
    for role in REFERENCES:
        if role not in inventories or role not in plan.get("inventory", {}):
            verdict.missing("inventory", f"missing {role} catalogue")
            continue
        rows = decode(archive.read(plan["inventory"][role]))
        keys = inventories[role]
        require(not set(rows).difference(keys), f"{role} catalogue refers to an unknown entry")
        for entry in sorted(keys):
            if entry not in rows:
                verdict.missing("inventory", f"{role} unmapped {entry}")
                continue
            row = rows[entry]
            gate = row["gate"]
            require(gate in Q and row["requirement"] == "B"+gate[1:], "wrong catalogue requirement")
            identifier(row["owner"])
            if row["state"] == "outside":
                require(row["reason"] == "platform-only" and string(row["explanation"]),
                        "only documented platform differences may be excluded")
            elif row["state"] == "gap":
                verdict.fail("inventory", f"{role} missing feature {entry}")
                verdict.fail(gate, f"{role} missing feature {entry}")
            elif row["state"] == "unreviewed":
                verdict.missing("inventory", f"{role} unreviewed {entry}")
            else:
                require(row["state"] == "mapped" and string(row["action"]), "invalid catalogue mapping")
                for machine, kind in itertools.product(MACHINES, KINDS):
                    if (gate, role, machine, kind, entry) not in coverage:
                        verdict.missing("inventory", f"{role}/{machine}/{kind} missing {entry}")
                        verdict.missing(gate, f"{role}/{machine}/{kind} missing {entry}")
            verdict.counts["inventory"] += 1
        for gate, ref, _, _, key in coverage:
            if role == ref:
                require(key in rows and rows[key]["gate"] == gate and rows[key]["state"] == "mapped",
                        f"stale catalogue case mapping for {key}")


def verified_signature(archive, raw, name, allowed_signers):
    target = archive.path(f"signatures/{name}.sig")
    if not target.exists() or not allowed_signers:
        return False
    trust = Path(allowed_signers).resolve(strict=True)
    require(archive.root not in trust.parents and trust.is_file(), "trust must come from outside the archive")
    # One literal principal per directly trusted key. Do not let a wildcard
    # or aliases turn a single signature into an apparent review quorum.
    principals, keys = set(), set()
    for line in trust.read_text().splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        principal, algorithm, key, *_ = line.split()
        identifier(principal)
        require(algorithm in {"ssh-ed25519", "ecdsa-sha2-nistp256", "ssh-rsa"} and
                principal not in principals and key.rstrip("=") not in keys, "ambiguous reviewer identity")
        principals.add(principal)
        keys.add(key.rstrip("="))
    require(name in principals, "unknown reviewer identity")
    # Use only the local system verifier, no shell or executable from the archive.
    signature = archive.read(f"signatures/{name}.sig", hashed=False, limit=16_384)
    with tempfile.NamedTemporaryFile() as temp:
        temp.write(signature)
        temp.flush()
        check = subprocess.run(["/usr/bin/ssh-keygen", "-Y", "verify", "-I", name, "-n", "macpoly-p16-v1",
                                "-f", str(trust), "-s", temp.name], input=raw, capture_output=True,
                               timeout=10, env={"PATH": "/usr/bin:/bin"})
    require(check.returncode == 0, f"invalid or untrusted signature for {name}")
    return True


def human_reviews(archive, raw, evidence, plan, allowed_signers, verdict):
    required = {"release": 1, "independent": 1, "visual": 3}
    people, reproduced, roles, visual = set(), set(), Counter(), Counter()
    cases = plan["cases"]
    owners = {case["owner"] for case in cases.values()}
    covered_domains = set()
    reports = set()
    for review in evidence.get("reviews", []):
        name, role = identifier(review["principal"]), review["role"]
        require(name not in people and role in required, "duplicate person or unknown review role")
        people.add(name)
        if not verified_signature(archive, raw, name, allowed_signers):
            verdict.missing("review", f"missing trusted signature for {name}")
            continue
        require(review["record"] in archive.files, "review record absent")
        review_hash = archive.files[review["record"]]
        require(review_hash not in reports, "review report reused across reviewers")
        reports.add(review_hash)
        if not flag(review["approved"]):
            verdict.fail("review", f"approval withheld by {name}")
        if role == "independent":
            require(name not in owners and identifier(review["discipline"]) not in
                    {case["discipline"] for case in cases.values()}, "reviewer belongs to implementing discipline")
            replayed = review["replayed"]
            for case_id, report in replayed.items():
                case = cases[case_id]
                require(report in archive.files and report != evidence["results"].get(case_id), "missing independent replay")
                covered_domains.add(case["gate"])
                reproduced.add(case_id)
        elif role == "visual":
            require(flag(review["blind"]) and flag(review["randomized"]), "review was not blinded")
            for case_id in review["observed"]:
                require(case_id in cases, "review of unregistered case")
            for case_id in set(review["observed"]):
                visual[case_id] += 1
            if review["defects"]:
                verdict.missing("review", f"unresolved visual defect report from {name}")
        roles[role] += 1
        verdict.counts["review"] += 1
    for role, count in required.items():
        if roles[role] < count:
            verdict.missing("review", f"need {count} trusted {role} sign-offs")
    for gate in Q:
        if gate not in covered_domains:
            verdict.missing("review", f"no independent replay for {gate}")
    for key, case in cases.items():
        if case["gate"] in VISUAL and visual[key] < 3:
            verdict.missing("review", f"missing individual visual decisions for {key}")
    for issue in evidence.get("blockers", []):
        issue_id = identifier(issue["id"])
        if issue["status"] == "open":
            verdict.fail("release", f"open blocker {issue_id}")
            continue
        require(issue["status"] == "closed", "unresolved issue state")
        identifier(issue["owner"])
        string(issue["affectedVersion"])
        archive.require_files(issue["artifacts"], ("firstFailure", "change", "fullRerun"))
        if not issue["cases"] or not set(issue["cases"]).issubset(reproduced):
            verdict.missing("review", f"missing blocker reproduction for {issue_id}")


def statistic(row, mode):
    samples = row["samples"]
    require(isinstance(samples, list) and samples and all(positive(v) for v in samples), "missing measurements")
    require(flag(row["completed"]) and integer(row["verifiedWork"], 1), "unobserved completion")
    if mode == "kernel":
        require(len(samples) == 9 and row["warmups"] == 2, "need two warmups and nine fresh kernel evaluations")
    elif mode == "presentation":
        require(number(row["warmupSeconds"]) >= 10 and sum(samples) >= 30_000
                and row["verifiedWork"] == len(samples), "short or unobserved presentation trace")
    elif mode == "interaction":
        require(len(samples) >= 200, "need at least 200 input-to-visible measurements")
    else:
        require(mode in {"cold", "task", "cleanup", "artist"} and len(samples) == 1, "invalid task boundary")
        if mode == "cold":
            require(flag(row["restart"]) and integer(row["warmups"]) == 0, "cold test needs a restart")
    if mode in ("presentation", "interaction"):
        return percent(samples, 95)
    return median(samples)


def quality(data, gate, case_id, verdict):
    if gate in ("Q07", "Q08", "Q11", "W01"):
        if not flag(data["topology"]) or not flag(data["equalAttributes"]) or number(data["positionMM"]) > .01 or \
                number(data["normalDegrees"]) > .1 or number(data["uv"]) > .00001:
            verdict.fail(gate, f"geometry mismatch {case_id}")
    if gate in ("Q03", "Q04", "Q19", "Q20", "W06"):
        if number(data["markerMM"]) > .1 or number(data["angleDegrees"]) > .1 or number(data["scale"]) > .0001 or \
                number(data["skinMM"]) > .1 or not flag(data["heldOut"]) or not flag(data["terminal"]):
            verdict.fail(gate, f"motion mismatch {case_id}")
    if gate in {"Q21", "W07"}:
        if number(data["referenceRMSE"]) > .005 or not flag(data["referenceQualified"]):
            verdict.missing(gate, f"reference not converged for {case_id}")
        regions = data["regionErrors"]
        require(regions and all(number(error) >= 0 for error in regions), "missing region measurements")
        if number(data["rmse"]) > .03 or max(regions) > .05 or number(data["ssim"]) < .98 or \
                number(data["silhouette"]) < .995 or number(data["patchError"]) > 2/255 or \
                number(data["flicker"]) > .03 or not flag(data["complete"]):
            verdict.fail(gate, f"image quality mismatch {case_id}")
        if flag(data["noisy"]):
            require(len(set(data["seeds"])) >= 5 and integer(data["retainedCheckpoints"]) >= 3,
                    "missing sustained time-to-quality measurements")
    if gate in ("Q06", "Q07", "Q18"):
        require(integer(data["iterations"]) >= {"Q06": 10000, "Q07": 100000, "Q18": 100}[gate],
                "insufficient differential trials")


def original(row, verdict):
    def samples(key, count, minimum=False):
        values = row[key]
        require(isinstance(values, list) and (len(values) >= count if minimum else len(values) == count)
                and all(positive(v) for v in values), f"incomplete {key} samples")
        return values

    for key, maximum in (("solid", 20), ("textured", 40)):
        runs = row[key]
        require(len(runs) == 5 and all(sum(run) >= 30_000 and all(positive(v) for v in run) for run in runs),
                "expected five 30-second presentation traces")
        if max(percent(run, 95) for run in runs) > maximum:
            verdict.fail("T20", f"{key} worst run exceeds {maximum} ms")
    for key, maximum in (("picks", 50), ("moves", 75)):
        if percent(samples(key, 200, True), 95) > maximum:
            verdict.fail("T20", f"{key} exceeds {maximum} ms")
    for key, maximum in (("launch", 3000), ("open", 5000), ("save", 5000)):
        if median(samples(key, 5)) > maximum:
            verdict.fail("T20", f"{key} median exceeds {maximum} ms")
    require(99 << 20 <= integer(row["packageBytes"]) <= 101 << 20, "incorrect encoded fixture size")
    if max(samples("ack", 5)) > 250 or max(samples("cleanup", 5)) > 5000 or \
            integer(row["peakBytes"]) > 4 << 30 or integer(row["scheduledAfterCancel"]) != 0:
        verdict.fail("T20", "cancellation or footprint budget exceeded")


def artist(row, limit):
    duration = positive(row["samples"][0])
    complete = flag(row["usable"]) and flag(row["delivered"]) and not flag(row["intervention"]) and duration <= limit
    require(complete or duration == limit, "incomplete attempts must use the registered limit")
    return int(complete), integer(row["corrections"]), integer(row["losses"])


class Timings:
    def __init__(self, archive, verdict):
        self.archive = archive
        self.verdict = verdict
        self.people = {}

    def verify(self, key, case, result):
        gate, op, mode = case["gate"], case["operation"], case["mode"]
        if gate in WORK:
            require(op in WORK[gate], "unknown workload scenario")
        expected = "artist" if gate == "W09" else "presentation" if gate == "W02" and op in {"solid", "textured"} \
            else "interaction" if gate == "W03" or gate == "W02" and op == "latency" \
            else "cold" if (gate, op) == ("W04", "launch") else "kernel" if gate == "W01" \
            else "cleanup" if gate == "W08" and op in {"cancel", "cleanup"} else None
        require(mode == expected if expected else mode in {"task", "cold", "kernel", "interaction", "presentation"},
                f"incorrect timed boundary {key}")
        require(case["unit"] == "ms" and number(result["overhead"]) < .02 and number(result["resolution"]) < .01,
                f"invalid capture for {key}")
        expected_orders = orders(case["pairs"], case["seed"])
        rows = result["blocks"]
        require(isinstance(rows, list), "missing blocks")
        mac, blender, previous, memory, ref_memory = [], [], [], [], []
        observed_mac, observed_blender = [], []
        people, variants, indices = set(), set(), set()
        artists = defaultdict(list)
        if mode == "artist":
            pilots = case["pilotMS"]
            require(pilots and all(positive(v) for v in pilots) and case["pilotReport"] in self.archive.files,
                    "missing independent successful Blender pilot")
            limit = max(900000, median(pilots)*3)
            require(limit == case["limitMS"], "pilot limit mismatch")
        for row in rows:
            pair_id = identifier(row["id"])
            require(pair_id not in indices, "reused pair ID")
            indices.add(pair_id)
            if "invalidated" in row:
                require(row["invalidated"] in {"external-interruption", "capture-fault"} and
                        row["record"] in self.archive.files, "undocumented pair exclusion")
                continue
            require(len(mac) < len(expected_orders) and row["order"] == expected_orders[len(mac)],
                    f"unbalanced order {key}")
            require(flag(row["freshProcess"]) and flag(row["reset"]) and row["fixture"] in self.archive.files,
                    "mixed process or unregistered fixture")
            variants.add(self.archive.files[row["fixture"]])
            a, b = row["macpoly"], row["blender"]
            for measurement in (a, b):
                require(measurement["fixture"] == row["fixture"] and measurement["settings"] == case["settings"],
                        "mismatched inputs or effective settings")
                if integer(measurement["errors"]) != 0:
                    if measurement is a:
                        self.verdict.fail(gate, f"errors in {key}/{pair_id}")
                    else:
                        self.verdict.missing(gate, f"reference error in {key}/{pair_id}")
                integer(measurement["metalBytes"])
            require(a["verifiedWork"] == b["verifiedWork"] or mode in {"presentation", "artist"},
                    "application work counts differ")
            left, right = statistic(a, mode), statistic(b, mode)
            observed_mac.append(left)
            observed_blender.append(right)
            if mode == "presentation":
                for measurement in (a, b):
                    require(measurement["missed"] == sum(v > 1000/60 for v in measurement["samples"]),
                            "inconsistent missed deadlines")
                if a["missed"] == b["missed"] == 0:
                    left = right = 1000/60
            mac.append(left)
            blender.append(right)
            memory.append(integer(a["peakBytes"], 1))
            ref_memory.append(integer(b["peakBytes"], 1))
            if mode == "artist":
                person = identifier(row["participant"])
                require(person not in people and flag(row["eligible"]) and flag(row["practice"]) and
                        flag(row["alternateVariants"]), "duplicate, unqualified or unmatched artist")
                people.add(person)
                artists["macpoly"].append(artist(a, limit))
                artists["blender"].append(artist(b, limit))
            else:
                require(row["previous"]["fixture"] == row["fixture"] and row["previous"]["settings"] == case["settings"],
                        "previous-release setup differs")
                previous.append(statistic(row["previous"], mode))
        require(len(mac) == len(expected_orders) and len(variants) >= 2, f"incomplete campaign {key}")
        if mode == "artist":
            cohort = op.split(".")[-1]
            require(self.people.setdefault(cohort, people) == people, "artist cohort changed between tasks")
            other = "new" if cohort == "experienced" else "experienced"
            require(not people.intersection(self.people.get(other, set())), "cohorts share participants")
            completed, corrections, losses = zip(*artists["macpoly"])
            ref_completed, ref_corrections, _ = zip(*artists["blender"])
            if sum(completed)/len(mac) < .95 or sum(completed) < sum(ref_completed) or sum(losses) or \
                    median(corrections) > median(ref_corrections):
                self.verdict.fail(gate, f"artist completion, correction or loss threshold {key}")
        elif bounds(tuple(a / b for a, b in zip(observed_mac, previous)))[0] > 1.05:
            if result.get("regressionDisposition") not in self.archive.files:
                self.verdict.missing(gate, f"uninvestigated previous-release regression {key}")
        budget = BUDGETS.get((gate, op))
        if gate == "W03" and op == "timeline":
            budget = 1000/positive(case["fps"])
        if budget and (max(mac) if mode == "cleanup" else median(mac)) > budget:
            self.verdict.fail(gate, f"absolute duration budget {key}")
        if (gate, op) in {("W02", "textured"), ("W04", "footprint")} and max(memory) > 4 << 30:
            self.verdict.fail(gate, f"absolute footprint budget {key}")
        costs = {"durationMS": paired(mac, blender), "peakBytes": paired(memory, ref_memory)}
        costs["durationMS"].update(macpoly=distribution(observed_mac), blender=distribution(observed_blender))
        self.verdict.metrics[key] = costs
        for dimension, values in costs.items():
            if values["state"] == "failed":
                self.verdict.fail(gate, f"{key}/{dimension} lower bound exceeds 1")
            if values["state"] == "unverified":
                self.verdict.missing(gate, f"{key}/{dimension} interval crosses 1")


def observed_result(archive, verdict, timings, machines, key, case, result, registered, published):
    gate, machine, role = case["gate"], case["machine"], case["reference"]
    require(result["candidateSHA256"] == verdict.identity["sha256"] and result["id"] == key,
            f"stale result {key}")
    require(result["binarySHA256"] == verdict.identity["products"][case["product"]], f"wrong executable {key}")
    require(result["fixtureSHA256"] == archive.files[case["fixture"]] and
            result["caseSHA256"] == sha(canonical(case)), f"stale registration or fixture for {key}")
    require(registered <= timestamp(result["started"]) <= timestamp(result["ended"]) <= published,
            f"invalid evidence chronology for {key}")
    require(result["machineSHA256"] == sha(canonical(machines[machine])), f"mixed machine {key}")
    if role != "native":
        require(result["referenceSHA256"] == verdict.identity["references"][role]["sha256"],
                f"mixed reference {key}")
    if result["status"] != "complete":
        require(result["status"] in ("failed", "unverified") and string(result["reason"]),
                f"invalid case outcome {key}")
        if result["status"] == "failed":
            verdict.fail(gate, f"{key}: {result['reason']}")
        else:
            verdict.missing(gate, f"{key}: {result['reason']}")
        return
    artifacts = result["artifacts"]
    required = ["observations", "diagnostics", "diff", "candidate", "trace"]
    if role != "native":
        required.append("reference")
    if gate in {"walks", "demos", "T04", "T14", "T18", "T21", "T22", "Q33", "Q34"}:
        required.append("signedObservation")
    if gate in {"Q04", "Q30", "Q32", "T11"}:
        required.append("independentConsumer")
    archive.require_files(artifacts, required)
    require(len(set(artifacts.values())) >= len(required), "missing distinct output records")
    checks = result["checks"]
    mandatory = ["oracle", "fidelity", "editability", "budget", "outputs", "native", "complete"]
    if gate in Q:
        mandatory.extend(("undo", "redo", "reload", "revision", "errorPath"))
    if gate == "walks":
        mandatory.extend(("observed", "unassisted", "completed"))
    if gate == "Q34":
        mandatory.extend(("signed", "notarized", "offline", "upgrade", "recovery"))
    require(isinstance(checks, dict) and set(mandatory).issubset(checks), f"incomplete oracle {key}")
    if any(not flag(value) for value in checks.values()) or integer(result["errors"]) != 0:
        verdict.fail(gate, f"output or safety criterion failed {key}")
    if case["kind"] == "timing":
        timings.verify(key, case, result)
    if case["kind"] in {"positive", "timing"}:
        quality(result.get("quality", {}), gate, key, verdict)
    if gate == "T20":
        original(result["absolute"], verdict)
    verdict.counts[gate] += 1


def assess(archive, verdict, evidence, raw, inventories, plan_sha256, allowed_signers):
    require(integer(evidence["schema"]) == 1 and evidence["candidateSHA256"] == verdict.identity["sha256"],
            "wrong candidate for evidence")
    archive.register(evidence["files"])
    published = timestamp(evidence["published"])
    if not plan_sha256:
        verdict.missing("release", "supply external preregistration --plan-sha256")
    plan_raw = archive.read(evidence["plan"])
    if plan_sha256:
        require(valid_digest(plan_sha256) == sha(plan_raw), "preregistration digest mismatch")
    plan = decode(plan_raw)
    require(integer(plan["schema"]) == 1 and plan["candidateSHA256"] == evidence["candidateSHA256"],
            "preregistration does not match candidate")
    registered = timestamp(plan["registered"])
    require(timestamp(verdict.identity["created"]) <= registered <= published, "invalid preregistration chronology")
    check_machines(plan["machines"], verdict)
    if "reports" in evidence:
        require(len(set(evidence["reports"].values())) == len(evidence["reports"]), "report paths reused")
    for report in REPORTS:
        if report not in evidence.get("reports", {}):
            verdict.missing("release", f"missing report {report}")
        else:
            require(evidence["reports"][report] in archive.files, f"unregistered report {report}")
            verdict.counts["release"] += 1
    if "blockers" not in evidence:
        verdict.missing("release", "missing blocker register")
    else:
        require(isinstance(evidence["blockers"], list), "invalid blocker register")
    if "previousBinary" not in plan:
        verdict.missing("release", "missing previous release baseline")
    else:
        require(plan["previousBinary"] in archive.files and
                archive.files[plan["previousBinary"]] not in verdict.identity["products"].values(),
                "invalid previous executable")
    cases = plan["cases"]
    results = evidence["results"]
    require(isinstance(cases, dict) and isinstance(results, dict) and not set(results).difference(cases),
            "unregistered results")
    require(len(set(results.values())) == len(results), "reused result path")
    matrix, coverage, tuples = set(expected_matrix()), set(), set()
    timings = Timings(archive, verdict)
    for key, case in cases.items():
        identifier(key)
        gate, machine, reference, kind, operation = (case[field] for field in
                                                      ("gate", "machine", "reference", "kind", "operation"))
        shape = (gate, machine, reference, kind, "*" if gate in Q else operation)
        require(shape in matrix, f"unknown test key {key}")
        require(case["product"] in ("app", "cli"), "unknown product")
        identifier(case["owner"])
        identifier(case["discipline"])
        string(operation)
        string(case["path"])
        require(case["fixture"] in archive.files and case["settings"] in archive.files, f"unregistered input {key}")
        require(isinstance(case["parameters"], dict), f"missing parameters {key}")
        if gate in Q:
            require(case["requirement"] == "B" + gate[1:], f"wrong requirement for {key}")
        if "entry" in case:
            require(gate in Q and string(case["entry"]), "only Q cases own catalogue entries")
            coverage.add((gate, reference, machine, kind, case["entry"]))
        test_tuple = (gate, machine, reference, kind, operation, case.get("entry"), case["path"],
                      archive.files[case["fixture"]], archive.files[case["settings"]], sha(canonical(case["parameters"])))
        require(test_tuple not in tuples, f"duplicate test tuple {key}")
        tuples.add(test_tuple)
        verdict.observed.add(shape)
        if key not in results:
            verdict.missing(gate, f"missing registered case {key}")
            continue
        if machine not in plan["machines"] or case["product"] not in verdict.identity["products"] or \
                (reference != "native" and reference not in inventories):
            verdict.missing(gate, f"reference or device unavailable for {key}")
            continue
        result = decode(archive.read(results[key]))
        observed_result(archive, verdict, timings, plan["machines"], key, case, result, registered, published)
    validate_coverage(archive, inventories, plan, coverage, verdict)
    human_reviews(archive, raw, evidence, plan, allowed_signers, verdict)


def verify(root, candidate_sha256=None, stable_build=None, plan_sha256=None, allowed_signers=None):
    archive, verdict = Archive(Path(root)), Verdict()
    _, inventories = candidate(archive, verdict, candidate_sha256, stable_build)
    if archive.path("evidence.json").is_file():
        require(verdict.identity, "evidence has no candidate")
        raw = archive.read("evidence.json", hashed=False)
        assess(archive, verdict, decode(raw), raw, inventories, plan_sha256, allowed_signers)
    else:
        verdict.missing("release", "no evidence.json provided")
    for gate, *dimensions in sorted(set(expected_matrix()).difference(verdict.observed)):
        verdict.missing(gate, "/".join(dimensions))
    return verdict.finish()


def main(argv=None):
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("archive", type=Path)
    args.add_argument("--candidate-sha256")
    args.add_argument("--plan-sha256")
    args.add_argument("--stable-build")
    args.add_argument("--allowed-signers", type=Path)
    options = args.parse_args(argv)
    try:
        result = verify(options.archive, options.candidate_sha256, options.stable_build,
                        options.plan_sha256, options.allowed_signers)
    except (ValueError, TypeError, KeyError, IndexError, AttributeError, OSError, OverflowError, ZeroDivisionError,
            RecursionError, subprocess.SubprocessError) as exc:
        result = {"schema": 1, "verdict": "invalid", "error": str(exc)[:1024]}
    print(json.dumps(result, indent=2, sort_keys=True, allow_nan=False))
    return EXITS[result["verdict"]]


if __name__ == "__main__":
    sys.exit(main())
