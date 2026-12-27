#!/bin/bash
# usage: metal.sh <tekken6-nx> <msl>
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)" P="$1/app/thirdparty/plume"
build() { # sdk target apple.mm frameworks...
  local sdk=$1 t=$2 mm=$3; shift 3; local o=m-$sdk r; r="$(xcrun --sdk $sdk --show-sdk-path)"; mkdir -p $o/sh
  local f="-target $t -isysroot $r -std=c++20 -O1 -g -w -I$here/engine -I$P -I$P/contrib/metal-cpp"
  for s in "$here/tools/metal_main.cpp" "$here/engine/render.cpp" "$P/plume_metal.cpp" "$mm"; do
    x=; [[ $s == *.mm ]] && x=-fobjc-arc
    xcrun clang++ $f $x -c "$s" -o $o/$(basename $s).o & done; wait
  xcrun clang++ -target $t -isysroot $r $o/*.o -framework Metal -framework QuartzCore -framework Foundation "$@" -o $o/t || return 1
  for n in overlay_vs overlay_ps present_vs present_ps; do
    v=-mmacosx-version-min=14.0; [ $sdk = iphonesimulator ] && v=-mios-simulator-version-min=16.4
    xcrun -sdk $sdk metal -std=metal3.0 $v -w -c "$msl/$n.metal" -o $o/$n.air && xcrun -sdk $sdk metallib $o/$n.air -o $o/sh/$n.metallib; done
}
msl="$2"
watch() { local out=$1; shift; "$@" > $out 2>&1 & local p=$!; for i in $(seq 60); do kill -0 $p 2>/dev/null || break; sleep 1; done
  kill -0 $p 2>/dev/null && { echo "HANGS (60 s)"; pkill -x t; kill $p; }; head -c 6000 $out; echo; }
build macosx arm64-apple-macos14.0 "$P/plume_apple.mm" -framework AppKit -framework IOKit && {
  echo "=== macOS"; watch o1 m-macosx/t m-macosx/sh; echo "=== macOS, Metal validation"; watch o2 env MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1 m-macosx/t m-macosx/sh; }
build iphonesimulator arm64-apple-ios16.4-simulator "$here/patches/plume_apple_ios.mm" -framework UIKit && {
  u="$(xcrun simctl list devices available | grep -E 'iPhone' | tail -1 | grep -oE '[0-9A-F-]{36}')"; xcrun simctl boot $u; xcrun simctl bootstatus $u > /dev/null
  echo "=== simulator"; watch o3 xcrun simctl spawn $u $PWD/m-iphonesimulator/t $PWD/m-iphonesimulator/sh
  echo "=== simulator, Metal validation"; watch o4 env SIMCTL_CHILD_MTL_DEBUG_LAYER=1 xcrun simctl spawn $u $PWD/m-iphonesimulator/t $PWD/m-iphonesimulator/sh; }
true
