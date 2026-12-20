#include "poly_geometry.h"
#include <algorithm>
#include <cmath>
#include <vector>

namespace {
using Cell = PGFluidCell;
using Step = PGFluidStep;

bool valid(const Cell& c) {
    return std::isfinite(c.vx) && std::isfinite(c.vy) && std::isfinite(c.vz)
        && std::isfinite(c.density) && c.density >= 0 && std::isfinite(c.heat)
        && std::isfinite(c.fuel) && std::isfinite(c.flame);
}

bool inside(int x, int y, int z, const float* sphere) {
    const float dx = x + .5f - sphere[0], dy = y + .5f - sphere[1], dz = z + .5f - sphere[2];
    return dx*dx + dy*dy + dz*dz < sphere[3]*sphere[3];
}

Cell mix(const Cell& a, const Cell& b, float t) {
    auto l = [t](float x, float y) { return x + t*(y-x); };
    return {l(a.vx,b.vx), l(a.vy,b.vy), l(a.vz,b.vz), l(a.density,b.density),
            l(a.heat,b.heat),l(a.fuel,b.fuel),l(a.flame,b.flame)};
}

Cell sample(const Cell* cells, int n, float x, float y, float z) {
    auto offset = [n](float& v) {
        v = std::clamp(v, 0.f, float(n-1));
        const int i = std::min(int(v), n-2);
        v -= float(i);
        return i;
    };
    const int base = offset(x) + n*offset(y) + n*n*offset(z);
    auto row = [&](int i) { return mix(cells[i],cells[i+1],x); };
    auto layer = [&](int i) { return mix(row(i),row(i+n),y); };
    return mix(layer(base),layer(base+n*n),z);
}

float divergence(const Cell* c, int i, int x, int y, int z, int n) {
    return (c[i].vx - (x ? c[i-1].vx : 0))
         + (c[i].vy - (y ? c[i-n].vy : 0))
         + (c[i].vz - (z ? c[i-n*n].vz : 0));
}

// Bounded donor-cell advection. Each exchange transfers a single mass
// between two cells. No density normalization or frame-wide rescaling.
void flux(Cell& a, Cell& b, float speed, float ratio) {
    auto& src = speed >= 0 ? a : b;
    auto& dst = speed >= 0 ? b : a;
    const float amount = std::min(std::min(std::abs(speed)*ratio, 1.f) * src.density,
                                  std::max(1.f - dst.density, 0.f));
    src.density -= amount;
    dst.density += amount;
}

PGStatus solve(Cell* c, int n, const Step& s, PGFluidStats& stats) {
    const int plane = n*n, count = n*plane;
    const float dt = s.delta, dx = s.cellSize, ratio = dt/dx;
    const float visc = std::min(.16f, s.viscosity*ratio/dx);
    std::vector<uint8_t> solid(count);
    std::vector<Cell> next(count);
    auto each = [&](auto visit) {
        int i = 0;
        for (int z = 0; z < n; ++z)
            for (int y = 0; y < n; ++y)
                for (int x = 0; x < n; ++x, ++i) visit(i,x,y,z);
    };
    each([&](int i, int x, int y, int z) {
        solid[i] = inside(x,y,z,s.obstacle);
    });
    // Redistribute only the liquid swept by this substep. Filling each
    // column independently strands water on the dry top of a moving sphere.
    // Share the displaced volume across available cells near the waterline.
    if (!s.gas) {
        double swept = 0;
        for (int i=0; i<count; ++i) {
            if (!solid[i] || c[i].density <= 0) continue;
            swept += c[i].density;
            c[i].density = 0;
        }
        for (int pass=0; pass<2 && swept>0; ++pass) {
            const float radius = s.obstacle[3] + 1.5f;
            auto available = [&](int x, int y, int z) -> double {
                const int i = x+y*n+z*plane;
                if (solid[i]) return 0;
                const float dx = x+.5f-s.obstacle[0], dz = z+.5f-s.obstacle[2];
                if (pass == 0 && dx*dx+dz*dz > radius*radius) return 0;
                return std::max(0.0,1.0-c[i].density);
            };
            for (int y=0; y<n && swept>0; ++y) {
                double capacity = 0;
                for (int z=0; z<n; ++z) for (int x=0; x<n; ++x)
                    capacity += available(x,y,z);
                if (capacity == 0) continue;
                const double amount = std::min(swept,capacity);
                for (int z=0; z<n; ++z) for (int x=0; x<n; ++x) {
                    const int i = x+y*n+z*plane;
                    c[i].density += float(available(x,y,z)*(amount/capacity));
                }
                swept -= amount;
            }
        }
        if (swept > 0) return PG_ERR_LIMIT_EXCEEDED;
    }
    each([&](int i, int x, int y, int z) {
        if (solid[i]) return;
        const auto& v = c[i];
        const float u = .5f*(v.vx + (x ? c[i-1].vx : 0));
        const float w = .5f*(v.vy + (y ? c[i-n].vy : 0));
        const float t = .5f*(v.vz + (z ? c[i-plane].vz : 0));
        auto value = sample(c,n,x-u*ratio,y-w*ratio,z-t*ratio);
        if (!s.gas) value.density = v.density;
        if (visc > 0) {
            auto laplace = [&](int j) {
                if (solid[j]) return;
                value.vx += visc*(c[j].vx - v.vx);
                value.vy += visc*(c[j].vy - v.vy);
                value.vz += visc*(c[j].vz - v.vz);
            };
            if (x) laplace(i-1);
            if (x+1 < n) laplace(i+1);
            if (y) laplace(i-n);
            if (y+1 < n) laplace(i+n);
            if (z) laplace(i-plane);
            if (z+1 < n) laplace(i+plane);
        }
        const float source = inside(x,y,z,s.source) ? s.sourceRate*dt : 0;
        const float drain = inside(x,y,z,s.drain) ? s.drainRate*dt : 0;
        value.density = std::clamp(value.density + source - drain,0.f,s.gas ? 16.f : 1.f);
        if (s.gas) {
            value.fuel += source;
            value.heat += 2*source;
            const float consumed = std::min(value.fuel, s.burnRate * dt * std::max(value.heat-.1f,0.f));
            value.fuel -= consumed;
            value.flame = value.flame * std::exp(-5.f*dt) + 4*consumed;
            value.heat = (value.heat + 2*consumed) * std::exp(-.55f*dt);
            value.density = (value.density + .1f*consumed) * std::exp(-.035f*dt);
            value.vy += s.buoyancy * (value.heat - .03f*value.density) * dt;
        } else if (value.density > .001f || (y+1<n && c[i+n].density > .001f)) {
            value.vy -= s.gravity * dt;
        } else {
            value.vy *= .75f;
            value.vx *= .75f;
            value.vz *= .75f;
        }
        if (s.turbulence != 0) {
            const float f = dt*s.turbulence*std::min(1.f,value.density);
            value.vx += f * std::sin(s.phase + 6.283185f*float(y+z)/n);
            value.vz += f * std::cos(s.phase + 6.283185f*float(x-y)/n);
        }
        next[i] = value;
    });
    std::copy(next.begin(),next.end(),c);
    each([&](int i,int x,int y,int z) {
        auto boundary = [&](float& speed, bool wall, int j, int axis) {
            if (wall) speed = 0;
            else if (solid[i] || solid[j]) speed = s.motion[axis];
        };
        boundary(c[i].vx,x+1==n,i+1,0);
        boundary(c[i].vy,y+1==n,i+n,1);
        boundary(c[i].vz,z+1==n,i+plane,2);
    });
    // Relax the negative divergence on the MAC grid, keeping prescribed
    // obstacle and domain face speeds fixed. Air is a free pressure boundary.
    auto pressureCell = [&](int i) { return !solid[i] && (s.gas || c[i].density > .8f); };
    for (int sweep=0; sweep<s.iterations; ++sweep) {
        each([&](int i,int x,int y,int z) {
            if (!pressureCell(i)) return;
            const bool l=x && !solid[i-1], r=x+1<n && !solid[i+1];
            const bool b=y && !solid[i-n], t=y+1<n && !solid[i+n];
            const bool f=z && !solid[i-plane], k=z+1<n && !solid[i+plane];
            const int weight = l+r+b+t+f+k;
            if (!weight) return;
            const auto d = divergence(c,i,x,y,z,n) * (1.65f / weight);
            if (l) c[i-1].vx += d;
            if (r) c[i].vx -= d;
            if (b) c[i-n].vy += d;
            if (t) c[i].vy -= d;
            if (f) c[i-plane].vz += d;
            if (k) c[i].vz -= d;
        });
    }
    each([&](int i,int x,int y,int z) {
        if (pressureCell(i)) stats.maximumDivergence = std::max(stats.maximumDivergence,
            double(std::abs(divergence(c,i,x,y,z,n))/dx));
    });
    if (!s.gas) {
        each([&](int i,int x,int y,int z) {
            if (solid[i]) return;
            if (x+1<n && !solid[i+1]) flux(c[i],c[i+1],c[i].vx,ratio);
            if (y+1<n && !solid[i+n]) flux(c[i],c[i+n],c[i].vy,ratio);
            if (z+1<n && !solid[i+plane]) flux(c[i],c[i+plane],c[i].vz,ratio);
        });
    }
    for (int i=0; i<count; ++i) {
        const auto& v = c[i];
        if (!valid(v)) return PG_ERR_NONFINITE;
        stats.densitySum += v.density;
        stats.weightedY += (((i/n)%n)+.5)*v.density;
        stats.maximumSpeed = std::max(stats.maximumSpeed,
            std::sqrt(double(v.vx)*v.vx+double(v.vy)*v.vy+double(v.vz)*v.vz));
        if (v.density > .00001f) ++stats.activeCells;
    }
    return PG_OK;
}
} // namespace

