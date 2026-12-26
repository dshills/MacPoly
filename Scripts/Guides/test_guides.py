"""Exercise failure paths using disposable pages and version metadata."""
import tempfile
import unittest
from pathlib import Path

from check import Page, check_marble, check_version, links, page
from edition import VERSION


class GuideChecks(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.addCleanup(page.cache_clear)
        self.root = Path(work.name).resolve()
        self.guide = self.root/'guide.html'
        self.report = f'# MacPoly {VERSION} · Release evidence'
        self.pdf = f'%PDF-1.4\n/Subject (Studio Guide {VERSION})\n%%EOF'.encode()

    def test_heading_and_encoded_path(self):
        (self.root/'another page.html').write_text('<h2 id="lens">Lens</h2>')
        self.guide.write_text('<a href="another%20page.html#lens">Focus</a>')
        self.assertEqual(links([self.guide],self.root),1)

    def test_broken_anchor(self):
        self.guide.write_text('<a href="#missing">Back</a>')
        with self.assertRaisesRegex(ValueError,'missing anchor'):
            links([self.guide],self.root)

    def test_missing_poster(self):
        self.guide.write_text('<video poster="missing.webp"></video>')
        with self.assertRaisesRegex(ValueError,'missing.webp'):
            links([self.guide],self.root)

    def test_escaping_root(self):
        self.guide.write_text('<a href="../">Outside</a>')
        with self.assertRaisesRegex(ValueError,'unsafe destination'):
            links([self.guide],self.root)

    def test_empty_alternative(self):
        with self.assertRaisesRegex(ValueError,'alt text'):
            Page('<img src="image.webp" alt=" ">',self.guide)

    def test_wrong_marble_misses_the_ramp(self):
        # Both names exist, but one marble already rests at the bottom.
        clip = {'fps':30,'ticksPerSecond':30,'channels':[
            {'property':'translation','targetObjectID':'low','keys':[{'tick':'45','value':[-1.8,0.29,-0.5]}]},
            {'property':'translation','targetObjectID':'high','keys':[{'tick':'45','value':[0.018,2.901,-0.003]}]}]}
        ids = {'Marble 24 Cobalt':'high','Marble 02 Cobalt':'low'}
        text = 'Select *Marble 24 Cobalt* by name. Go to frame **45**.'
        check_marble(text,clip,ids)
        with self.assertRaisesRegex(ValueError,'exit groove'):
            check_marble(text.replace('24','02'),clip,ids)

    def test_stale_report(self):
        with self.assertRaisesRegex(ValueError,'Release report'):
            check_version('# MacPoly 0.0.0 · Old report',self.pdf)

    def test_stale_book(self):
        with self.assertRaisesRegex(ValueError,'Regenerate'):
            check_version(self.report,self.pdf.replace(VERSION.encode(),b'0.0.0'))

    def test_truncated_book(self):
        with self.assertRaisesRegex(ValueError,'Incomplete'):
            check_version(self.report,self.pdf[:-5])


if __name__ == '__main__':
    unittest.main()
