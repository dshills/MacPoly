# Mesh selection in Edit mode

Enter mesh Edit mode and open **Edit → Mesh Selection**. The first four choices replace component selection on every editable cage. The angle and side dialogs can extend an existing selection in the same domain. Selection leaves the mesh and undo history unchanged. A failure on any cage leaves every selection unchanged.

| Choice | Result |
| --- | --- |
| Non-Manifold | In edge or face mode, switch to edges and find boundaries, wires, more than two incident faces or inconsistent winding. In vertex mode, find isolated vertices and vertices whose faces do not form a single closed fan. A read-only preview remains read-only. |
| Loose Geometry | Find vertices with no edges, edges with no faces, or faces sharing no edge with another face, according to the active domain. |
| Faces by Sides | Select faces by an integer count using equal, unequal, less than or greater than. |
| Sharp Edges | Select two-face edges with a local geometric bend strictly greater than the entered degrees. This measures the cage independently of split normals and authored sharp flags. |
| Edge Ring | Follow the active selected edge across opposite quad edges. If the active component is absent, use the lowest selected edge ID on the active object. |
| Select Linked | Flood connected geometry from each selection. |
| Grow Selection or Shrink Selection | Expand or contract each selected cage by one adjacency step. |

The face test follows actual polygon boundaries. The vertex test walks across twins and rejects disjoint face fans even when every edge has two neighbors. These operations use the flattened incidence tables retained by the mesh. The first release has one combined non-manifold predicate and no per-cause filter.

## Cross-checks

Run the same author under each reference build and compare the JSON files. The Blender script only works in the fresh background process.

```sh
"$BLENDER_530" -b --factory-startup --disable-autoexec --python-exit-code 1 --python Scripts/Parity/topology_selection.py -- /tmp/topology-530.json
"$BLENDER_531" -b --factory-startup --disable-autoexec --python-exit-code 1 --python Scripts/Parity/topology_selection.py -- /tmp/topology-531.json
cmp /tmp/topology-530.json /tmp/topology-531.json
```

Both Blender builds produced identical selections for all 15 probes. [Native tests](../Tests/PolyCoreTests/TopologyQueryTests.swift) compare the original vertex and face indices and undirected edge endpoints. The 90° fold is included at 89° and excluded at 90°. The unused point, isolated triangle and all nine boundary edges are detected. Additional tests cover a closed cube, two closed shells sharing a single vertex, invalid parameters and two independent cages. Dense interactive timing and manual artist review remain outstanding.

## Delete Loose Selected

Choose **Mesh → Delete Loose Selected** to remove only loose components in the current selection. In vertex mode this removes points with no incident edges. In edge mode this removes wires and their newly orphaned endpoints. In face mode it removes selected polygons with no shared edges, pruning their unused boundaries. Use **Edit → Mesh Selection → Loose Geometry** first to select the full set in that domain. Cleanup preserves selected components that did not meet the predicate. A single Undo restores all participating cages.

The ordinary deletion kernel now also keeps unrelated loose points and wires and remaps every retained UV and color layer by source corner. Existing flags and surviving stable IDs remain intact. Binding checks still prevent unsafe vertex changes. Multi-domain cleanup in one command and automatic repair of non-manifold previews are outside this route.

The two Blender builds, the Debug kernel and the Release kernel agree on these vertex, edge and face counts after the selected cleanup. The native wire fixture separately checks the unselected wire’s ID and seam flag.

| Selection | Vertices | Edges | Faces |
| --- | ---: | ---: | ---: |
| One loose and two connected points | 10 | 10 | 3 |
| One of two wires | 11 | 11 | 3 |
| One isolated face and one connected face | 8 | 7 | 2 |

```sh
d=$(mktemp -d)
"$blender" -b --factory-startup --disable-autoexec --python-exit-code 1 --python Scripts/Parity/loose.py -- "$d/blender.json"
xcrun clang++ -std=c++20 -O2 -I Sources/PolyGeometry/include -I Sources/PolyGeometry/src \
  Scripts/Parity/loose_probe.cpp .build/DerivedData/Build/Products/Release/libPolyGeometry.a -o "$d/cleanup"
"$d/cleanup" > "$d/native.json"
cmp "$d/blender.json" "$d/native.json"
```
