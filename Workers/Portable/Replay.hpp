#pragma once
#include "Scene.hpp"
#include <iostream>

#ifdef MACPOLY_OPTIX
#include "Embedded.h"
#include <future>
#endif

namespace portable {
inline void supported(const Scene& scene) {
    require(scene.lights.size() <= 16, "Only 16 point lights supported");
    size_t width = 0, height = 0;
    for (const auto& m : scene.materials) if (m.texture) {
        const auto& map = *m.texture;
        require(!width || (width == map.width && height == map.height),
                "Mixed texture sizes need Metal resampling");
        width = map.width;
        height = map.height;
    }
}

inline void inspect(const char* path) {
    File here(open(".", O_RDONLY | O_DIRECTORY));
    auto bytes = here.readFile(path, 8 << 20, false);
    auto document = parse(bytes);
    Scene scene(nullptr, document.get());
    supported(scene);
    std::cout << "{\"scene\":\"" << digest(bytes) << "\",\"filmBytes\":" << scene.width * scene.height * 16
              << ",\"blobs\":{";
    bool comma = false;
    for (auto& [hash, size] : scene.blobs.inventory) {
        if (comma) std::cout << ',';
        std::cout << '"' << hash << "\":" << size;
        comma = true;
    }
    std::cout << "}}\n";
}

#ifdef MACPOLY_OPTIX
std::vector<float> renderGPU(const Scene&, unsigned, std::string_view, std::span<const float>);

inline std::vector<float> trace(const Scene& scene, unsigned mode) {
    supported(scene);
    std::vector<float> dome(256 * 128 * 4);
    static_assert(sizeof(builtin::dome) == 256 * 128 * 16);
    std::memcpy(dome.data(), builtin::dome, sizeof(builtin::dome));
    return renderGPU(scene, mode, builtin::program, dome);
}

inline void qualify() {
    auto document = parse(builtin::manifest);
    Scene scene(nullptr, document.get(), builtin::blobs);
    auto film = trace(scene, 0);
    require(film.size() * 4 == sizeof(builtin::reference), "Incorrect qualification film");
    double energy = 0, error = 0, alpha = 0;
    for (size_t i = 0; i < film.size(); ++i) {
        double ref = scalar<float>(builtin::reference, i), delta = film[i] - ref;
        if (i % 4 == 3) alpha = std::max(alpha, std::abs(delta));
        else { energy += ref * ref; error += delta * delta; }
    }
    const double rms = std::sqrt(error / energy);
    std::cerr << "M1 chart relative RMS=" << rms << " max alpha delta=" << alpha << '\n';
    require(rms <= .005 && alpha <= .001, "GPU failed the M1 chart comparison");
    std::cout << R"({"backend":"cudaOptix","profile":"surface-1","enabled":true,"qualified":true,"tracerRevision":2})" << '\n';
}

inline void replay(const char* folder, const char* output, unsigned mode) {
    File root(open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW));
    auto bytes = root.readFile("scene.json", 8 << 20, false);
    auto doc = parse(bytes);
    Scene scene(root, doc.get());
    auto film = trace(scene, mode);
    // Both consumers only read the validated immutable film. Join before
    // issuing the receipt and avoid thread creation on small frames.
    const auto bytesOut = std::span<const uint8_t>(reinterpret_cast<const uint8_t*>(film.data()), film.size() * 4);
    auto hash = std::async(bytesOut.size() >= (16u << 20) ?
                          std::launch::async | std::launch::deferred : std::launch::deferred,
                          [bytesOut] { return digest(bytesOut); });
    File::writeFilm(output, film);
    std::cout << "{\"version\":1,\"scene\":\"" << digest(bytes)
              << "\",\"width\":" << scene.width << ",\"height\":" << scene.height
              << ",\"encoding\":\"" << (mode ? "diagnostic" : "linear-premultiplied-rgba32f-le")
              << "\",\"bytes\":" << film.size() * 4 << ",\"sha256\":\""
              << hash.get() << "\"}\n";
}
#endif

inline void distributed(int argc, char** argv) {
    if (argc == 4 && std::string_view(argv[2]) == "inspect") return inspect(argv[3]);
#ifdef MACPOLY_OPTIX
    if (argc == 2) return qualify();
    if (argc == 5) {
        constexpr std::string_view modes[]{"replay", "albedo", "ids", "normals"};
        for (unsigned i = 0; i < 4; ++i) if (argv[2] == modes[i]) return replay(argv[3], argv[4], i);
    }
    throw std::runtime_error("Expected distributed inspect or replay|albedo|ids|normals <directory> <film>");
#else
    throw std::runtime_error("Build with CUDA and OptiX to enable ray tracing");
#endif
}
} // namespace portable
