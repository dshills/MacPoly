#include "macpoly.hpp"
#include "macpoly_tools.hpp"

int main() {
    return macpoly::run("Light and sculpt", macpoly::EditDocument | macpoly::RunTools, [](macpoly::Scene &scene) {
        macpoly::Tools tools(scene);
        auto ball = scene.add("Clay ball", "sphere");
        auto light = tools.object_add_light({.kind = "area", .name = "Window", .position = {2, 3, 2}, .width = 2});
        const macpoly::Vector path[] = {{0, 0, 0.5}, {0.15, 0, 0.45}};
        tools.mesh_sculpt_stroke({.brush = "draw", .object = ball.raw.id, .points = {path, 2}, .radius = 0.2, .strength = 0.8});
        const char *objects[] = {ball.raw.id};
        tools.object_physics({.action = "apply", .kind = "rigid", .mass = 2, .objects = {objects, 1}});
        std::printf("light %zu selected\n", light.selection.count);
    });
}
