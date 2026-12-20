"""Reconcile Blender 5.3.1 with the frozen P00 reference. This never awards coverage."""
import argparse
from collections import Counter
import json
from pathlib import Path

import catalogue


FIXTURE = catalogue.FIXTURES / "stable-5.3.1.json"
KINDS = ("added", "removed", "changed")
PENDING = dict.fromkeys(("positive", "negative", "roundTrip", "timing", "editorWalk", "artist"), "pending")


def reconcile(before, after, fixture, diff):
    if (fixture["schema"], fixture["state"], fixture["review"]) != (1, "unverified", "pending"):
        raise ValueError("stable inventory is pending verification")
    changes = {key: kind for kind in KINDS for key in diff[kind]}
    if changes.keys() != fixture["rows"].keys():
        raise ValueError(f"unmapped or stale IDs: {changes.keys() ^ fixture['rows'].keys()}")
    tests = catalogue.assignments()

    def owner(test):
        item = tests[test]
        return dict(test=test, requirement=item["requirement"], phase=item["phase"],
                    testOwner=item["testOwner"], dataOwner=catalogue.data_owner(test))

    rows = {}
    for key, kind in sorted(changes.items()):
        row = fixture["rows"][key]
        evidence = dict(workflow=row["workflow"], change=kind,
                        before=before["entries"].get(key), after=after["entries"].get(key))
        # Boolean defaults and integer indices must retain distinct types.
        if catalogue.canonical(row) != catalogue.canonical(evidence):
            raise ValueError(f"reference evidence differs for {key}")
        flow = fixture["workflows"][row["workflow"]]
        if set(flow) != {"primary", "related", "task"} or not flow["task"].strip():
            raise ValueError(f"incomplete workflow for {key}")
        rows[key] = dict(**evidence, **owner(flow["primary"]), related=owner(flow["related"]),
                         task=flow["task"], state="unverified", review=PENDING)
    return rows


def generate(baseline, current, repeat, saved_diff=None):
    if current.samefile(repeat) or current.read_bytes() != repeat.read_bytes():
        raise ValueError("expected two distinct, byte-identical clean captures")
    before, after = catalogue.load(baseline), catalogue.load(current)
    lock, fixture = catalogue.load(catalogue.FIXTURES / "lock.json"), catalogue.load(FIXTURE)
    for capture, pin in ((before, lock), (after, fixture)):
        if ([capture["version"], capture["build"], catalogue.digest(capture)] !=
                [pin["version"], pin["build"], pin["reference"]]):
            raise ValueError("reference identity or content drift")
    diff = catalogue.delta(before, after)
    if saved_diff and catalogue.canonical(diff) != catalogue.canonical(catalogue.load(saved_diff)):
        raise ValueError("saved diff does not match captures")
    rows = reconcile(before, after, fixture, diff)
    review = dict(schema=1, baseline=lock["reference"], reference=fixture["reference"],
                  release=fixture["release"], fixture=catalogue.digest(fixture), diff=diff, rows=rows)
    summary = dict(schema=1, before=diff["before"], after=diff["after"],
                   counts={k: len(diff[k]) for k in KINDS}, phases=Counter(r["phase"] for r in rows.values()),
                   review=catalogue.digest(review), pending=len(rows), unverified=len(rows),
                   checksRun=0, qualified=0)
    return {"review.json": review, "summary.json": summary}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path, help="P00 reference.json")
    parser.add_argument("current", type=Path, help="first clean 5.3.1 reference.json")
    parser.add_argument("repeat", type=Path, help="second clean 5.3.1 reference.json")
    parser.add_argument("--diff", type=Path, help="also check archived catalogue.py diff output")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--out", type=Path, help="new directory")
    mode.add_argument("--verify", type=Path, help="existing evidence directory")
    args = parser.parse_args()
    try:
        files = generate(args.baseline, args.current, args.repeat, args.diff)
        if args.out:
            args.out.mkdir(parents=True, exist_ok=False)
        for name, obj in files.items():
            raw = catalogue.canonical(obj) + b"\n"
            if args.out:
                with (args.out / name).open("xb") as stream:
                    stream.write(raw)
            elif (args.verify / name).read_bytes() != raw:
                raise ValueError(f"stale or altered {name}")
    except (KeyError, ValueError, TypeError, OSError) as exc:
        parser.error(str(exc))
    print(json.dumps(files["summary.json"], sort_keys=True))


if __name__ == "__main__":
    main()
