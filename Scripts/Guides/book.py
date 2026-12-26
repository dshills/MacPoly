"""Typeset the Studio Guide from its Markdown sources on macOS or Linux."""
import io
import os
from tempfile import TemporaryDirectory
import re
from html import escape
from pathlib import Path

from PIL import Image
from reportlab.lib.colors import HexColor
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.utils import ImageReader
from reportlab.pdfbase import pdfmetrics as fonts
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen.canvas import Canvas
from reportlab.platypus import Paragraph

from edition import DOCS, VERSION, CURRENT_BOOK
from media import STUDIO, ROOT

INK, JADE, PAPER, GOLD = '#112d37', '#00685f', '#fffcf5', '#ffbf76'
TITLE = 'The Art of Making Beautiful Things Move'
EXAMPLES = ROOT/'Examples'
# macOS previews use system fonts. Pages uses the Liberation family on Ubuntu.
mac = Path('/System/Library/Fonts/Supplemental')
if mac.is_dir() and not os.environ.get('MACPOLY_BOOK_FONTS'):
    folder = mac
    names = ['Arial','Arial Bold','Arial Italic','Georgia','Courier New Bold']
else:
    folder = Path(os.environ.get('MACPOLY_BOOK_FONTS','/usr/share/fonts/truetype/liberation'))
    names = ['LiberationSans-Regular','LiberationSans-Bold','LiberationSans-Italic',
             'LiberationSerif-Regular','LiberationMono-Bold']
for face, name in zip(['Body','Strong','Slant','Display','Mono'],names):
    fonts.registerFont(TTFont(face,str(folder/(name+'.ttf'))))
fonts.registerFontFamily('Body',normal='Body',bold='Strong',italic='Slant',boldItalic='Strong')


def clean(text):
    text = re.sub(r'\[([^]]+)\]\([^)]+\)', r'\1',text)
    return text.translate(str.maketrans({'⌘':'Cmd-', '⇧':'Shift-', '⌥':'Opt-', '⌃':'Ctrl-',
                                        '⌫':'Backspace','→':'>','←':'<'}))


def style(text):
    text = escape(clean(text).replace(chr(96),''))
    text = re.sub(r'\*\*(.+?)\*\*',r'<b>\1</b>',text)
    return re.sub(r'\*(.+?)\*',r'<i>\1</i>',text)


def label(x,y,text,size=10,face='Strong',color=INK,align='left',limit=516):
    width = fonts.stringWidth(text,face,size)
    if width > limit:
        size *= limit/width
    c.setFillColor(HexColor(color))
    c.setFont(face,size)
    (c.drawString if align=='left' else c.drawRightString)(x,y,text)


def picture(path,x,top,w,h):
    # Keep the full frame and encode the original pixels as a print-friendly JPEG.
    with Image.open(path) as source:
        ratio = min(w/source.width,h/source.height)
        width,height = source.width*ratio,source.height*ratio
        data = io.BytesIO()
        source.convert('RGB').save(data,'JPEG',quality=94,subsampling=0)
        data.seek(0)
        c.drawImage(ImageReader(data),x+(w-width)/2,top-(h+height)/2,width,height)


def start(title,section=None):
    n = c.getPageNumber()
    c.bookmarkPage(str(n))
    c.addOutlineEntry(title,str(n))
    if section:
        label(48,747,section.upper(),9,'Strong',JADE)
        label(564,747,'MACPOLY    /    STUDIO GUIDE',8,'Strong',JADE,'right')
        label(48,696,title,31,'Display')
        c.setStrokeColor(HexColor('#acc6c0'))
        c.line(48,48,564,48)
        label(48,28,'Contents',9,'Strong',JADE)
        c.linkAbsolute('Contents','2',(45,22,110,43),thickness=0)
        label(564,28,f'{n:02}',10,'Strong',INK,'right')
    return n


def art(title,number,scene,caption,cover=False):
    start(title)
    c.setFillColor(HexColor(INK))
    c.rect(0,0,612,792,fill=1,stroke=0)
    label(43,727,number,13,'Strong',GOLD)
    label(43,647,'MacPoly' if cover else title,62,'Display',PAPER)
    if cover:
        label(45,599,TITLE,26,'Display',PAPER,limit=525)
    picture(EXAMPLES/(scene+'.png'),0,552,612,383)
    label(44,106,caption,13,'Display',PAPER)
    label(44,51,'MACPOLY     /     '+VERSION,9,'Strong',GOLD)
    label(565,51,f'{c.getPageNumber():02}',10,'Strong',GOLD,'right')
    c.showPage()


