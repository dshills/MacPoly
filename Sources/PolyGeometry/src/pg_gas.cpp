#include "poly_geometry.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <utility>
#include <vector>

// Smoke and fire on a staggered grid. Every pass writes only its own cells and reads only what an earlier pass
// finished, and the pressure loop updates every other cell. That is why the number of threads cannot change a result.

namespace {
struct V3 { float x, y, z; };
struct V4 { float x, y, z, w; };
inline V4 operator+(V4 a, V4 b) { return {a.x+b.x, a.y+b.y, a.z+b.z, a.w+b.w}; }
inline V4 operator-(V4 a, V4 b) { return {a.x-b.x, a.y-b.y, a.z-b.z, a.w-b.w}; }
inline V4 operator*(V4 a, float s) { return {a.x*s, a.y*s, a.z*s, a.w*s}; }
inline V4 low(V4 a, V4 b) { return {std::min(a.x,b.x), std::min(a.y,b.y), std::min(a.z,b.z), std::min(a.w,b.w)}; }
inline V4 high(V4 a, V4 b) { return {std::max(a.x,b.x), std::max(a.y,b.y), std::max(a.z,b.z), std::max(a.w,b.w)}; }

constexpr float maximumSpeed = 1000, maximumDensity = 64;
struct Wave { float x, y, z, phase, rate; V3 push; };
}

struct PGGas {
    PGGasSettings s;
    int nx, ny, nz;
    size_t count;
    float h[3], dt = 0;
    double time = 0;
    float up[3] = {0,1,0};
    bool hasSolid = false, hasEmitter = false, needsBalance = false;
    Wave waves[5];
    float turn[5] = {};

    // Smoke, heat, fuel and flame of each cell.
    std::vector<V4> gas, gasNext;
    // Speeds through the lower x, y and z face of each cell, with one more layer at the end of their axis.
    std::vector<float> speed[3], speedNext[3], weight[3];
    std::vector<V4> work, trace;        // force, then carried smoke. Curl, then where the gas of a cell or face came from
    std::vector<float> pressure, rhs, diagonal;

    std::vector<uint8_t> solid, nearSolid;
    std::vector<V3> solidSpeed;
    std::vector<V4> emission, push;     // smoke, heat, fuel and new gas per second. Wanted speed and how many ask for it
    // Marks of the mesh that is being added.
    std::vector<uint8_t> mark;
    std::vector<int32_t> winding, pocket;
    std::vector<V4> markSpeed, markNormal;
    std::vector<size_t> stack;

    size_t cell(int x, int y, int z) const { return (size_t(z)*size_t(ny) + size_t(y))*size_t(nx) + size_t(x); }
    int across(int axis) const { return axis==0 ? nx+1 : nx; }
    int along(int axis) const { return axis==1 ? ny+1 : ny; }
    int deep(int axis) const { return axis==2 ? nz+1 : nz; }
    size_t face(int axis, int x, int y, int z) const { return (size_t(z)*size_t(along(axis)) + size_t(y))*size_t(across(axis)) + size_t(x); }
    size_t padded(int x, int y, int z) const { return (size_t(z+1)*size_t(ny+2) + size_t(y+1))*size_t(nx+2) + size_t(x+1); }
    int size(int axis) const { return axis==0 ? nx : axis==1 ? ny : nz; }
    bool open(int axis, bool end) const { return s.openSides >> (axis*2+end) & 1; }

    explicit PGGas(const PGGasSettings& settings) : s(settings), nx(s.nx), ny(s.ny), nz(s.nz), count(size_t(nx)*size_t(ny)*size_t(nz)) {
        size_t faces = 0;
        for (int a=0; a<3; ++a) {
            h[a] = s.cell[a];
            const size_t n = size_t(across(a))*size_t(along(a))*size_t(deep(a));
            speed[a].assign(n,0); speedNext[a].assign(n,0); weight[a].assign(n,0);
            faces = std::max(faces,n);
        }
        gas.assign(count,{}); gasNext.assign(count,{}); work.assign(count,{}); trace.assign(faces,{});
        pressure.assign(size_t(nx+2)*size_t(ny+2)*size_t(nz+2),0);
        rhs.assign(count,0); diagonal.assign(count,0);
        solid.assign(count,0); nearSolid.assign(count,0);
        uint64_t state = 0x9E3779B97F4A7C15ULL ^ (uint64_t(s.seed) * 0xD1342543DE82EF95ULL);
        auto uniform = [&] {
            state = state*6364136223846793005ULL + 1442695040888963407ULL;
            return float(state >> 40) / 16777216.f;
        };
        for (int i=0; i<16; ++i) uniform();
        // Waves are measured in metres, so that a finer grid gives the same large motion.
        const float extent = std::min({float(nx)*h[0], float(ny)*h[1], float(nz)*h[2]});
        for (auto& w : waves) {
            const float lon = 6.2831853f*uniform(), c = 2*uniform()-1, r = std::sqrt(std::max(0.f,1-c*c));
            const float k = 6.2831853f * (1+3*uniform()) / extent;
            w = {k*r*std::cos(lon), k*c, k*r*std::sin(lon), 6.2831853f*uniform(), 1+2*uniform(), {}};
            // A push across the direction of its wave adds no gas.
            const float spin = 6.2831853f*uniform(), ca = std::cos(spin), sa = std::sin(spin);
            const V3 a{-std::sin(lon),0,std::cos(lon)}, b{-c*std::cos(lon),r,-c*std::sin(lon)};
            w.push = {a.x*ca+b.x*sa, a.y*ca+b.y*sa, a.z*ca+b.z*sa};
        }
    }

