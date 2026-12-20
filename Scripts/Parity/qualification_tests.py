"""Synthetic protocol controls only. Never reads or edits golden artifacts."""
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import qualification as q


NOW = "2025-01-01T00:00:00Z"


def write(root, name, contents):
    path = root / name
    path.parent.mkdir(exist_ok=True, parents=True)
    data = contents if isinstance(contents, bytes) else q.canonical(contents)
    path.write_bytes(data)
    return q.sha(data)


def machine(name):
    return dict(id=name, chip="Apple M1" if name == "floor" else "Apple M4 Pro", osBuild="fixture",
                driver="driver", display="fixed", thermal="nominal", toolchain="mock", physical=True,
                ac=True, debugger=False, lowPower=False, isolated=True, idle=True, drawable=[1920, 1080],
                refreshHz=60, scale=2, ramGiB=16 if name == "floor" else 64, cpuCores=14, gpuCores=20, macOSMajor=15)


def absolute():
    return dict(solid=[[20]*1500]*5, textured=[[20]*1500]*5, picks=[50]*200, moves=[75]*200,
                launch=[3000]*5, open=[5000]*5, save=[5000]*5, packageBytes=100 << 20,
                ack=[250]*5, cleanup=[5000]*5, peakBytes=4 << 30, scheduledAfterCancel=0)


def costs(case, ratio=1):
    gate, op = case["gate"], case["operation"]
    mode = ("artist" if gate == "W09" else "presentation" if gate == "W02" and op in ("solid", "textured")
            else "interaction" if gate == "W03" or gate == "W02" and op == "latency"
            else "cold" if gate == "W04" and op == "launch" else "kernel" if gate == "W01"
            else "cleanup" if gate == "W08" and op in ("cancel", "cleanup") else "task")
    case.update(mode=mode, pairs=20, seed=42, unit="ms", fps=24)
    rows = []
    if mode == "artist":
        case.update(pilotMS=[100000, 110000], limitMS=900000, pilotReport="pilot")
    for i, order in enumerate(q.orders(20, 42)):
        fixture = f"fixture{i%2}"
        item = dict(completed=True, verifiedWork=1, errors=0, metalBytes=1024, peakBytes=2048,
                    settings="settings", fixture=fixture, samples=[10])
        if mode == "presentation":
            item.update(warmupSeconds=10, samples=[15]*2000, missed=0, verifiedWork=2000)
        if mode == "interaction":
            item.update(samples=[10]*200)
        if mode == "artist":
            item.update(usable=True, delivered=True, intervention=False, corrections=0, losses=0)
        if mode == "cold":
            item.update(restart=True, warmups=0)
        if mode == "kernel":
            item.update(warmups=2, samples=[10]*9)
        mac = dict(item)
        if ratio != 1:
            mac["samples"] = [n*ratio for n in item["samples"]]
        rows.append(dict(id=str(i), order=order, fixture=fixture, freshProcess=True, reset=True,
                         macpoly=mac, blender=item, previous=dict(item), participant=f"{op.split('.')[-1]}{i}",
                         eligible=True, practice=True, alternateVariants=True))
    return dict(overhead=.01, resolution=.001, blocks=rows)


