// Q07/Q08. Build this executable against the actual kernel with ASan and UBSan.
// Internal access is confined to the certification bit and deliberate malformed test inputs.
#include "pg_mesh_internal.hpp"
#include <array>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>

namespace {
using Mesh = std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)>;
void check(bool ok, const char* reason) {
    if (!ok) throw std::runtime_error(reason);
}
Mesh take(PGStatus status, PGMeshRef ref) {
    Mesh mesh(ref, pg_mesh_release);
    if (status != PG_OK || !mesh) throw std::runtime_error("kernel status " + std::to_string(status));
    return mesh;
}

struct Strip {
    PGVec3d vertices[6];
    PGVec2f uv[8];
    uint32_t flags;
    Mesh make(bool splitNormals = false) const {
        const uint32_t counts[] = {4,4}, indices[] = {0,1,4,3,1,2,5,4}, materials[] = {0,1};
        PGVec3f normals[8];
        for (auto& n : normals) n = {.6f,0,.8f};
        PGMeshRef raw{};
        auto status = pg_mesh_build_from_raw(nullptr, vertices, 6, counts, 2, indices, 8, uv,
                                             splitNormals ? normals : nullptr, materials, false, &raw, nullptr);
        auto source = take(status, raw);
        const auto edge = pg_mesh_corners(source.get())[1].edgeID;
        raw = nullptr;
        status = pg_mesh_set_edge_flags(source.get(), &edge, 1, flags, 0, &raw, nullptr);
        auto marked = take(status, raw);
        check(pg_mesh_validate(marked.get(), nullptr) == PG_OK, "fixture failed full validation");
        return marked;
    }
};

using Digest = std::array<uint8_t,32>;
Digest digest(PGMeshRef mesh) {
    Digest bytes{};
    pg_mesh_compute_hash(mesh, bytes.data());
    return bytes;
}

void inspect(PGMeshRef m) {
    check(m->validated.load(), "publication did not certify result");
    const auto old = digest(m);
    check(pg_mesh_validate(m, nullptr) == PG_OK, "published result fails full validation");
    check(old == digest(m), "validation altered mesh");
    // Decode builds an independent editable topology, exercising the untrusted-input boundary.
    PGByteBuffer encoded{};
    check(pg_mesh_encode_mpmesh(m, &encoded, nullptr) == PG_OK, "encoding failed");
    PGMeshRef restored{};
    auto status = pg_mesh_decode_mpmesh(encoded.data, encoded.size, false, &restored, nullptr);
    pg_byte_buffer_free(&encoded);
    auto editable = take(status, restored);
    check(!pg_mesh_is_read_only_preview(editable.get()) && old == digest(editable.get()),
          "editable round trip changed identity or attributes");
    // Read every published record through ID lookup instead of trusting derived topology.
    const auto *v = pg_mesh_vertices(m);
    const auto *e = pg_mesh_edges(m);
    const auto *f = pg_mesh_faces(m);
    const auto *c = pg_mesh_corners(m);
    for (size_t i = 0; i < pg_mesh_vertex_count(m); ++i) {
        PGVertexRecord read{};
        check(pg_mesh_find_vertex(m, v[i].id, &read) && read.id == v[i].id &&
              read.position.x == v[i].position.x && read.position.y == v[i].position.y &&
              read.position.z == v[i].position.z, "vertex lookup mismatch");
    }
    for (size_t i = 0; i < pg_mesh_edge_count(m); ++i) {
        PGEdgeRecord read{};
        check(pg_mesh_find_edge(m, e[i].id, &read) && read.id == e[i].id && read.v0 == e[i].v0 &&
              read.v1 == e[i].v1 && read.flags == e[i].flags, "edge lookup mismatch");
    }
    for (size_t i = 0; i < pg_mesh_face_count(m); ++i) {
        PGFaceRecord read{};
        check(pg_mesh_find_face(m, f[i].id, &read) && read.id == f[i].id &&
              read.cornerStart == f[i].cornerStart && read.cornerCount == f[i].cornerCount &&
              read.materialSlot == f[i].materialSlot, "face lookup mismatch");
        for (size_t k = 0; k < read.cornerCount; ++k) {
            const auto& a = c[read.cornerStart+k];
            const auto& b = c[read.cornerStart+(k+1)%read.cornerCount];
            PGEdgeRecord edge{};
            check(pg_mesh_find_edge(m, a.edgeID, &edge) &&
                  ((a.vertexID == edge.v0 && b.vertexID == edge.v1) ||
                   (a.vertexID == edge.v1 && b.vertexID == edge.v0)), "corner references wrong outgoing edge");
        }
    }
}

