"""Extract acceptance observations from XCTest logs independently of bundle exit codes."""
import hashlib
import re

from Scripts.build_identity import configured_version, digest, ROOT


def bundle_summary(bundle, text, exit_code):
    """Read the named XCTest bundle, never a nested test class or a repeated All tests total."""
    result = dict(status="fail", executed=0, skipped=0, failed=0, exitCode=exit_code)
    header = re.compile(r"^Test Suite '" + re.escape(bundle) + r"\.xctest' (passed|failed)\b.*$", re.M)
    endings = list(header.finditer(text))
    if len(endings) != 1:
        return dict(result, reason="missing_or_repeated_bundle")
    summary = re.match(
        r"\n[ \t]*Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures?\b",
        text[endings[0].end():],
    )
    if not summary:
        return dict(result, reason="missing_bundle_counts")
    executed, skipped, failed = map(int, summary.groups("0"))
    result.update(executed=executed, skipped=skipped, failed=failed)
    if exit_code == 0 and endings[0][1] == "passed" and executed > skipped and failed == 0:
        result["status"] = "pass"
    return result


def source_identity():
    """Match supplemental runs to the tested inputs even in a dirty checkout."""
    h = hashlib.sha256()
    for directory in ("Config", "Sources", "Tests", "Schemas", "MacPoly.xcodeproj", "Scripts"):
        for p in sorted((ROOT / directory).rglob("*")):
            if (p.is_file() and not p.is_symlink() and p.name != ".DS_Store"
                    and not set(p.parts).intersection({"xcuserdata", "__pycache__"})):
                h.update(str(p.relative_to(ROOT)).encode() + b"\0" + digest(p).encode())
    h.update(digest(ROOT / "project.yml").encode())
    return {**configured_version(), "inputDigestSHA256": h.hexdigest()}


# These are actual methods from the checkout. T05 predates the numeric test names.
EXPECTED = {
    "T00": ("testT00PlatformExperiments", "testT00_MetalProjectionParity1xAnd2xAndDeviceResilience"),
    "T01": ("testT01EditorMultiDocumentAndHistory", "test100InterleavedEditsPreviewCancelUndoRedoAndDirtyFlags"),
    "T05": ("testReparentPreserves2mCubeCornersWithin1Micrometer", "testLinkedVsUniqueDuplicationAndMakeUniqueUndo",
            "testSnapEngineGridTargetsNormalAlignmentAndAxisConstraint", "testProtectedMaterialAndHierarchyCycleRejection"),
    "T16": ("testT16Windmill48FramesCancelResumeAndCorruptFrameDetection", "testT16_OffscreenOdd4KTransparentAlphaAndPreviewParity"),
}

SUPPLEMENTAL = {
    "T00": ("cleanBuild", "externalTriangle"),
    "T04": ("ui", "physicalInput"),
    "T11": ("validator", "blender", "godot"),
    "T14": ("physicalTablet",),
    "T18": ("ui", "accessibilityWalkthrough"),
    "T19": ("sanitizer", "leakCheck"),
    "T20": ("floorHardware", "proHardware"),
    "T21": ("signedDistribution", "offlineInstallation"),
    "T22": ("independentWalkthrough", "releaseReview"),
}


def supplemental_report(path, identity):
    """Stale evidence is never sufficient for a current run."""
    import json
    if not path.is_file():
        return {"status": "unverified", "reason": "missing"}
    try:
        report = json.loads(path.read_text())
        if not isinstance(report, dict) or any(report.get(k) != v for k, v in identity.items()):
            return {"status": "unverified", "reason": "different or unknown source identity"}
        log = path.parent / "logs" / f"{path.stem}-test.log"
        if report.get("gate") != path.stem or digest(log) != report["logDigestSHA256"]:
            return {"status": "unverified", "reason": "wrong gate or changed log"}
        if report.get("status") not in ("pass", "fail"):
            return {"status": "unverified", "reason": "invalid outcome"}
        return report
    except (ValueError, KeyError, OSError):
        return {"status": "unverified", "reason": "invalid report or unavailable log"}


def record_cases(rows, reports_dir, suites, supplemental):
    by_case = {}
    for suite in suites:
        for bundle in suite.get("bundles", []):
            name = bundle["bundle"]
            log = reports_dir / "logs" / f"{suite['gate']}-{name}.log"
            if not log.is_file():
                continue
            text = log.read_text(errors="replace")
            matches = re.findall(r"^Test Case '-\[[^\]]+ (test\w+)\]' (passed|failed|skipped)", text, re.M)
            fingerprint = digest(log)
            for method, outcome in matches:
                by_case.setdefault(method, []).append(dict(
                    method=method, outcome=outcome, log=str(log.relative_to(reports_dir)),
                    sha256=fingerprint))
    for row in rows:
        tag = row["testID"]
        expected = set(EXPECTED.get(tag, ()))
        # Derive all other required numbered tests from source to catch a filtered run.
        expected.update(TESTS.get(tag, ()))
        observations = [o for method in sorted(expected) for o in by_case.get(method, ())]
        row["observations"] = observations
        missing = sorted(expected - {o["method"] for o in observations if o["outcome"] == "passed"})
        row["missingTests"] = missing
        required = row["supplemental"] = {key: supplemental.get(key, "unverified")
                                         for key in SUPPLEMENTAL.get(tag, ())}
        if any(o["outcome"] == "failed" for o in observations) or "fail" in required.values():
            row["result"] = "fail"
        elif row["result"] == "pass" and (missing or not observations or "unverified" in required.values()):
            row["result"] = "unverified"
        if missing:
            row["notes"] += " · missing successful run of " + ", ".join(missing)
        if required:
            row["notes"] += " · " + ", ".join(f"{k}={v}" for k, v in required.items())


def numbered_cases():
    cases = {}
    for file in sorted((ROOT / "Tests").rglob("*.swift")):
        for name, tag in re.findall(r"\bfunc\s+(test(T\d\d)\w*)\s*\(", file.read_text()):
            cases.setdefault(tag, []).append(name)
    return cases


TESTS = numbered_cases()
