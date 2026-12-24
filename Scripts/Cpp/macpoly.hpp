// Scripts that change a MacPoly project. C++20 or later, on top of the C library.
//
//     #include "macpoly.hpp"
//
//     int main() {
//         return macpoly::run("Add a post", macpoly::EditDocument | macpoly::EditMesh, [](macpoly::Scene &scene) {
//             auto post = scene.add("Post", "cube");
//             post.bevel(macpoly::All, {.width = 0.02});
//         });
//     }
//
// Everything happens on a copy. It becomes one undo step when the function
// returns. A refused command throws macpoly::Error.
#pragma once

#include <cstdio>
#include <exception>
#include <initializer_list>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

#include "macpoly.h"

namespace macpoly {

class Error : public std::runtime_error {
public:
    Error(std::string code, const std::string &message) : std::runtime_error(message), code(std::move(code)) {}
    /// A stable name, such as "invalid_command".
    std::string code;
};

/// Throws the error of the last call. The scene can carry on when the script catches it.
inline void check(mp_scene *scene) {
    if (!mp_failed(scene)) return;
    Error error(mp_error_code(scene), mp_error(scene));
    mp_clear_error(scene);
    throw error;
}

using Vector = mp_vector;         // x, y, z. Y is up and lengths are in meters.
using Quaternion = mp_quaternion; // x, y, z, w
using Color = mp_color;           // Red, green, blue and opacity, from 0 to 1.
using Place = mp_place;           // .position, .rotation and .scale. Parts that are left out stay as they are.
using MaterialSettings = mp_material_settings;
using LightSettings = mp_light_settings;
using CameraSettings = mp_camera_settings;

/// The whole mesh, and what the previous operation on the object made.
inline const mp_parts &All = MP_ALL;
inline const mp_parts &LastResult = MP_LAST_RESULT;

/// Parts by number, from 0, in the order of read_mesh.
class Parts {
public:
    operator mp_parts() const {
        const mp_integers list{numbers.data(), numbers.size()};
        mp_parts parts{};
        (kind == 'f' ? parts.faces : kind == 'e' ? parts.edges : parts.vertices) = list;
        return parts;
    }
    char kind;
    std::vector<int> numbers;
};
inline Parts faces(std::vector<int> numbers) { return {'f', std::move(numbers)}; }
inline Parts edges(std::vector<int> numbers) { return {'e', std::move(numbers)}; }
inline Parts vertices(std::vector<int> numbers) { return {'v', std::move(numbers)}; }

struct Mesh {
    std::vector<Vector> points;
    std::vector<std::vector<int>> faces; // Point numbers, from 0.
};

#include "macpoly_commands.hpp"

class Material {
public:
    mp_material raw;
    std::string id() const { return raw.id; }
    /// Settings that are left out stay as they are.
    void change(MaterialSettings settings) const { mp_change_material(raw, settings); check(raw.scene); }
};

class Object : public Shape {
public:
    explicit Object(mp_object object) : Shape{object} {}
    std::string id() const { return raw.id; }
    void move(Place place) const { mp_move(raw, place); check(raw.scene); }
    /// Points it at a place. Lights and cameras shine and look there.
    void look_at(Vector point) const { mp_look_at(raw, point); check(raw.scene); }
    void change_light(LightSettings settings) const { mp_change_light(raw, settings); check(raw.scene); }
    void change_camera(CameraSettings settings) const { mp_change_camera(raw, settings); check(raw.scene); }
    void rename(const std::string &name) const { mp_rename(raw, name.c_str()); check(raw.scene); }
    /// Deletes the object and keeps its children.
    void remove() const { mp_remove(raw); check(raw.scene); }
    /// Puts the object under a parent without moving it.
    void set_parent(const Object &parent) const { mp_set_parent(raw, parent.raw); check(raw.scene); }
    void set_material(const Material &material) const { mp_set_material(raw, material.raw); check(raw.scene); }
    Mesh read_mesh() const {
        const mp_mesh read = mp_read_mesh(raw);
        check(raw.scene);
        Mesh mesh{{read.points, read.points + read.point_count}, {}};
        const uint32_t *corner = read.indices;
        for (size_t i = 0; i < read.face_count; corner += read.counts[i++]) mesh.faces.emplace_back(corner, corner + read.counts[i]);
        return mesh;
    }
};

class Scene : public Commands {
public:
    explicit Scene(mp_scene *scene) : Commands{scene} {}
    /// Adds a cube, plane, sphere, cylinder, cone or torus.
    /// Each is 2 m wide.
    Object add(const std::string &name, const std::string &shape) const { return checked(Object(mp_add(raw, name.c_str(), shape.c_str()))); }
    /// With this width, height and depth in meters. A plane and a circle have the height 0.
    Object add(const std::string &name, const std::string &shape, Vector size) const {
        return checked(Object(mp_add_sized(raw, name.c_str(), shape.c_str(), size)));
    }
    Object add_mesh(const std::string &name, const Mesh &mesh) const {
        std::vector<uint32_t> counts, indices;
        for (const auto &face : mesh.faces) {
            counts.push_back(static_cast<uint32_t>(face.size()));
            indices.insert(indices.end(), face.begin(), face.end());
        }
        return checked(Object(mp_add_mesh(raw, name.c_str(), {mesh.points.data(), mesh.points.size(), counts.data(), counts.size(), indices.data(), indices.size()})));
    }
    Material add_material(const std::string &name, MaterialSettings settings = {}) const { return checked(Material{mp_add_material(raw, name.c_str(), settings)}); }
    /// The one object with this name.
    /// A directional, point, spot or area light. It looks at the middle of the scene.
    Object add_light(const std::string &name, const std::string &kind, LightSettings settings = {}) const {
        return checked(Object(mp_add_light(raw, name.c_str(), kind.c_str(), settings)));
    }
    /// Pictures use the new camera from then on. It looks at the middle of the scene.
    Object add_camera(const std::string &name, CameraSettings settings = {}) const { return checked(Object(mp_add_camera(raw, name.c_str(), settings))); }
    Object find(const std::string &name) const { return checked(Object(mp_find(raw, name.c_str()))); }
    /// Every object with its name.
    std::vector<std::pair<std::string, Object>> objects() const {
        const mp_objects list = checked(mp_list(raw));
        std::vector<std::pair<std::string, Object>> all;
        for (size_t i = 0; i < list.count; i++) all.emplace_back(list.names[i], Object(list.items[i]));
        return all;
    }
    /// The last one becomes active.
    void select(const std::vector<Object> &objects) const {
        std::vector<mp_object> list;
        for (const auto &object : objects) list.push_back(object.raw);
        mp_select(raw, list.data(), list.size());
        check(raw);
    }

private:
    template <class T> T checked(T value) const { check(raw); return value; }
};

/// Opens the project MacPoly started this program for and calls `work`. The
/// label names the undo step. Returns the exit status for main.
template <class Work> int run(const std::string &label, unsigned needs, Work work) {
    mp_scene *raw = mp_open(needs);
    int status = 1;
    try {
        check(raw);
        Scene scene(raw);
        work(scene);
        mp_commit(raw, label.c_str());
        check(raw);
        status = 0;
    } catch (const std::exception &error) {
        std::fprintf(stderr, "%s\n", error.what());
    }
    mp_discard(raw);
    return status;
}

/// Without a list, MacPoly works out from the script what it needs.
template <class Work> int run(const std::string &label, Work work) { return run(label, 0u, work); }

} // namespace macpoly
