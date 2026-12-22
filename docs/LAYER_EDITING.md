# Editing meshes with multiple UV maps and colors

You can keep a print layout, a second UV map for baking, and painted corner colors on one mesh while editing it. Switch between maps in the UV editor after a change to check both layouts. The active map is the one you edit. The render map supplies textures that have no explicit map assignment.

- **Transforms and normals** keep corner samples attached to the corresponding vertices, including on reflected faces. When moving a vertex splits a warped face, the new triangles reuse the face's samples.
- **Extrude and Inset** keep the selected surface's samples and generate separate UV strips for the walls or rim. New strips start unpinned. Inspect and pack the islands before painting an atlas. Generated coordinates can overlap other islands.
- **Loop Cut** interpolates UVs and colors on each side of an edge independently. This keeps a split UV seam split. Existing pins stay with their source corners.
- **Bevel** samples the adjacent painted faces for the new edge strips. Inspect the generated UVs at the ends of a bevel before painting.
- **Separate** copies the layer setup to both pieces, including the render map. Unselected loose edges and points stay with the source.
- **Join** uses the active object's UV layout settings. Maps of the same kind with identical names share a layer. Different names get separate layers, even when the original numeric IDs matched. Missing colors start white and missing UVs start unmapped. A mesh can have up to eight UV maps and eight color layers, subject to its memory budget.

If Join would switch a texture to another UV map, the edit stops and reports the material. Check the map names and the texture's explicit assignment on both objects. For textures that follow the render map, choose matching render maps before joining. The originals stay intact if the operation fails.
