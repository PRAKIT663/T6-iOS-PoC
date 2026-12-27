#define RENUT_RECOMP
#include "shader_common.h"
struct O { float4 p : SV_Position; float2 uv : TEXCOORD0; float3 n : TEXCOORD1; };
O main(in uint id : SV_VertexID, [[vk::location(0)]] in float4 pos : POSITION0) {
  O o; float4x4 m = float4x4(g_UboVertex.v[0], g_UboVertex.v[1], g_UboVertex.v[2], g_UboVertex.v[3]);
  o.p = mul(m, pos); o.uv = pos.xy;
  o.n = asfloat(vk::RawBufferLoad<uint3>(g_VertexFetchDataAddress + id * 12));
  return o;
}
