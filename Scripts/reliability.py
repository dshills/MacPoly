"""Run the T19 integration workload once under leaks and once with ASan."""
import argparse
import datetime
import json
from pathlib import Path
import re
import subprocess
import os
import time

from Scripts.gate_evidence import ROOT, source_identity, digest

METHOD = "testT19FuzzingTenThousandMutationsAndReliability"
CASE = "MacPolyIntegrationTests.AcceptanceIntegrationTests/" + METHOD


def examine(text, asan):
    if text.count(METHOD + "]' passed") != 1 or "Executed 1 test, with 0 failures" not in text:
        raise ValueError("Expected a complete T19 test invocation")
    if asan:
        if "ERROR: AddressSanitizer" in text or "SUMMARY: AddressSanitizer" in text:
            raise ValueError("Sanitizer finding")
    elif re.findall(r"^Process [0-9]+: (.*leaks? for .*)", text, re.M) != ["0 leaks for 0 total leaked bytes."]:
        raise ValueError("Missing clean leaks summary")


def run(derived, asan_derived, reports):
    logs = reports / "logs"
    logs.mkdir(parents=True, exist_ok=True)
    stage = logs / "reliability-test.log"
    start = time.monotonic()
    identity = source_identity()
    runner = subprocess.check_output(["xcrun", "--find", "xctest"], text=True).strip()
    status = "fail"
    try:
        with stage.open("w") as log:
            for asan in (False, True):
                directory = asan_derived if asan else derived
                command = ["xcodebuild", "build-for-testing", "-project", "MacPoly.xcodeproj",
                           "-scheme", "MacPoly-Metal", "-configuration", "Debug",
                           "-derivedDataPath", directory, "-enableAddressSanitizer", "YES" if asan else "NO",
                           "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES", "-only-testing:MacPolyIntegrationTests/" + CASE.split(".", 1)[1]]
                subprocess.run(command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
                bundle = directory / "Build/Products/Debug/MacPolyIntegrationTests.xctest"
                binary = bundle / "Contents/MacOS/MacPolyIntegrationTests"
                runtime = bundle / "Contents/Frameworks/libclang_rt.asan_osx_dynamic.dylib"
                links = subprocess.check_output(["otool", "-L", binary], text=True)
                if (runtime.name in links) != asan or (asan and not runtime.is_file()):
                    raise ValueError("Unexpected sanitizer instrumentation")
                print(links, file=log, flush=True)
                command = [runner, "-XCTest", CASE, bundle]
                env = os.environ.copy()
                if asan:
                    env["DYLD_INSERT_LIBRARIES"] = str(runtime)
                else:
                    command[:0] = ["/usr/bin/leaks", "--atExit", "--"]
                result = subprocess.run(command, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT, text=True, timeout=180)
                print(result.stdout, file=log, flush=True)
                result.check_returncode()
                examine(result.stdout, asan)
        if identity != source_identity():
            raise ValueError("Source changed during test")
        status = "pass"
    finally:
        if stage.is_file():
            evidence = dict(identity, gate="reliability", status=status, logPath=str(stage),
                            durationSeconds=time.monotonic()-start, logDigestSHA256=digest(stage),
                            timestamp=datetime.datetime.now(datetime.timezone.utc).isoformat())
            (reports / "reliability.json").write_text(json.dumps(evidence, indent=2) + "\n")
    print("T19 completed with AddressSanitizer and zero leaked bytes")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--derived", type=Path, required=True)
    parser.add_argument("--reports", type=Path, required=True)
    parser.add_argument("--asan-derived", type=Path, required=True)
    args = parser.parse_args()
    run(args.derived.resolve(), args.asan_derived.resolve(), args.reports.resolve())
