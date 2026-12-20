"""Record P00 controls or isolated W01 diagnostic grid pairs. See docs/PARITY.md."""
import argparse
import csv
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile
from time import perf_counter_ns

from verify import (PINNED, REFERENCES, check_reference, CASES, SEED, TRIALS, VERSION, canonical, digest, file_hash,
                    orders, require, verify, result_shape)

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
COMPARE = HERE.parent / 'Comparison'
PRODUCTS = ROOT / '.build/DerivedData/Build/Products/Release'
RECIPES = ROOT / 'Fixtures/Parity/Recipes/v1.json'
BLENDER = Path(os.getenv('BLENDER', '/Applications/Blender.app/Contents/MacOS/Blender'))
TEXTURE, = (ROOT / 'Examples/Windmill.macpoly/images').glob('*.png')


def command(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True).strip()


def machine():
    return dict(chip=command('sysctl', '-n', 'machdep.cpu.brand_string'),
                memoryBytes=int(command('sysctl', '-n', 'hw.memsize')),
                architecture=platform.machine(), osBuild=command('sw_vers', '-buildVersion'),
                osVersion=platform.mac_ver()[0], configuration='Release',
                xcode=command('xcodebuild', '-version'), sdk=command('xcrun', '--show-sdk-version'),
                power=command('pmset', '-g', 'batt').splitlines()[0],
                capture='headless monotonic clock', display=None)


def identity(out, reference):
    sys.path.insert(0, str(HERE.parent))
    from build_identity import product_identity
    product = product_identity(PRODUCTS)
    lines = command(str(BLENDER), '--version').splitlines()
    build = next(line.split(':', 1)[1].strip() for line in lines if 'build hash:' in line)
    reference_product = dict(version=lines[0], build=build, sha256=file_hash(BLENDER))
    check_reference(reference_product, reference)
    return dict(macpoly=dict(version=product['productVersion'], sha256=file_hash(PRODUCTS / 'macpoly'),
                             library=file_hash(PRODUCTS / 'libPolyGeometry.a'),
                             probe=file_hash(out / 'modifiers'), **product),
                blender=reference_product)


def manifest(out, blocks, profile, fault, host, reference=PINNED):
    if profile == 'grid':
        inputs = dict(recipes=file_hash(RECIPES),
                      cpp=file_hash(COMPARE / 'modifiers.cpp'),
                      blender=file_hash(COMPARE / 'blender.py'),
                      driver=file_hash(HERE / 'grid_blender.py'))
        products = identity(out, reference)
    else:
        inputs = dict(texture=file_hash(TEXTURE))
        products = {p: dict(version='replay-1', sha256=file_hash(Path(__file__)))
                    for p in ('macpoly', 'blender')}
    return dict(schema=VERSION, profile=profile, fault=fault, blocks=blocks,
                created=datetime.now(timezone.utc).isoformat(), orders=orders(blocks),
                seed=SEED, cases=list(CASES[profile]), trials=TRIALS, unit='ms',
                commit=command('git', 'rev-parse', 'HEAD'),
                dirty=bool(command('git', 'status', '--porcelain')),
                tools={name: file_hash(HERE / name) for name in ('campaign.py', 'verify.py')},
                metric='duration', machine=host, products=products,
                fixture=dict(inputs=inputs, sha256=digest(inputs)))


def coordinates(path, count):
    # Grids in this profile have binary-exact coordinates, independent of vertex order.
    points = []
    with path.open() as stream:
        for line in stream:
            point = tuple(round(float(x) * 100000) for x in line.split())
            require(len(point) == 3, 'bad vertex')
            points.append(point)
    require(len(points) == count, 'bad coordinate count')
    return digest(sorted(points))


