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

The [Studio Guide](../../docs/README.md) supplies the lessons. When the book text, art, shortcuts or app version changes, regenerate the [PDF](../../output/pdf/MacPoly-Studio-Guide.pdf) on macOS with Arial, Georgia and Courier New, Pillow and ReportLab. Review each page before committing.

```sh
python3 Scripts/Guides/book.py
```

After changing any published guide, build the searchable site and check it against the sources.

```sh
python3 Scripts/Guides/site.py
Scripts/check.sh docs --site
```

Open `output/web/index.html` directly or unzip `output/MacPoly-Studio-Guide.zip` into an empty directory. Both generated outputs stay out of Git. The static reader needs no backend. Search, pictures, the PDF and lesson previews work offline. Full-resolution gallery art, project downloads and engineering links open on GitHub.

For a browser test with Playwright and Chrome available, run `node Scripts/Guides/browser.cjs` after the checks. It exercises desktop and phone widths, a search result, a manual heading, gallery filters and motion playback.

## GitHub Pages

[Publish Studio Guide](../../.github/workflows/studio-guide.yml) rebuilds the [public site](https://dshills.github.io/MacPoly/) when changes land on `main` that affect the guides, examples, catalog, CAD fixture, version, checked-in PDF, documentation scripts or workflow. It runs the checker tests and validates the generated site and ZIP before deploying the contents of the ZIP. A failed check leaves the previous deployment live.

Commit updated gallery files with catalog changes. The site includes the checked-in PDF, so regenerate the book locally when its inputs change. GitHub Pages uses GitHub Actions as its source. The old `gh-pages` branch is a snapshot and receives no automatic commits.

To publish the current revision again, open [Publish Studio Guide in Actions](https://github.com/dshills/MacPoly/actions/workflows/studio-guide.yml), choose **Run workflow** and select `main`. For a failed run, open the first failed step, correct the source and push the fix. To restore an earlier guide, revert the relevant documentation changes on `main`.
