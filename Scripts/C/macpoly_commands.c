/* Written by Scripts/scripting/generate.py from Schemas/scripting-v1.json. Do not edit. */
#include "macpoly_private.h"

const char *const mp_permission_names[] = {"document.read", "document.edit", "mesh.read", "mesh.edit", "material.read", "material.edit", "modifier.read", "modifier.edit", "tools.run"};
const size_t mp_permission_count = 9;

mp_capabilities_result mp_cmd_capabilities(mp_scene *scene) {
    mp_capabilities_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    const mp_json *reply = mp_command(scene, "capabilities", mp_end(&w));
    if (!reply) return result;
    result.operations = mp_take_texts(scene, mp_get(reply, "operations"));
    result.properties = mp_take_texts(scene, mp_get(reply, "properties"));
    result.mesh_operations = mp_take_texts(scene, mp_get(reply, "meshOperations"));
    result.modifiers = mp_take_texts(scene, mp_get(reply, "modifiers"));
    result.limits = mp_get(reply, "limits");
    result.geometry = mp_get(reply, "geometry");
    result.events = mp_take_texts(scene, mp_get(reply, "events"));
    return result;
}

mp_objects_list_result mp_cmd_objects_list(mp_scene *scene, mp_objects_list_fields fields) {
    mp_objects_list_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    if (fields.offset.set) mp_put_long(&w, "offset", fields.offset.value);
    if (fields.count.set) mp_put_long(&w, "count", fields.count.value);
    const mp_json *reply = mp_command(scene, "objects.list", mp_end(&w));
    if (!reply) return result;
    result.total = (long)mp_value(mp_get(reply, "total"));
    result.objects = mp_get(reply, "objects");
    return result;
}

mp_object_get_result mp_cmd_object_get(mp_scene *scene, mp_object_get_fields fields) {
    mp_object_get_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    const mp_json *reply = mp_command(scene, "object.get", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.name = mp_text(mp_get(reply, "name"));
    result.translation = mp_take_vector(mp_get(reply, "translation"));
    result.rotation = mp_take_quaternion(mp_get(reply, "rotation"));
    result.degrees = mp_take_vector(mp_get(reply, "degrees"));
    result.scale = mp_take_vector(mp_get(reply, "scale"));
    result.visible = mp_get(reply, "visible") && mp_get(reply, "visible")->flag;
    result.mesh_id = mp_text(mp_get(reply, "meshID"));
    result.parent_id = mp_text(mp_get(reply, "parentID"));
    return result;
}

mp_object_add_result mp_cmd_object_add(mp_scene *scene, mp_object_add_fields fields) {
    mp_object_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "meshID", fields.mesh_id, true);
    mp_put_text(&w, "name", fields.name, true);
    mp_put_text(&w, "primitive", fields.primitive, true);
    if (fields.size.set) mp_put_numbers(&w, "size", (double[]){fields.size.x, fields.size.y, fields.size.z}, 3);
    const mp_json *reply = mp_command(scene, "object.add", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.mesh_id = mp_text(mp_get(reply, "meshID"));
    result.name = mp_text(mp_get(reply, "name"));
    return result;
}

void mp_cmd_object_rename(mp_scene *scene, mp_object_rename_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "name", fields.name, true);
    mp_command(scene, "object.rename", mp_end(&w));
}

void mp_cmd_object_transform(mp_scene *scene, mp_object_transform_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    if (fields.translation.set) mp_put_numbers(&w, "translation", (double[]){fields.translation.x, fields.translation.y, fields.translation.z}, 3);
    if (fields.rotation.set) mp_put_numbers(&w, "rotation", (double[]){fields.rotation.x, fields.rotation.y, fields.rotation.z, fields.rotation.w}, 4);
    if (fields.degrees.set) mp_put_numbers(&w, "degrees", (double[]){fields.degrees.x, fields.degrees.y, fields.degrees.z}, 3);
    if (fields.scale.set) mp_put_numbers(&w, "scale", (double[]){fields.scale.x, fields.scale.y, fields.scale.z}, 3);
    mp_command(scene, "object.transform", mp_end(&w));
}

void mp_cmd_object_parent(mp_scene *scene, mp_object_parent_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "parentID", fields.parent_id, false);
    if (fields.preserve_world.set) mp_put_bool(&w, "preserveWorld", fields.preserve_world.value);
    mp_command(scene, "object.parent", mp_end(&w));
}

void mp_cmd_object_visibility(mp_scene *scene, mp_object_visibility_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_bool(&w, "visible", fields.visible);
    mp_command(scene, "object.visibility", mp_end(&w));
}

void mp_cmd_object_lock(mp_scene *scene, mp_object_lock_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_bool(&w, "locked", fields.locked);
    mp_command(scene, "object.lock", mp_end(&w));
}

void mp_cmd_object_collection(mp_scene *scene, mp_object_collection_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_text(&w, "collectionID", fields.collection_id, true);
    mp_command(scene, "object.collection", mp_end(&w));
}

mp_objects_set_result mp_cmd_objects_set(mp_scene *scene, mp_objects_set_fields fields) {
    mp_objects_set_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    if (fields.visible.set) mp_put_bool(&w, "visible", fields.visible.value);
    if (fields.render_visible.set) mp_put_bool(&w, "renderVisible", fields.render_visible.value);
    if (fields.locked.set) mp_put_bool(&w, "locked", fields.locked.value);
    mp_put_text(&w, "part", fields.part, false);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "objects.set", mp_end(&w));
    if (!reply) return result;
    result.ids = mp_take_texts(scene, mp_get(reply, "ids"));
    result.skipped = mp_take_texts(scene, mp_get(reply, "skipped"));
    return result;
}

mp_objects_material_result mp_cmd_objects_material(mp_scene *scene, mp_objects_material_fields fields) {
    mp_objects_material_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    if (fields.slot.set) mp_put_long(&w, "slot", fields.slot.value);
    mp_put_text(&w, "materialID", fields.material_id, false);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "objects.material", mp_end(&w));
    if (!reply) return result;
    result.ids = mp_take_texts(scene, mp_get(reply, "ids"));
    result.skipped = mp_take_texts(scene, mp_get(reply, "skipped"));
    return result;
}

mp_objects_modifier_result mp_cmd_objects_modifier(mp_scene *scene, mp_objects_modifier_fields fields) {
    mp_objects_modifier_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_text(&w, "kind", fields.kind, true);
    if (fields.index.set) mp_put_long(&w, "index", fields.index.value);
    if (fields.enabled.set) mp_put_bool(&w, "enabled", fields.enabled.value);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "objects.modifier", mp_end(&w));
    if (!reply) return result;
    result.ids = mp_take_texts(scene, mp_get(reply, "ids"));
    result.skipped = mp_take_texts(scene, mp_get(reply, "skipped"));
    return result;
}

void mp_cmd_scene_arrange(mp_scene *scene, mp_scene_arrange_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, false);
    mp_put_texts(&w, "collectionIDs", fields.collection_i_ds, false);
    mp_put_text(&w, "place", fields.place, true);
    mp_put_text(&w, "toObjectID", fields.to_object_id, false);
    mp_put_text(&w, "toCollectionID", fields.to_collection_id, false);
    mp_command(scene, "scene.arrange", mp_end(&w));
}

void mp_cmd_object_remove(mp_scene *scene, mp_object_remove_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_command(scene, "object.remove", mp_end(&w));
}

mp_collections_list_result mp_cmd_collections_list(mp_scene *scene, mp_collections_list_fields fields) {
    mp_collections_list_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    if (fields.offset.set) mp_put_long(&w, "offset", fields.offset.value);
    if (fields.count.set) mp_put_long(&w, "count", fields.count.value);
    const mp_json *reply = mp_command(scene, "collections.list", mp_end(&w));
    if (!reply) return result;
    result.total = (long)mp_value(mp_get(reply, "total"));
    result.collections = mp_get(reply, "collections");
    return result;
}

mp_collection_add_result mp_cmd_collection_add(mp_scene *scene, mp_collection_add_fields fields) {
    mp_collection_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "collectionID", fields.collection_id, true);
    mp_put_text(&w, "name", fields.name, true);
    mp_put_text(&w, "parentCollectionID", fields.parent_collection_id, false);
    const mp_json *reply = mp_command(scene, "collection.add", mp_end(&w));
    if (!reply) return result;
    result.collection_id = mp_text(mp_get(reply, "collectionID"));
    result.name = mp_text(mp_get(reply, "name"));
    return result;
}

void mp_cmd_collection_set(mp_scene *scene, mp_collection_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "collectionID", fields.collection_id, true);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_text(&w, "parentCollectionID", fields.parent_collection_id, false);
    if (fields.visible.set) mp_put_bool(&w, "visible", fields.visible.value);
    if (fields.render_visible.set) mp_put_bool(&w, "renderVisible", fields.render_visible.value);
    if (fields.locked.set) mp_put_bool(&w, "locked", fields.locked.value);
    mp_command(scene, "collection.set", mp_end(&w));
}

mp_selection_get_result mp_cmd_selection_get(mp_scene *scene) {
    mp_selection_get_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    const mp_json *reply = mp_command(scene, "selection.get", mp_end(&w));
    if (!reply) return result;
    result.ids = mp_take_texts(scene, mp_get(reply, "ids"));
    return result;
}

mp_selection_set_result mp_cmd_selection_set(mp_scene *scene, mp_selection_set_fields fields) {
    mp_selection_set_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    const mp_json *reply = mp_command(scene, "selection.set", mp_end(&w));
    if (!reply) return result;
    result.count = (long)mp_value(mp_get(reply, "count"));
    return result;
}

mp_property_get_result mp_cmd_property_get(mp_scene *scene, mp_property_get_fields fields) {
    mp_property_get_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "property", fields.property, true);
    const mp_json *reply = mp_command(scene, "property.get", mp_end(&w));
    if (!reply) return result;
    result.value = (double)mp_value(mp_get(reply, "value"));
    return result;
}

mp_property_set_result mp_cmd_property_set(mp_scene *scene, mp_property_set_fields fields) {
    mp_property_set_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "property", fields.property, true);
    mp_put_double(&w, "value", fields.value);
    const mp_json *reply = mp_command(scene, "property.set", mp_end(&w));
    if (!reply) return result;
    result.value = (double)mp_value(mp_get(reply, "value"));
    return result;
}

mp_mesh_read_result mp_cmd_mesh_read(mp_scene *scene, mp_mesh_read_fields fields) {
    mp_mesh_read_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_texts(&w, "include", fields.include, false);
    const mp_json *reply = mp_command(scene, "mesh.read", mp_end(&w));
    if (!reply) return result;
    result.mesh_id = mp_text(mp_get(reply, "meshID"));
    result.positions.items = mp_take_buffer(scene, mp_get(reply, "positions"), sizeof(double), &result.positions.count);
    result.counts.items = mp_take_buffer(scene, mp_get(reply, "counts"), sizeof(uint32_t), &result.counts.count);
    result.indices.items = mp_take_buffer(scene, mp_get(reply, "indices"), sizeof(uint32_t), &result.indices.count);
    result.uvs.items = mp_take_buffer(scene, mp_get(reply, "uvs"), sizeof(float), &result.uvs.count);
    result.colors.items = mp_take_buffer(scene, mp_get(reply, "colors"), sizeof(float), &result.colors.count);
    result.materials.items = mp_take_buffer(scene, mp_get(reply, "materials"), sizeof(uint32_t), &result.materials.count);
    result.edges.items = mp_take_buffer(scene, mp_get(reply, "edges"), sizeof(uint32_t), &result.edges.count);
    result.edge_flags.items = mp_take_buffer(scene, mp_get(reply, "edgeFlags"), sizeof(uint32_t), &result.edge_flags.count);
    return result;
}

mp_mesh_add_result mp_cmd_mesh_add(mp_scene *scene, mp_mesh_add_fields fields) {
    mp_mesh_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "meshID", fields.mesh_id, true);
    mp_put_text(&w, "name", fields.name, true);
    mp_put_buffer(&w, "positions", fields.positions.items, fields.positions.count * sizeof(double), true);
    mp_put_buffer(&w, "counts", fields.counts.items, fields.counts.count * sizeof(uint32_t), true);
    mp_put_buffer(&w, "indices", fields.indices.items, fields.indices.count * sizeof(uint32_t), true);
    mp_put_buffer(&w, "uvs", fields.uvs.items, fields.uvs.count * sizeof(float), false);
    mp_put_buffer(&w, "colors", fields.colors.items, fields.colors.count * sizeof(float), false);
    mp_put_buffer(&w, "materials", fields.materials.items, fields.materials.count * sizeof(uint32_t), false);
    const mp_json *reply = mp_command(scene, "mesh.add", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.mesh_id = mp_text(mp_get(reply, "meshID"));
    result.name = mp_text(mp_get(reply, "name"));
    return result;
}

mp_mesh_replace_result mp_cmd_mesh_replace(mp_scene *scene, mp_mesh_replace_fields fields) {
    mp_mesh_replace_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_buffer(&w, "positions", fields.positions.items, fields.positions.count * sizeof(double), true);
    mp_put_buffer(&w, "counts", fields.counts.items, fields.counts.count * sizeof(uint32_t), true);
    mp_put_buffer(&w, "indices", fields.indices.items, fields.indices.count * sizeof(uint32_t), true);
    mp_put_buffer(&w, "uvs", fields.uvs.items, fields.uvs.count * sizeof(float), false);
    mp_put_buffer(&w, "colors", fields.colors.items, fields.colors.count * sizeof(float), false);
    mp_put_buffer(&w, "materials", fields.materials.items, fields.materials.count * sizeof(uint32_t), false);
    const mp_json *reply = mp_command(scene, "mesh.replace", mp_end(&w));
    if (!reply) return result;
    result.vertex_count = (long)mp_value(mp_get(reply, "vertexCount"));
    result.edge_count = (long)mp_value(mp_get(reply, "edgeCount"));
    result.face_count = (long)mp_value(mp_get(reply, "faceCount"));
    return result;
}

