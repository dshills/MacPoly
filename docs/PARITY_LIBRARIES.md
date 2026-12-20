# Linked asset libraries

Open **Studio Library → Linked**. Drag a native package onto the index area or choose **Index library**. Enter comma-separated tags before indexing. The index stores package locations, thumbnails and tags in the user's Application Support directory. Refresh an entry to re-read a changed package. Re-indexing a moved library updates its catalog location. Choose **Relink** on a shot to update the saved reference.

For libraries grouped by project, use [File → Project Settings](PARITY_PROJECT.md). Each open shot can select a separate local library list without adding entries to the shared index.

## Use and update

* **Link** imports the package's authored collection, object, mesh, sculpt, rig, action, driver, material, image, scene and layer dependencies under fresh identifiers. The open shot retains its own render, compositor and timeline settings. The source package stays unchanged. **Append** makes an independent copy without a link.
* Inspect the source and review its dependency tree before applying. Each apply is one undoable operation. A source already linked into a shot can be appended repeatedly. The index and link identities use the document UUID.
* Edit linked assets with the usual controls. **Review updates** compares typed fields in the local and incoming revisions with the stored source baseline. A changed color and a changed roughness can merge independently. Geometry, graph structure, animation tracks, weight arrays and joint arrays are reviewed as whole fields. Both concurrent edits and upstream removals require explicit decisions. Keeping a removed resource makes it local. Removing an item with a surviving dependent is blocked.
* Pin a generation to block newer revisions. A stale review, source substitution or older generation is rejected. Resolve conflicts in a fresh review after unrelated edits. **Make local** preserves the current object and resource identities, removes the link and stops future updates.

## Offline transfer

The shot stores the actual linked data, including embedded image bytes. Opening it does not resolve the source. **Pack copy** verifies and writes a new native package with local-only link labels. **Archive** also verifies the precise linked source generations and puts editable source packages in a sibling Libraries directory. Move the whole archive before using **Unpack** to make a new shot with relative references to those sources. Choose a new destination in all three cases.

This transfer covers native asset dependencies. It does not bundle external movie plates, simulation caches, render outputs or application-local catalog data. Make nested links local before publishing a source. Asset import rejects unknown source fields, missing dependencies and incompatible skin bindings. A reordered joint array with unchanged weights requires an upstream rebind.

## Q29 probe

From the repository root after a Debug build, choose a fresh output directory and run the script twice. The second process needs only the moved archive and the compiled executable.

```sh
products=.build/DerivedData/Build/Products/Debug
probe=$(mktemp -d)
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 \
  -I "$products" -I Sources/PolyGeometry/include -L "$products" \
  -lPolyStorage -lPolyCore -lPolyGeometry -lc++ Scripts/Parity/library.swift -o "$probe/library"
"$probe/library" "$probe/Offline"
mkdir "$probe/home"
env HOME="$probe/home" "$probe/library" --verify "$probe/Offline"
```

The first process creates a skinned rig with an animated joint and textured material, links it into two shots and appends it to a third. It edits the first shot locally, changes two upstream material fields, checks that an unresolved conflict blocks application, then explicitly keeps the local roughness. The probe moves the packages, disconnects the upstream path and verifies both archived dependencies and the unpacked relative links. The second process verifies all three shots using a fresh home directory. This exercises offline path independence on one account. A separate operating-system account remains an independent qualification check.
