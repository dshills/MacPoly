#include "pg_mesh_internal.hpp"
#include <algorithm>

namespace {
bool validName(const std::string& name) {
    if (name.empty() || name.size() > 127 || name.find_first_not_of(' ') == std::string::npos) return false;
    // Reject controls, overlong UTF-8, surrogates and truncated sequences.
    for (size_t i = 0; i < name.size();) {
        uint32_t a = uint8_t(name[i++]);
        if (a < 0x20 || a == 0x7f) return false;
        if (a < 0x80) continue;
        if (a < 0xc2 || a > 0xf4) return false;
        unsigned n = a < 0xe0 ? 1 : a < 0xf0 ? 2 : 3;
        if (name.size() - i < n) return false;
        uint32_t scalar = a & (0x3fu >> n);
        for (unsigned j = 0; j < n; ++j) {
            uint32_t b = uint8_t(name[i++]);
            if ((b & 0xc0) != 0x80) return false;
            scalar = (scalar << 6) | (b & 0x3f);
        }
        if (scalar < 0xa0 || (n == 2 && scalar < 0x800) || (n == 3 && scalar < 0x10000) ||
            scalar > 0x10ffff || (scalar >= 0xd800 && scalar <= 0xdfff)) return false;
    }
    return true;
}

bool validList(const PGMapList& list, bool color, size_t corners) {
    if (list.maps.empty()) return color && !list.active && !list.render;
    if (!list.find(list.active) || !list.find(list.render)) return false;
    for (const auto& m : list.maps) {
        if (m.id >= list.next || !validName(m.name)) return false;
        for (const auto& o : list.maps) {
            if (&m != &o && (m.id == o.id || m.name == o.name)) return false;
        }
        if (color) {
            if (!m.data || m.data->color.size() != corners) return false;
        } else if (m.id != list.active) {
            if (!m.data || m.data->uv.size() != corners || m.data->flags.size() != corners) return false;
        } else if (m.data) return false;
    }
    return true;
}

const PGMapList& maps(PGMeshRef mesh, bool color) {
    static const PGMeshLayers defaults;
    const auto& layers = mesh->layers ? *mesh->layers : defaults;
    return color ? layers.color : layers.uv;
}

std::shared_ptr<PGMapSample> capture(const PGMeshOpaque& mesh) {
    auto sample = std::make_shared<PGMapSample>();
    sample->uv.reserve(mesh.corners.size());
    sample->flags.reserve(mesh.corners.size());
    for (const auto& c : mesh.corners) {
        sample->uv.push_back(c.uv);
        sample->flags.push_back(uint8_t(c.flags & kPGMapFlags));
    }
    return sample;
}

void activate(PGMeshOpaque& mesh, PGMapList& list, uint32_t id, bool color) {
    if (!color && list.active != id) {
        list.find(list.active)->data = capture(mesh);
        auto& target = list.find(id)->data;
        for (size_t i = 0; i < mesh.corners.size(); ++i) {
            auto& c = mesh.corners[i];
            c.uv = target->uv[i];
            c.flags = (c.flags & ~kPGMapFlags) | target->flags[i];
        }
        target.reset();
    }
    list.active = id;
}
} // namespace

bool PGMeshLayers::valid(size_t corners) const {
    return withinBudget(corners) && validList(uv, false, corners) && validList(color, true, corners);
}

bool pg_mesh_has_custom_layers(PGMeshRef mesh) { return mesh && mesh->layers; }

size_t pg_mesh_layer_count(PGMeshRef mesh, bool color) {
    return mesh ? maps(mesh, color).maps.size() : 0;
}

bool pg_mesh_layer_info(PGMeshRef mesh, bool color, size_t index, PGLayerInfo* out) {
    if (!mesh || !out) return false;
    const auto& list = maps(mesh, color);
    if (index >= list.maps.size()) return false;
    const auto& layer = list.maps[index];
    *out = {layer.id, layer.name.c_str(), list.active == layer.id, list.render == layer.id};
    return true;
}

const PGVec2f* pg_mesh_inactive_uv_layer(PGMeshRef mesh, uint32_t id) {
    const auto* map = mesh ? maps(mesh, false).find(id) : nullptr;
    return map && map->data ? map->data->uv.data() : nullptr;
}

