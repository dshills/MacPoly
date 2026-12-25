/* Scripts that change a MacPoly project. C11 or later, no other libraries.

       #include "macpoly.h"

       int main(void) {
           mp_scene *scene = mp_open(MP_EDIT_DOCUMENT | MP_EDIT_MESH);
           mp_object post = mp_add(scene, "Post", "cube");
           mp_bevel(post, MP_ALL, (mp_bevel_settings){.width = 0.02});
           return mp_finish(scene, "Add a post");
       }

   Everything happens on a copy. It becomes one undo step when mp_finish
   returns 0. After an error every later call does nothing, and mp_finish prints
   the error and returns 1. Check mp_failed before a loop that depends on a result.

   Everything a call returns belongs to the scene and lives until mp_finish. */
#ifndef MACPOLY_H
#define MACPOLY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct mp_scene mp_scene;

/* Optional settings. Leave them out, or fill them in with mp_num, mp_int,
   mp_yes, mp_no, mp_vec, mp_quat and mp_rgba. C++ converts plain values. */
#ifdef __cplusplus
#define MP_VALUE(name, ...) name() = default; name(__VA_ARGS__)
typedef struct mp_number { double value; bool set; MP_VALUE(mp_number, double v) : value(v), set(true) {} } mp_number;
typedef struct mp_integer { long value; bool set; MP_VALUE(mp_integer, long v) : value(v), set(true) {} } mp_integer;
typedef struct mp_flag { bool value, set; MP_VALUE(mp_flag, bool v) : value(v), set(true) {} } mp_flag;
typedef struct mp_vector { double x, y, z; bool set;
    MP_VALUE(mp_vector, double a, double b, double c) : x(a), y(b), z(c), set(true) {} } mp_vector;
typedef struct mp_quaternion { double x, y, z, w; bool set;
    MP_VALUE(mp_quaternion, double a, double b, double c, double d) : x(a), y(b), z(c), w(d), set(true) {} } mp_quaternion;
typedef struct mp_color { double red, green, blue, opacity; bool set;
    MP_VALUE(mp_color, double r, double g, double b, double a) : red(r), green(g), blue(b), opacity(a), set(true) {} } mp_color;
#undef MP_VALUE
#else
typedef struct { double value; bool set; } mp_number;
typedef struct { long value; bool set; } mp_integer;
typedef struct { bool value, set; } mp_flag;
typedef struct { double x, y, z; bool set; } mp_vector;               /* Y is up. Lengths are in meters. */
typedef struct { double x, y, z, w; bool set; } mp_quaternion;
typedef struct { double red, green, blue, opacity; bool set; } mp_color; /* From 0 to 1. */
#define mp_num(v) ((mp_number){(v), true})
#define mp_int(v) ((mp_integer){(v), true})
#define mp_yes ((mp_flag){true, true})
#define mp_no ((mp_flag){false, true})
#define mp_vec(x, y, z) ((mp_vector){(x), (y), (z), true})
#define mp_quat(x, y, z, w) ((mp_quaternion){(x), (y), (z), (w), true})
#define mp_rgba(r, g, b, a) ((mp_color){(r), (g), (b), (a), true})
#endif

/* Lists. An optional list with no items pointer is left out. */
typedef struct { const char *const *items; size_t count; } mp_texts;
typedef struct { const int *items; size_t count; } mp_integers;
typedef struct { const double *items; size_t count; } mp_doubles;
typedef struct { const mp_vector *items; size_t count; } mp_vectors;
typedef struct { const float *items; size_t count; } mp_floats;
typedef struct { const uint32_t *items; size_t count; } mp_uints;

