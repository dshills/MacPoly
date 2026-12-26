/// Shader code for rain and snow. It is compiled only when a scene has weather. A drop is a number: where it is follows from the moment,
/// so nothing is stored between pictures. Drops fill a box that goes with the camera, but each one stays at its place in the world.
enum WeatherShaderSource {
    static let raster = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct WeatherCover { float4 shear, range, look; };
    struct WeatherFrame {
        float4x4 viewProj;
        float4 right, up;
        float4 pixel;    // x = size of a pixel at a distance of 1 meter, y = 1 without perspective, z = seconds, w = scale of the scene
        float4 sky;      // x = turn, y = strength, z = 1 when lamps have real units, w = number of lamps
        float4 fog;      // rgb, w = density
        float4 fogMore;  // x = clear distance, y = the most it covers
        WeatherCover cover;
        float4x4 toWorld;
        float4 veil;     // x = what the air takes away per meter, y = farthest distance
    };
    struct WeatherGroup {
        float4 velocity; // meters per second, w = seconds that a drop is seen for
        float4 box;      // x = side, y = radius of a drop, z = how solid, w = sway in meters
        float4 center;   // of the box, seen from the camera
        float4 start;    // of the lattice, as a part of the box
        int4 turns;      // whole boxes that the lattice has moved. w = number of this group
    };
    struct WeatherLight { float4 place, direction, color, spot; };

    struct WeatherVaryings {
        float4 position [[position]];
        float2 at;
        float3 color [[flat]];
        float alpha [[flat]];
        float3 shape [[flat]]; // x = half length per half width, y = kind, z = age or a number of its own
    };

    inline uint weatherMix(uint v) {
        v = v * 747796405u + 2891336453u;
        v = ((v >> ((v >> 28u) + 4u)) ^ v) * 277803737u;
        return (v >> 22u) ^ v;
    }
    inline float4 weatherRandom(uint a, uint b, uint c) {
        uint s = weatherMix(a ^ weatherMix(b ^ weatherMix(c)));
        uint x = weatherMix(s + 1u), y = weatherMix(s + 2u), z = weatherMix(s + 3u), w = weatherMix(s + 4u);
        return float4(uint4(x, y, z, w) >> 8u) * (1.0f / 16777216.0f);
    }

    constexpr sampler weatherNearest(coord::normalized, address::clamp_to_edge, filter::nearest);

    // Where a place lies in the picture of what the rain meets first, and its depth there. Outside of it the sky is open.
    inline float3 coverPlace(constant WeatherCover& c, float3 p) {
        float2 u = (p.xz - c.shear.xy * p.y - c.shear.zw) * c.range.z;
        return float3(u * 0.5f + 0.5f, (c.range.x - p.y) * c.range.y);
    }
    inline bool underCover(constant WeatherCover& c, depth2d<float> map, float3 p) {
        float3 at = coverPlace(c, p);
        if (any(at.xy < 0.0f) || any(at.xy > 1.0f)) return false;
        return at.z > map.sample(weatherNearest, at.xy, level(0)) + c.range.w;
    }

    inline float3 weatherSky(texture2d<float> sky, sampler s, constant WeatherFrame& f) {
        if (f.sky.y <= 0.0f) return float3(0.0f);
        float3 sum = float3(0.0f);
        for (uint i = 0u; i < 10u; ++i) {
            float y = 1.0f - 0.16f * (float(i) + 0.5f), a = 2.39996f * float(i) + f.sky.x;
            float2 uv = float2(fract(a * (0.5f / M_PI_F) + 0.5f), acos(clamp(y, -1.0f, 1.0f)) / M_PI_F);
            sum += min(max(sky.sample(s, uv, level(0)).rgb, 0.0f), float3(6.0f));
        }
        return sum * (0.1f * f.sky.y);
    }

