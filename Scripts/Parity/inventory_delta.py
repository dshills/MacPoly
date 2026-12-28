"""Evidence-linked candidate review relative to the frozen P00 catalogue."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import sys

import catalogue


ROOT = catalogue.ROOT
FIXTURE = catalogue.FIXTURES / "p15"
BASE = catalogue.FIXTURES / "lock.json"
COLUMNS = ("test", "action", "remaining", "source", "check")
STATES = {"candidate", "gap", "unreviewed"}
# The pinned P15 review predates the second testPressure… method. Resolve only
# that historical locator to the original test and still require a unique hit.
CHECK_LOCATORS = {
    "Tests/PolyMetalTests/DrawingRendererTests.swift#testPressure":
        "func testPressureOcclusionAndTrackedMatte()",
}


def read_review(path=FIXTURE / "review.json"):
    data = catalogue.load(path)
    if data["schema"] != 1 or tuple(data["columns"]) != COLUMNS:
        raise ValueError("unsupported review schema")
    if not isinstance(data["rows"], dict) or not data["rows"]:
        raise ValueError("review requires explicit stable IDs")
    return data


def anchor(spec, role, cache):
    if not isinstance(spec, str) or spec.count("#") != 1:
        raise ValueError(f"invalid {role} locator")
    path, needle = spec.split("#")
    if role == "source":
        path = catalogue.current_source(path)
    elif role == "check":
        needle = CHECK_LOCATORS.get(spec, needle)
    parts = Path(path).parts
    roots = ("Sources",) if role == "source" else ("Tests", "Scripts", "docs")
    if not needle.strip() or not parts or parts[0] not in roots or ".." in parts:
        raise ValueError(f"bad {role} path or anchor {spec}")
    file = ROOT / path
    if file.resolve() != file or not file.is_file():
        raise ValueError(f"missing or indirect file {path}")
    if path not in cache:
        raw = file.read_bytes()
        cache[path] = hashlib.sha256(raw).hexdigest(), raw.decode().splitlines()
    sha, lines = cache[path]
    matches = [(i, line.strip()) for i, line in enumerate(lines, 1) if needle in line]
    if len(matches) != 1:
        raise ValueError(f"expected one literal match, found {len(matches)} for {spec}")
    number, text = matches[0]
    kind = {"Sources": "implementation", "Tests": "test", "Scripts": "probe", "docs": "scope"}[parts[0]]
    return dict(kind=kind, path=path, line=number, text=text, sha256=sha,
                contextStart=max(1, number - 2), context=lines[max(0, number - 3):number + 2])


def proposal(key, fields, cat, cache):
    if key not in cat["rows"] or not isinstance(fields, list) or len(fields) != len(COLUMNS):
        raise ValueError(f"unknown ID or malformed row {key}")
    test, action, remaining, source, check = fields
    if not isinstance(test, str) or test not in cat["tests"]:
        raise ValueError(f"unknown test for {key}")
    if not isinstance(remaining, str) or not remaining.strip():
        raise ValueError(f"missing boundary for {key}")
    if action is not None and (not isinstance(action, str) or not action.strip()):
        raise ValueError(f"empty action for {key}")
    state = "candidate" if action else "gap"
    assignment = cat["tests"][test]
    evidence = [anchor(source, "source", cache), anchor(check, "check", cache)]
    record = dict(state=state, action=action, constraints=remaining, test=test,
                  requirement=assignment["requirement"], phase=assignment["phase"],
                  testOwner=assignment["testOwner"], dataOwner=catalogue.data_owner(test),
                  evidence=evidence[0]["path"])
    return record, evidence


def reconcile(ref, cat, review):
    cache, changes = {}, {}
    rows = dict(cat["rows"])
    transitions, reviewed, phases = Counter(), Counter(), Counter()
    checks, kinds = Counter(), Counter()
    missing = {key for key, value in rows.items() if value["state"] != "unreviewed"} - review["rows"].keys()
    if missing:
        raise ValueError(f"previously reviewed IDs missing from overlay: {sorted(missing)}")
    for key, fields in sorted(review["rows"].items()):
        new, evidence = proposal(key, fields, cat, cache)
        old = rows[key]
        reviewed[new["state"]] += 1
        checks[evidence[1]["kind"]] += 1
        kinds[key.split(":", 1)[0]] += 1
        phases[new["phase"]] += 1
        transitions[old["state"] + "->" + new["state"]] += 1
        changes[key] = dict(before=old, after=new, reference=ref["entries"][key], evidence=evidence)
        rows[key] = new
    states = Counter(row["state"] for row in rows.values())
    if set(states) - STATES or rows.keys() != ref["entries"].keys():
        raise ValueError("inventory scope or state changed")
    unreviewed = {key: row for key, row in rows.items() if row["state"] == "unreviewed"}
    delta = dict(schema=1, reference=cat["reference"], baseline=catalogue.digest(cat),
                 review=catalogue.digest(review), rows=changes)
    inventory = dict(schema=1, reference=cat["reference"], tests=cat["tests"], rows=rows)
    summary = dict(schema=1, reference=cat["reference"], baseline=delta["baseline"],
                   version=ref["version"], build=ref["build"], review=delta["review"],
                   inventory=catalogue.digest(inventory), delta=catalogue.digest(delta),
                   total=len(rows), reviewed=len(changes), untouched=len(rows) - len(changes),
                   reviewedByPhase=phases, reviewedByState=reviewed, transitions=transitions,
                   unreviewedByKind=Counter(key.split(":", 1)[0] for key in unreviewed),
                   unreviewedByTest=Counter(row["test"] for row in unreviewed.values()),
                   states=states, reviewedByKind=kinds, relatedEvidence=checks, qualified=0, checksRun=0)
    return {"summary.json": summary, "inventory.json": inventory, "delta.json": delta}


def overlay(review, followup):
    """Revisit only explicitly recorded gaps. Never expand credit by family."""
    for key, fields in followup["rows"].items():
        previous = review["rows"].get(key)
        if (not previous or previous[1] is not None or not isinstance(fields, list)
                or len(fields) != len(COLUMNS) or not fields[1] or fields[0] != previous[0]):
            raise ValueError(f"expected an existing gap and a candidate for the same assignment: {key}")
    return {**review, "rows": {**review["rows"], **followup["rows"]}}


def modeling_group(name="modeling"):
    data = read_review(catalogue.FIXTURES / f"{name}.json")
    if catalogue.digest(data) != (catalogue.FIXTURES / f"{name}.sha256").read_text().strip():
        raise ValueError(f"{name} review changed, reconcile IDs and anchors before re-pinning")
    return data


def extend_modeling(review, group, cat, *, include_nodes=False):
    """Only accept first reviews. Never credit neighboring options or sockets."""
    prefixes = ("operator:mesh.", "node:GeometryNode") if include_nodes else ("operator:mesh.",)
    for key, fields in group["rows"].items():
        prior = cat["rows"].get(key)
        if (not key.startswith(prefixes) or key in review["rows"] or not prior
                or prior["state"] != "unreviewed"):
            raise ValueError(f"expected a new, unreviewed modeling ID: {key}")
        if (not isinstance(fields, list) or len(fields) != len(COLUMNS) or fields[0] != prior["test"]
                or not isinstance(fields[4], str) or not fields[4].startswith("Tests/")):
            raise ValueError(f"retain P00 assignment and supply a native test for {key}")
    return {**review, "rows": {**review["rows"], **group["rows"]}}


def generate(baseline, *, followup=False, modeling=False, editing=False):
    ref = catalogue.load(baseline / "reference.json")
    cat = catalogue.load(baseline / "catalogue.json")
    catalogue.verify(ref, cat, catalogue.load(BASE), catalogue.load(catalogue.FIXTURES / "review.json"))
    review = read_review()
    if catalogue.digest(review) != (FIXTURE / "review.sha256").read_text().strip():
        raise ValueError("candidate review changed, reconcile IDs and anchors before re-pinning")
    if followup:
        review = overlay(review, read_review(catalogue.FIXTURES / "followup.json"))
    if modeling:
        group = modeling_group()
        if followup:
            group = overlay(group, read_review(catalogue.FIXTURES / "modeling_followup.json"))
        review = extend_modeling(review, group, cat)
    if editing:
        review = extend_modeling(review, modeling_group("editing"), cat, include_nodes=True)
    return reconcile(ref, cat, review)


def publish(files, out):
    out.mkdir(parents=True, exist_ok=False)
    for name, obj in files.items():
        with (out / name).open("xb") as stream:
            stream.write(catalogue.canonical(obj) + b"\n")


def verify(files, directory):
    for name, obj in files.items():
        if catalogue.canonical(obj) + b"\n" != (directory / name).read_bytes():
            raise ValueError(f"stale or altered {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path, help="verified P00 reference.json and catalogue.json directory")
    parser.add_argument("--followup", action="store_true", help="Include candidate routes added after P16")
    parser.add_argument("--modeling", action="store_true", help="Add independently reviewed mesh operators")
    parser.add_argument("--editing", action="store_true", help="Add selection and Geometry Nodes reviews")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--out", type=Path, help="new evidence directory")
    mode.add_argument("--verify", type=Path, help="recompute against this tree and compare")
    args = parser.parse_args()
    files = generate(args.baseline, followup=args.followup, modeling=args.modeling, editing=args.editing)
    if args.out:
        publish(files, args.out)
    else:
        verify(files, args.verify)
    print(json.dumps(files["summary.json"], sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError) as exc:
        sys.exit(f"inventory delta: {exc}")
