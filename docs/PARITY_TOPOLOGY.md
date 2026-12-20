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
