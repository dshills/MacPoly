// Match loose.py on a polygon cage with extra vertices and explicit wires.
// The public mesh constructor takes face loops, so the wire fixture uses
// internal access before publishing and validating its topology.
#include "pg_mesh_internal.hpp"
#include <iostream>
#include <stdexcept>

static void require(bool ok) {
    if (!ok) throw std::runtime_error("Loose geometry deletion mismatch");
}

int main() {
    const PGVec3d points[] = {{0,0,0},{1,0,0},{0,1,0},{2,0,0},{3,0,0},{3,1,0},{2,1,0},{4,0,0},{4,1,0},
                             {6,0,0},{7,0,0},{8,0,0},{9,0,0}};
    const uint32_t counts[] = {3,4,4}, corners[] = {0,1,2,3,4,5,6,4,7,8,5};
    std::cout << "{";
    for (auto domain : {PG_DOMAIN_EDGE, PG_DOMAIN_FACE, PG_DOMAIN_VERTEX}) {
        PGMeshRef source{}, out{};
        bool wire = domain == PG_DOMAIN_EDGE;
        require(pg_mesh_build_from_raw(nullptr,points,wire ? 13 : 11,counts,3,corners,11,
                                       nullptr,nullptr,nullptr,false,&source,nullptr) == PG_OK);
        if (wire) {
            for (int i : {9,11})
                source->edges.push_back({source->allocID(),source->vertices[i].id,source->vertices[i+1].id,PG_EDGE_SEAM});
            source->validated.store(false);
            source->rebuildTopology();
            require(pg_mesh_validate(source,nullptr) == PG_OK);
        }
        PGIDList loose{};
        require(pg_mesh_select_topology(source,domain,PG_QUERY_LOOSE,0,&loose) == PG_OK);
        require(loose.count == (domain == PG_DOMAIN_FACE ? 1 : 2));
        const uint64_t id = loose.ids[0];
        PGRemapTable remap{};
        require(pg_mesh_delete_elements(source,domain,&id,1,&out,&remap,nullptr) == PG_OK);
        require(pg_mesh_validate(out,nullptr) == PG_OK);
        if (wire) {
            require(out->edges.back().id == loose.ids[1] && out->edges.back().flags == PG_EDGE_SEAM);
            require(source->edges.size() == 12);
        }
        const char* key = wire ? "EDGE" : domain == PG_DOMAIN_FACE ? "FACE" : "VERT";
        std::cout << (wire ? "" : ", ") << "\"" << key << "\": [" << out->vertices.size() << ", "
                  << out->edges.size() << ", " << out->faces.size() << "]";
        pg_id_list_free(&loose);
        pg_remap_table_free(&remap);
        pg_mesh_release(out);
        pg_mesh_release(source);
    }
    std::cout << "}\n";
}
