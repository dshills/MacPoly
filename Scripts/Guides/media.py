"""Prepare compact gallery media using the actual scene camera and authored motion."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
STUDIO = ROOT / 'docs/studio'


def clip_for(package):
    scene = json.loads((package / 'scene.json').read_text())
    clips = [json.loads(c.read_text()) for c in sorted((package / 'clips').glob('*.json'))]
    return next((c for c in clips if c['id'] == scene.get('activeClipID')), clips[0] if clips else None)


def prepare(cli, names):
    for project in sorted((ROOT / 'Examples').glob('*.macpoly')):
        name = project.stem
        if names and name not in names:
            continue
        thumb = STUDIO / f'thumbs/{name}.webp'
        thumb.parent.mkdir(parents=True, exist_ok=True)
        if not thumb.exists() or names:
            subprocess.run(['cwebp','-quiet','-resize','640','0','-q','81',project.with_suffix('.png'),'-o',thumb],check=True)
        movie = STUDIO / f'motion/{name}.mp4'
        if not cli or (movie.exists() and not names):
            continue
        clip = clip_for(project)
        if not clip:
            continue
        movie.parent.mkdir(parents=True,exist_ok=True)
        first = clip['startFrame']
        last = min(clip['endFrame'],first + 4 * clip['fps'] - 1)
        print(name, clip['name'], first, last, flush=True)
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / 'take.mp4'
            subprocess.run([cli,'render',project,'--clip',clip['name'],'--range',f'{first}:{last}',
                            '--width','480','--height','270','--format','mp4','--output',raw],check=True)
            subprocess.run(['ffmpeg','-v','error','-y','-i',raw,'-an','-vf','fps=15','-crf','24',
                            '-pix_fmt','yuv420p','-movflags','+faststart',movie],check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', help='Path to the macpoly helper for rendering motion previews')
    parser.add_argument('examples', nargs='*', help='Regenerate only these project names')
    args = parser.parse_args()
    prepare(args.cli, args.examples)