class Controls(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.directory = Path(d.name)
        self.root = self.directory / "bundle"
        self.root.mkdir()
        self.candidate = dict(schema=1, commit="a"*40, version="test", created=NOW,
                              configuration="Release", dirty=False, products=dict(app="App", cli="Cli"),
                              files={name: write(self.root, name, name.encode()) for name in ("App", "Cli")})
        self.digest = write(self.root, "candidate.json", self.candidate)

    def cli(self, *args):
        with redirect_stdout(io.StringIO()) as output:
            status = q.main([str(self.root), *args])
        self.assertEqual(status, q.EXITS[json.loads(output.getvalue())["verdict"]])
        return status

    def test_local_archive_is_never_a_release(self):
        self.assertEqual(self.cli("--candidate-sha256", self.digest), 3)
        summary = q.verify(self.root)["summary"]
        self.assertEqual(summary, {"unverified": 72})
        self.assertEqual(self.cli("--candidate-sha256", "a"*64), 2)
        write(self.root, "App", b"different build")
        self.assertEqual(self.cli(), 2)

    def test_freeze_baseline_helper_and_embedded_identity(self):
        helper = "products/MacPoly.app/Contents/Helpers/macpoly"
        info = "products/MacPoly.app/Contents/Info.plist"
        baseline = "baseline/benchmark.json"
        self.candidate["build"] = "41"
        files = self.candidate["files"]
        files[helper] = write(self.root, helper, b"Cli")
        worker = "products/MacPoly.app/Contents/Helpers/macpoly-extension-worker"
        files[worker] = write(self.root, worker, b"Worker")
        files[info] = write(self.root, info, q.plistlib.dumps(
            {"CFBundleShortVersionString": "test", "CFBundleVersion": "41"}))
        report = dict(machine=dict(configuration="Release", architecture="arm64", gitDirty=False,
                                   gitCommit=self.candidate["commit"]), quickMode=False, productVersion="test",
                      productBuild="41", executableDigestsSHA256=dict(app=files["App"], cli=files["Cli"],
                                                                     helper=files[helper], worker=files[worker]))
        files[baseline] = write(self.root, baseline, report)
        write(self.root, "candidate.json", self.candidate)
        self.assertEqual(self.cli(), 3)
        for change in [dict(quickMode=True), dict(productBuild="42"), dict(executableDigestsSHA256={}),
                       dict(machine=dict(report["machine"], gitCommit="b"*40))]:
            files[baseline] = write(self.root, baseline, dict(report, **change))
            write(self.root, "candidate.json", self.candidate)
            self.assertEqual(self.cli(), 2)
        files[baseline] = write(self.root, baseline, report)
        files[worker] = write(self.root, worker, b"Other worker")
        write(self.root, "candidate.json", self.candidate)
        self.assertEqual(self.cli(), 2)
        files[worker] = write(self.root, worker, b"Worker")
        files[helper] = write(self.root, helper, b"Wrong CLI")
        write(self.root, "candidate.json", self.candidate)
        self.assertEqual(self.cli(), 2)
        files[helper] = write(self.root, helper, b"Cli")
        files[info] = write(self.root, info, q.plistlib.dumps(
            {"CFBundleShortVersionString": "test", "CFBundleVersion": "43"}))
        write(self.root, "candidate.json", self.candidate)
        self.assertEqual(self.cli(), 2)

        files[info] = write(self.root, info, b'<?xml version="1.0"?><plist>')
        write(self.root, "candidate.json", self.candidate)
        self.assertEqual(self.cli(), 2)

    def test_broken_metadata_and_links_rejected(self):
        write(self.root, "candidate.json", b'{"schema":1,"schema":1}')
        self.assertEqual(self.cli(), 2)
        for name in ("../other", "/tmp/file", "bad//name", "bad/./name", "a\\b"):
            with self.assertRaises(ValueError):
                q.Archive(self.root).path(name)
        alias = self.root / "symlink"
        alias.symlink_to(self.root / "App")
        with self.assertRaises(ValueError):
            q.Archive(self.root).read("symlink", hashed=False)

    def test_stale_reference_and_missing_evidence(self):
        self.candidate["references"] = dict(pinned=dict(version="1", build="bad"))
        write(self.root, "candidate.json", self.candidate)
        self.assertEqual(self.cli(), 2)
        self.candidate["references"] = dict(stable=dict(version="5.3.1", build="new"))
        write(self.root, "candidate.json", self.candidate)
        self.assertEqual(self.cli("--stable-build", "old"), 2)
        self.assertEqual(self.cli("--stable-build", "new"), 3)

    def test_bootstrap_and_no_pooling(self):
        self.assertEqual(q.paired([8]*20, [10]*20)["tier"], "stretch")
        self.assertEqual(q.paired([9]*20, [10]*20)["tier"], "faster")
        self.assertEqual(q.paired([10]*20, [10]*20)["tier"], "parity")
        self.assertEqual(q.paired([11]*20, [10]*20)["state"], "failed")
        self.assertEqual(q.paired([9, 11]*10, [10]*20)["state"], "unverified")
        for invalid in ([0]*20, [float("nan")]*20, [1]*10):
            with self.assertRaises(ValueError):
                q.paired(invalid, [1]*20)
        with self.assertRaises(ValueError):
            q.orders(21, 421)

    def test_original_slowest_run_and_budget(self):
        row = absolute()
        verdict = q.Verdict()
        q.original(row, verdict)
        self.assertFalse(verdict.failures["T20"])
        row["solid"][-1] = [21]*1500
        row["ack"][3] = 255
        q.original(row, verdict)
        self.assertEqual(len(verdict.failures["T20"]), 2)
        self.assertEqual(verdict.finish()["verdict"], "failed")

    def test_interrupted_pairs_and_bad_capture(self):
        archive = q.Archive(self.root)
        archive.files = {"fixture0":"abc", "fixture1":"def", "capture":"log"}
        timings = q.Timings(archive, q.Verdict())
        case = dict(gate="W01", operation=q.WORK["W01"][0], settings="settings")
        result = costs(case)
        result["blocks"].insert(0, dict(id="excluded", invalidated="capture-fault", record="capture"))
        timings.verify("case", case, result)
        result["blocks"][0]["invalidated"] = "slow"
        with self.assertRaises(ValueError):
            timings.verify("case", case, result)
        result = costs(case)
        result["blocks"][1]["macpoly"]["settings"] = "wrong"
        with self.assertRaises(ValueError):
            timings.verify("case", case, result)
        with self.assertRaises(ValueError):
            timings.verify("case", case, dict(costs(case), overhead=.02))
        with self.assertRaises(ValueError):
            timings.verify("case", case, dict(costs(case), blocks=costs(case)["blocks"][:-1]))
        timings.verify("slower", case, costs(case, 2))
        self.assertTrue(timings.verdict.failures["W01"])

    def test_artist_loss_and_incomplete_attempts(self):
        archive = q.Archive(self.root)
        archive.files = {"fixture0":"a", "fixture1":"b", "pilot":"c"}
        timings = q.Timings(archive, q.Verdict())
        case = dict(gate="W09", operation="prop.new", settings="settings")
        result = costs(case)
        result["blocks"][0]["macpoly"]["losses"] = 1
        timings.verify("artist", case, result)
        self.assertTrue(timings.verdict.failures["W09"])
        result["blocks"][0]["macpoly"]["intervention"] = True
        with self.assertRaises(ValueError):
            timings.verify("artist", case, result)

    def sign(self, user, payload):
        key = self.directory / user
        if not key.exists():
            subprocess.run(["/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(key)], check=True)
            with (self.directory / "trust").open("a") as stream:
                stream.write(user + " " + key.with_suffix(".pub").read_text())
        signed = subprocess.run(["/usr/bin/ssh-keygen", "-Y", "sign", "-n", "macpoly-p16-v1", "-f", str(key)],
                                input=payload, check=True, capture_output=True)
        write(self.root, f"signatures/{user}.sig", signed.stdout)

    def test_approval_tamper_and_quorum(self):
        payload = b"synthetic review"
        self.sign("reviewer", payload)
        args = (q.Archive(self.root), payload, "reviewer", self.directory / "trust")
        self.assertTrue(q.verified_signature(*args))
        with self.assertRaises(ValueError):
            q.verified_signature(args[0], b"changed", *args[2:])
        with args[3].open("a") as stream:
            stream.write("alias " + (self.directory / "reviewer.pub").read_text())
        with self.assertRaises(ValueError):
            q.verified_signature(*args)

    def test_signed_synthetic_protocol_and_case_omission(self):
        # Substitute only a tiny in-memory reference pin. The release CLI has
        # no override. This control exercises the entire mandatory matrix.
        inventory = dict(version="5.3.0", build="02f0899d78e3", platform="darwin", entries={"fixture":{}})
        pin = (inventory["version"], inventory["build"], write(self.root, "inventory", inventory))
        worker = "products/MacPoly.app/Contents/Helpers/macpoly-extension-worker"
        self.candidate["files"][worker] = write(self.root, worker, b"Worker")
        self.candidate["files"]["inventory"] = pin[2]
        self.candidate["files"]["Blender"] = write(self.root, "Blender", b"synthetic reference")
        ref = dict(version=pin[0], build=pin[1], binary="Blender", inventory="inventory")
        self.candidate["references"] = dict(pinned=ref, stable=ref)
        digest = write(self.root, "candidate.json", self.candidate)
        plan = dict(schema=1, candidateSHA256=digest, registered=NOW, cases={},
                    machines={name:machine(name) for name in q.MACHINES},
                    inventory=dict(pinned="mappings", stable="mappings"), previousBinary="prior")
        evidence = dict(schema=1, candidateSHA256=digest, plan="plan.json", files={}, published=NOW,
                        results={}, reviews=[], blockers=[], reports={name:"reports/"+name for name in q.REPORTS})
        files = evidence["files"]
        files["mappings"] = write(self.root, "mappings", {"fixture":dict(gate="Q01", requirement="B01",
                                                                        owner="team", state="mapped", action="test")})
        artifacts = ("observations", "diagnostics", "diff", "candidate", "trace", "reference",
                     "signedObservation", "independentConsumer")
        for name in (*evidence["reports"].values(), *artifacts, "settings", "pilot", "fixture0", "fixture1", "prior", "review", "replay"):
            files[name] = write(self.root, name, name.encode())
        checks = dict.fromkeys(("oracle", "fidelity", "editability", "budget", "outputs", "native", "complete",
                                "undo", "redo", "revision", "errorPath", "reload", "observed", "unassisted",
                                "completed", "signed", "notarized", "offline", "upgrade", "recovery"), True)
        quality = dict(topology=True, equalAttributes=True, positionMM=0, normalDegrees=0, uv=0, markerMM=0,
                       angleDegrees=0, scale=0, skinMM=0, heldOut=True, terminal=True, referenceRMSE=0,
                       referenceQualified=True, rmse=0, regionErrors=[0], ssim=1, silhouette=1, patchError=0,
                       flicker=0, complete=True, noisy=False, iterations=100000)
        for index, (gate, tier, ref, kind, operation) in enumerate(q.expected_matrix()):
            case_id = f"c{index}"
            case = dict(gate=gate, machine=tier, reference=ref, kind=kind, operation=operation, path="test",
                        owner="team", discipline="engineering", fixture="fixture0", settings="settings",
                        parameters={}, product="app")
            plan["cases"][case_id] = case
            if gate in q.Q:
                case["requirement"] = "B"+gate[1:]
            if gate == "Q01":
                case["entry"] = "fixture"
            stats = costs(case) if kind == "timing" else {}
            result = dict(stats, id=case_id, status="complete", checks=checks, errors=0, quality=quality,
                          candidateSHA256=digest, binarySHA256=self.candidate["files"]["App"],
                          caseSHA256=q.sha(q.canonical(case)), fixtureSHA256=files["fixture0"], started=NOW, ended=NOW,
                          referenceSHA256=self.candidate["files"]["Blender"], artifacts={x:x for x in artifacts},
                          machineSHA256=q.sha(q.canonical(plan["machines"][tier])))
            if gate == "T20":
                result["absolute"] = absolute()
            name = f"results/{case_id}.json"
            evidence["results"][case_id] = name
            files[name] = write(self.root, name, result)
        for reviewer in ("release", "independent", "judge1", "judge2", "judge3"):
            role = "visual" if reviewer.startswith("judge") else reviewer
            record = "reviews/" + reviewer
            files[record] = write(self.root, record, reviewer.encode())
            evidence["reviews"].append(dict(principal=reviewer, role=role, approved=True, record=record,
                                            discipline="validation", blind=True, randomized=True,
                                            observed=list(plan["cases"]), defects=[],
                                            replayed={k:"replay" for k in plan["cases"]}))
        files["plan.json"] = write(self.root, "plan.json", plan)
        write(self.root, "evidence.json", evidence)
        args = ("--candidate-sha256", digest, "--stable-build", pin[1], "--plan-sha256", files["plan.json"],
                "--allowed-signers", str(self.directory / "trust"))
        self.assertEqual(self.cli(*args), 2)
        with patch.object(q, "PINNED", pin):
            self.assertEqual(self.cli(*args), 3)
            for reviewer in evidence["reviews"]:
                self.sign(reviewer["principal"], q.canonical(evidence))
            self.assertEqual(self.cli(*args), 0)
            evidence["results"].pop("c0")
            write(self.root, "evidence.json", evidence)
            self.assertEqual(self.cli(*args), 2)  # stale signatures
            for reviewer in evidence["reviews"]:
                self.sign(reviewer["principal"], q.canonical(evidence))
            self.assertEqual(self.cli(*args), 3)
            evidence["blockers"] = [dict(id="data-loss", status="open")]
            write(self.root, "evidence.json", evidence)
            for reviewer in evidence["reviews"]:
                self.sign(reviewer["principal"], q.canonical(evidence))
            self.assertEqual(self.cli(*args), 1)


if __name__ == "__main__":
    unittest.main()