    // MARK: Reading between cells

    template<class T> static T mix(const T* v, size_t i, size_t row, size_t plane, float x, float y, float z) {
        const float x1 = 1-x, y1 = 1-y, z1 = 1-z;
        const T a = (v[i]*x1 + v[i+1]*x)*y1 + (v[i+row]*x1 + v[i+row+1]*x)*y;
        i += plane;
        const T b = (v[i]*x1 + v[i+1]*x)*y1 + (v[i+row]*x1 + v[i+row+1]*x)*y;
        return a*z1 + b*z;
    }
    static int split(float& f, int n) {
        f = std::min(std::max(f,0.f),float(n-1));
        const int i = std::min(int(f),n-2);
        f -= float(i);
        return i;
    }
    // Positions are in cells from the corner of the box.
    template<int A> float speedAt(float x, float y, float z) const {
        if (A != 0) x -= .5f;
        if (A != 1) y -= .5f;
        if (A != 2) z -= .5f;
        const int i = split(x,across(A)), j = split(y,along(A)), k = split(z,deep(A));
        return mix(speed[A].data(),face(A,i,j,k),size_t(across(A)),size_t(across(A))*size_t(along(A)),x,y,z);
    }
    // Cells per second.
    V3 flow(V3 p) const { return {speedAt<0>(p.x,p.y,p.z)/h[0], speedAt<1>(p.x,p.y,p.z)/h[1], speedAt<2>(p.x,p.y,p.z)/h[2]}; }
    bool blocked(V3 p) const {
        const int x = int(std::floor(p.x)), y = int(std::floor(p.y)), z = int(std::floor(p.z));
        return x>=0 && y>=0 && z>=0 && x<nx && y<ny && z<nz && solid[cell(x,y,z)];
    }
    // Follows the flow for a time and stops in front of solids. Negative times go back.
    V3 follow(V3 p, float t) const {
        const V3 a = flow(p);
        if (a.x == 0 && a.y == 0 && a.z == 0) return p;
        const V3 b = flow({p.x+a.x*t*.5f, p.y+a.y*t*.5f, p.z+a.z*t*.5f}), d{b.x*t, b.y*t, b.z*t};
        const V3 end{p.x+d.x, p.y+d.y, p.z+d.z};
        if (!hasSolid) return end;
        const int steps = std::min(4096,int(std::ceil(std::max({std::abs(d.x),std::abs(d.y),std::abs(d.z)})*2)));
        V3 safe = p;
        for (int i=1; i<=steps; ++i) {
            const float f = float(i)/float(steps);
            const V3 q{p.x+d.x*f, p.y+d.y*f, p.z+d.z*f};
            if (blocked(q)) return safe;
            safe = q;
        }
        return end;
    }
    // Clean air comes in through open sides.
    bool outside(V3 p) const {
        return (p.x<0 && open(0,false)) || (p.x>float(nx) && open(0,true)) || (p.y<0 && open(1,false)) || (p.y>float(ny) && open(1,true))
            || (p.z<0 && open(2,false)) || (p.z>float(nz) && open(2,true));
    }
    // False beside solids, whose cells hold nothing and are left out.
    bool gasAt(const std::vector<V4>& from, V3 p, V4& value) const {
        float x = p.x-.5f, y = p.y-.5f, z = p.z-.5f;
        const int i = split(x,nx), j = split(y,ny), k = split(z,nz);
        const size_t base = cell(i,j,k), row = size_t(nx), plane = row*size_t(ny);
        if (!hasSolid || !nearSolid[base]) { value = mix(from.data(),base,row,plane,x,y,z); return true; }
        V4 sum{};
        float total = 0;
        for (int c=0; c<8; ++c) {
            const size_t at = base + size_t(c&1) + (c&2 ? row : 0) + (c&4 ? plane : 0);
            if (solid[at]) continue;
            const float w = (c&1 ? x : 1-x) * (c&2 ? y : 1-y) * (c&4 ? z : 1-z);
            sum = sum + from[at]*w;
            total += w;
        }
        value = total > 1e-6f ? sum*(1/total) : V4{};
        return false;
    }

    // MARK: Emitters and obstacles

    void clearSources() {
        if (hasSolid) { std::fill(solid.begin(),solid.end(),uint8_t(0)); std::fill(solidSpeed.begin(),solidSpeed.end(),V3{}); }
        if (hasEmitter) { std::fill(emission.begin(),emission.end(),V4{}); std::fill(push.begin(),push.end(),V4{}); }
        hasSolid = hasEmitter = needsBalance = false;
    }

