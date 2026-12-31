// Linux CUDA Driver API / OptiX 8.1 host adapter. The PTX is supplied by the
// installed renderer, never by a scene. All CUDA work uses the default stream.
#include <cuda.h>
#include "GPU.h"
#include <optix_function_table_definition.h>
#include <optix_stubs.h>
#include <optix_stack_size.h>

#include "Scene.hpp"
#include "OpenSurface.hpp"
#include "Visibility.hpp"

#include <cstdlib>
#include <iostream>
#include <utility>

namespace portable {
namespace {

static_assert(sizeof(float3) == 12 && sizeof(uint3) == 12 && sizeof(float4) == 16);
static_assert(sizeof(CUdeviceptr) == sizeof(void*));

void cudaCheck(CUresult status, const char* operation) {
    if (status == CUDA_SUCCESS) return;
    if (status == CUDA_ERROR_OUT_OF_MEMORY) throw CapacityError("CUDA out of memory");
    const char* name = nullptr;
    cuGetErrorName(status, &name);
    throw std::runtime_error(std::string(operation) + ": " +
                             (name ? name : std::to_string(status)));
}

void optixCheck(OptixResult status, const char* operation) {
    if (status == OPTIX_SUCCESS) return;
    if (status == OPTIX_ERROR_DEVICE_OUT_OF_MEMORY || status == OPTIX_ERROR_HOST_OUT_OF_MEMORY) throw CapacityError("OptiX out of memory");
    // The OptiX dispatch table may not have initialized yet.
    throw std::runtime_error(std::string(operation) + ": OptiX error " + std::to_string(status));
}

struct Renderer {
    CUdevice device{};
    CUcontext primary{};
    bool pushed = false;
    OptixDeviceContext context{};
    OptixModule module{};
    OptixProgramGroup groups[3]{};
    OptixPipeline pipeline{};

    Renderer() = default;
    Renderer(const Renderer&) = delete;
    Renderer& operator=(const Renderer&) = delete;
    ~Renderer() {
        if (pipeline) optixPipelineDestroy(pipeline);
        for (auto group : groups) if (group) optixProgramGroupDestroy(group);
        if (module) optixModuleDestroy(module);
        if (context) optixDeviceContextDestroy(context);
        CUcontext previous{};
        if (pushed) cuCtxPopCurrent(&previous);
        if (primary) cuDevicePrimaryCtxRelease(device);
    }