def blocks(source):
    code = False
    for line in source.splitlines():
        if line.startswith(chr(96)*3):
            code = not code
        elif code:
            yield 'code',line
        elif line.startswith('## '):
            yield 'head',line[3:]
        elif line.startswith('> '):
            yield 'prompt',line[2:]
        elif line and not line.startswith(('![','# ','[')):
            yield 'text',line


def layout(items,size):
    flow = []
    for kind,text in items:
        left = 0
        face,point,color,gap = 'Body',size,INK,6
        if kind=='head':
            face,point,color,gap = 'Strong',size+2,JADE,4
        elif kind=='prompt':
            left,face,color,gap = 16,'Slant',JADE,8
        elif kind=='code':
            face,point,color,gap = 'Mono',9,JADE,1
        part = escape(text).replace(' ','&#160;') if kind=='code' else style(text)
        p = Paragraph(part,ParagraphStyle('p',fontName=face,fontSize=point,
                      textColor=HexColor(color),leading=point*1.29))
        height = p.wrap(516-left,700)[1]
        flow.append((p,left,height,gap))
    return flow


def fit(items,space):
    for size in [11.5,11.2,11,10.7,10.5,10.2,10,9.8]:
        flow = layout(items,size)
        if sum(h+g for _,_,h,g in flow)<=space:
            return flow
    raise ValueError(f'Page {c.getPageNumber()} too full')


def chapter(title,section,source,artwork):
    n = start(title,section)
    items = list(blocks(source))
    corpus[n] = (title+' '+' '.join(text for _,text in items)).lower()
    flow = fit(items,610-(190 if artwork else 0))
    y = 672
    if artwork:
        room = min(308,600-sum(h+g for _,_,h,g in flow))
        slot = 526/len(artwork)
        for i,path in enumerate(artwork):
            picture(path,48+i*slot,y,slot-10,room)
        y -= room+13
    for p,left,h,gap in flow:
        y -= h
        p.drawOn(c,48+left,y)
        y -= gap
    if y < 51:
        raise ValueError(f'Footer collision on page {n}')
    c.showPage()


def lesson(path,section):
    text = path.read_text()
    title = text.splitlines()[0][2:]
    art = [(path.parent/name).resolve() for name in re.findall(r'!\[.*?\]\((.*?)\)',text)]
    if path.stem == 'surface':
        art = art[:1]  # Keep material controls legible at print size.
    if 'academy' in path.parts:
        art = [EXAMPLES/(img.stem+'.png') if (EXAMPLES/(img.stem+'.png')).exists() else img for img in art]
    chapter(title,section,text,art)


def shortcuts():
    raw = (DOCS/'HELP.md').read_text().split('## 3. Keyboard Shortcut Reference')[1].split('## 4.')[0]
    raw = raw.replace('←', 'Left arrow').replace('→', 'Right arrow')
    groups = raw.split('### ')[1:]
    for title,sections in [('Navigation and selection',groups[:2]),('Transform, model and animate',groups[2:])]:
        n = start(title,'Desk reference    /    Shortcuts')
        corpus[n] = ' '.join(sections).lower()
        y = 668
        for group in sections:
            label(48,y,group.splitlines()[0],13,'Strong',JADE)
            y -= 9
            for row in group.splitlines():
                if not row.startswith('| ') or row.startswith(('| ---','| Shortcut')):
                    continue
                cells = row.strip('|').split('|')
                height = 0
                for value,x,w,face in zip(cells,[48,224],[164,340],['Strong','Body']):
                    p = Paragraph(style(value.strip()),ParagraphStyle('row',fontName=face,fontSize=9.5,leading=11.5,textColor=HexColor(INK)))
                    h = p.wrap(w,70)[1]
                    p.drawOn(c,x,y-h)
                    height = max(height,h)
                y -= height+4
            y -= 18
        if y < 58:
            raise ValueError(f'Shortcut overflow on {n} at {y}')
        label(48,61,'Change bindings in MacPoly > Settings > Keymap.',9,'Slant',JADE)
        c.showPage()


def entries(groups):
    for col,rows in enumerate(groups):
        x,y = 48+col*269,658
        for term,pages in rows:
            if not pages:
                label(x,y,term.upper(),10,'Strong',JADE)
            else:
                label(x,y,term,11,'Body',limit=215 if len(pages)==1 else 126)
                label(x+245,y,', '.join(str(p) for p in pages),10,'Strong',JADE,'right',112 if len(pages)>1 else 23)
                c.linkAbsolute(term,str(pages[0]),(x,y-4,x+245,y+13),thickness=0)
            y -= 27
        if y < 35:
            raise ValueError('Index overflow')
    c.showPage()