    // Light on a drop. Water and ice send most of it on in the direction it came, so rain and snow shine in front of a lamp.
    inline float3 weatherLight(constant WeatherFrame& f, constant WeatherLight* lights, float3 p, float even, float onward, float focus) {
        float3 sum = float3(0.0f);
        float3 away = p / max(length(p), 1e-5f);
        for (uint i = 0u; i < uint(f.sky.w); ++i) {
            WeatherLight l = lights[i];
            uint kind = uint(l.place.w + 0.5f);
            float power = max(l.color.w, 0.0f);
            float3 travel = normalize(l.direction.xyz + float3(0.0f, 1e-9f, 0.0f));
            if (f.sky.z > 0.5f) {
                if (kind == 1u) power /= 4.0f * M_PI_F;
                if (kind == 2u) power /= max(2.0f * M_PI_F * (1.0f - 0.5f * (l.spot.x + l.spot.y)), 1e-6f);
                if (kind == 3u) power /= M_PI_F * max(l.spot.x, 1e-3f) * max(l.spot.y, 1e-3f);
            }
            if (kind != 0u) {
                float3 to = p - l.place.xyz;
                float d2 = max(dot(to, to), 1e-6f), d = sqrt(d2);
                float3 dir = to / d;
                if (kind == 3u) {
                    float area = l.spot.x * l.spot.y;
                    power *= max(dot(dir, travel), 0.0f) * area / (d2 + 0.25f * area + 0.01f * f.pixel.w * f.pixel.w);
                } else {
                    power /= d2 + 0.04f * f.pixel.w * f.pixel.w;
                    if (kind == 2u) power *= l.spot.x > l.spot.y + 1e-5f ? smoothstep(l.spot.y, l.spot.x, dot(dir, travel)) : step(l.spot.y, dot(dir, travel));
                }
                if (l.direction.w > 0.0f) {
                    float r = d / l.direction.w, r2 = r * r, window = saturate(1.0f - r2 * r2);
                    power *= window * window;
                }
                travel = dir;
            }
            sum += l.color.rgb * power * (even + onward * pow(saturate(-dot(travel, away)), focus));
        }
        return sum;
    }

    inline void weatherFog(constant WeatherFrame& f, float away, thread float3& color) {
        float fog = min(1.0f - exp(-f.fog.w * max(away - f.fogMore.x, 0.0f)), f.fogMore.y);
        color = mix(color, f.fog.rgb, saturate(fog));
    }