void mp_cmd_mesh_positions(mp_scene *scene, mp_mesh_positions_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_buffer(&w, "positions", fields.positions.items, fields.positions.count * sizeof(double), true);
    mp_command(scene, "mesh.positions", mp_end(&w));
}

mp_mesh_edit_result mp_cmd_mesh_edit(mp_scene *scene, mp_mesh_edit_fields fields) {
    mp_mesh_edit_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "operation", fields.operation, true);
    mp_put_text(&w, "part", fields.part, false);
    mp_put_integers(&w, "vertices", fields.vertices, false);
    mp_put_integers(&w, "edges", fields.edges, false);
    mp_put_integers(&w, "faces", fields.faces, false);
    mp_put_text(&w, "target", fields.target, false);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "mesh.edit", mp_end(&w));
    if (!reply) return result;
    result.vertex_count = (long)mp_value(mp_get(reply, "vertexCount"));
    result.edge_count = (long)mp_value(mp_get(reply, "edgeCount"));
    result.face_count = (long)mp_value(mp_get(reply, "faceCount"));
    result.result_count = (long)mp_value(mp_get(reply, "resultCount"));
    return result;
}

mp_mesh_reduce_result mp_cmd_mesh_reduce(mp_scene *scene, mp_mesh_reduce_fields fields) {
    mp_mesh_reduce_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_long(&w, "triangles", fields.triangles);
    mp_put_texts(&w, "protect", fields.protect, false);
    if (fields.protection.set) mp_put_double(&w, "protection", fields.protection.value);
    if (fields.symmetric.set) mp_put_bool(&w, "symmetric", fields.symmetric.value);
    const mp_json *reply = mp_command(scene, "mesh.reduce", mp_end(&w));
    if (!reply) return result;
    result.vertex_count = (long)mp_value(mp_get(reply, "vertexCount"));
    result.edge_count = (long)mp_value(mp_get(reply, "edgeCount"));
    result.face_count = (long)mp_value(mp_get(reply, "faceCount"));
    result.triangles = (long)mp_value(mp_get(reply, "triangles"));
    result.before = (long)mp_value(mp_get(reply, "before"));
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    return result;
}

mp_mesh_layers_result mp_cmd_mesh_layers(mp_scene *scene, mp_mesh_layers_fields fields) {
    mp_mesh_layers_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    const mp_json *reply = mp_command(scene, "mesh.layers", mp_end(&w));
    if (!reply) return result;
    result.uv = mp_get(reply, "uv");
    result.color = mp_get(reply, "color");
    return result;
}

mp_mesh_add_layer_result mp_cmd_mesh_add_layer(mp_scene *scene, mp_mesh_add_layer_fields fields) {
    mp_mesh_add_layer_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "layer", fields.layer, true);
    mp_put_text(&w, "name", fields.name, true);
    const mp_json *reply = mp_command(scene, "mesh.addLayer", mp_end(&w));
    if (!reply) return result;
    result.layer_id = (long)mp_value(mp_get(reply, "layerID"));
    return result;
}

void mp_cmd_mesh_set_layer(mp_scene *scene, mp_mesh_set_layer_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "layer", fields.layer, true);
    mp_put_long(&w, "layerID", fields.layer_id);
    mp_put_text(&w, "name", fields.name, false);
    if (fields.index.set) mp_put_long(&w, "index", fields.index.value);
    if (fields.active.set) mp_put_bool(&w, "active", fields.active.value);
    if (fields.render.set) mp_put_bool(&w, "render", fields.render.value);
    mp_command(scene, "mesh.setLayer", mp_end(&w));
}

void mp_cmd_mesh_remove_layer(mp_scene *scene, mp_mesh_remove_layer_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "layer", fields.layer, true);
    mp_put_long(&w, "layerID", fields.layer_id);
    mp_command(scene, "mesh.removeLayer", mp_end(&w));
}

mp_mesh_paint_colors_result mp_cmd_mesh_paint_colors(mp_scene *scene, mp_mesh_paint_colors_fields fields) {
    mp_mesh_paint_colors_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_buffer(&w, "positions", fields.positions.items, fields.positions.count * sizeof(double), true);
    mp_put_double(&w, "radius", fields.radius);
    if (fields.color.set) mp_put_numbers(&w, "color", (double[]){fields.color.x, fields.color.y, fields.color.z}, 3);
    if (fields.strength.set) mp_put_double(&w, "strength", fields.strength.value);
    if (fields.hardness.set) mp_put_double(&w, "hardness", fields.hardness.value);
    mp_put_text(&w, "mode", fields.mode, false);
    if (fields.whole_faces.set) mp_put_bool(&w, "wholeFaces", fields.whole_faces.value);
    if (fields.mirror.set) mp_put_bool(&w, "mirror", fields.mirror.value);
    mp_put_integers(&w, "faces", fields.faces, false);
    mp_put_text(&w, "paletteColor", fields.palette_color, false);
    const mp_json *reply = mp_command(scene, "mesh.paintColors", mp_end(&w));
    if (!reply) return result;
    result.corners = (long)mp_value(mp_get(reply, "corners"));
    return result;
}

void mp_cmd_mesh_fill_colors(mp_scene *scene, mp_mesh_fill_colors_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_numbers(&w, "color", (double[]){fields.color.x, fields.color.y, fields.color.z}, 3);
    mp_put_integers(&w, "faces", fields.faces, false);
    mp_command(scene, "mesh.fillColors", mp_end(&w));
}

mp_physics_refine_result mp_cmd_physics_refine(mp_scene *scene, mp_physics_refine_fields fields) {
    mp_physics_refine_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    const mp_json *reply = mp_command(scene, "physics.refine", mp_end(&w));
    if (!reply) return result;
    result.faces = (long)mp_value(mp_get(reply, "faces"));
    return result;
}

mp_light_add_result mp_cmd_light_add(mp_scene *scene, mp_light_add_fields fields) {
    mp_light_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "name", fields.name, true);
    mp_put_text(&w, "kind", fields.kind, true);
    if (fields.translation.set) mp_put_numbers(&w, "translation", (double[]){fields.translation.x, fields.translation.y, fields.translation.z}, 3);
    if (fields.look_at.set) mp_put_numbers(&w, "lookAt", (double[]){fields.look_at.x, fields.look_at.y, fields.look_at.z}, 3);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "light.add", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.name = mp_text(mp_get(reply, "name"));
    return result;
}

void mp_cmd_light_set(mp_scene *scene, mp_light_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_json(&w, "settings", fields.settings);
    mp_command(scene, "light.set", mp_end(&w));
}

mp_camera_add_result mp_cmd_camera_add(mp_scene *scene, mp_camera_add_fields fields) {
    mp_camera_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "name", fields.name, true);
    if (fields.translation.set) mp_put_numbers(&w, "translation", (double[]){fields.translation.x, fields.translation.y, fields.translation.z}, 3);
    if (fields.look_at.set) mp_put_numbers(&w, "lookAt", (double[]){fields.look_at.x, fields.look_at.y, fields.look_at.z}, 3);
    if (fields.active.set) mp_put_bool(&w, "active", fields.active.value);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "camera.add", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.name = mp_text(mp_get(reply, "name"));
    return result;
}

void mp_cmd_camera_set(mp_scene *scene, mp_camera_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    if (fields.active.set) mp_put_bool(&w, "active", fields.active.value);
    mp_put_json(&w, "settings", fields.settings);
    mp_command(scene, "camera.set", mp_end(&w));
}

void mp_cmd_object_look_at(mp_scene *scene, mp_object_look_at_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_numbers(&w, "lookAt", (double[]){fields.look_at.x, fields.look_at.y, fields.look_at.z}, 3);
    mp_command(scene, "object.lookAt", mp_end(&w));
}

mp_volume_add_result mp_cmd_volume_add(mp_scene *scene, mp_volume_add_fields fields) {
    mp_volume_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "name", fields.name, true);
    mp_put_text(&w, "kind", fields.kind, true);
    if (fields.translation.set) mp_put_numbers(&w, "translation", (double[]){fields.translation.x, fields.translation.y, fields.translation.z}, 3);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "volume.add", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.name = mp_text(mp_get(reply, "name"));
    return result;
}

void mp_cmd_volume_set(mp_scene *scene, mp_volume_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "kind", fields.kind, false);
    mp_put_texts(&w, "keep", fields.keep, false);
    mp_put_json(&w, "settings", fields.settings);
    mp_command(scene, "volume.set", mp_end(&w));
}

void mp_cmd_volume_emitter(mp_scene *scene, mp_volume_emitter_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "sourceID", fields.source_id, true);
    if (fields.enabled.set) mp_put_bool(&w, "enabled", fields.enabled.value);
    mp_put_json(&w, "settings", fields.settings);
    mp_command(scene, "volume.emitter", mp_end(&w));
}

void mp_cmd_volume_obstacle(mp_scene *scene, mp_volume_obstacle_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "sourceID", fields.source_id, true);
    if (fields.enabled.set) mp_put_bool(&w, "enabled", fields.enabled.value);
    mp_command(scene, "volume.obstacle", mp_end(&w));
}

void mp_cmd_volume_remove_source(mp_scene *scene, mp_volume_remove_source_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "sourceID", fields.source_id, true);
    mp_command(scene, "volume.removeSource", mp_end(&w));
}

void mp_cmd_particles_set(mp_scene *scene, mp_particles_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "starter", fields.starter, false);
    mp_put_json(&w, "settings", fields.settings);
    mp_command(scene, "particles.set", mp_end(&w));
}

void mp_cmd_particles_remove(mp_scene *scene, mp_particles_remove_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_command(scene, "particles.remove", mp_end(&w));
}

mp_force_add_result mp_cmd_force_add(mp_scene *scene, mp_force_add_fields fields) {
    mp_force_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "name", fields.name, true);
    mp_put_text(&w, "kind", fields.kind, true);
    mp_put_text(&w, "nearID", fields.near_id, false);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "force.add", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    return result;
}

void mp_cmd_force_set(mp_scene *scene, mp_force_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "kind", fields.kind, false);
    mp_put_json(&w, "settings", fields.settings);
    mp_command(scene, "force.set", mp_end(&w));
}

void mp_cmd_force_remove(mp_scene *scene, mp_force_remove_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_command(scene, "force.remove", mp_end(&w));
}

mp_shatter_break__result mp_cmd_shatter_break_(mp_scene *scene, mp_shatter_break__fields fields) {
    mp_shatter_break__result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "shatter.break", mp_end(&w));
    if (!reply) return result;
    result.pieces = mp_take_texts(scene, mp_get(reply, "pieces"));
    result.mass = (double)mp_value(mp_get(reply, "mass"));
    if (mp_get(reply, "strength")) { result.strength.value = (double)mp_value(mp_get(reply, "strength")); result.strength.set = true; }
    if (mp_get(reply, "neededStrength")) { result.needed_strength.value = (double)mp_value(mp_get(reply, "neededStrength")); result.needed_strength.set = true; }
    result.warning = mp_text(mp_get(reply, "warning"));
    return result;
}

void mp_cmd_shatter_set(mp_scene *scene, mp_shatter_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_json(&w, "settings", fields.settings);
    mp_command(scene, "shatter.set", mp_end(&w));
}

mp_shatter_restore_result mp_cmd_shatter_restore(mp_scene *scene, mp_shatter_restore_fields fields) {
    mp_shatter_restore_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    const mp_json *reply = mp_command(scene, "shatter.restore", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    return result;
}

mp_rigs_list_result mp_cmd_rigs_list(mp_scene *scene) {
    mp_rigs_list_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    const mp_json *reply = mp_command(scene, "rigs.list", mp_end(&w));
    if (!reply) return result;
    result.rigs = mp_get(reply, "rigs");
    return result;
}

mp_object_attach_to_bone_result mp_cmd_object_attach_to_bone(mp_scene *scene, mp_object_attach_to_bone_fields fields) {
    mp_object_attach_to_bone_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "boneID", fields.bone_id, true);
    mp_put_text(&w, "place", fields.place, false);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    if (fields.frame.set) mp_put_long(&w, "frame", fields.frame.value);
    const mp_json *reply = mp_command(scene, "object.attachToBone", mp_end(&w));
    if (!reply) return result;
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    return result;
}

mp_object_pick_up_result mp_cmd_object_pick_up(mp_scene *scene, mp_object_pick_up_fields fields) {
    mp_object_pick_up_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "boneID", fields.bone_id, true);
    mp_put_text(&w, "place", fields.place, false);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    if (fields.frame.set) mp_put_long(&w, "frame", fields.frame.value);
    const mp_json *reply = mp_command(scene, "object.pickUp", mp_end(&w));
    if (!reply) return result;
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    return result;
}

mp_object_let_go_result mp_cmd_object_let_go(mp_scene *scene, mp_object_let_go_fields fields) {
    mp_object_let_go_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    if (fields.frame.set) mp_put_long(&w, "frame", fields.frame.value);
    const mp_json *reply = mp_command(scene, "object.letGo", mp_end(&w));
    if (!reply) return result;
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    return result;
}

mp_object_detach_from_bone_result mp_cmd_object_detach_from_bone(mp_scene *scene, mp_object_detach_from_bone_fields fields) {
    mp_object_detach_from_bone_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    if (fields.frame.set) mp_put_long(&w, "frame", fields.frame.value);
    const mp_json *reply = mp_command(scene, "object.detachFromBone", mp_end(&w));
    if (!reply) return result;
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    return result;
}

mp_rig_get_result mp_cmd_rig_get(mp_scene *scene, mp_rig_get_fields fields) {
    mp_rig_get_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    const mp_json *reply = mp_command(scene, "rig.get", mp_end(&w));
    if (!reply) return result;
    result.name = mp_text(mp_get(reply, "name"));
    result.bones = mp_get(reply, "bones");
    result.groups = mp_get(reply, "groups");
    result.poses = mp_get(reply, "poses");
    result.ik = mp_get(reply, "ik");
    result.shapes = mp_get(reply, "shapes");
    return result;
}

void mp_cmd_rig_remove(mp_scene *scene, mp_rig_remove_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_command(scene, "rig.remove", mp_end(&w));
}