    // Shoots a line through the middle of every row of cells along each axis. Each cell in which a line meets the surface
    // is marked. Two neighbours on different sides of the surface can then never touch without a marked cell.
    void addSource(const PGGasSource& m) {
        constexpr double slack = 1e-6;
        int from[3], to[3];
        for (int a=0; a<3; ++a) {
            double least = INFINITY, most = -INFINITY;
            for (size_t i=0; i<m.triangleCount*3; ++i) {
                const double v = m.points[size_t(m.triangles[i])*3+size_t(a)];
                least = std::min(least,v); most = std::max(most,v);
            }
            if (!(most >= -2*slack && least <= size(a)+2*slack)) return;
            from[a] = std::min(size(a)-1,int(std::max(0.0,std::floor(least-slack))));
            to[a] = std::max(1,int(std::min(double(size(a)),std::floor(most+slack)+1)));
        }
        const int w = to[0]-from[0], d = to[1]-from[1], l = to[2]-from[2];
        const size_t cells = size_t(w)*size_t(d)*size_t(l);
        mark.assign(cells,0); markSpeed.assign(cells,{}); markNormal.assign(cells,{});
        winding.assign(m.closed ? cells : 0,0);
        auto local = [&](const int* c) { return (size_t(c[2]-from[2])*size_t(d) + size_t(c[1]-from[1]))*size_t(w) + size_t(c[0]-from[0]); };
        bool any = false;
        auto touch = [&](const int* c, const int32_t* t, const double* share, V3 normal) {
            const size_t i = local(c);
            mark[i] = 1; any = true;
            V4 v{0,0,0,1};
            if (m.velocities) for (int k=0; k<3; ++k) {
                const float* p = m.velocities + size_t(t[k])*3;
                v.x += float(share[k])*p[0]; v.y += float(share[k])*p[1]; v.z += float(share[k])*p[2];
            }
            markSpeed[i] = markSpeed[i] + v;
            markNormal[i] = markNormal[i] + V4{normal.x,normal.y,normal.z,1};
        };
        auto normalOf = [&](const double* a, const double* b, const double* c) {
            double u[3], v[3];
            for (int k=0; k<3; ++k) { u[k] = (b[k]-a[k])*double(h[k]); v[k] = (c[k]-a[k])*double(h[k]); }
            const double n[3] = {u[1]*v[2]-u[2]*v[1], u[2]*v[0]-u[0]*v[2], u[0]*v[1]-u[1]*v[0]};
            const double length = std::sqrt(n[0]*n[0]+n[1]*n[1]+n[2]*n[2]);
            return length > 0 ? V3{float(n[0]/length),float(n[1]/length),float(n[2]/length)} : V3{0,0,0};
        };
        // The side of the edge a-b on which q lies. Both triangles at an edge see the same number with opposite signs, and a
        // line that hits an edge or corner counts as shifted by next to nothing, so no line slips through or counts twice.
        auto edge = [](const double* a, const double* b, double qu, double qv, int u, int v) {
            const bool swap = b[u] < a[u] || (b[u] == a[u] && b[v] < a[v]);
            const double *p = swap ? b : a, *r = swap ? a : b;
            const double du = r[u]-p[u], dv = r[v]-p[v], side = du*(qv-p[v]) - dv*(qu-p[u]);
            const int sign = side > 0 ? 1 : side < 0 ? -1 : dv < 0 ? 1 : dv > 0 ? -1 : du > 0 ? 1 : du < 0 ? -1 : 0;
            return swap ? std::pair<int,double>(-sign,-side) : std::pair<int,double>(sign,side);
        };
        auto corner = [&](const int32_t* t, int k) { return m.points + size_t(t[k])*3; };
        for (size_t t=0; t<m.triangleCount; ++t) {
            const int32_t* tri = m.triangles + t*3;
            const double *a = corner(tri,0), *b = corner(tri,1), *c = corner(tri,2);
            const V3 normal = normalOf(a,b,c);
            for (int axis=0; axis<3; ++axis) {
                const int u = (axis+1)%3, v = (axis+2)%3;
                auto range = [&](int k, int& begin, int& end) {
                    begin = std::max(from[k],int(std::floor(std::min(1e6,std::max(-1.0,std::min({a[k],b[k],c[k]})-.5)))));
                    end = std::min(to[k],int(std::floor(std::max(-2.0,std::min(1e6,std::max({a[k],b[k],c[k]})-.5))))+2);
                };
                int u0,u1,v0,v1;
                range(u,u0,u1); range(v,v0,v1);
                for (int j=v0; j<v1; ++j) for (int i=u0; i<u1; ++i) {
                    const double qu = i+.5, qv = j+.5;
                    const auto e0 = edge(b,c,qu,qv,u,v), e1 = edge(c,a,qu,qv,u,v), e2 = edge(a,b,qu,qv,u,v);
                    if (!e0.first || e0.first != e1.first || e0.first != e2.first) continue;
                    const double area = e0.second+e1.second+e2.second;
                    if (area == 0) continue;
                    const double share[3] = {e0.second/area, e1.second/area, e2.second/area};
                    const double place = share[0]*a[axis]+share[1]*b[axis]+share[2]*c[axis];
                    int at[3];
                    at[u] = i; at[v] = j;
                    // A surface on the border of two cells belongs to the one behind it, or a mesh would lean to one side.
                    // At the border of the box it belongs to the cell inside.
                    double home = std::floor(place - e0.first*slack);
                    if (home == -1 && place >= -2*slack) home = 0;
                    if (home == size(axis) && place <= size(axis)+2*slack) home = size(axis)-1;
                    if (home >= from[axis] && home < to[axis]) { at[axis] = int(home); touch(at,tri,share,normal); }
                    if (m.closed && axis == 0) {
                        // Every cell whose middle lies beyond the crossing changes sides.
                        at[0] = std::max(from[0],int(std::ceil(std::min(1e6,std::max(-1.0,place-.5)))));
                        if (at[0] < to[0]) winding[local(at)] += e0.first;
                    }
                }
            }
        }
        // Something smaller than a cell can slip between the lines.
        if (!any) for (size_t t=0; t<m.triangleCount; ++t) {
            const int32_t* tri = m.triangles + t*3;
            const double *a = corner(tri,0), *b = corner(tri,1), *c = corner(tri,2);
            int at[3] = {};
            bool fits = true;
            for (int k=0; k<3; ++k) {
                const double middle = (a[k]+b[k]+c[k])/3;
                fits = fits && middle >= from[k] && middle < to[k];
                if (fits) at[k] = int(middle);
            }
            const double share[3] = {1.0/3,1.0/3,1.0/3};
            if (fits) touch(at,tri,share,normalOf(a,b,c));
        }
        V4 mean{};
        if (m.closed) {
            for (size_t row=0; row<size_t(d)*size_t(l); ++row) {
                int depth = 0;
                for (size_t i=row*size_t(w), end=i+size_t(w); i<end; ++i) {
                    depth += winding[i];
                    if (depth && !mark[i]) mark[i] = 2;
                }
            }
            for (size_t i=0; i<cells; ++i) mean = mean + markSpeed[i];
            if (mean.w > 0) mean = mean*(1/mean.w);
        }
        if (m.obstacle) { if (solidSpeed.empty()) solidSpeed.assign(count,{}); hasSolid = true; }
        else {
            if (emission.empty()) { emission.assign(count,{}); push.assign(count,{}); }
            hasEmitter = true;
        }
        size_t i = 0;
        for (int z=from[2]; z<to[2]; ++z) for (int y=from[1]; y<to[1]; ++y) for (int x=from[0]; x<to[0]; ++x, ++i) {
            if (!mark[i]) continue;
            const size_t at = cell(x,y,z);
            const V4 v = mark[i] == 1 ? markSpeed[i]*(1/markSpeed[i].w) : mean;
            if (m.obstacle) { solid[at] = 1; solidSpeed[at] = {v.x,v.y,v.z}; continue; }
            V4 rate{m.smoke,m.heat,m.fuel,0}, wanted{v.x*m.inherit,v.y*m.inherit,v.z*m.inherit,0};
            if (m.velocities && m.inherit > 0) wanted.w = 1;
            if (m.speed != 0 && mark[i] == 1) {
                const V4 n = markNormal[i];
                const float length = std::sqrt(n.x*n.x+n.y*n.y+n.z*n.z);
                // The two sides of something thin cancel out and blow nowhere.
                if (length > .1f*n.w) {
                    const V3 out{n.x/length, n.y/length, n.z/length};
                    wanted.x += out.x*m.speed; wanted.y += out.y*m.speed; wanted.z += out.z*m.speed;
                    wanted.w = 1;
                    // The new gas that leaves through a cell-sized piece of the surface.
                    rate.w = m.speed * std::max({std::abs(out.x)/h[0],std::abs(out.y)/h[1],std::abs(out.z)/h[2]});
                }
            }
            emission[at] = emission[at] + rate;
            push[at] = push[at] + wanted;
        }
    }