    vertex WeatherVaryings weather_drop_vertex(
        uint vid [[vertex_id]], uint i [[instance_id]],
        constant WeatherFrame& f [[buffer(0)]], constant WeatherGroup& g [[buffer(1)]], constant WeatherLight* lights [[buffer(2)]],
        constant uint& snow [[buffer(3)]],
        depth2d<float> cover [[texture(0)]], texture2d<float> sky [[texture(1)]], sampler skySampler [[sampler(0)]]
    ) {
        WeatherVaryings out;
        out.position = float4(0.0f, 0.0f, -1.0f, 1.0f);
        out.at = 0.0f; out.color = 0.0f; out.alpha = 0.0f; out.shape = 0.0f;
        const uint kind = uint(g.turns.w);
        float4 h = weatherRandom(i, kind, 17u);
        float3 b = h.xyz + g.start.xyz;
        // Each time a drop comes back at the top it falls somewhere else. That happens at the edge of the box, where nothing shows.
        float around = floor(b.y);
        float4 again = weatherRandom(i, uint(g.turns.y + int(around)), kind + 91u);
        float3 q = float3(fract(b.x + again.x), b.y - around, fract(b.z + again.y));
        float3 edge = abs(q * 2.0f - 1.0f);
        float shown = 1.0f - smoothstep(0.72f, 1.0f, max(edge.x, max(edge.y, edge.z)));
        float3 p = (q - 0.5f) * g.box.x + g.center.xyz;
        float3 v = g.velocity.xyz;
        if (g.box.w > 0.0f) {
            float3 speed = 0.6f + 1.5f * again.xyw, phase = 6.2831853f * float3(again.w, again.z, h.w);
            p += g.box.w * float3(sin(f.pixel.z * speed.x + phase.x), 0.35f * sin(f.pixel.z * speed.y + phase.y), cos(f.pixel.z * speed.z + phase.z));
        }
        if (shown <= 0.0f || underCover(f.cover, cover, p)) return out;

        const float size = 0.55f + 0.9f * h.w * h.w;
        const float radius = g.box.y * size;
        float3 tail = p - v * g.velocity.w;
        float4 a = f.viewProj * float4(p, 1.0f), z = f.viewProj * float4(tail, 1.0f);
        const float nearest = 0.12f * f.pixel.w;
        const bool flat = f.pixel.y > 0.5f;
        if (!flat && (a.w < nearest || z.w < nearest)) return out;
        const float away = flat ? 2.0f * f.pixel.w : length(p);
        const float pixel = f.pixel.x * (flat ? 1.0f : 0.5f * (a.w + z.w));
        // Close drops are out of focus, so they are wide and faint.
        const float reach = away / f.pixel.w;
        const float blur = f.pixel.w * (snow != 0u ? 0.014f : 0.007f) * pow(saturate(1.0f - reach / 2.2f), 2.0f);
        const float wide = max(radius + blur, 0.62f * pixel);

        // A quad along the streak, as seen by the camera.
        float3 along = p - tail;
        float3 toEye = flat ? cross(f.right.xyz, f.up.xyz) : normalize(-0.5f * (p + tail));
        float3 seen = along - toEye * dot(along, toEye);
        float half_ = 0.5f * length(seen);
        float3 line = half_ > 1e-6f ? seen / (2.0f * half_) : f.up.xyz;
        float3 side = normalize(cross(line, toEye));
        half_ += wide;
        float2 corner = float2((vid & 1u) != 0u ? 1.0f : -1.0f, (vid & 2u) != 0u ? 1.0f : -1.0f);
        float3 place = 0.5f * (p + tail) + side * (corner.x * wide) + line * (corner.y * half_);
        out.position = f.viewProj * float4(place, 1.0f);
        out.at = corner;
        out.shape = float3(half_ / wide, float(snow), h.x);
        float solid = g.box.z * shown * (radius / wide);
        solid *= smoothstep(0.0f, 1.0f, (reach - 0.12f) / 0.5f);
        // A flake that moves far while it is seen covers each place only for a while.
        if (snow != 0u) solid *= sqrt(wide / half_);
        float3 color = weatherSky(sky, skySampler, f) * (snow != 0u ? 1.0f : 1.15f)
            + (snow != 0u ? weatherLight(f, lights, p, 0.2f, 0.5f, 5.0f) : weatherLight(f, lights, p, 0.06f, 1.5f, 14.0f));
        weatherFog(f, away, color);
        out.color = color;
        // Out of focus a drop spreads its light, and it should still be seen.
        out.alpha = saturate(solid * mix(1.0f, 1.8f, saturate(blur / radius)));
        return out;
    }