void mp_cmd_rig_lock_bone(mp_scene *scene, mp_rig_lock_bone_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "boneID", fields.bone_id, true);
    mp_put_bool(&w, "locked", fields.locked);
    mp_command(scene, "rig.lockBone", mp_end(&w));
}

mp_rig_get_weights_result mp_cmd_rig_get_weights(mp_scene *scene, mp_rig_get_weights_fields fields) {
    mp_rig_get_weights_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    const mp_json *reply = mp_command(scene, "rig.getWeights", mp_end(&w));
    if (!reply) return result;
    result.skeleton_id = mp_text(mp_get(reply, "skeletonID"));
    result.bones = mp_take_texts(scene, mp_get(reply, "bones"));
    result.joints.items = mp_take_buffer(scene, mp_get(reply, "joints"), sizeof(uint32_t), &result.joints.count);
    result.weights.items = mp_take_buffer(scene, mp_get(reply, "weights"), sizeof(float), &result.weights.count);
    result.more_joints.items = mp_take_buffer(scene, mp_get(reply, "moreJoints"), sizeof(uint32_t), &result.more_joints.count);
    result.more_weights.items = mp_take_buffer(scene, mp_get(reply, "moreWeights"), sizeof(float), &result.more_weights.count);
    return result;
}

mp_rig_set_weights_result mp_cmd_rig_set_weights(mp_scene *scene, mp_rig_set_weights_fields fields) {
    mp_rig_set_weights_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_texts(&w, "bones", fields.bones, true);
    mp_put_buffer(&w, "joints", fields.joints.items, fields.joints.count * sizeof(uint32_t), true);
    mp_put_buffer(&w, "weights", fields.weights.items, fields.weights.count * sizeof(float), true);
    mp_put_buffer(&w, "moreJoints", fields.more_joints.items, fields.more_joints.count * sizeof(uint32_t), false);
    mp_put_buffer(&w, "moreWeights", fields.more_weights.items, fields.more_weights.count * sizeof(float), false);
    mp_put_buffer(&w, "indices", fields.indices.items, fields.indices.count * sizeof(uint32_t), false);
    const mp_json *reply = mp_command(scene, "rig.setWeights", mp_end(&w));
    if (!reply) return result;
    result.changed = (long)mp_value(mp_get(reply, "changed"));
    return result;
}

mp_rig_reduce_bones_result mp_cmd_rig_reduce_bones(mp_scene *scene, mp_rig_reduce_bones_fields fields) {
    mp_rig_reduce_bones_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_texts(&w, "bones", fields.bones, true);
    if (fields.count.set) mp_put_long(&w, "count", fields.count.value);
    const mp_json *reply = mp_command(scene, "rig.reduceBones", mp_end(&w));
    if (!reply) return result;
    result.before = (long)mp_value(mp_get(reply, "before"));
    result.after = (long)mp_value(mp_get(reply, "after"));
    result.points = (long)mp_value(mp_get(reply, "points"));
    result.removed = mp_get(reply, "removed");
    result.shift = mp_get(reply, "shift");
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    result.summary = mp_text(mp_get(reply, "summary"));
    return result;
}

void mp_cmd_rig_parent_bone(mp_scene *scene, mp_rig_parent_bone_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "boneID", fields.bone_id, true);
    mp_put_text(&w, "parentBoneID", fields.parent_bone_id, false);
    mp_command(scene, "rig.parentBone", mp_end(&w));
}

mp_rig_mirror_bone_result mp_cmd_rig_mirror_bone(mp_scene *scene, mp_rig_mirror_bone_fields fields) {
    mp_rig_mirror_bone_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "boneID", fields.bone_id, true);
    const mp_json *reply = mp_command(scene, "rig.mirrorBone", mp_end(&w));
    if (!reply) return result;
    result.bones = mp_get(reply, "bones");
    return result;
}

mp_rig_group_result mp_cmd_rig_group(mp_scene *scene, mp_rig_group_fields fields) {
    mp_rig_group_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "operation", fields.operation, false);
    mp_put_text(&w, "groupID", fields.group_id, false);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_texts(&w, "bones", fields.bones, false);
    mp_put_text(&w, "groupColor", fields.group_color, false);
    if (fields.visible.set) mp_put_bool(&w, "visible", fields.visible.value);
    const mp_json *reply = mp_command(scene, "rig.group", mp_end(&w));
    if (!reply) return result;
    result.groups = mp_get(reply, "groups");
    return result;
}

void mp_cmd_rig_remove_pose(mp_scene *scene, mp_rig_remove_pose_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "poseID", fields.pose_id, true);
    mp_command(scene, "rig.removePose", mp_end(&w));
}

void mp_cmd_rig_match_ik(mp_scene *scene, mp_rig_match_ik_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "ikID", fields.ik_id, true);
    if (fields.value.set) mp_put_double(&w, "value", fields.value.value);
    mp_command(scene, "rig.matchIK", mp_end(&w));
}

void mp_cmd_rig_remove_ik(mp_scene *scene, mp_rig_remove_ik_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "ikID", fields.ik_id, true);
    mp_command(scene, "rig.removeIK", mp_end(&w));
}

void mp_cmd_rig_drive_shape(mp_scene *scene, mp_rig_drive_shape_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "shapeKeyID", fields.shape_key_id, true);
    mp_put_text(&w, "boneID", fields.bone_id, false);
    if (fields.rotation.set) mp_put_numbers(&w, "rotation", (double[]){fields.rotation.x, fields.rotation.y, fields.rotation.z, fields.rotation.w}, 4);
    if (fields.falloff_degrees.set) mp_put_double(&w, "falloffDegrees", fields.falloff_degrees.value);
    if (fields.value.set) mp_put_double(&w, "value", fields.value.value);
    if (fields.enabled.set) mp_put_bool(&w, "enabled", fields.enabled.value);
    mp_command(scene, "rig.driveShape", mp_end(&w));
}

mp_character_add_result mp_cmd_character_add(mp_scene *scene, mp_character_add_fields fields) {
    mp_character_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "name", fields.name, true);
    mp_put_text(&w, "build", fields.build, false);
    if (fields.height.set) mp_put_double(&w, "height", fields.height.value);
    if (fields.head.set) mp_put_double(&w, "head", fields.head.value);
    if (fields.legs.set) mp_put_double(&w, "legs", fields.legs.value);
    if (fields.width.set) mp_put_double(&w, "width", fields.width.value);
    mp_put_text(&w, "detail", fields.detail, false);
    mp_put_text(&w, "faceStyle", fields.face_style, false);
    if (fields.skin.set) mp_put_numbers(&w, "skin", (double[]){fields.skin.red, fields.skin.green, fields.skin.blue, fields.skin.opacity}, 4);
    if (fields.hair.set) mp_put_numbers(&w, "hair", (double[]){fields.hair.red, fields.hair.green, fields.hair.blue, fields.hair.opacity}, 4);
    if (fields.top.set) mp_put_numbers(&w, "top", (double[]){fields.top.red, fields.top.green, fields.top.blue, fields.top.opacity}, 4);
    if (fields.bottom.set) mp_put_numbers(&w, "bottom", (double[]){fields.bottom.red, fields.bottom.green, fields.bottom.blue, fields.bottom.opacity}, 4);
    if (fields.shoes.set) mp_put_numbers(&w, "shoes", (double[]){fields.shoes.red, fields.shoes.green, fields.shoes.blue, fields.shoes.opacity}, 4);
    if (fields.eyes.set) mp_put_numbers(&w, "eyes", (double[]){fields.eyes.red, fields.eyes.green, fields.eyes.blue, fields.eyes.opacity}, 4);
    if (fields.lips.set) mp_put_numbers(&w, "lips", (double[]){fields.lips.red, fields.lips.green, fields.lips.blue, fields.lips.opacity}, 4);
    if (fields.belt.set) mp_put_numbers(&w, "belt", (double[]){fields.belt.red, fields.belt.green, fields.belt.blue, fields.belt.opacity}, 4);
    if (fields.eye_whites.set) mp_put_numbers(&w, "eyeWhites", (double[]){fields.eye_whites.red, fields.eye_whites.green, fields.eye_whites.blue, fields.eye_whites.opacity}, 4);
    if (fields.pupils.set) mp_put_numbers(&w, "pupils", (double[]){fields.pupils.red, fields.pupils.green, fields.pupils.blue, fields.pupils.opacity}, 4);
    if (fields.brows.set) mp_put_numbers(&w, "brows", (double[]){fields.brows.red, fields.brows.green, fields.brows.blue, fields.brows.opacity}, 4);
    if (fields.mouth.set) mp_put_numbers(&w, "mouth", (double[]){fields.mouth.red, fields.mouth.green, fields.mouth.blue, fields.mouth.opacity}, 4);
    if (fields.nails.set) mp_put_numbers(&w, "nails", (double[]){fields.nails.red, fields.nails.green, fields.nails.blue, fields.nails.opacity}, 4);
    mp_put_text(&w, "hands", fields.hands, false);
    if (fields.hand_size.set) mp_put_double(&w, "handSize", fields.hand_size.value);
    if (fields.finger_length.set) mp_put_double(&w, "fingerLength", fields.finger_length.value);
    if (fields.finger_thickness.set) mp_put_double(&w, "fingerThickness", fields.finger_thickness.value);
    if (fields.knuckles.set) mp_put_double(&w, "knuckles", fields.knuckles.value);
    if (fields.nail_length.set) mp_put_double(&w, "nailLength", fields.nail_length.value);
    if (fields.expressions.set) mp_put_bool(&w, "expressions", fields.expressions.value);
    if (fields.blinks.set) mp_put_bool(&w, "blinks", fields.blinks.value);
    if (fields.translation.set) mp_put_numbers(&w, "translation", (double[]){fields.translation.x, fields.translation.y, fields.translation.z}, 3);
    if (fields.turn_degrees.set) mp_put_double(&w, "turnDegrees", fields.turn_degrees.value);
    mp_put_texts(&w, "moves", fields.moves, false);
    mp_put_text(&w, "style", fields.style, false);
    if (fields.speed.set) mp_put_double(&w, "speed", fields.speed.value);
    if (fields.fps.set) mp_put_long(&w, "fps", fields.fps.value);
    const mp_json *reply = mp_command(scene, "character.add", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.name = mp_text(mp_get(reply, "name"));
    result.skeleton_id = mp_text(mp_get(reply, "skeletonID"));
    result.clips = mp_get(reply, "clips");
    result.expressions = mp_take_texts(scene, mp_get(reply, "expressions"));
    result.grip = mp_get(reply, "grip");
    result.gun_grip = mp_get(reply, "gunGrip");
    return result;
}

mp_character_hair_result mp_cmd_character_hair(mp_scene *scene, mp_character_hair_fields fields) {
    mp_character_hair_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "style", fields.style, false);
    mp_put_text(&w, "finish", fields.finish, false);
    if (fields.length.set) mp_put_double(&w, "length", fields.length.value);
    if (fields.volume.set) mp_put_double(&w, "volume", fields.volume.value);
    if (fields.parting.set) mp_put_double(&w, "parting", fields.parting.value);
    if (fields.curl.set) mp_put_double(&w, "curl", fields.curl.value);
    if (fields.mess.set) mp_put_double(&w, "mess", fields.mess.value);
    if (fields.density.set) mp_put_double(&w, "density", fields.density.value);
    if (fields.seed.set) mp_put_long(&w, "seed", fields.seed.value);
    if (fields.color.set) mp_put_numbers(&w, "color", (double[]){fields.color.red, fields.color.green, fields.color.blue, fields.color.opacity}, 4);
    mp_put_json(&w, "layers", fields.layers);
    mp_put_json(&w, "picture", fields.picture);
    if (fields.swing.set) mp_put_double(&w, "swing", fields.swing.value);
    if (fields.stiffness.set) mp_put_double(&w, "stiffness", fields.stiffness.value);
    if (fields.over_eyes.set) mp_put_double(&w, "overEyes", fields.over_eyes.value);
    if (fields.shine_height.set) mp_put_double(&w, "shineHeight", fields.shine_height.value);
    if (fields.shine_strength.set) mp_put_double(&w, "shineStrength", fields.shine_strength.value);
    if (fields.darkness.set) mp_put_double(&w, "darkness", fields.darkness.value);
    if (fields.ribbon_color.set) mp_put_numbers(&w, "ribbonColor", (double[]){fields.ribbon_color.red, fields.ribbon_color.green, fields.ribbon_color.blue, fields.ribbon_color.opacity}, 4);
    const mp_json *reply = mp_command(scene, "character.hair", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.triangles = (long)mp_value(mp_get(reply, "triangles"));
    result.layers = mp_get(reply, "layers");
    if (mp_get(reply, "swing")) { result.swing.value = (double)mp_value(mp_get(reply, "swing")); result.swing.set = true; }
    if (mp_get(reply, "stiffness")) { result.stiffness.value = (double)mp_value(mp_get(reply, "stiffness")); result.stiffness.set = true; }
    if (mp_get(reply, "overEyes")) { result.over_eyes.value = (double)mp_value(mp_get(reply, "overEyes")); result.over_eyes.set = true; }
    if (mp_get(reply, "shineHeight")) { result.shine_height.value = (double)mp_value(mp_get(reply, "shineHeight")); result.shine_height.set = true; }
    if (mp_get(reply, "shineStrength")) { result.shine_strength.value = (double)mp_value(mp_get(reply, "shineStrength")); result.shine_strength.set = true; }
    if (mp_get(reply, "darkness")) { result.darkness.value = (double)mp_value(mp_get(reply, "darkness")); result.darkness.set = true; }
    return result;
}

mp_character_face_result mp_cmd_character_face(mp_scene *scene, mp_character_face_fields fields) {
    mp_character_face_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "preset", fields.preset, false);
    mp_put_json(&w, "settings", fields.settings);
    mp_put_text(&w, "look", fields.look, false);
    if (fields.amount.set) mp_put_double(&w, "amount", fields.amount.value);
    if (fields.reset.set) mp_put_bool(&w, "reset", fields.reset.value);
    const mp_json *reply = mp_command(scene, "character.face", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.look = mp_text(mp_get(reply, "look"));
    result.settings = mp_get(reply, "settings");
    return result;
}

