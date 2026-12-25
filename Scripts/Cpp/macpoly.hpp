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
using TextureSettings = mp_texture_settings;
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
        if (kind == 'n') { parts.part = words.c_str(); return parts; }
        (kind == 'f' ? parts.faces : kind == 'e' ? parts.edges : parts.vertices) = list;
        return parts;
    }
    char kind;
    std::vector<int> numbers;
    std::string words{};
};
inline Parts faces(std::vector<int> numbers) { return {'f', std::move(numbers)}; }
inline Parts edges(std::vector<int> numbers) { return {'e', std::move(numbers)}; }
inline Parts vertices(std::vector<int> numbers) { return {'v', std::move(numbers)}; }
/// A part in words, such as "top rim" or "vertical edges". Still right after the shape changed.
inline Parts part(std::string words) { return {'n', {}, std::move(words)}; }

struct Mesh {
    std::vector<Vector> points;
    std::vector<std::vector<int>> faces; // Point numbers, from 0.
};

namespace detail {
/// A mesh the way C takes it.
struct Flat {
    std::vector<uint32_t> counts, indices;
    mp_mesh raw{};
    explicit Flat(const Mesh &mesh) {
        for (const auto &face : mesh.faces) {
            counts.push_back(static_cast<uint32_t>(face.size()));
            indices.insert(indices.end(), face.begin(), face.end());
        }
        raw = {mesh.points.data(), mesh.points.size(), counts.data(), counts.size(), indices.data(), indices.size()};
    }
    Flat(const Flat &) = delete;
};
} // namespace detail

#include "macpoly_commands.hpp"

class Material {
public:
    mp_material raw;
    std::string id() const { return raw.id; }
    void rename(const std::string &name) const { mp_rename_material(raw, name.c_str()); check(raw.scene); }
    /// Uses an image of the project as a texture.
    void set_texture(const std::string &channel, const std::string &image_id, TextureSettings settings = {}) const {
        mp_set_texture(raw, channel.c_str(), image_id.c_str(), settings);
        check(raw.scene);
    }
    void clear_texture(const std::string &channel) const { mp_clear_texture(raw, channel.c_str()); check(raw.scene); }
    Material copy() const { Material made{mp_copy_material(raw)}; check(raw.scene); return made; }
    /// Deletes it. No object may use it.
    void remove() const { mp_remove_material(raw); check(raw.scene); }
    /// Settings that are left out stay as they are.
    void change(MaterialSettings settings) const { mp_change_material(raw, settings); check(raw.scene); }
};

/// A named group of objects.
class Collection {
public:
    mp_collection raw;
    std::string id() const { return raw.id; }
    void rename(const std::string &name) const { mp_rename_collection(raw, name.c_str()); check(raw.scene); }
    void show(bool visible = true) const { mp_show_collection(raw, visible); check(raw.scene); }
    /// Locks its objects so that they cannot be changed, or unlocks them.
    void lock(bool locked = true) const { mp_lock_collection(raw, locked); check(raw.scene); }
    /// Puts it inside another collection.
    void set_parent(const Collection &parent) const { mp_set_collection_parent(raw, parent.raw); check(raw.scene); }
};

/// Everything in a list, with its name.
template <class Item, class List> std::vector<std::pair<std::string, Item>> named(const List &list) {
    std::vector<std::pair<std::string, Item>> all;
    for (size_t i = 0; i < list.count; i++) all.emplace_back(list.names[i], Item{list.items[i]});
    return all;
}