    void initialize(std::string_view ptx) {
        require(!ptx.empty() && ptx.size() <= 32U << 20, "Invalid installed PTX length");
        cudaCheck(cuInit(0), "cuInit");
        cudaCheck(cuDeviceGet(&device, 0), "cuDeviceGet");
        cudaCheck(cuDevicePrimaryCtxRetain(&primary, device), "cuDevicePrimaryCtxRetain");
        cudaCheck(cuCtxPushCurrent(primary), "cuCtxPushCurrent");
        pushed = true;
        optixCheck(optixInit(), "optixInit");
        OptixDeviceContextOptions options{};
        options.logCallbackLevel = 2;
        options.logCallbackFunction = [](unsigned, const char* tag, const char* message, void*) {
            std::cerr << "OptiX [" << tag << "]: " << message << '\n';
        };
        optixCheck(optixDeviceContextCreate(primary, &options, &context), "optixDeviceContextCreate");

        OptixModuleCompileOptions compiler{};
        compiler.maxRegisterCount = OPTIX_COMPILE_DEFAULT_MAX_REGISTER_COUNT;
        compiler.optLevel = OPTIX_COMPILE_OPTIMIZATION_DEFAULT;
        compiler.debugLevel = OPTIX_COMPILE_DEBUG_LEVEL_NONE;
        OptixPipelineCompileOptions config{};
        config.traversableGraphFlags = OPTIX_TRAVERSABLE_GRAPH_FLAG_ALLOW_SINGLE_LEVEL_INSTANCING;
        config.numPayloadValues = 0;
        config.numAttributeValues = 2;
        config.pipelineLaunchParamsVariableName = "params";
        config.usesPrimitiveTypeFlags = OPTIX_PRIMITIVE_TYPE_FLAGS_TRIANGLE;
        optixCheck(optixModuleCreate(context, &compiler, &config, ptx.data(), ptx.size(),
                                     nullptr, nullptr, &module), "optixModuleCreate");

        OptixProgramGroupDesc desc[3]{};
        desc[0].kind = OPTIX_PROGRAM_GROUP_KIND_RAYGEN;
        desc[0].raygen.module = module;
        desc[0].raygen.entryFunctionName = "__raygen__trace";
        // optixTraverse reads hit objects directly in raygen. Keep empty
        // SBT records for the single ray type without miss or hit shaders.
        desc[1].kind = OPTIX_PROGRAM_GROUP_KIND_MISS;
        desc[2].kind = OPTIX_PROGRAM_GROUP_KIND_HITGROUP;
        OptixProgramGroupOptions groupOptions{};
        optixCheck(optixProgramGroupCreate(context, desc, 3, &groupOptions, nullptr, nullptr, groups),
                   "optixProgramGroupCreate");
        OptixPipelineLinkOptions link{};
        link.maxTraceDepth = 1; // The raygen program iterates bounces.
        optixCheck(optixPipelineCreate(context, &config, &link, groups, 3, nullptr, nullptr, &pipeline),
                   "optixPipelineCreate");

        OptixStackSizes stack{};
        for (auto group : groups)
            optixCheck(optixUtilAccumulateStackSizes(group, &stack, pipeline), "optixUtilAccumulateStackSizes");
        unsigned traversal = 0, state = 0, continuation = 0;
        optixCheck(optixUtilComputeStackSizes(&stack, 1, 0, 0, &traversal, &state, &continuation),
                   "optixUtilComputeStackSizes");
        optixCheck(optixPipelineSetStackSize(pipeline, traversal, state, continuation, 2),
                   "optixPipelineSetStackSize");
    }
};

struct Budget {
    size_t available = 0, total = 0, limit = 0, live = 0, peak = 0;
    Budget() {
        cudaCheck(cuMemGetInfo(&available, &total), "cuMemGetInfo");
        constexpr size_t reserve = 128U << 20;
        if (available <= reserve) throw CapacityError("Insufficient free CUDA memory");
        limit = available - reserve;
        if (const char* text = std::getenv("MACPOLY_CUDA_BUDGET_MIB")) {
            size_t mib = 0;
            auto end = text + std::strlen(text);
            auto parsed = std::from_chars(text, end, mib);
            require(parsed.ec == std::errc{} && parsed.ptr == end && mib && mib <= (SIZE_MAX >> 20),
                    "Invalid MACPOLY_CUDA_BUDGET_MIB");
            limit = std::min(limit, mib << 20);
        }
    }
};

struct Buffer {
    Budget& budget;
    CUdeviceptr address = 0;
    size_t size;

    Buffer(Budget& pool, size_t bytes) : budget(pool), size(bytes) {
        require(size != 0, "Empty GPU buffer");
        if (size > budget.limit - budget.live) throw CapacityError("CUDA allocation exceeds worker budget");
        cudaCheck(cuMemAlloc(&address, size), "cuMemAlloc");
        budget.live += size;
        budget.peak = std::max(budget.peak, budget.live);
    }
    Buffer(Buffer&& b) noexcept
        : budget(b.budget), address(std::exchange(b.address, 0)), size(b.size) {}
    Buffer& operator=(const Buffer&) = delete;
    ~Buffer() {
        if (address) {
            cuMemFree(address);
            budget.live -= size;
        }
    }
};

struct Storage {
    Budget budget;
    std::vector<Buffer> buffers;
    std::map<const uint8_t*, CUdeviceptr> blobs;

    CUdeviceptr upload(const void* data, size_t size) {
        Buffer dst(budget, size);
        cudaCheck(cuMemcpyHtoD(dst.address, data, size), "cuMemcpyHtoD");
        buffers.push_back(std::move(dst));
        return buffers.back().address;
    }

    template<typename T> const T* table(const std::vector<T>& values) {
        if (values.empty()) return nullptr;
        return reinterpret_cast<const T*>(upload(values.data(), sizeof(T) * values.size()));
    }

    // Scene::blobs interns equal digests. Keep each buffer resident just once
    // even if many meshes or material slots share the same attribute map.
    template<typename T> const T* blob(Bytes values) {
        auto [it, missing] = blobs.try_emplace(values.data());
        if (missing) it->second = upload(values.data(), values.size());
        return reinterpret_cast<const T*>(it->second);
    }

