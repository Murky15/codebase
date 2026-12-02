struct VS_In {
  float3 pos : TEXCOORD0;
  float4 col : TEXCOORD1;
};

typedef struct {
  float4 pos : SV_Position;
  float4 col : COLOR;
} PS_In, VS_Out;

cbuffer Vertex_Uniforms : register( b0, space1 ) {
  matrix view_proj;
}

VS_Out
vs_main (VS_In input) {
  PS_In result;
  result.pos = mul(view_proj, float4(input.pos, 1.0));
  //result.pos = float4(input.pos, 1.0);
  result.col = input.col;

  return result;
}

float4
ps_main (PS_In input) : SV_Target {
  return input.col;
}