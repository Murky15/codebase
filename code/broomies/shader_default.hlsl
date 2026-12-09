struct VS_In {
  float3 pos : TEXCOORD0;
  float2 uv  : TEXCOORD1;
};

struct Instance_Data {
  float4 world_row0 : TEXCOORD2;
  float4 world_row1 : TEXCOORD3;
  float4 world_row2 : TEXCOORD4;
  float4 world_row3 : TEXCOORD5;

  float4 coords     : TEXCOORD6;
};

typedef struct {
  float4 pos       : SV_Position;
  float2 uv        : UV0;
  float2 uv_scale  : UV1;
  float2 uv_offset : UV2;
} PS_In, VS_Out;

cbuffer Vertex_Uniforms : register( b0, space1 ) {
  matrix view_proj;
};

SamplerState atlas_sampler : register( s0, space2 );
Texture2D atlas : register( t0, space2 );

VS_Out
vs_main (VS_In vert, Instance_Data inst) {
  PS_In result;
  matrix world = {
    inst.world_row0,
    inst.world_row1,
    inst.world_row2,
    inst.world_row3
  };
  float4 pos = float4(vert.pos, 1.0);
  matrix wvp = mul(view_proj, world);
  result.pos = mul(wvp, pos);
  result.uv        = vert.uv;
  result.uv_scale  = inst.coords.zw;
  result.uv_offset = inst.coords.xy;

  return result;
}

float4
ps_main (PS_In input) : SV_Target {
  float2 dim;
  atlas.GetDimensions(dim.x, dim.y);
  float2 texel = (input.uv * input.uv_scale) + input.uv_offset;
  float2 uv = texel / dim;

  return atlas.Sample(atlas_sampler, uv);
}