PGStatus pg_fluid_step(PGFluidCell* cells, size_t count, const PGFluidStep* settings, PGFluidStats* stats) {
    if (!cells || !settings || !stats) return PG_ERR_INVALID_ARGUMENT;
    const auto& s = *settings;
    const int n = s.resolution;
    auto bounded = [](float f) { return std::isfinite(f) && std::abs(f) <= 1e6f; };
    if (n < 8 || n > 64 || count != size_t(n*n*n) || s.iterations < 1 || s.iterations > 128 ||
        !(s.delta > 0 && s.delta <= .25f && s.cellSize >= .0001f && s.cellSize <= 1024) ||
        !bounded(s.gravity) || !bounded(s.buoyancy) || !bounded(s.viscosity) || !bounded(s.turbulence) ||
        !bounded(s.phase) || !bounded(s.sourceRate) || !bounded(s.drainRate) || !bounded(s.burnRate))
        return PG_ERR_INVALID_ARGUMENT;
    for (int k=0; k<4; ++k) {
        if (!bounded(s.obstacle[k]) || !bounded(s.source[k]) || !bounded(s.drain[k]) ||
            (k<3 && !bounded(s.motion[k]))) return PG_ERR_INVALID_ARGUMENT;
    }
    for (size_t i=0; i<count; ++i) {
        const auto& v = cells[i];
        if (!valid(v) || !bounded(v.vx) || !bounded(v.vy) || !bounded(v.vz) ||
            !bounded(v.heat) || !bounded(v.fuel) || !bounded(v.flame) || v.density > 32)
            return PG_ERR_NONFINITE;
    }
    *stats = {};
    try { return solve(cells,n,s,*stats); }
    catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}
