"""Written by Scripts/scripting/generate.py from Schemas/scripting-v1.json. Do not edit."""
from __future__ import annotations
from typing import Any, Literal, Mapping, Sequence, Tuple, Union

Vector = Tuple[float, float, float]
Quaternion = Tuple[float, float, float, float]
Color = Union[Tuple[float, float, float], Tuple[float, float, float, float]]

PROTOCOL = 1
PERMISSIONS = ('document.read', 'document.edit', 'mesh.read', 'mesh.edit', 'material.read', 'material.edit', 'modifier.read', 'modifier.edit', 'tools.run')
BATCH = 512

# The buffer fields of each command, which travel as base64.
BUFFERS = {
    ('mesh.read', 'result'): {'positions': 'f64x3', 'counts': 'u32', 'indices': 'u32', 'uvs': 'f32x2', 'colors': 'f32x4', 'materials': 'u32', 'edges': 'u32x2', 'edgeFlags': 'u32'},
    ('mesh.add', 'fields'): {'positions': 'f64x3', 'counts': 'u32', 'indices': 'u32', 'uvs': 'f32x2', 'colors': 'f32x4', 'materials': 'u32'},
    ('mesh.replace', 'fields'): {'positions': 'f64x3', 'counts': 'u32', 'indices': 'u32', 'uvs': 'f32x2', 'colors': 'f32x4', 'materials': 'u32'},
    ('mesh.positions', 'fields'): {'positions': 'f64x3'},
    ('mesh.paintColors', 'fields'): {'positions': 'f64x3'},
    ('rig.getWeights', 'result'): {'joints': 'u32', 'weights': 'f32x4', 'moreJoints': 'u32', 'moreWeights': 'f32x4'},
    ('rig.setWeights', 'fields'): {'joints': 'u32', 'weights': 'f32x4', 'moreJoints': 'u32', 'moreWeights': 'f32x4', 'indices': 'u32'},
}


