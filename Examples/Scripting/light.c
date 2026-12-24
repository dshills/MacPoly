#include "macpoly.h"
#include "macpoly_tools.h"
#include <stdio.h>

int main(void) {
    mp_scene *scene = mp_open(MP_EDIT_DOCUMENT | MP_RUN_TOOLS);
    mp_object ball = mp_add(scene, "Clay ball", "sphere");
    mp_tool_reply light = mp_tool_object_add_light(scene, (mp_tool_object_add_light_settings){.kind = "area", .name = "Window", .position = mp_vec(2, 3, 2), .width = mp_num(2)});
    mp_vector path[] = {mp_vec(0, 0, 0.5), mp_vec(0.15, 0, 0.45)};
    mp_tool_mesh_sculpt_stroke(scene, (mp_tool_mesh_sculpt_stroke_settings){.object = ball.id, .brush = "draw", .points = {path, 2}, .radius = mp_num(0.2), .strength = mp_num(0.8)});
    mp_tool_object_physics(scene, (mp_tool_object_physics_settings){.action = "apply", .objects = {(const char *[]){ball.id}, 1}, .kind = "rigid", .mass = mp_num(2)});
    if (!mp_failed(scene)) printf("light %zu selected\n", light.selection.count);
    return mp_finish(scene, "Light and sculpt");
}