void emitMesh(PGMeshRef m) {
    inspect(m);
    std::unordered_map<uint64_t,size_t> vertex;
    std::cout << "{\"vertices\":[";
    for (size_t i = 0; i < pg_mesh_vertex_count(m); ++i) {
        const auto& v = pg_mesh_vertices(m)[i];
        vertex[v.id] = i;
        std::cout << (i ? ",[" : "[") << v.position.x << ',' << v.position.y << ',' << v.position.z << ']';
    }
    std::cout << "],\"edges\":[";
    for (size_t i = 0; i < pg_mesh_edge_count(m); ++i) {
        const auto& e = pg_mesh_edges(m)[i];
        std::cout << (i ? ",[" : "[") << vertex.at(e.v0) << ',' << vertex.at(e.v1) << ',' << e.flags << ']';
    }
    std::cout << "],\"faces\":[";
    for (size_t i = 0; i < pg_mesh_face_count(m); ++i) {
        const auto& f = pg_mesh_faces(m)[i];
        const auto normal = pg_mesh_face_normal(m,f.id);
        std::cout << (i ? ",[" : "[") << f.materialSlot << ",[" << normal.x << ',' << normal.y << ',' << normal.z << "],[";
        for (size_t k = 0; k < f.cornerCount; ++k) {
            const auto& c = pg_mesh_corners(m)[f.cornerStart+k];
            std::cout << (k ? ",[" : "[") << vertex.at(c.vertexID) << ',' << c.uv.x << ',' << c.uv.y << ']';
        }
        std::cout << "]]";
    }
    std::cout << "]}\n";
}

void external() {
    std::cout << std::setprecision(17);
    std::string op;
    while (std::cin >> op) {
        Strip strip{};
        int n;
        PGVec3d offset{}, rotation{}, scale{};
        std::cin >> n >> strip.flags;
        for (auto& v : strip.vertices) std::cin >> v.x >> v.y >> v.z;
        for (auto& uv : strip.uv) std::cin >> uv.x >> uv.y;
        for (auto p : {&offset,&rotation,&scale}) std::cin >> p->x >> p->y >> p->z;
        check(std::cin.good(), "invalid recipe");
        auto mesh = strip.make();
        const auto before = digest(mesh.get());
        PGMeshRef output{};
        PGStatus status;
        if (op == "mirror" || op == "bisect") {
            status = pg_modifier_mirror(mesh.get(), PG_AXIS_X, op == "bisect", 1e-6,
                                        op == "bisect", 100000, &output, nullptr);
        } else if (op == "array") {
            status = pg_modifier_array(mesh.get(), n, offset, rotation, scale, 100000, &output, nullptr);
        } else if (op == "subdivide") {
            status = pg_modifier_subdivide(mesh.get(), n, true, 100000, &output, nullptr);
        } else throw std::runtime_error("unknown operation");
        auto result = take(status, output);
        check(before == digest(mesh.get()), "modifier changed the source");
        emitMesh(result.get());
    }
}

