# Publishing the Studio Guide

Use the root of a MacPoly checkout. Python 3.10 or later, Pandoc 3.8 or later and FFmpeg (including ffprobe) run the checks. No app build or network access is needed to read the checked-in book or validate existing media.

## Check a change

```sh
Scripts/check.sh docs
python3 -m unittest discover -s Scripts/Guides -p 'test_*.py'
```

The checks follow local links and headings in the project README, the example gallery, this guide and all Markdown under docs. They compare the project catalog with the Swift descriptions, gallery rows, thumbnail and preview sets. The Academy checks look for named objects, clip ranges and the position of the cobalt marble near the ramp exit. They also decode pictures and movies, compare clip duration and verify the release report and book version against Config/Version.xcconfig. External links are skipped.

## Update an example

Add the scene, its full PNG, its app description and one row in [gallery.tsv](gallery.tsv). Use the package stem as the last argument to regenerate only that scene. Motion previews require a built MacPoly helper. Install cwebp for thumbnails.

```sh
python3 Scripts/Guides/media.py --cli /Applications/MacPoly.app/Contents/Helpers/macpoly Windmill
python3 Scripts/Guides/gallery.py
```

For a new tool illustration, capture the real workspace using [InterfaceSnapshots](../../Sources/MacPoly/InterfaceSnapshots.swift) with isolated defaults, a private recovery directory and a Debug build. Use a descriptive filename in [shots](../../docs/studio/shots/) and describe the controls in the image alt text.

## Rebuild the book and website

Every Pages build regenerates the [illustrated PDF](https://dshills.github.io/MacPoly/MacPoly-Studio-Guide.pdf) from the current lessons, keyboard shortcuts, artwork and version. Edit those sources and push them with the rest of the documentation. No PDF commit is needed.

For a local print preview, use Python 3.11 or later. On macOS the generator uses Arial, Georgia and Courier New. On Ubuntu install the **fonts-liberation** package. Set **MACPOLY_BOOK_FONTS** to another directory containing Liberation Sans, Serif and Mono to match the Linux layout.

```sh
python3 -m venv .build/book-env
.build/book-env/bin/python -m pip install -r Scripts/Guides/requirements-book.txt
.build/book-env/bin/python Scripts/Guides/book.py
python3 Scripts/Guides/site.py
Scripts/check.sh docs --site
```

The renderer checks for overflow, missing illustrations, unreadable text and broken bookmarks and links before replacing `output/pdf/current/MacPoly-Studio-Guide.pdf`. Review the pages after layout changes. Local website builds use the most recent local preview, falling back to the [offline snapshot](../../output/pdf/MacPoly-Studio-Guide.pdf) in a clean checkout. Rerun the preview command to see local changes to the book.

Open `output/web/index.html` directly or unzip `output/MacPoly-Studio-Guide.zip` into an empty directory. Both generated outputs stay out of Git. The static reader needs no backend. Search, pictures, the PDF and lesson previews work offline. Full-resolution gallery art, project downloads and engineering links open on GitHub.

For a browser test with Playwright and Chrome available, run `node Scripts/Guides/browser.cjs` after the checks. It exercises desktop and phone widths, a search result, a manual heading, gallery filters and motion playback.

## GitHub Pages

[Publish Studio Guide](../../.github/workflows/studio-guide.yml) rebuilds the [public site](https://dshills.github.io/MacPoly/) when changes land on `main` that affect the guides, examples, catalog, CAD fixture, version, checked-in PDF, documentation scripts or workflow. It runs the checker tests and validates the generated site and ZIP before deploying the contents of the ZIP. A failed check leaves the previous deployment live.

Commit updated gallery files with catalog changes. The workflow stamps the PDF metadata with the source commit and verifies that the deployed archive contains exactly that new PDF. GitHub Pages uses GitHub Actions as its source. The old `gh-pages` branch is a snapshot and receives no automatic commits.

To publish the current revision again, open [Publish Studio Guide in Actions](https://github.com/dshills/MacPoly/actions/workflows/studio-guide.yml), choose **Run workflow** and select `main`. For a failed run, open the first failed step, correct the source and push the fix. To restore an earlier guide, revert the relevant documentation changes on `main`.
