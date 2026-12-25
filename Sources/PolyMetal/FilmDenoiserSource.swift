/// Kernels of `FilmDenoiser`. See that type for the method.
enum FilmDenoiserSource {
    static let kernels = """
    #include <metal_stdlib>
    using namespace metal;

    struct FilmDenoiseUniforms {
        int width, height, windowRadius, patchRadius;
        float colorStrength, featureStrength, ridge, padding;
    };

    typedef texture2d<float, access::read> Source;
    typedef texture2d<float, access::write> Target;

    static inline uint2 fdAt(int2 p, constant FilmDenoiseUniforms& u) {
        return uint2(clamp(p, int2(0), int2(u.width - 1, u.height - 1)));
    }

    // A sample far brighter than everything around it in both halves is a stray
    // light path. Limit it to the second brightest neighbor of either half.
    kernel void film_prepare(uint2 gid [[thread_position_in_grid]],
                             constant FilmDenoiseUniforms& u [[buffer(0)]],
                             Source a [[texture(0)]], Source b [[texture(1)]],
                             Target outA [[texture(2)]], Target outB [[texture(3)]],
                             Target variance [[texture(4)]], Target removed [[texture(5)]]) {
        float3 first = 0.0f, second = 0.0f;
        for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) {
            if (x == 0 && y == 0) continue;
            uint2 q = fdAt(int2(gid) + int2(x, y), u);
            for (int side = 0; side < 2; ++side) {
                float3 v = side == 0 ? a.read(q).rgb : b.read(q).rgb;
                second = max(second, min(first, v));
                first = max(first, v);
            }
        }
        float4 ca = a.read(gid), cb = b.read(gid);
        // What both halves agree on is real, such as a small lamp or a highlight. The exception is
        // a place full of strays, where two of them sometimes land on the same pixel by chance.
        float3 stray = 0.0f;
        for (int y = -4; y <= 4; ++y) for (int x = -4; x <= 4; ++x) {
            if (x == 0 && y == 0) continue;
            uint2 q = fdAt(int2(gid) + int2(x, y), u);
            stray = max(stray, abs(a.read(q).rgb - b.read(q).rgb));
        }
        float3 agreed = min(ca.rgb, cb.rgb);
        float3 real = select(float3(0.0f), 2.0f * agreed, agreed - second > 1.5f * stray);
        // Ordinary noise stays. Cutting its peaks would darken the picture.
        float3 limit = max(second, real);
        float3 limitA = select(limit, ca.rgb, ca.rgb <= 1.5f * limit);
        float3 limitB = select(limit, cb.rgb, cb.rgb <= 1.5f * limit);
        // The light taken away is spread over the same surface later. A single huge sample
        // tells little about the true brightness, so only a part of it counts.
        float3 extra = max(ca.rgb - limitA, 0.0f) + max(cb.rgb - limitB, 0.0f);
        removed.write(float4(0.5f * min(extra, 8.0f * limit + 0.1f), 0.0f), gid);
        ca.rgb = min(ca.rgb, limitA);
        cb.rgb = min(cb.rgb, limitB);
        outA.write(ca, gid);
        outB.write(cb, gid);
        float3 d = ca.rgb - cb.rgb;
        variance.write(float4(0.5f * d * d, 0.0f), gid); // variance of one half
    }

    // The difference of two halves is a noisy estimate of the noise. Average it nearby.
    kernel void film_smooth_variance(uint2 gid [[thread_position_in_grid]],
                                     constant FilmDenoiseUniforms& u [[buffer(0)]],
                                     Source variance [[texture(0)]], Target result [[texture(1)]]) {
        float3 sum = 0.0f;
        float total = 0.0f;
        for (int y = -3; y <= 3; ++y) for (int x = -3; x <= 3; ++x) {
            float w = exp(-float(x * x + y * y) / 6.0f);
            sum += w * variance.read(fdAt(int2(gid) + int2(x, y), u)).rgb;
            total += w;
        }
        result.write(float4(sum / total, 0.0f), gid);
    }

    // Surface layers carry noise too, through blur, hair and thin edges.
    // Clean them with weights that vanish where the layers really change.
    kernel void film_clean_features(uint2 gid [[thread_position_in_grid]],
                                    constant FilmDenoiseUniforms& u [[buffer(0)]],
                                    Source a0 [[texture(0)]], Source b0 [[texture(1)]],
                                    Source a1 [[texture(2)]], Source b1 [[texture(3)]],
                                    Target out0 [[texture(4)]], Target out1 [[texture(5)]]) {
        float4 var0 = 0.0f, var1 = 0.0f;
        for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) {
            uint2 q = fdAt(int2(gid) + int2(x, y), u);
            float4 d0 = a0.read(q) - b0.read(q), d1 = a1.read(q) - b1.read(q);
            var0 += d0 * d0;
            var1 += d1 * d1;
        }
        var0 /= 36.0f; // nine pixels, and a quarter of the squared difference
        var1 /= 36.0f;
        float4 c0 = 0.5f * (a0.read(gid) + b0.read(gid));
        float4 c1 = 0.5f * (a1.read(gid) + b1.read(gid));
        float4 sum0 = 0.0f, sum1 = 0.0f;
        float total = 0.0f;
        for (int y = -3; y <= 3; ++y) for (int x = -3; x <= 3; ++x) {
            uint2 q = fdAt(int2(gid) + int2(x, y), u);
            float4 q0 = 0.5f * (a0.read(q) + b0.read(q));
            float4 q1 = 0.5f * (a1.read(q) + b1.read(q));
            float4 d0 = q0 - c0, d1 = q1 - c1;
            float4 e0 = d0 * d0 / (2.0f * var0 + 1e-5f), e1 = d1 * d1 / (2.0f * var1 + 1e-5f);
            float distance = max(max(max(e0.x, e0.y), max(e0.z, e0.w)), max(max(e1.x, e1.y), max(e1.z, e1.w)));
            float w = exp(-0.5f * distance);
            sum0 += w * q0;
            sum1 += w * q1;
            total += w;
        }
        out0.write(sum0 / total, gid);
        out1.write(sum1 / total, gid);
    }

    // A weighted straight-line fit of color against the surface layers and the
    // position. The weights compare small patches of the other half, so the
    // noise in a half never chooses its own neighbors.
    constant int fdTerms = 11;
    constant int fdPairs = fdTerms * (fdTerms + 1) / 2;

    static inline void fdTermsAt(thread half* t, half4 d0, half4 d1, half2 offset) {
        t[0] = 1.0h;
        t[1] = d0.x; t[2] = d0.y; t[3] = d0.z; t[4] = d0.w;
        t[5] = d1.x; t[6] = d1.y; t[7] = d1.z; t[8] = d1.w;
        t[9] = offset.x; t[10] = offset.y;
    }

    // Value of both fits at the center, where every term but the first is zero.
    // The first number of each pair belongs to half A and the second to half B.
    static void fdSolve(thread float2* m, thread float2x3* r, float ridge) {
        // Solve from the last term down to the first, so only its value is needed.
        float2 lift = ridge * m[0];
        for (int k = 1; k < fdTerms; ++k) m[k * (k + 1) / 2 + k] += lift;
        for (int k = fdTerms - 1; k > 0; --k) {
            int kk = k * (k + 1) / 2;
            float2 inverse = 1.0f / max(m[kk + k], 1e-9f);
            for (int i = 0; i < k; ++i) {
                float2 f = m[kk + i] * inverse;
                int ii = i * (i + 1) / 2;
                for (int j = 0; j <= i; ++j) m[ii + j] -= f * m[kk + j];
                r[i][0] -= f.x * r[k][0];
                r[i][1] -= f.y * r[k][1];
            }
        }
        float2 scale = 1.0f / max(m[0], 1e-9f);
        r[0][0] *= scale.x;
        r[0][1] *= scale.y;
    }

    kernel void film_regress(uint2 gid [[thread_position_in_grid]],
                             constant FilmDenoiseUniforms& u [[buffer(0)]],
                             constant int& rowStart [[buffer(1)]],
                             Source a [[texture(0)]], Source b [[texture(1)]],
                             Source variance [[texture(2)]],
                             Source f0 [[texture(3)]], Source f1 [[texture(4)]],
                             Target outA [[texture(5)]], Target outB [[texture(6)]]) {
        int2 p = int2(gid) + int2(0, rowStart);
        if (p.y >= u.height) return;
        // Half precision sums stay in fast registers. The solve below uses full precision.
        half2 sums[fdPairs];
        half3 sumA[fdTerms], sumB[fdTerms];
        for (int i = 0; i < fdPairs; ++i) sums[i] = 0;
        for (int i = 0; i < fdTerms; ++i) { sumA[i] = 0; sumB[i] = 0; }
        // Bright places are scaled down to about one, so the sums can not overflow.
        float3 center = max(a.read(uint2(p)).rgb, b.read(uint2(p)).rgb);
        float bright = max(1.0f, max(center.r, max(center.g, center.b)));
        float limit = 60000.0f / float((2 * u.windowRadius + 1) * (2 * u.windowRadius + 1));
        float4 c0 = f0.read(uint2(p)), c1 = f1.read(uint2(p));
        int R = u.windowRadius, P = u.patchRadius;
        float scale = 1.0f / float(max(R, 1));
        float k2 = u.colorStrength * u.colorStrength;
        float patchCount = float((2 * P + 1) * (2 * P + 1)) * 3.0f;

        for (int y = -R; y <= R; ++y) for (int x = -R; x <= R; ++x) {
            int2 q = p + int2(x, y);
            if (any(q < int2(0)) || q.x >= u.width || q.y >= u.height) continue;
            float4 d0 = f0.read(uint2(q)) - c0, d1 = f1.read(uint2(q)) - c1;
            float feature = dot(d0, d0) + dot(d1, d1);
            float wf = exp(-feature * u.featureStrength);
            if (wf < 0.005f) continue;
            float distA = 0.0f, distB = 0.0f;
            for (int j = -P; j <= P; ++j) for (int i = -P; i <= P; ++i) {
                uint2 s = fdAt(p + int2(i, j), u), t = fdAt(q + int2(i, j), u);
                float3 vs = variance.read(s).rgb, vt = variance.read(t).rgb;
                float3 noise = vs + min(vs, vt);
                float3 denominator = 1e-7f + k2 * (vs + vt);
                float3 da = a.read(s).rgb - a.read(t).rgb;
                float3 db = b.read(s).rgb - b.read(t).rgb;
                distA += dot((da * da - noise) / denominator, 1.0f);
                distB += dot((db * db - noise) / denominator, 1.0f);
            }
            float wa = wf * exp(-max(distB / patchCount, 0.0f)); // half A uses B's weights
            float wb = wf * exp(-max(distA / patchCount, 0.0f));
            if (max(wa, wb) < 1e-4f) continue;
            half t[fdTerms];
            fdTermsAt(t, half4(d0), half4(d1), half2(float2(x, y) * scale));
            half3 colorA = half3(min(a.read(uint2(q)).rgb / bright, limit));
            half3 colorB = half3(min(b.read(uint2(q)).rgb / bright, limit));
            int n = 0;
            for (int i = 0; i < fdTerms; ++i) {
                half2 weighted = half2(wa, wb) * t[i];
                for (int j = 0; j <= i; ++j, ++n) sums[n] += weighted * t[j];
                sumA[i] += weighted.x * colorA;
                sumB[i] += weighted.y * colorB;
            }
        }
        float2 m[fdPairs];
        float2x3 r[fdTerms];
        for (int i = 0; i < fdPairs; ++i) m[i] = float2(sums[i]);
        for (int i = 0; i < fdTerms; ++i) r[i] = float2x3(float3(sumA[i]), float3(sumB[i]));
        fdSolve(m, r, u.ridge);
        outA.write(float4(max(r[0][0], 0.0f) * bright, a.read(uint2(p)).a), uint2(p));
        outB.write(float4(max(r[0][1], 0.0f) * bright, b.read(uint2(p)).a), uint2(p));
    }

    // A speck stands alone in one half only. A real sparkle is in both, so it stays.
    kernel void film_despeckle(uint2 gid [[thread_position_in_grid]],
                               constant FilmDenoiseUniforms& u [[buffer(0)]],
                               Source a [[texture(0)]], Source b [[texture(1)]],
                               Target outA [[texture(2)]], Target outB [[texture(3)]]) {
        float3 first = 0.0f, second = 0.0f;
        for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) {
            if (x == 0 && y == 0) continue;
            uint2 q = fdAt(int2(gid) + int2(x, y), u);
            float3 v = min(a.read(q).rgb, b.read(q).rgb);
            second = max(second, min(first, v));
            first = max(first, v);
        }
        float4 ca = a.read(gid), cb = b.read(gid);
        float3 limit = max(second, min(ca.rgb, cb.rgb)) * 1.1f;
        outA.write(float4(min(ca.rgb, limit), ca.a), gid);
        outB.write(float4(min(cb.rgb, limit), cb.a), gid);
    }

    // Gives back the light of removed strays, evenly over nearby places on the same surface.
    kernel void film_restore(uint2 gid [[thread_position_in_grid]],
                             constant FilmDenoiseUniforms& u [[buffer(0)]],
                             Source removed [[texture(0)]],
                             Source f0 [[texture(1)]], Source f1 [[texture(2)]],
                             Target result [[texture(3)]]) {
        float4 c0 = f0.read(gid), c1 = f1.read(gid);
        float3 sum = 0.0f;
        float total = 0.0f;
        for (int y = -10; y <= 10; ++y) for (int x = -10; x <= 10; ++x) {
            uint2 q = fdAt(int2(gid) + int2(x, y), u);
            float4 d0 = f0.read(q) - c0, d1 = f1.read(q) - c1;
            float w = exp(-(dot(d0, d0) + dot(d1, d1)) * 20.0f - float(x * x + y * y) / 60.0f);
            sum += w * removed.read(q).rgb;
            total += w;
        }
        result.write(float4(sum / total, 0.0f), gid);
    }

    // The two filtered halves still differ where noise is left.
    // A last small average, guided by that difference, removes it.
    kernel void film_finish(uint2 gid [[thread_position_in_grid]],
                            constant FilmDenoiseUniforms& u [[buffer(0)]],
                            Source a [[texture(0)]], Source b [[texture(1)]],
                            Source f0 [[texture(2)]], Source f1 [[texture(3)]],
                            Source restored [[texture(4)]], Target result [[texture(5)]]) {
        float3 residual = 0.0f;
        for (int y = -2; y <= 2; ++y) for (int x = -2; x <= 2; ++x) {
            uint2 q = fdAt(int2(gid) + int2(x, y), u);
            float3 d = a.read(q).rgb - b.read(q).rgb;
            residual += d * d;
        }
        residual /= 100.0f; // 25 pixels, and a quarter of the squared difference
        float4 ca = a.read(gid), cb = b.read(gid);
        float3 center = 0.5f * (ca.rgb + cb.rgb);
        float4 c0 = f0.read(gid), c1 = f1.read(gid);
        float3 sum = 0.0f;
        float total = 0.0f;
        for (int y = -2; y <= 2; ++y) for (int x = -2; x <= 2; ++x) {
            uint2 q = fdAt(int2(gid) + int2(x, y), u);
            float3 value = 0.5f * (a.read(q).rgb + b.read(q).rgb);
            float3 d = value - center;
            float4 d0 = f0.read(q) - c0, d1 = f1.read(q) - c1;
            float w = exp(-dot(d * d / (2.0f * residual + 1e-7f), 1.0f) / 3.0f
                          - (dot(d0, d0) + dot(d1, d1)) * 200.0f - float(x * x + y * y) / 4.0f);
            sum += w * value;
            total += w;
        }
        result.write(float4(sum / total + restored.read(gid).rgb, 0.5f * (ca.a + cb.a)), gid);
    }
    """
}
