"""Offline validation for MacPoly's Markdown, scene catalog, media and portable guide."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
from html.parser import HTMLParser
import json
import re
import subprocess
import sys
from urllib.parse import unquote, urlsplit

from edition import BOOK, DOCS, VERSION, WEB
from gallery import gallery_rows, outputs, projects
from media import ROOT, STUDIO


def require(condition, message):
    if not condition:
        raise ValueError(message)


class Page(HTMLParser):
    def __init__(self, html, path):
        super().__init__()
        self.path = path
        self.links = []
        self.ids = set()
        self.feed(html)
        self.close()

    def handle_starttag(self, tag, attrs):
        props = dict(attrs)
        if tag == 'img':
            require((props.get('alt') or '').strip(), f'{self.path}: missing alt text for {props.get("src")}')
        if props.get('id'):
            self.ids.add(props['id'])
        for key in ('href','src','poster','srcset'):
            if props.get(key):
                self.links.append(props[key])


@lru_cache(maxsize=None)
def page(path):
    if path.suffix == '.md':
        html = subprocess.check_output(['pandoc','-f','gfm','-t','html5','--wrap=none',path],text=True)
    else:
        html = path.read_text()
    return Page(html,path)


def links(paths, root):
    count = 0
    errors = []
    for path in paths:
        for link in page(path).links:
            url = urlsplit(link)
            if url.scheme in ('http','https','mailto'):
                continue
            dest = (path.parent/unquote(url.path)).resolve() if url.path else path
            if url.scheme or url.netloc or not dest.is_relative_to(root) or not dest.exists():
                errors.append(f'{path.name}: missing or unsafe destination {link}')
            elif url.fragment and dest.suffix in {'.md','.html'} and unquote(url.fragment) not in page(dest).ids:
                errors.append(f'{path.name}: missing anchor {link}')
            count += 1
    require(not errors, '\n'.join(errors))
    return count


def media(path):
    info = json.loads(subprocess.check_output([
        'ffprobe','-v','error','-select_streams','v:0','-show_entries',
        'stream=codec_name,width,height,duration,nb_frames','-of','json',path]))
    require(info.get('streams'), f'No picture in {path}')
    video = info['streams'][0]
    w,h = video.get('width',0), video.get('height',0)
    require(w>0 and h>0, f'Invalid picture dimensions in {path}')
    if path.suffix == '.mp4':
        require(video['codec_name']=='h264' and int(video.get('nb_frames',0))>1, f'Bad preview {path}')
    if path.parent == STUDIO/'shots':
        require(w>=800 and h>=450, f'Screenshot too small {path}')
    if path.parent == STUDIO/'thumbs':
        require(w==640, f'Expected a 640px thumbnail at {path}')
    subprocess.run(['ffmpeg','-nostdin','-v','error','-xerror','-threads','1','-i',path,
                    '-map','0:v:0','-f','null','-'],check=True)
    return float(video.get('duration',0))


def check_gallery():
    items = list(projects())
    examples = ROOT/'Examples'
    names = {row[0] for row in items}
    clips = {row[0]:row[-1] for row in items if row[-1]}
    for folder,glob,expected in [(examples,'*.macpoly',names),(STUDIO/'thumbs','*.webp',names),
                                 (STUDIO/'motion','*.mp4',set(clips))]:
        found = {p.stem for p in folder.glob(glob)}
        require(found==expected, f'{folder}: catalog mismatch {sorted(found ^ expected)}')
    for path,expected in outputs():
        require(path.read_text()==expected, f'{path} is stale. Run python3 Scripts/Guides/gallery.py')
    visible = list(gallery_rows())
    require(len({row[0] for _,row in visible}) == 24, 'Check Featured and Learn membership')
    require(f'>{len(visible)} gallery projects<' in (ROOT/'README.md').read_text(), 'Update the README example count')
    shots = list((STUDIO/'shots').glob('*.webp'))
    sources = '\n'.join(p.read_text() for p in STUDIO.rglob('*.md'))
    for shot in shots:
        require('shots/'+shot.name in sources, f'Unreferenced picture {shot}')
    files = [*shots, *(STUDIO/'thumbs').glob('*.webp'), *(STUDIO/'motion').glob('*.mp4'),
             *(examples/f'{name}.png' for name in names), DOCS/'milestones/Clockwork.mp4',
             DOCS/'assets/Theo-wink.png', DOCS/'assets/Theo-wink.mp4',
             *(DOCS/'assets').glob('*.webp'), DOCS/'assets/night-shift/Poster.webp',
             DOCS/'assets/night-shift/NightShift.mp4']
    with ThreadPoolExecutor(max_workers=4) as pool:
        durations = dict(zip(files,pool.map(media,files)))
    require(abs(durations[DOCS/'assets/night-shift/NightShift.mp4']-32)<0.05,
            'Check the Night Shift runtime in the README')
    for name,clip in clips.items():
        expected = min(4,(clip['endFrame']-clip['startFrame']+1)/clip['fps'])
        actual = durations[STUDIO/f'motion/{name}.mp4']
        require(abs(actual-expected)<0.1, f'{name}: expected {expected:.2f}s, got {actual:.2f}s')
    print(f'{len(names)} projects, {len(clips)} gallery previews, {len(shots)} studio pictures, {len(files)} decoded files')


def check_academy():
    # These names and timings are part of the exercises. A valid file alone
    # doesn't guarantee that a reader can follow its steps.
    lessons = [
        ('windmill','Windmill',['Blade_1','Rotor'],[('Turn',47,24)]),
        ('perfume','PerfumeBottle',['Perfume','Hero Camera','Inner Wall'],[('Slow Drift',239,24)]),
        ('hummingbird','Hummingbird',['Long Lens','Right Wing'],[('Hover',89,30)]),
        ('marbles','MarbleRun',['Ramp 1','Marble 24 Cobalt'],[('Physics',299,30)]),
        ('library','RainyLibrary',['Lamp Light','Window Seat Camera'],[('Breathing',95,24)]),
        ('lantern','LanternExplorer',['Explorer'],[('Explorer Walk',17,30),('Explorer Run',11,30)]),
        ('dragon','EmberDragon',['Hero Camera','Fire Light','Fire Core'],[('Dragon Breath',23,24)]),
        ('clockwork','Clockwork',['Ring · 60','Carrier','Planet 0 · 18'],[('Orbit',143,24)])]
    for lesson,name,objects,takes in lessons:
        text = (STUDIO/f'academy/{lesson}.md').read_text()
        folder = DOCS/'milestones' if name=='Clockwork' else ROOT/'Examples'
        project = folder/(name+'.macpoly')
        require(project.name in text,f'{lesson}: check starter project')
        scene = json.loads((project/'scene.json').read_text())
        ids = {obj['name']:obj['id'] for obj in scene['objects']}
        clips = [json.loads(p.read_text()) for p in (project/'clips').glob('*.json')]
        for label in objects:
            require(label in text and label in ids,f'{lesson}: check object {label}')
        for title,end,fps in takes:
            require(title in text and any((c['name'],c['startFrame'],c['endFrame'],c['fps'])==
                                          (title,0,end,fps) for c in clips),f'{lesson}: check clip {title}')
        if lesson=='marbles':
            clip = next(c for c in clips if c['name']=='Physics')
            check_marble(text,clip,ids)
    cad = (ROOT/'Fixtures/Parity/cad/Before.cadlink').read_text()
    lesson = (STUDIO/'academy/studio.md').read_text()
    for part in ['Dial','Box','Pad']:
        require(part in cad and part in lesson,f'Studio Preview: check {part}')


def check_marble(text,clip,ids):
    match = re.search(r'Select \*(Marble \d+ Cobalt)\* by name.*?to frame \*\*(\d+)\*\*',text)
    require(match and match[1] in ids and int(match[2])==45, 'Check the marble lesson checkpoint')
    tick = int(match[2])*clip['ticksPerSecond']//clip['fps']
    points = [key['value'] for channel in clip['channels']
              if channel['targetObjectID']==ids[match[1]] and channel['property']=='translation'
              for key in channel['keys'] if int(key['tick'])==tick]
    require(len(points)==1,'Missing marble translation at the checkpoint')
    x,y,z = points[0]
    # Scripts/examples/scenes/MarbleRun.py defines the straight exit of Ramp 1.
    # Compare the center to the groove plus the ball radius, not the bounds
    # of the entire obstacle (which also includes raised rails).
    floor = 2.75 + (x+0.26)*(3.02-2.75)/(1.68+0.26)
    require(-0.26<=x<=0.15 and abs(y-floor-0.11)<0.025 and abs(z)<0.03,
            f'{match[1]} is not in the exit groove of Ramp 1 at frame 45')


def check_version(report, pdf):
    require(report.startswith(f'# MacPoly {VERSION} '), 'Release report and Config/Version.xcconfig disagree')
    require(pdf.startswith(b'%PDF-') and pdf.rstrip().endswith(b'%%EOF'), 'Incomplete Studio Guide PDF')
    subject = re.search(rb'/Subject \(([^)]+)\)',pdf)
    require(subject and subject[1].endswith(b' '+VERSION.encode()), 'Regenerate the book for this version')


def check(site):
    check_version((DOCS/'RELEASE_REPORT.md').read_text(),BOOK.read_bytes())
    paths = [ROOT/'README.md',ROOT/'Examples/README.md',ROOT/'Scripts/Guides/README.md',
             *sorted(DOCS.rglob('*.md')),STUDIO/'gallery.html']
    print(f'MacPoly {VERSION} · {links(paths,ROOT)} local references in {len(paths)} source files')
    check_academy()
    check_gallery()
    if site:
        subprocess.run([sys.executable,ROOT/'Scripts/Guides/site.py','--check'],check=True)
        pages = list(WEB.glob('*.html'))
        print(f'{links(pages,WEB)} local references across {len(pages)} web pages')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--site', action='store_true',help='Compare the generated site and ZIP with a fresh build')
    try:
        check(parser.parse_args().site)
    except (KeyError, ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f'Documentation check failed: {error}')
