// Builds a stool. Give a number of legs to get something other than three.
#include <cmath>
#include <iostream>
#include <string>
#include <vector>

#include "macpoly.hpp"

using namespace macpoly;

constexpr double front = 2; // meters from the middle of the scene, toward you

int highest(const Mesh &mesh) {
    int best = 0;
    double height = -INFINITY;
    for (size_t i = 0; i < mesh.faces.size(); i++) {
        double sum = 0;
        for (int point : mesh.faces[i]) sum += mesh.points[point].y;
        if (sum / mesh.faces[i].size() > height) {
            best = static_cast<int>(i);
            height = sum / mesh.faces[i].size();
        }
    }
    return best;
}

int main(int count, char **arguments) {
    const int legs = count > 1 ? std::stoi(arguments[1]) : 3;
    const auto needs = EditDocument | ReadMesh | EditMesh | EditMaterial | EditModifier;
    return run("Make a stool", needs, [&](Scene &scene) {
        auto oak = scene.add_material("Oak", {.base_color = {0.62, 0.42, 0.24, 1}, .roughness = 0.55, .surface_pattern = "woodGrain"});

        auto seat = scene.add("Seat", "cylinder");
        seat.move({.position = {0, 0.46, front}, .scale = {0.18, 0.02, 0.18}});
        seat.inset(faces({highest(seat.read_mesh())}), {.thickness = 0.15});
        seat.extrude(LastResult, {.distance = -0.4});
        seat.add_bevel({.width = 0.05, .segments = 3});
        seat.set_material(oak);

        std::vector parts{seat};
        for (int number = 0; number < legs; number++) {
            const double turn = 2 * M_PI * number / legs, x = std::cos(turn), z = std::sin(turn), lean = 8 * M_PI / 180;
            auto leg = scene.add("Leg " + std::to_string(number + 1), "cylinder");
            leg.move({.position = {0.14 * x, 0.22, front + 0.14 * z},
                      .rotation = {z * std::sin(lean / 2), 0, -x * std::sin(lean / 2), std::cos(lean / 2)},
                      .scale = {0.014, 0.225, 0.014}});
            leg.set_material(oak);
            parts.push_back(leg);
        }
        scene.select(parts);
        std::cout << "Made a stool with " << legs << " legs" << std::endl;
    });
}