    void finishSources() {
        if (hasSolid)
            for (int z=0; z<nz; ++z) for (int y=0; y<ny; ++y) for (int x=0; x<nx; ++x) {
                uint8_t any = 0;
                for (int c=0; c<8; ++c)
                    any |= solid[cell(std::min(x+(c&1),nx-1),std::min(y+(c>>1&1),ny-1),std::min(z+(c>>2),nz-1))];
                nearSolid[cell(x,y,z)] = any;
            }
        findPockets();
    }

    // Numbers the pockets from which no gas can leave. 0 marks everything that reaches an open side.
    void findPockets() {
        needsBalance = false;
        if (!hasSolid && s.openSides) return;
        pocket.assign(count,-1);
        const size_t step[3] = {1,size_t(nx),size_t(nx)*size_t(ny)};
        auto spread = [&](int32_t name) {
            while (!stack.empty()) {
                const size_t i = stack.back(); stack.pop_back();
                const int at[3] = {int(i%step[1]), int(i%step[2]/step[1]), int(i/step[2])};
                for (int a=0; a<3; ++a) for (int end=0; end<2; ++end) {
                    if (end ? at[a]+1 >= size(a) : at[a] == 0) continue;
                    const size_t j = end ? i+step[a] : i-step[a];
                    if (!solid[j] && pocket[j] < 0) { pocket[j] = name; stack.push_back(j); }
                }
            }
        };
        for (int a=0; a<3; ++a) for (int end=0; end<2; ++end) {
            if (!open(a,end)) continue;
            const int u = (a+1)%3, v = (a+2)%3;
            for (int j=0; j<size(v); ++j) for (int i=0; i<size(u); ++i) {
                int at[3];
                at[a] = end ? size(a)-1 : 0; at[u] = i; at[v] = j;
                const size_t c = cell(at[0],at[1],at[2]);
                if (!solid[c] && pocket[c] < 0) { pocket[c] = 0; stack.push_back(c); }
            }
        }
        spread(0);
        int32_t name = 0;
        for (size_t i=0; i<count; ++i) if (!solid[i] && pocket[i] < 0) { pocket[i] = ++name; stack.push_back(i); spread(name); }
        needsBalance = name > 0;
    }

    void balance() {
        if (!needsBalance) return;
        std::vector<double> sum(1,0), cells(1,0);
        for (size_t i=0; i<count; ++i) if (pocket[i] > 0) {
            const size_t k = size_t(pocket[i]);
            if (k >= sum.size()) { sum.resize(k+1,0); cells.resize(k+1,0); }
            sum[k] += double(rhs[i]); cells[k] += 1;
        }
        for (size_t i=0; i<count; ++i) if (pocket[i] > 0) rhs[i] -= float(sum[size_t(pocket[i])]/cells[size_t(pocket[i])]);
    }