mp_character_blink_result mp_cmd_character_blink(mp_scene *scene, mp_character_blink_fields fields) {
    mp_character_blink_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    if (fields.enabled.set) mp_put_bool(&w, "enabled", fields.enabled.value);
    const mp_json *reply = mp_command(scene, "character.blink", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.enabled = mp_get(reply, "enabled") && mp_get(reply, "enabled")->flag;
    return result;
}

mp_character_ruffle_result mp_cmd_character_ruffle(mp_scene *scene, mp_character_ruffle_fields fields) {
    mp_character_ruffle_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "place", fields.place, false);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "character.ruffle", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.triangles = (long)mp_value(mp_get(reply, "triangles"));
    return result;
}

mp_character_hands_result mp_cmd_character_hands(mp_scene *scene, mp_character_hands_fields fields) {
    mp_character_hands_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "side", fields.side, false);
    mp_put_text(&w, "pose", fields.pose, false);
    mp_put_text(&w, "toward", fields.toward, false);
    if (fields.amount.set) mp_put_double(&w, "amount", fields.amount.value);
    if (fields.curl.set) mp_put_double(&w, "curl", fields.curl.value);
    if (fields.spread.set) mp_put_double(&w, "spread", fields.spread.value);
    if (fields.thumb.set) mp_put_double(&w, "thumb", fields.thumb.value);
    mp_put_text(&w, "gripID", fields.grip_id, false);
    mp_put_text(&w, "grasp", fields.grasp, false);
    if (fields.wrist.set) mp_put_bool(&w, "wrist", fields.wrist.value);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    if (fields.frame.set) mp_put_long(&w, "frame", fields.frame.value);
    const mp_json *reply = mp_command(scene, "character.hands", mp_end(&w));
    if (!reply) return result;
    result.touching = mp_get(reply, "touching");
    result.clips = mp_take_texts(scene, mp_get(reply, "clips"));
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    return result;
}

mp_character_dress_result mp_cmd_character_dress(mp_scene *scene, mp_character_dress_fields fields) {
    mp_character_dress_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "outfit", fields.outfit, false);
    mp_put_texts(&w, "pieces", fields.pieces, false);
    mp_put_texts(&w, "takeOff", fields.take_off, false);
    if (fields.looseness.set) mp_put_double(&w, "looseness", fields.looseness.value);
    if (fields.length.set) mp_put_double(&w, "length", fields.length.value);
    if (fields.sleeves.set) mp_put_double(&w, "sleeves", fields.sleeves.value);
    mp_put_text(&w, "bootShape", fields.boot_shape, false);
    mp_put_text(&w, "shirtShape", fields.shirt_shape, false);
    if (fields.color.set) mp_put_numbers(&w, "color", (double[]){fields.color.red, fields.color.green, fields.color.blue, fields.color.opacity}, 4);
    if (fields.trim.set) mp_put_numbers(&w, "trim", (double[]){fields.trim.red, fields.trim.green, fields.trim.blue, fields.trim.opacity}, 4);
    if (fields.triangles.set) mp_put_long(&w, "triangles", fields.triangles.value);
    if (fields.replace.set) mp_put_bool(&w, "replace", fields.replace.value);
    const mp_json *reply = mp_command(scene, "character.dress", mp_end(&w));
    if (!reply) return result;
    result.pieces = mp_get(reply, "pieces");
    result.triangles = (long)mp_value(mp_get(reply, "triangles"));
    return result;
}

mp_character_strap_result mp_cmd_character_strap(mp_scene *scene, mp_character_strap_fields fields) {
    mp_character_strap_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "id", fields.id, false);
    mp_put_text(&w, "strapSet", fields.strap_set, false);
    mp_put_json(&w, "strap", fields.strap);
    if (fields.remove.set) mp_put_bool(&w, "remove", fields.remove.value);
    const mp_json *reply = mp_command(scene, "character.strap", mp_end(&w));
    if (!reply) return result;
    result.straps = mp_get(reply, "straps");
    result.triangles = (long)mp_value(mp_get(reply, "triangles"));
    return result;
}

mp_character_moves_result mp_cmd_character_moves(mp_scene *scene, mp_character_moves_fields fields) {
    mp_character_moves_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_texts(&w, "moves", fields.moves, false);
    mp_put_text(&w, "style", fields.style, false);
    if (fields.speed.set) mp_put_double(&w, "speed", fields.speed.value);
    if (fields.fps.set) mp_put_long(&w, "fps", fields.fps.value);
    if (fields.replace.set) mp_put_bool(&w, "replace", fields.replace.value);
    const mp_json *reply = mp_command(scene, "character.moves", mp_end(&w));
    if (!reply) return result;
    result.clips = mp_get(reply, "clips");
    result.grip = mp_get(reply, "grip");
    result.gun_grip = mp_get(reply, "gunGrip");
    return result;
}

mp_character_gun_result mp_cmd_character_gun(mp_scene *scene, mp_character_gun_fields fields) {
    mp_character_gun_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_text(&w, "gun", fields.gun, true);
    mp_put_texts(&w, "moves", fields.moves, false);
    mp_put_text(&w, "style", fields.style, false);
    if (fields.speed.set) mp_put_double(&w, "speed", fields.speed.value);
    if (fields.fps.set) mp_put_long(&w, "fps", fields.fps.value);
    if (fields.replace.set) mp_put_bool(&w, "replace", fields.replace.value);
    const mp_json *reply = mp_command(scene, "character.gun", mp_end(&w));
    if (!reply) return result;
    result.gun_id = mp_text(mp_get(reply, "gunID"));
    result.bolt_id = mp_text(mp_get(reply, "boltID"));
    result.magazine_id = mp_text(mp_get(reply, "magazineID"));
    result.is_new = mp_get(reply, "isNew") && mp_get(reply, "isNew")->flag;
    result.hidden = mp_take_texts(scene, mp_get(reply, "hidden"));
    result.clips = mp_get(reply, "clips");
    return result;
}

mp_animal_add_result mp_cmd_animal_add(mp_scene *scene, mp_animal_add_fields fields) {
    mp_animal_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "name", fields.name, true);
    mp_put_text(&w, "animal", fields.animal, false);
    if (fields.height.set) mp_put_double(&w, "height", fields.height.value);
    if (fields.length.set) mp_put_double(&w, "length", fields.length.value);
    if (fields.legs.set) mp_put_double(&w, "legs", fields.legs.value);
    if (fields.neck.set) mp_put_double(&w, "neck", fields.neck.value);
    if (fields.neck_angle.set) mp_put_double(&w, "neckAngle", fields.neck_angle.value);
    if (fields.head.set) mp_put_double(&w, "head", fields.head.value);
    if (fields.head_angle.set) mp_put_double(&w, "headAngle", fields.head_angle.value);
    if (fields.snout.set) mp_put_double(&w, "snout", fields.snout.value);
    if (fields.ears.set) mp_put_double(&w, "ears", fields.ears.value);
    if (fields.tail.set) mp_put_double(&w, "tail", fields.tail.value);
    if (fields.tail_width.set) mp_put_double(&w, "tailWidth", fields.tail_width.value);
    if (fields.tail_angle.set) mp_put_double(&w, "tailAngle", fields.tail_angle.value);
    if (fields.width.set) mp_put_double(&w, "width", fields.width.value);
    if (fields.cannon.set) mp_put_double(&w, "cannon", fields.cannon.value);
    if (fields.hooves.set) mp_put_bool(&w, "hooves", fields.hooves.value);
    if (fields.mane.set) mp_put_bool(&w, "mane", fields.mane.value);
    if (fields.antlers.set) mp_put_bool(&w, "antlers", fields.antlers.value);
    if (fields.coat.set) mp_put_numbers(&w, "coat", (double[]){fields.coat.red, fields.coat.green, fields.coat.blue, fields.coat.opacity}, 4);
    if (fields.belly.set) mp_put_numbers(&w, "belly", (double[]){fields.belly.red, fields.belly.green, fields.belly.blue, fields.belly.opacity}, 4);
    if (fields.hair.set) mp_put_numbers(&w, "hair", (double[]){fields.hair.red, fields.hair.green, fields.hair.blue, fields.hair.opacity}, 4);
    if (fields.feet.set) mp_put_numbers(&w, "feet", (double[]){fields.feet.red, fields.feet.green, fields.feet.blue, fields.feet.opacity}, 4);
    if (fields.nose.set) mp_put_numbers(&w, "nose", (double[]){fields.nose.red, fields.nose.green, fields.nose.blue, fields.nose.opacity}, 4);
    if (fields.eyes.set) mp_put_numbers(&w, "eyes", (double[]){fields.eyes.red, fields.eyes.green, fields.eyes.blue, fields.eyes.opacity}, 4);
    if (fields.ear_fur.set) mp_put_numbers(&w, "earFur", (double[]){fields.ear_fur.red, fields.ear_fur.green, fields.ear_fur.blue, fields.ear_fur.opacity}, 4);
    if (fields.horn.set) mp_put_numbers(&w, "horn", (double[]){fields.horn.red, fields.horn.green, fields.horn.blue, fields.horn.opacity}, 4);
    if (fields.translation.set) mp_put_numbers(&w, "translation", (double[]){fields.translation.x, fields.translation.y, fields.translation.z}, 3);
    if (fields.turn_degrees.set) mp_put_double(&w, "turnDegrees", fields.turn_degrees.value);
    mp_put_texts(&w, "moves", fields.moves, false);
    if (fields.speed.set) mp_put_double(&w, "speed", fields.speed.value);
    if (fields.fps.set) mp_put_long(&w, "fps", fields.fps.value);
    const mp_json *reply = mp_command(scene, "animal.add", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    result.name = mp_text(mp_get(reply, "name"));
    result.skeleton_id = mp_text(mp_get(reply, "skeletonID"));
    result.clips = mp_get(reply, "clips");
    return result;
}

mp_animal_shape_result mp_cmd_animal_shape(mp_scene *scene, mp_animal_shape_fields fields) {
    mp_animal_shape_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "animal", fields.animal, false);
    if (fields.height.set) mp_put_double(&w, "height", fields.height.value);
    if (fields.length.set) mp_put_double(&w, "length", fields.length.value);
    if (fields.legs.set) mp_put_double(&w, "legs", fields.legs.value);
    if (fields.neck.set) mp_put_double(&w, "neck", fields.neck.value);
    if (fields.neck_angle.set) mp_put_double(&w, "neckAngle", fields.neck_angle.value);
    if (fields.head.set) mp_put_double(&w, "head", fields.head.value);
    if (fields.head_angle.set) mp_put_double(&w, "headAngle", fields.head_angle.value);
    if (fields.snout.set) mp_put_double(&w, "snout", fields.snout.value);
    if (fields.ears.set) mp_put_double(&w, "ears", fields.ears.value);
    if (fields.tail.set) mp_put_double(&w, "tail", fields.tail.value);
    if (fields.tail_width.set) mp_put_double(&w, "tailWidth", fields.tail_width.value);
    if (fields.tail_angle.set) mp_put_double(&w, "tailAngle", fields.tail_angle.value);
    if (fields.width.set) mp_put_double(&w, "width", fields.width.value);
    if (fields.cannon.set) mp_put_double(&w, "cannon", fields.cannon.value);
    if (fields.hooves.set) mp_put_bool(&w, "hooves", fields.hooves.value);
    if (fields.mane.set) mp_put_bool(&w, "mane", fields.mane.value);
    if (fields.antlers.set) mp_put_bool(&w, "antlers", fields.antlers.value);
    if (fields.coat.set) mp_put_numbers(&w, "coat", (double[]){fields.coat.red, fields.coat.green, fields.coat.blue, fields.coat.opacity}, 4);
    if (fields.belly.set) mp_put_numbers(&w, "belly", (double[]){fields.belly.red, fields.belly.green, fields.belly.blue, fields.belly.opacity}, 4);
    if (fields.hair.set) mp_put_numbers(&w, "hair", (double[]){fields.hair.red, fields.hair.green, fields.hair.blue, fields.hair.opacity}, 4);
    if (fields.feet.set) mp_put_numbers(&w, "feet", (double[]){fields.feet.red, fields.feet.green, fields.feet.blue, fields.feet.opacity}, 4);
    if (fields.nose.set) mp_put_numbers(&w, "nose", (double[]){fields.nose.red, fields.nose.green, fields.nose.blue, fields.nose.opacity}, 4);
    if (fields.eyes.set) mp_put_numbers(&w, "eyes", (double[]){fields.eyes.red, fields.eyes.green, fields.eyes.blue, fields.eyes.opacity}, 4);
    if (fields.ear_fur.set) mp_put_numbers(&w, "earFur", (double[]){fields.ear_fur.red, fields.ear_fur.green, fields.ear_fur.blue, fields.ear_fur.opacity}, 4);
    if (fields.horn.set) mp_put_numbers(&w, "horn", (double[]){fields.horn.red, fields.horn.green, fields.horn.blue, fields.horn.opacity}, 4);
    const mp_json *reply = mp_command(scene, "animal.shape", mp_end(&w));
    if (!reply) return result;
    result.id = mp_text(mp_get(reply, "id"));
    return result;
}

mp_animal_moves_result mp_cmd_animal_moves(mp_scene *scene, mp_animal_moves_fields fields) {
    mp_animal_moves_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_texts(&w, "moves", fields.moves, false);
    if (fields.speed.set) mp_put_double(&w, "speed", fields.speed.value);
    if (fields.fps.set) mp_put_long(&w, "fps", fields.fps.value);
    if (fields.replace.set) mp_put_bool(&w, "replace", fields.replace.value);
    const mp_json *reply = mp_command(scene, "animal.moves", mp_end(&w));
    if (!reply) return result;
    result.clips = mp_get(reply, "clips");
    return result;
}

mp_motion_check_result mp_cmd_motion_check(mp_scene *scene, mp_motion_check_fields fields) {
    mp_motion_check_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    if (fields.speed.set) mp_put_double(&w, "speed", fields.speed.value);
    const mp_json *reply = mp_command(scene, "motion.check", mp_end(&w));
    if (!reply) return result;
    result.clips = mp_get(reply, "clips");
    return result;
}

