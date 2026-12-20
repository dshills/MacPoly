"""Offline, standard-library verifier for P00 comparison campaigns."""
import argparse
import csv
from collections import defaultdict
from hashlib import sha256
import json
from math import ceil, isfinite
from pathlib import Path
from random import Random
from statistics import median
import sys
import re
from datetime import datetime

REFERENCES = {
    '5.3.0': ('02f0899d78e3', '53c8e8266f4e3f619a7c3e87c3a8d34a846339d50f55ebe193cf9ad3528153da'),
    '5.3.1': ('6dba84d904e6', '47a95ae9ad5373e1726a5e78f95e59ce4d6f0b7dcdca5e22f3944fb596ea7b32'),
}
PINNED = '5.3.0'
VERSION = 1
SEED = 421
PRODUCTS = ('macpoly', 'blender')
GRID = tuple(f'{size}{op}' for size in (32, 128) for op in ('MIRROR', 'ARRAY', 'SUBSURF'))
CASES = {'grid': GRID, 'control': ('texture-copy',)}
TRIALS = 9
VERDICTS = {'pass': 0, 'fail': 1, 'invalid': 2, 'unverified': 3}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def canonical(value):
    return json.dumps(value, sort_keys=True, allow_nan=False, separators=(',', ':'))


def digest(value):
    return sha256(canonical(value).encode()).hexdigest()