const PGVec4f* pg_mesh_color_layer(PGMeshRef mesh, uint32_t id) {
    const auto* map = mesh ? maps(mesh, true).find(id) : nullptr;
    return map && map->data ? map->data->color.data() : nullptr;
}

PGStatus pg_mesh_edit_layer(PGMeshRef mesh, bool color, PGLayerAction action, uint32_t id,
                            size_t destination, const char* name, const PGVec2f* uv, const PGVec4f* rgba,
                            size_t count, PGMeshRef* outMesh) {
    if (!outMesh) return PG_ERR_INVALID_ARGUMENT;
    *outMesh = nullptr;
    if (!mesh || mesh->readOnlyPreview || (color ? uv != nullptr : rgba != nullptr)) return PG_ERR_INVALID_ARGUMENT;
    const size_t n = mesh->corners.size();
    if ((uv || rgba) ? count != n : count != 0) return PG_ERR_INVALID_ARGUMENT;
    if ((action == PG_LAYER_ADD || action == PG_LAYER_RENAME) && (!name || strnlen(name,128) == 128))
        return PG_ERR_INVALID_ARGUMENT;
    try {
        auto layers = mesh->layers ? std::make_shared<PGMeshLayers>(*mesh->layers) : std::make_shared<PGMeshLayers>();
        auto& list = color ? layers->color : layers->uv;
        if (action == PG_LAYER_ADD) {
            if (list.next == UINT32_MAX || list.maps.size() >= kPGMaxLayerCount) return PG_ERR_LIMIT_EXCEEDED;
            id = list.next++;
            list.maps.push_back({id, name, nullptr});
            if (list.maps.size() == 1) list.active = list.render = id;
            if (!layers->withinBudget(n)) return PG_ERR_LIMIT_EXCEEDED;
        }
        auto* map = list.find(id);
        if (!map) return PG_ERR_INVALID_ARGUMENT;
        std::unique_ptr<PGMeshOpaque> candidate(pg_mesh_clone(mesh));
        if (!candidate) return PG_ERR_OUT_OF_MEMORY;
        switch (action) {
        case PG_LAYER_ADD:
        case PG_LAYER_REPLACE: {
            if (n && !uv && !rgba && action == PG_LAYER_REPLACE) return PG_ERR_INVALID_ARGUMENT;
            if (color) {
                auto data = std::make_shared<PGMapSample>();
                data->color.resize(n, {1,1,1,1});
                for (size_t i = 0; rgba && i < n; ++i) {
                    const auto& v = rgba[i];
                    if (!std::isfinite(v.x) || !std::isfinite(v.y) || !std::isfinite(v.z) || !std::isfinite(v.w))
                        return PG_ERR_NONFINITE;
                    data->color[i] = v;
                }
                map->data = std::move(data);
            } else if (!uv && action == PG_LAYER_ADD) {
                map->data = capture(*mesh);
            } else {
                std::shared_ptr<PGMapSample> data;
                if (id != list.active) {
                    data = std::make_shared<PGMapSample>();
                    data->uv.resize(n);
                    data->flags.resize(n);
                }
                for (size_t i = 0; i < n; ++i) {
                    if (!pg::isFinite(uv[i])) return PG_ERR_NONFINITE;
                    if (data) {
                        data->uv[i] = uv[i];
                        data->flags[i] = map->data ? map->data->flags[i] & PG_CORNER_UV_PINNED : 0;
                    } else {
                        candidate->corners[i].uv = uv[i];
                        candidate->corners[i].flags &= ~PG_CORNER_UNMAPPED_UV;
                    }
                }
                map->data = std::move(data);
            }
            break;
        }
        case PG_LAYER_EDIT: activate(*candidate, list, id, color); break;
        case PG_LAYER_RENDER: list.render = id; break;
        case PG_LAYER_RENAME: map->name = name; break;
        case PG_LAYER_MOVE: {
            if (destination >= list.maps.size()) return PG_ERR_INVALID_ARGUMENT;
            PGMeshLayer value = std::move(*map);
            list.maps.erase(list.maps.begin() + (map-list.maps.data()));
            list.maps.insert(list.maps.begin() + destination, std::move(value));
            break;
        }
        case PG_LAYER_DELETE: {
            if (!color && list.maps.size() == 1) return PG_ERR_INVALID_ARGUMENT;
            if (list.maps.size() > 1 && list.active == id) {
                const auto other = list.maps[list.maps.front().id == id ? 1 : 0].id;
                activate(*candidate, list, other, color);
            }
            list.maps.erase(list.maps.begin() + (map-list.maps.data()));
            if (list.maps.empty()) list.active = 0;
            if (list.render == id) list.render = list.active;
            break;
        }
        default: return PG_ERR_INVALID_ARGUMENT;
        }
        if (!layers->valid(n)) return PG_ERR_INVALID_ARGUMENT;
        candidate->layers = std::move(layers);
        *outMesh = candidate.release();
        return PG_OK;
    } catch (const std::bad_alloc&) { return PG_ERR_OUT_OF_MEMORY; }
      catch (...) { return PG_ERR_INVALID_ARGUMENT; }
}

