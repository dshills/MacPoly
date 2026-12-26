import re
from media import ROOT

DOCS = ROOT / 'docs'
WEB = ROOT / 'output/web'
SNAPSHOT = ROOT / 'output/pdf/MacPoly-Studio-Guide.pdf'
CURRENT_BOOK = SNAPSHOT.parent / 'current' / SNAPSHOT.name
BOOK_URL = 'https://dshills.github.io/MacPoly/' + SNAPSHOT.name
# A clean checkout can still preview the website without installing PDF tooling.
BOOK = CURRENT_BOOK if CURRENT_BOOK.is_file() else SNAPSHOT
VERSION = re.search(r'^MACPOLY_VERSION = (\S+)', (ROOT / 'Config/Version.xcconfig').read_text(), re.M)[1]
