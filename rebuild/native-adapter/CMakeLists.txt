# Minimal UE4SS cppmod adapter for the Rust rebuild (doc 09 R1).
#
# BUILD-BLOCKED on the dev host: no C/C++ toolchain installed and RE-UE4SS/UEPseudo
# sources are fetched out-of-band (anonymously cloneable over HTTPS; the legacy SSH
# submodule failure was key-only). On a runner with MSVC + sources:
#   cmake -S rebuild/native-adapter -B build \
#         -DUE4SS_SOURCE=/path/to/RE-UE4SS -G "Visual Studio 17 2022" -A x64
#   cmake --build build --config Release
# Deploy the DLL as main.dll into <game>/Binaries/Win64/ue4ss/Mods/AleRebuild/dlls/.

cmake_minimum_required(VERSION 3.22)
project(AleRebuildAdapter CXX)

set(UE4SS_SOURCE "" CACHE PATH "Path to a RE-UE4SS checkout")
if(NOT UE4SS_SOURCE)
    message(FATAL_ERROR
        "UE4SS_SOURCE is required. Fetch RE-UE4SS (and its deps/first/Unreal UEPseudo "
        "submodule) out-of-band; do not redistribute private dependencies.")
endif()

add_subdirectory(${UE4SS_SOURCE} ${CMAKE_BINARY_DIR}/ue4ss EXCLUDE_FROM_ALL)

add_library(AleRebuild SHARED src/CppMod.cpp)
target_link_libraries(AleRebuild PRIVATE UE4SS)
target_include_directories(AleRebuild PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../native-bridge/include)