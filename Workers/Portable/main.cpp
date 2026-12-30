// Offline surface-1 interchange diagnostic. Deliberately unlit so UV, color and
// transform errors can be isolated from any particular integrator.
#include "Replay.hpp"
#include "NvidiaProbe.hpp"
#include <iostream>
#ifdef __linux__
#include <cstdlib>
#include <csignal>
#include <sys/prctl.h>
#endif

namespace portable {

using Point = std::array<double, 4>;

Point applyMatrix(const Matrix& m, Point p) {
    Point q{};
    for (size_t r = 0; r < 4; ++r) {
        for (size_t c = 0; c < 4; ++c) q[r] += m[c * 4 + r] * p[c];
        require(std::isfinite(q[r]), "Vertex transform overflow");
    }
    return q;
}

struct Axis {
    size_t a, b;
    double mix;
    Axis(double uv, size_t size) {
        require(std::isfinite(uv), "Invalid interpolated UV");
        double p = (uv - std::floor(uv)) * size - 0.5;
        a = size_t(int(std::floor(p)) + int(size)) % size;
        b = (a + 1) % size;
        mix = p - std::floor(p);
    }
};

RGB albedo(const Material& material, double u, double v) {
    RGB result = material.base;
    if (!material.texture) return result;
    const auto& t = *material.texture;
    Axis x(u, t.width), y(v, t.height);
    for (size_t k = 0; k < 3; ++k) {
        auto texel = [&](size_t i, size_t j) {
            double s = t.pixels[4 * (j * t.width + i) + k] / 255.0;
            return s <= 0.04045 ? s / 12.92 : std::pow((s + 0.055) / 1.055, 2.4);
        };
        result[k] *= std::lerp(std::lerp(texel(x.a, y.a), texel(x.b, y.a), x.mix),
                               std::lerp(texel(x.a, y.b), texel(x.b, y.b), x.mix), y.mix);
    }
    return result;
}

std::vector<float> project(const Scene& scene) {
    const auto w = scene.width, h = scene.height;
    std::vector<float> film(w * h * 4, 0);
    std::vector<double> depth(w * h, 2);
    if (!scene.transparent) {
        for (size_t i = 0; i < depth.size(); ++i) {
            std::copy(scene.environment.begin(), scene.environment.end(), film.begin() + i * 4);
            film[i * 4 + 3] = 1;
        }
    }
    size_t remainingTests = 500000000;
    for (const auto& instance : scene.instances) {
        const auto& mesh = scene.meshes[instance.mesh];
        const auto& material = scene.materials[instance.material];
        for (size_t t = 0; t < mesh.triangles; ++t) {
            Point p[3];
            double u[3], v[3];
            double left = 1, right = -1, top = -1, bottom = 1;
            for (size_t k = 0; k < 3; ++k) {
                size_t id = scalar<uint32_t>(mesh.indices, 3 * t + k);
                Point vertex{scalar<float>(mesh.positions, 3 * id),
                             scalar<float>(mesh.positions, 3 * id + 1),
                             scalar<float>(mesh.positions, 3 * id + 2), 1};
                u[k] = scalar<float>(mesh.uv, 2 * id);
                v[k] = scalar<float>(mesh.uv, 2 * id + 1);
                p[k] = applyMatrix(scene.projection, applyMatrix(scene.view, applyMatrix(instance.model, vertex)));
                const auto [x, y, z, weight] = p[k];
                if (weight <= 0) {
                    // The triangle may straddle the eye plane. Use the entire film.
                    left = bottom = -1;
                    right = top = 1;
                } else {
                    left = std::min(left, x / weight);
                    right = std::max(right, x / weight);
                    bottom = std::min(bottom, y / weight);
                    top = std::max(top, y / weight);
                }
            }
            auto edge = [](double n, size_t length) {
                return size_t((1 + std::clamp(n, -1.0, 1.0)) * 0.5 * length);
            };
            size_t x0 = edge(left, w), x1 = std::min(w, edge(right, w) + 1);
            size_t y0 = edge(-top, h), y1 = std::min(h, edge(-bottom, h) + 1);
            size_t tests = 1 + (x1 - x0) * (y1 - y0);
            require(tests <= remainingTests, "Diagnostic projection work limit exceeded");
            remainingTests -= tests;
            for (size_t y = y0; y < y1; ++y) for (size_t x = x0; x < x1; ++x) {
                // Solve sum(lambda_i * (clip.xy_i - ndc.xy * clip.w_i)) = 0.
                // This gives perspective-correct barycentrics even across the near plane.
                double dx[3], dy[3];
                for (size_t k = 0; k < 3; ++k) {
                    dx[k] = p[k][0] - ((2 * x + 1.0) / w - 1) * p[k][3];
                    dy[k] = p[k][1] - (1 - (2 * y + 1.0) / h) * p[k][3];
                }
                auto cross = [&](size_t i, size_t j) { return dx[i] * dy[j] - dy[i] * dx[j]; };
                double a = cross(1, 2), b = cross(2, 0), c = cross(0, 1), area = a + b + c;
                require(std::isfinite(area), "Projection overflow");
                if (!area) continue;
                a /= area;
                b /= area;
                c /= area;
                if (a < 0 || b < 0 || c < 0) continue;
                double weight = a * p[0][3] + b * p[1][3] + c * p[2][3];
                double z = a * p[0][2] + b * p[1][2] + c * p[2][2];
                size_t pixel = y * w + x;
                if (weight <= 0 || z < 0 || z > weight || z / weight >= depth[pixel]) continue;
                depth[pixel] = z / weight;
                auto value = albedo(material, a * u[0] + b * u[1] + c * u[2],
                                    a * v[0] + b * v[1] + c * v[2]);
                std::copy(value.begin(), value.end(), film.begin() + 4 * pixel);
                film[4 * pixel + 3] = 1;
            }
        }
    }
    return film;
}

} // namespace portable