def grid_events(product, run, directory):
    directory.mkdir()
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(('BLENDER_', 'PYTHON')) and k != 'OCIO'}
    with tempfile.TemporaryDirectory(dir=directory) as prefs:
        env.update(HOME=prefs, TMPDIR=prefs, BLENDER_USER_RESOURCES=prefs)
        if product == 'macpoly':
            with (directory / 'samples.csv').open('x') as csvfile:
                subprocess.run([directory.parents[1] / 'modifiers', directory], stdout=csvfile,
                               check=True, cwd=directory, env=env)
        else:
            with (directory / 'blender.log').open('x') as log:
                subprocess.run([BLENDER, '-b', '--factory-startup', '--disable-autoexec',
                                '--python-exit-code', '1', '--python', HERE / 'grid_blender.py',
                                '--', directory], stdout=log, stderr=subprocess.STDOUT,
                               check=True, cwd=directory, env=env)
            observed = json.loads((directory / 'reference.json').read_text())
            require(observed['build'] == run['products'][product]['build'], 'reference changed')
    with (directory / 'samples.csv').open() as stream:
        for n, op, trial, ms, *shape in csv.reader(stream):
            case = n + op
            require(case in CASES['grid'], 'unexpected modifier')
            trial = int(trial)
            output = None
            if trial == TRIALS - 1:
                output = coordinates(directory / (case + '.xyz'), result_shape(case)[0])
            yield dict(case=case, trial=trial, duration_ms=float(ms), output=output,
                       cache_hit=False, shape=list(map(float, shape)))


def control_events(product, run, block):
    # Deterministic paired trace replay, not a measurement of either application.
    texture = file_hash(TEXTURE)
    for trial in range(TRIALS):
        fault = run['fault'] if product == 'macpoly' else None
        cost = 1 + ((block + trial) % 7) / 10
        yield dict(case='texture-copy', trial=trial,
                   output=None if fault == 'texture' else texture,
                   cache_hit=fault == 'cache', duration_ms=cost + (2 if fault == 'delay' else 0))


def write_events(out, run, reference=PINNED):
    manifest_id = digest(run)
    (out / 'manifest.json').write_text(canonical(run) + '\n')
    print(out, manifest_id, flush=True)
    events = out / 'events.jsonl'
    with events.open('x') as stream:
        for block, order in enumerate(run['orders']):
            for product in order:
                begin = perf_counter_ns()
                directory = out / f'block-{block:03d}' / product
                if run['profile'] == 'grid':
                    directory.parent.mkdir(exist_ok=True)
                    rows = grid_events(product, run, directory)
                else:
                    rows = control_events(product, run, block)
                for row in rows:
                    row.update(block=block, product=product, manifest=manifest_id,
                               status='complete', process_start_ns=begin)
                    stream.write(canonical(row) + '\n')
                stream.flush()
    raw = {str(p.relative_to(out)): file_hash(p) for p in out.glob('block-*/*/*')
           if p.suffix in ('.xyz', '.csv', '.json')}
    (out / 'index.json').write_text(canonical(dict(manifest=manifest_id, events=file_hash(events), raw=raw)))
    report = verify(out, reference)
    (out / 'verdict.json').write_text(json.dumps(report, indent=2) + '\n')
    print(report['status'], report.get('errors', []), flush=True)
    return report


def controls(out):
    host = dict(chip='synthetic', memoryBytes=1, osBuild='replay', architecture='none',
                configuration='Release')
    for name, fault, expected in [('a', None, 'pass'), ('b', None, 'pass'),
                                  ('delay', 'delay', 'fail'), ('texture', 'texture', 'fail'),
                                  ('cache', 'cache', 'fail')]:
        d = out / name
        d.mkdir()
        result = write_events(d, manifest(d, 20, 'control', fault, host))
        require(result['status'] == expected, f'control {name} produced {result}')
        if name == 'a':
            baseline = result
        if name == 'b':
            require(result == baseline, 'identical controls disagree')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('profile', choices=['controls', 'grid'])
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--blocks', type=int, default=20)
    parser.add_argument('--reference', choices=REFERENCES, default=PINNED)
    args = parser.parse_args()
    out = args.output.resolve()
    orders(args.blocks)
    out.mkdir(parents=True, exist_ok=False)
    if args.profile == 'controls':
        controls(out)
        return
    subprocess.run(['clang++', '-O3', '-std=c++20', '-I', ROOT / 'Sources/PolyGeometry/include',
                    COMPARE / 'modifiers.cpp', PRODUCTS / 'libPolyGeometry.a',
                    '-o', out / 'modifiers'], check=True)
    run = manifest(out, args.blocks, 'grid', None, machine(), args.reference)
    write_events(out, run, args.reference)
    print('Capture complete. Run verify.py separately for the diagnostic verdict.')


if __name__ == '__main__':
    main()