// Independent strip oracle. Match vertices by coordinates and faces by oriented
// cycles rather than assuming native ID or corner ordering.
void verifyCopies(const Strip& strip, PGMeshRef result, unsigned copies, bool mirror,
                  PGVec3d scale, PGVec3d offset) {
    inspect(result);
    check(pg_mesh_vertex_count(result) == 6*copies && pg_mesh_edge_count(result) == 7*copies &&
          pg_mesh_face_count(result) == 2*copies && pg_mesh_corner_count(result) == 8*copies,
          "replica domain cardinality");
    std::unordered_map<uint64_t,size_t> map;
    std::vector<bool> used(6*copies);
    const bool affine = copies == 1;
    for (size_t i=0; i<6*copies; ++i) {
        const auto& v = pg_mesh_vertices(result)[i];
        size_t match = 6*copies;
        for (size_t j=0; j<6*copies; ++j) {
            const auto& p = strip.vertices[j%6];
            const int block = int(j/6);
            const double x = affine ? scale.x*p.x+offset.x : mirror && block ? -p.x : p.x+offset.x*block;
            const double y = affine ? scale.y*p.y+offset.y : p.y;
            const double z = affine ? scale.z*p.z+offset.z : p.z;
            if (std::abs(v.position.x-x)<1e-8 && std::abs(v.position.y-y)<1e-8 && std::abs(v.position.z-z)<1e-8) {
                match = j;
                break;
            }
        }
        check(match < used.size() && !used[match], "non-bijective replica coordinates");
        used[match]=true;
        map[v.id]=match;
    }
    for (size_t i=0; i<7*copies; ++i) {
        const auto& edge = pg_mesh_edges(result)[i];
        const auto a = map.at(edge.v0), b = map.at(edge.v1);
        const bool seam = (a%6==1 && b%6==4) || (a%6==4 && b%6==1);
        check(a/6 == b/6 && edge.flags == (seam ? strip.flags : 0), "edge flags or cross-copy edge");
    }
    const uint32_t ring[] = {0,1,4,3,1,2,5,4};
    for (size_t i=0; i<2*copies; ++i) {
        const auto& f = pg_mesh_faces(result)[i];
        const auto* corners = pg_mesh_corners(result) + f.cornerStart;
        const auto block = map.at(corners[0].vertexID)/6;
        const int start = int(f.materialSlot)*4;
        check(f.materialSlot < 2 && f.cornerCount == 4, "wrong slot or face degree");
        const double sx = affine ? scale.x : mirror && block ? -1 : 1;
        const int step = sx < 0 ? -1 : 1;
        int r = 0;
        while (r < 4 && ring[start+r] != map.at(corners[0].vertexID)%6) ++r;
        check(r < 4, "face assigned wrong slot");
        for (int k=0; k<4; ++k) {
            const auto& corner = corners[k];
            const int src = start + (r+step*k+4)%4;
            check(map.at(corner.vertexID) == block*6 + ring[src], "orientation or corner cycle");
            check(corner.uv.x == strip.uv[src].x && corner.uv.y == strip.uv[src].y, "corner UV detached");
            const double x = 0.6/sx, z = 0.8/(affine ? scale.z : 1), length = std::hypot(x,z);
            check((corner.flags & PG_CORNER_HAS_SPLIT_NORMAL) &&
                  std::abs(corner.splitNormal.x - x/length) < 1e-5 &&
                  std::abs(corner.splitNormal.y) < 1e-5 &&
                  std::abs(corner.splitNormal.z - z/length) < 1e-5, "inverse-transpose normal");
        }
    }
}

