/* Builds a stool. Give a number of legs to get something other than three. */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "macpoly.h"

static const double front = 2; /* meters from the middle of the scene, toward you */

static int highest(mp_mesh mesh) {
    int best = 0;
    double height = -INFINITY;
    const uint32_t *corner = mesh.indices;
    for (size_t face = 0; face < mesh.face_count; corner += mesh.counts[face++]) {
        double sum = 0;
        for (uint32_t i = 0; i < mesh.counts[face]; i++) sum += mesh.points[corner[i]].y;
        if (sum / mesh.counts[face] > height) {
            best = (int)face;
            height = sum / mesh.counts[face];
        }
    }
    return best;
}

int main(int count, char **arguments) {
    int legs = count > 1 ? atoi(arguments[1]) : 3;
    mp_scene *scene = mp_open(MP_EDIT_DOCUMENT | MP_READ_MESH | MP_EDIT_MESH | MP_EDIT_MATERIAL | MP_EDIT_MODIFIER);

    mp_material oak = mp_add_material(scene, "Oak", (mp_material_settings){
        .base_color = mp_rgba(0.62, 0.42, 0.24, 1), .roughness = mp_num(0.55), .surface_pattern = "woodGrain"});

    mp_object seat = mp_add(scene, "Seat", "cylinder");
    mp_move(seat, (mp_place){.position = mp_vec(0, 0.46, front), .scale = mp_vec(0.18, 0.02, 0.18)});
    int top = highest(mp_read_mesh(seat));
    mp_inset(seat, mp_faces(&top, 1), (mp_inset_settings){.thickness = 0.15});
    mp_extrude(seat, MP_LAST_RESULT, (mp_extrude_settings){.distance = -0.4});
    mp_add_bevel(seat, (mp_bevel_modifier){.width = mp_num(0.05), .segments = mp_int(3)});
    mp_set_material(seat, oak);

    mp_object *parts = calloc((size_t)legs + 1, sizeof *parts);
    parts[0] = seat;
    for (int number = 0; number < legs; number++) {
        double turn = 2 * M_PI * number / legs, x = cos(turn), z = sin(turn), lean = 8 * M_PI / 180;
        char name[32];
        snprintf(name, sizeof name, "Leg %d", number + 1);
        mp_object leg = mp_add(scene, name, "cylinder");
        mp_move(leg, (mp_place){.position = mp_vec(0.14 * x, 0.22, front + 0.14 * z), .scale = mp_vec(0.014, 0.225, 0.014),
                                .rotation = mp_quat(z * sin(lean / 2), 0, -x * sin(lean / 2), cos(lean / 2))});
        mp_set_material(leg, oak);
        parts[number + 1] = leg;
    }
    mp_select(scene, parts, (size_t)legs + 1);
    free(parts);
    if (!mp_failed(scene)) printf("Made a stool with %d legs\n", legs);
    return mp_finish(scene, "Make a stool");
}
