#pragma once

#include "IO.hpp"

#include <cstring>
#include <map>
#include <optional>

namespace portable {

struct CapacityError : std::runtime_error { using std::runtime_error::runtime_error; };

using RGB = std::array<double, 3>;
using Matrix = std::array<double, 16>;
using Bytes = std::span<const uint8_t>;

inline void keys(JSON object, std::initializer_list<std::string_view> allowed) {
    require(json_object_is_type(object, json_type_object), "Expected object");
    json_object_object_foreach(object, name, value) {
        (void)value;
        require(std::find(allowed.begin(), allowed.end(), name) != allowed.end(), "Unsupported field");
    }
}

inline RGB color(JSON object, const char* name) {
    auto values = vector<3>(field(object, name));
    for (double value : values)
        require(value >= 0, "Invalid color");
    return values;
}

template<typename T>
T scalar(Bytes bytes, size_t index) {
    // Buffers are tightly packed and may have no alignment or native object lifetime.
    T value;
    std::memcpy(&value, bytes.data() + sizeof(T) * index, sizeof(T));
    return value;
}

struct Texture {
    size_t width, height;
    Bytes pixels;
};

struct Material {
    RGB base;
    std::optional<Texture> texture;
};

struct Mesh {
    Bytes positions, uv, indices, normals;
    size_t triangles;
};

struct Instance {
    size_t mesh, material;
    Matrix model;
};

class BlobStore {
    std::unique_ptr<File> directory;
    std::map<std::string, Bytes> embedded;
    std::map<std::string, std::vector<uint8_t>> cache;
    std::map<const uint8_t*, bool> validatedFloats;
    std::map<const uint8_t*, uint32_t> maximumIndex;
    size_t remaining = 512U << 20;
public:
    std::map<std::string, size_t> inventory;
    explicit BlobStore(const File* root, std::map<std::string, Bytes> builtin)
        : embedded(std::move(builtin)) {
        if (root) directory.reset(new File(root->directory("blobs")));
    }
    bool inspecting() const { return !directory && embedded.empty(); }

    Bytes get(JSON source, const char* name, size_t length) {
        auto key = string(field(source, name));
        require(key.size() == 64 && key.find_first_not_of("0123456789abcdef") == std::string::npos,
                "Invalid digest");
        auto [entry, missing] = inventory.emplace(key, length);
        require(entry->second == length, "Blob declared with incompatible lengths");
        if (missing) {
            require(length <= remaining, "Blob budget exceeded");
            if (directory) {
                auto& bytes = cache[key];
                bytes = directory->readFile(key.c_str(), length, true);
                require(digest(bytes) == key, "Blob digest mismatch");
            }
            remaining -= length;
        }
        if (inspecting()) return {};
        if (directory) return cache.at(key);
        auto bytes = embedded.at(key);
        require(bytes.size() == length && digest(bytes) == key, "Corrupt embedded fixture");
        return bytes;
    }

    Bytes indices(JSON source, size_t triangles, size_t vertices) {
        auto data = get(source, "indices", 12 * triangles);
        if (inspecting()) return {};
        auto [entry, missing] = maximumIndex.try_emplace(data.data(), 0);
        if (missing) {
            for (size_t i = 0; i < 3 * triangles; ++i)
                entry->second = std::max(entry->second, scalar<uint32_t>(data, i));
        }
        require(entry->second < vertices, "Invalid vertex index");
        return data;
    }

    Bytes floats(JSON source, const char* name, size_t count) {
        auto data = get(source, name, count * 4);
        if (inspecting()) return {};
        if (!validatedFloats.emplace(data.data(), true).second) return data;
        for (size_t i = 0; i < count; ++i)
            require(std::isfinite(scalar<float>(data, i)), "Nonfinite float in blob");
        return data;
    }
};

inline Matrix affine(JSON value) {
    auto m = vector<16>(value);
    double det = m[0] * (m[5] * m[10] - m[6] * m[9])
               - m[4] * (m[1] * m[10] - m[2] * m[9])
               + m[8] * (m[1] * m[6] - m[2] * m[5]);
    require(m[3] == 0 && m[7] == 0 && m[11] == 0 && m[15] == 1 && std::abs(det) > 1e-18,
            "Invalid affine transform");
    return m;
}

struct Light { RGB position, color; double intensity; };

struct Scene {
    BlobStore blobs;
    size_t width, height;
    int64_t tick, frame, fpsNumerator, fpsDenominator;
    bool transparent;
    unsigned samples, bounces;
    double nearClip, farClip;
    std::vector<Light> lights;
    RGB environment;
    Matrix view, projection;
    std::vector<Material> materials;
    std::vector<Mesh> meshes;
    std::vector<Instance> instances;

