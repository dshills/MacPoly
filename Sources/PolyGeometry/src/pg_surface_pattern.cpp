#include "poly_surface_pattern.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <type_traits>

// Just enough of the Metal language to compile the patterns of the shader unchanged.
namespace {

typedef uint32_t uint;
typedef float float2 __attribute__((ext_vector_type(2)));
typedef float float3 __attribute__((ext_vector_type(3)));
typedef float float4 __attribute__((ext_vector_type(4)));
struct float4x4 {
    float4 columns[4];
    const float4 &operator[](int i) const { return columns[i]; }
};

template <typename T> constexpr int width = 1;
template <> constexpr int width<float2> = 2;
template <> constexpr int width<float3> = 3;

inline float2 make2(float x) { return x; }
inline float2 make2(float x, float y) { float2 v; v.x = x; v.y = y; return v; }
inline float3 make3(float x) { return x; }
inline float3 make3(float x, float y, float z) { float3 v; v.x = x; v.y = y; v.z = z; return v; }

template <typename F> inline float each(float a, F f) { return f(a); }
template <typename V, typename F> requires(width<V> > 1) inline V each(V a, F f) {
    for (int i = 0; i < width<V>; i++) a[i] = f(a[i]);
    return a;
}
// A number beside a vector counts for every part of it.
template <typename V> inline float part(const V &v, int i) { if constexpr (width<V> > 1) return v[i]; else return static_cast<float>(v); }
template <typename A, typename... B> struct Widest { using type = A; };
template <typename A, typename B, typename... C> struct Widest<A, B, C...> {
    using type = typename Widest<std::conditional_t<(width<B> > width<A>), B, A>, C...>::type;
};
template <typename F, typename... A> inline auto join(F f, const A &...a) {
    using V = typename Widest<std::conditional_t<std::is_arithmetic_v<A>, float, A>...>::type;
    if constexpr (width<V> > 1) {
        V v = 0;
        for (int i = 0; i < width<V>; i++) v[i] = f(part(a, i)...);
        return v;
    } else {
        return f(static_cast<float>(a)...);
    }
}

#define EACH(name, expression) template <typename V> inline V name(V v) { return each(v, [](float x) -> float { return expression; }); }
EACH(floor, std::floor(x))
EACH(fract, std::min(x - std::floor(x), 0x1.fffffep-1f))
EACH(abs, std::fabs(x))
EACH(sin, std::sin(x))
EACH(cos, std::cos(x))
EACH(exp, std::exp(x))
EACH(sqrt, std::sqrt(x))
EACH(rsqrt, 1.0f / std::sqrt(x))
EACH(saturate, std::fmin(std::fmax(x, 0.0f), 1.0f))
#undef EACH
template <typename A, typename B> inline auto min(A a, B b) { return join([](float x, float y) { return std::fmin(x, y); }, a, b); }
template <typename A, typename B> inline auto max(A a, B b) { return join([](float x, float y) { return std::fmax(x, y); }, a, b); }
template <typename A, typename B> inline auto fmod(A a, B b) { return join([](float x, float y) { return std::fmod(x, y); }, a, b); }
template <typename A, typename B> inline auto pow(A a, B b) { return join([](float x, float y) { return std::pow(x, y); }, a, b); }
template <typename A, typename B> inline auto step(A edge, B b) { return join([](float e, float x) { return x < e ? 0.0f : 1.0f; }, edge, b); }
inline float atan2(float y, float x) { return std::atan2(y, x); }
template <typename A, typename B, typename C> inline auto mix(A a, B b, C t) { return join([](float x, float y, float k) { return x + (y - x) * k; }, a, b, t); }
template <typename A, typename B, typename C> inline auto clamp(A a, B low, C high) {
    return join([](float x, float l, float h) { return std::fmin(std::fmax(x, l), h); }, a, low, high);
}
template <typename A, typename B, typename C> inline auto smoothstep(A low, B high, C v) {
    return join([](float l, float h, float x) {
        const float t = std::fmin(std::fmax((x - l) / (h - l), 0.0f), 1.0f);
        return t * t * (3.0f - 2.0f * t);
    }, low, high, v);
}
template <typename V> inline float dot(V a, V b) {
    float sum = 0;
    for (int i = 0; i < width<V>; i++) sum += a[i] * b[i];
    return sum;
}
template <typename V> inline float length(V v) { return std::sqrt(dot(v, v)); }
template <typename V> inline V normalize(V v) { return v / length(v); }

#define thread
#define float2(...) make2(__VA_ARGS__)
#define float3(...) make3(__VA_ARGS__)
#include "pg_surface_pattern_shader.hpp"
#undef float3
#undef float2
#undef thread

inline float3 read(const float v[3]) { return make3(v[0], v[1], v[2]); }
inline void write(float3 v, float out[3]) { out[0] = v.x; out[1] = v.y; out[2] = v.z; }

} // namespace

extern "C" void pg_surface_pattern_color(uint32_t code, float scale, const float position[3], float color[3], float *roughness, float glow[3]) {
    float3 base = read(color);
    write(applyProceduralSurfacePattern(code, scale, read(position), base, *roughness), glow);
    write(base, color);
}

extern "C" void pg_surface_pattern_bump(uint32_t code, float scale, const float position[3], const float facing[3], float normal[3]) {
    float4x4 still = {};
    for (int i = 0; i < 3; i++) still.columns[i][i] = 1;
    write(applyProceduralSurfaceBump(code, scale, read(position), still, read(normal), read(facing)), normal);
}