// The source loop, not the geometric vertex, identifies samples at a seam.
// A subdivision emits a quad per input loop in [old,next,center,prev] order.
void pg::transferMapLayers(const PGMeshOpaque& src, PGMeshOpaque& dst, std::span<const uint32_t> source, bool subdivision) {
    if (!src.layers) return;
    const size_t n = dst.corners.size();
    if (!src.layers->withinBudget(n)) throw std::length_error("Layer memory budget exceeded");
    if ((subdivision ? src.corners.size() * 4 : source.size()) != n)
        throw std::invalid_argument("Corner remapping does not cover all mesh layers");
    auto layers = std::make_shared<PGMeshLayers>(*src.layers);
    for (auto* list : {&layers->uv, &layers->color}) {
        for (auto& map : list->maps) {
            if (!map.data) continue;
            const bool color = list == &layers->color;
            const auto& input = *map.data;
            auto output = std::make_shared<PGMapSample>();
            if (color) output->color.resize(n);
            else {
                output->uv.resize(n);
                output->flags.resize(n);
            }
            auto copy = [&](size_t to, size_t from) {
                if (color) output->color[to] = input.color[from];
                else {
                    output->uv[to] = input.uv[from];
                    output->flags[to] = input.flags[from];
                }
            };
            if (!subdivision) {
                for (size_t i = 0; i < n; ++i) {
                    // A new bridge corner has no corresponding source sample.
                    if (source[i] != kInvalidIdx) copy(i, source[i]);
                    else if (color) output->color[i] = {1, 1, 1, 1};
                    else output->uv[i] = dst.corners[i].uv;
                }
            } else {
                for (const auto& face : src.faces) {
                    double x = 0, y = 0, z = 0, w = 0;
                    uint8_t flags = 0;
                    for (uint32_t k = 0; k < face.cornerCount; ++k) {
                        const size_t i = face.cornerStart + k;
                        const size_t next = src.cornerNext[i];
                        copy(4*i, i);
                        if (color) {
                            const auto& c = input.color[i];
                            const auto& b = input.color[next];
                            x += c.x; y += c.y; z += c.z; w += c.w;
                            output->color[4*i+1] = output->color[4*next+3] = {
                                0.5f*c.x + 0.5f*b.x, 0.5f*c.y + 0.5f*b.y,
                                0.5f*c.z + 0.5f*b.z, 0.5f*c.w + 0.5f*b.w};
                        } else {
                            const auto& c = input.uv[i];
                            x += c.x; y += c.y;
                            flags |= input.flags[i];
                            output->uv[4*i+1] = output->uv[4*next+3] = lerpUV(c, input.uv[next], 0.5);
                            output->flags[4*i+1] = output->flags[4*next+3] =
                                (input.flags[i] | input.flags[next]) & PG_CORNER_UNMAPPED_UV;
                        }
                    }
                    const double r = 1.0 / face.cornerCount;
                    for (uint32_t k = 0; k < face.cornerCount; ++k) {
                        const size_t i = 4 * (face.cornerStart + k) + 2;
                        if (color) output->color[i] = {float(x*r), float(y*r), float(z*r), float(w*r)};
                        else {
                            output->uv[i] = {float(x*r), float(y*r)};
                            output->flags[i] = flags & PG_CORNER_UNMAPPED_UV;
                        }
                    }
                }
            }
            map.data = std::move(output);
        }
    }
    dst.layers = std::move(layers);
}
