#include "poly_geometry.h"
#include <algorithm>
#include <cstring>

// One baked frame: a bit for every brick of 8 x 8 x 8 cells, lowest bit first, then the bricks that are not empty.
// Bricks and cells run along x first, then y, then z. Cells of a brick that lie outside the volume are zero.
// A cell is a half-float density in the low 16 bits, then an 8-bit temperature and an 8-bit flame.

namespace {
constexpr int side = 8, brickCells = side*side*side;
constexpr size_t brickBytes = brickCells*4;

struct Layout {
    int nx, ny, nz, bx, by, bz;
    size_t bricks, mask;
    Layout(int x, int y, int z) : nx(x), ny(y), nz(z), bx((x+7)/8), by((y+7)/8), bz((z+7)/8),
        bricks(size_t(bx)*by*bz), mask((bricks+7)/8) {}
    template<class Visit> bool each(Visit visit) const {
        size_t brick = 0;
        for (int z=0; z<bz; ++z) for (int y=0; y<by; ++y) for (int x=0; x<bx; ++x, ++brick)
            if (!visit(brick, x*side, y*side, z*side)) return false;
        return true;
    }
};

bool validSize(int x, int y, int z) {
    return x>0 && y>0 && z>0 && x<=1024 && y<=1024 && z<=1024;
}

// Not negative, not infinite and not NaN.
bool validCells(const uint32_t* cells, size_t count) {
    uint32_t bad = 0;
    for (size_t i=0; i<count; ++i) bad |= uint32_t((cells[i] & 0xFFFFu) >= 0x7C00u);
    return !bad;
}
}

PGStatus pg_volume_pack(const void* cells, int32_t nx, int32_t ny, int32_t nz, void* out, size_t capacity, size_t* size) {
    if (!cells || !out || !size || !validSize(nx,ny,nz)) return PG_ERR_INVALID_ARGUMENT;
    const Layout g(nx,ny,nz);
    if (capacity < g.mask) return PG_ERR_LIMIT_EXCEEDED;
    auto* source = static_cast<const uint8_t*>(cells);
    auto* target = static_cast<uint8_t*>(out);
    std::memset(target, 0, g.mask);
    size_t used = g.mask;
    PGStatus status = PG_OK;
    g.each([&](size_t brick, int x0, int y0, int z0) {
        uint32_t block[brickCells] = {};
        const int w = std::min(side,nx-x0), h = std::min(side,ny-y0), d = std::min(side,nz-z0);
        for (int z=0; z<d; ++z) for (int y=0; y<h; ++y)
            std::memcpy(block + (z*side+y)*side, source + ((size_t(z0+z)*ny + y0+y)*nx + x0)*4, size_t(w)*4);
        uint32_t any = 0;
        for (uint32_t cell : block) any |= cell;
        if (!any) return true;
        if (!validCells(block,brickCells)) { status = PG_ERR_NONFINITE; return false; }
        if (capacity - used < brickBytes) { status = PG_ERR_LIMIT_EXCEEDED; return false; }
        target[brick/8] |= uint8_t(1u << (brick%8));
        std::memcpy(target+used, block, brickBytes);
        used += brickBytes;
        return true;
    });
    if (status == PG_OK) *size = used;
    return status;
}

PGStatus pg_volume_check(const void* frame, size_t size, int32_t nx, int32_t ny, int32_t nz) {
    if (!frame || !validSize(nx,ny,nz)) return PG_ERR_INVALID_ARGUMENT;
    const Layout g(nx,ny,nz);
    if (size < g.mask) return PG_ERR_MALFORMED_BINARY;
    auto* source = static_cast<const uint8_t*>(frame);
    size_t full = 0;
    for (size_t i=0; i<g.mask; ++i) full += size_t(__builtin_popcount(source[i]));
    if (g.bricks%8 && source[g.mask-1] >> (g.bricks%8)) return PG_ERR_MALFORMED_BINARY;
    if (size != g.mask + full*brickBytes) return PG_ERR_MALFORMED_BINARY;
    uint32_t block[brickCells];
    for (size_t i=0; i<full; ++i) {
        std::memcpy(block, source+g.mask+i*brickBytes, brickBytes);
        if (!validCells(block,brickCells)) return PG_ERR_NONFINITE;
    }
    return PG_OK;
}

PGStatus pg_volume_unpack(const void* frame, size_t size, int32_t nx, int32_t ny, int32_t nz, void* cells) {
    if (!frame || !cells || !validSize(nx,ny,nz)) return PG_ERR_INVALID_ARGUMENT;
    const Layout g(nx,ny,nz);
    if (size < g.mask) return PG_ERR_MALFORMED_BINARY;
    auto* source = static_cast<const uint8_t*>(frame);
    auto* target = static_cast<uint8_t*>(cells);
    size_t used = g.mask;
    const bool complete = g.each([&](size_t brick, int x0, int y0, int z0) {
        const bool full = source[brick/8] >> (brick%8) & 1;
        if (full && size - used < brickBytes) return false;
        const int w = std::min(side,nx-x0), h = std::min(side,ny-y0), d = std::min(side,nz-z0);
        for (int z=0; z<d; ++z) for (int y=0; y<h; ++y) {
            uint8_t* row = target + ((size_t(z0+z)*ny + y0+y)*nx + x0)*4;
            if (full) std::memcpy(row, source + used + size_t((z*side+y)*side)*4, size_t(w)*4);
            else std::memset(row, 0, size_t(w)*4);
        }
        if (full) used += brickBytes;
        return true;
    });
    return complete ? PG_OK : PG_ERR_MALFORMED_BINARY;
}
