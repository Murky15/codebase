package main

import "core:mem"
import "core:fmt"
import "vendor:sdl3"

Vec2 :: [2]f32;
Vec3 :: [3]f32;
Vec4 :: [4]f32;

WINDOW_SCALE  :: 3;
WINDOW_WIDTH  :: 640 * WINDOW_SCALE;
WINDOW_HEIGHT :: 360 * WINDOW_SCALE;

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

  vertex_shader   := create_shader_from_source(gpu, "W:/code/broomies/shader_default.hlsl", "vs_main", .VERTEX);
  fragment_shader := create_shader_from_source(gpu, "W:/code/broomies/shader_default.hlsl", "ps_main", .FRAGMENT);
  assert(vertex_shader != nil && fragment_shader != nil);

  vbuffer_data := [?]Vec3{
    {-0.5, -0.5, 0.0},
    { 0.0,  0.5, 0.0},
    { 0.5, -0.5, 0.0}
  };
  vbtinfo: sdl3.GPUTransferBufferCreateInfo;
  vbtinfo.usage = .UPLOAD;
  vbtinfo.size = size_of(vbuffer_data);
  vbtransfer := sdl3.CreateGPUTransferBuffer(gpu, vbtinfo);
  vbmapped := sdl3.MapGPUTransferBuffer(gpu, vbtransfer, false);
  mem.copy(vbmapped, &vbuffer_data, size_of(vbuffer_data));
  sdl3.UnmapGPUTransferBuffer(gpu, vbtransfer);
  vbinfo: sdl3.GPUBufferCreateInfo;
  vbinfo.usage = {.VERTEX};
  vbinfo.size = size_of(vbuffer_data);
  vbuffer := sdl3.CreateGPUBuffer(gpu, vbinfo);
  copy_commands := sdl3.AcquireGPUCommandBuffer(gpu);
  {
    copy_pass := sdl3.BeginGPUCopyPass(copy_commands);
    sdl3.UploadToGPUBuffer(copy_pass, sdl3.GPUTransferBufferLocation{vbtransfer, 0}, sdl3.GPUBufferRegion{vbuffer, 0, size_of(vbuffer_data)}, false);
    sdl3.EndGPUCopyPass(copy_pass);
  }
  upload_result := sdl3.SubmitGPUCommandBuffer(copy_commands);
  fmt.assertf(upload_result, "Unable to upload vertex data to GPU.");

  vbdesc: sdl3.GPUVertexBufferDescription;
  vbdesc.slot = 0;
  vbdesc.pitch = size_of(Vec3);
  vbdesc.input_rate = .VERTEX;
  vapos: sdl3.GPUVertexAttribute;
  vapos.location = 0;
  vapos.buffer_slot = 0;
  vapos.format = .FLOAT3;
  vapos.offset = 0;
  vin := sdl3.GPUVertexInputState{&vbdesc, 1, &vapos, 1};

  rsstate: sdl3.GPURasterizerState;
  rsstate.fill_mode = .FILL;
  rsstate.cull_mode = .BACK;
  rsstate.front_face = .CLOCKWISE;
  rsstate.enable_depth_clip = true;

  color_target: sdl3.GPUColorTargetDescription;
  color_target.format = sdl3.GetGPUSwapchainTextureFormat(gpu, window);
  gfx_pipeline_info: sdl3.GPUGraphicsPipelineCreateInfo;
  gfx_pipeline_info.vertex_shader = vertex_shader;
  gfx_pipeline_info.fragment_shader = fragment_shader;
  gfx_pipeline_info.vertex_input_state = vin;
  gfx_pipeline_info.primitive_type = .TRIANGLELIST;
  gfx_pipeline_info.rasterizer_state = rsstate;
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
    sdl3.DrawGPUPrimitives(render_pass, 3, 1, 0, 0);
  }
}