void corpus(uint64_t seed, size_t count) {
    std::mt19937_64 rng(seed);
    size_t valid = 0, rejected = 0, corrupt = 0;
    for (size_t n=0; n<count; ++n) {
        const unsigned op = (n % 16);
        try {
            auto number = [&]() { return double(rng()%1024)/1024; };
            Strip strip{};
            const auto dx = .5 + number(), dy = .5 + number(), x = .5 + number();
            const auto slope = number()-.5;
            for (size_t j=0; j<6; ++j)
                strip.vertices[j] = {x+dx*(j%3),dy*(j/3),j%3==1 ? slope : 0};
            for (auto& uv : strip.uv) uv = {float(number()), float(number())};
            strip.flags = uint32_t(rng()%4);
            auto source = strip.make(true);
            auto in = source.get();
            const auto before = digest(in);
            const PGVec3d scale{(op%2 ? -1 : 1)*(.5+number()), .5+number(), .5+number()};
            const PGVec3d offset{4+number(),0,0};
            PGMeshRef raw{};
            if (op < 8) {
                PGStatus status;
                unsigned copies = 1;
                if (op < 2) {
                    PGMat4d transform{{scale.x,0,0,0, 0,scale.y,0,0, 0,0,scale.z,0,
                                       offset.x,offset.y,offset.z,1}};
                    status = pg_mesh_apply_transform(in, transform, &raw, nullptr);
                } else if (op < 4) {
                    copies = 2;
                    status = pg_modifier_mirror(in, PG_AXIS_X, false, 0, false, 8, &raw, nullptr);
                } else if (op < 7) {
                    copies = unsigned(2+rng()%4);
                    status = pg_modifier_array(in, copies, offset, {}, {1,1,1}, copies*4, &raw, nullptr);
                } else {
                    status = pg_modifier_subdivide(in, 1, true, 16, &raw, nullptr);
                }
                auto output = take(status, raw);
                if (op < 7) verifyCopies(strip, output.get(), copies, op == 2 || op == 3, scale, offset);
                else inspect(output.get());
                ++valid;
            } else if (op < 12) {
                PGStatus status;
                if (op == 8) status = pg_modifier_array(in, 4, offset, {}, {1,1,1}, 15, &raw, nullptr);
                else if (op == 9) status = pg_modifier_array(in, UINT32_MAX, offset, {}, {1,1,1}, UINT64_MAX, &raw, nullptr);
                else if (op == 10) status = pg_modifier_subdivide(in, UINT32_MAX, false, UINT64_MAX, &raw, nullptr);
                else status = pg_modifier_array(in, 2, {1e15,0,0}, {}, {1,1,1}, 8, &raw, nullptr);
                check(status != PG_OK && !raw, "overflow, tolerance or limit rejection missing");
                ++rejected;
            } else {
                auto broken = Mesh(pg_mesh_clone(in),pg_mesh_release);
                check(bool(broken), "clone failed");
                broken->validated = false;
                switch (rng()%11) {
                    case 0: broken->faces[0].cornerCount = UINT32_MAX; break;
                    case 1: broken->faces[0].cornerStart = UINT32_MAX; break;
                    case 2: broken->edges[0].id = broken->faces[0].id; break;
                    case 3: broken->corners[1].id = broken->corners[2].id; break;
                    case 4: broken->vertices[0].id = 0; break;
                    case 5: broken->corners[0].uv.x = NAN; break;
                    case 6: broken->corners[3].splitNormal = {}; break;
                    case 7: broken->corners[2].edgeID = UINT64_MAX; break;
                    case 8: broken->edges[0].v0 = UINT64_MAX; break;
                    case 9: broken->vertices[2].position.z = INFINITY; break;
                    default: broken->faces[1].cornerStart = broken->faces[0].cornerStart;
                }
                auto reference = Mesh(pg_mesh_clone(broken.get()),pg_mesh_release);
                const auto expected = pg_mesh_validate(reference.get(), nullptr);
                check(expected != PG_OK && !reference->validated.load(), "full validator accepted corruption");
                const auto actual = pg_modifier_array(broken.get(), 2, offset, {}, {1,1,1}, UINT64_MAX, &raw, nullptr);
                check(actual == expected && !raw && !broken->validated.load(), "differential rejection mismatch");
                ++corrupt;
            }
            check(before == digest(in), "input changed during evaluation");
        } catch (const std::exception& e) {
            std::cerr << "seed " << seed << " iteration " << n << " operation " << op << ": ";
            throw;
        }
    }
    std::cout << "{\"seed\":" << seed << ",\"operations\":" << count << ",\"checkedOutputs\":" << valid
              << ",\"rejected\":" << rejected << ",\"corruptInputs\":" << corrupt << "}\n";
}
} // namespace

int main(int argc, char** argv) {
    try {
        if (argc == 1) external();
        else if (argc == 3) corpus(std::stoull(argv[1]), std::stoull(argv[2]));
        else throw std::runtime_error("expected [seed operationCount]");
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