mp_motion_transfer_result mp_cmd_motion_transfer(mp_scene *scene, mp_motion_transfer_fields fields) {
    mp_motion_transfer_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "skeletonID", fields.skeleton_id, true);
    mp_put_text(&w, "sourceSkeletonID", fields.source_skeleton_id, true);
    mp_put_text(&w, "clipID", fields.clip_id, true);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_text(&w, "tempo", fields.tempo, false);
    mp_put_text(&w, "travel", fields.travel, false);
    if (fields.faces_forward.set) mp_put_bool(&w, "facesForward", fields.faces_forward.value);
    if (fields.plant_feet.set) mp_put_bool(&w, "plantFeet", fields.plant_feet.value);
    if (fields.loops.set) mp_put_bool(&w, "loops", fields.loops.value);
    if (fields.start_frame.set) mp_put_long(&w, "startFrame", fields.start_frame.value);
    if (fields.end_frame.set) mp_put_long(&w, "endFrame", fields.end_frame.value);
    if (fields.fps.set) mp_put_long(&w, "fps", fields.fps.value);
    mp_put_texts(&w, "bones", fields.bones, false);
    mp_put_texts(&w, "sourceBones", fields.source_bones, false);
    mp_put_texts(&w, "stillBones", fields.still_bones, false);
    if (fields.replace.set) mp_put_bool(&w, "replace", fields.replace.value);
    const mp_json *reply = mp_command(scene, "motion.transfer", mp_end(&w));
    if (!reply) return result;
    result.clip_id = mp_text(mp_get(reply, "clipID"));
    result.name = mp_text(mp_get(reply, "name"));
    result.frames = (long)mp_value(mp_get(reply, "frames"));
    result.fps = (long)mp_value(mp_get(reply, "fps"));
    result.loops = mp_get(reply, "loops") && mp_get(reply, "loops")->flag;
    result.speed = (double)mp_value(mp_get(reply, "speed"));
    result.feet_planted = mp_get(reply, "feetPlanted") && mp_get(reply, "feetPlanted")->flag;
    result.matches = mp_get(reply, "matches");
    result.findings = mp_take_texts(scene, mp_get(reply, "findings"));
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    return result;
}

void mp_cmd_key_move(mp_scene *scene, mp_key_move_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (fields.frames.set) mp_put_double(&w, "frames", fields.frames.value);
    if (fields.value.set) mp_put_double(&w, "value", fields.value.value);
    mp_put_integers(&w, "axes", fields.axes, false);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    mp_put_text(&w, "ownerID", fields.owner_id, false);
    mp_put_texts(&w, "curves", fields.curves, false);
    mp_put_texts(&w, "keys", fields.keys, false);
    if (fields.from_frame.set) mp_put_double(&w, "fromFrame", fields.from_frame.value);
    if (fields.to_frame.set) mp_put_double(&w, "toFrame", fields.to_frame.value);
    mp_command(scene, "key.move", mp_end(&w));
}

void mp_cmd_key_scale(mp_scene *scene, mp_key_scale_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_double(&w, "pivotFrame", fields.pivot_frame);
    mp_put_double(&w, "factor", fields.factor);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    mp_put_text(&w, "ownerID", fields.owner_id, false);
    mp_put_texts(&w, "curves", fields.curves, false);
    mp_put_texts(&w, "keys", fields.keys, false);
    if (fields.from_frame.set) mp_put_double(&w, "fromFrame", fields.from_frame.value);
    if (fields.to_frame.set) mp_put_double(&w, "toFrame", fields.to_frame.value);
    mp_command(scene, "key.scale", mp_end(&w));
}

void mp_cmd_key_handle(mp_scene *scene, mp_key_handle_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "side", fields.side, true);
    mp_put_double(&w, "slope", fields.slope);
    if (fields.axis.set) mp_put_long(&w, "axis", fields.axis.value);
    if (fields.weight.set) mp_put_double(&w, "weight", fields.weight.value);
    if (fields.aligned.set) mp_put_bool(&w, "aligned", fields.aligned.value);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    mp_put_text(&w, "ownerID", fields.owner_id, false);
    mp_put_texts(&w, "curves", fields.curves, false);
    mp_put_texts(&w, "keys", fields.keys, false);
    if (fields.from_frame.set) mp_put_double(&w, "fromFrame", fields.from_frame.value);
    if (fields.to_frame.set) mp_put_double(&w, "toFrame", fields.to_frame.value);
    mp_command(scene, "key.handle", mp_end(&w));
}

void mp_cmd_key_remove(mp_scene *scene, mp_key_remove_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    mp_put_text(&w, "ownerID", fields.owner_id, false);
    mp_put_texts(&w, "curves", fields.curves, false);
    mp_put_texts(&w, "keys", fields.keys, false);
    if (fields.from_frame.set) mp_put_double(&w, "fromFrame", fields.from_frame.value);
    if (fields.to_frame.set) mp_put_double(&w, "toFrame", fields.to_frame.value);
    mp_command(scene, "key.remove", mp_end(&w));
}

mp_curve_edit_result mp_cmd_curve_edit(mp_scene *scene, mp_curve_edit_fields fields) {
    mp_curve_edit_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "operation", fields.operation, true);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    mp_put_text(&w, "ownerID", fields.owner_id, false);
    mp_put_texts(&w, "curves", fields.curves, false);
    mp_put_texts(&w, "keys", fields.keys, false);
    if (fields.from_frame.set) mp_put_double(&w, "fromFrame", fields.from_frame.value);
    if (fields.to_frame.set) mp_put_double(&w, "toFrame", fields.to_frame.value);
    if (fields.frame.set) mp_put_double(&w, "frame", fields.frame.value);
    if (fields.value.set) mp_put_double(&w, "value", fields.value.value);
    if (fields.vector.set) mp_put_numbers(&w, "vector", (double[]){fields.vector.x, fields.vector.y, fields.vector.z}, 3);
    mp_put_text(&w, "channel", fields.channel, false);
    mp_put_text(&w, "boneID", fields.bone_id, false);
    mp_put_text(&w, "elementID", fields.element_id, false);
    mp_put_text(&w, "key", fields.key, false);
    mp_put_text(&w, "interpolation", fields.interpolation, false);
    mp_put_text(&w, "ease", fields.ease, false);
    mp_put_text(&w, "direction", fields.direction, false);
    if (fields.frames.set) mp_put_double(&w, "frames", fields.frames.value);
    if (fields.to_time_frame.set) mp_put_double(&w, "toTimeFrame", fields.to_time_frame.value);
    mp_put_text(&w, "toClipID", fields.to_clip_id, false);
    mp_put_text(&w, "toObjectID", fields.to_object_id, false);
    mp_put_text(&w, "extrapolation", fields.extrapolation, false);
    mp_put_text(&w, "kind", fields.kind, false);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "curve.edit", mp_end(&w));
    if (!reply) return result;
    result.skipped = mp_take_texts(scene, mp_get(reply, "skipped"));
    return result;
}

void mp_cmd_marker_edit(mp_scene *scene, mp_marker_edit_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "operation", fields.operation, true);
    mp_put_text(&w, "markerID", fields.marker_id, true);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    mp_put_text(&w, "name", fields.name, false);
    if (fields.frame.set) mp_put_double(&w, "frame", fields.frame.value);
    mp_put_text(&w, "cameraID", fields.camera_id, false);
    if (fields.clear_camera.set) mp_put_bool(&w, "clearCamera", fields.clear_camera.value);
    mp_command(scene, "marker.edit", mp_end(&w));
}

void mp_cmd_clip_set(mp_scene *scene, mp_clip_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "clipID", fields.clip_id, false);
    mp_put_text(&w, "name", fields.name, false);
    if (fields.start_frame.set) mp_put_long(&w, "startFrame", fields.start_frame.value);
    if (fields.end_frame.set) mp_put_long(&w, "endFrame", fields.end_frame.value);
    mp_command(scene, "clip.set", mp_end(&w));
}

mp_composite_get_result mp_cmd_composite_get(mp_scene *scene) {
    mp_composite_get_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    const mp_json *reply = mp_command(scene, "composite.get", mp_end(&w));
    if (!reply) return result;
    result.used_in_renders = mp_get(reply, "usedInRenders") && mp_get(reply, "usedInRenders")->flag;
    result.nodes = mp_get(reply, "nodes");
    result.links = mp_get(reply, "links");
    result.output_id = mp_text(mp_get(reply, "outputID"));
    result.colors = mp_text(mp_get(reply, "colors"));
    return result;
}

void mp_cmd_composite_look(mp_scene *scene, mp_composite_look_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "look", fields.look, true);
    mp_put_texts(&w, "objectIDs", fields.object_i_ds, false);
    if (fields.distance.set) mp_put_double(&w, "distance", fields.distance.value);
    mp_command(scene, "composite.look", mp_end(&w));
}

mp_composite_add_result mp_cmd_composite_add(mp_scene *scene, mp_composite_add_fields fields) {
    mp_composite_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "nodeID", fields.node_id, true);
    mp_put_text(&w, "operation", fields.operation, true);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_json(&w, "settings", fields.settings);
    mp_put_texts(&w, "objectIDs", fields.object_i_ds, false);
    mp_put_texts(&w, "materialIDs", fields.material_i_ds, false);
    mp_put_text(&w, "afterID", fields.after_id, false);
    mp_put_text(&w, "fromID", fields.from_id, false);
    if (fields.x.set) mp_put_double(&w, "x", fields.x.value);
    if (fields.y.set) mp_put_double(&w, "y", fields.y.value);
    const mp_json *reply = mp_command(scene, "composite.add", mp_end(&w));
    if (!reply) return result;
    result.node_id = mp_text(mp_get(reply, "nodeID"));
    return result;
}

void mp_cmd_composite_set(mp_scene *scene, mp_composite_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "nodeID", fields.node_id, true);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_json(&w, "settings", fields.settings);
    mp_put_texts(&w, "objectIDs", fields.object_i_ds, false);
    mp_put_texts(&w, "materialIDs", fields.material_i_ds, false);
    if (fields.x.set) mp_put_double(&w, "x", fields.x.value);
    if (fields.y.set) mp_put_double(&w, "y", fields.y.value);
    mp_command(scene, "composite.set", mp_end(&w));
}

void mp_cmd_composite_source(mp_scene *scene, mp_composite_source_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "nodeID", fields.node_id, true);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_text(&w, "sceneID", fields.scene_id, false);
    mp_put_text(&w, "viewLayerID", fields.view_layer_id, false);
    mp_put_text(&w, "cameraID", fields.camera_id, false);
    mp_put_text(&w, "imageID", fields.image_id, false);
    mp_command(scene, "composite.source", mp_end(&w));
}

void mp_cmd_composite_edit(mp_scene *scene, mp_composite_edit_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "operation", fields.operation, true);
    mp_put_text(&w, "nodeID", fields.node_id, false);
    mp_put_text(&w, "fromID", fields.from_id, false);
    mp_put_text(&w, "input", fields.input, false);
    mp_put_text(&w, "newNodeID", fields.new_node_id, false);
    mp_command(scene, "composite.edit", mp_end(&w));
}

mp_materials_list_result mp_cmd_materials_list(mp_scene *scene, mp_materials_list_fields fields) {
    mp_materials_list_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    if (fields.offset.set) mp_put_long(&w, "offset", fields.offset.value);
    if (fields.count.set) mp_put_long(&w, "count", fields.count.value);
    const mp_json *reply = mp_command(scene, "materials.list", mp_end(&w));
    if (!reply) return result;
    result.total = (long)mp_value(mp_get(reply, "total"));
    result.materials = mp_get(reply, "materials");
    return result;
}

mp_images_list_result mp_cmd_images_list(mp_scene *scene, mp_images_list_fields fields) {
    mp_images_list_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    if (fields.offset.set) mp_put_long(&w, "offset", fields.offset.value);
    if (fields.count.set) mp_put_long(&w, "count", fields.count.value);
    const mp_json *reply = mp_command(scene, "images.list", mp_end(&w));
    if (!reply) return result;
    result.total = (long)mp_value(mp_get(reply, "total"));
    result.images = mp_get(reply, "images");
    return result;
}

mp_material_slots_result mp_cmd_material_slots(mp_scene *scene, mp_material_slots_fields fields) {
    mp_material_slots_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    const mp_json *reply = mp_command(scene, "material.slots", mp_end(&w));
    if (!reply) return result;
    result.slots = mp_take_texts(scene, mp_get(reply, "slots"));
    return result;
}

mp_material_add_result mp_cmd_material_add(mp_scene *scene, mp_material_add_fields fields) {
    mp_material_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "materialID", fields.material_id, true);
    mp_put_text(&w, "name", fields.name, true);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "material.add", mp_end(&w));
    if (!reply) return result;
    result.material_id = mp_text(mp_get(reply, "materialID"));
    result.name = mp_text(mp_get(reply, "name"));
    return result;
}

void mp_cmd_material_set(mp_scene *scene, mp_material_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "materialID", fields.material_id, true);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_json(&w, "settings", fields.settings);
    mp_command(scene, "material.set", mp_end(&w));
}

mp_material_copy_result mp_cmd_material_copy(mp_scene *scene, mp_material_copy_fields fields) {
    mp_material_copy_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "materialID", fields.material_id, true);
    mp_put_text(&w, "newMaterialID", fields.new_material_id, true);
    mp_put_text(&w, "name", fields.name, false);
    const mp_json *reply = mp_command(scene, "material.copy", mp_end(&w));
    if (!reply) return result;
    result.material_id = mp_text(mp_get(reply, "materialID"));
    result.name = mp_text(mp_get(reply, "name"));
    return result;
}

void mp_cmd_material_remove(mp_scene *scene, mp_material_remove_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "materialID", fields.material_id, true);
    mp_command(scene, "material.remove", mp_end(&w));
}

