#pragma once
#include <vector_types.h>
#include <optix.h>
namespace mp {
struct Mesh { const float3 *positions, *normals; const float2 *uvs; const uint3 *indices; unsigned open; };
struct Material { float3 color; const uchar4 *pixels; unsigned width, height; };
struct Instance { unsigned mesh, material; int parity; };
struct Lamp { float3 position, color; float intensity; };
struct Params {
    OptixTraversableHandle world;
    const Mesh *meshes;
    const Material *materials;
    const Instance *instances;
    const Lamp *lights;
    const float4 *dome; // 256 x 128 top-down
    float4 *film;
    const float* linear;
    const unsigned char* uniformTiles; // optional, one byte per 16x16 tile
    float invVP[16]; // column-major inverse of projection * camera-relative view
    float3 eye, environment; // eye at zero, geometry and lights camera-relative
    float nearClip, farClip;
    unsigned width, height, lightCount, transparent, bounces, sampleStart, sampleCount;
    unsigned mode; // 0 beauty, 1 unlit center sample, 2 (instance+1,primitive+1,u,v), 3 normal.xyz+hit
};
}
