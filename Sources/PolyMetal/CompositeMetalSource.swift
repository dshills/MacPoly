enum CompositeMetalSource {
    static let kernel = #"""
#include <metal_stdlib>
using namespace metal;

struct CompositeParameters {
    int4 output;
    int4 canvas;
    int4 windows[4];
    uint4 offsets;
    uint4 mode;
    float4 a;
    float4 b;
    float4 c;
    float4 d;
};

inline uint address_of(int2 point, uint slot, constant CompositeParameters& p) {
    int4 window = p.windows[slot];
    uint2 pixel = uint2(point - window.xy);
    return p.offsets[slot] + pixel.y * uint(window.z) + pixel.x;
}

inline float4 read_pixel(device const float4 *source, int2 point, uint slot,
                         constant CompositeParameters& p, bool clamped = false) {
    if (clamped) point = clamp(point, int2(0), p.canvas.xy - 1);
    int4 window = p.windows[slot];
    if (any(point < window.xy) || any(point >= window.xy + window.zw)) return float4(0);
    return source[address_of(point, slot, p)];
}

inline float4 bilinear(device const float4 *source, float2 point,
                       constant CompositeParameters& p, bool clamped) {
    if (!all(isfinite(point))) return float4(0);
    point = clamp(point, float2(-1), float2(p.canvas.xy));
    int2 origin = int2(floor(point));
    float2 w = point - float2(origin);
    float4 a = read_pixel(source, origin, 0, p, clamped);
    float4 b = read_pixel(source, origin + int2(1,0), 0, p, clamped);
    float4 c = read_pixel(source, origin + int2(0,1), 0, p, clamped);
    float4 d = read_pixel(source, origin + int2(1,1), 0, p, clamped);
    return (a + (b-a) * w.x) * (1.0f-w.y) + (c + (d-c) * w.x) * w.y;
}

inline float4 over_pixel(float4 front, float4 back) {
    return front + back * (1.0f - front.a);
}

inline float3 guide_direction(float3 v) {
    float n = dot(v,v);
    return n > 1e-8f ? v / sqrt(n) : float3(0);
}

inline float4 denoise_pixel(device const float4 *source, int2 point, constant CompositeParameters& p) {
    float4 center = read_pixel(source,point,0,p);
    if (p.a.x == 0) return center;
    if (center.a <= 0) return float4(0);
    if (center.a < 1e-8f) return center;
    float3 c = center.rgb / center.a;
    float peak = max(abs(c.r),max(abs(c.g),abs(c.b)));
    float3 a = p.mode.z ? read_pixel(source,point,p.mode.z,p).rgb : float3(0);
    float3 n = p.mode.w ? guide_direction(read_pixel(source,point,p.mode.w,p).rgb) : float3(0);
    float high = max(c.r,max(c.g,c.b));
    if (p.a.y != 0 && high > 0.15f && any(n != 0.0f)) {
        float brightest = 0;
        float4 neighbors = 0;
        int matches = 0;
        for (int y=max(0,point.y-1); y<=min(p.canvas.y-1,point.y+1); ++y) {
            for (int x=max(0,point.x-1); x<=min(p.canvas.x-1,point.x+1); ++x) {
                int2 at = int2(x,y);
                if (all(at == point)) continue;
                float4 q = read_pixel(source,at,0,p);
                if (q.a < 1e-8f) continue;
                brightest = max(brightest,max(q.r,max(q.g,q.b)) / q.a);
                float3 da = read_pixel(source,at,p.mode.z,p).rgb-a;
                float3 other = guide_direction(read_pixel(source,at,p.mode.w,p).rgb);
                if (abs(q.a-center.a)<0.01f && dot(da,da)<0.01f && dot(other,n)>0.97f) {
                    neighbors += q;
                    ++matches;
                }
            }
        }
        if (matches>=6 && high>2.5f*brightest+0.08f) {
            float3 replacement = neighbors.rgb * (center.a/neighbors.a);
            return float4(center.rgb*(1.0f-p.a.x)+replacement*p.a.x,center.a);
        }
    }
    int radius = int(p.mode.y);
    float spatial = 2.0f / float(radius*radius);
    float4 sum = center;
    int2 lower = max(int2(0),point-radius);
    int2 upper = min(p.canvas.xy-1,point+radius);
    for (int j = lower.y; j <= upper.y; ++j) {
        for (int i = lower.x; i <= upper.x; ++i) {
            int2 q = int2(i,j);
            if (all(q == point)) continue;
            float4 sample = read_pixel(source,q,0,p);
            if (sample.a < 1e-8f) continue;
            float3 color = sample.rgb / sample.a;
            float otherPeak = max(abs(color.r),max(abs(color.g),abs(color.b)));
            float3 delta = (color-c) / max(0.125f,min(peak,otherPeak));
            float opacity = sample.a - center.a;
            int2 d = point-q;
            float metric = spatial * float(d.x*d.x + d.y*d.y);
            metric += 3.0f * dot(delta,delta) + 8.0f * opacity * opacity;
            if (p.mode.z) {
                float3 da = read_pixel(source,q,p.mode.z,p).rgb - a;
                metric += 24.0f * dot(da,da);
            }
            if (p.mode.w) {
                float3 dn = guide_direction(read_pixel(source,q,p.mode.w,p).rgb) - n;
                metric += 12.0f * dot(dn,dn);
            }
            sum += sample * exp(-metric);
        }
    }
    float3 filtered = sum.rgb * (center.a/sum.a);
    return float4(center.rgb + (filtered-center.rgb)*p.a.x, center.a);
}

kernel void composite_tile(constant CompositeParameters& p [[buffer(0)]],
                           device const float4 *source [[buffer(1)]],
                           device float4 *dest [[buffer(2)]],
                           device const float4 *original [[buffer(3)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(p.output.zw))) return;
    int2 point = p.output.xy + int2(gid);
    uint index = gid.y * uint(p.output.z) + gid.x;
    uint operation = p.mode.x;
    float4 result = float4(0);
    if (operation == 1) {
        result = float4(p.a.rgb * p.a.a, p.a.a);
    } else if (operation == 2) {
        float2 v = (float2(point) + 0.5f - p.a.xy) / p.a.zw;
        float distance = length(v);
        result = float4(p.b.w > 0 ? saturate((1.0f - distance) / p.b.w) : float(distance <= 1.0f));
    } else if (operation == 4) {
        uint code = as_type<uint4>(source[address_of(point, 0, p)]).x;
        result = float4(code == p.mode.y ? 1.0f : 0.0f);
    } else if (operation == 25) {
        result = denoise_pixel(source,point,p);
    } else if (operation == 24) {
        float4 pairs = source[address_of(point, 0, p)];
        uint4 ids = as_type<uint4>(pairs);
        float first = ids.x == p.mode.y ? pairs.y : 0;
        float second = ids.z == p.mode.y ? pairs.w : 0;
        result = float4(saturate(first + second));
    } else if (operation == 15 || operation == 18) {
        int radius = int(p.mode.y);
        int2 axis = p.mode.w == 0 ? int2(1,0) : int2(0,1);
        for (int i = -radius; i <= radius; ++i) {
            float4 pixel = read_pixel(source, point + i * axis, 0, p, p.mode.z != 0);
            if (operation == 18 && p.mode.w == 0 && max(max(pixel.r,pixel.g),pixel.b) <= p.a.x) continue;
            result += pixel;
        }
        result /= float(2 * radius + 1);
        if (operation == 18 && p.mode.w != 0) {
            float4 base = read_pixel(original, point, 1, p);
            result = float4(base.rgb + result.rgb * p.a.y, base.a);
        }
    } else {
        float4 a = read_pixel(source, point, 0, p);
        switch (operation) {
            case 3: result = float4(a.a); break;
            case 5: result = a * saturate(read_pixel(source, point, 1, p).x); break;
            case 6: result = float4(1.0f - saturate(a.x)); break;
            case 7: result = over_pixel(a, read_pixel(source, point, 1, p)); break;
            case 8: {
                float4 b = read_pixel(source, point, 2, p);
                float zA = read_pixel(source, point, 1, p).x;
                float zB = read_pixel(source, point, 3, p).x;
                result = zA <= zB ? over_pixel(a,b) : over_pixel(b,a);
                break;
            }
            case 9: result = a + (read_pixel(source, point, 1, p) - a) * p.a.x; break;
            case 10: result = float4(a.rgb * p.a.x, a.a); break;
            case 11: {
                float3 rgb = a.rgb * p.a.rgb + p.b.rgb * a.a;
                float luma = dot(rgb, float3(0.2126f, 0.7152f, 0.0722f));
                result = float4(luma + (rgb - luma) * p.a.a, a.a);
                break;
            }
            case 12: result = a.a > 0 ? float4(a.rgb / a.a, a.a) : float4(0); break;
            case 13: result = float4(a.rgb * a.a, a.a); break;
            case 14: result = float4(a.rgb * p.a.rgb + p.b.rgb, a.a); break;
            case 16: {
                float3 straight = a.a > 0 ? a.rgb / a.a : float3(0);
                float delta = distance(straight,p.a.rgb) - p.a.w;
                result = a * (p.b.x > 0 ? saturate(delta / p.b.x) : float(delta > 0));
                break;
            }
            case 17: {
                result = a;
                result.g -= max(a.g - max(a.r,a.b),0.0f) * p.a.x;
                break;
            }
            case 19: {
                float depth = read_pixel(source, point, 1, p).x;
                float radius = abs(depth - p.a.x) * p.a.y;
                int r = isfinite(radius) ? int(min(radius,float(p.mode.y))) : int(p.mode.y);
                for (int j = -r; j <= r; ++j) {
                    for (int i = -r; i <= r; ++i) {
                        result += read_pixel(source, point + int2(i,j), 0, p, true);
                    }
                }
                result /= float((2*r+1)*(2*r+1));
                break;
            }
            case 20: {
                float2 limit = float2(p.mode.y);
                float2 motion = clamp(read_pixel(source, point, 1, p).xy * p.a.x, -limit, limit);
                for (uint i = 0; i < p.mode.z; ++i) {
                    float time = (float(i) + 0.5f) / float(p.mode.z) - 0.5f;
                    result += bilinear(source, float2(point) + motion * time, p, true);
                }
                result /= float(p.mode.z);
                break;
            }
            case 21: {
                float2 center = 0.5f * float2(p.canvas.xy - 1);
                float2 aspect = float2(p.d.w, 1);
                float2 q = (float2(point) - center - p.a.xy) * aspect;
                float2 rotated = float2(p.a.z*q.x + p.a.w*q.y, -p.a.w*q.x + p.a.z*q.y);
                result = bilinear(source, rotated / p.b.x / aspect + center, p, p.mode.z != 0);
                break;
            }
            case 22: result = bilinear(source, float2(point) - p.a.xy, p, false); break;
            case 23: {
                float2 center = 0.5f * float2(p.canvas.xy - 1);
                float2 delta = float2(point) - center;
                float2 q = delta * float2(p.d.w,1) / (float(p.canvas.y) * 0.5f);
                result = bilinear(source, float2(point) + delta * (p.a.x * dot(q,q)), p, false);
                break;
            }
        }
    }
    dest[index] = result;
}
"""#
}