def make():
    art(TITLE,'THE STUDIO GUIDE','Hummingbird','Nine projects from a turning windmill to a planetary gear train.',True)
    start('Contents','Reading the guide')
    entries([
        [('Start here',[]),('Your first picture',[3]),('Choose and save a frame',[4]),('The studio',[5]),
         *[(name,[i]) for i,name in enumerate(['Workspace','Modeling','Sculpting','Materials and paint','Characters',
         'Animation','Simulation','Camera and light','Film','Game assets'],6)]],
        [('Academy',[16]),*[(name,[i]) for i,name in enumerate(['Turning Windmill','Glass bottle','Hummingbird',
         'Marble run','Rainy library','Lantern explorer','Ember dragon','Clockwork','MacCad studio'],17)],
         ('Creative direction',[26]),('Direct your AI',[27]),('A watch advertisement',[28]),('Scripting cookbook',[29]),
         ('More recipes',[30]),('Keyboard shortcuts',[31]),('Studio glossary',[33]),('Index',[34])]])
    one,two = (STUDIO/'start.md').read_text().split('## 2. ')
    chapter('Your first picture','Start here    /    01',one,[STUDIO/'shots/panel-library-examples.webp'])
    chapter('Choose and save a frame','Start here    /    02','## 2. '+two,[STUDIO/'shots/animate.webp'])
    art('The studio','01    /    REFERENCE','SkyWhale','Find the controls, from the first shape to the final shot.')
    for i,name in enumerate('workspace model sculpt surface people motion physics camera film game'.split(),1):
        lesson(STUDIO/f'reference/{name}.md',f'The studio    /    {i:02}')
    art('Academy','02    /    PROJECTS','LanternExplorer','In MacPoly Help, choose Academy, open a lesson and click Open Example.')
    for i,name in enumerate('windmill perfume hummingbird marbles library lantern dragon clockwork studio'.split(),1):
        lesson(STUDIO/f'academy/{name}.md',f'Academy    /    {i:02}')
    art('Creative direction','03    /    AI AND SCRIPTS','CinematicWatchMacro','Plan the shot, compare two takes and keep the one you prefer.')
    first,last = (STUDIO/'creator.md').read_text().split('## Direct a watch advertisement')
    chapter('Direct your AI in MacPoly','Creative direction    /    01',first,[EXAMPLES/'Windmill.png'])
    chapter('Direct a watch advertisement','Creative direction    /    02',last,[STUDIO/'shots/watch.webp'])
    first,last = (STUDIO/'cookbook.md').read_text().split('## Give a stool another leg')
    chapter('Scripting cookbook','Creative direction    /    03',first,[STUDIO/'shots/finishes.webp'])
    chapter('More recipes','Creative direction    /    04','## Give a stool another leg'+last,[STUDIO/'shots/scripts-new.webp'])
    shortcuts()
    chapter('Studio glossary','Desk reference',(STUDIO/'glossary.md').read_text(),[])
    if start('Index','Desk reference') != 34:
        raise ValueError('Update the contents and index for the new pagination')
    terms = ('Animation|Bevel|Blade|Blur|Camera|Clip|Cloth|Collision|Curve|Edit mode|Export|Extrude|Face|Focus|Frame|'
             'Glass|Key|Light|Linked|MacCad|Mask|Material|Mesh|Modifier|Motion|Object|Paint|Parent|Pose|Preview|'
             'Render|Rig|Roughness|Save As|Script|Sculpt|Shot|Simulation|Texture|Timeline|UV|Wing')
    rows = []
    for term in terms.split('|'):
        hits = [n for n,t in corpus.items() if re.search(r'\b'+term.lower()+r's?\b',t)]
        if hits:
            rows.append((term,hits[:5]))
    half = (len(rows)+1)//2
    entries([rows[:half],rows[half:]])
    c.save()


if __name__ == '__main__':
    from verify_book import verify

    CURRENT_BOOK.parent.mkdir(parents=True,exist_ok=True)
    corpus = {}
    with TemporaryDirectory(dir=CURRENT_BOOK.parent) as work:
        proof = Path(work)/CURRENT_BOOK.name
        c = Canvas(str(proof),pagesize=(612,792),invariant=1,pageCompression=1)
        c.setTitle('MacPoly · '+TITLE)
        c.setAuthor('MacPoly')
        c.setSubject('Studio Guide · '+VERSION)
        revision = os.environ.get('GITHUB_SHA')
        if revision:
            c.setKeywords('MacPoly source '+revision)
        make()
        verify(proof,revision)
        proof.replace(CURRENT_BOOK)
    print(CURRENT_BOOK)
