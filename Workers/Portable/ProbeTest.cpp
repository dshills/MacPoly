// The symbols below belong only to this test executable. Passing nullptr
// to dlopen resolves them from the process image on macOS and Linux.
#include "NvidiaProbe.hpp"
#include <cstdlib>
#include <iostream>

using namespace portable;
static int initError, devices, memoryError, retained, pushed, current;
static int contexts[2];

extern "C" {
int cuInit(unsigned flags) { return flags ? 1 : initError; }
int cuGetErrorName(int, const char** name) { *name = "SIMULATED_DRIVER_ERROR"; return 0; }
int cuDriverGetVersion(int* value) { *value = 12060; return 0; }
int cuDeviceGetCount(int* value) { *value = devices; return 0; }
int cuDeviceGet(int* device, int index) { *device = index; return 0; }
int cuDeviceGetName(char* name, int length, int) {
    std::strncpy(name, "Simulated GPU", length);
    return 0;
}
int cuDeviceGetAttribute(int* value, int kind, int device) {
    *value = kind == 75 ? 8 : device;
    return kind != 75 && kind != 76;
}
int cuDevicePrimaryCtxRetain(void** context, int device) {
    *context = &contexts[device];
    ++retained;
    return 0;
}
int cuDevicePrimaryCtxRelease_v2(int) { --retained; return 0; }
int cuCtxPushCurrent_v2(void* context) {
    current = context == &contexts[0] ? 0 : 1;
    ++pushed;
    return 0;
}
int cuCtxPopCurrent_v2(void** context) {
    *context = &contexts[current];
    --pushed;
    return 0;
}
int cuMemGetInfo_v2(size_t* available, size_t* total) {
    *available = (size_t(9) << 30) + current;
    *total = size_t(12) << 30;
    return current == 0 ? memoryError : 0;
}
void optixQueryFunctionTable() { std::abort(); } // Never call an unnegotiated ABI.
}

static bool contains(JSON report, const char* key, std::string_view expected) {
    return std::string_view(json_object_get_string(field(report, key))).find(expected) != std::string_view::npos;
}

static Document check(bool passed, const char* status, bool platform = true,
                      const char* cuda = nullptr, const char* optix = nullptr) {
    Document doc(json_object_new_object(), json_object_put);
    require(nvidia::probe(doc.get(), platform, cuda, optix) == passed, "Incorrect preflight result");
    require(contains(doc.get(), "status", status), "Incorrect status");
    require(!json_object_get_boolean(field(doc.get(), "enabled")), "Probe enabled adapter");
    require(!json_object_get_boolean(field(doc.get(), "qualified")), "Probe qualified adapter");
    require(!pushed && !retained, "Context leaked");
    return doc;
}

int main() {
    try {
        check(false, "UNSUPPORTED_PLATFORM", false);
        const char* missing = "/dev/null/nonexistent-driver.so";
        auto absent = check(false, "BLOCKED", true, missing, missing);
        field(field(absent.get(), "cuda"), "error");
        field(field(absent.get(), "optix"), "error");

        try {
            nvidia::Library(nullptr).symbol<void*>("absentProbeEntry");
            throw std::runtime_error("Unexpected symbol");
        } catch (const std::runtime_error& error) {
            require(std::string_view(error.what()).find("absentProbeEntry") != std::string_view::npos,
                    "Missing symbol needs its name in the diagnostic");
        }

        initError = 803;
        auto failed = check(false, "BLOCKED");
        require(contains(field(failed.get(), "cuda"), "error", "cuInit returned CUDA error 803 (SIMULATED_DRIVER_ERROR)"),
                "Initialization diagnostic missing");
        require(json_object_get_boolean(field(field(failed.get(), "optix"), "queryEntryPointFound")),
                "OptiX probe skipped after CUDA failure");
        initError = 0;
        auto empty = check(false, "BLOCKED");
        require(contains(field(empty.get(), "cuda"), "error", "No visible"), "Empty inventory not explained");

        devices = 2;
        memoryError = 2;
        auto partial = check(false, "BLOCKED");
        auto records = field(field(partial.get(), "cuda"), "devices");
        require(json_object_array_length(records) == 2, "Incomplete inventory");
        require(contains(json_object_array_get_idx(records, 0), "error", "cuMemGetInfo"), "Memory failure lost");
        require(json_object_get_uint64(field(json_object_array_get_idx(records, 1), "freeBytes")) == (9ULL << 30) + 1,
                "Incorrect live device memory");
        memoryError = 0;
        auto noOptix = check(false, "BLOCKED", true, nullptr, missing);
        require(json_object_get_boolean(field(field(noOptix.get(), "cuda"), "inspected")), "CUDA inventory lost");

        auto ready = check(true, "PREFLIGHT_ONLY");
        auto cuda = field(ready.get(), "cuda");
        require(json_object_get_int(field(cuda, "driverAPIVersion")) == 12060, "Missing driver API version");
        auto gpu = json_object_array_get_idx(field(cuda, "devices"), 1);
        require(json_object_get_uint64(field(gpu, "totalBytes")) == 12ULL << 30, "Memory truncated");
        require(json_object_get_int(json_object_array_get_idx(field(gpu, "computeCapability"), 1)) == 1,
                "Wrong compute capability");
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