int main(int argc, char** argv) {
    using namespace portable;
    if (argc == 2 && std::string_view(argv[1]) == "--probe-nvidia") {
        Document report(json_object_new_object(), json_object_put);
        bool passed = nvidia::probe(report.get());
        std::cout << json_object_to_json_string_ext(report.get(), JSON_C_TO_STRING_PLAIN) << '\n';
        return passed ? 0 : 1;
    }
    if ((argc == 2 && std::string_view(argv[1]) == "--self-test") ||
        (argc >= 2 && std::string_view(argv[1]) == "distributed")) {
        try {
            require(argc != 2 || std::string_view(argv[1]) == "--self-test", "Missing action");
#ifdef __linux__
            if (const char* pid = std::getenv("MACPOLY_WORKER_PID")) {
                // Arm before checking the parent to cover its death during startup.
                require(prctl(PR_SET_PDEATHSIG, SIGKILL) == 0 && std::to_string(getppid()) == pid,
                        "GPU worker exited before replay");
            }
#endif
            distributed(argc, argv);
            return 0;
        } catch (const CapacityError& e) {
            std::cerr << e.what() << '\n';
            return 75;
        } catch (const std::exception& e) {
            std::cerr << e.what() << '\n';
            return 1;
        }
    }
    if (argc != 3 || std::string_view(argv[1]) == "--probe-nvidia") {
        std::cerr << "Usage: macpoly-portable <scene-directory> <output.rgba> | --probe-nvidia\n";
        return 2;
    }
    try {
        File root(open(argv[1], O_RDONLY | O_DIRECTORY | O_NOFOLLOW));
        auto bytes = root.readFile("scene.json", 8 << 20, false);
        auto document = parse(bytes);
        Scene scene(root, document.get());
        auto film = project(scene);
        File::writeFilm(argv[2], film);
        std::cout << "{\"diagnostic\":\"albedo\",\"sceneSHA256\":\"" << digest(bytes)
                  << "\",\"filmSHA256\":\"" << digest({reinterpret_cast<const uint8_t*>(film.data()), 4 * film.size()})
                  << "\",\"frame\":" << scene.frame << ",\"tick\":\"" << scene.tick
                  << "\",\"fps\":[" << scene.fpsNumerator << ',' << scene.fpsDenominator
                  << "],\"width\":" << scene.width << ",\"height\":" << scene.height << "}\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
