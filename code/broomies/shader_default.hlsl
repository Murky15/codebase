struct VS_In {
  float3 pos : TEXCOORD0;
  float4 col : TEXCOORD1;
};

typedef struct {
  float4 pos : SV_Position;
  float4 col : COLOR;
} PS_In, VS_Out;

struct Instance_Data {
  float4 world_row0 : TEXCOORD2;
  float4 world_row1 : TEXCOORD3;
  float4 world_row2 : TEXCOORD4;
  float4 world_row3 : TEXCOORD5;
};

cbuffer Vertex_Uniforms : register( b0, space1 ) {
  matrix view_proj;
};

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
  result.col = vert.col;
  //result.pos = float4(vert.pos, 1.0);

  return result;
}

float4
ps_main (PS_In input) : SV_Target {
  return input.col;
}