    // MARK: Passes

    void emit(int z0, int z1) {
        for (size_t i=cell(0,0,z0), end=cell(0,0,z1); i<end; ++i) {
            V4& g = gas[i];
            if (hasSolid && solid[i]) { g = {}; continue; }
            if (!hasEmitter) continue;
            const V4& e = emission[i];
            g.x = std::min(g.x+e.x*dt,maximumDensity);
            g.y = std::min(g.y+e.y*dt,1.f);
            g.z = std::min(g.z+e.z*dt,1.f);
        }
    }

    V3 middle(int x, int y, int z) const {
        x = std::min(std::max(x,0),nx-1); y = std::min(std::max(y,0),ny-1); z = std::min(std::max(z,0),nz-1);
        const size_t u = face(0,x,y,z), v = face(1,x,y,z), w = face(2,x,y,z);
        return {.5f*(speed[0][u]+speed[0][u+1]), .5f*(speed[1][v]+speed[1][v+size_t(nx)]), .5f*(speed[2][w]+speed[2][w+size_t(nx)*size_t(ny)])};
    }

    void curl(int z0, int z1) {
        if (s.swirl <= 0) return;
        const float ix = .5f/h[0], iy = .5f/h[1], iz = .5f/h[2];
        for (int z=z0; z<z1; ++z) for (int y=0; y<ny; ++y) for (int x=0; x<nx; ++x) {
            const V3 r = middle(x+1,y,z), l = middle(x-1,y,z), t = middle(x,y+1,z), b = middle(x,y-1,z);
            const V3 f = middle(x,y,z+1), k = middle(x,y,z-1);
            const V3 c{(t.z-b.z)*iy-(f.y-k.y)*iz, (f.x-k.x)*iz-(r.z-l.z)*ix, (r.y-l.y)*ix-(t.x-b.x)*iy};
            trace[cell(x,y,z)] = {c.x,c.y,c.z,std::sqrt(c.x*c.x+c.y*c.y+c.z*c.z)};
        }
    }

    void force(int z0, int z1) {
        const float scale = std::cbrt(h[0]*h[1]*h[2]);
        size_t i = cell(0,0,z0);
        for (int z=z0; z<z1; ++z) for (int y=0; y<ny; ++y) for (int x=0; x<nx; ++x, ++i) {
            V4 f{};
            if (!(hasSolid && solid[i])) {
                const V4& g = gas[i];
                const float rise = s.buoyancy*g.y - s.weight*g.x;
                f = {rise*up[0], rise*up[1], rise*up[2], 0};
                if (s.swirl > 0) {
                    auto length = [&](int a, int b, int c) {
                        return trace[cell(std::min(std::max(a,0),nx-1),std::min(std::max(b,0),ny-1),std::min(std::max(c,0),nz-1))].w;
                    };
                    const float gx = (length(x+1,y,z)-length(x-1,y,z))/h[0], gy = (length(x,y+1,z)-length(x,y-1,z))/h[1];
                    const float gz = (length(x,y,z+1)-length(x,y,z-1))/h[2], total = std::sqrt(gx*gx+gy*gy+gz*gz);
                    if (total > 1e-6f) {
                        const V4& c = trace[i];
                        const float k = s.swirl*scale/total;
                        f.x += k*(gy*c.z-gz*c.y); f.y += k*(gz*c.x-gx*c.z); f.z += k*(gx*c.y-gy*c.x);
                    }
                }
                const float amount = std::min(1.f,std::max(g.x,g.y))*s.turbulence;
                if (amount > 1e-4f) {
                    const float px = (float(x)+.5f)*h[0], py = (float(y)+.5f)*h[1], pz = (float(z)+.5f)*h[2];
                    for (int k=0; k<5; ++k) {
                        const Wave& w = waves[k];
                        const float v = amount*std::sin(px*w.x+py*w.y+pz*w.z+turn[k]);
                        f.x += v*w.push.x; f.y += v*w.push.y; f.z += v*w.push.z;
                    }
                }
            }
            work[i] = f;
        }
    }

    // Applies the forces and the speeds that sides and obstacles prescribe, and notes which faces gas can pass.
    template<int A> void accelerate(int z0, int z1) {
        const int ex = across(A), ey = along(A), last = A==2 && z1==nz ? nz+1 : z1;
        const float w = 1/(h[A]*h[A]), firmness = std::min(1.f,dt*20);
        auto part = [](const auto& v) { return A==0 ? v.x : A==1 ? v.y : v.z; };
        for (int z=z0; z<last; ++z) for (int y=0; y<ey; ++y) for (int x=0; x<ex; ++x) {
            const size_t f = face(A,x,y,z);
            const int at = A==0 ? x : A==1 ? y : z;
            const bool first = at==0, end = at==size(A);
            float& v = speed[A][f];
            if ((first && !open(A,false)) || (end && !open(A,true))) { v = 0; weight[A][f] = 0; continue; }
            // At the ends of the box both sides are the one cell inside.
            size_t after = end ? 0 : cell(x,y,z);
            const size_t before = first ? after : cell(x-(A==0),y-(A==1),z-(A==2));
            if (end) after = before;
            if (hasSolid && (solid[before] || solid[after])) {
                const float a = part(solidSpeed[before]), b = part(solidSpeed[after]);
                v = solid[before] && solid[after] ? .5f*(a+b) : solid[before] ? a : b;
                weight[A][f] = 0;
                continue;
            }
            weight[A][f] = w;
            v += dt*.5f*(part(work[before])+part(work[after]));
            if (hasEmitter) {
                const V4 &a = push[before], &b = push[after];
                const float asking = a.w+b.w;
                if (asking > 0) v += ((part(a)+part(b))/asking - v)*firmness;
            }
        }
    }

