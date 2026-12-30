#pragma once

#include "IO.hpp"
#include <dlfcn.h>

namespace portable::nvidia {

#if defined(__linux__) && defined(__x86_64__)
constexpr bool supported = true;
#else
constexpr bool supported = false;
#endif

class Library {
    void* handle;
public:
    explicit Library(const char* path) : handle(dlopen(path, RTLD_NOW | RTLD_LOCAL)) {
        if (!handle) {
            const char* detail = dlerror();
            throw std::runtime_error(detail ? detail : "Cannot load NVIDIA driver library");
        }
    }
    Library(const Library&) = delete;
    Library& operator=(const Library&) = delete;
    ~Library() { dlclose(handle); }

    template<typename Fn>
    Fn symbol(const char* name) const {
        auto address = dlsym(handle, name);
        if (!address) throw std::runtime_error(std::string("Missing driver entry point ") + name);
        return reinterpret_cast<Fn>(address);
    }

    void check(const char* operation, int result) const {
        if (!result) return;
        auto describe = reinterpret_cast<int (*)(int, const char**)>(dlsym(handle, "cuGetErrorName"));
        const char* name = nullptr;
        std::string message = std::string(operation) + " returned CUDA error " + std::to_string(result);
        if (describe && describe(result, &name) == 0 && name) message += std::string(" (") + name + ")";
        throw std::runtime_error(message);
    }
};

// CUDA Driver API, Linux LP64 ABI. A primary context is needed for a live
// free-memory reading. Resolve every cleanup operation before retaining it.
inline void memory(const Library& driver, int device, JSON record) {
    using Context = void*;
    auto retain = driver.symbol<int (*)(Context*, int)>("cuDevicePrimaryCtxRetain");
    auto release = driver.symbol<int (*)(int)>("cuDevicePrimaryCtxRelease_v2");
    auto push = driver.symbol<int (*)(Context)>("cuCtxPushCurrent_v2");
    auto pop = driver.symbol<int (*)(Context*)>("cuCtxPopCurrent_v2");
    auto info = driver.symbol<int (*)(size_t*, size_t*)>("cuMemGetInfo_v2");
    size_t free = 0, total = 0;
    Context context = nullptr, removed = nullptr;
    driver.check("cuDevicePrimaryCtxRetain", retain(&context, device));
    const int pushed = push(context);
    const int queried = pushed ? 0 : info(&free, &total);
    const int popped = pushed ? 0 : pop(&removed);
    const int released = release(device);
    driver.check("cuCtxPushCurrent", pushed);
    driver.check("cuMemGetInfo", queried);
    driver.check("cuCtxPopCurrent", popped);
    driver.check("cuDevicePrimaryCtxRelease", released);
    require(total && free <= total, "Invalid CUDA memory reading");
    json_object_object_add(record, "totalBytes", json_object_new_uint64(total));
    json_object_object_add(record, "freeBytes", json_object_new_uint64(free));
    require(free > 0, "No free CUDA device memory");
}

inline void inventory(const Library& driver, JSON cuda, JSON devices) {
    driver.check("cuInit", driver.symbol<int (*)(unsigned)>("cuInit")(0));
    int version = 0, count = 0;
    driver.check("cuDriverGetVersion", driver.symbol<int (*)(int*)>("cuDriverGetVersion")(&version));
    json_object_object_add(cuda, "driverAPIVersion", json_object_new_int(version));
    driver.check("cuDeviceGetCount", driver.symbol<int (*)(int*)>("cuDeviceGetCount")(&count));
    json_object_object_add(cuda, "deviceCount", json_object_new_int(count));
    require(count > 0, "No visible CUDA devices. Check device access and CUDA_VISIBLE_DEVICES.");
    auto get = driver.symbol<int (*)(int*, int)>("cuDeviceGet");
    auto name = driver.symbol<int (*)(char*, int, int)>("cuDeviceGetName");
    auto attribute = driver.symbol<int (*)(int*, int, int)>("cuDeviceGetAttribute");
    constexpr int capabilityMajor = 75, capabilityMinor = 76;
    int failed = 0;
    for (int ordinal = 0; ordinal < count; ++ordinal) {
        auto record = json_object_new_object();
        json_object_array_add(devices, record);
        json_object_object_add(record, "ordinal", json_object_new_int(ordinal));
        try {
            int device = 0, major = 0, minor = 0;
            char model[256]{};
            driver.check("cuDeviceGet", get(&device, ordinal));
            driver.check("cuDeviceGetName", name(model, sizeof(model) - 1, device));
            json_object_object_add(record, "model", json_object_new_string(model));
            driver.check("cuDeviceGetAttribute", attribute(&major, capabilityMajor, device));
            driver.check("cuDeviceGetAttribute", attribute(&minor, capabilityMinor, device));
            auto capability = json_object_new_array();
            json_object_array_add(capability, json_object_new_int(major));
            json_object_array_add(capability, json_object_new_int(minor));
            json_object_object_add(record, "computeCapability", capability);
            memory(driver, device, record);
        } catch (const std::runtime_error& error) {
            json_object_object_add(record, "error", json_object_new_string(error.what()));
            ++failed;
        }
    }
    require(!failed, "One or more CUDA devices failed inspection. See devices for details.");
}

// The production command supplies only the system driver sonames. Tests use
// their own process image to exercise the same ABI without touching hardware.
inline bool probe(JSON report, bool platform = supported, const char* cudaPath = "libcuda.so.1",
                  const char* optixPath = "libnvoptix.so.1") {
    json_object_object_add(report, "diagnostic", json_object_new_string("nvidia-preflight"));
    json_object_object_add(report, "backend", json_object_new_string("cudaOptix"));
    json_object_object_add(report, "enabled", json_object_new_boolean(false));
    json_object_object_add(report, "qualified", json_object_new_boolean(false));
    if (!platform) {
        json_object_object_add(report, "status", json_object_new_string("UNSUPPORTED_PLATFORM"));
        json_object_object_add(report, "reason", json_object_new_string("The NVIDIA preflight requires Linux x86-64."));
        return false;
    }
    auto cuda = json_object_new_object(), devices = json_object_new_array(), optix = json_object_new_object();
    json_object_object_add(report, "cuda", cuda);
    json_object_object_add(cuda, "devices", devices);
    json_object_object_add(report, "optix", optix);
    bool inspected = false, found = false;
    try {
        inventory(Library(cudaPath), cuda, devices);
        inspected = true;
    } catch (const std::runtime_error& error) {
        json_object_object_add(cuda, "error", json_object_new_string(error.what()));
    }
    try {
        // A future adapter must negotiate the pinned SDK's ABI and run a real launch.
        Library(optixPath).symbol<void*>("optixQueryFunctionTable");
        found = true;
    } catch (const std::runtime_error& error) {
        json_object_object_add(optix, "error", json_object_new_string(error.what()));
    }
    json_object_object_add(cuda, "inspected", json_object_new_boolean(inspected));
    json_object_object_add(optix, "queryEntryPointFound", json_object_new_boolean(found));
    const bool passed = inspected && found;
    json_object_object_add(report, "status", json_object_new_string(passed ? "PREFLIGHT_ONLY" : "BLOCKED"));
    json_object_object_add(report, "reason", json_object_new_string(passed
        ? "Driver inventory only. OptiX ABI negotiation, kernel launch and render qualification are pending."
        : "Check the NVIDIA display driver installation, library visibility and GPU access."));
    return passed;
}

} // namespace portable::nvidia