    OptixTraversableHandle build(OptixDeviceContext context, const OptixBuildInput& input) {
        OptixAccelBuildOptions options{};
        options.buildFlags = OPTIX_BUILD_FLAG_PREFER_FAST_TRACE;
        options.operation = OPTIX_BUILD_OPERATION_BUILD;
        OptixAccelBufferSizes sizes{};
        optixCheck(optixAccelComputeMemoryUsage(context, &options, &input, 1, &sizes),
                   "optixAccelComputeMemoryUsage");
        Buffer output(budget, sizes.outputSizeInBytes);
        Buffer scratch(budget, std::max(size_t(1), sizes.tempSizeInBytes));
        OptixTraversableHandle handle{};
        optixCheck(optixAccelBuild(context, nullptr, &options, &input, 1, scratch.address, scratch.size,
                                   output.address, output.size, &handle, nullptr, 0), "optixAccelBuild");
        cudaCheck(cuCtxSynchronize(), "CUDA acceleration build");
        buffers.push_back(std::move(output));
        return handle;
    }
};

OptixShaderBindingTable bindingTable(Storage& storage, const Renderer& render) {
    struct alignas(OPTIX_SBT_RECORD_ALIGNMENT) Record { char header[OPTIX_SBT_RECORD_HEADER_SIZE]; };
    Record records[3]{};
    for (unsigned i = 0; i < 3; ++i)
        optixCheck(optixSbtRecordPackHeader(render.groups[i], &records[i]), "optixSbtRecordPackHeader");
    const auto base = storage.upload(records, sizeof(records));
    OptixShaderBindingTable sbt{};
    sbt.raygenRecord = base;
    sbt.missRecordBase = base + sizeof(Record);
    sbt.missRecordCount = 1;
    sbt.missRecordStrideInBytes = sizeof(Record);
    sbt.hitgroupRecordBase = base + 2 * sizeof(Record);
    sbt.hitgroupRecordCount = 1;
    sbt.hitgroupRecordStrideInBytes = sizeof(Record);
    return sbt;
}

float3 vec(const RGB& rgb) {
    return {float(rgb[0]), float(rgb[1]), float(rgb[2])};
}

Matrix inverse(const Matrix& m) {
    double rows[4][8]{};
    for (int i = 0; i < 4; ++i) {
        for (int j = 0; j < 4; ++j) rows[i][j] = m[4 * j + i];
        rows[i][i + 4] = 1;
    }
    for (int col = 0; col < 4; ++col) {
        int pivot = col;
        for (int r = col + 1; r < 4; ++r)
            if (std::abs(rows[r][col]) > std::abs(rows[pivot][col])) pivot = r;
        if (pivot != col) std::swap(rows[col], rows[pivot]);
        double scale = rows[col][col];
        require(std::isfinite(scale) && scale != 0, "Singular camera matrix");
        for (double& v : rows[col]) v /= scale;
        for (int r = 0; r < 4; ++r) {
            if (r == col) continue;
            double factor = rows[r][col];
            for (int j = 0; j < 8; ++j) rows[r][j] -= factor * rows[col][j];
        }
    }
    Matrix result;
    for (int i = 0; i < 4; ++i)
        for (int j = 0; j < 4; ++j)
            result[4 * j + i] = rows[i][j + 4];
    return result;
}

RGB camera(const Scene& scene, mp::Params& params) {
    auto world = inverse(scene.view);
    auto camera = inverse(scene.projection);
    RGB eye{world[12], world[13], world[14]};
    params.eye = {};
    world[12] = world[13] = world[14] = 0;
    // inverse(P * relativeView) = inverse(relativeView) * inverse(P).
    for (int c = 0; c < 4; ++c) {
        for (int r = 0; r < 4; ++r) {
            double value = 0;
            for (int k = 0; k < 4; ++k) value += world[4 * k + r] * camera[4 * c + k];
            require(std::isfinite(float(value)), "Camera exceeds GPU precision");
            params.invVP[4 * c + r] = float(value);
        }
    }
    params.nearClip = float(scene.nearClip);
    params.farClip = float(scene.farClip);
    require(std::isfinite(eye[0]) && std::isfinite(eye[1]) && std::isfinite(eye[2]) &&
            params.nearClip > 0 && params.farClip > params.nearClip && std::isfinite(params.farClip),
            "Camera out of GPU range");
    return eye;
}

void uploadScene(const Scene& scene, mp::Params& params, Storage& storage, OptixDeviceContext context, const RGB& eye) {
    std::vector<mp::Material> materials;
    for (const auto& src : scene.materials) {
        mp::Material dst{};
        dst.color = vec(src.base);
        if (src.texture) {
            dst.width = unsigned(src.texture->width);
            dst.height = unsigned(src.texture->height);
            dst.pixels = storage.blob<uchar4>(src.texture->pixels);
        }
        materials.push_back(dst);
    }
    params.materials = storage.table(materials);
    if (std::any_of(materials.begin(), materials.end(), [](const auto& m) { return m.pixels; })) {
        // Decode once per scene instead of evaluating up to twelve powers
        // at every bilinear fetch. Preserve the Apple 12-bit linear grid.
        std::vector<float> linear(256);
        for (unsigned i = 0; i < linear.size(); ++i) {
            double c = i / 255.0;
            double value = c <= .04045 ? c / 12.92 : std::pow((c + .055) / 1.055, 2.4);
            linear[i] = float(std::round(value * 4095)) * (1.f / 4095.f);
        }
        params.linear = storage.table(linear);
    }
    std::vector<mp::Lamp> lights;
    // As in Metal, subtract the eye in double precision before uploading floats.
    for (const auto& src : scene.lights) {
        RGB p = src.position;
        for (int i = 0; i < 3; ++i) p[i] -= eye[i];
        lights.push_back({vec(p), vec(src.color), float(src.intensity)});
    }
    params.lights = storage.table(lights);
    params.lightCount = unsigned(lights.size());

    std::vector<mp::Mesh> meshes;
    std::vector<OptixTraversableHandle> geometry;
    std::map<std::pair<CUdeviceptr, CUdeviceptr>, std::pair<OptixTraversableHandle, unsigned>> built;
    for (const auto& src : scene.meshes) {
        mp::Mesh mesh{storage.blob<float3>(src.positions), storage.blob<float3>(src.normals),
                      storage.blob<float2>(src.uv), storage.blob<uint3>(src.indices), 0};
        const auto vertices = reinterpret_cast<CUdeviceptr>(mesh.positions);
        const auto indices = reinterpret_cast<CUdeviceptr>(mesh.indices);
        auto [entry, missing] = built.try_emplace(std::pair{vertices, indices});
        if (missing) {
            unsigned flags = OPTIX_GEOMETRY_FLAG_DISABLE_ANYHIT;
            OptixBuildInput input{};
            input.type = OPTIX_BUILD_INPUT_TYPE_TRIANGLES;
            auto& triangles = input.triangleArray;
            triangles.vertexBuffers = &vertices;
            triangles.vertexFormat = OPTIX_VERTEX_FORMAT_FLOAT3;
            triangles.vertexStrideInBytes = sizeof(float3);
            triangles.numVertices = unsigned(src.positions.size() / sizeof(float3));
            triangles.indexBuffer = indices;
            triangles.indexFormat = OPTIX_INDICES_FORMAT_UNSIGNED_INT3;
            triangles.indexStrideInBytes = sizeof(uint3);
            triangles.numIndexTriplets = unsigned(src.triangles);
            triangles.flags = &flags;
            triangles.numSbtRecords = 1;
            entry->second = {storage.build(context, input), unsigned(isOpen(src))};
        }
        mesh.open = entry->second.second;
        meshes.push_back(mesh);
        geometry.push_back(entry->second.first);
    }
    params.meshes = storage.table(meshes);

    std::vector<mp::Instance> instances;
    std::vector<OptixInstance> placements;
    for (const auto& src : scene.instances) {
        OptixInstance dst{};
        dst.instanceId = unsigned(instances.size());
        dst.visibilityMask = 255;
        dst.traversableHandle = geometry.at(src.mesh);
        // The wire format is column-major 4x4. OptiX uses row-major 3x4.
        auto& m = dst.transform;
        for (int row = 0; row < 3; ++row)
            for (int col = 0; col < 4; ++col)
                m[4 * row + col] = float(src.model[4 * col + row] - (col == 3 ? eye[row] : 0));
        const double det = double(m[0]) * (double(m[5])*m[10] - double(m[6])*m[9])
                         - double(m[1]) * (double(m[4])*m[10] - double(m[6])*m[8])
                         + double(m[2]) * (double(m[4])*m[9] - double(m[5])*m[8]);
        require(det != 0 && std::isfinite(det), "Instance is singular at GPU precision");
        instances.push_back({unsigned(src.mesh), unsigned(src.material), det < 0 ? -1 : 1});
        placements.push_back(dst);
    }
    params.instances = storage.table(instances);
    OptixBuildInput input{};
    input.type = OPTIX_BUILD_INPUT_TYPE_INSTANCES;
    input.instanceArray.instances = storage.upload(placements.data(), placements.size() * sizeof(OptixInstance));
    input.instanceArray.numInstances = unsigned(placements.size());
    params.world = storage.build(context, input);
    std::cerr << "OptiX GAS=" << built.size() << " instances=" << placements.size() << '\n';
}

} // namespace

std::vector<float> renderGPU(const Scene& scene, unsigned mode, std::string_view ptx,
                             std::span<const float> dome) {
    require(mode <= 3, "Unknown GPU render mode");
    require((mode && dome.empty()) || (dome.size() == 256 * 128 * 4 &&
            std::all_of(dome.begin(), dome.end(), [](float v) { return std::isfinite(v); })),
            "Expected a finite 256x128 RGBA dome");
    mp::Params params{};
    const RGB eye = camera(scene, params);
    params.width = unsigned(scene.width);
    params.height = unsigned(scene.height);
    params.transparent = scene.transparent;
    params.environment = vec(scene.environment);
    params.bounces = scene.bounces;
    params.mode = mode;

    Renderer render;
    render.initialize(ptx);
    Storage storage;
    const size_t pixels = scene.width * scene.height;
    size_t minimum = pixels * sizeof(float4) + dome.size_bytes() + sizeof(params);
    for (const auto& blob : scene.blobs.inventory) minimum += blob.second;
    if (minimum > storage.budget.limit) throw CapacityError("Film and assets exceed CUDA budget");
    auto sbt = bindingTable(storage, render);
    if (!dome.empty()) params.dome = reinterpret_cast<const float4*>(storage.upload(dome.data(), dome.size_bytes()));
    uploadScene(scene, params, storage, render.context, eye);

    Buffer film(storage.budget, pixels * sizeof(float4));
    params.film = reinterpret_cast<float4*>(film.address);
    // Keep exactly the same running-mean blocks and launch order. Batch only
    // their parameter uploads. The default stream serializes film updates.
    const unsigned samples = mode == 0 ? scene.samples : 1;
    const unsigned block = unsigned(std::clamp<size_t>((8U << 20) / pixels, 1, 16));
    const unsigned launches = (samples + block - 1) / block;
    std::array<mp::Params, 16> args;
    // Keep the one-launch path available even at the storage budget limit.
    const size_t available = (storage.budget.limit - storage.budget.live) / sizeof(params);
    const unsigned batch = unsigned(std::clamp<size_t>(available, 1, std::min<size_t>(args.size(), launches)));
    Buffer arguments(storage.budget, sizeof(params) * batch);
    // Build once per beauty frame. A missing mask means full traversal.
    if (!mode && samples >= 4) {
        auto mask = visibilityTiles(scene, eye, params.invVP);
        auto uniform = std::count(mask.begin(), mask.end(), 1);
        if (uniform && mask.size() <= storage.budget.limit - storage.budget.live) {
            params.uniformTiles = storage.table(mask);
            std::cerr << "Uniform tiles=" << uniform << "/" << mask.size() << '\n';
        }
    }
    std::vector<float> result;
    for (unsigned base = 0; base < launches; base += batch) {
        const unsigned count = std::min(batch, launches - base);
        for (unsigned i = 0; i < count; ++i) {
            args[i] = params;
            args[i].sampleStart = (base + i) * block;
            args[i].sampleCount = std::min(block, samples - args[i].sampleStart);
        }
        cudaCheck(cuMemcpyHtoD(arguments.address, args.data(), count * sizeof(params)), "Upload launch parameters");
        for (unsigned i = 0; i < count; ++i) {
            optixCheck(optixLaunch(render.pipeline, nullptr, arguments.address + i * sizeof(params),
                                   sizeof(params), &sbt, params.width, params.height, 1), "optixLaunch");
        }
        // Prepare host pages while the first launches are in flight. Sample
        // zero overwrites each GPU pixel before any subsequent film read.
        if (base == 0) result.resize(pixels * 4);
        cudaCheck(cuCtxSynchronize(), "CUDA ray tracing");
    }
    cudaCheck(cuMemcpyDtoH(result.data(), film.address, film.size), "Read CUDA film");
    for (size_t i = 0; i < result.size(); i += 4) {
        require(std::isfinite(result[i]) && std::isfinite(result[i+1]) &&
                std::isfinite(result[i+2]) && std::isfinite(result[i+3]), "Nonfinite CUDA film component");
        if (mode == 0) require(result[i+3] >= 0 && result[i+3] <= 1, "Invalid CUDA coverage");
    }
    const auto& budget = storage.budget;
    std::cerr << "OptiX SDK=" << OPTIX_VERSION << " launches=" << launches
              << " initialFreeBytes=" << budget.available << " totalDeviceBytes=" << budget.total
              << " peakExplicitAllocationBytes=" << budget.peak << '\n';
    return result;
}

} // namespace portable