    // Where a drop has just landed: a ring on the ground and a few droplets that jump up.
    vertex WeatherVaryings weather_splash_vertex(
        uint vid [[vertex_id]], uint number [[instance_id]],
        constant WeatherFrame& f [[buffer(0)]], constant WeatherGroup& g [[buffer(1)]], constant WeatherLight* lights [[buffer(2)]],
        depth2d<float> cover [[texture(0)]], texture2d<float> sky [[texture(1)]], sampler skySampler [[sampler(0)]]
    ) {
        WeatherVaryings out;
        out.position = float4(0.0f, 0.0f, -1.0f, 1.0f);
        out.at = 0.0f; out.color = 0.0f; out.alpha = 0.0f; out.shape = 0.0f;
        const uint i = number >> 1u;
        const bool ring = (number & 1u) == 0u;
        const uint kind = uint(g.turns.w);
        float4 h = weatherRandom(i, kind, 5u);
        const float every = 0.42f + 0.3f * h.z, lasts = 0.2f;
        float beat = f.pixel.z / every + h.w;
        float turn = floor(beat);
        float age = (beat - turn) * every / lasts;
        if (age >= 1.0f) return out;
        float4 again = weatherRandom(i, uint(int(turn)), kind + 33u);
        float2 q = fract(again.xy + g.start.xz);
        float2 edge = abs(q * 2.0f - 1.0f);
        float shown = 1.0f - smoothstep(0.72f, 1.0f, max(edge.x, edge.y));
        // The place on the ground follows from what the rain meets first there.
        float2 u = (q - 0.5f) * g.box.x + g.center.xz;
        float2 uv = (u - f.cover.shear.zw) * f.cover.range.z * 0.5f + 0.5f;
        if (shown <= 0.0f || any(uv < 0.0f) || any(uv > 1.0f)) return out;
        float depth = cover.sample(weatherNearest, uv, level(0));
        if (depth >= 1.0f) return out;
        float y = f.cover.range.x - depth / f.cover.range.y;
        float3 p = float3(u.x + f.cover.shear.x * y, y, u.y + f.cover.shear.y * y);
        const float size = g.box.y * (0.6f + 0.8f * again.z);
        float2 corner = float2((vid & 1u) != 0u ? 1.0f : -1.0f, (vid & 2u) != 0u ? 1.0f : -1.0f);
        float4 a = f.viewProj * float4(p, 1.0f);
        if (f.pixel.y < 0.5f && a.w < 0.25f * f.pixel.w) return out;
        const float pixel = f.pixel.x * (f.pixel.y > 0.5f ? 1.0f : a.w);
        const float wide = max(size, 1.2f * pixel);
        float3 place = p + float3(0.0f, 0.008f * f.pixel.w, 0.0f);
        if (ring) {
            place += float3(corner.x, 0.0f, corner.y) * wide;
        } else {
            place += f.right.xyz * (corner.x * wide) + float3(0.0f, (corner.y * 0.5f + 0.5f) * wide * 1.3f, 0.0f);
        }
        out.position = f.viewProj * float4(place, 1.0f);
        out.at = corner;
        out.shape = float3(age, ring ? 2.0f : 3.0f, again.w);
        const float away = length(p);
        float3 color = weatherSky(sky, skySampler, f) * 1.6f + weatherLight(f, lights, p, 0.35f, 2.2f, 4.0f);
        weatherFog(f, away, color);
        out.color = color;
        out.alpha = saturate(g.box.z * shown * (size / wide) * (size / wide) * (1.0f - age));
        return out;
    }

    // The many drops far away, too small to see one by one: a thin veil over the distance, and a soft halo around lamps.
    struct VeilVaryings { float4 position [[position]]; float2 at; float3 sky [[flat]]; };

    vertex VeilVaryings weather_veil_vertex(uint vid [[vertex_id]], constant WeatherFrame& f [[buffer(0)]],
                                            texture2d<float> sky [[texture(1)]], sampler skySampler [[sampler(0)]]) {
        VeilVaryings out;
        out.at = float2(vid == 1u ? 3.0f : -1.0f, vid == 2u ? 3.0f : -1.0f);
        out.position = float4(out.at, 0.0f, 1.0f);
        out.sky = weatherSky(sky, skySampler, f);
        return out;
    }

