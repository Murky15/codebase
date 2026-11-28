package main

import "core:fmt"
import "vendor:sdl3"

Vec2 :: [2]f32;
Vec3 :: [3]f32;
Vec4 :: [4]f32;

Vertex :: struct {
  pos: Vec3,
  color: Vec4,
}

WINDOW_SCALE  :: 3;
WINDOW_WIDTH  :: 640 * WINDOW_SCALE;
WINDOW_HEIGHT :: 360 * WINDOW_SCALE;

gpu_create_and_upload_buffer :: proc(gpu: ^sdl3.GPUDevice, data: []$T, usage: sdl3.GPUBufferUsageFlags) -> ^sdl3.GPUBuffer {
  if len(data) == 0 do return nil;
  size := u32(len(data) * size_of(T));

  transfer := sdl3.CreateGPUTransferBuffer(gpu, {usage = .UPLOAD, size = size});
  mapped := cast([^]T) sdl3.MapGPUTransferBuffer(gpu, transfer, false);
  copy(mapped[:len(data)], data);
  sdl3.UnmapGPUTransferBuffer(gpu, transfer);

  buffer := sdl3.CreateGPUBuffer(gpu, {usage = usage, size = size});
  copy_commands := sdl3.AcquireGPUCommandBuffer(gpu);
  copy_pass := sdl3.BeginGPUCopyPass(copy_commands);
  sdl3.UploadToGPUBuffer(copy_pass, {transfer, 0}, {buffer, 0, size}, false);
  sdl3.EndGPUCopyPass(copy_pass);
  upload_result := sdl3.SubmitGPUCommandBuffer(copy_commands);
  fmt.assertf(upload_result, "Unable to create/upload buffer data to GPU.");

  return buffer;
}

