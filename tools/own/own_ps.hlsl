#define RENUT_RECOMP
#include "shader_common.h"
// Own test shader in the form XenosRecomp writes (no game shader).
float4 main(in float4 iPos : SV_Position, in float2 uv : TEXCOORD0, in float3 n : TEXCOORD1) : SV_Target0 {
  uint t = RENUT_SHARED_UINT(0), s = RENUT_SHARED_UINT(384);
  float4 c = tfetch2D(t, s, uv, 0.0.xx);
  c += tfetch2DLevel(t, s, uv, 0.0.xx, 1.0) * g_UboPixel.v[3];
  if (BOOL_BIT(130)) c.rgb += n * g_UboPixel.v[7].w;
  if (g_SpecConstants() & SPEC_CONSTANT_ALPHA_TEST) clip(c.a - g_AlphaThreshold);
  return c;
}
