#!/bin/bash
# Renut's host shaders, HLSL -> SPIR-V (DXC) -> Metal's language (SPIRV-Cross), on Linux.
# usage: shaders.sh <tekken6-nx> <dxc-bin> <SPIRV-Cross> <out>
set -uo pipefail
src="$1/app/src/renut_engine/gpu/shaders/host" dxc="$2" cross="$3" out="$4" here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$out/spv" "$out/msl" "$out/obj"
for f in spirv_cross spirv_parser spirv_cross_parsed_ir spirv_cfg spirv_glsl spirv_msl; do echo $f; done |
  xargs -P4 -I{} g++ -O1 -c "$cross/{}.cpp" -o "$out/obj/{}.o" || exit 1
g++ -O1 -std=c++17 -I"$cross" "$here/spirv_to_msl.cpp" "$out"/obj/spirv_{cross,parser,cross_parsed_ir,cfg,glsl,msl}.o -o "$out/to_msl" || exit 1
chmod +x "$dxc/bin/x64/dxc-linux"
run() { LD_LIBRARY_PATH="$dxc/lib/x64" "$dxc/bin/x64/dxc-linux" "$@"; }
ok=0 bad=0
inc="$1/app/thirdparty/reblue-XenosRecomp/XenosRecomp"
for f in "$src"/*.hlsl "$here"/own/*.hlsl; do
  s="$(basename "$f" .hlsl)"; y=; [[ $s == *_vs ]] && y=-fvk-invert-y
  a="-E main -HV 2021 -all-resources-bound -Wno-ignored-attributes -spirv -fspv-target-env=vulkan1.2 -fvk-use-dx-layout -I$inc $y"
  run -T "${s##*_}_6_0" $a -Fo "$out/spv/$s.spv" "$f" > "$out/$s.txt" 2>&1 ||
    run -T "${s##*_}_6_2" -enable-16bit-types $a -Fo "$out/spv/$s.spv" "$f" > "$out/$s.txt" 2>&1 ||
    { bad=$((bad+1)); echo "DXC refuses $s: $(grep -m1 error "$out/$s.txt" | cut -c1-160)"; continue; }
  if "$out/to_msl" "$out/spv/$s.spv" "$out/msl/$s.metal" > "$out/$s.txt" 2>&1; then ok=$((ok+1))
  else bad=$((bad+1)); rm -f "$out/msl/$s.metal"; echo "SPIRV-Cross refuses $s: $(head -1 "$out/$s.txt" | cut -c1-160)"; fi
done
echo "SHADERS to MSL: $ok made, $bad refused"
