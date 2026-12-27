#!/bin/bash
# The whole ReXGlue SDK of tekken6-nx for iphoneos arm64: how many files compile, which do not, what links.
# usage: sdk.sh <tekken6-nx> <patch>
set -uo pipefail
t6="$(cd "$1" && pwd)"; patch="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
git -C "$t6" apply --directory=sdk "$patch" || exit 1
command -v ninja > /dev/null || brew install -q ninja
cc="$(xcrun --sdk iphoneos --find clang)"
cmake -S "$t6/sdk" -B b -G Ninja -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_SYSTEM_PROCESSOR=arm64 -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=16.4 -DREX_PLATFORM_IOS=1 -DCMAKE_MACOSX_BUNDLE=OFF -DCMAKE_BUILD_TYPE=Release -DREXGLUE_ENABLE_TRACY=OFF -DREXGLUE_USE_VULKAN=ON -DREXGLUE_ENABLE_DESKTOP_SDL_BACKENDS=OFF \
  -DREXGLUE_OUTPUT_IN_BUILD=ON -DCMAKE_C_COMPILER="$cc" -DCMAKE_CXX_COMPILER="$cc++" -DCMAKE_OBJC_COMPILER="$cc" -DCMAKE_OBJCXX_COMPILER="$cc++" -DCMAKE_ASM_COMPILER="$cc" > cfg.txt 2>&1
rc=$?; grep -A12 "CMake Error" cfg.txt | head -60; tail -25 cfg.txt; [ $rc = 0 ] || exit 1
ninja -C b -k 0 rexruntime rexgpu-xenos > build.txt 2>&1; echo "ninja: $?"
echo "=== object files made: $(find b -name '*.o' | wc -l)"; echo "=== rules failed: $(grep -c '^FAILED' build.txt)"
grep '^FAILED' build.txt | cut -c1-200 | head -60
echo "=== errors"; grep -E 'error:|Undefined|referenced from' build.txt | sed "s#$t6/##" | sort | uniq -c | sort -rn | cut -c1-240 | head -70
echo "=== libraries"; find b -name 'librex*' -o -name '*.dylib' | xargs ls -la