mp_materials_remove_unused_result mp_cmd_materials_remove_unused(mp_scene *scene) {
    mp_materials_remove_unused_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    const mp_json *reply = mp_command(scene, "materials.removeUnused", mp_end(&w));
    if (!reply) return result;
    result.material_i_ds = mp_take_texts(scene, mp_get(reply, "materialIDs"));
    return result;
}

void mp_cmd_material_assign(mp_scene *scene, mp_material_assign_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    if (fields.slot.set) mp_put_long(&w, "slot", fields.slot.value);
    mp_put_text(&w, "materialID", fields.material_id, true);
    mp_command(scene, "material.assign", mp_end(&w));
}

void mp_cmd_material_unassign(mp_scene *scene, mp_material_unassign_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    if (fields.slot.set) mp_put_long(&w, "slot", fields.slot.value);
    mp_command(scene, "material.unassign", mp_end(&w));
}

void mp_cmd_material_texture(mp_scene *scene, mp_material_texture_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "materialID", fields.material_id, true);
    mp_put_text(&w, "channel", fields.channel, true);
    mp_put_text(&w, "imageID", fields.image_id, true);
    mp_put_json(&w, "settings", fields.settings);
    mp_command(scene, "material.texture", mp_end(&w));
}

void mp_cmd_material_clear_texture(mp_scene *scene, mp_material_clear_texture_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "materialID", fields.material_id, true);
    mp_put_text(&w, "channel", fields.channel, true);
    mp_command(scene, "material.clearTexture", mp_end(&w));
}

mp_palette_get_result mp_cmd_palette_get(mp_scene *scene) {
    mp_palette_get_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    const mp_json *reply = mp_command(scene, "palette.get", mp_end(&w));
    if (!reply) return result;
    result.has_palette = mp_get(reply, "hasPalette") && mp_get(reply, "hasPalette")->flag;
    result.look = mp_text(mp_get(reply, "look"));
    result.looks = mp_take_texts(scene, mp_get(reply, "looks"));
    result.colors = mp_get(reply, "colors");
    result.painted_objects = mp_take_texts(scene, mp_get(reply, "paintedObjects"));
    return result;
}

mp_palette_edit_result mp_cmd_palette_edit(mp_scene *scene, mp_palette_edit_fields fields) {
    mp_palette_edit_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    if (fields.collect.set) mp_put_bool(&w, "collect", fields.collect.value);
    mp_put_json(&w, "swatches", fields.swatches);
    mp_put_json(&w, "looks", fields.looks);
    mp_put_text(&w, "look", fields.look, false);
    mp_put_json(&w, "links", fields.links);
    mp_put_json(&w, "fills", fields.fills);
    if (fields.remove.set) mp_put_bool(&w, "remove", fields.remove.value);
    const mp_json *reply = mp_command(scene, "palette.edit", mp_end(&w));
    if (!reply) return result;
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    return result;
}

mp_textures_combine_result mp_cmd_textures_combine(mp_scene *scene, mp_textures_combine_fields fields) {
    mp_textures_combine_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "textures.combine", mp_end(&w));
    if (!reply) return result;
    result.material_id = mp_text(mp_get(reply, "materialID"));
    result.images = mp_get(reply, "images");
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    result.sets = mp_get(reply, "sets");
    return result;
}

mp_textures_bake_result mp_cmd_textures_bake(mp_scene *scene, mp_textures_bake_fields fields) {
    mp_textures_bake_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_json(&w, "pairs", fields.pairs);
    mp_put_texts(&w, "maps", fields.maps, false);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "textures.bake", mp_end(&w));
    if (!reply) return result;
    result.material_id = mp_text(mp_get(reply, "materialID"));
    result.images = mp_get(reply, "images");
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    result.sets = mp_get(reply, "sets");
    return result;
}

mp_textures_bake_light_result mp_cmd_textures_bake_light(mp_scene *scene, mp_textures_bake_light_fields fields) {
    mp_textures_bake_light_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_text(&w, "name", fields.name, false);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "textures.bakeLight", mp_end(&w));
    if (!reply) return result;
    result.image_id = mp_text(mp_get(reply, "imageID"));
    result.material_i_ds = mp_take_texts(scene, mp_get(reply, "materialIDs"));
    result.width = (long)mp_value(mp_get(reply, "width"));
    result.height = (long)mp_value(mp_get(reply, "height"));
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    return result;
}

mp_textures_bake_point_light_result mp_cmd_textures_bake_point_light(mp_scene *scene, mp_textures_bake_point_light_fields fields) {
    mp_textures_bake_point_light_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "textures.bakePointLight", mp_end(&w));
    if (!reply) return result;
    result.ids = mp_take_texts(scene, mp_get(reply, "ids"));
    result.points = (long)mp_value(mp_get(reply, "points"));
    result.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    return result;
}

void mp_cmd_textures_remove_light(mp_scene *scene, mp_textures_remove_light_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_texts(&w, "ids", fields.ids, true);
    mp_command(scene, "textures.removeLight", mp_end(&w));
}

mp_modifiers_list_result mp_cmd_modifiers_list(mp_scene *scene, mp_modifiers_list_fields fields) {
    mp_modifiers_list_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    const mp_json *reply = mp_command(scene, "modifiers.list", mp_end(&w));
    if (!reply) return result;
    result.modifiers = mp_get(reply, "modifiers");
    return result;
}

mp_modifier_add_result mp_cmd_modifier_add(mp_scene *scene, mp_modifier_add_fields fields) {
    mp_modifier_add_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "modifierID", fields.modifier_id, true);
    mp_put_text(&w, "kind", fields.kind, true);
    mp_put_text(&w, "name", fields.name, false);
    if (fields.enabled.set) mp_put_bool(&w, "enabled", fields.enabled.value);
    if (fields.index.set) mp_put_long(&w, "index", fields.index.value);
    mp_put_json(&w, "settings", fields.settings);
    const mp_json *reply = mp_command(scene, "modifier.add", mp_end(&w));
    if (!reply) return result;
    result.modifier_id = mp_text(mp_get(reply, "modifierID"));
    return result;
}

void mp_cmd_modifier_set(mp_scene *scene, mp_modifier_set_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "modifierID", fields.modifier_id, true);
    mp_put_text(&w, "name", fields.name, false);
    if (fields.enabled.set) mp_put_bool(&w, "enabled", fields.enabled.value);
    mp_put_json(&w, "settings", fields.settings);
    mp_command(scene, "modifier.set", mp_end(&w));
}

void mp_cmd_modifier_move(mp_scene *scene, mp_modifier_move_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "modifierID", fields.modifier_id, true);
    mp_put_long(&w, "index", fields.index);
    mp_command(scene, "modifier.move", mp_end(&w));
}

void mp_cmd_modifier_remove(mp_scene *scene, mp_modifier_remove_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "modifierID", fields.modifier_id, true);
    mp_command(scene, "modifier.remove", mp_end(&w));
}

mp_modifier_apply_result mp_cmd_modifier_apply(mp_scene *scene, mp_modifier_apply_fields fields) {
    mp_modifier_apply_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "modifierID", fields.modifier_id, true);
    const mp_json *reply = mp_command(scene, "modifier.apply", mp_end(&w));
    if (!reply) return result;
    result.vertex_count = (long)mp_value(mp_get(reply, "vertexCount"));
    result.edge_count = (long)mp_value(mp_get(reply, "edgeCount"));
    result.face_count = (long)mp_value(mp_get(reply, "faceCount"));
    return result;
}

mp_graph_get_result mp_cmd_graph_get(mp_scene *scene, mp_graph_get_fields fields) {
    mp_graph_get_result result = {0};
    if (mp_failed(scene)) return result;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    const mp_json *reply = mp_command(scene, "graph.get", mp_end(&w));
    if (!reply) return result;
    result.nodes = mp_get(reply, "nodes");
    return result;
}

void mp_cmd_graph_mute(mp_scene *scene, mp_graph_mute_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_put_text(&w, "nodeID", fields.node_id, true);
    mp_put_bool(&w, "muted", fields.muted);
    mp_command(scene, "graph.mute", mp_end(&w));
}

void mp_cmd_graph_clear(mp_scene *scene, mp_graph_clear_fields fields) {
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "id", fields.id, true);
    mp_command(scene, "graph.clear", mp_end(&w));
}

static void edit(mp_object object, mp_parts parts, const char *operation, const char *settings) {
    mp_cmd_mesh_edit(object.scene, (mp_mesh_edit_fields){.id = object.id, .operation = operation, .vertices = parts.vertices, .edges = parts.edges,
        .faces = parts.faces, .target = parts.target, .part = parts.part, .settings = settings});
}

void mp_bevel(mp_object object, mp_parts parts, mp_bevel_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_double(&w, "width", settings.width);
    if (settings.segments.set) mp_put_long(&w, "segments", settings.segments.value);
    if (settings.profile.set) mp_put_double(&w, "profile", settings.profile.value);
    mp_put_text(&w, "corner", settings.corner, false);
    edit(object, parts, "bevel", mp_end(&w));
}

void mp_bridge(mp_object object, mp_parts parts, mp_bridge_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.twist.set) mp_put_long(&w, "twist", settings.twist.value);
    if (settings.cuts.set) mp_put_long(&w, "cuts", settings.cuts.value);
    edit(object, parts, "bridge", mp_end(&w));
}

void mp_clear_seam(mp_object object, mp_parts parts) {
    edit(object, parts, "clearSeam", NULL);
}

void mp_clear_sharp(mp_object object, mp_parts parts) {
    edit(object, parts, "clearSharp", NULL);
}

void mp_cut(mp_object object, mp_cut_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_numbers(&w, "points", settings.points.items, settings.points.count);
    if (settings.closed.set) mp_put_bool(&w, "closed", settings.closed.value);
    if (settings.through.set) mp_put_bool(&w, "through", settings.through.value);
    if (settings.direction.set) mp_put_numbers(&w, "direction", (double[]){settings.direction.x, settings.direction.y, settings.direction.z}, 3);
    edit(object, (mp_parts){0}, "cut", mp_end(&w));
}

void mp_delete(mp_object object, mp_parts parts) {
    edit(object, parts, "delete", NULL);
}

void mp_dissolve(mp_object object, mp_parts parts) {
    edit(object, parts, "dissolve", NULL);
}

void mp_dissolve_vertices(mp_object object, mp_parts parts) {
    edit(object, parts, "dissolveVertices", NULL);
}

void mp_extrude(mp_object object, mp_parts parts, mp_extrude_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_double(&w, "distance", settings.distance);
    if (settings.individual.set) mp_put_bool(&w, "individual", settings.individual.value);
    edit(object, parts, "extrude", mp_end(&w));
}

void mp_fill(mp_object object, mp_parts parts) {
    edit(object, parts, "fill", NULL);
}

void mp_flip_normals(mp_object object, mp_parts parts) {
    edit(object, parts, "flipNormals", NULL);
}

void mp_grid_fill(mp_object object, mp_parts parts, mp_grid_fill_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.span.set) mp_put_long(&w, "span", settings.span.value);
    if (settings.offset.set) mp_put_long(&w, "offset", settings.offset.value);
    if (settings.simple.set) mp_put_bool(&w, "simple", settings.simple.value);
    edit(object, parts, "gridFill", mp_end(&w));
}

void mp_inset(mp_object object, mp_parts parts, mp_inset_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_double(&w, "thickness", settings.thickness);
    if (settings.depth.set) mp_put_double(&w, "depth", settings.depth.value);
    if (settings.individual.set) mp_put_bool(&w, "individual", settings.individual.value);
    edit(object, parts, "inset", mp_end(&w));
}

void mp_loop_cut(mp_object object, mp_parts parts, mp_loop_cut_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.count.set) mp_put_long(&w, "count", settings.count.value);
    if (settings.slide.set) mp_put_double(&w, "slide", settings.slide.value);
    edit(object, parts, "loopCut", mp_end(&w));
}

void mp_mark_seam(mp_object object, mp_parts parts) {
    edit(object, parts, "markSeam", NULL);
}

void mp_mark_sharp(mp_object object, mp_parts parts) {
    edit(object, parts, "markSharp", NULL);
}

void mp_merge(mp_object object, mp_parts parts) {
    edit(object, parts, "merge", NULL);
}

void mp_poke(mp_object object, mp_parts parts, mp_poke_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.offset.set) mp_put_double(&w, "offset", settings.offset.value);
    edit(object, parts, "poke", mp_end(&w));
}

void mp_recalculate_normals(mp_object object, mp_parts parts) {
    edit(object, parts, "recalculateNormals", NULL);
}

void mp_rotate(mp_object object, mp_parts parts, mp_rotate_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_double(&w, "degrees", settings.degrees);
    if (settings.axis.set) mp_put_numbers(&w, "axis", (double[]){settings.axis.x, settings.axis.y, settings.axis.z}, 3);
    if (settings.pivot.set) mp_put_numbers(&w, "pivot", (double[]){settings.pivot.x, settings.pivot.y, settings.pivot.z}, 3);
    edit(object, parts, "rotate", mp_end(&w));
}

void mp_scale(mp_object object, mp_parts parts, mp_scale_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_numbers(&w, "factors", (double[]){settings.factors.x, settings.factors.y, settings.factors.z}, 3);
    if (settings.pivot.set) mp_put_numbers(&w, "pivot", (double[]){settings.pivot.x, settings.pivot.y, settings.pivot.z}, 3);
    edit(object, parts, "scale", mp_end(&w));
}

void mp_shade_flat(mp_object object, mp_parts parts) {
    edit(object, parts, "shadeFlat", NULL);
}

void mp_shade_smooth(mp_object object, mp_parts parts) {
    edit(object, parts, "shadeSmooth", NULL);
}

void mp_shrink_fatten(mp_object object, mp_parts parts, mp_shrink_fatten_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_double(&w, "distance", settings.distance);
    edit(object, parts, "shrinkFatten", mp_end(&w));
}

void mp_smooth(mp_object object, mp_parts parts, mp_smooth_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.factor.set) mp_put_double(&w, "factor", settings.factor.value);
    if (settings.iterations.set) mp_put_long(&w, "iterations", settings.iterations.value);
    edit(object, parts, "smooth", mp_end(&w));
}