    Scene(const File& root, JSON scene) : Scene(&root, scene) {}
    Scene(const File* root, JSON scene, std::map<std::string, Bytes> embedded = {})
        : blobs(root, std::move(embedded)) {
        keys(scene, {"version", "profile", "shot", "frame", "tick", "fps", "width", "height",
                     "samples", "bounces", "transparent", "camera", "environment", "lights",
                     "materials", "meshes", "instances"});
        integer(field(scene, "version"), 1, 1);
        require(string(field(scene, "profile")) == "surface-1", "Unsupported profile");
        auto shot = string(field(scene, "shot"));
        require(!shot.empty() && shot.size() <= 128 &&
                std::all_of(shot.begin(), shot.end(), [](unsigned char x) { return 32 <= x && x <= 126; }),
                "Invalid shot");
        frame = integer(field(scene, "frame"), -1000000000, 1000000000);
        auto time = string(field(scene, "tick"));
        auto end = time.data() + time.size();
        auto [ptr, ec] = std::from_chars(time.data(), end, tick);
        require(ec == std::errc{} && ptr == end && std::to_string(tick) == time, "Invalid tick");
        auto fps = field(scene, "fps");
        require(count(fps, 2) == 2, "Missing rate");
        fpsNumerator = integer(at(fps, 0), 1, 1000000);
        fpsDenominator = integer(at(fps, 1), 1, 1000000);
        require(fpsNumerator >= fpsDenominator && fpsNumerator <= 120 * fpsDenominator, "Invalid rate");
        width = integer(field(scene, "width"), 16, 4096);
        height = integer(field(scene, "height"), 16, 4096);
        samples = integer(field(scene, "samples"), 1, 4096);
        bounces = integer(field(scene, "bounces"), 1, 16);
        auto alpha = field(scene, "transparent");
        require(json_object_is_type(alpha, json_type_boolean), "Expected transparent flag");
        transparent = json_object_get_boolean(alpha);
        environment = color(scene, "environment");

        auto camera = field(scene, "camera");
        keys(camera, {"view", "projection", "focalMM", "near", "far"});
        view = affine(field(camera, "view"));
        projection = vector<16>(field(camera, "projection"));
        require(projection[0] > 0 && projection[5] > 0 && projection[11] == -1 &&
                projection[15] == 0 && projection[14] != 0, "Invalid perspective projection");
        nearClip = number(field(camera, "near"));
        farClip = number(field(camera, "far"));
        require(number(field(camera, "focalMM")) > 0 && nearClip > 0 && farClip > nearClip,
                "Invalid camera");
        auto lights = field(scene, "lights");
        for (size_t i = 0, n = count(lights, 65536); i < n; ++i) {
            auto light = at(lights, i);
            keys(light, {"position", "color", "intensity"});
            auto position = vector<3>(field(light, "position"));
            double intensity = number(field(light, "intensity"));
            this->lights.push_back({position, color(light, "color"), intensity});
            require(intensity >= 0 && intensity <= 1e12, "Invalid light intensity");
        }

        for (auto key : {"materials", "meshes", "instances"})
            require(count(field(scene, key), 65536) != 0, "Empty scene table");
        auto surfaces = field(scene, "materials");
        for (size_t i = 0, n = count(surfaces, 65536); i < n; ++i) {
            auto src = at(surfaces, i);
            keys(src, {"color", "texture"});
            Material material{color(src, "color"), std::nullopt};
            JSON map = nullptr;
            if (json_object_object_get_ex(src, "texture", &map)) {
                keys(map, {"width", "height", "rgba"});
                size_t w = integer(field(map, "width"), 1, 8192);
                size_t h = integer(field(map, "height"), 1, 8192);
                material.texture = Texture{w, h, blobs.get(map, "rgba", 4 * w * h)};
            }
            materials.push_back(material);
        }

        auto geometry = field(scene, "meshes");
        for (size_t i = 0, n = count(geometry, 65536); i < n; ++i) {
            auto src = at(geometry, i);
            keys(src, {"count", "triangles", "positions", "normals", "uvs", "indices"});
            size_t vertices = integer(field(src, "count"), 1, 8000000);
            size_t triangles = integer(field(src, "triangles"), 1, 8000000);
            auto positions = blobs.floats(src, "positions", 3 * vertices);
            auto normals = blobs.floats(src, "normals", 3 * vertices);
            auto uvs = blobs.floats(src, "uvs", 2 * vertices);
            auto indices = blobs.indices(src, triangles, vertices);
            meshes.push_back({positions, uvs, indices, normals, triangles});
        }

        auto objects = field(scene, "instances");
        for (size_t i = 0, n = count(objects, 65536); i < n; ++i) {
            auto src = at(objects, i);
            keys(src, {"mesh", "material", "transform"});
            size_t mesh = integer(field(src, "mesh"), 0, int64_t(meshes.size()) - 1);
            size_t material = integer(field(src, "material"), 0, int64_t(materials.size()) - 1);
            instances.push_back({mesh, material, affine(field(src, "transform"))});
        }
    }
};

} // namespace portable
