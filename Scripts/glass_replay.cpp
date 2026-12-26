// Runs the live view's glass code from MacPolyShaders.metal on the processor. Start it with glass_replay.py, which cuts out that
// code. The scenes are those of TintDepthTests (jar and sign) and PondEdgeTests, and a harder pond with blocks up to the surface.
// No sky, no reflections, no smoothing: it shows where the view through the glass leads, not how the picture looks.
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
typedef unsigned uint;
typedef float float2 __attribute__((ext_vector_type(2)));
typedef float float3 __attribute__((ext_vector_type(3)));
typedef float float4 __attribute__((ext_vector_type(4)));
typedef int int2 __attribute__((ext_vector_type(2)));
inline float2 mk2(float a) { return (float2){a, a}; }
inline float2 mk2(float a, float b) { return (float2){a, b}; }
inline float3 mk3(float a) { return (float3){a, a, a}; }
inline float3 mk3(float a, float b, float c) { return (float3){a, b, c}; }
inline float3 mk3(float2 a, float b) { return (float3){a.x, a.y, b}; }
inline float4 mk4(float a) { return (float4){a, a, a, a}; }
inline float4 mk4(float a, float b, float c, float d) { return (float4){a, b, c, d}; }
inline float4 mk4(float2 a, float b, float c) { return (float4){a.x, a.y, b, c}; }
inline float4 mk4(float3 a, float b) { return (float4){a.x, a.y, a.z, b}; }
inline float dot(float2 a, float2 b) { return a.x * b.x + a.y * b.y; }
inline float dot(float3 a, float3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline float3 cross(float3 a, float3 b) { return mk3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x); }
inline float length(float2 a) { return sqrtf(dot(a, a)); }
inline float length(float3 a) { return sqrtf(dot(a, a)); }
inline float2 normalize(float2 a) { return a / length(a); }
inline float3 normalize(float3 a) { return a / length(a); }
inline float distance(float3 a, float3 b) { return length(a - b); }
inline float max(float a, float b) { return fmaxf(a, b); }
inline float min(float a, float b) { return fminf(a, b); }
inline float2 max(float2 a, float2 b) { return mk2(max(a.x, b.x), max(a.y, b.y)); }
inline float2 min(float2 a, float2 b) { return mk2(min(a.x, b.x), min(a.y, b.y)); }
inline float2 abs(float2 a) { return mk2(fabsf(a.x), fabsf(a.y)); }
inline float saturate(float a) { return min(max(a, 0), 1); }
inline float clamp(float a, float b, float c) { return min(max(a, b), c); }
inline float2 clamp(float2 a, float2 b, float2 c) { return min(max(a, b), c); }
inline bool all(int2 a) { return a.x && a.y; }
inline float2 select(float2 a, float2 b, int2 c) { return mk2(c.x ? b.x : a.x, c.y ? b.y : a.y); }
inline float mix(float a, float b, float t) { return a + (b - a) * t; }
inline float3 mix(float3 a, float3 b, float t) { return a + (b - a) * t; }
inline float smoothstep(float a, float b, float x) {
    x = saturate((x - a) / (b - a));
    return x * x * (3 - 2 * x);
}
typedef int sampler;
inline float3 refract(float3 I, float3 N, float e) {
    float d = dot(N, I), k = 1 - e * e * (1 - d * d);
    return k < 0 ? mk3(0) : e * I - (e * d + sqrtf(k)) * N;
}
inline float3 reflect(float3 I, float3 N) { return I - 2 * dot(N, I) * N; }
inline float3 safeNormalize(float3 a, float3 b) {
    float l = length(a);
    return l > 1e-6f ? a / l : b;
}
struct Lv {
    float v;
};
inline Lv level(float v) { return {v}; }
template <class T> struct texture2d {
    int w, h;
    std::vector<float4> store;
    float4 *d;
    float4 at(int x, int y) const {
        x = x < 0 ? 0 : x >= w ? w - 1 : x;
        y = y < 0 ? 0 : y >= h ? h - 1 : y;
        return d[y * w + x];
    }
    float4 sample(int s, float2 u, Lv = Lv{0}) const {
        if (!s)
            return at(floorf(u.x * w), floorf(u.y * h));
        float x = u.x * w - .5f, y = u.y * h - .5f;
        int i = floorf(x), j = floorf(y);
        x -= i;
        y -= j;
        return (at(i, j) * (1 - x) + at(i + 1, j) * x) * (1 - y) + (at(i, j + 1) * (1 - x) + at(i + 1, j + 1) * x) * y;
    }
};
template <class T> struct depth2d {
    int w, h;
    std::vector<float> store;
    float *d;
    float sample(int, float2 u) const {
        int x = floorf(u.x * w), y = floorf(u.y * h);
        x = x < 0 ? 0 : x >= w ? w - 1 : x;
        y = y < 0 ? 0 : y >= h ? h - 1 : y;
        return d[y * w + x];
    }
};
struct M {
    float4 c[4];
    const float4 &operator[](int i) const { return c[i]; }
};
inline float4 operator*(const M &m, float4 v) { return m.c[0] * v.x + m.c[1] * v.y + m.c[2] * v.z + m.c[3] * v.w; }
struct FrameUniforms {
    M viewProjMatrix, invViewProjMatrix;
    float4 viewportParams;
};
#define float2(...) mk2(__VA_ARGS__)
#define float3(...) mk3(__VA_ARGS__)
#define float4(...) mk4(__VA_ARGS__)
#define constant const
#define thread
#include "glass_part.h"
struct Hit {
    float t;
    float3 n;
    float3 c;
};
struct Box {
    float3 lo, hi, c;
};
static void ray(const Box &b, float3 o, float3 d, float &t0, float &t1, float3 &n0, float3 &n1) {
    t0 = -1e9;
    t1 = 1e9;
    for (int i = 0; i < 3; i++) {
        float a = (b.lo[i] - o[i]) / d[i], e = (b.hi[i] - o[i]) / d[i];
        float3 na = mk3(0), ne = mk3(0);
        na[i] = -1;
        ne[i] = 1;
        if (a > e) {
            std::swap(a, e);
            std::swap(na, ne);
        }
        if (a > t0) {
            t0 = a;
            n0 = na;
        }
        if (e < t1) {
            t1 = e;
            n1 = ne;
        }
    }
}
static void cyl(float3 o, float3 d, float r, float h, float &t0, float &t1, float3 &n0, float3 &n1) {
    t0 = -1e9;
    t1 = 1e9;
    auto pl = [&](float3 n, float k) {
        float dn = dot(n, d), t = (k - dot(n, o)) / dn;
        if (dn < 0) {
            if (t > t0) {
                t0 = t;
                n0 = n;
            }
        } else if (t < t1) {
            t1 = t;
            n1 = n;
        }
    };
    for (int i = 0; i < 72; i++) {
        float a = (i + .5f) / 72 * 2 * M_PI;
        pl(mk3(cosf(a), 0, -sinf(a)), r * cosf(M_PI / 72));
    }
    pl(mk3(0, 1, 0), h);
    pl(mk3(0, -1, 0), 0);
}
// Corners shared by side and lid carry the average of both normals, as in the test's jar.
static float3 soften(float3 q, float3 n) {
    float R = sqrtf(q.x * q.x + q.z * q.z);
    float3 rad = mk3(q.x / max(R, 1e-6f), 0, q.z / max(R, 1e-6f));
    if (fabsf(n.y) < .5f)
        return normalize(rad * .707f + mk3(0, 1.414f * (q.y - .5f), 0));
    return normalize(n * mix(1, .707f, R / .5f) + rad * (.707f * R / .5f));
}
struct Out {
    std::vector<float3> px;
    std::vector<char> glass;
};
static Out render(float3 eye, float3 target, float tanH, int W, std::vector<Box> bs, int kind, Box water, float ior, float3 sky,
                  int smoothN) {
    float3 z = normalize(eye - target), x = normalize(cross(mk3(0, 1, 0), z)), y = cross(z, x);
    float n = .05, f = 100;
    FrameUniforms F;
    M p;
    float s = 1 / tanH;
    float A = f / (n - f), B = n * f / (n - f); // clip = (s vx, s vy, A vz + B, -vz)
    for (int i = 0; i < 3; i++)
        F.viewProjMatrix.c[i] = mk4(s * x[i], s * y[i], A * z[i], -z[i]);
    F.viewProjMatrix.c[3] = mk4(0, 0, B, 0);
    // inverse: w=1/( (zndc... ) do it directly: world = R*(cx/s, cy/s, -cw), cw from cz = -A*cw + B -> for clip (cx,cy,cz,1)*w. As
    // a matrix on (ndc,1): pos.xyz = x*nx/s+y*ny/s - z ; pos.w = (nz + A)/B
    F.invViewProjMatrix.c[0] = mk4(x / s, 0);
    F.invViewProjMatrix.c[1] = mk4(y / s, 0);
    F.invViewProjMatrix.c[2] = mk4(0, 0, 0, 1 / B);
    F.invViewProjMatrix.c[3] = mk4(-z, A / B);
    F.viewportParams = mk4(W, W, 0, 0);
    std::vector<float4> s0(W * W), s1(W * W, mk4(0));
    std::vector<float> s2(W * W, 1.f), s3(W * W, 1.f);
    texture2d<float> beh{W, W, {}, s0.data()}, en{W, W, {}, s1.data()};
    depth2d<float> bd{W, W, {}, s2.data()}, ed{W, W, {}, s3.data()};
    std::vector<float> fd(W * W, 1);
    std::vector<float3> fn(W * W), fp(W * W);
    auto zof = [&](float3 q) {
        float4 c = F.viewProjMatrix * mk4(q, 1);
        return c.z / c.w;
    };
    for (auto &b : bs) {
        b.lo -= eye;
        b.hi -= eye;
    }
    water.lo -= eye;
    water.hi -= eye;
    for (int j = 0; j < W; j++)
        for (int i = 0; i < W; i++) {
            float2 uv = mk2((i + .5f) / W, (j + .5f) / W);
            float3 d = normalize(clearToWorld(F, uv, .5f));
            int k = j * W + i;
            beh.d[k] = mk4(sky, 1);
            float best = 1e9;
            for (auto &b : bs) {
                float a, e;
                float3 m, o;
                ray(b, mk3(0), d, a, e, m, o);
                if (a < e && a > 0 && a < best) {
                    best = a;
                    beh.d[k] = mk4(b.c, 1);
                    bd.d[k] = zof(d * a);
                }
            }
            float a, e;
            float3 m, o;
            if (kind == 0)
                cyl(eye, d, .5, 1, a, e, m, o);
            else
                ray(water, mk3(0), d, a, e, m, o);
            if (kind >= 0 && a < e && a > 0) {
                float ze = zof(d * e);
                en.d[k] = mk4(o, 1);
                ed.d[k] = ze;
                fd[k] = zof(d * a);
                if (kind == 0 && smoothN == 2)
                    en.d[k] = mk4(soften(d * e + eye, o), 1);
                fn[k] = m;
                fp[k] = d * a;
            }
        }
    Out r;
    r.px.resize(W * W);
    r.glass.assign(W * W, 0);
    ClearScene cs;
    cs.ground = mk4(0, 0, 1, 0);
    for (int j = 0; j < W; j++)
        for (int i = 0; i < W; i++) {
            int k = j * W + i;
            r.px[k] = beh.d[k].xyz;
            if (fd[k] >= 1 || fd[k] >= bd.d[k])
                continue;
            r.glass[k] = 1;
            float3 V = normalize(-fp[k]), N = fn[k];
            if (smoothN == 2 && kind == 0)
                N = soften(fp[k] + eye, N);
            else if (smoothN && fabsf(N.y) < .5f) {
                float3 q = fp[k] + eye;
                N = normalize(mk3(q.x, 0, q.z));
            }
            float3 lv;
            float deep;
            float4 q = lightThroughGlass(F, cs, beh, bd, en, ed, fp[k], mk4(i + .5f, j + .5f, fd[k], 1), V, N, fn[k], true, 1, ior,
                                         .02, lv, deep);
            r.px[k] = mix(sky, q.xyz, q.w);
        }
    return r;
}
static int s8(float v) {
    v = saturate(v);
    return 255 * (v <= .0031308f ? 12.92f * v : 1.055f * powf(v, 1 / 2.4f) - .055f) + .5f;
}
static void save(const char *n, Out &o, int W) {
    FILE *f = fopen(n, "wb");
    if (!f)
        std::exit(2);
    fprintf(f, "P6\n%d %d\n255\n", W, W);
    for (auto &p : o.px) {
        unsigned char c[3] = {(unsigned char)s8(p.x), (unsigned char)s8(p.y), (unsigned char)s8(p.z)};
        fwrite(c, 1, 3, f);
    }
    fclose(f);
}
static Box at(float3 s, float3 p, float3 c) { return {p - s * .5f, p + s * .5f, c}; }
int main(int argc, char **argv) {
    if (argc != 2)
        return 2;
    std::string tag = argv[1];
    for (int sm = 0; sm < 3; sm++) {
        std::vector<Box> b = {at(mk3(12, 12, .1), mk3(0, 0, -5), mk3(.6)), at(mk3(12, 12, .1), mk3(0, 0, 5), mk3(.6)),
                              at(mk3(.16, .16, .01), mk3(0, .4, .54), mk3(0, 3, 0))};
        auto green = [](Out &o) {
            int n = 0;
            for (auto &p : o.px)
                n += s8(p.y) > s8(p.x) + 60;
            return n;
        };
        Out bare = render(mk3(0, 1.2, 3.8), mk3(0, .4, 0), 18 / 60.f, 128, b, -1, {}, 1.5, mk3(.3), sm),
            dr = render(mk3(0, 1.2, 3.8), mk3(0, .4, 0), 18 / 60.f, 128, b, 0, {}, 1.5, mk3(.3), sm);
        printf("%s sign smooth=%d: bare %d, glass %d (limit %d)\n", tag.c_str(), sm, green(bare), green(dr),
               green(bare) * 5 / 4 + 4);
        if (tag == "now" && (!green(bare) || !green(dr) || green(dr) > green(bare) * 5 / 4 + 4))
            return 1;
        int W = 512;
        Out big = render(mk3(0, 1.2, 3.8), mk3(0, .4, 0), 18 / 60.f, W, b, 0, {}, 1.5, mk3(.3), sm);
        save(("sign-" + tag + std::to_string(sm) + ".ppm").c_str(), big, W);
        // other places of a sign
        for (float a : {.3f, .8f, 1.3f})
            for (float y : {.15f, .7f}) {
                auto c = b;
                c[2] = at(mk3(.12, .12, .12), mk3(sinf(a) * .62f, y, cosf(a) * .62f), mk3(0, 3, 0));
                Out u = render(mk3(0, 1.2, 3.8), mk3(0, .4, 0), .3, 256, c, -1, {}, 1.5, mk3(.3), sm),
                    v = render(mk3(0, 1.2, 3.8), mk3(0, .4, 0), .3, 256, c, 0, {}, 1.5, mk3(.3), sm);
                printf("  turned %.1f high %.2f: %d -> %d\n", a, y, green(u), green(v));
            }
    }
    {
        std::vector<Box> b = {at(mk3(6, .6, 1), mk3(0, -.3, 1.5), mk3(.03, .5, .03)),
                              at(mk3(6, .6, 1), mk3(0, -.3, -1.5), mk3(.03, .5, .03)),
                              at(mk3(6, .1, 3.8), mk3(0, -.5, 0), mk3(.6, .02, .02))};
        for (int n = 0; n < 10; n++)
            b.push_back(at(mk3(6, .02, .1), mk3(0, -.45, -.9 + n * .2), mk3(.9)));
        // pebbles that nearly reach the surface
        auto c = b;
        for (int n = 0; n < 14; n++)
            c.push_back(at(mk3(.18, .2 + .024 * n, .18), mk3(-.95 + (n % 5) * .45, -.45 + .1 + .012 * n, -.7 + (n / 5) * .5),
                           mk3(.2, .2, .7)));
        Out o = render(mk3(0, 1.6, 4), mk3(0, -.1, 0), tanf(.4), 384, b, 1, at(mk3(2.4, .35, 2), mk3(0, -.225, 0), mk3(0)), 1.33,
                       mk3(.3), 0);
        save(("pond-" + tag + ".ppm").c_str(), o, 384);
        Out e = render(mk3(0, 1.6, 4), mk3(0, -.1, 0), tanf(.4), 384, c, 1, at(mk3(2.4, .35, 2), mk3(0, -.225, 0), mk3(0)), 1.33,
                       mk3(.3), 0);
        save(("stones-" + tag + ".ppm").c_str(), e, 384);
        std::vector<Box> d = {at(mk3(6, .1, 4), mk3(0, -.5, 0), mk3(.6, .02, .02))};
        for (int n = 0; n < 60; n++)
            d.push_back(at(mk3(6, .02, .02), mk3(0, -.45, -1 + n * .04), mk3(.9)));
        Out g = render(mk3(0, 1.2, 1.6), mk3(0, -.1, -.6), tanf(.4), 384, d, 1, at(mk3(5, .35, 3), mk3(0, -.225, 0), mk3(0)), 1.33,
                       mk3(.3), 0);
        save(("edge-" + tag + ".ppm").c_str(), g, 384);
    }
}
