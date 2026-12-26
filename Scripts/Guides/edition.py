import re
from media import ROOT

DOCS = ROOT / 'docs'
WEB = ROOT / 'output/web'
BOOK = ROOT / 'output/pdf/MacPoly-Studio-Guide.pdf'
VERSION = re.search(r'^MACPOLY_VERSION = (\S+)', (ROOT / 'Config/Version.xcconfig').read_text(), re.M)[1]
