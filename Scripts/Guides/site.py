"""Build the static Studio Guide and a portable archive. No HTTP server required."""
import argparse
import json
import re
import shutil
import subprocess
from html import escape, unescape
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import quote, unquote, urlsplit
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from media import ROOT, STUDIO
from edition import DOCS, WEB, BOOK, BOOK_URL, VERSION

HERE = Path(__file__).parent
EXCLUDE = set('AGENT_AUDIT BLENDER_COMPARISON DECISIONS EDITING_BENCHMARKS GPU_HANG_NOTES MATCH_VIDEO_NEXT '
              'RELEASE_REPORT SPEED_RESULTS STUDIO_BENCHMARKS WHERE_THINGS_STAND engineering'.split())


def pages():
    for path in sorted(DOCS.glob('*.md')):
        if path.stem not in EXCLUDE and (not path.stem.startswith('PARITY') or path.stem in {'PARITY_BLEND','PARITY_SEQUENCER'}):
            yield path, 'index.html' if path.stem == 'README' else path.stem + '.html'
    for path in sorted(STUDIO.rglob('*.md')):
        yield path, '-'.join(path.relative_to(STUDIO).with_suffix('.html').parts)


def plain(html):
    return unescape(re.sub(r'<[^>]*>', '', html)).strip()


def render(path):
    return subprocess.check_output(['pandoc', '-f', 'gfm', '-t', 'html5', '--wrap=none',
                                    '--syntax-highlighting=none', path], text=True)


def build(out):
    routes = dict(pages())
    gallery = STUDIO / 'gallery.html'
    files = {**routes, gallery:'gallery.html', ROOT/'Examples/README.md':'gallery.html', BOOK:BOOK.name}
    for folder in ['shots','motion','thumbs']:
        for asset in (STUDIO/folder).glob('*'):
            if asset.suffix in {'.webp','.mp4'}:
                files[asset] = folder + '/' + asset.name
    for asset in (DOCS/'assets').glob('*.webp'):
        files[asset] = 'assets/' + asset.name
    files[DOCS/'milestones/Clockwork.mp4'] = 'motion/Clockwork.mp4'
    files[DOCS/'assets/night-shift/NightShift.mp4'] = 'motion/NightShift.mp4'
    files[DOCS/'assets/reel/MacPoly.mp4'] = 'motion/MacPoly.mp4'
    files[DOCS/'assets/Theo-wink.png'] = 'assets/Theo-wink.png'
    files[DOCS/'assets/Theo-wink.mp4'] = 'motion/Theo-wink.mp4'
    for source, name in files.items():
        if source in routes or name == 'gallery.html':
            continue
        (out/name).parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(source,out/name)
    for name in ['reader.css','reader.js']:
        shutil.copyfile(HERE/name,out/name)
    index = []
    for path,name in routes.items():
        def rewrite(match):
            if unescape(match[2]) == BOOK_URL:
                return f'{match[1]}="{BOOK.name}"'
            uri = urlsplit(unescape(match[2]))
            if uri.scheme or uri.netloc or not uri.path:
                return match[0]
            dest = (path.parent/unquote(uri.path)).resolve()
            if dest in files:
                target = files[dest]
            else:
                kind = 'tree' if dest.is_dir() else 'blob'
                target = f'https://github.com/dshills/MacPoly/{kind}/main/' + quote(str(dest.relative_to(ROOT)))
            if uri.fragment:
                target += '#' + uri.fragment
            return f'{match[1]}="{escape(target)}"'

        body = re.sub(r'(href|src)="([^"]+)"', rewrite, render(path))
        body = re.sub(r'<p>(<img [^>]*alt="([^"]+)"[^>]*>)</p>',r'<figure>\1<figcaption>\2</figcaption></figure>',body)
        headings = re.findall(r'<h[12] id="([^"]+)">(.*?)</h[12]>',body)
        title = plain(headings[0][1]) if headings else path.stem
        toc = ''.join(f'<a href="#{key}">{escape(plain(text))}</a>' for key,text in headings[1:])
        index.append([name,title,plain(body).lower()])
        (out/name).write_text(f'''<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>{escape(title)} · MacPoly</title><link rel="stylesheet" href="reader.css">
<header><nav><a href="index.html">MacPoly &nbsp; <small>Studio Guide · {VERSION}</small></a>
<a href="start.html">Start</a><a href="reference-README.html">Reference</a>
<a href="academy-README.html">Academy</a><a href="gallery.html">Gallery</a>
<a href="creator.html">AI</a><a href="{BOOK.name}">Print PDF</a></nav></header>
<main><aside><input type="search" aria-label="Search guides" placeholder="Search guides">
<section id="results" aria-live="polite"></section><div>
<strong>In the studio</strong><a href="HELP.html">Complete manual</a>
<a href="HELP.html#3-keyboard-shortcut-reference">Keyboard shortcuts</a>
<a href="cookbook.html">Scripting cookbook</a>
{'<strong>On this page</strong>' if toc else ''}{toc}</div></aside>
<article>{body}<footer><a href="index.html">Studio Guide</a> &nbsp; · &nbsp; <a href="#">Back to top</a>
<p>Open scenes in Library → Examples. Project downloads and source links open on GitHub.</p></footer></article></main>
<script src="search.js"></script><script src="reader.js"></script></html>
''')
    (out/'search.js').write_text('const pages = '+json.dumps(index,ensure_ascii=False)+';\n')
    html = gallery.read_text().replace('Studio guide</small>', '<a href="index.html">Studio guide</a></small>')
    html = re.sub(r'href="[^"]+" data-guide="([^"]+)\.md([^"]*)"',r'href="\1.html\2"',html)
    (out/'gallery.html').write_text(html)
    print(f'MacPoly {VERSION} · {len(index)} searchable guides and gallery')


def verify(out, package):
    expected = {path.relative_to(out).as_posix() for path in out.rglob('*') if path.is_file()}
    with ZipFile(package) as archive:
        if set(archive.namelist()) != expected:
            raise SystemExit('Archive file list changed. Run python3 Scripts/Guides/site.py')
        for name in sorted(expected):
            source = (out/name).read_bytes()
            if not (WEB/name).is_file() or (WEB/name).read_bytes()!=source or archive.read(name)!=source:
                raise SystemExit(f'Stale guide file {name}. Run python3 Scripts/Guides/site.py')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check',action='store_true',help='Verify the generated files without updating them')
    args = parser.parse_args()
    package = WEB.parent/'MacPoly-Studio-Guide.zip'
    if args.check and (not WEB.is_dir() or not package.is_file()):
        parser.error('Build the web guide first with python3 Scripts/Guides/site.py')
    WEB.mkdir(parents=True,exist_ok=True)
    with TemporaryDirectory(dir=WEB.parent) as temp:
        out = Path(temp)
        build(out)
        if args.check:
            verify(out,package)
        else:
            with ZipFile(package,'w') as archive:
                for asset in sorted(out.rglob('*')):
                    if asset.is_file():
                        archive.writestr(ZipInfo(asset.relative_to(out).as_posix()),asset.read_bytes(),ZIP_DEFLATED)
            shutil.copytree(out,WEB,dirs_exist_ok=True)
    print(WEB/'index.html')