def file_hash(path):
    h = sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def orders(count):
    require(type(count) is int and 2 <= count <= 1000 and count % 2 == 0,
            'need an even number of paired blocks between 2 and 1000')
    order = [list(PRODUCTS), list(reversed(PRODUCTS))] * (count // 2)
    Random(SEED).shuffle(order)
    return order


def stats(values):
    ordered = sorted(values)
    return dict(median=median(values), max=ordered[-1],
                **{f'p{p}': ordered[ceil(len(values)*p/100)-1] for p in (50, 95, 99)})


def decision(ratios):
    rng = Random(SEED)
    estimates = sorted(median(rng.choices(ratios, k=len(ratios))) for _ in range(10000))
    lower, upper = estimates[499], estimates[9499]
    outcome = 'unverified'
    if len(ratios) >= 20:
        if lower > 1:
            outcome = 'fail'
        elif upper <= 1:
            outcome = 'pass'
    tier = None
    if outcome == 'pass':
        tier = 'stretch' if upper <= .8 else 'faster' if upper <= .9 else 'parity'
    return dict(ratio=median(ratios), lower=lower, upper=upper, timing=outcome, tier=tier)


def read_json(raw):
    def unique(items):
        result = {}
        for k, v in items:
            require(k not in result, f'duplicate key {k}')
            result[k] = v
        return result
    value = json.loads(raw, object_pairs_hook=unique)
    canonical(value)  # Reject non-finite numbers, including overflow.
    return value


def result_shape(case):
    n = int(case[:2] if case.startswith('32') else case[:3])
    if case.endswith('MIRROR'):
        return [2*(n+1)**2, 2*n*n, -3, 0, -1, 3, 0, 1]
    if case.endswith('ARRAY'):
        return [4*(n+1)**2, 4*n*n, 1, 0, -1, 12, 0, 1]
    return [(2*n+1)**2, 4*n*n, 1, 0, -1, 3, 0, 1]


def valid_hash(value):
    return isinstance(value, str) and re.fullmatch('[a-f0-9]{64}', value) is not None


def check_reference(product, reference=PINNED):
    build, binary = REFERENCES[reference]
    require(product == dict(version='Blender ' + reference, build=build, sha256=binary),
            'reference changed')


def validate(manifest, events, reference=PINNED):
    require(set(manifest) == set('schema created commit dirty profile fault cases products machine '
                                'fixture tools orders seed trials blocks unit metric'.split()), 'manifest fields')
    datetime.fromisoformat(manifest['created'])
    require(re.fullmatch('[a-f0-9]{40,64}', manifest['commit']) and type(manifest['dirty']) is bool,
            'invalid source revision')
    require(set(manifest['tools']) == {'campaign.py', 'verify.py'} and
            all(map(valid_hash, manifest['tools'].values())), 'missing tool identity')
    require(manifest['schema'] == VERSION, 'unknown schema')
    profile = manifest['profile']
    cases = CASES[profile]
    require(manifest['seed'] == SEED and manifest['orders'] == orders(manifest['blocks']),
            'order or seed differs from specification')
    require(manifest['trials'] == TRIALS and manifest['cases'] == list(cases),
            'wrong comparison matrix')
    require(manifest['unit'] == 'ms' and manifest['metric'] == 'duration',
            'invalid units or statistic')
    require(manifest['products'].keys() == set(PRODUCTS), 'missing product')
    for p in PRODUCTS:
        require(manifest['products'][p]['version'], 'missing version')
        require(valid_hash(manifest['products'][p]['sha256']), 'bad product digest')
    if profile == 'grid':
        blender = manifest['products']['blender']
        check_reference(blender, reference)
        require(manifest['fault'] is None, 'fault injection only allowed for controls')
        mac = manifest['products']['macpoly']
        require(mac['executableDigestsSHA256']['cli'] == mac['executableDigestsSHA256']['helper']
                == mac['sha256'] and valid_hash(mac['executableDigestsSHA256']['app'])
                and valid_hash(mac['library']) and valid_hash(mac['probe']), 'mixed product identities')
    else:
        require(manifest['fault'] in (None, 'cache', 'texture', 'delay'), 'unrecognized control')
    inputs = manifest['fixture']['inputs']
    expected_inputs = {'texture'} if profile == 'control' else {'recipes', 'cpp', 'blender', 'driver'}
    require(set(inputs) == expected_inputs and all(map(valid_hash, inputs.values())), 'fixture inputs')
    for key in ('chip', 'memoryBytes', 'osBuild', 'architecture', 'configuration'):
        require(manifest['machine'][key], 'missing machine metadata')
    require(manifest['machine']['configuration'] == 'Release', 'wrong configuration')
    require(manifest['fixture']['sha256'] == digest(manifest['fixture']['inputs']),
            'inconsistent fixture')
    identity = digest(manifest)
    sequence = ((i, product, case, trial) for i, order in enumerate(manifest['orders'])
                for product in order for case in cases for trial in range(TRIALS))
    costs = defaultdict(list)
    errors = set()
    observations = {}
    process = -1
    for e in events:
        start = e['process_start_ns']
        require(type(start) is int and start >= 0, 'invalid process timestamp')
        if e['case'] == cases[0] and e['trial'] == 0:
            require(start > process, 'reused or unordered process block')
            process = start
        require(start == process, 'mixed process samples')
        tag = (e['block'], e['product'], e['case'], e['trial'])
        require(tag == next(sequence, None), f'missing, duplicated or reordered event {tag}')
        block, product, case, trial = tag
        require(e['manifest'] == identity, 'mixed campaigns or changed manifest')
        require(e['status'] == 'complete', 'incomplete sample')
        dt = e['duration_ms']
        require(type(dt) in (int, float) and isfinite(dt) and dt > 0, 'invalid duration')
        require(type(e['cache_hit']) is bool, 'missing cache state')
        if e['cache_hit']:
            errors.add(f'{case}: cached result')
        if profile == 'control':
            expected = manifest['fixture']['inputs']['texture']
            if e['output'] != expected:
                errors.add(f'{case}: missing or changed texture')
        else:
            if e['shape'] != result_shape(case):
                errors.add(f'{case}: incorrect mesh size or bounds')
            if trial == TRIALS-1:
                require(valid_hash(e['output']),
                        'missing coordinate digest')
                prior = observations.setdefault(case, e['output'])
                if e['output'] != prior:
                    errors.add(f'{case}: vertex positions differ')
        costs[case, block, product].append(dt)
    if next(sequence, None) is not None:
        return dict(status='unverified', reason='missing samples')
    report = {}
    for case in cases:
        if any(err.startswith(case + ':') for err in errors):
            report[case] = dict(timing='unverified', reason='output or work mismatch')
            continue
        pairs = [[costs[case, b, p] for p in PRODUCTS] for b in range(manifest['blocks'])]
        ratios = [median(mac) / median(bl) for mac, bl in pairs]
        metrics = decision(ratios)
        metrics['block_ratios'] = ratios
        for index, name in enumerate(PRODUCTS):
            metrics[name + '_ms'] = stats([v for pair in pairs for v in pair[index]])
        report[case] = metrics
    failed = errors or any(x['timing'] == 'fail' for x in report.values())
    unknown = any(x['timing'] == 'unverified' for x in report.values())
    status = 'fail' if failed else 'unverified' if unknown else 'pass'
    return dict(status=status, profile=profile, cases=report, errors=sorted(errors),
                scope='diagnostic only', workflow_qualification='unverified')


def corroborate_grid(out, manifest, raw, events, reference):
    """Bind each reported cost and coordinate digest to the native process output."""
    samples = iter(events)
    known = {}
    for block, order in enumerate(manifest['orders']):
        for product in order:
            root = out / f'block-{block:03d}' / product
            if product == 'blender':
                require(read_json((root / 'reference.json').read_text()) ==
                        dict(version=reference, build=REFERENCES[reference][0]), 'wrong consumer process')
            with (root / 'samples.csv').open(newline='') as stream:
                for row in csv.reader(stream, strict=True):
                    event = next(samples, None)
                    require(event is not None and len(row) == 12, 'incomplete native sample')
                    case = row[0] + row[1]
                    require(case in GRID and (block, product, case, int(row[2])) ==
                            (event['block'], event['product'], event['case'], event['trial']),
                            'event disagrees with sample order')
                    require(float(row[3]) == event['duration_ms'] and
                            list(map(float, row[4:])) == event['shape'], 'event disagrees with native measurement')
                    output = None
                    if event['trial'] == TRIALS - 1:
                        mesh = root / (case + '.xyz')
                        key = raw[mesh.relative_to(out).as_posix()], result_shape(case)[0]
                        if key not in known:
                            points = []
                            with mesh.open() as src:
                                for line in src:
                                    xyz = line.split()
                                    require(len(xyz) == 3 and len(points) < key[1], 'invalid coordinate record')
                                    points.append([round(float(v) * 100000) for v in xyz])
                            require(len(points) == key[1], 'missing coordinate records')
                            known[key] = digest(sorted(points))
                        output = known[key]
                    require(event['output'] == output, 'event disagrees with measured coordinates')
                    yield event
    require(next(samples, None) is None, 'extra events without native samples')


def verify(out, reference=PINNED):
    manifest = read_json((out / 'manifest.json').read_text())
    index = read_json((out / 'index.json').read_text())
    require(index['manifest'] == digest(manifest), 'manifest changed')
    require(index['events'] == file_hash(out / 'events.jsonl'), 'event file changed')
    if manifest['profile'] == 'grid':
        expected = set()
        for i in range(manifest['blocks']):
            for product in PRODUCTS:
                prefix = f'block-{i:03d}/{product}/'
                expected.add(prefix + 'samples.csv')
                expected.update(prefix + case + '.xyz' for case in GRID)
                if product == 'blender':
                    expected.add(prefix + 'reference.json')
        require(set(index['raw']) == expected, 'incomplete raw evidence index')
        for name in expected:
            require(file_hash(out / name) == index['raw'][name], f'changed raw data: {name}')
    with (out / 'events.jsonl').open() as stream:
        events = (read_json(line) for line in stream)
        if manifest['profile'] == 'grid':
            events = corroborate_grid(out, manifest, index['raw'], events, reference)
        return validate(manifest, events, reference)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('campaign', type=Path)
    parser.add_argument('--reference', choices=REFERENCES, default=PINNED)
    parser.add_argument('--expect-manifest', help='digest from the archived preregistration')
    args = parser.parse_args()
    try:
        if args.expect_manifest:
            require(digest(read_json((args.campaign / 'manifest.json').read_text())) ==
                    args.expect_manifest, 'wrong preregistration')
        result = verify(args.campaign, args.reference)
    except FileNotFoundError as err:
        result = dict(status='unverified', reason=f'missing evidence: {err.filename}')
    except (KeyError, IndexError, TypeError, ValueError, OSError, OverflowError, csv.Error) as err:
        result = dict(status='invalid', reason=str(err))
    print(json.dumps(result, indent=2, allow_nan=False))
    return VERDICTS[result['status']]


if __name__ == '__main__':
    sys.exit(main())