    void divergence(int z0, int z1) {
        const size_t row = size_t(nx), plane = row*size_t(ny);
        size_t i = cell(0,0,z0);
        for (int z=z0; z<z1; ++z) for (int y=0; y<ny; ++y) for (int x=0; x<nx; ++x, ++i) {
            const size_t u = face(0,x,y,z), v = face(1,x,y,z), w = face(2,x,y,z);
            const float total = weight[0][u]+weight[0][u+1]+weight[1][v]+weight[1][v+row]+weight[2][w]+weight[2][w+plane];
            if ((hasSolid && solid[i]) || total <= 0) { diagonal[i] = 0; rhs[i] = 0; pressure[padded(x,y,z)] = 0; continue; }
            diagonal[i] = 1/total;
            rhs[i] = (hasEmitter ? emission[i].w : 0) - ((speed[0][u+1]-speed[0][u])/h[0] + (speed[1][v+row]-speed[1][v])/h[1]
                + (speed[2][w+plane]-speed[2][w])/h[2]);
        }
    }

    // The pressure is zero beyond the box. What the neighbours of a cell add up to:
    struct Row {
        const float *u, *v, *v1, *w, *w1, *p, *p0, *p1, *q0, *q1;
        float around(int x) const {
            return u[x]*p[x-1] + u[x+1]*p[x+1] + v[x]*p0[x] + v1[x]*p1[x] + w[x]*q0[x] + w1[x]*q1[x];
        }
    };
    Row row(int y, int z) const {
        const float *p = pressure.data()+padded(0,y,z), *v = weight[1].data()+face(1,0,y,z), *w = weight[2].data()+face(2,0,y,z);
        const ptrdiff_t line = nx+2, plane = line*(ny+2);
        return {weight[0].data()+face(0,0,y,z), v, v+nx, w, w+ptrdiff_t(nx)*ny, p, p-line, p+line, p-plane, p+plane};
    }

    void relax(int color, int z0, int z1) {
        const float over = 2/(1+std::sin(3.14159265f/float(std::max({nx,ny,nz})+1)));
        for (int z=z0; z<z1; ++z) for (int y=0; y<ny; ++y) {
            const Row r = row(y,z);
            const float *d = diagonal.data()+cell(0,y,z), *b = rhs.data()+cell(0,y,z);
            float* p = pressure.data()+padded(0,y,z);
            for (int x=(y+z+color)&1; x<nx; x+=2) p[x] += over*((b[x]+r.around(x))*d[x]-p[x]);
        }
    }

    double residual(int z0, int z1) const {
        float most = 0;
        for (int z=z0; z<z1; ++z) for (int y=0; y<ny; ++y) {
            const Row r = row(y,z);
            const float *d = diagonal.data()+cell(0,y,z), *b = rhs.data()+cell(0,y,z);
            for (int x=0; x<nx; ++x) if (d[x] != 0) most = std::max(most,std::abs(b[x]+r.around(x)-r.p[x]/d[x]));
        }
        return double(most);
    }

    template<int A> bool project(int z0, int z1, double& most) {
        const int ex = across(A), ey = along(A), last = A==2 && z1==nz ? nz+1 : z1;
        const size_t back = A==0 ? 1 : A==1 ? size_t(nx+2) : size_t(nx+2)*size_t(ny+2);
        float fastest = 0;
        bool good = true;
        for (int z=z0; z<last; ++z) for (int y=0; y<ey; ++y) for (int x=0; x<ex; ++x) {
            const size_t f = face(A,x,y,z);
            float v = speed[A][f];
            if (weight[A][f] != 0) {
                const size_t p = padded(x,y,z);
                v -= (pressure[p]-pressure[p-back])/h[A];
            }
            good = good && std::isfinite(v);
            v = std::min(std::max(v,-maximumSpeed),maximumSpeed);
            fastest = std::max(fastest,std::abs(v));
            speed[A][f] = v;
        }
        most = std::max(most,double(fastest/h[A]));
        return good;
    }