/* A value MacPoly returned, for results without a fixed shape. */
typedef enum { MP_NULL, MP_BOOL, MP_NUMBER, MP_TEXT, MP_LIST, MP_RECORD } mp_kind;
typedef struct mp_json {
    mp_kind kind;
    bool flag;
    double number;
    const char *text;
    const char *const *keys; /* Of a record. */
    const struct mp_json *items;
    size_t count;
} mp_json;
/* NULL when there is no such key. Passing NULL is fine. */
const mp_json *mp_get(const mp_json *record, const char *key);
const char *mp_text(const mp_json *value); /* "" when it is not text */
double mp_value(const mp_json *value);     /* 0 when it is not a number */

typedef struct { mp_scene *scene; char id[37]; } mp_object;
typedef struct { mp_scene *scene; char id[37]; } mp_material;
typedef struct { mp_scene *scene; char id[37]; } mp_collection;
typedef struct { mp_object object; char id[37]; } mp_modifier;

/* The parts of a mesh an operation works on. Numbers start at 0, in the order of mp_read_mesh. */
typedef struct { mp_integers vertices, edges, faces; const char *target, *part; } mp_parts;
mp_parts mp_faces(const int *numbers, size_t count);
mp_parts mp_edges(const int *numbers, size_t count);
mp_parts mp_vertices(const int *numbers, size_t count);
mp_parts mp_part(const char *words); /* In words, such as "top rim" or "vertical edges". Still right after the shape changed. */
extern const mp_parts MP_ALL;         /* The whole mesh. */
extern const mp_parts MP_LAST_RESULT; /* What the previous operation on the object made. */

/* The script. `needs` joins permissions with |. Ask only for what the script needs.
   With 0, MacPoly works that out from the script. */
mp_scene *mp_open(unsigned needs);
int mp_finish(mp_scene *scene, const char *label);
bool mp_failed(const mp_scene *scene);
const char *mp_error(const mp_scene *scene);      /* "" without an error */
const char *mp_error_code(const mp_scene *scene); /* A stable name, such as "invalid_command". */
void mp_clear_error(mp_scene *scene);             /* Carries on after a refused command, which changed nothing. */
void mp_fail(mp_scene *scene, const char *message); /* Ends the script with an error of its own. */
/* Drops the copy and frees the scene without printing. For wrappers such as the C++ one. */
void mp_discard(mp_scene *scene);
/* Like mp_finish, but keeps the scene, so that a wrapper can report the error. */
void mp_commit(mp_scene *scene, const char *label);

/* Objects. Shapes are cube, plane, sphere, cylinder, cone and torus.
   Each is 2 m wide. mp_add_sized takes the width, height and depth in meters.
   A plane and a circle have the height 0. */
mp_object mp_add(mp_scene *scene, const char *name, const char *shape);
mp_object mp_add_sized(mp_scene *scene, const char *name, const char *shape, mp_vector size);
mp_object mp_find(mp_scene *scene, const char *name); /* The one object with this name. */
typedef struct { const mp_object *items; const char *const *names; size_t count; } mp_objects;
mp_objects mp_list_objects(mp_scene *scene);
mp_objects mp_selection(mp_scene *scene); /* The last one is active. This list has no names. */
void mp_select(mp_scene *scene, const mp_object *objects, size_t count);
/* Turn an object with .degrees = mp_vec(0, 90, 0), around x, y and z, or with a quaternion in .rotation. */
typedef struct { mp_vector position; mp_quaternion rotation; mp_vector scale; mp_vector degrees; } mp_place;
void mp_place_object(mp_object object, mp_place place); /* Parts that are left out stay as they are. */
void mp_show(mp_object object, bool visible);
void mp_lock(mp_object object, bool locked); /* A locked object cannot be changed. */
void mp_look_at(mp_object object, mp_vector point); /* Lights and cameras shine and look there. */
void mp_rename(mp_object object, const char *name);
void mp_remove(mp_object object); /* Its children stay. */
void mp_set_parent(mp_object object, mp_object parent); /* The object stays in its place. */
void mp_clear_parent(mp_object object); /* The object stays in its place. */
void mp_set_material(mp_object object, mp_material material);
void mp_clear_material(mp_object object);