main :: proc() {
  _ = sdl3.Init({.VIDEO, .AUDIO});
  window := sdl3.CreateWindow("Broomies", WINDOW_WIDTH, WINDOW_HEIGHT, {.RESIZABLE});
  fmt.assertf(window != nil, "Could not create window: %s.", sdl3.GetError());
  gpu := sdl3.CreateGPUDevice({.DXIL, .SPIRV}, true, nil);
  fmt.assertf(gpu != nil, "Could not create GPU device: %s.", sdl3.GetError());
  window_claim_result := sdl3.ClaimWindowForGPUDevice(gpu, window);
  fmt.assertf(window_claim_result, "Could not claim window for GPU device: %s.", sdl3.GetError());
  driver := sdl3.GetGPUDeviceDriver(gpu);
  //fmt.assertf(driver == "vulkan", "This GPU driver is not supported yet.");
  fmt.printfln("GPU device created with %s driver.", driver);

  vertex_shader, vs_comp_result := create_shader_from_source(gpu, "W:/code/broomies/shader_default.hlsl", "vs_main", .VERTEX);
  assert(vs_comp_result);
  fragment_shader, ps_comp_result := create_shader_from_source(gpu, "W:/code/broomies/shader_default.hlsl", "ps_main", .FRAGMENT);
  assert(ps_comp_result);

  vbuffer_data := [?]Vertex{
    {{-0.5, -0.5, 0.0},
     { 1.0,  0.0, 0.0, 1.0}},

    {{-0.5,  0.5, 0.0},
     { 0.0,  1.0, 0.0, 1.0}},

    {{ 0.5,  0.5, 0.0},
     { 0.0,  0.0, 1.0, 1.0}},

    {{ 0.5, -0.5, 0.0},
     { 0.0,  0.0, 1.0, 1.0}}
  };

  ibuffer_data := [?]u32{0, 1, 2, 0, 2, 3};

  vbuffer := gpu_create_and_upload_buffer(gpu, vbuffer_data[:], {.VERTEX});
  ibuffer := gpu_create_and_upload_buffer(gpu, ibuffer_data[:], {.INDEX});

  vb_desc: sdl3.GPUVertexBufferDescription;
  vb_desc.slot = 0;
  vb_desc.pitch = size_of(Vertex);
  vb_desc.input_rate = .VERTEX;
  va_pos: sdl3.GPUVertexAttribute;
  va_pos.location = 0;
  va_pos.buffer_slot = 0;
  va_pos.format = .FLOAT3;
  va_pos.offset = 0;
  va_color: sdl3.GPUVertexAttribute;
  va_color.location = 1;
  va_color.buffer_slot = 0;
  va_color.format = .FLOAT4;
  va_color.offset = size_of(Vec3);
  vertex_attributes := []sdl3.GPUVertexAttribute{va_pos, va_color};
  vb_input_state := sdl3.GPUVertexInputState{&vb_desc, 1, raw_data(vertex_attributes), 2};

  rs_state: sdl3.GPURasterizerState;
  rs_state.fill_mode = .FILL;
  rs_state.cull_mode = .BACK;
  rs_state.front_face = .CLOCKWISE;
  rs_state.enable_depth_clip = true;

  color_target: sdl3.GPUColorTargetDescription;
  color_target.format = sdl3.GetGPUSwapchainTextureFormat(gpu, window);
  gfx_pipeline_info: sdl3.GPUGraphicsPipelineCreateInfo;
  gfx_pipeline_info.vertex_shader = vertex_shader;
  gfx_pipeline_info.fragment_shader = fragment_shader;
  gfx_pipeline_info.vertex_input_state = vb_input_state;
  gfx_pipeline_info.primitive_type = .TRIANGLELIST;
  gfx_pipeline_info.rasterizer_state = rs_state;
  /* TODO
  gfx_pipeline_info.multisample_state = ;
  gfx_pipeline_info.depth_stencil_state = ;
  */
  gfx_pipeline_info.target_info.color_target_descriptions = &color_target;
  gfx_pipeline_info.target_info.num_color_targets = 1;
  gfx_pipeline := sdl3.CreateGPUGraphicsPipeline(gpu, gfx_pipeline_info);
  fmt.assertf(gfx_pipeline != nil, "Unable to create graphics pipeline.");


  main_loop: for {
    for e: sdl3.Event; sdl3.PollEvent(&e); {
      #partial switch e.type {
        case .QUIT: break main_loop;
      }
    }

    render_commands := sdl3.AcquireGPUCommandBuffer(gpu);
    defer {
      render_result := sdl3.SubmitGPUCommandBuffer(render_commands);
      fmt.assertf(render_result, "Unable to upload render commands to GPU.");
    }
    swapchain_texture: ^sdl3.GPUTexture;
    back_buffer_width, back_buffer_height: u32;
    swapchain_acquisition := sdl3.WaitAndAcquireGPUSwapchainTexture(render_commands, window, &swapchain_texture, &back_buffer_width, &back_buffer_height);
    fmt.assertf(swapchain_acquisition, "Unable to aqcuire swapchain texture.");
    back_buffer: sdl3.GPUColorTargetInfo;
    back_buffer.texture = swapchain_texture;
    back_buffer.clear_color = sdl3.FColor{1, 1, 1, 1};
    back_buffer.load_op = .CLEAR;
    back_buffer.store_op = .STORE;
    render_pass := sdl3.BeginGPURenderPass(render_commands, &back_buffer, 1, nil);
    defer sdl3.EndGPURenderPass(render_pass);

    sdl3.BindGPUGraphicsPipeline(render_pass, gfx_pipeline);
    sdl3.SetGPUViewport(render_pass, sdl3.GPUViewport{0, 0, WINDOW_WIDTH, WINDOW_HEIGHT, -1, 1});
    sdl3.BindGPUVertexBuffers(render_pass, 0, &sdl3.GPUBufferBinding{vbuffer, 0}, 1);
    sdl3.BindGPUIndexBuffer(render_pass, {ibuffer, 0}, ._32BIT);
    sdl3.DrawGPUIndexedPrimitives(render_pass, len(ibuffer_data), 1, 0, 0, 0);
  }
}