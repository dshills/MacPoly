cmake_minimum_required(VERSION 3.20)
project(MacPolyPortable LANGUAGES CXX)
find_package(PkgConfig REQUIRED)
pkg_check_modules(JSONC REQUIRED IMPORTED_TARGET json-c>=0.15)
pkg_check_modules(CRYPTO REQUIRED IMPORTED_TARGET libcrypto>=1.1.1)

add_executable(macpoly-portable main.cpp)
target_compile_features(macpoly-portable PRIVATE cxx_std_20)
target_compile_options(macpoly-portable PRIVATE -Wall -Wextra -Wpedantic)
target_link_libraries(macpoly-portable PRIVATE PkgConfig::JSONC PkgConfig::CRYPTO ${CMAKE_DL_LIBS})

include(CTest)
if(BUILD_TESTING)
    add_executable(nvidia-probe-test ProbeTest.cpp)
    target_compile_features(nvidia-probe-test PRIVATE cxx_std_20)
    target_compile_options(nvidia-probe-test PRIVATE -Wall -Wextra -Wpedantic)
    target_link_libraries(nvidia-probe-test PRIVATE PkgConfig::JSONC PkgConfig::CRYPTO ${CMAKE_DL_LIBS})
    set_target_properties(nvidia-probe-test PROPERTIES ENABLE_EXPORTS ON)
    add_test(NAME nvidia-preflight COMMAND nvidia-probe-test)

    add_executable(visibility-test VisibilityTest.cpp)
    target_compile_features(visibility-test PRIVATE cxx_std_20)
    target_compile_options(visibility-test PRIVATE -Wall -Wextra -Wpedantic)
    target_link_libraries(visibility-test PRIVATE PkgConfig::JSONC PkgConfig::CRYPTO)
    add_test(NAME portable-visibility COMMAND visibility-test "${CMAKE_CURRENT_SOURCE_DIR}/../../Fixtures/Distributed/Chart")

    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    add_test(NAME portable-scene
        COMMAND ${Python3_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/test.py $<TARGET_FILE:macpoly-portable>)
endif()

option(MACPOLY_OPTIX "Build the Linux CUDA/OptiX surface-1 renderer" OFF)
if(MACPOLY_OPTIX)
    if(NOT CMAKE_SYSTEM_NAME STREQUAL "Linux" OR NOT CMAKE_SYSTEM_PROCESSOR STREQUAL "x86_64")
        message(FATAL_ERROR "The OptiX worker requires Linux x86-64")
    endif()
    find_package(CUDAToolkit 12.8 REQUIRED)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    find_path(OPTIX_INCLUDE_DIR optix.h REQUIRED)
    set(inputs "${CMAKE_CURRENT_SOURCE_DIR}/../../Fixtures/Distributed")
    file(GLOB blobs CONFIGURE_DEPENDS "${inputs}/Chart/blobs/*")
    add_custom_command(OUTPUT Trace.ptx
        COMMAND "${CUDAToolkit_NVCC_EXECUTABLE}" -ptx -std=c++17 -arch=compute_75
            "-I${OPTIX_INCLUDE_DIR}" "${CMAKE_CURRENT_SOURCE_DIR}/Trace.cu" -o Trace.ptx
        DEPENDS Trace.cu GPU.h VERBATIM)
    add_custom_command(OUTPUT Embedded.h
        COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/embed.py" Trace.ptx Embedded.h
        DEPENDS embed.py Trace.ptx "${inputs}/Studio.f16" "${inputs}/M1.rgba"
                "${inputs}/Chart/scene.json" ${blobs} VERBATIM)
    target_sources(macpoly-portable PRIVATE Embedded.h Optix.cpp)
    target_compile_definitions(macpoly-portable PRIVATE MACPOLY_OPTIX)
    target_include_directories(macpoly-portable PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
    target_include_directories(macpoly-portable SYSTEM PRIVATE "${OPTIX_INCLUDE_DIR}")
    target_link_libraries(macpoly-portable PRIVATE CUDA::cuda_driver)
endif()