void mp_sphere(mp_object object, mp_parts parts, mp_sphere_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.factor.set) mp_put_double(&w, "factor", settings.factor.value);
    edit(object, parts, "sphere", mp_end(&w));
}

void mp_spin(mp_object object, mp_parts parts, mp_spin_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "axis", settings.axis, false);
    if (settings.degrees.set) mp_put_double(&w, "degrees", settings.degrees.value);
    if (settings.steps.set) mp_put_long(&w, "steps", settings.steps.value);
    edit(object, parts, "spin", mp_end(&w));
}

void mp_split(mp_object object, mp_parts parts) {
    edit(object, parts, "split", NULL);
}

void mp_subdivide(mp_object object, mp_parts parts, mp_subdivide_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.cuts.set) mp_put_long(&w, "cuts", settings.cuts.value);
    edit(object, parts, "subdivide", mp_end(&w));
}

void mp_translate(mp_object object, mp_parts parts, mp_translate_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_numbers(&w, "offset", (double[]){settings.offset.x, settings.offset.y, settings.offset.z}, 3);
    if (settings.pivot.set) mp_put_numbers(&w, "pivot", (double[]){settings.pivot.x, settings.pivot.y, settings.pivot.z}, 3);
    edit(object, parts, "translate", mp_end(&w));
}

void mp_triangulate(mp_object object, mp_parts parts) {
    edit(object, parts, "triangulate", NULL);
}

void mp_uv_project(mp_object object, mp_parts parts, mp_uv_project_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "method", settings.method, false);
    if (settings.scale.set) mp_put_double(&w, "scale", settings.scale.value);
    mp_put_text(&w, "axis", settings.axis, false);
    edit(object, parts, "uvProject", mp_end(&w));
}

void mp_uv_unwrap(mp_object object, mp_uv_unwrap_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.angle_degrees.set) mp_put_double(&w, "angleDegrees", settings.angle_degrees.value);
    if (settings.texture_size.set) mp_put_long(&w, "textureSize", settings.texture_size.value);
    if (settings.padding_pixels.set) mp_put_long(&w, "paddingPixels", settings.padding_pixels.value);
    edit(object, (mp_parts){0}, "uvUnwrap", mp_end(&w));
}

void mp_weld(mp_object object, mp_parts parts, mp_weld_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.distance.set) mp_put_double(&w, "distance", settings.distance.value);
    edit(object, parts, "weld", mp_end(&w));
}

void mp_bevel_vertices(mp_object object, mp_parts parts, mp_bevel_vertices_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.width.set) mp_put_double(&w, "width", settings.width.value);
    if (settings.segments.set) mp_put_long(&w, "segments", settings.segments.value);
    if (settings.profile.set) mp_put_double(&w, "profile", settings.profile.value);
    mp_put_text(&w, "corner", settings.corner, false);
    edit(object, parts, "bevelVertices", mp_end(&w));
}

void mp_rip(mp_object object, mp_parts parts, mp_rip_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.distance.set) mp_put_double(&w, "distance", settings.distance.value);
    if (settings.direction.set) mp_put_long(&w, "direction", settings.direction.value);
    if (settings.fill.set) mp_put_bool(&w, "fill", settings.fill.value);
    edit(object, parts, "rip", mp_end(&w));
}

void mp_collapse(mp_object object, mp_parts parts) {
    edit(object, parts, "collapse", NULL);
}

void mp_delete_loop(mp_object object, mp_parts parts, mp_delete_loop_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.whole.set) mp_put_bool(&w, "whole", settings.whole.value);
    edit(object, parts, "deleteLoop", mp_end(&w));
}

void mp_dissolve_flat(mp_object object, mp_parts parts, mp_dissolve_flat_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.angle.set) mp_put_double(&w, "angle", settings.angle.value);
    if (settings.keep_borders.set) mp_put_bool(&w, "keepBorders", settings.keep_borders.value);
    edit(object, parts, "dissolveFlat", mp_end(&w));
}

void mp_triangles_to_quads(mp_object object, mp_parts parts, mp_triangles_to_quads_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.face_angle.set) mp_put_double(&w, "faceAngle", settings.face_angle.value);
    if (settings.shape_angle.set) mp_put_double(&w, "shapeAngle", settings.shape_angle.value);
    if (settings.compare_uvs.set) mp_put_bool(&w, "compareUVs", settings.compare_uvs.value);
    if (settings.compare_colors.set) mp_put_bool(&w, "compareColors", settings.compare_colors.value);
    if (settings.compare_seams.set) mp_put_bool(&w, "compareSeams", settings.compare_seams.value);
    if (settings.compare_sharp.set) mp_put_bool(&w, "compareSharp", settings.compare_sharp.value);
    if (settings.compare_materials.set) mp_put_bool(&w, "compareMaterials", settings.compare_materials.value);
    edit(object, parts, "trianglesToQuads", mp_end(&w));
}

void mp_reduce_subdivision(mp_object object, mp_parts parts, mp_reduce_subdivision_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.levels.set) mp_put_long(&w, "levels", settings.levels.value);
    edit(object, parts, "reduceSubdivision", mp_end(&w));
}

void mp_push_pull(mp_object object, mp_parts parts, mp_push_pull_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.distance.set) mp_put_double(&w, "distance", settings.distance.value);
    edit(object, parts, "pushPull", mp_end(&w));
}

void mp_shear(mp_object object, mp_parts parts, mp_shear_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.angle.set) mp_put_double(&w, "angle", settings.angle.value);
    mp_put_text(&w, "axis", settings.axis, false);
    mp_put_text(&w, "across", settings.across, false);
    edit(object, parts, "shear", mp_end(&w));
}

void mp_offset_edge_loops(mp_object object, mp_parts parts, mp_offset_edge_loops_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.width.set) mp_put_double(&w, "width", settings.width.value);
    edit(object, parts, "offsetEdgeLoops", mp_end(&w));
}

void mp_solidify_faces(mp_object object, mp_parts parts, mp_solidify_faces_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.thickness.set) mp_put_double(&w, "thickness", settings.thickness.value);
    edit(object, parts, "solidifyFaces", mp_end(&w));
}

void mp_wireframe_faces(mp_object object, mp_parts parts, mp_wireframe_faces_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    if (settings.width.set) mp_put_double(&w, "width", settings.width.value);
    if (settings.thickness.set) mp_put_double(&w, "thickness", settings.thickness.value);
    edit(object, parts, "wireframeFaces", mp_end(&w));
}

void mp_intersect(mp_object object, mp_parts parts, mp_intersect_settings settings) {
    mp_scene *scene = object.scene;
    if (mp_failed(scene)) return;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "keep", settings.keep, false);
    if (settings.within.set) mp_put_bool(&w, "within", settings.within.value);
    if (settings.separate.set) mp_put_bool(&w, "separate", settings.separate.value);
    edit(object, parts, "intersect", mp_end(&w));
}

static mp_modifier modifier(mp_object object, const char *kind, const char *settings) {
    mp_modifier made = {.object = object};
    mp_new_id(made.id);
    mp_cmd_modifier_add(object.scene, (mp_modifier_add_fields){.id = object.id, .modifier_id = made.id, .kind = kind, .settings = settings});
    return made;
}

mp_modifier mp_add_array(mp_object object, mp_array_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.count.set) mp_put_long(&w, "count", settings.count.value);
    if (settings.offset.set) mp_put_numbers(&w, "offset", (double[]){settings.offset.x, settings.offset.y, settings.offset.z}, 3);
    if (settings.rotation_degrees.set) mp_put_numbers(&w, "rotationDegrees", (double[]){settings.rotation_degrees.x, settings.rotation_degrees.y, settings.rotation_degrees.z}, 3);
    if (settings.scale.set) mp_put_numbers(&w, "scale", (double[]){settings.scale.x, settings.scale.y, settings.scale.z}, 3);
    return modifier(object, "array", mp_end(&w));
}

mp_modifier mp_add_bevel(mp_object object, mp_bevel_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.width.set) mp_put_double(&w, "width", settings.width.value);
    if (settings.segments.set) mp_put_long(&w, "segments", settings.segments.value);
    mp_put_text(&w, "filter", settings.filter, false);
    if (settings.angle_degrees.set) mp_put_double(&w, "angleDegrees", settings.angle_degrees.value);
    if (settings.points.set) mp_put_bool(&w, "points", settings.points.value);
    if (settings.profile.set) mp_put_double(&w, "profile", settings.profile.value);
    mp_put_text(&w, "corner", settings.corner, false);
    if (settings.earlier_corners.set) mp_put_bool(&w, "earlierCorners", settings.earlier_corners.value);
    return modifier(object, "bevel", mp_end(&w));
}

mp_modifier mp_add_body(mp_object object, mp_body_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.radius.set) mp_put_double(&w, "radius", settings.radius.value);
    if (settings.detail.set) mp_put_long(&w, "detail", settings.detail.value);
    if (settings.smoothing.set) mp_put_long(&w, "smoothing", settings.smoothing.value);
    return modifier(object, "body", mp_end(&w));
}

mp_modifier mp_add_boolean(mp_object object, mp_boolean_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "targetObject", settings.target_object, true);
    mp_put_text(&w, "booleanOp", settings.boolean_op, false);
    return modifier(object, "boolean", mp_end(&w));
}

mp_modifier mp_add_build(mp_object object, mp_build_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.progress.set) mp_put_double(&w, "progress", settings.progress.value);
    if (settings.seconds.set) mp_put_double(&w, "seconds", settings.seconds.value);
    if (settings.start.set) mp_put_double(&w, "start", settings.start.value);
    mp_put_text(&w, "order", settings.order, false);
    mp_put_text(&w, "axis", settings.axis, false);
    if (settings.reversed.set) mp_put_bool(&w, "reversed", settings.reversed.value);
    if (settings.whole_parts.set) mp_put_bool(&w, "wholeParts", settings.whole_parts.value);
    if (settings.seed.set) mp_put_long(&w, "seed", settings.seed.value);
    return modifier(object, "build", mp_end(&w));
}

mp_modifier mp_add_curve(mp_object object, mp_curve_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "targetObject", settings.target_object, true);
    mp_put_text(&w, "axis", settings.axis, false);
    if (settings.curve_offset.set) mp_put_double(&w, "curveOffset", settings.curve_offset.value);
    if (settings.roll_degrees.set) mp_put_double(&w, "rollDegrees", settings.roll_degrees.value);
    if (settings.stretch.set) mp_put_bool(&w, "stretch", settings.stretch.value);
    return modifier(object, "curve", mp_end(&w));
}

mp_modifier mp_add_curve_array(mp_object object, mp_curve_array_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "targetObject", settings.target_object, true);
    mp_put_text(&w, "axis", settings.axis, false);
    mp_put_text(&w, "spacing", settings.spacing, false);
    if (settings.count.set) mp_put_long(&w, "count", settings.count.value);
    if (settings.distance.set) mp_put_double(&w, "distance", settings.distance.value);
    if (settings.gap.set) mp_put_double(&w, "gap", settings.gap.value);
    if (settings.curve_offset.set) mp_put_double(&w, "curveOffset", settings.curve_offset.value);
    if (settings.roll_degrees.set) mp_put_double(&w, "rollDegrees", settings.roll_degrees.value);
    return modifier(object, "curveArray", mp_end(&w));
}

mp_modifier mp_add_decimate(mp_object object, mp_decimate_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.ratio.set) mp_put_double(&w, "ratio", settings.ratio.value);
    if (settings.preserve_boundaries.set) mp_put_bool(&w, "preserveBoundaries", settings.preserve_boundaries.value);
    return modifier(object, "decimate", mp_end(&w));
}

mp_modifier mp_add_displace(mp_object object, mp_displace_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.strength.set) mp_put_double(&w, "strength", settings.strength.value);
    if (settings.noise_scale.set) mp_put_double(&w, "noiseScale", settings.noise_scale.value);
    if (settings.octaves.set) mp_put_long(&w, "octaves", settings.octaves.value);
    if (settings.seed.set) mp_put_long(&w, "seed", settings.seed.value);
    return modifier(object, "displace", mp_end(&w));
}

mp_modifier mp_add_follow(mp_object object, mp_follow_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "targetObject", settings.target_object, false);
    mp_put_text(&w, "manner", settings.manner, false);
    if (settings.smoothing.set) mp_put_long(&w, "smoothing", settings.smoothing.value);
    if (settings.strength.set) mp_put_double(&w, "strength", settings.strength.value);
    if (settings.reach.set) mp_put_double(&w, "reach", settings.reach.value);
    mp_put_text(&w, "fit", settings.fit, false);
    return modifier(object, "follow", mp_end(&w));
}

mp_modifier mp_add_hide(mp_object object) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    return modifier(object, "hide", mp_end(&w));
}

mp_modifier mp_add_mirror(mp_object object, mp_mirror_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "axis", settings.axis, false);
    if (settings.weld_center.set) mp_put_bool(&w, "weldCenter", settings.weld_center.value);
    if (settings.weld_tolerance.set) mp_put_double(&w, "weldTolerance", settings.weld_tolerance.value);
    if (settings.bisect.set) mp_put_bool(&w, "bisect", settings.bisect.value);
    return modifier(object, "mirror", mp_end(&w));
}

mp_modifier mp_add_project(mp_object object, mp_project_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "source", settings.source, false);
    if (settings.width.set) mp_put_double(&w, "width", settings.width.value);
    if (settings.aspect.set) mp_put_double(&w, "aspect", settings.aspect.value);
    if (settings.roll.set) mp_put_double(&w, "roll", settings.roll.value);
    if (settings.uv_layer.set) mp_put_long(&w, "uvLayer", settings.uv_layer.value);
    return modifier(object, "project", mp_end(&w));
}

mp_modifier mp_add_relief(mp_object object, mp_relief_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "image", settings.image, false);
    if (settings.height.set) mp_put_double(&w, "height", settings.height.value);
    if (settings.level.set) mp_put_double(&w, "level", settings.level.value);
    if (settings.repeats.set) mp_put_double(&w, "repeats", settings.repeats.value);
    mp_put_text(&w, "direction", settings.direction, false);
    if (settings.uv_layer.set) mp_put_long(&w, "uvLayer", settings.uv_layer.value);
    return modifier(object, "relief", mp_end(&w));
}

