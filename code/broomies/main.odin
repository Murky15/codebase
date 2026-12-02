package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "vendor:sdl3"

Vec2 :: [2]f32;
Vec3 :: [3]f32;
Vec4 :: [4]f32;
Mat4 :: matrix[4, 4]f32;

Vertex :: struct {
  pos: Vec3,
  color: Vec4,
}

SDL3_Platform_State :: struct {
  window:   ^sdl3.Window,
  gpu:      ^sdl3.GPUDevice,
  pipeline: ^sdl3.GPUGraphicsPipeline,

  vertex_buffer:      ^sdl3.GPUBuffer,
  index_buffer:       ^sdl3.GPUBuffer,
  vertex_input_state:  sdl3.GPUVertexInputState,
}

WINDOW_SCALE  :: 3;
WINDOW_WIDTH  :: 640 * WINDOW_SCALE;
WINDOW_HEIGHT :: 360 * WINDOW_SCALE;

create_and_upload_buffer :: proc(gpu: ^sdl3.GPUDevice, data: []$T, usage: sdl3.GPUBufferUsageFlags) -> (buffer: ^sdl3.GPUBuffer, ok: bool) {
  if len(data) == 0 do return;
  size := u32(len(data) * size_of(T));

  transfer := sdl3.CreateGPUTransferBuffer(gpu, {usage = .UPLOAD, size = size});
  mapped := cast([^]T) sdl3.MapGPUTransferBuffer(gpu, transfer, false);
  copy(mapped[:len(data)], data);
  sdl3.UnmapGPUTransferBuffer(gpu, transfer);

  buffer = sdl3.CreateGPUBuffer(gpu, {usage = usage, size = size});
  copy_commands := sdl3.AcquireGPUCommandBuffer(gpu);
  copy_pass := sdl3.BeginGPUCopyPass(copy_commands);
  sdl3.UploadToGPUBuffer(copy_pass, {transfer, 0}, {buffer, 0, size}, false);
  sdl3.EndGPUCopyPass(copy_pass);
  sdl3.SubmitGPUCommandBuffer(copy_commands) or_return;

  return buffer, true;
}

@(rodata)
vertex_buffer_data := [?]Vertex{
  {{0.0,  0.0, 0.0},
   {1.0,  0.0, 0.0, 1.0}},

  {{0.0,  1.0, 0.0},
   {0.0,  1.0, 0.0, 1.0}},

  {{1.0,  1.0, 0.0},
   {0.0,  0.0, 1.0, 1.0}},

  {{1.0,  0.0, 0.0},
   {1.0,  0.0, 1.0, 1.0}}
};
@(rodata)
index_buffer_data := [?]u32{0, 1, 2, 0, 2, 3};

upload_static_vertex_data :: proc(gpu: ^sdl3.GPUDevice) -> (vbuffer: ^sdl3.GPUBuffer, ibuffer: ^sdl3.GPUBuffer, vertex_input_state: sdl3.GPUVertexInputState, ok: bool) {
  vbuffer = create_and_upload_buffer(gpu, vertex_buffer_data[:], {.VERTEX}) or_return;
  ibuffer = create_and_upload_buffer(gpu, index_buffer_data[:], {.INDEX}) or_return;

  vb_desc := new(sdl3.GPUVertexBufferDescription);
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

  vertex_attributes := make([]sdl3.GPUVertexAttribute, 2);
  vertex_attributes[0] = va_pos;
  vertex_attributes[1] = va_color;
  vertex_input_state = sdl3.GPUVertexInputState{vb_desc, 1, raw_data(vertex_attributes), 2};

  return vbuffer, ibuffer, vertex_input_state, true;
}

create_graphics_pipeline :: proc(gpu: ^sdl3.GPUDevice, window: ^sdl3.Window, vertex_shader: ^sdl3.GPUShader, fragment_shader: ^sdl3.GPUShader, vertex_input_state: sdl3.GPUVertexInputState) -> (pipeline: ^sdl3.GPUGraphicsPipeline, ok: bool) {
  r_state: sdl3.GPURasterizerState;
  r_state.fill_mode = .FILL;
  r_state.cull_mode = .BACK;
  r_state.front_face = .CLOCKWISE;
  r_state.enable_depth_clip = true;

  color_target: sdl3.GPUColorTargetDescription;
  color_target.format = sdl3.GetGPUSwapchainTextureFormat(gpu, window);

  pipeline_info: sdl3.GPUGraphicsPipelineCreateInfo;
  pipeline_info.vertex_shader = vertex_shader;
  pipeline_info.fragment_shader = fragment_shader;
  pipeline_info.vertex_input_state = vertex_input_state;
  pipeline_info.primitive_type = .TRIANGLELIST;
  pipeline_info.rasterizer_state = r_state;
  /* TODO
  pipeline_info.multisample_state = ;
  pipeline_info.depth_stencil_state = ;
  */
  pipeline_info.target_info.color_target_descriptions = &color_target;
  pipeline_info.target_info.num_color_targets = 1;

  pipeline = sdl3.CreateGPUGraphicsPipeline(gpu, pipeline_info);
  ok = pipeline != nil;

  return pipeline, ok;
}