    // Two steps: carry the values along, then carry them back, and take out half of the error that shows.
    template<int A> static V3 place(int x, int y, int z) { return {float(x)+(A==0?0:.5f), float(y)+(A==1?0:.5f), float(z)+(A==2?0:.5f)}; }
    template<int A> void traceSpeed(int z0, int z1) {
        const int last = A==2 && z1==nz ? nz+1 : z1;
        for (int z=z0; z<last; ++z) for (int y=0; y<along(A); ++y) for (int x=0; x<across(A); ++x) {
            const V3 q = follow(place<A>(x,y,z),-dt);
            trace[face(A,x,y,z)] = {q.x,q.y,q.z,speedAt<A>(q.x,q.y,q.z)};
        }
    }
    template<int A> void advectSpeed(int z0, int z1) {
        const int last = A==2 && z1==nz ? nz+1 : z1, w = across(A), d = along(A), l = deep(A);
        const size_t line = size_t(w), plane = line*size_t(d);
        for (int z=z0; z<last; ++z) for (int y=0; y<d; ++y) for (int x=0; x<w; ++x) {
            const size_t f = face(A,x,y,z);
            const V4 t = trace[f];
            const V3 q = follow(place<A>(x,y,z),dt), o = place<A>(0,0,0);
            float a = q.x-o.x, b = q.y-o.y, c = q.z-o.z;
            const int i = split(a,w), j = split(b,d), k = split(c,l);
            const float back = carried(face(A,i,j,k),line,plane,a,b,c);
            a = t.x-o.x; b = t.y-o.y; c = t.z-o.z;
            const int i0 = split(a,w), j0 = split(b,d), k0 = split(c,l);
            const float* v = speed[A].data()+face(A,i0,j0,k0);
            const float least = std::min({v[0],v[1],v[line],v[line+1],v[plane],v[plane+1],v[plane+line],v[plane+line+1]});
            const float most = std::max({v[0],v[1],v[line],v[line+1],v[plane],v[plane+1],v[plane+line],v[plane+line+1]});
            speedNext[A][f] = std::min(std::max(t.w+.5f*(speed[A][f]-back),least),most);
        }
    }
    float carried(size_t i, size_t line, size_t plane, float x, float y, float z) const {
        const V4* t = trace.data()+i;
        auto pair = [&](const V4* p) { return p[0].w*(1-x)+p[1].w*x; };
        return (pair(t)*(1-y)+pair(t+line)*y)*(1-z) + (pair(t+plane)*(1-y)+pair(t+plane+line)*y)*z;
    }

    void traceSmoke(int z0, int z1) {
        size_t i = cell(0,0,z0);
        for (int z=z0; z<z1; ++z) for (int y=0; y<ny; ++y) for (int x=0; x<nx; ++x, ++i) {
            work[i] = {}; trace[i] = {};
            if (hasSolid && solid[i]) continue;
            const V3 q = follow(place<3>(x,y,z),-dt);
            if (outside(q)) continue;
            // 1 can be corrected. 2 lies beside a solid and cannot.
            trace[i] = {q.x,q.y,q.z,gasAt(gas,q,work[i]) ? 1.f : 2.f};
        }
    }
    void advectSmoke(int z0, int z1) {
        const float fade = std::exp(-s.fade*dt), cool = std::exp(-s.cooling*dt), dim = std::exp(-6*dt);
        const size_t line = size_t(nx), plane = line*size_t(ny);
        size_t i = cell(0,0,z0);
        for (int z=z0; z<z1; ++z) for (int y=0; y<ny; ++y) for (int x=0; x<nx; ++x, ++i) {
            V4 v = work[i];
            const V4 t = trace[i];
            if (t.w == 1) {
                const V3 q = follow(place<3>(x,y,z),dt);
                V4 back;
                if (!outside(q) && gasAt(work,q,back)) {
                    float a = t.x-.5f, b = t.y-.5f, c = t.z-.5f;
                    const int i0 = split(a,nx), j0 = split(b,ny), k0 = split(c,nz);
                    const V4* g = gas.data()+cell(i0,j0,k0);
                    const V4 least = low(low(low(g[0],g[1]),low(g[line],g[line+1])),low(low(g[plane],g[plane+1]),low(g[plane+line],g[plane+line+1])));
                    const V4 most = high(high(high(g[0],g[1]),high(g[line],g[line+1])),high(high(g[plane],g[plane+1]),high(g[plane+line],g[plane+line+1])));
                    v = low(high(v+(gas[i]-back)*.5f,least),most);
                }
            }
            const float burnt = v.y > .05f ? std::min(v.z,s.burn*dt) : 0;
            v = {std::min(maximumDensity,(v.x+.3f*burnt)*fade), std::min(1.f,(v.y+burnt)*cool), v.z-burnt, std::min(1.f,v.w*dim+2*burnt)};
            // Traces that nobody can see would keep every cell busy.
            gasNext[i] = {v.x<1e-5f ? 0 : v.x, v.y<1e-5f ? 0 : v.y, v.z<1e-5f ? 0 : v.z, v.w<1e-5f ? 0 : v.w};
        }
    }

    void write(uint32_t* cells, int z0, int z1) const {
        auto byte = [](float v) { return uint32_t(std::min(std::max(v,0.f),1.f)*255+.5f); };
        for (size_t i=cell(0,0,z0), end=cell(0,0,z1); i<end; ++i) {
            const V4& g = gas[i];
            const uint32_t flame = byte(g.w);
            const bool thin = !(g.x >= .002f);
            if (thin && !flame) { cells[i] = 0; continue; }
            const _Float16 half = thin ? _Float16(0) : _Float16(g.x);
            uint16_t bits;
            std::memcpy(&bits,&half,2);
            cells[i] = uint32_t(bits) | byte(g.y) << 16 | flame << 24;
        }
    }
};