mp_modifier mp_add_remesh(mp_object object, mp_remesh_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.voxel_size.set) mp_put_double(&w, "voxelSize", settings.voxel_size.value);
    if (settings.max_resolution.set) mp_put_long(&w, "maxResolution", settings.max_resolution.value);
    return modifier(object, "remesh", mp_end(&w));
}

mp_modifier mp_add_screw(mp_object object, mp_screw_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.angle_degrees.set) mp_put_double(&w, "angleDegrees", settings.angle_degrees.value);
    if (settings.steps.set) mp_put_long(&w, "steps", settings.steps.value);
    if (settings.screw_offset.set) mp_put_double(&w, "screwOffset", settings.screw_offset.value);
    mp_put_text(&w, "axis", settings.axis, false);
    return modifier(object, "screw", mp_end(&w));
}

mp_modifier mp_add_shrinkwrap(mp_object object, mp_shrinkwrap_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "targetObject", settings.target_object, true);
    mp_put_text(&w, "axis", settings.axis, false);
    if (settings.negative_direction.set) mp_put_bool(&w, "negativeDirection", settings.negative_direction.value);
    if (settings.bidirectional.set) mp_put_bool(&w, "bidirectional", settings.bidirectional.value);
    if (settings.surface_offset.set) mp_put_double(&w, "surfaceOffset", settings.surface_offset.value);
    if (settings.max_distance.set) mp_put_double(&w, "maxDistance", settings.max_distance.value);
    if (settings.strength.set) mp_put_double(&w, "strength", settings.strength.value);
    return modifier(object, "shrinkwrap", mp_end(&w));
}

mp_modifier mp_add_simple_deform(mp_object object, mp_simple_deform_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "deformMode", settings.deform_mode, false);
    mp_put_text(&w, "axis", settings.axis, false);
    if (settings.angle_degrees.set) mp_put_double(&w, "angleDegrees", settings.angle_degrees.value);
    if (settings.factor.set) mp_put_double(&w, "factor", settings.factor.value);
    return modifier(object, "simpleDeform", mp_end(&w));
}

mp_modifier mp_add_smooth(mp_object object, mp_smooth_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.factor.set) mp_put_double(&w, "factor", settings.factor.value);
    if (settings.iterations.set) mp_put_long(&w, "iterations", settings.iterations.value);
    return modifier(object, "smooth", mp_end(&w));
}

mp_modifier mp_add_solidify(mp_object object, mp_solidify_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.thickness.set) mp_put_double(&w, "thickness", settings.thickness.value);
    if (settings.offset.set) mp_put_double(&w, "offset", settings.offset.value);
    if (settings.create_rim.set) mp_put_bool(&w, "createRim", settings.create_rim.value);
    return modifier(object, "solidify", mp_end(&w));
}

mp_modifier mp_add_span(mp_object object, mp_span_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "from", settings.from_, false);
    mp_put_text(&w, "to", settings.to, false);
    mp_put_text(&w, "axis", settings.axis, false);
    mp_put_text(&w, "leaving", settings.leaving, false);
    mp_put_text(&w, "arriving", settings.arriving, false);
    if (settings.stretch.set) mp_put_bool(&w, "stretch", settings.stretch.value);
    if (settings.bend.set) mp_put_double(&w, "bend", settings.bend.value);
    if (settings.sag.set) mp_put_double(&w, "sag", settings.sag.value);
    if (settings.roll.set) mp_put_double(&w, "roll", settings.roll.value);
    return modifier(object, "span", mp_end(&w));
}

mp_modifier mp_add_subdivide(mp_object object, mp_subdivide_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.levels.set) mp_put_long(&w, "levels", settings.levels.value);
    if (settings.viewport_levels.set) mp_put_long(&w, "viewportLevels", settings.viewport_levels.value);
    if (settings.preserve_boundaries.set) mp_put_bool(&w, "preserveBoundaries", settings.preserve_boundaries.value);
    if (settings.pin_boundary_corners.set) mp_put_bool(&w, "pinBoundaryCorners", settings.pin_boundary_corners.value);
    return modifier(object, "subdivide", mp_end(&w));
}

mp_modifier mp_add_transfer(mp_object object, mp_transfer_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "targetObject", settings.target_object, true);
    mp_put_text(&w, "transferChannel", settings.transfer_channel, false);
    if (settings.max_distance.set) mp_put_double(&w, "maxDistance", settings.max_distance.value);
    return modifier(object, "transfer", mp_end(&w));
}

mp_modifier mp_add_triangulate(mp_object object) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    return modifier(object, "triangulate", mp_end(&w));
}

mp_modifier mp_add_waves(mp_object object, mp_waves_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "shape", settings.shape, false);
    mp_put_text(&w, "up", settings.up, false);
    mp_put_text(&w, "center", settings.center, false);
    if (settings.height.set) mp_put_double(&w, "height", settings.height.value);
    if (settings.length.set) mp_put_double(&w, "length", settings.length.value);
    if (settings.speed.set) mp_put_double(&w, "speed", settings.speed.value);
    if (settings.shift.set) mp_put_double(&w, "shift", settings.shift.value);
    if (settings.angle.set) mp_put_double(&w, "angle", settings.angle.value);
    if (settings.fade.set) mp_put_double(&w, "fade", settings.fade.value);
    return modifier(object, "waves", mp_end(&w));
}

mp_modifier mp_add_weighted_normal(mp_object object, mp_weighted_normal_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "normalMode", settings.normal_mode, false);
    if (settings.normal_weight.set) mp_put_double(&w, "normalWeight", settings.normal_weight.value);
    if (settings.normal_threshold.set) mp_put_double(&w, "normalThreshold", settings.normal_threshold.value);
    if (settings.keep_sharp.set) mp_put_bool(&w, "keepSharp", settings.keep_sharp.value);
    return modifier(object, "weightedNormal", mp_end(&w));
}

mp_modifier mp_add_weld(mp_object object, mp_weld_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.weld_tolerance.set) mp_put_double(&w, "weldTolerance", settings.weld_tolerance.value);
    if (settings.connected_only.set) mp_put_bool(&w, "connectedOnly", settings.connected_only.value);
    return modifier(object, "weld", mp_end(&w));
}

mp_modifier mp_add_wireframe(mp_object object, mp_wireframe_modifier settings) {
    mp_scene *scene = object.scene;
    mp_writer w = mp_begin(scene);
    if (settings.thickness.set) mp_put_double(&w, "thickness", settings.thickness.value);
    if (settings.replace_original.set) mp_put_bool(&w, "replaceOriginal", settings.replace_original.value);
    return modifier(object, "wireframe", mp_end(&w));
}

static const char *surface(mp_scene *scene, mp_material_settings settings) {
    mp_writer w = mp_begin(scene);
    if (settings.base_color.set) mp_put_numbers(&w, "baseColor", (double[]){settings.base_color.red, settings.base_color.green, settings.base_color.blue, settings.base_color.opacity}, 4);
    if (settings.metallic.set) mp_put_double(&w, "metallic", settings.metallic.value);
    if (settings.roughness.set) mp_put_double(&w, "roughness", settings.roughness.value);
    if (settings.normal_scale.set) mp_put_double(&w, "normalScale", settings.normal_scale.value);
    if (settings.occlusion_strength.set) mp_put_double(&w, "occlusionStrength", settings.occlusion_strength.value);
    if (settings.emissive.set) mp_put_numbers(&w, "emissive", (double[]){settings.emissive.x, settings.emissive.y, settings.emissive.z}, 3);
    if (settings.double_sided.set) mp_put_bool(&w, "doubleSided", settings.double_sided.value);
    if (settings.clearcoat.set) mp_put_double(&w, "clearcoat", settings.clearcoat.value);
    if (settings.clearcoat_roughness.set) mp_put_double(&w, "clearcoatRoughness", settings.clearcoat_roughness.value);
    if (settings.sheen_color.set) mp_put_numbers(&w, "sheenColor", (double[]){settings.sheen_color.x, settings.sheen_color.y, settings.sheen_color.z}, 3);
    if (settings.sheen_roughness.set) mp_put_double(&w, "sheenRoughness", settings.sheen_roughness.value);
    if (settings.transmission.set) mp_put_double(&w, "transmission", settings.transmission.value);
    if (settings.ior.set) mp_put_double(&w, "ior", settings.ior.value);
    if (settings.tint_depth.set) mp_put_double(&w, "tintDepth", settings.tint_depth.value);
    if (settings.soft_edges.set) mp_put_double(&w, "softEdges", settings.soft_edges.value);
    if (settings.dispersion.set) mp_put_double(&w, "dispersion", settings.dispersion.value);
    if (settings.iridescence.set) mp_put_double(&w, "iridescence", settings.iridescence.value);
    if (settings.iridescence_thickness_nm.set) mp_put_double(&w, "iridescenceThicknessNM", settings.iridescence_thickness_nm.value);
    mp_put_text(&w, "surfacePattern", settings.surface_pattern, false);
    if (settings.pattern_scale.set) mp_put_double(&w, "patternScale", settings.pattern_scale.value);
    if (settings.subsurface.set) mp_put_double(&w, "subsurface", settings.subsurface.value);
    if (settings.subsurface_color.set) mp_put_numbers(&w, "subsurfaceColor", (double[]){settings.subsurface_color.x, settings.subsurface_color.y, settings.subsurface_color.z}, 3);
    if (settings.skin_radius_mm.set) mp_put_numbers(&w, "skinRadiusMM", (double[]){settings.skin_radius_mm.x, settings.skin_radius_mm.y, settings.skin_radius_mm.z}, 3);
    if (settings.skin_mask.set) mp_put_bool(&w, "skinMask", settings.skin_mask.value);
    if (settings.skin_detail.set) mp_put_double(&w, "skinDetail", settings.skin_detail.value);
    mp_put_text(&w, "alphaMode", settings.alpha_mode, false);
    if (settings.alpha_cutoff.set) mp_put_double(&w, "alphaCutoff", settings.alpha_cutoff.value);
    return mp_end(&w);
}

mp_material mp_add_material(mp_scene *scene, const char *name, mp_material_settings settings) {
    mp_material made = {.scene = scene};
    mp_new_id(made.id);
    mp_cmd_material_add(scene, (mp_material_add_fields){.material_id = made.id, .name = name, .settings = surface(scene, settings)});
    return made;
}

void mp_change_material(mp_material material, mp_material_settings settings) {
    mp_cmd_material_set(material.scene, (mp_material_set_fields){.material_id = material.id, .settings = surface(material.scene, settings)});
}

void mp_set_texture(mp_material material, const char *channel, const char *image_id, mp_texture_settings settings) {
    mp_scene *scene = material.scene;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "wrap", settings.wrap, false);
    mp_put_text(&w, "filter", settings.filter, false);
    mp_cmd_material_texture(scene, (mp_material_texture_fields){.material_id = material.id, .channel = channel, .image_id = image_id, .settings = mp_end(&w)});
}

static const char *light_text(mp_scene *scene, mp_light_settings settings) {
    mp_writer w = mp_begin(scene);
    if (settings.color.set) mp_put_numbers(&w, "color", (double[]){settings.color.x, settings.color.y, settings.color.z}, 3);
    if (settings.intensity.set) mp_put_double(&w, "intensity", settings.intensity.value);
    if (settings.range.set) mp_put_double(&w, "range", settings.range.value);
    if (settings.casts_shadows.set) mp_put_bool(&w, "castsShadows", settings.casts_shadows.value);
    if (settings.inner_cone.set) mp_put_double(&w, "innerCone", settings.inner_cone.value);
    if (settings.outer_cone.set) mp_put_double(&w, "outerCone", settings.outer_cone.value);
    if (settings.width.set) mp_put_double(&w, "width", settings.width.value);
    if (settings.height.set) mp_put_double(&w, "height", settings.height.value);
    return mp_end(&w);
}

mp_object mp_add_light(mp_scene *scene, const char *name, const char *kind, mp_light_settings settings) {
    mp_object made = {.scene = scene};
    mp_new_id(made.id);
    mp_cmd_light_add(scene, (mp_light_add_fields){.id = made.id, .name = name, .kind = kind, .settings = light_text(scene, settings)});
    return made;
}

void mp_change_light(mp_object light, mp_light_settings settings) {
    mp_cmd_light_set(light.scene, (mp_light_set_fields){.id = light.id, .settings = light_text(light.scene, settings)});
}

static const char *camera_text(mp_scene *scene, mp_camera_settings settings) {
    mp_writer w = mp_begin(scene);
    if (settings.focal_length.set) mp_put_double(&w, "focalLength", settings.focal_length.value);
    if (settings.orthographic_width.set) mp_put_double(&w, "orthographicWidth", settings.orthographic_width.value);
    if (settings.sensor_width.set) mp_put_double(&w, "sensorWidth", settings.sensor_width.value);
    if (settings.sensor_height.set) mp_put_double(&w, "sensorHeight", settings.sensor_height.value);
    if (settings.shift_right.set) mp_put_double(&w, "shiftRight", settings.shift_right.value);
    if (settings.shift_up.set) mp_put_double(&w, "shiftUp", settings.shift_up.value);
    if (settings.squeeze.set) mp_put_double(&w, "squeeze", settings.squeeze.value);
    if (settings.blur.set) mp_put_bool(&w, "blur", settings.blur.value);
    if (settings.f_stop.set) mp_put_double(&w, "fStop", settings.f_stop.value);
    return mp_end(&w);
}

mp_object mp_add_camera(mp_scene *scene, const char *name, mp_camera_settings settings) {
    mp_object made = {.scene = scene};
    mp_new_id(made.id);
    mp_cmd_camera_add(scene, (mp_camera_add_fields){.id = made.id, .name = name, .settings = camera_text(scene, settings)});
    return made;
}

void mp_change_camera(mp_object camera, mp_camera_settings settings) {
    mp_cmd_camera_set(camera.scene, (mp_camera_set_fields){.id = camera.id, .settings = camera_text(camera.scene, settings)});
}