@(require_results)
platform_init :: proc() -> (platform: SDL3_Platform_State, ok: bool) {
  sdl3.Init({.VIDEO, .AUDIO}) or_return;
  platform.window = sdl3.CreateWindow("Broomies", WINDOW_WIDTH, WINDOW_HEIGHT, {.RESIZABLE});
  platform.gpu = sdl3.CreateGPUDevice({.DXIL, .SPIRV}, true, nil);
  sdl3.ClaimWindowForGPUDevice(platform.gpu, platform.window) or_return;
  driver := sdl3.GetGPUDeviceDriver(platform.gpu);
  //fmt.assertf(driver == "vulkan", "This GPU driver is not supported yet.");
  fmt.printfln("GPU device created with %s driver.", driver);

  vertex_shader := create_shader_from_source(platform.gpu, "W:/code/broomies/shader_default.hlsl", "vs_main", .VERTEX, 1) or_return;
  fragment_shader := create_shader_from_source(platform.gpu, "W:/code/broomies/shader_default.hlsl", "ps_main", .FRAGMENT, 0) or_return;

  vertex_buffer, index_buffer, vertex_input_state := upload_static_vertex_data(platform.gpu) or_return;
  platform.vertex_buffer = vertex_buffer;
  platform.index_buffer = index_buffer;
  platform.vertex_input_state = vertex_input_state;

  platform.pipeline = create_graphics_pipeline(platform.gpu, platform.window, vertex_shader, fragment_shader, vertex_input_state) or_return;

  return platform, true;
}

@(deferred_out=end_render_block)
render_block :: proc(platform: SDL3_Platform_State, clear_color: sdl3.FColor) -> (render_commands: ^sdl3.GPUCommandBuffer, render_pass: ^sdl3.GPURenderPass, ok: bool) {
  render_commands = sdl3.AcquireGPUCommandBuffer(platform.gpu);

  swapchain_texture: ^sdl3.GPUTexture;
  back_buffer_width, back_buffer_height: u32;
  sdl3.WaitAndAcquireGPUSwapchainTexture(render_commands, platform.window, &swapchain_texture, &back_buffer_width, &back_buffer_height) or_return;
  back_buffer: sdl3.GPUColorTargetInfo;
  back_buffer.texture = swapchain_texture;
  back_buffer.clear_color = clear_color;
  back_buffer.load_op = .CLEAR;
  back_buffer.store_op = .STORE;

  render_pass = sdl3.BeginGPURenderPass(render_commands, &back_buffer, 1, nil);

  return render_commands, render_pass, true;
}

end_render_block :: proc(render_commands: ^sdl3.GPUCommandBuffer, render_pass: ^sdl3.GPURenderPass, ok: bool) {
  if !ok do return;
  sdl3.EndGPURenderPass(render_pass);
  render_command_submit_result := sdl3.SubmitGPUCommandBuffer(render_commands);
  assert(render_command_submit_result);
}

main :: proc() {
  platform, init_result := platform_init();
  fmt.assertf(init_result, "Unable to initialize SDL3: %s", sdl3.GetError());

  scale := linalg.matrix4_scale_f32({200, 200, 0});
  translate := linalg.matrix4_translate_f32({WINDOW_WIDTH / 2 - 100, WINDOW_HEIGHT / 2 - 100, 0});
  view_proj := linalg.matrix_ortho3d_f32(0, WINDOW_WIDTH, 0, WINDOW_HEIGHT, -1, 1) * translate * scale;

  main_loop: for {
    for e: sdl3.Event; sdl3.PollEvent(&e); {
      #partial switch e.type {
        case .QUIT: break main_loop;
      }
    }

    render_commands, render_pass, swapchain_acquisition := render_block(platform, {1,1,1,1});
    assert(swapchain_acquisition);

    sdl3.PushGPUVertexUniformData(render_commands, 0, &view_proj, size_of(Mat4));
    sdl3.BindGPUGraphicsPipeline(render_pass, platform.pipeline);
    sdl3.SetGPUViewport(render_pass, sdl3.GPUViewport{0, 0, WINDOW_WIDTH, WINDOW_HEIGHT, -1, 1});
    sdl3.BindGPUVertexBuffers(render_pass, 0, &sdl3.GPUBufferBinding{platform.vertex_buffer, 0}, 1);
    sdl3.BindGPUIndexBuffer(render_pass, {platform.index_buffer, 0}, ._32BIT);
    sdl3.DrawGPUIndexedPrimitives(render_pass, len(index_buffer_data), 1, 0, 0, 0);
  }
}