#!/usr/bin/env bash
#
# mayhem/build.sh — builds cmkr (sanitized, for the fuzz harness) and cmkr (normal flags, for test.sh).
# Runs in the commit image as `mayhem` in /mayhem. Offline: cmkr vendors all of its dependencies.
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
: "${SRC:=/mayhem}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

# SanCov on the project objects is required: LIB_FUZZING_ENGINE only instruments the harness TU.
FUZZ_FLAGS="$SANITIZER_FLAGS -fsanitize=fuzzer-no-link $DEBUG_FLAGS"

# 1) The project itself, sanitized + instrumented. build-fuzz/ is gitignored (build*/).
cmake -S . -B build-fuzz -G Ninja \
    -DCMAKE_C_FLAGS="$FUZZ_FLAGS" -DCMAKE_CXX_FLAGS="$FUZZ_FLAGS"
cmake --build build-fuzz -j"$MAYHEM_JOBS" --target cmkr

# Every object of the cmkr executable except main.cpp (the harness replaces it).
mapfile -t OBJS < <(find build-fuzz/CMakeFiles/cmkr.dir/src -name '*.o' ! -name 'main.cpp.o' | sort)
[ "${#OBJS[@]}" -gt 0 ]
INCS=(-Iinclude -Ibuild-fuzz/include -Ithird_party/filesystem-1.5.2/include -Ithird_party/ordered-map-1.0.0/include
      -Ithird_party/toml11-3.8.1 -Ithird_party/variant-1.4.0/include)

# 2) Harness: libFuzzer binary + standalone reproducer, with leak detection off.
$CXX $FUZZ_FLAGS -c mayhem/lsan_off.cc -o build-fuzz/lsan_off.o
$CXX $FUZZ_FLAGS -std=c++11 -DTOML11_USE_UNRELEASED_TOML_FEATURES "${INCS[@]}" -c mayhem/fuzz_generate_cmake.cc -o build-fuzz/harness.o
$CXX $FUZZ_FLAGS $LIB_FUZZING_ENGINE build-fuzz/harness.o "${OBJS[@]}" build-fuzz/lsan_off.o -o "$SRC/fuzz_generate_cmake"
$CC $FUZZ_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o build-fuzz/standalone_main.o
$CXX $FUZZ_FLAGS build-fuzz/standalone_main.o build-fuzz/harness.o "${OBJS[@]}" build-fuzz/lsan_off.o -o "$SRC/fuzz_generate_cmake-standalone"

# 3) The test-suite binary: plain cmkr, project's NORMAL flags.
cmake -S . -B build-tests -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS="$COVERAGE_FLAGS" -DCMAKE_CXX_FLAGS="$COVERAGE_FLAGS"
cmake --build build-tests -j"$MAYHEM_JOBS" --target cmkr
