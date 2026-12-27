#!/bin/bash
# Builds T6PoC.app. usage: app.sh <iphoneos|iphonesimulator> <tekken6-nx, patched> <NX2Apple> <msl folder> <out>
set -euo pipefail
sdk="$1" t6="$(cd "$2" && pwd)" nx="$(cd "$3" && pwd)" msl="$(cd "$4" && pwd)" here="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$5"; out="$(cd "$5" && pwd)"
target=arm64-apple-ios16.4; [ "$sdk" = iphonesimulator ] && target=$target-simulator
root="$(xcrun --sdk $sdk --show-sdk-path)" app="$out/T6PoC.app" obj="$out/obj"
rm -rf "$app"; mkdir -p "$app/shaders" "$app/ppc" "$obj"
[ -d "$out/ppc" ] || tar xJf "$here/engine/ppc-tests.tar.xz" -C "$out"
S="$t6/sdk" P="$t6/app/thirdparty/plume"
inc="-I$here/engine -I$out/ppc -I$S/include -I$S/thirdparty/simde -I$S/thirdparty/simde/simde -I$S/thirdparty/fmt/include -I$S/thirdparty/spdlog/include"
base="-target $target -isysroot $root -O2 -DNDEBUG -w -fvisibility=hidden"
rex="$base -std=c++23 -ffp-contract=off -fno-strict-aliasing -fno-char8_t -DREX_PLATFORM_MAC=1 -DREX_PLATFORM_IOS=1 -DSPDLOG_FMT_EXTERNAL -DFMT_HEADER_ONLY $inc"
{
  for f in "$out"/ppc/*.cpp "$here"/engine/{ppc_runner,stubs,memory_test}.cpp "$S"/src/core/{ppc_estimates,memory_posix,mutex}.cpp; do
    echo "$rex -c $f -o $obj/$(basename "$f").o"; done
  echo "$base -std=c++20 -I$here/engine -I$P -c $here/engine/render.cpp -o $obj/render.o"
  echo "$base -std=c++20 -I$P -I$P/contrib/metal-cpp -c $P/plume_metal.cpp -o $obj/plume_metal.o"
  echo "$base -std=c++20 -fobjc-arc -I$P -c $here/patches/plume_apple_ios.mm -o $obj/plume_apple.o"
} > "$out/jobs.txt"
# macOS xargs refuses long replacements: hand over line numbers.
printf 'l="$(sed -n "$1p" "$0")"; xcrun clang++ $l || { echo "FAILED: ${l##* }"; exit 1; }\n' > "$out/one.sh"
seq "$(wc -l < "$out/jobs.txt")" | xargs -P "$(sysctl -n hw.ncpu)" -n1 bash -c "$(cat "$out/one.sh")" "$out/jobs.txt"
echo "C++ for $target: $(wc -l < "$out/jobs.txt" | tr -d ' ') files compiled"
U="$nx/frontend-ios/Sources/ShellUI"
xcrun --sdk $sdk swiftc -target $target -sdk "$root" -O -wmo -parse-as-library -module-name T6PoC -import-objc-header "$here/engine/engine.h" \
  "$here"/app/*.swift "$U/TouchLayout.swift" "$U/TouchPadGeometry.swift" "$obj"/*.o -lc++ \
  -framework UIKit -framework Metal -framework QuartzCore -framework Foundation -o "$app/T6PoC"
min=-mios-version-min=16.4; [ "$sdk" = iphonesimulator ] && min=-mios-simulator-version-min=16.4
ok=0 bad=0
for f in "$msl"/*.metal; do
  n="$(basename "$f" .metal)"
  if xcrun -sdk $sdk metal -std=metal3.0 $min -w -c "$f" -o "$obj/$n.air" 2> "$obj/$n.txt" && xcrun -sdk $sdk metallib "$obj/$n.air" -o "$obj/$n.metallib" 2>> "$obj/$n.txt"; then
    ok=$((ok+1)); else bad=$((bad+1)); echo "Metal refuses $n: $(grep -m1 error "$obj/$n.txt" | cut -c1-200)"; fi
done
echo "HOST SHADERS for $sdk: $ok compiled by Apple's compiler, $bad refused"
cp "$obj"/{overlay,present}_{vs,ps}.metallib "$app/shaders/"
cp "$out"/ppc/{tests.bin,names.txt} "$app/ppc/"
cp "$here/app/Info.plist" "$app/Info.plist"
[ "$sdk" = iphonesimulator ] && plutil -replace CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "$app/Info.plist"
xcrun vtool -show-build "$app/T6PoC" | grep -E 'platform|minos'; lipo -archs "$app/T6PoC"