PGStatus pg_gas_create(const PGGasSettings* settings, PGGas** out) {
    if (!settings || !out) return PG_ERR_INVALID_ARGUMENT;
    *out = nullptr;
    const auto& s = *settings;
    auto within = [](float v, float a, float b) { return v >= a && v <= b; };
    for (int n : {s.nx,s.ny,s.nz}) if (n < 2 || n > 1024) return PG_ERR_INVALID_ARGUMENT;
    if (size_t(s.nx)*size_t(s.ny)*size_t(s.nz) > (size_t(1) << 24)) return PG_ERR_LIMIT_EXCEEDED;
    for (float h : s.cell) if (!within(h,1e-6f,1e6f)) return PG_ERR_INVALID_ARGUMENT;
    if (!within(s.buoyancy,-1e4f,1e4f) || !within(s.weight,-1e4f,1e4f)) return PG_ERR_INVALID_ARGUMENT;
    for (float v : {s.swirl,s.turbulence,s.fade,s.cooling,s.burn}) if (!within(v,0,1e4f)) return PG_ERR_INVALID_ARGUMENT;
    try { *out = new PGGas(s); return PG_OK; }
    catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

void pg_gas_destroy(PGGas* gas) { delete gas; }

PGStatus pg_gas_clear_sources(PGGas* gas) {
    if (!gas) return PG_ERR_INVALID_ARGUMENT;
    gas->clearSources();
    return PG_OK;
}

PGStatus pg_gas_add_source(PGGas* gas, const PGGasSource* m) {
    if (!gas || !m || !m->points || (m->triangleCount && !m->triangles) || m->triangleCount > (size_t(1) << 28)) return PG_ERR_INVALID_ARGUMENT;
    for (size_t i=0; i<m->pointCount*3; ++i) if (!(std::abs(m->points[i]) <= 1e12)) return PG_ERR_NONFINITE;
    if (m->velocities) for (size_t i=0; i<m->pointCount*3; ++i) if (!(std::abs(m->velocities[i]) <= 1e12f)) return PG_ERR_NONFINITE;
    for (size_t i=0; i<m->triangleCount*3; ++i)
        if (m->triangles[i] < 0 || size_t(m->triangles[i]) >= m->pointCount) return PG_ERR_INVALID_ARGUMENT;
    for (float v : {m->smoke,m->heat,m->fuel,m->speed,m->inherit}) if (!(std::abs(v) <= 1e5f)) return PG_ERR_INVALID_ARGUMENT;
    if (!m->triangleCount) return PG_OK;
    try { gas->addSource(*m); return PG_OK; }
    catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

PGStatus pg_gas_finish_sources(PGGas* gas) {
    if (!gas) return PG_ERR_INVALID_ARGUMENT;
    try { gas->finishSources(); return PG_OK; }
    catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

PGStatus pg_gas_begin_step(PGGas* gas, float seconds, double time, const float up[3]) {
    if (!gas || !up || !(seconds > 0 && seconds <= 10) || !std::isfinite(time)) return PG_ERR_INVALID_ARGUMENT;
    for (int a=0; a<3; ++a) if (!(std::abs(up[a]) <= 2)) return PG_ERR_INVALID_ARGUMENT;
    gas->dt = seconds;
    gas->time = time;
    std::copy(up,up+3,gas->up);
    for (int k=0; k<5; ++k) gas->turn[k] = gas->waves[k].phase + float(std::fmod(time*double(gas->waves[k].rate),6.283185307179586));
    return PG_OK;
}

PGStatus pg_gas_balance(PGGas* gas) {
    if (!gas) return PG_ERR_INVALID_ARGUMENT;
    try { gas->balance(); return PG_OK; }
    catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

PGStatus pg_gas_end_step(PGGas* gas) {
    if (!gas) return PG_ERR_INVALID_ARGUMENT;
    for (int a=0; a<3; ++a) gas->speed[a].swap(gas->speedNext[a]);
    gas->gas.swap(gas->gasNext);
    return PG_OK;
}

PGStatus pg_gas_pass(PGGas* gas, PGGasPass pass, int32_t from, int32_t to, void* cells, double* maximum) {
    if (!gas || from < 0 || to > gas->nz || from >= to) return PG_ERR_INVALID_ARGUMENT;
    double most = 0;
    bool good = true;
    switch (pass) {
    case PG_GAS_EMIT: gas->emit(from,to); break;
    case PG_GAS_CURL: gas->curl(from,to); break;
    case PG_GAS_FORCE: gas->force(from,to); break;
    case PG_GAS_ACCELERATE: gas->accelerate<0>(from,to); gas->accelerate<1>(from,to); gas->accelerate<2>(from,to); break;
    case PG_GAS_DIVERGENCE: gas->divergence(from,to); break;
    case PG_GAS_RED: gas->relax(0,from,to); break;
    case PG_GAS_BLACK: gas->relax(1,from,to); break;
    case PG_GAS_RESIDUAL: most = gas->residual(from,to); break;
    case PG_GAS_PROJECT:
        good = gas->project<0>(from,to,most);
        good = gas->project<1>(from,to,most) && good;
        good = gas->project<2>(from,to,most) && good;
        break;
    case PG_GAS_TRACE_X: gas->traceSpeed<0>(from,to); break;
    case PG_GAS_ADVECT_X: gas->advectSpeed<0>(from,to); break;
    case PG_GAS_TRACE_Y: gas->traceSpeed<1>(from,to); break;
    case PG_GAS_ADVECT_Y: gas->advectSpeed<1>(from,to); break;
    case PG_GAS_TRACE_Z: gas->traceSpeed<2>(from,to); break;
    case PG_GAS_ADVECT_Z: gas->advectSpeed<2>(from,to); break;
    case PG_GAS_TRACE_SMOKE: gas->traceSmoke(from,to); break;
    case PG_GAS_ADVECT_SMOKE: gas->advectSmoke(from,to); break;
    case PG_GAS_WRITE:
        if (!cells) return PG_ERR_INVALID_ARGUMENT;
        gas->write(static_cast<uint32_t*>(cells),from,to);
        break;
    default: return PG_ERR_INVALID_ARGUMENT;
    }
    if (maximum) *maximum = most;
    return good ? PG_OK : PG_ERR_NONFINITE;
}
