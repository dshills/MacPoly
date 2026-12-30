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

    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    add_test(NAME portable-scene
        COMMAND ${Python3_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/test.py $<TARGET_FILE:macpoly-portable>)
endif()