/* Materials. mp_add_material and mp_change_material take settings. */
typedef struct { const mp_material *items; const char *const *names; size_t count; } mp_materials;
mp_materials mp_list_materials(mp_scene *scene);
mp_material mp_find_material(mp_scene *scene, const char *name); /* The one material with this name. */
void mp_rename_material(mp_material material, const char *name);
mp_material mp_copy_material(mp_material material);
void mp_clear_texture(mp_material material, const char *channel);
void mp_remove_material(mp_material material); /* No object may use it. */
void mp_remove_unused_materials(mp_scene *scene);

/* Collections, which are named groups of objects. */
typedef struct { const mp_collection *items; const char *const *names; size_t count; } mp_collections;
mp_collection mp_add_collection(mp_scene *scene, const char *name);
mp_collections mp_list_collections(mp_scene *scene);
mp_collection mp_find_collection(mp_scene *scene, const char *name); /* The one collection with this name. */
void mp_set_collection(mp_object object, mp_collection collection);
void mp_rename_collection(mp_collection collection, const char *name);
void mp_show_collection(mp_collection collection, bool visible);
void mp_lock_collection(mp_collection collection, bool locked);
void mp_set_collection_parent(mp_collection collection, mp_collection parent);

/* Geometry. `counts` holds the number of corners of each face, and `indices` the points of all corners in a row. */
typedef struct { const mp_vector *points; size_t point_count; const uint32_t *counts; size_t face_count;
                 const uint32_t *indices; size_t index_count; } mp_mesh;
mp_mesh mp_read_mesh(mp_object object);
mp_object mp_add_mesh(mp_scene *scene, const char *name, mp_mesh mesh);
void mp_replace_mesh(mp_object object, mp_mesh mesh);
void mp_reduce_mesh(mp_object object, long triangles); /* Down to a number of triangles. mp_cmd_mesh_reduce has every setting. */

/* Modifiers. */
typedef struct { const mp_modifier *items; const char *const *names; size_t count; } mp_modifiers;
mp_modifiers mp_list_modifiers(mp_object object); /* First to last. */
void mp_rename_modifier(mp_modifier modifier, const char *name);
void mp_enable_modifier(mp_modifier modifier, bool enabled);
void mp_move_modifier(mp_modifier modifier, int index); /* To another place in the list, from 0. */
void mp_apply_modifier(mp_modifier modifier); /* Makes it, and those above it, part of the mesh. */
void mp_remove_modifier(mp_modifier modifier);

/* Older names, which keep working. */
#define mp_list mp_list_objects
#define mp_move mp_place_object
#define mp_apply mp_apply_modifier

/* A new ID for something a script creates, for the mp_cmd_ functions. */
void mp_new_id(char id[37]);
/* Runs one command by name. `fields` is a JSON object without "op". The mp_cmd_ functions call it. */
const mp_json *mp_command(mp_scene *scene, const char *name, const char *fields);
/* Runs up to MP_BATCH commands that succeed or fail together. Returns a list with one result for each. */
typedef struct { const char *name; const char *fields; } mp_step;
const mp_json *mp_batch(mp_scene *scene, const mp_step *steps, size_t count);

/* What a tool answers. `result` is its own JSON, and `selection` holds the IDs of the selected objects. */
typedef struct { const char *type; const void *data; size_t size; } mp_picture; /* The type is a kind such as "image/png". */
typedef struct { const mp_json *result; mp_texts notes; const mp_picture *pictures; size_t picture_count; mp_texts selection; } mp_tool_reply;
/* Runs one of the tools that agents have, by name, and waits until it is done.
   `settings` is a JSON object. macpoly_tools.h has a function for each tool. */
mp_tool_reply mp_tool(mp_scene *scene, const char *name, const char *settings);

#ifdef __cplusplus
}
#endif

#include "macpoly_commands.h"

#ifdef __cplusplus
extern "C"
#endif
mp_object_get_result mp_read(mp_object object); /* Its name, translation, rotation, degrees, scale and parent. */
#endif