class Object : public Shape {
public:
    explicit Object(mp_object object) : Shape{object} {}
    std::string id() const { return raw.id; }
    /// Its name, translation, rotation, degrees, scale and parent.
    mp_object_get_result read() const { auto result = mp_read(raw); check(raw.scene); return result; }
    /// Moves, turns or scales it. Parts that are left out stay as they are.
    void place(Place place) const { mp_place_object(raw, place); check(raw.scene); }
    /// The older name of place.
    void move(Place place) const { this->place(place); }
    void show(bool visible = true) const { mp_show(raw, visible); check(raw.scene); }
    /// Locks it so that it cannot be changed, or unlocks it.
    void lock(bool locked = true) const { mp_lock(raw, locked); check(raw.scene); }
    void set_collection(const Collection &collection) const { mp_set_collection(raw, collection.raw); check(raw.scene); }
    /// Points it at a place. Lights and cameras shine and look there.
    void look_at(Vector point) const { mp_look_at(raw, point); check(raw.scene); }
    void change_light(LightSettings settings) const { mp_change_light(raw, settings); check(raw.scene); }
    void change_camera(CameraSettings settings) const { mp_change_camera(raw, settings); check(raw.scene); }
    void rename(const std::string &name) const { mp_rename(raw, name.c_str()); check(raw.scene); }
    /// Deletes the object and keeps its children.
    void remove() const { mp_remove(raw); check(raw.scene); }
    /// Puts the object under a parent without moving it.
    void set_parent(const Object &parent) const { mp_set_parent(raw, parent.raw); check(raw.scene); }
    /// Takes the object out of its parent without moving it.
    void clear_parent() const { mp_clear_parent(raw); check(raw.scene); }
    void set_material(const Material &material) const { mp_set_material(raw, material.raw); check(raw.scene); }
    /// Empties the first material slot.
    void clear_material() const { mp_clear_material(raw); check(raw.scene); }
    /// Its modifiers, first to last, with their names.
    std::vector<std::pair<std::string, Modifier>> modifiers() const {
        const mp_modifiers list = mp_list_modifiers(raw);
        check(raw.scene);
        return named<Modifier>(list);
    }
    /// The points, and the faces as point numbers.
    Mesh read_mesh() const {
        const mp_mesh read = mp_read_mesh(raw);
        check(raw.scene);
        Mesh mesh{{read.points, read.points + read.point_count}, {}};
        const uint32_t *corner = read.indices;
        for (size_t i = 0; i < read.face_count; corner += read.counts[i++]) mesh.faces.emplace_back(corner, corner + read.counts[i]);
        return mesh;
    }
    /// Brings it down to a number of triangles. Vertex groups or bones named in protect keep more detail.
    /// Scene::mesh_reduce has every setting.
    void reduce(long triangles, const std::vector<std::string> &protect = {}) const {
        std::vector<const char *> names;
        for (const auto &name : protect) names.push_back(name.c_str());
        mp_cmd_mesh_reduce(raw.scene, {.id = raw.id, .triangles = triangles, .protect = {names.empty() ? nullptr : names.data(), names.size()}});
        check(raw.scene);
    }
    /// Gives it other points and faces.
    void replace_mesh(const Mesh &mesh) const { const detail::Flat flat(mesh); mp_replace_mesh(raw, flat.raw); check(raw.scene); }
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
        const detail::Flat flat(mesh);
        return checked(Object(mp_add_mesh(raw, name.c_str(), flat.raw)));
    }
    Material add_material(const std::string &name, MaterialSettings settings = {}) const { return checked(Material{mp_add_material(raw, name.c_str(), settings)}); }
    /// A directional, point, spot or area light. It looks at the middle of the scene.
    Object add_light(const std::string &name, const std::string &kind, LightSettings settings = {}) const {
        return checked(Object(mp_add_light(raw, name.c_str(), kind.c_str(), settings)));
    }
    /// Pictures use the new camera from then on. It looks at the middle of the scene.
    Object add_camera(const std::string &name, CameraSettings settings = {}) const { return checked(Object(mp_add_camera(raw, name.c_str(), settings))); }
    /// The one object with this name.
    Object find(const std::string &name) const { return checked(Object(mp_find(raw, name.c_str()))); }
    /// Every object with its name.
    std::vector<std::pair<std::string, Object>> objects() const {
        return named<Object>(checked(mp_list_objects(raw)));
    }
    /// Every material with its name.
    std::vector<std::pair<std::string, Material>> materials() const { return named<Material>(checked(mp_list_materials(raw))); }
    /// The one material with this name.
    Material find_material(const std::string &name) const { return checked(Material{mp_find_material(raw, name.c_str())}); }
    /// Deletes every material that no object uses.
    void remove_unused_materials() const { mp_remove_unused_materials(raw); check(raw); }
    Collection add_collection(const std::string &name) const { return checked(Collection{mp_add_collection(raw, name.c_str())}); }
    /// Every collection with its name.
    std::vector<std::pair<std::string, Collection>> collections() const { return named<Collection>(checked(mp_list_collections(raw))); }
    /// The one collection with this name.
    Collection find_collection(const std::string &name) const { return checked(Collection{mp_find_collection(raw, name.c_str())}); }
    /// The selected objects. The last one is active.
    std::vector<Object> selection() const {
        const mp_objects list = checked(mp_selection(raw));
        std::vector<Object> all;
        for (size_t i = 0; i < list.count; i++) all.emplace_back(list.items[i]);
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
