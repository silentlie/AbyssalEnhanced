cmake_minimum_required(VERSION 3.22)

project(AleNativePoc)

# UE4SS C++ PoC for the actor-destruction surfaces (issue #50, feasibility record:
# docs/phase-1e-native-cpp-feasibility.md). Build wiring mirrors the public
# UE4SSCPPTemplate: the RE-UE4SS source tree provides the UE4SS target and the
# UEPseudo engine headers via its deps/first submodules.
#
# DEPENDENCY BLOCKER (verified 2026-12-22): deps/first/Unreal (UEPseudo) is a
# private, Epic-gated repo — anonymous clones return "Repository not found".
# Fetch RE-UE4SS with `git submodule update --init --recursive` using an
# Epic-linked GitHub account, then point this build at it:
#   cmake -S native/cpp-poc -B build -DUE4SS_SOURCE=/path/to/RE-UE4SS
#   cmake --build build --config Game__Shipping__Win64
# If UE4SS_SOURCE is unset, ./RE-UE4SS next to this file is used.
if(NOT DEFINED UE4SS_SOURCE)
    set(UE4SS_SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/RE-UE4SS")
endif()
if(NOT EXISTS "${UE4SS_SOURCE}/CMakeLists.txt")
    message(FATAL_ERROR "UE4SS_SOURCE '${UE4SS_SOURCE}' has no CMakeLists.txt — fetch RE-UE4SS with its submodules first (see comment above)")
endif()

add_subdirectory(${UE4SS_SOURCE} RE-UE4SS-build)

add_library(AleNativePoc SHARED src/dllmain.cpp)
target_link_libraries(AleNativePoc PRIVATE UE4SS)

# Deploy manually (documented in README): copy the built DLL as main.dll into
# <game>/Binaries/Win64/ue4ss/Mods/AleNativePoc/dlls/ and enable it in mods.txt.