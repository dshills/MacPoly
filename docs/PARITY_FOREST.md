# Autumn Island

Open [P06-AutumnIsland.macpoly](milestones/P06-AutumnIsland.macpoly), select **Autumn Island** and switch to Geometry Nodes. The field programs live on the **Scatter** and **Forest** nodes. The terrain, cabin, dock, skiff, lake and mountain ranges remain editable.

## Reproduce the scene

From a fresh Release build in `.build/DerivedData`, generate a new document at an unused path.

```sh
bash Scripts/Parity/forest.sh .build/AutumnIsland.macpoly Release
```

The script runs the evaluator, writes and reopens the package, then runs the reference evaluator and compares the graph, stable IDs, transforms and tints. At frame 0 the scene has 77 objects, 860 shared tree placements and 733 distinct tints. Document and resource UUIDs may differ between builds. To render, choose the **From the lake** camera at 1600 × 1000, frame 0, with six path tracing bounces.

## Inspect and edit

1. On **Scatter**, open **Fields & Spreadsheet**. In **Face**, inspect the `selection` and `density` columns. A material-index test limits placement to woodland slot 1, keeping the beach and clearing open. A second gate samples coverage using seed 947.
2. Switch the scope to **Growth per step**. The field starts at density 0.98. Two repeat steps at +0.01 reach 1.00. The simulation then adds 0.01 per frame. Evaluate frame 2 and resume at frame 7 to inspect 1.09. Each field program can be copied as JSON. **Apply** commits the whole draft in one undo step.
3. On **Forest**, open **Fields & Spreadsheet**. **Point** shows the incoming samples and their computed fields. **Instance** shows final transforms and linear RGBA multipliers ordered by stable ID. Choose **Picked** to look up a viewport selection. The color function uses seed 379 and reserves samples below 0.17 for evergreen. Other samples interpolate between vermilion and gold using the squared sample.
4. Add **Realize Instances** before the output, set start to 2 and count to 3. At frame 0, three placements become mesh geometry and 857 remain shared. Set count to zero or mute the node to keep all 860 shared. Undo restores the previous graph.

## Automate an inspection

Use MCP tool `geo_nodes_spreadsheet` with these arguments.

```json
{"object":"Autumn Island","node":"Forest","domain":"instance","frame":0,"offset":0,"limit":8}
```

Read a single row by supplying its decimal `stableID` as a string. To revise the gold endpoint with `geo_nodes_edit_fields`, pass the same host and node and the stable socket ID.

```json
{"object":"Autumn Island","node":"Forest","socket":"high","value":[1,0.53,0.02,1]}
```

The spreadsheet also returns `programJSON`, accepted by the edit tool. For simulations, request `includeCheckpoint` on the field domain and pass the returned `checkpointJSON` with a later frame. The interpreter rejects stale inputs. JSON transfers are limited to 1 MiB per program or checkpoint.
