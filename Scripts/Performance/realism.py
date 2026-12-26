#!/usr/bin/env python3
"""Build two fixed real-world scenes, render them in MacPoly and compare like settings."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'Scripts/examples'))
from core import Scene
from scenes import Atelier, RuinedChapel


def probe(binary, module, name, out, options):
    scene = Scene(name)
    module.build(scene)
    scene.denoise = True
    tag = out / name
    tag.mkdir(parents=True, exist_ok=True)
    result = {}
    with subprocess.Popen([str(binary), 'mcp', '--all-tools'], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True) as process:
        index = 0
        def call(tool, args):
            nonlocal index
            index += 1
            cmd = dict(jsonrpc='2.0', id=index, method='tools/call', params=dict(name=tool, arguments=args))
            if tool == 'initialize':
                cmd.update(method=tool, params=dict(protocolVersion='2025-03-26', capabilities={},
                                                    clientInfo=dict(name='MacPolyRealism', version='1')))
            start = time.perf_counter()
            process.stdin.write(json.dumps(cmd) + '\n')
            process.stdin.flush()
            while line := process.stdout.readline():
                reply = json.loads(line)
                if reply.get('id') != index:
                    continue
                if 'error' in reply or reply['result'].get('isError'):
                    raise RuntimeError(f'{tool}: {str(reply)[:500]}')
                return time.perf_counter() - start
            raise RuntimeError(f'MacPoly exited during {tool}')

        call('initialize', {})
        for request in scene.calls:
            call(*request)
        w = options.width
        h = round(w * scene.height / scene.width)
        result.update(width=w, height=h, camera=scene.camera, spp=options.spp, bounces=scene.bounces)
        for state in ['plain', 'realistic']:
            if state == 'realistic':
                if options.plain_only:
                    break
                result['setupSeconds'] = call('make_realistic', {})
            call('scene_save', {'path': str(tag / (state + '.macpoly'))})
            image = tag / (state + '.png')
            with open(ROOT / '.build/gpu.lock', 'a') as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                timings = [call(*scene._render(image, w, h, options.spp)) for _ in range(options.runs + 1)]
            result[state] = dict(first=timings[0], runs=timings[1:], median=statistics.median(timings[1:]))
            if not image.exists():
                raise RuntimeError(f'No image at {image}')
            if options.reference:
                reference = json.loads((options.reference / 'timings.json').read_text())[name]
                for key in ['width', 'height', 'camera', 'spp', 'bounces']:
                    if result[key] != reference[key]:
                        raise ValueError(f'{name} reference uses different {key}')
                prior = options.reference / name / image.name
                metrics = subprocess.check_output([str(options.compare), str(prior), str(image),
                                                   str(tag / (state + '-detail.png'))], text=True)
                result[state]['comparison'] = json.loads(metrics)
        process.stdin.close()
        if process.wait(timeout=60):
            raise RuntimeError('MacPoly exited with an error')
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', type=Path, default=Path(os.environ.get('MACPOLY_BIN', 'macpoly')))
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--scene', choices=['Atelier', 'RuinedChapel'])
    parser.add_argument('--runs', type=int, default=3)
    parser.add_argument('--width', type=int, default=1152)
    parser.add_argument('--spp', type=int, default=24)
    parser.add_argument('--plain-only', action='store_true')
    parser.add_argument('--reference', type=Path)
    parser.add_argument('--min-similarity', type=float, default=.98)
    args = parser.parse_args()
    if args.runs < 1 or args.spp < 1 or args.width < 32 or not 0 <= args.min_similarity <= 1:
        parser.error('Invalid sample, image, run count or similarity threshold')
    out = args.out.resolve()
    if out.exists() and any(out.iterdir()):
        parser.error('Use a new or empty output folder to protect the reference')
    out.mkdir(parents=True, exist_ok=True)
    (ROOT / '.build').mkdir(exist_ok=True)
    if args.reference:
        args.compare = ROOT / '.build/compare-realism'
        subprocess.run(['xcrun', 'swiftc', '-O', str(Path(__file__).with_name('RealismComparison.swift')),
                        '-o', str(args.compare)], check=True)
    results = {}
    for scene in (Atelier, RuinedChapel):
        name = scene.__name__.split('.')[-1]
        if not args.scene or name == args.scene:
            results[name] = probe(args.binary, scene, name, out, args)
            print(name, json.dumps(results[name]), flush=True)
            (out / 'timings.json').write_text(json.dumps(results, indent=2) + '\n')
    for result in results.values():
        for state in ('plain', 'realistic'):
            if result.get(state, {}).get('comparison', {}).get('similarity', 1) < args.min_similarity:
                sys.exit('Image regression. Check the paired detail crops and full renders.')
