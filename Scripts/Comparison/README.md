# Comparing MacPoly examples

Use `example_compare.py` to check two local builds against the same documents. Both commands accept two Xcode products directories followed by any number of `.macpoly` paths. Omit the paths to check every package in this checkout’s `Examples` directory. Pass the same directory twice to check repeatability.

Build the `MacPolyCLI` scheme once per checkout on Apple silicon with Xcode installed. Keep the two builds in separate DerivedData directories.

```sh
xcodebuild -project MacPoly.xcodeproj -scheme MacPolyCLI -configuration Release \
  -derivedDataPath .build/DerivedData -jobs 4 build
```

From the candidate checkout, point `before` to the other checkout’s products.

```sh
before=../MacPoly-baseline/.build/DerivedData/Build/Products/Release
after=.build/DerivedData/Build/Products/Release
python3 Scripts/Comparison/example_compare.py evaluate "$before" "$after" Examples/ArticulatedRobot.macpoly
python3 Scripts/Comparison/example_compare.py save "$before" "$after" Examples/Windmill.macpoly
```

## Evaluate animation

The script compiles the Swift probe against each build’s static libraries. It warms up frame 0, then evaluates the active clip every eight frames from 0 through 96. It compares object and joint world matrices by stable ID and checks sorted diagnostic codes, severities and targets. Differences identify the frame, affected ID and first differing matrix component. The absolute tolerance defaults to `1e-8`. Use `--tolerance 0` for exact comparisons. Median frame timings are informational.

## Compare saved packages

Each CLI receives the same `object.rename` request for the first object in the source scene. Only new temporary output paths are passed to the writers. The script verifies the rename in both results and reports added, removed and byte-different files, including nested resources. It treats serialization changes as differences even when the scenes look identical.

Both commands return a nonzero exit status for any difference, failed operation or missing input. The first 20 differences per package are printed. Scratch directories under `.build/example-comparison` are removed on exit. The compiler module cache is reusable.

Run the Python tests without building MacPoly using `python3 Scripts/Comparison/test_example_compare.py`.