class Commands:
    """Every command by its own name. Each one returns the result as a dictionary."""

    def command(self, op: str, **fields: Any) -> dict:
        raise NotImplementedError

    def capabilities(self) -> dict:
        """Lists what this build of MacPoly supports."""
        return self.command('capabilities', **{})

    def objects_list(self, *, offset: int | None = None, count: int | None = None) -> dict:
        """Lists the objects in the project, one page at a time."""
        return self.command('objects.list', **{"offset": offset, "count": count})

    def object_get(self, *, id: str) -> dict:
        """Reads one object's name, position, rotation, scale and parent."""
        return self.command('object.get', **{"id": id})

    def object_add(self, *, id: str, mesh_id: str, name: str, primitive: Literal["cube", "plane", "sphere", "cylinder", "cone", "torus", "circle", "geoSphere"], size: Vector | None = None) -> dict:
        """Adds a basic shape around its origin. size is its width, height and depth in meters, with the height 0 for a plane or circle. Without it each is 2 m wide, and a cube, sphere, cylinder or cone is 2 m high. A torus is 2.5 m wide and 0.5 m high."""
        return self.command('object.add', **{"id": id, "meshID": mesh_id, "name": name, "primitive": primitive, "size": size})

    def object_rename(self, *, id: str, name: str) -> dict:
        """Renames an object."""
        return self.command('object.rename', **{"id": id, "name": name})

    def object_transform(self, *, id: str, translation: Vector | None = None, rotation: Quaternion | None = None, degrees: Vector | None = None, scale: Vector | None = None) -> dict:
        """Moves, turns or scales an object. Values replace the current ones. degrees turn it around x, y and z, and rotation is a quaternion: give one of them."""
        return self.command('object.transform', **{"id": id, "translation": translation, "rotation": rotation, "degrees": degrees, "scale": scale})

    def object_parent(self, *, id: str, parent_id: str | None = None, preserve_world: bool | None = None) -> dict:
        """Puts an object under a parent, or takes it out when there is no parent."""
        return self.command('object.parent', **{"id": id, "parentID": parent_id, "preserveWorld": preserve_world})

    def object_visibility(self, *, ids: Sequence[str], visible: bool) -> dict:
        """Shows or hides objects in the view."""
        return self.command('object.visibility', **{"ids": ids, "visible": visible})

    def object_lock(self, *, ids: Sequence[str], locked: bool) -> dict:
        """Locks objects so that they cannot be changed, or unlocks them."""
        return self.command('object.lock', **{"ids": ids, "locked": locked})

    def object_collection(self, *, ids: Sequence[str], collection_id: str) -> dict:
        """Moves objects into a collection."""
        return self.command('object.collection', **{"ids": ids, "collectionID": collection_id})

    def objects_set(self, *, ids: Sequence[str], visible: bool | None = None, render_visible: bool | None = None, locked: bool | None = None, part: Literal["place", "light", "camera"] | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Sets the same values on many objects. Settings that are left out stay as they are on each. Objects without that part are named in skipped."""
        return self.command('objects.set', **{"ids": ids, "visible": visible, "renderVisible": render_visible, "locked": locked, "part": part, "settings": settings})

    def objects_material(self, *, ids: Sequence[str], slot: int | None = None, material_id: str | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Puts a material on many objects, or changes the materials they have. A material changes on every object that uses it."""
        return self.command('objects.material', **{"ids": ids, "slot": slot, "materialID": material_id, "settings": settings})

    def objects_modifier(self, *, ids: Sequence[str], kind: str, index: int | None = None, enabled: bool | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Changes one kind of modifier on many objects. Index counts from 0 among those of that kind."""
        return self.command('objects.modifier', **{"ids": ids, "kind": kind, "index": index, "enabled": enabled, "settings": settings})

    def scene_arrange(self, *, place: Literal["before", "after", "inside"], ids: Sequence[str] | None = None, collection_i_ds: Sequence[str] | None = None, to_object_id: str | None = None, to_collection_id: str | None = None) -> dict:
        """Orders, groups and parents rows of the scene list: before or after another row, or inside a collection or object. Nothing moves in the scene."""
        return self.command('scene.arrange', **{"ids": ids, "collectionIDs": collection_i_ds, "place": place, "toObjectID": to_object_id, "toCollectionID": to_collection_id})

    def object_remove(self, *, ids: Sequence[str]) -> dict:
        """Deletes objects and keeps their children."""
        return self.command('object.remove', **{"ids": ids})

    def collections_list(self, *, offset: int | None = None, count: int | None = None) -> dict:
        """Lists the collections in the project, one page at a time."""
        return self.command('collections.list', **{"offset": offset, "count": count})

    def collection_add(self, *, collection_id: str, name: str, parent_collection_id: str | None = None) -> dict:
        """Adds a collection, inside another one if you name it."""
        return self.command('collection.add', **{"collectionID": collection_id, "name": name, "parentCollectionID": parent_collection_id})

    def collection_set(self, *, collection_id: str, name: str | None = None, parent_collection_id: str | None = None, visible: bool | None = None, render_visible: bool | None = None, locked: bool | None = None) -> dict:
        """Renames, moves, shows, hides or locks a collection."""
        return self.command('collection.set', **{"collectionID": collection_id, "name": name, "parentCollectionID": parent_collection_id, "visible": visible, "renderVisible": render_visible, "locked": locked})

    def selection_get(self) -> dict:
        """Lists the selected objects. The last one is active."""
        return self.command('selection.get', **{})

    def selection_set(self, *, ids: Sequence[str]) -> dict:
        """Selects objects. The last one becomes active."""
        return self.command('selection.set', **{"ids": ids})

    def property_get(self, *, id: str, property: Literal["translation.x", "translation.y", "translation.z", "scale.x", "scale.y", "scale.z"]) -> dict:
        """Reads one number, such as translation.x."""
        return self.command('property.get', **{"id": id, "property": property})

    def property_set(self, *, id: str, property: Literal["translation.x", "translation.y", "translation.z", "scale.x", "scale.y", "scale.z"], value: float) -> dict:
        """Sets one number, such as translation.x."""
        return self.command('property.set', **{"id": id, "property": property, "value": value})

    def mesh_read(self, *, id: str, include: Sequence[str] | None = None) -> dict:
        """Reads the geometry of an object."""
        return self.command('mesh.read', **{"id": id, "include": include})

    def mesh_add(self, *, id: str, mesh_id: str, name: str, positions: Sequence[float], counts: Sequence[int], indices: Sequence[int], uvs: Sequence[float] | None = None, colors: Sequence[float] | None = None, materials: Sequence[int] | None = None) -> dict:
        """Adds an object with its own geometry."""
        return self.command('mesh.add', **{"id": id, "meshID": mesh_id, "name": name, "positions": positions, "counts": counts, "indices": indices, "uvs": uvs, "colors": colors, "materials": materials})

    def mesh_replace(self, *, id: str, positions: Sequence[float], counts: Sequence[int], indices: Sequence[int], uvs: Sequence[float] | None = None, colors: Sequence[float] | None = None, materials: Sequence[int] | None = None) -> dict:
        """Replaces the geometry of an object."""
        return self.command('mesh.replace', **{"id": id, "positions": positions, "counts": counts, "indices": indices, "uvs": uvs, "colors": colors, "materials": materials})

    def mesh_positions(self, *, id: str, positions: Sequence[float]) -> dict:
        """Moves the points of a mesh without changing its faces."""
        return self.command('mesh.positions', **{"id": id, "positions": positions})

    def mesh_edit(self, *, id: str, operation: str, part: str | None = None, vertices: Sequence[int] | None = None, edges: Sequence[int] | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Runs one mesh operation, such as extrude or bevel, on part of a mesh. Pick the part in words with part. Which part, in words: top, bottom, left, right, front, back or sides, also with rim, as in "top rim". "vertical edges", "sharp edges", "open edges", "edges between top and sides", "faces facing up", "upper half", "above 80%", "material Oak", "group Lip", "bone Head", "near Handle within 0.02". Join with and, narrow with on, leave out with except. Front is +Z in the object's own axes."""
        return self.command('mesh.edit', **{"id": id, "operation": operation, "part": part, "vertices": vertices, "edges": edges, "faces": faces, "target": target, "settings": settings})

    def mesh_reduce(self, *, id: str, triangles: int, protect: Sequence[str] | None = None, protection: float | None = None, symmetric: bool | None = None) -> dict:
        """Brings a mesh down to a number of triangles and keeps its outline, maps, materials and bone weights."""
        return self.command('mesh.reduce', **{"id": id, "triangles": triangles, "protect": protect, "protection": protection, "symmetric": symmetric})

    def mesh_layers(self, *, id: str) -> dict:
        """Lists the UV maps and color layers of a mesh."""
        return self.command('mesh.layers', **{"id": id})

    def mesh_add_layer(self, *, id: str, layer: Literal["uv", "color"], name: str) -> dict:
        """Adds a UV map or color layer and makes it the one to edit. A UV map starts as a copy of the present one."""
        return self.command('mesh.addLayer', **{"id": id, "layer": layer, "name": name})

    def mesh_set_layer(self, *, id: str, layer: Literal["uv", "color"], layer_id: int, name: str | None = None, index: int | None = None, active: bool | None = None, render: bool | None = None) -> dict:
        """Renames or moves a UV map or color layer, or makes it the one to edit or to render."""
        return self.command('mesh.setLayer', **{"id": id, "layer": layer, "layerID": layer_id, "name": name, "index": index, "active": active, "render": render})

    def mesh_remove_layer(self, *, id: str, layer: Literal["uv", "color"], layer_id: int) -> dict:
        """Removes a UV map or color layer."""
        return self.command('mesh.removeLayer', **{"id": id, "layer": layer, "layerID": layer_id})

    def mesh_paint_colors(self, *, id: str, positions: Sequence[float], radius: float, color: Vector | None = None, strength: float | None = None, hardness: float | None = None, mode: Literal["paint", "erase", "smooth"] | None = None, whole_faces: bool | None = None, mirror: bool | None = None, faces: Sequence[int] | None = None, palette_color: str | None = None) -> dict:
        """Paints the colors that a mesh carries itself, along a line of places on its surface in world meters. No image or UV map is needed. Colors are linear. paletteColor names a color of the palette instead. wholeFaces gives each face one flat color."""
        return self.command('mesh.paintColors', **{"id": id, "positions": positions, "radius": radius, "color": color, "strength": strength, "hardness": hardness, "mode": mode, "wholeFaces": whole_faces, "mirror": mirror, "faces": faces, "paletteColor": palette_color})

    def mesh_fill_colors(self, *, id: str, color: Vector, faces: Sequence[int] | None = None) -> dict:
        """Fills a mesh, or some of its faces, with one linear color."""
        return self.command('mesh.fillColors', **{"id": id, "color": color, "faces": faces})

    def physics_refine(self, *, id: str) -> dict:
        """Splits the faces of cloth or a soft body that has too few to bend."""
        return self.command('physics.refine', **{"id": id})

    def light_add(self, *, id: str, name: str, kind: Literal["directional", "point", "spot", "area"], translation: Vector | None = None, look_at: Vector | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Adds a light. The strength of a directional light is in lux and starts at 5. A point light starts at 50 and a spot at 80, in candela. An area light starts at 18, and is 2 m by 1.5 m."""
        return self.command('light.add', **{"id": id, "name": name, "kind": kind, "translation": translation, "lookAt": look_at, "settings": settings})

    def light_set(self, *, id: str, settings: Mapping[str, Any]) -> dict:
        """Changes a light. Settings that are left out stay as they are."""
        return self.command('light.set', **{"id": id, "settings": settings})

    def camera_add(self, *, id: str, name: str, translation: Vector | None = None, look_at: Vector | None = None, active: bool | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Adds a camera. Pictures use it from then on, unless active is false."""
        return self.command('camera.add', **{"id": id, "name": name, "translation": translation, "lookAt": look_at, "active": active, "settings": settings})

    def camera_set(self, *, id: str, active: bool | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Changes a camera, or makes it the one that pictures use. Settings that are left out stay as they are."""
        return self.command('camera.set', **{"id": id, "active": active, "settings": settings})

    def object_look_at(self, *, id: str, look_at: Vector) -> dict:
        """Points a light or a camera at a place. Other objects turn the side to it that faces away from you in the front view."""
        return self.command('object.lookAt', **{"id": id, "lookAt": look_at})

    def volume_add(self, *, id: str, name: str, kind: Literal["smoke", "fire", "fog"], translation: Vector | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Adds a box of smoke, fire or fog, on the ground unless you place it. Fog shows at once. Smoke and fire need an emitter and the tool volume_bake."""
        return self.command('volume.add', **{"id": id, "name": name, "kind": kind, "translation": translation, "settings": settings})

    def volume_set(self, *, id: str, kind: Literal["smoke", "fire", "fog"] | None = None, keep: Sequence[str] | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Changes smoke, fire or fog. Settings that are left out stay as they are. With a new size, keep names sides of the box that stay in place."""
        return self.command('volume.set', **{"id": id, "kind": kind, "keep": keep, "settings": settings})

    def volume_emitter(self, *, id: str, source_id: str, enabled: bool | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Lets a mesh give off smoke or fire, or changes how it does."""
        return self.command('volume.emitter', **{"id": id, "sourceID": source_id, "enabled": enabled, "settings": settings})

    def volume_obstacle(self, *, id: str, source_id: str, enabled: bool | None = None) -> dict:
        """Lets smoke or fire flow around a mesh."""
        return self.command('volume.obstacle', **{"id": id, "sourceID": source_id, "enabled": enabled})

    def volume_remove_source(self, *, id: str, source_id: str) -> dict:
        """Takes a mesh out of the emitters and obstacles of smoke or fire."""
        return self.command('volume.removeSource', **{"id": id, "sourceID": source_id})

    def particles_set(self, *, id: str, starter: Literal["sparks", "droplets", "snow", "bubbles", "embers", "burst"] | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Lets a mesh give off particles, or changes them. A starter sets everything at once, and settings change it further."""
        return self.command('particles.set', **{"id": id, "starter": starter, "settings": settings})

    def particles_remove(self, *, id: str) -> dict:
        """Stops a mesh from giving off particles."""
        return self.command('particles.remove', **{"id": id})

    def force_add(self, *, id: str, name: str, kind: Literal["wind", "vortex", "attraction", "turbulence"], near_id: str | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Adds wind, a vortex, an attraction or turbulence. With nearID it stands beside that object, and wind blows toward it."""
        return self.command('force.add', **{"id": id, "name": name, "kind": kind, "nearID": near_id, "settings": settings})

    def force_set(self, *, id: str, kind: Literal["wind", "vortex", "attraction", "turbulence"] | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Changes a force, or turns an empty object into one."""
        return self.command('force.set', **{"id": id, "kind": kind, "settings": settings})

    def force_remove(self, *, id: str) -> dict:
        """Makes a force a plain empty object again."""
        return self.command('force.remove', **{"id": id})

    def shatter_break_(self, *, id: str, settings: Mapping[str, Any] | None = None) -> dict:
        """Breaks a closed mesh into solid pieces that are ready for physics, and hides the original."""
        return self.command('shatter.break', **{"id": id, "settings": settings})

    def shatter_set(self, *, id: str, settings: Mapping[str, Any]) -> dict:
        """Changes the strength or the mass of shattered pieces that hold together. Name a piece or the original."""
        return self.command('shatter.set', **{"id": id, "settings": settings})

    def shatter_restore(self, *, id: str) -> dict:
        """Deletes the pieces and brings the original back as it was."""
        return self.command('shatter.restore', **{"id": id})

    def rigs_list(self) -> dict:
        """Lists the armatures in the project."""
        return self.command('rigs.list', **{})

    def object_attach_to_bone(self, *, ids: Sequence[str], skeleton_id: str, bone_id: str, place: Literal["keep", "bone", "hand"] | None = None, clip_id: str | None = None, frame: int | None = None) -> dict:
        """Puts objects on a bone, such as a sword in a hand. They stay where they are, move onto the bone when place is bone, or go into the closed hand when place is hand."""
        return self.command('object.attachToBone', **{"ids": ids, "skeletonID": skeleton_id, "boneID": bone_id, "place": place, "clipID": clip_id, "frame": frame})

    def object_pick_up(self, *, ids: Sequence[str], skeleton_id: str, bone_id: str, place: Literal["keep", "bone", "hand"] | None = None, clip_id: str | None = None, frame: int | None = None) -> dict:
        """Lets a bone take objects from a frame on."""
        return self.command('object.pickUp', **{"ids": ids, "skeletonID": skeleton_id, "boneID": bone_id, "place": place, "clipID": clip_id, "frame": frame})

    def object_let_go(self, *, ids: Sequence[str], clip_id: str | None = None, frame: int | None = None) -> dict:
        """Lets go of objects from a frame on. They stay where they are at that frame."""
        return self.command('object.letGo', **{"ids": ids, "clipID": clip_id, "frame": frame})

    def object_detach_from_bone(self, *, ids: Sequence[str], clip_id: str | None = None, frame: int | None = None) -> dict:
        """Takes objects off their bone for the whole animation, and leaves them where they are at the frame."""
        return self.command('object.detachFromBone', **{"ids": ids, "clipID": clip_id, "frame": frame})

    def rig_get(self, *, skeleton_id: str) -> dict:
        """Lists the bones, bone groups, saved poses, IK chains and driven shapes of an armature."""
        return self.command('rig.get', **{"skeletonID": skeleton_id})

    def rig_remove(self, *, skeleton_id: str) -> dict:
        """Deletes an armature. Meshes bound to it keep their shape."""
        return self.command('rig.remove', **{"skeletonID": skeleton_id})

    def rig_lock_bone(self, *, skeleton_id: str, bone_id: str, locked: bool) -> dict:
        """Protects the weights of a bone from changes, or frees them."""
        return self.command('rig.lockBone', **{"skeletonID": skeleton_id, "boneID": bone_id, "locked": locked})

    def rig_get_weights(self, *, id: str) -> dict:
        """Reads which bones move each point of a mesh. joints and weights hold four numbers for each point, in the order of mesh.read, and joints counts the bones from 0. When points follow more than four bones, moreJoints and moreWeights hold four more numbers for each point."""
        return self.command('rig.getWeights', **{"id": id})

    def rig_set_weights(self, *, id: str, skeleton_id: str, bones: Sequence[str], joints: Sequence[int], weights: Sequence[float], more_joints: Sequence[int] | None = None, more_weights: Sequence[float] | None = None, indices: Sequence[int] | None = None) -> dict:
        """Sets exact weights in the form that rig.getWeights gives. indices names some points, counted from 0, and the others keep theirs. Without it there are weights for every point. moreJoints and moreWeights are for points with five to eight bones, and leaving them out gives each point up to four."""
        return self.command('rig.setWeights', **{"id": id, "skeletonID": skeleton_id, "bones": bones, "joints": joints, "weights": weights, "moreJoints": more_joints, "moreWeights": more_weights, "indices": indices})

    def rig_reduce_bones(self, *, skeleton_id: str, bones: Sequence[str], count: int | None = None) -> dict:
        """Takes bones away for a game, in one undo step. What they pulled on goes to the bones around them that move most alike, and every clip keeps its look. Without count, all the bones that are named go. With count, at most that many of them stay, and MacPoly removes the ones that show the least. shift says how far the surface moves at most, in meters, and is missing when no clip moves the armature. Bones that a goal, a grip or an attached object needs are refused."""
        return self.command('rig.reduceBones', **{"skeletonID": skeleton_id, "bones": bones, "count": count})

    def rig_parent_bone(self, *, skeleton_id: str, bone_id: str, parent_bone_id: str | None = None) -> dict:
        """Puts a bone under another bone without moving it. Leave parentBoneID out for a root bone."""
        return self.command('rig.parentBone', **{"skeletonID": skeleton_id, "boneID": bone_id, "parentBoneID": parent_bone_id})

    def rig_mirror_bone(self, *, skeleton_id: str, bone_id: str) -> dict:
        """Copies a bone and those below it to the other side."""
        return self.command('rig.mirrorBone', **{"skeletonID": skeleton_id, "boneID": bone_id})

    def rig_group(self, *, skeleton_id: str, operation: Literal["add", "update", "remove", "ready", "colors", "showAll"] | None = None, group_id: str | None = None, name: str | None = None, bones: Sequence[str] | None = None, group_color: Literal["blue", "teal", "violet", "yellow", "red", "gray", "none"] | None = None, visible: bool | None = None) -> dict:
        """Changes the groups that color and hide bones for the person who poses. ready adds groups for body, arms, legs and more next to the ones that are there, colors gives groups their colors while none has one, showAll shows every bone, and add, update and remove work on one group. bones replaces what is in the group. Hidden bones keep working."""
        return self.command('rig.group', **{"skeletonID": skeleton_id, "operation": operation, "groupID": group_id, "name": name, "bones": bones, "groupColor": group_color, "visible": visible})

    def rig_remove_pose(self, *, skeleton_id: str, pose_id: str) -> dict:
        """Deletes a saved pose."""
        return self.command('rig.removePose', **{"skeletonID": skeleton_id, "poseID": pose_id})

    def rig_match_ik(self, *, skeleton_id: str, ik_id: str, value: float | None = None) -> dict:
        """Hands bones over to IK (value 1) or back to their own turns (value 0) without a jump."""
        return self.command('rig.matchIK', **{"skeletonID": skeleton_id, "ikID": ik_id, "value": value})

    def rig_remove_ik(self, *, skeleton_id: str, ik_id: str) -> dict:
        """Removes an IK chain."""
        return self.command('rig.removeIK', **{"skeletonID": skeleton_id, "ikID": ik_id})

    def rig_drive_shape(self, *, skeleton_id: str, id: str, shape_key_id: str, bone_id: str | None = None, rotation: Quaternion | None = None, falloff_degrees: float | None = None, value: float | None = None, enabled: bool | None = None) -> dict:
        """Lets the turn of a bone bring in a shape. Without a rotation, the bone's present pose brings it in fully. Set enabled to false to stop."""
        return self.command('rig.driveShape', **{"skeletonID": skeleton_id, "id": id, "shapeKeyID": shape_key_id, "boneID": bone_id, "rotation": rotation, "falloffDegrees": falloff_degrees, "value": value, "enabled": enabled})

    def character_add(self, *, id: str, skeleton_id: str, name: str, build: Literal["hero", "tall", "small", "stocky", "realistic"] | None = None, height: float | None = None, head: float | None = None, legs: float | None = None, width: float | None = None, detail: Literal["lowPoly", "medium", "high", "highest"] | None = None, face_style: Literal["natural", "anime"] | None = None, skin: Color | None = None, hair: Color | None = None, top: Color | None = None, bottom: Color | None = None, shoes: Color | None = None, eyes: Color | None = None, lips: Color | None = None, belt: Color | None = None, eye_whites: Color | None = None, pupils: Color | None = None, brows: Color | None = None, mouth: Color | None = None, nails: Color | None = None, hands: Literal["full", "simple"] | None = None, hand_size: float | None = None, finger_length: float | None = None, finger_thickness: float | None = None, knuckles: float | None = None, nail_length: float | None = None, expressions: bool | None = None, blinks: bool | None = None, translation: Vector | None = None, turn_degrees: float | None = None, moves: Sequence[str] | None = None, style: Literal["natural", "bouncy", "heavy"] | None = None, speed: float | None = None, fps: int | None = None) -> dict:
        """Adds a character with bones, weights, colors and ready moves. Its feet stay flat and do not slide. The detail goes from lowPoly, about 820 triangles, to highest, with separate fingers and about 250,000. The face gets shape keys with the names of ARKit, such as eyeBlinkLeft and jawOpen, unless expressions is false, and blinks by itself unless blinks is false. The faceStyle anime gives a drawn face on a grown-up body, which character.face can shape. From medium detail on, hands is full, with a bone for every finger joint, unless you choose simple. Colors are linear."""
        return self.command('character.add', **{"id": id, "skeletonID": skeleton_id, "name": name, "build": build, "height": height, "head": head, "legs": legs, "width": width, "detail": detail, "faceStyle": face_style, "skin": skin, "hair": hair, "top": top, "bottom": bottom, "shoes": shoes, "eyes": eyes, "lips": lips, "belt": belt, "eyeWhites": eye_whites, "pupils": pupils, "brows": brows, "mouth": mouth, "nails": nails, "hands": hands, "handSize": hand_size, "fingerLength": finger_length, "fingerThickness": finger_thickness, "knuckles": knuckles, "nailLength": nail_length, "expressions": expressions, "blinks": blinks, "translation": translation, "turnDegrees": turn_degrees, "moves": moves, "style": style, "speed": speed, "fps": fps})

    def character_hair(self, *, id: str, skeleton_id: str, style: Literal["short", "swept", "spiky", "curly", "bob", "long", "ponytail", "bun", "braid", "twin_braids", "flowing", "layered", "high_ponytail", "ribbon_braids"] | None = None, finish: Literal["locks", "cards", "strands"] | None = None, length: float | None = None, volume: float | None = None, parting: float | None = None, curl: float | None = None, mess: float | None = None, density: float | None = None, seed: int | None = None, color: Color | None = None, layers: Sequence[Mapping[str, Any]] | None = None, picture: Mapping[str, Any] | None = None, swing: float | None = None, stiffness: float | None = None, over_eyes: float | None = None, shine_height: float | None = None, shine_strength: float | None = None, darkness: float | None = None, ribbon_color: Color | None = None) -> dict:
        """Gives a character hair that follows its head and goes out to games with it, or changes hair that this command made. Use the ID of that hair to change it. Leave out what should stay. Locks are solid and suit low-poly characters, cards are strips with a picture of strands, and strands are fine hairs for pictures, which games do not get. Color is linear. twin_braids, flowing, layered, high_ponytail, ribbon_braids are drawn in layers of pointed locks and braids. The reply lists their layers, and layers changes them: {name, rename, like, remove, kind: locks, braid or bow, guides, traced, mirrored, ribbon, seed, locks, length, width, thickness, taper, fold, smoothing, bend, twist, curl, split, strays, spread, bunch, mess, depth, gaps, shine, plaits, lines, roundness, tuft}. A new name makes a layer from guides, or from the layer named in like. Braids and long locks get bones of their own. swing goes from 0, fixed to the head, to 1, and stiffness from 0, loose, to 1, springy. overEyes is how much of the eyes the hair may cover: at 0 every lock ends above them or bends around them, also on a head with other eyes, and 1 lets it fall as drawn. A new drawn style has 0.3. shineHeight is how high the band of light runs, from 0 over the fringe to 1 near the top, shineStrength how bright it is, from 0 like the hair to 1 white, and darkness how dark gaps, roots and undersides are, from 0 like the hair to 1 black. The band is as wide as shine says in each layer, and gaps opens dark gaps between its locks. ribbonColor colors the ribbons. Drawn hair starts with clean tones and ink lines, which material settings can change. A guide is a list of points [x, y, z] from root to tip. 1 is the height of the head, 0 its middle, x goes to its left, y up and z to the face. To draw hair after a picture, say in picture where its head stands: {center: [x, y] in pixels from the upper left corner, size: pixels from chin to crown, turn, nod, lean in degrees}. Then traced takes lines over the picture instead of guides, with points [x, y], [x, y, lift] or [x, y, lift, depth]. They lie lift over the skin, 0.1 unless given, or at a depth toward whoever looks, counted from the middle of the head, for hair that hangs free. locks: How many locks follow each guide. length: How long the hair is, as a share of its guides. 1 ends where they end. On a bow, sets the length of the tails. width: Half the width of a lock or braid, or the size of a bow. 1 is the height of the head. thickness: How thick a lock, braid or bow loop is. 1 is the height of the head. taper: 0 stays wide and closes in a short point, 1 narrows all the way. fold: Soften the bow loops, deepen the pleats and let one tail fall farther. smoothing: Round the turns of a lock and add detail along its curve. 0 follows the original guide. The root and tip stay in place. bend: How far a lock swings to one side and back on its way. twist: How often a lock turns around itself. A braid turns its front to one side instead: 0.25 is a quarter turn. curl: 0 is straight, 1 winds in ringlets. split: Into how many points the tip of a lock divides. strays: Fine strands that leave each guide and go their own way. spread: How far the locks of a guide lie apart at the root. bunch: How far the locks of a guide come together at the tip. mess: How far the locks differ in length and place. depth: How much of the hair takes the darker tone: roots, undersides and locks below others. gaps: How wide the dark gaps between locks are. They begin wide at the root and run out toward the tip. shine: How tall the band of light across the locks is. 0 leaves it out. plaits: How often the strands of a braid cross. lines: How densely fine drawn lines run along each strand of a braid. They add no triangles. roundness: How round the links of a braid are. 0 takes the fewest triangles, for games, and 1 is for pictures from close by. tuft: How long the loose end of a braid is. 1 is the height of the head."""
        return self.command('character.hair', **{"id": id, "skeletonID": skeleton_id, "style": style, "finish": finish, "length": length, "volume": volume, "parting": parting, "curl": curl, "mess": mess, "density": density, "seed": seed, "color": color, "layers": layers, "picture": picture, "swing": swing, "stiffness": stiffness, "overEyes": over_eyes, "shineHeight": shine_height, "shineStrength": shine_strength, "darkness": darkness, "ribbonColor": ribbon_color})

    def character_face(self, *, id: str, preset: Literal["classic", "fighter", "gentle", "resolute", "defiant", "atelier"] | None = None, settings: Mapping[str, Any] | None = None, look: Literal["calm", "smirk", "fierce"] | None = None, amount: float | None = None, reset: bool | None = None) -> dict:
        """Shapes the face of a character that was added with faceStyle anime, or gives it a look. Changes made by hand stay. Each setting goes from -1 to 1, and 0 is the plain style. The settings are faceLength, faceWidth, jaw, chin, cheeks, definition, eyeWidth, eyeHeight, eyeTilt, eyeSpacing, eyeLevel, upperLid, lashes, lashTips, lowerLashes, iris, highlight, browHeight, browTilt, browArch, browThickness, noseSize, noseLevel, noseShade, mouthWidth, mouthLevel, lips, lipColor, blush. A preset is a face to start from, and the settings change it further. What is not named stays, unless reset or a preset is given. The amount of a look goes from 0 to 1."""
        return self.command('character.face', **{"id": id, "preset": preset, "settings": settings, "look": look, "amount": amount, "reset": reset})

    def character_blink(self, *, id: str, enabled: bool | None = None) -> dict:
        """Lets a face blink by itself about every four seconds, or stops it with enabled set to false. The mesh needs a shape that closes the eyes, with blink in its name. New characters blink already."""
        return self.command('character.blink', **{"id": id, "enabled": enabled})

    def character_ruffle(self, *, id: str, skeleton_id: str, place: Literal["waist", "neck", "sleeves", "wrists"] | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Gathers cloth into folds around a character: a layered skirt at the waist, a frilled collar at the neck, puffed sleeves, or cuffs at the wrists. It fits every body and its clothes, and moves with the bones. Put clothes on first. Use the ID of a ruffle to change it, and leave out what should stay. Settings: style (layeredSkirt, cardSkirt, overskirt, heavyCloth, coatTails, collar, sleeves, cuffs, a finished look to begin with), layers (1 to 8), length (0.3 to 2), fullness (1.1 to 4), depth (0 to 1), evenness (0 to 1), flare (0 to 1), rise (0 to 0.8), opening (0 to 0.92), points (0 to 1), facing (-180 to 180), slit (0 to 0.9), spread (0.15 to 1), top (0.15 to 0.8), start (-0.5 to 3), lift (0 to 1), swirl (-1 to 1), gathers (0 to 1), creases (0 to 1), waves (0 to 1), laceDepth (0.2 to 1.5), bloomersLength (0.8 to 1.9), tails (0 to 0.9), border (0 to 1), over (0 to 9), swing (0 to 1), stiffness (0 to 1), symbolSize (0.5 to 1.4), symbolRows (0 to 1), edge (plain, folded, lace), print (none, cardSuits, trim, dots, stripes, checks), symbols (texts such as heart 1 -20 0.5 0.8 for the symbol, its tier, angle, height and size), stitches (true or false), bloomers (true or false, short ones under a skirt that keep hips and upper thighs covered), color and trim (linear red, green, blue), seed, and triangles as a limit, where 0 takes it away."""
        return self.command('character.ruffle', **{"id": id, "skeletonID": skeleton_id, "place": place, "settings": settings})

    def character_hands(self, *, skeleton_id: str, side: Literal["left", "right", "both"] | None = None, pose: Literal["rest", "relaxed", "open", "fist", "point", "hip", "hold", "pinch"] | None = None, toward: Literal["rest", "relaxed", "open", "fist", "point", "hip", "hold", "pinch"] | None = None, amount: float | None = None, curl: float | None = None, spread: float | None = None, thumb: float | None = None, grip_id: str | None = None, grasp: Literal["auto", "around", "pinch", "between"] | None = None, wrist: bool | None = None, clip_id: str | None = None, frame: int | None = None) -> dict:
        """Poses the fingers of a character with full hands, or closes them around the object gripID until each finger touches it. pose is blended with toward by amount, from 0 to 1. curl, spread and thumb go on top, from -1 to 1. Without a clip the pose holds in the still pose and in every clip that moves these fingers. With a clip and a frame it sets one key. With gripID the palm goes to the object first: what a hand carries settles into it and keeps its direction, and to anything else the hand moves with its arm. The pose hip lays the palm on the side of the waist, in the clip, or in the still pose without one. wrist false moves only the fingers. grasp says how to hold gripID: pinch between the tips of thumb and index finger, between with index and middle finger, around with the whole hand, or auto, which pinches what is thinner than about a centimeter. With a pinch, curl and spread move only the free fingers."""
        return self.command('character.hands', **{"skeletonID": skeleton_id, "side": side, "pose": pose, "toward": toward, "amount": amount, "curl": curl, "spread": spread, "thumb": thumb, "gripID": grip_id, "grasp": grasp, "wrist": wrist, "clipID": clip_id, "frame": frame})

    def character_dress(self, *, skeleton_id: str, outfit: Literal["everyday", "explorer", "rider", "winter"] | None = None, pieces: Sequence[str] | None = None, take_off: Sequence[str] | None = None, looseness: float | None = None, length: float | None = None, sleeves: float | None = None, boot_shape: Literal["soft", "heeled"] | None = None, shirt_shape: Literal["plain", "blouse"] | None = None, color: Color | None = None, trim: Color | None = None, triangles: int | None = None, replace: bool | None = None) -> dict:
        """Dresses a character in clothes that fit its body, bend with it and go out to games with it. Name an outfit, or pieces: trousers, shirt, boots, jacket, hat, gloves. What it wears already stays on, unless replace is true. The settings change the pieces that are named, or all it wears. bootShape heeled gives boots a block heel, a slim ankle and a worn toe. shirtShape blouse gives a shirt a tucked hem and gathered button front. Colors are linear."""
        return self.command('character.dress', **{"skeletonID": skeleton_id, "outfit": outfit, "pieces": pieces, "takeOff": take_off, "looseness": looseness, "length": length, "sleeves": sleeves, "bootShape": boot_shape, "shirtShape": shirt_shape, "color": color, "trim": trim, "triangles": triangles, "replace": replace})

    def character_strap(self, *, skeleton_id: str, id: str | None = None, strap_set: Literal["corset", "shoulders", "belt", "thigh", "cuffs", "bracers", "boots"] | None = None, strap: Mapping[str, Any] | None = None, remove: bool | None = None) -> dict:
        """Puts belts, straps, cuffs and boot lacing on a character, over its clothes. They bend with it and go out to games with it. Dress it first. strapSet adds a ready set. strap adds one strap, or changes the one that id names; an unused id becomes the new strap's. What is left out stays. remove takes off that strap, or all. strap is {name, form, part, height, span, sweep, tilt, lean, turn, points, closed, width, thickness, edge, overlap, holes, stitched, eyelets, bow, panels, dip, fittings, leather, metal, thread, detail}. form is strap or lacing or corset or sole. part is neck, chest, waist, hips, corset, left_upper_arm, right_upper_arm, left_forearm, right_forearm, left_shoulder, right_shoulder, left_foot, right_foot, left_thigh, right_thigh, left_shin, right_shin. height goes from 0 to 1 up the part. span 0 goes around the part, and more goes up along it, which a lacing needs. Over a shoulder, span is how far down both ends reach. sweep 360 closes, and fewer degrees leave a strap open around turn. A corset has panels, and dip is how far its lower edge comes to a point in front. The width of a corset or a sole is its height. turn is where it closes, in degrees from the front toward the left. Sizes are in meters. fittings are {kind, place, size, count, spacing}, with place from 0 to 1 along the strap and kind buckle, loop, rivet, ring, pouch, vial, key, watch, tail. Colors look like #6b4a2f. Each hanging piece turns on a bone of its own, named under hooks."""
        return self.command('character.strap', **{"skeletonID": skeleton_id, "id": id, "strapSet": strap_set, "strap": strap, "remove": remove})

    def character_moves(self, *, skeleton_id: str, name: str | None = None, moves: Sequence[str] | None = None, style: Literal["natural", "bouncy", "heavy"] | None = None, speed: float | None = None, fps: int | None = None, replace: bool | None = None) -> dict:
        """Gives an armature of a person ready moves, worked out for its own legs: idle, walk, run, jump, attack, frontFlip, backFlip, sideFlip, wave, nod, shakeHead, point, cheer, sitDown, talk, dance, swordReady, swordSlash, twoHandReady, twoHandChop, bowReady, bowShot, staffReady, staffStrike, shoulderCarry, carryWalk, rifleReady, rifleAim, rifleFire, rifleReload, rifleRun, pistolReady, pistolAim, pistolFire, pistolReload, pistolRun. Leave moves out for the first five. The clip of sitDown stays seated, and its seat is how high a chair has to be and how far behind, in meters. Weapon moves also return the grip: where a handle goes in the right hand. Gun moves return gunGrip: how the gun lies in the hand and where its parts are, in meters."""
        return self.command('character.moves', **{"skeletonID": skeleton_id, "name": name, "moves": moves, "style": style, "speed": speed, "fps": fps, "replace": replace})

    def character_gun(self, *, skeleton_id: str, ids: Sequence[str], gun: Literal["rifle", "pistol"], moves: Sequence[str] | None = None, style: Literal["natural", "bouncy", "heavy"] | None = None, speed: float | None = None, fps: int | None = None, replace: bool | None = None) -> dict:
        """Makes a rifle or a pistol that fits a character, puts it in its right hand and writes its moves: ready, aim, fire, reload and run. The bolt or slide and the magazine move in the clips. Give three new IDs: for the gun, its bolt or slide, and its magazine. A gun of this kind in the hand is used again, and a gun of the other kind is hidden."""
        return self.command('character.gun', **{"skeletonID": skeleton_id, "ids": ids, "gun": gun, "moves": moves, "style": style, "speed": speed, "fps": fps, "replace": replace})

    def animal_add(self, *, id: str, skeleton_id: str, name: str, animal: Literal["dog", "horse", "deer"] | None = None, height: float | None = None, length: float | None = None, legs: float | None = None, neck: float | None = None, neck_angle: float | None = None, head: float | None = None, head_angle: float | None = None, snout: float | None = None, ears: float | None = None, tail: float | None = None, tail_width: float | None = None, tail_angle: float | None = None, width: float | None = None, cannon: float | None = None, hooves: bool | None = None, mane: bool | None = None, antlers: bool | None = None, coat: Color | None = None, belly: Color | None = None, hair: Color | None = None, feet: Color | None = None, nose: Color | None = None, eyes: Color | None = None, ear_fur: Color | None = None, horn: Color | None = None, translation: Vector | None = None, turn_degrees: float | None = None, moves: Sequence[str] | None = None, speed: float | None = None, fps: int | None = None) -> dict:
        """Adds a four-legged animal with bones, weights, colors and moves. The dog, the horse and the deer are one body with other numbers, so set some to get another animal. Lengths are shares of the shoulder height, and angles are in degrees. Colors are linear."""
        return self.command('animal.add', **{"id": id, "skeletonID": skeleton_id, "name": name, "animal": animal, "height": height, "length": length, "legs": legs, "neck": neck, "neckAngle": neck_angle, "head": head, "headAngle": head_angle, "snout": snout, "ears": ears, "tail": tail, "tailWidth": tail_width, "tailAngle": tail_angle, "width": width, "cannon": cannon, "hooves": hooves, "mane": mane, "antlers": antlers, "coat": coat, "belly": belly, "hair": hair, "feet": feet, "nose": nose, "eyes": eyes, "earFur": ear_fur, "horn": horn, "translation": translation, "turnDegrees": turn_degrees, "moves": moves, "speed": speed, "fps": fps})

    def animal_shape(self, *, id: str, animal: Literal["dog", "horse", "deer"] | None = None, height: float | None = None, length: float | None = None, legs: float | None = None, neck: float | None = None, neck_angle: float | None = None, head: float | None = None, head_angle: float | None = None, snout: float | None = None, ears: float | None = None, tail: float | None = None, tail_width: float | None = None, tail_angle: float | None = None, width: float | None = None, cannon: float | None = None, hooves: bool | None = None, mane: bool | None = None, antlers: bool | None = None, coat: Color | None = None, belly: Color | None = None, hair: Color | None = None, feet: Color | None = None, nose: Color | None = None, eyes: Color | None = None, ear_fur: Color | None = None, horn: Color | None = None) -> dict:
        """Changes the shape, size or colors of an animal from animal.add. What you leave out stays. Naming an animal starts from its usual numbers. The place, the bones, the materials and the clips stay, and its moves are made again for the new legs."""
        return self.command('animal.shape', **{"id": id, "animal": animal, "height": height, "length": length, "legs": legs, "neck": neck, "neckAngle": neck_angle, "head": head, "headAngle": head_angle, "snout": snout, "ears": ears, "tail": tail, "tailWidth": tail_width, "tailAngle": tail_angle, "width": width, "cannon": cannon, "hooves": hooves, "mane": mane, "antlers": antlers, "coat": coat, "belly": belly, "hair": hair, "feet": feet, "nose": nose, "eyes": eyes, "earFur": ear_fur, "horn": horn})

    def animal_moves(self, *, skeleton_id: str, name: str | None = None, moves: Sequence[str] | None = None, speed: float | None = None, fps: int | None = None, replace: bool | None = None) -> dict:
        """Gives an animal from animal.add its moves, worked out for its own legs: idle, walk, trot, run, turnLeft, turnRight. Leave moves out for all of them."""
        return self.command('animal.moves', **{"skeletonID": skeleton_id, "name": name, "moves": moves, "speed": speed, "fps": fps, "replace": replace})

    def motion_check(self, *, skeleton_id: str, clip_id: str | None = None, speed: float | None = None) -> dict:
        """Tells how fast a game has to move the character in each clip, and finds sliding feet, loops that jump, flights that fall too fast or too slowly, and gaps at joints."""
        return self.command('motion.check', **{"skeletonID": skeleton_id, "clipID": clip_id, "speed": speed})

    def motion_transfer(self, *, skeleton_id: str, source_skeleton_id: str, clip_id: str, name: str | None = None, tempo: Literal["natural", "recorded"] | None = None, travel: Literal["keep", "onTheSpot", "overGround"] | None = None, faces_forward: bool | None = None, plant_feet: bool | None = None, loops: bool | None = None, start_frame: int | None = None, end_frame: int | None = None, fps: int | None = None, bones: Sequence[str] | None = None, source_bones: Sequence[str] | None = None, still_bones: Sequence[str] | None = None, replace: bool | None = None) -> dict:
        """Brings a clip of one armature to another with other proportions, bone names or rest pose. Planted feet stay planted. Bones are matched on their own. Correct them with bones and sourceBones, one for one."""
        return self.command('motion.transfer', **{"skeletonID": skeleton_id, "sourceSkeletonID": source_skeleton_id, "clipID": clip_id, "name": name, "tempo": tempo, "travel": travel, "facesForward": faces_forward, "plantFeet": plant_feet, "loops": loops, "startFrame": start_frame, "endFrame": end_frame, "fps": fps, "bones": bones, "sourceBones": source_bones, "stillBones": still_bones, "replace": replace})

    def key_move(self, *, frames: float | None = None, value: float | None = None, axes: Sequence[int] | None = None, clip_id: str | None = None, owner_id: str | None = None, curves: Sequence[str] | None = None, keys: Sequence[str] | None = None, from_frame: float | None = None, to_frame: float | None = None) -> dict:
        """Moves keys in time by frames, and in value by an amount. Rotation counts in degrees. Choose keys by owner, curve, ID or frames, or leave all of these out for the whole clip."""
        return self.command('key.move', **{"frames": frames, "value": value, "axes": axes, "clipID": clip_id, "ownerID": owner_id, "curves": curves, "keys": keys, "fromFrame": from_frame, "toFrame": to_frame})

    def key_scale(self, *, pivot_frame: float, factor: float, clip_id: str | None = None, owner_id: str | None = None, curves: Sequence[str] | None = None, keys: Sequence[str] | None = None, from_frame: float | None = None, to_frame: float | None = None) -> dict:
        """Stretches the time between keys about a frame that stays in place. A factor of 2 is half the speed."""
        return self.command('key.scale', **{"pivotFrame": pivot_frame, "factor": factor, "clipID": clip_id, "ownerID": owner_id, "curves": curves, "keys": keys, "fromFrame": from_frame, "toFrame": to_frame})

    def key_handle(self, *, side: Literal["incoming", "outgoing"], slope: float, axis: int | None = None, weight: float | None = None, aligned: bool | None = None, clip_id: str | None = None, owner_id: str | None = None, curves: Sequence[str] | None = None, keys: Sequence[str] | None = None, from_frame: float | None = None, to_frame: float | None = None) -> dict:
        """Turns the curve handle on one side of one key. The slope is units a second, and the weight is the share of the segment it spans."""
        return self.command('key.handle', **{"side": side, "slope": slope, "axis": axis, "weight": weight, "aligned": aligned, "clipID": clip_id, "ownerID": owner_id, "curves": curves, "keys": keys, "fromFrame": from_frame, "toFrame": to_frame})

    def key_remove(self, *, clip_id: str | None = None, owner_id: str | None = None, curves: Sequence[str] | None = None, keys: Sequence[str] | None = None, from_frame: float | None = None, to_frame: float | None = None) -> dict:
        """Deletes keys. Choose them by owner, curve, ID or frames."""
        return self.command('key.remove', **{"clipID": clip_id, "ownerID": owner_id, "curves": curves, "keys": keys, "fromFrame": from_frame, "toFrame": to_frame})

    def curve_edit(self, *, operation: Literal["insert", "interpolation", "ease", "copy", "cut", "duplicate", "extrapolation", "addModifier", "clearModifiers"], clip_id: str | None = None, owner_id: str | None = None, curves: Sequence[str] | None = None, keys: Sequence[str] | None = None, from_frame: float | None = None, to_frame: float | None = None, frame: float | None = None, value: float | None = None, vector: Vector | None = None, channel: Literal["position", "rotation", "scale", "constraintInfluence", "locationX", "locationY", "locationZ", "scaleX", "scaleY", "scaleZ", "lightIntensity", "lightRed", "lightGreen", "lightBlue", "cameraFocalLength", "cameraSensorWidth", "cameraSensorHeight", "cameraShiftX", "cameraShiftY", "cameraFocusDistance", "cameraFStop", "baseRed", "baseGreen", "baseBlue", "opacity", "roughness", "metallic", "emissionRed", "emissionGreen", "emissionBlue", "jointX", "jointY", "jointZ", "jointAngle", "shapeWeight", "faceControlX", "faceControlY", "bevelWidth", "thickness", "deformFactor", "modifierNumber", "geometryInput", "shaderInput", "custom"] | None = None, bone_id: str | None = None, element_id: str | None = None, key: str | None = None, interpolation: Literal["step", "linear", "cubicHermite"] | None = None, ease: Literal["none", "sine", "cubic", "back", "bounce", "elastic"] | None = None, direction: Literal["easeIn", "easeOut", "easeInOut"] | None = None, frames: float | None = None, to_time_frame: float | None = None, to_clip_id: str | None = None, to_object_id: str | None = None, extrapolation: Literal["constant", "cycle", "pingPong", "continueSlope", "cycleOffset"] | None = None, kind: Literal["affine", "limit", "wave", "noise", "stepped"] | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Sets, copies, cuts or duplicates keys, eases them, or changes what a curve does between and outside its keys. insert puts a key at frame on one curve, or on a channel of its owner: position, rotation, scale or a single value such as lightIntensity."""
        return self.command('curve.edit', **{"operation": operation, "clipID": clip_id, "ownerID": owner_id, "curves": curves, "keys": keys, "fromFrame": from_frame, "toFrame": to_frame, "frame": frame, "value": value, "vector": vector, "channel": channel, "boneID": bone_id, "elementID": element_id, "key": key, "interpolation": interpolation, "ease": ease, "direction": direction, "frames": frames, "toTimeFrame": to_time_frame, "toClipID": to_clip_id, "toObjectID": to_object_id, "extrapolation": extrapolation, "kind": kind, "settings": settings})

    def marker_edit(self, *, operation: Literal["add", "update", "remove"], marker_id: str, clip_id: str | None = None, name: str | None = None, frame: float | None = None, camera_id: str | None = None, clear_camera: bool | None = None) -> dict:
        """Adds, changes or removes a timeline marker. From a marker with a camera on, the shot uses that camera."""
        return self.command('marker.edit', **{"operation": operation, "markerID": marker_id, "clipID": clip_id, "name": name, "frame": frame, "cameraID": camera_id, "clearCamera": clear_camera})

    def clip_set(self, *, clip_id: str | None = None, name: str | None = None, start_frame: int | None = None, end_frame: int | None = None) -> dict:
        """Renames a clip or changes its first and last frame. A loop key right after the end moves along."""
        return self.command('clip.set', **{"clipID": clip_id, "name": name, "startFrame": start_frame, "endFrame": end_frame})

    def composite_get(self) -> dict:
        """Lists the steps that finish renders: color, glow, masks and blending. Each node comes with its settings and place."""
        return self.command('composite.get', **{})

    def composite_look(self, *, look: Literal["studio", "softGlow", "cinema", "crisp", "noir", "dreamy", "depthHaze", "shallowFocus", "objectInColor"], object_i_ds: Sequence[str] | None = None, distance: float | None = None) -> dict:
        """Replaces the compositing with a ready look and uses it in renders, unless that was switched off. Object in Color keeps the color of the given objects. Looks with distance start that many meters from the camera, or 5."""
        return self.command('composite.look', **{"look": look, "objectIDs": object_i_ds, "distance": distance})

    def composite_add(self, *, node_id: str, operation: Literal["input", "solid", "colorBalance", "liftGammaGain", "offsetPowerSlope", "hueSaturation", "brightnessContrast", "exposure", "curves", "colorRamp", "vignette", "filmGrain", "glare", "defocus", "sharpen", "filter", "gaussianBlur", "blur", "lens", "motionBlur", "denoise", "objectMask", "materialMask", "depthMask", "ellipse", "evenMask", "combineMasks", "refineMask", "invertMask", "opacityMask", "greenScreen", "brightnessKey", "blend", "over", "mix", "cutOut", "depthCombine", "separateChannel", "combineChannels", "transform"], name: str | None = None, settings: Mapping[str, Any] | None = None, object_i_ds: Sequence[str] | None = None, material_i_ds: Sequence[str] | None = None, after_id: str | None = None, from_id: str | None = None, x: float | None = None, y: float | None = None) -> dict:
        """Adds a step where it has an effect right away: after one node, or before the finished picture. With fromID only that node is connected to it. compositeOperations lists the operations and their settings."""
        return self.command('composite.add', **{"nodeID": node_id, "operation": operation, "name": name, "settings": settings, "objectIDs": object_i_ds, "materialIDs": material_i_ds, "afterID": after_id, "fromID": from_id, "x": x, "y": y})

    def composite_set(self, *, node_id: str, name: str | None = None, settings: Mapping[str, Any] | None = None, object_i_ds: Sequence[str] | None = None, material_i_ds: Sequence[str] | None = None, x: float | None = None, y: float | None = None) -> dict:
        """Changes a step. Settings that are left out stay as they are. objectIDs and materialIDs choose what a mask covers."""
        return self.command('composite.set', **{"nodeID": node_id, "name": name, "settings": settings, "objectIDs": object_i_ds, "materialIDs": material_i_ds, "x": x, "y": y})

    def composite_source(self, *, node_id: str, name: str | None = None, scene_id: str | None = None, view_layer_id: str | None = None, camera_id: str | None = None, image_id: str | None = None) -> dict:
        """Chooses what a source or mask reads: an image of the project, or a render by another camera, scene or view layer. Without any, the shot."""
        return self.command('composite.source', **{"nodeID": node_id, "name": name, "sceneID": scene_id, "viewLayerID": view_layer_id, "cameraID": camera_id, "imageID": image_id})

    def composite_edit(self, *, operation: Literal["connect", "disconnect", "output", "remove", "duplicate", "mute", "unmute", "tidy", "useInRenders", "skipInRenders", "colorsLikeScene", "colorsAsInFile", "clear"], node_id: str | None = None, from_id: str | None = None, input: str | None = None, new_node_id: str | None = None) -> dict:
        """Connects, copies, mutes or removes steps, chooses the finished picture, or decides whether renders use the compositing. colorsLikeScene gives the picture the exposure and tone mapping of the scene, colorsAsInFile leaves the colors of images as they are. connect goes from fromID to nodeID, and disconnect without input frees every input."""
        return self.command('composite.edit', **{"operation": operation, "nodeID": node_id, "fromID": from_id, "input": input, "newNodeID": new_node_id})

    def materials_list(self, *, offset: int | None = None, count: int | None = None) -> dict:
        """Lists the materials in the project, one page at a time."""
        return self.command('materials.list', **{"offset": offset, "count": count})

    def images_list(self, *, offset: int | None = None, count: int | None = None) -> dict:
        """Lists the images in the project, one page at a time."""
        return self.command('images.list', **{"offset": offset, "count": count})

    def material_slots(self, *, id: str) -> dict:
        """Lists the material in each slot of an object. An empty slot is null."""
        return self.command('material.slots', **{"id": id})

    def material_add(self, *, material_id: str, name: str, settings: Mapping[str, Any] | None = None) -> dict:
        """Adds a material."""
        return self.command('material.add', **{"materialID": material_id, "name": name, "settings": settings})

    def material_set(self, *, material_id: str, name: str | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Renames a material or changes its settings. materials.list shows the IDs."""
        return self.command('material.set', **{"materialID": material_id, "name": name, "settings": settings})

    def material_copy(self, *, material_id: str, new_material_id: str, name: str | None = None) -> dict:
        """Makes a copy of a material."""
        return self.command('material.copy', **{"materialID": material_id, "newMaterialID": new_material_id, "name": name})

    def material_remove(self, *, material_id: str) -> dict:
        """Deletes a material that no object uses."""
        return self.command('material.remove', **{"materialID": material_id})

    def materials_remove_unused(self) -> dict:
        """Deletes every material that no object uses."""
        return self.command('materials.removeUnused', **{})

    def material_assign(self, *, id: str, material_id: str, slot: int | None = None) -> dict:
        """Puts a material on an object."""
        return self.command('material.assign', **{"id": id, "slot": slot, "materialID": material_id})

    def material_unassign(self, *, id: str, slot: int | None = None) -> dict:
        """Empties a material slot of an object."""
        return self.command('material.unassign', **{"id": id, "slot": slot})

    def material_texture(self, *, material_id: str, channel: Literal["baseColor", "normal", "occlusion", "metallicRoughness", "emissive"], image_id: str, settings: Mapping[str, Any] | None = None) -> dict:
        """Uses an image that is already in the project as a texture."""
        return self.command('material.texture', **{"materialID": material_id, "channel": channel, "imageID": image_id, "settings": settings})

    def material_clear_texture(self, *, material_id: str, channel: Literal["baseColor", "normal", "occlusion", "metallicRoughness", "emissive"]) -> dict:
        """Removes a texture from a material."""
        return self.command('material.clearTexture', **{"materialID": material_id, "channel": channel})

    def palette_get(self) -> dict:
        """Reads the palette of the project: its colors, its looks and what follows them."""
        return self.command('palette.get', **{})

    def palette_edit(self, *, collect: bool | None = None, swatches: Sequence[Mapping[str, Any]] | None = None, looks: Sequence[Mapping[str, Any]] | None = None, look: str | None = None, links: Sequence[Mapping[str, Any]] | None = None, fills: Sequence[Mapping[str, Any]] | None = None, remove: bool | None = None) -> dict:
        """Changes the palette of the project, and everything that follows it, in one step. look chooses the look that shows. swatches are {name, color, roughness, metallic, looks: [{look, color}], rename, remove}, with colors such as #6b4a2f. looks are {name, like, rename, remove}. links are {material, color}, by name. fills are {object, color, faces}. collect gathers the colors that the project has. remove takes the palette away."""
        return self.command('palette.edit', **{"collect": collect, "swatches": swatches, "looks": looks, "look": look, "links": links, "fills": fills, "remove": remove})

    def textures_combine(self, *, ids: Sequence[str], name: str | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Gives several textured objects one material with one shared set of images and a new UV map, looking the same as before. Materials that cannot be one, such as with another clear coat, get a set of their own, also when they are on one object."""
        return self.command('textures.combine', **{"ids": ids, "name": name, "settings": settings})

    def textures_bake(self, *, pairs: Sequence[Mapping[str, Any]], maps: Sequence[str] | None = None, name: str | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Draws what detailed objects show into one set of images for their low-poly copies. Low-poly materials that cannot be one, such as glass and metal, get a set each. Each pair is {low: id, high: [ids]}."""
        return self.command('textures.bake', **{"pairs": pairs, "maps": maps, "name": name, "settings": settings})

    def textures_bake_light(self, *, ids: Sequence[str], name: str | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Traces the light and shadow that fall on objects and draws them into one image with a second UV map, as games want it. The colors stay as they are."""
        return self.command('textures.bakeLight', **{"ids": ids, "name": name, "settings": settings})

    def textures_bake_point_light(self, *, ids: Sequence[str], settings: Mapping[str, Any] | None = None) -> dict:
        """Traces the light and shadow that fall on objects and keeps them in the points of their meshes, without an image or a second UV map. Shadows are only as fine as the points. The settings are samples and bounces."""
        return self.command('textures.bakePointLight', **{"ids": ids, "settings": settings})

    def textures_remove_light(self, *, ids: Sequence[str]) -> dict:
        """Takes baked light away again, from images with their UV map and from points."""
        return self.command('textures.removeLight', **{"ids": ids})

    def modifiers_list(self, *, id: str) -> dict:
        """Lists the modifiers of an object, first to last."""
        return self.command('modifiers.list', **{"id": id})

    def modifier_add(self, *, id: str, modifier_id: str, kind: str, name: str | None = None, enabled: bool | None = None, index: int | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Adds a modifier to an object."""
        return self.command('modifier.add', **{"id": id, "modifierID": modifier_id, "kind": kind, "name": name, "enabled": enabled, "index": index, "settings": settings})

    def modifier_set(self, *, id: str, modifier_id: str, name: str | None = None, enabled: bool | None = None, settings: Mapping[str, Any] | None = None) -> dict:
        """Changes a modifier. Settings that are left out stay as they are."""
        return self.command('modifier.set', **{"id": id, "modifierID": modifier_id, "name": name, "enabled": enabled, "settings": settings})

    def modifier_move(self, *, id: str, modifier_id: str, index: int) -> dict:
        """Moves a modifier to another place in the list."""
        return self.command('modifier.move', **{"id": id, "modifierID": modifier_id, "index": index})

    def modifier_remove(self, *, id: str, modifier_id: str) -> dict:
        """Removes a modifier."""
        return self.command('modifier.remove', **{"id": id, "modifierID": modifier_id})

    def modifier_apply(self, *, id: str, modifier_id: str) -> dict:
        """Makes a modifier, and those above it, part of the mesh."""
        return self.command('modifier.apply', **{"id": id, "modifierID": modifier_id})

    def graph_get(self, *, id: str) -> dict:
        """Lists the geometry nodes of an object."""
        return self.command('graph.get', **{"id": id})

    def graph_mute(self, *, id: str, node_id: str, muted: bool) -> dict:
        """Turns one geometry node off or on."""
        return self.command('graph.mute', **{"id": id, "nodeID": node_id, "muted": muted})

    def graph_clear(self, *, id: str) -> dict:
        """Removes the geometry nodes of an object."""
        return self.command('graph.clear', **{"id": id})


class MeshOperations:
    """Mesh operations. Say the part in words, such as part="top rim", name it with faces, edges or vertices, or use target="result" for what the
    last operation made. Without any of these, the operation works on the whole mesh."""

    def edit(self, operation: str, settings: Mapping[str, Any], faces: Sequence[int] | None, edges: Sequence[int] | None,
             vertices: Sequence[int] | None, target: str | None, part: str | None = None) -> dict:
        raise NotImplementedError

    def bevel(self, width: float, *, segments: int | None = None, profile: float | None = None, corner: Literal["smooth", "flat", "point"] | None = None, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Rounds or cuts off edges."""
        return self.edit('bevel', {"width": width, "segments": segments, "profile": profile, "corner": corner}, None, edges, None, target, part)

    def bridge(self, *, twist: int | None = None, cuts: int | None = None, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Joins two open borders with new faces."""
        return self.edit('bridge', {"twist": twist, "cuts": cuts}, None, edges, None, target, part)

    def clear_seam(self, *, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Removes seam marks."""
        return self.edit('clearSeam', {}, None, edges, None, target, part)

    def clear_sharp(self, *, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Removes sharp marks."""
        return self.edit('clearSharp', {}, None, edges, None, target, part)

    def cut(self, points: Sequence[float], *, closed: bool | None = None, through: bool | None = None, direction: Vector | None = None) -> dict:
        """Cuts along points on the surface."""
        return self.edit('cut', {"points": points, "closed": closed, "through": through, "direction": direction}, None, None, None, None)

    def delete(self, *, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Deletes parts of the mesh."""
        return self.edit('delete', {}, faces, edges, vertices, target, part)

    def dissolve(self, *, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Removes edges and joins the faces beside them."""
        return self.edit('dissolve', {}, None, edges, None, target, part)

    def dissolve_vertices(self, *, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Removes points and joins the faces around them."""
        return self.edit('dissolveVertices', {}, None, None, vertices, target, part)

    def extrude(self, distance: float, *, individual: bool | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Pulls faces out or pushes them in."""
        return self.edit('extrude', {"distance": distance, "individual": individual}, faces, None, None, target, part)

    def fill(self, *, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Closes an open border with a face."""
        return self.edit('fill', {}, None, edges, None, target, part)

    def flip_normals(self, *, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Turns faces inside out."""
        return self.edit('flipNormals', {}, faces, None, None, target, part)

    def grid_fill(self, *, span: int | None = None, offset: int | None = None, simple: bool | None = None, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Fills one even boundary loop with quads. Span sets the columns (0 fits automatically). Offset turns the grid by edges. Set simple to false for Smooth Boundary Blend."""
        return self.edit('gridFill', {"span": span, "offset": offset, "simple": simple}, None, edges, None, target, part)

    def inset(self, thickness: float, *, depth: float | None = None, individual: bool | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Makes smaller faces inside faces. Faces that lie in one plane share a border, or each gets its own with individual."""
        return self.edit('inset', {"thickness": thickness, "depth": depth, "individual": individual}, faces, None, None, target, part)

    def loop_cut(self, *, count: int | None = None, slide: float | None = None, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Adds rings of edges across a strip of faces."""
        return self.edit('loopCut', {"count": count, "slide": slide}, None, edges, None, target, part)

    def mark_seam(self, *, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Marks edges as seams for unwrapping."""
        return self.edit('markSeam', {}, None, edges, None, target, part)

    def mark_sharp(self, *, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Marks edges as sharp."""
        return self.edit('markSharp', {}, None, edges, None, target, part)

    def merge(self, *, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Merges points into one."""
        return self.edit('merge', {}, None, None, vertices, target, part)

    def poke(self, *, offset: float | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Splits faces into triangles around their centers."""
        return self.edit('poke', {"offset": offset}, faces, None, None, target, part)

    def recalculate_normals(self, *, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Points all faces outward."""
        return self.edit('recalculateNormals', {}, faces, edges, vertices, target, part)

    def rotate(self, degrees: float, *, axis: Vector | None = None, pivot: Vector | None = None, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Turns part of a mesh, in scene space."""
        return self.edit('rotate', {"degrees": degrees, "axis": axis, "pivot": pivot}, faces, edges, vertices, target, part)

    def scale(self, factors: Vector, *, pivot: Vector | None = None, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Scales part of a mesh, in scene space."""
        return self.edit('scale', {"factors": factors, "pivot": pivot}, faces, edges, vertices, target, part)

    def shade_flat(self, *, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Shows faces flat."""
        return self.edit('shadeFlat', {}, faces, None, None, target, part)

    def shade_smooth(self, *, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Shows faces smooth."""
        return self.edit('shadeSmooth', {}, faces, None, None, target, part)

    def shrink_fatten(self, distance: float, *, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Moves points along their normals."""
        return self.edit('shrinkFatten', {"distance": distance}, faces, edges, vertices, target, part)

    def smooth(self, *, factor: float | None = None, iterations: int | None = None, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Evens out points."""
        return self.edit('smooth', {"factor": factor, "iterations": iterations}, faces, edges, vertices, target, part)

    def sphere(self, *, factor: float | None = None, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Moves points toward a sphere."""
        return self.edit('sphere', {"factor": factor}, faces, edges, vertices, target, part)

    def spin(self, *, axis: Literal["x", "y", "z"] | None = None, degrees: float | None = None, steps: int | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Sweeps faces around an axis."""
        return self.edit('spin', {"axis": axis, "degrees": degrees, "steps": steps}, faces, None, None, target, part)

    def split(self, *, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Separates the faces along edges."""
        return self.edit('split', {}, None, edges, None, target, part)

    def subdivide(self, *, cuts: int | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Divides faces into smaller ones."""
        return self.edit('subdivide', {"cuts": cuts}, faces, None, None, target, part)

    def translate(self, offset: Vector, *, pivot: Vector | None = None, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Moves part of a mesh, in scene space."""
        return self.edit('translate', {"offset": offset, "pivot": pivot}, faces, edges, vertices, target, part)

    def triangulate(self, *, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Splits faces into triangles."""
        return self.edit('triangulate', {}, faces, edges, vertices, target, part)

    def uv_project(self, *, method: Literal["planar", "box", "cylindrical"] | None = None, scale: float | None = None, axis: Literal["x", "y", "z"] | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Projects texture coordinates onto faces."""
        return self.edit('uvProject', {"method": method, "scale": scale, "axis": axis}, faces, None, None, target, part)

    def uv_unwrap(self, *, angle_degrees: float | None = None, texture_size: int | None = None, padding_pixels: int | None = None) -> dict:
        """Unwraps texture coordinates."""
        return self.edit('uvUnwrap', {"angleDegrees": angle_degrees, "textureSize": texture_size, "paddingPixels": padding_pixels}, None, None, None, None)

    def weld(self, *, distance: float | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Merges points that are close together."""
        return self.edit('weld', {"distance": distance}, None, None, vertices, target, part)

    def bevel_vertices(self, *, width: float | None = None, segments: int | None = None, profile: float | None = None, corner: Literal["smooth", "flat"] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Cut the points off, or round them."""
        return self.edit('bevelVertices', {"width": width, "segments": segments, "profile": profile, "corner": corner}, None, None, vertices, target, part)

    def rip(self, *, distance: float | None = None, direction: int | None = None, fill: bool | None = None, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Tear the surface open along the edges, or at the points."""
        return self.edit('rip', {"distance": distance, "direction": direction, "fill": fill}, faces, edges, vertices, target, part)

    def collapse(self, *, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Shrink each connected group of edges or faces to one point."""
        return self.edit('collapse', {}, faces, edges, vertices, target, part)

    def delete_loop(self, *, whole: bool | None = None, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Remove edge loops and join the faces on both sides."""
        return self.edit('deleteLoop', {"whole": whole}, None, edges, None, target, part)

    def dissolve_flat(self, *, angle: float | None = None, keep_borders: bool | None = None, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Remove edges and points where the surface is nearly flat."""
        return self.edit('dissolveFlat', {"angle": angle, "keepBorders": keep_borders}, faces, edges, vertices, target, part)

    def triangles_to_quads(self, *, face_angle: float | None = None, shape_angle: float | None = None, compare_uvs: bool | None = None, compare_colors: bool | None = None, compare_seams: bool | None = None, compare_sharp: bool | None = None, compare_materials: bool | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Pair adjoining triangles into quads."""
        return self.edit('trianglesToQuads', {"faceAngle": face_angle, "shapeAngle": shape_angle, "compareUVs": compare_uvs, "compareColors": compare_colors, "compareSeams": compare_seams, "compareSharp": compare_sharp, "compareMaterials": compare_materials}, faces, None, None, target, part)

    def reduce_subdivision(self, *, levels: int | None = None, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Undo even subdivision to get a coarser mesh."""
        return self.edit('reduceSubdivision', {"levels": levels}, faces, edges, vertices, target, part)

    def push_pull(self, *, distance: float | None = None, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Move the selection the same distance away from its center, or toward it."""
        return self.edit('pushPull', {"distance": distance}, faces, edges, vertices, target, part)

    def shear(self, *, angle: float | None = None, axis: Literal["x", "y", "z"] | None = None, across: Literal["x", "y", "z"] | None = None, faces: Sequence[int] | None = None, edges: Sequence[int] | None = None, vertices: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Slant the selection along one axis."""
        return self.edit('shear', {"angle": angle, "axis": axis, "across": across}, faces, edges, vertices, target, part)

    def offset_edge_loops(self, *, width: float | None = None, edges: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Add an edge loop on both sides of the edges."""
        return self.edit('offsetEdgeLoops', {"width": width}, None, edges, None, target, part)

    def solidify_faces(self, *, thickness: float | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Turn the faces into a panel with thickness."""
        return self.edit('solidifyFaces', {"thickness": thickness}, faces, None, None, target, part)

    def wireframe_faces(self, *, width: float | None = None, thickness: float | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Turn the faces into bars along their edges."""
        return self.edit('wireframeFaces', {"width": width, "thickness": thickness}, faces, None, None, target, part)

    def intersect(self, *, keep: Literal["cut", "combine", "subtract", "keep overlap"] | None = None, within: bool | None = None, separate: bool | None = None, faces: Sequence[int] | None = None, target: Literal["all", "result"] | None = None, part: str | None = None) -> dict:
        """Cut the faces where they cross the rest of the mesh, or join the two."""
        return self.edit('intersect', {"keep": keep, "within": within, "separate": separate}, faces, None, None, target, part)


class ModifierKinds:
    """Adds modifiers. Settings that are left out use the values MacPoly starts with."""

    def add(self, kind: str, settings: Mapping[str, Any], name: str | None) -> Any:
        raise NotImplementedError

    def array(self, *, count: int | None = None, offset: Vector | None = None, rotation_degrees: Vector | None = None, scale: Vector | None = None, name: str | None = None) -> Any:
        """Repeats the object."""
        return self.add('array', {"count": count, "offset": offset, "rotationDegrees": rotation_degrees, "scale": scale}, name)

    def bevel(self, *, width: float | None = None, segments: int | None = None, filter: Literal["all", "angle", "sharp", "weight"] | None = None, angle_degrees: float | None = None, points: bool | None = None, profile: float | None = None, corner: Literal["smooth", "flat", "point"] | None = None, earlier_corners: bool | None = None, name: str | None = None) -> Any:
        """Rounds edges or corners."""
        return self.add('bevel', {"width": width, "segments": segments, "filter": filter, "angleDegrees": angle_degrees, "points": points, "profile": profile, "corner": corner, "earlierCorners": earlier_corners}, name)

    def body(self, *, radius: float | None = None, detail: int | None = None, smoothing: int | None = None, name: str | None = None) -> Any:
        """Builds a round body around the edges."""
        return self.add('body', {"radius": radius, "detail": detail, "smoothing": smoothing}, name)

    def boolean(self, target_object: str, *, boolean_op: Literal["union", "difference", "intersection"] | None = None, name: str | None = None) -> Any:
        """Adds, cuts out or keeps the overlap with another object."""
        return self.add('boolean', {"targetObject": target_object, "booleanOp": boolean_op}, name)

    def build(self, *, progress: float | None = None, seconds: float | None = None, start: float | None = None, order: Literal["rise", "scatter", "asMade"] | None = None, axis: Literal["x", "y", "z"] | None = None, reversed: bool | None = None, whole_parts: bool | None = None, seed: int | None = None, name: str | None = None) -> Any:
        """Lets the faces appear one after another."""
        return self.add('build', {"progress": progress, "seconds": seconds, "start": start, "order": order, "axis": axis, "reversed": reversed, "wholeParts": whole_parts, "seed": seed}, name)

    def curve(self, target_object: str, *, axis: Literal["x", "y", "z"] | None = None, curve_offset: float | None = None, roll_degrees: float | None = None, stretch: bool | None = None, name: str | None = None) -> Any:
        """Bends the object along a curve."""
        return self.add('curve', {"targetObject": target_object, "axis": axis, "curveOffset": curve_offset, "rollDegrees": roll_degrees, "stretch": stretch}, name)

    def curve_array(self, target_object: str, *, axis: Literal["x", "y", "z"] | None = None, spacing: Literal["count", "distance", "fit"] | None = None, count: int | None = None, distance: float | None = None, gap: float | None = None, curve_offset: float | None = None, roll_degrees: float | None = None, name: str | None = None) -> Any:
        """Repeats the object along a curve."""
        return self.add('curveArray', {"targetObject": target_object, "axis": axis, "spacing": spacing, "count": count, "distance": distance, "gap": gap, "curveOffset": curve_offset, "rollDegrees": roll_degrees}, name)

    def decimate(self, *, ratio: float | None = None, preserve_boundaries: bool | None = None, name: str | None = None) -> Any:
        """Reduces the number of faces."""
        return self.add('decimate', {"ratio": ratio, "preserveBoundaries": preserve_boundaries}, name)

    def displace(self, *, strength: float | None = None, noise_scale: float | None = None, octaves: int | None = None, seed: int | None = None, name: str | None = None) -> Any:
        """Roughens the surface with noise."""
        return self.add('displace', {"strength": strength, "noiseScale": noise_scale, "octaves": octaves, "seed": seed}, name)

    def follow(self, *, target_object: str | None = None, manner: Literal["surface", "cage", "object"] | None = None, smoothing: int | None = None, strength: float | None = None, reach: float | None = None, fit: str | None = None, name: str | None = None) -> Any:
        """Moves with another object, such as clothing with a body."""
        return self.add('follow', {"targetObject": target_object, "manner": manner, "smoothing": smoothing, "strength": strength, "reach": reach, "fit": fit}, name)

    def hide(self, *, name: str | None = None) -> Any:
        """Leaves out part of the mesh."""
        return self.add('hide', {}, name)

    def mirror(self, *, axis: Literal["x", "y", "z"] | None = None, weld_center: bool | None = None, weld_tolerance: float | None = None, bisect: bool | None = None, name: str | None = None) -> Any:
        """Mirrors the object."""
        return self.add('mirror', {"axis": axis, "weldCenter": weld_center, "weldTolerance": weld_tolerance, "bisect": bisect}, name)

    def project(self, *, source: str | None = None, width: float | None = None, aspect: float | None = None, roll: float | None = None, uv_layer: int | None = None, name: str | None = None) -> Any:
        """Places pictures on the object as a projector would."""
        return self.add('project', {"source": source, "width": width, "aspect": aspect, "roll": roll, "uvLayer": uv_layer}, name)

    def relief(self, *, image: str | None = None, height: float | None = None, level: float | None = None, repeats: float | None = None, direction: Literal["outward", "x", "y", "z"] | None = None, uv_layer: int | None = None, name: str | None = None) -> Any:
        """Raises the surface by the brightness of a picture."""
        return self.add('relief', {"image": image, "height": height, "level": level, "repeats": repeats, "direction": direction, "uvLayer": uv_layer}, name)

    def remesh(self, *, voxel_size: float | None = None, max_resolution: int | None = None, name: str | None = None) -> Any:
        """Rebuilds the surface with even faces."""
        return self.add('remesh', {"voxelSize": voxel_size, "maxResolution": max_resolution}, name)

    def screw(self, *, angle_degrees: float | None = None, steps: int | None = None, screw_offset: float | None = None, axis: Literal["x", "y", "z"] | None = None, name: str | None = None) -> Any:
        """Sweeps the object around an axis."""
        return self.add('screw', {"angleDegrees": angle_degrees, "steps": steps, "screwOffset": screw_offset, "axis": axis}, name)

    def shrinkwrap(self, target_object: str, *, axis: Literal["x", "y", "z", "none"] | None = None, negative_direction: bool | None = None, bidirectional: bool | None = None, surface_offset: float | None = None, max_distance: float | None = None, strength: float | None = None, name: str | None = None) -> Any:
        """Pulls the object onto another surface."""
        return self.add('shrinkwrap', {"targetObject": target_object, "axis": axis, "negativeDirection": negative_direction, "bidirectional": bidirectional, "surfaceOffset": surface_offset, "maxDistance": max_distance, "strength": strength}, name)

    def simple_deform(self, *, deform_mode: Literal["twist", "bend", "taper"] | None = None, axis: Literal["x", "y", "z"] | None = None, angle_degrees: float | None = None, factor: float | None = None, name: str | None = None) -> Any:
        """Twists, bends or tapers the object."""
        return self.add('simpleDeform', {"deformMode": deform_mode, "axis": axis, "angleDegrees": angle_degrees, "factor": factor}, name)

    def smooth(self, *, factor: float | None = None, iterations: int | None = None, name: str | None = None) -> Any:
        """Evens out the surface."""
        return self.add('smooth', {"factor": factor, "iterations": iterations}, name)

    def solidify(self, *, thickness: float | None = None, offset: float | None = None, create_rim: bool | None = None, name: str | None = None) -> Any:
        """Gives thin surfaces a thickness."""
        return self.add('solidify', {"thickness": thickness, "offset": offset, "createRim": create_rim}, name)

    def span(self, *, from_: str | None = None, to: str | None = None, axis: Literal["x", "y", "z"] | None = None, leaving: Literal["-Z", "+Z", "+X", "-X", "+Y", "-Y"] | None = None, arriving: Literal["-Z", "+Z", "+X", "-X", "+Y", "-Y"] | None = None, stretch: bool | None = None, bend: float | None = None, sag: float | None = None, roll: float | None = None, name: str | None = None) -> Any:
        """Bends the object between two others, like a cable."""
        return self.add('span', {"from": from_, "to": to, "axis": axis, "leaving": leaving, "arriving": arriving, "stretch": stretch, "bend": bend, "sag": sag, "roll": roll}, name)

    def subdivide(self, *, levels: int | None = None, viewport_levels: int | None = None, preserve_boundaries: bool | None = None, pin_boundary_corners: bool | None = None, name: str | None = None) -> Any:
        """Makes the surface smooth and round."""
        return self.add('subdivide', {"levels": levels, "viewportLevels": viewport_levels, "preserveBoundaries": preserve_boundaries, "pinBoundaryCorners": pin_boundary_corners}, name)

    def transfer(self, target_object: str, *, transfer_channel: Literal["uv", "mask", "normal", "materialSlot"] | None = None, max_distance: float | None = None, name: str | None = None) -> Any:
        """Copies surface data from another object."""
        return self.add('transfer', {"targetObject": target_object, "transferChannel": transfer_channel, "maxDistance": max_distance}, name)

    def triangulate(self, *, name: str | None = None) -> Any:
        """Splits faces into triangles."""
        return self.add('triangulate', {}, name)

    def waves(self, *, shape: Literal["rows", "rings"] | None = None, up: Literal["x", "y", "z"] | None = None, center: str | None = None, height: float | None = None, length: float | None = None, speed: float | None = None, shift: float | None = None, angle: float | None = None, fade: float | None = None, name: str | None = None) -> Any:
        """Makes waves or ripples that move with time."""
        return self.add('waves', {"shape": shape, "up": up, "center": center, "height": height, "length": length, "speed": speed, "shift": shift, "angle": angle, "fade": fade}, name)

    def weighted_normal(self, *, normal_mode: Literal["faceArea", "cornerAngle", "faceAreaAndAngle"] | None = None, normal_weight: float | None = None, normal_threshold: float | None = None, keep_sharp: bool | None = None, name: str | None = None) -> Any:
        """Improves shading on large flat faces."""
        return self.add('weightedNormal', {"normalMode": normal_mode, "normalWeight": normal_weight, "normalThreshold": normal_threshold, "keepSharp": keep_sharp}, name)

    def weld(self, *, weld_tolerance: float | None = None, connected_only: bool | None = None, name: str | None = None) -> Any:
        """Merges points that are close together."""
        return self.add('weld', {"weldTolerance": weld_tolerance, "connectedOnly": connected_only}, name)

    def wireframe(self, *, thickness: float | None = None, replace_original: bool | None = None, name: str | None = None) -> Any:
        """Turns edges into thin bars."""
        return self.add('wireframe', {"thickness": thickness, "replaceOriginal": replace_original}, name)


MATERIAL_SETTINGS = {
    'base_color': 'baseColor',
    'metallic': 'metallic',
    'roughness': 'roughness',
    'normal_scale': 'normalScale',
    'occlusion_strength': 'occlusionStrength',
    'emissive': 'emissive',
    'double_sided': 'doubleSided',
    'clearcoat': 'clearcoat',
    'clearcoat_roughness': 'clearcoatRoughness',
    'sheen_color': 'sheenColor',
    'sheen_roughness': 'sheenRoughness',
    'transmission': 'transmission',
    'ior': 'ior',
    'tint_depth': 'tintDepth',
    'soft_edges': 'softEdges',
    'dispersion': 'dispersion',
    'iridescence': 'iridescence',
    'iridescence_thickness_nm': 'iridescenceThicknessNM',
    'surface_pattern': 'surfacePattern',
    'pattern_scale': 'patternScale',
    'subsurface': 'subsurface',
    'subsurface_color': 'subsurfaceColor',
    'skin_radius_mm': 'skinRadiusMM',
    'skin_mask': 'skinMask',
    'skin_detail': 'skinDetail',
    'alpha_mode': 'alphaMode',
    'alpha_cutoff': 'alphaCutoff',
}


LIGHT_SETTINGS = {
    'color': 'color',
    'intensity': 'intensity',
    'range': 'range',
    'casts_shadows': 'castsShadows',
    'inner_cone': 'innerCone',
    'outer_cone': 'outerCone',
    'width': 'width',
    'height': 'height',
}


CAMERA_SETTINGS = {
    'focal_length': 'focalLength',
    'orthographic_width': 'orthographicWidth',
    'sensor_width': 'sensorWidth',
    'sensor_height': 'sensorHeight',
    'shift_right': 'shiftRight',
    'shift_up': 'shiftUp',
    'squeeze': 'squeeze',
    'blur': 'blur',
    'f_stop': 'fStop',
}