    fragment float4 weather_veil_fragment(VeilVaryings in [[stage_in]], constant WeatherFrame& f [[buffer(0)]], constant WeatherLight* lights [[buffer(2)]],
                                          depth2d<float> depth [[texture(0)]], depth2d<float> shelter [[texture(1)]]) {
        float z = depth.read(uint2(in.position.xy));
        float4 a = f.toWorld * float4(in.at, 0.0f, 1.0f), b = f.toWorld * float4(in.at, min(z, 0.999999f), 1.0f);
        float3 from = f.pixel.y > 0.5f ? a.xyz / a.w : float3(0.0f), to = b.xyz / b.w;
        float far = length(to - from);
        float3 ray = (to - from) / max(far, 1e-6f);
        far = z >= 1.0f ? f.veil.y : min(far, f.veil.y);
        // No rain hangs in a room or below a roof. Close places count more often, and each pixel looks a little further than its neighbor.
        // Dither in full image coordinates so each strip uses the same
        // shelter samples as a single render of the whole frame.
        float open = 0.0f, shift = fract(52.9829189f * fract(dot(in.position.xy + f.veil.zw, float2(0.06711056f, 0.00583715f))));
        for (uint k = 0u; k < 12u; ++k) {
            float u = (float(k) + shift) / 12.0f;
            if (!underCover(f.cover, shelter, from + ray * (far * u * u))) open += u / 6.0f;
        }
        float thick = f.veil.x * saturate(open);
        if (thick <= 0.0f) return float4(0.0f);
        float cover = 1.0f - exp(-thick * far);
        float3 light = in.sky * cover;
        for (uint i = 0u; i < uint(f.sky.w); ++i) {
            WeatherLight l = lights[i];
            uint kind = uint(l.place.w + 0.5f);
            float power = max(l.color.w, 0.0f);
            if (kind == 0u) {
                light += l.color.rgb * power * cover * (0.05f + 0.25f * pow(saturate(-dot(normalize(l.direction.xyz), ray)), 8.0f));
                continue;
            }
            if (f.sky.z > 0.5f) power /= 4.0f * M_PI_F;
            if (kind == 3u) power *= l.spot.x * l.spot.y;
            // How much light of the lamp the drops along the line of sight catch, worked out exactly for a small lamp.
            float3 lamp = l.place.xyz - from;
            float along = dot(lamp, ray), aside = sqrt(max(dot(lamp, lamp) - along * along, 0.0f) + 0.03f * f.pixel.w * f.pixel.w);
            float sum = (atan((far - along) / aside) + atan(along / aside)) / aside;
            if (kind != 1u) {
                float3 near = ray * clamp(along, 0.0f, far) - lamp;
                float toward = dot(normalize(near + 1e-6f), normalize(l.direction.xyz));
                power *= kind == 2u ? smoothstep(l.spot.y - 0.02f, max(l.spot.x, l.spot.y + 0.02f), toward) : saturate(toward);
            }
            light += l.color.rgb * power * thick * 0.08f * max(sum, 0.0f);
        }
        return float4(light, cover);
    }

    fragment float4 weather_fragment(WeatherVaryings in [[stage_in]]) {
        float shape = 0.0f;
        const float across = in.at.x;
        if (in.shape.y < 0.5f) {
            // A streak of rain, brighter in the middle and thinner at both ends.
            float end = 1.0f - abs(in.at.y);
            shape = (1.0f - across * across) * smoothstep(0.0f, 0.35f, end);
        } else if (in.shape.y < 1.5f) {
            // A soft flake, drawn out while it moves.
            float along = max(abs(in.at.y) * in.shape.x - (in.shape.x - 1.0f), 0.0f);
            float r2 = across * across + along * along;
            shape = saturate(1.0f - r2);
            shape *= shape * (3.0f - 2.0f * shape);
        } else if (in.shape.y < 2.5f) {
            float r = length(in.at), front = 0.2f + 0.7f * sqrt(in.shape.x);
            shape = 0.75f * smoothstep(0.14f, 0.0f, abs(r - front)) * step(r, 1.0f);
        } else {
            float2 at = float2(in.at.x, in.at.y * 0.5f + 0.5f);
            float t = in.shape.x;
            for (uint i = 0u; i < 5u; ++i) {
                float n = fract(in.shape.z * (7.13f + 3.7f * float(i)) + 0.37f * float(i));
                float2 drop = float2((float(i) * 0.5f - 1.0f) * (0.35f + 0.5f * n) * t, (1.6f + 1.6f * n) * t * (1.0f - t * (0.75f + 0.3f * n)));
                shape = max(shape, smoothstep(0.15f, 0.03f, length((at - drop) * float2(1.0f, 1.3f))));
            }
        }
        float a = in.alpha * shape;
        return float4(in.color * a, a);
    }
    """#
}
