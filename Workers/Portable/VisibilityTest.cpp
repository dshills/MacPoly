// CPU-only checks for the optional OptiX primary visibility mask.
#include "Visibility.hpp"
#include <iostream>

using namespace portable;

static constexpr Matrix identity{1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1};

// Geometry lives in static storage for the duration of the non-owning Mesh spans.
static Mesh triangle(const float (&positions)[9]) {
    static constexpr uint32_t indices[]{0,1,2};
    Mesh mesh{};
    mesh.positions = {reinterpret_cast<const uint8_t*>(positions), sizeof(positions)};
    mesh.indices = {reinterpret_cast<const uint8_t*>(indices), sizeof(indices)};
    mesh.triangles = 1;
    return mesh;
}

static void check(Scene& scene) {
    // Standard 90-degree pinhole, looking down -Z. Tile (4,3) covers
    // x and y in [0, 0.25] in NDC, strictly inside the background triangle.
    scene.width = scene.height = 128;
    scene.nearClip = .1;
    scene.farClip = 50;
    float invVP[]{1,0,0,0, 0,1,0,0, 0,0,0,-9.98f, 0,0,-1,10};
    RGB eye{};
    static constexpr float background[]{-4,-4,-2, 4,-4,-2, 0,4,-2};
    scene.meshes = {triangle(background)};
    scene.instances = {{0,0,identity}};
    auto mask = [&] { return visibilityTiles(scene, eye, invVP); };
    auto interior = [&] {
        auto result = mask();
        require(result.size() == 8*8, "Expected a mask for well-conditioned geometry");
        return result[3*8+4];
    };
    require(interior() == 1, "Full cover should skip probes");
    scene.instances[0].model[0] = -1;
    require(interior() == 1, "Reflection should preserve full cover");
    scene.instances[0].model = identity;
    scene.width = 129;
    scene.height = 127;
    require(mask().size() == 9*8, "Partial tiles must round up independently");
    scene.width = scene.height = 128;

    // All tile corners and its center miss this thin, entirely interior blocker.
    static constexpr float strip[]{.11f,.07f,-1, .115f,.07f,-1, .11f,.23f,-1};
    scene.meshes.push_back(triangle(strip));
    scene.instances.push_back({1,0,identity});
    require(interior() == 0, "Thin foreground occluder needs probes");
    // At this translation, narrowing before subtracting the eye would
    // lose the subsequent half-unit motion out of the tile.
    eye = {1.e8,1.e8,1.e8};
    for (auto& instance : scene.instances)
        for (int i = 0; i < 3; ++i) instance.model[12+i] = eye[i];
    require(interior() == 0, "Camera-relative blocker was lost");
    scene.instances[1].model[12] += .5;
    require(interior() == 1, "Camera-relative displacement was lost");
    eye = {};
    for (auto& instance : scene.instances) instance.model = identity;
    scene.instances[1].model[14] = -1.5;
    require(interior() == 1, "Fully occluded strip cannot affect the visible surface");

    scene.instances[1] = {0,0,identity};
    require(interior() == 0, "Depth ties must keep probes");
    scene.instances[1].model[14] = -1.e-9;
    require(interior() == 0, "Sub-Float32 separation is not a depth guarantee");
    // Both triangles fully cover the tile. Their depth order reverses inside it.
    static constexpr float crossing[]{-4,-4,-2.425f, 4,-4,-1.625f, 0,4,-2.025f};
    scene.meshes[1] = triangle(crossing);
    scene.instances[1] = {1,0,identity};
    require(interior() == 0, "Crossing depth planes must keep probes");
    std::swap(scene.instances[0], scene.instances[1]);
    require(interior() == 0, "Depth crossing missed after reversing instance order");

    scene.instances = {{0,0,identity}};
    scene.nearClip = 2;
    require(mask().empty(), "Near clipping needs the fallback");
    scene.nearClip = .1;
    scene.farClip = 5;
    require(mask().empty(), "Radial far clipping needs the fallback");
    scene.farClip = 50;
    scene.instances[0].model[0] = .00001;
    require(mask().empty(), "Ill-conditioned transform accepted");
    scene.instances[0].model = identity;
    invVP[3] = .01f;
    require(mask().empty(), "Variable homogeneous denominator accepted");
    invVP[3] = 0;
    invVP[11] = -3.e6f;
    invVP[15] = 4.e6f;
    require(mask().empty(), "Degenerate camera ray accepted");
    invVP[11] = -9.98f;
    invVP[15] = 10;
    static constexpr float degenerate[]{-4,-4,-2, -4,-4,-2, 0,4,-2};
    scene.meshes[0] = triangle(degenerate);
    require(mask().empty(), "Degenerate triangle accepted");
    scene.meshes[0] = triangle(background);
    scene.instances.resize(257, {0,0,identity});
    require(mask().empty(), "Instanced triangle cap ignored");
    scene.instances.resize(64);
    scene.width = scene.height = 4096;
    require(mask().empty(), "Tile-triangle work cap ignored");
}

int main(int argc, char** argv) {
    try {
        require(argc == 2, "Expected a scene directory");
        File root(open(argv[1], O_RDONLY | O_DIRECTORY));
        auto document = parse(root.readFile("scene.json", 8 << 20, false));
        Scene scene(root, document.get());
        check(scene);
        std::cout << "PASS: conservative primary visibility tiles\n";
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
