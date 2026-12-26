"""Check the print edition before replacing the current PDF or publishing it."""
import os
import sys
from pathlib import Path

from pypdf import PdfReader

from edition import VERSION


def verify(path, revision=None):
    pdf = PdfReader(path, strict=True)
    if pdf.metadata.subject != 'Studio Guide · ' + VERSION:
        raise ValueError('Book version differs from Config/Version.xcconfig')
    if revision and pdf.metadata.get('/Keywords') != 'MacPoly source ' + revision:
        raise ValueError('Book was not built from the publishing revision')

    outline = pdf.outline
    if len(pdf.pages) != 34 or len(outline) != len(pdf.pages):
        raise ValueError('Expected 34 pages with one bookmark per page')
    page_ids = {page.indirect_reference.idnum for page in pdf.pages}
    links = 0
    for index, (page, mark) in enumerate(zip(pdf.pages, outline)):
        number = index + 1
        text = page.extract_text()
        if len(text) < 60 or '\ufffd' in text or mark.title not in text:
            raise ValueError(f'Missing or unreadable content on page {number}')
        if pdf.get_destination_page_number(mark) != index:
            raise ValueError(f'Incorrect bookmark on page {number}')
        if number != 2 and number <= 30 and not len(page.images):
            raise ValueError(f'Missing illustration on page {number}')
        annotations = page.get('/Annots', [])
        if number in (2, 34) and len(annotations) < 30:
            raise ValueError(f'Missing navigation links on page {number}')
        for item in annotations:
            target = item.get_object().get('/Dest')
            if not target or target[0].idnum not in page_ids:
                raise ValueError(f'Broken internal link on page {number}')
            links += 1
    print(f'Validated {len(pdf.pages)} pages, {len(outline)} bookmarks and {links} links')


if __name__ == '__main__':
    verify(Path(sys.argv[1]), os.environ.get('GITHUB_SHA'))
