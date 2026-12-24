#pragma once
#include "pg_synth.hpp"
#include <string>

namespace pg::synth {

struct Result {
    int n;
    std::vector<Point> points;
};

/// How a pattern goes on beyond its own square without a visible repeat.
struct Placement {
    enum Way { tile, blend, lanes, courses } way = tile;
    int count = 0;   // lanes across, or courses of bricks up
    int along = 0;   // bricks in a course
};

struct Kind {
    const char* id;
    float size;                         // meters across the square
    std::function<Result(int)> make;
    Placement placement;
};

inline Result paint(int n, const std::function<Point(float, float, int, int)>& at) {
    Result r{n, std::vector<Point>(size_t(n) * n)};
    rows(n, [&](int y) { for (int x = 0; x < n; x++) r.points[size_t(y) * n + x] = at((x + 0.5f) / n, (y + 0.5f) / n, x, y); });
    return r;
}

void addWood(std::vector<Kind>&);
void addStone(std::vector<Kind>&);
void addMetal(std::vector<Kind>&);
void addFabric(std::vector<Kind>&);

const std::vector<Kind>& kinds();

} // namespace pg::synth
