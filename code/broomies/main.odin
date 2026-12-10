package main

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strconv"
import "core:strings"
import "core:time"
import "core:mem/virtual"
import sdl3       "vendor:sdl3"
import sdl3_image "vendor:sdl3/image"

Vec2   :: [2]f32;
Vec3   :: [3]f32;
Vec4   :: [4]f32;
AARect :: Vec4;
Mat4   :: matrix[4, 4]f32;

Vertex :: struct {
  pos: Vec3,
  uv:  Vec2,
}

Instance_Data :: struct {
  world: Mat4,
  coords: Vec4,
}

SDL3_Platform_State :: struct {
  arena: virtual.Arena,
  arena_allocator: runtime.Allocator,

  window:   ^sdl3.Window,
  gpu:      ^sdl3.GPUDevice,
  pipeline: ^sdl3.GPUGraphicsPipeline,

  vertex_buffer:      ^sdl3.GPUBuffer,
  index_buffer:       ^sdl3.GPUBuffer,
  instance_buffer:    ^sdl3.GPUBuffer,
  vertex_input_state:  sdl3.GPUVertexInputState,

  depth_stencil_texture: ^sdl3.GPUTexture,
}

Texture :: struct {
  width, height: i32,
  data:    ^sdl3.GPUTexture,
  sampler: ^sdl3.GPUSampler,
}

MAX_ANIM_FRAMES :: 4;
Sprite :: struct {
  frames: [MAX_ANIM_FRAMES]AARect,
}

CAM_MOVE_SPEED :: 5.0;
Camera :: struct {
  pos: Vec3,
  dir: Vec3,
}

Entity :: struct {
  pos: Vec3,
}

WINDOW_SCALE  :: 3;
WINDOW_WIDTH  :: 640 * WINDOW_SCALE;
WINDOW_HEIGHT :: 360 * WINDOW_SCALE;

MAX_INSTANCES :: 1024;

@(rodata)
vertex_buffer_data := [4]Vertex{
  {{0.0,  0.0, 0.0},
   {0.0,  1.0}},

  {{0.0,  1.0, 0.0},
   {0.0,  0.0}},

  {{1.0,  1.0, 0.0},
   {1.0,  0.0}},

  {{1.0,  0.0, 0.0},
   {1.0,  1.0}}
};
@(rodata)
index_buffer_data := [6]u16{0, 1, 2, 0, 2, 3};

upload_to_buffer :: proc(gpu: ^sdl3.GPUDevice, data: []$T, buffer: ^sdl3.GPUBuffer) -> bool {
  if len(data) == 0 do return false;
  size := u32(len(data) * size_of(T));

  transfer := sdl3.CreateGPUTransferBuffer(gpu, {usage = .UPLOAD, size = size});
  mapped := cast([^]T) sdl3.MapGPUTransferBuffer(gpu, transfer, false);
  copy(mapped[:len(data)], data);
  sdl3.UnmapGPUTransferBuffer(gpu, transfer);

  copy_commands := sdl3.AcquireGPUCommandBuffer(gpu);
  copy_pass := sdl3.BeginGPUCopyPass(copy_commands);
  sdl3.UploadToGPUBuffer(copy_pass, {transfer, 0}, {buffer, 0, size}, false);
  sdl3.EndGPUCopyPass(copy_pass);
  sdl3.SubmitGPUCommandBuffer(copy_commands) or_return;
  sdl3.ReleaseGPUTransferBuffer(gpu, transfer);

  return true;
}

upload_static_vertex_data :: proc(gpu: ^sdl3.GPUDevice) -> (vertex_buffer: ^sdl3.GPUBuffer, index_buffer: ^sdl3.GPUBuffer, vertex_input_state: sdl3.GPUVertexInputState, ok: bool) {
  vertex_buffer = sdl3.CreateGPUBuffer(gpu, {usage = {.VERTEX}, size = size_of(vertex_buffer_data)});
  index_buffer  = sdl3.CreateGPUBuffer(gpu, {usage = {.INDEX}, size = size_of(index_buffer_data)});
  upload_to_buffer(gpu, vertex_buffer_data[:], vertex_buffer) or_return;
  upload_to_buffer(gpu, index_buffer_data[:], index_buffer) or_return;

  vb_desc: sdl3.GPUVertexBufferDescription;
  vb_desc.slot = 0;
  vb_desc.pitch = size_of(Vertex);
  vb_desc.input_rate = .VERTEX;

  va_pos: sdl3.GPUVertexAttribute;
  va_pos.location = 0;
  va_pos.buffer_slot = 0;
  va_pos.format = .FLOAT3;
  va_pos.offset = 0;

  va_uv: sdl3.GPUVertexAttribute;
  va_uv.location = 1;
  va_uv.buffer_slot = 0;
  va_uv.format = .FLOAT2;
  va_uv.offset = size_of(Vec3);

  ib_desc: sdl3.GPUVertexBufferDescription;
  ib_desc.slot = 1;
  ib_desc.pitch = size_of(Instance_Data);
  ib_desc.input_rate = .INSTANCE;

  ia_world: [4]sdl3.GPUVertexAttribute;
  #unroll for i in 0..<len(ia_world) {
    ia_world[i].location = 2 + u32(i);
    ia_world[i].buffer_slot = 1;
    ia_world[i].format = .FLOAT4;
    ia_world[i].offset = u32(i * size_of(Vec4));
  }

  ia_coords: sdl3.GPUVertexAttribute;
  ia_coords.location = 6;
  ia_coords.buffer_slot = 1;
  ia_coords.format = .FLOAT4;
  ia_coords.offset = len(ia_world) * size_of(Vec4);

  buffer_descriptions := make([]sdl3.GPUVertexBufferDescription, 2);
  buffer_descriptions[0] = vb_desc;
  buffer_descriptions[1] = ib_desc;
  vertex_attributes := make([dynamic]sdl3.GPUVertexAttribute, 0, 6);
  append(&vertex_attributes, va_pos, va_uv);
  append(&vertex_attributes, **ia_world, ia_coords);
  vertex_input_state = sdl3.GPUVertexInputState{raw_data(buffer_descriptions), u32(len(buffer_descriptions)), raw_data(vertex_attributes), u32(len(vertex_attributes))};

  return vertex_buffer, index_buffer, vertex_input_state, true;
}

create_graphics_pipeline :: proc(gpu: ^sdl3.GPUDevice, window: ^sdl3.Window, vertex_shader: ^sdl3.GPUShader, fragment_shader: ^sdl3.GPUShader, vertex_input_state: sdl3.GPUVertexInputState) -> (pipeline: ^sdl3.GPUGraphicsPipeline, ok: bool) {
  pipeline_info: sdl3.GPUGraphicsPipelineCreateInfo;
  pipeline_info.vertex_shader = vertex_shader;
  pipeline_info.fragment_shader = fragment_shader;
  pipeline_info.vertex_input_state = vertex_input_state;
  pipeline_info.primitive_type = .TRIANGLELIST;
  pipeline_info.rasterizer_state = {
    fill_mode = .FILL,
    cull_mode = .BACK,
    front_face = .CLOCKWISE,
    enable_depth_clip = true,
  };
  pipeline_info.depth_stencil_state = {
    compare_op = .LESS,
    enable_depth_test = true,
    enable_depth_write = true,
  };
  /* TODO
  pipeline_info.multisample_state = ;
  */
  color_target: sdl3.GPUColorTargetDescription;
  color_target.format = sdl3.GetGPUSwapchainTextureFormat(gpu, window);
  color_target.blend_state = {
    enable_blend = true,
    src_color_blendfactor = .SRC_ALPHA,
    dst_color_blendfactor = .ONE_MINUS_SRC_ALPHA,
    color_blend_op = .ADD,
    src_alpha_blendfactor = .SRC_ALPHA,
    dst_alpha_blendfactor = .ONE_MINUS_SRC_ALPHA,
    alpha_blend_op = .ADD,
  };

  pipeline_info.target_info = {
    color_target_descriptions = &color_target,
    num_color_targets = 1,
    depth_stencil_format = .D32_FLOAT,
    has_depth_stencil_target = true,
  }

  pipeline = sdl3.CreateGPUGraphicsPipeline(gpu, pipeline_info);
  ok = pipeline != nil;

  return pipeline, ok;
}

@(require_results)
platform_init :: proc() -> (platform: ^SDL3_Platform_State, ok: bool) {
  arena_err: runtime.Allocator_Error;
  platform, arena_err = virtual.arena_growing_bootstrap_new(SDL3_Platform_State, "arena");
  if (arena_err != nil) do return;
  platform.arena_allocator = virtual.arena_allocator(&platform.arena);

  context.allocator = platform.arena_allocator;

  sdl3.Init({.VIDEO, .AUDIO}) or_return;
  platform.window = sdl3.CreateWindow("Broomies", WINDOW_WIDTH, WINDOW_HEIGHT, {.RESIZABLE});
  platform.gpu = sdl3.CreateGPUDevice({.DXIL, .SPIRV}, true, nil);
  sdl3.ClaimWindowForGPUDevice(platform.gpu, platform.window) or_return;
  driver := sdl3.GetGPUDeviceDriver(platform.gpu);
  //fmt.assertf(driver == "vulkan", "This GPU driver is not supported yet.");
  fmt.printfln("GPU device created with %s driver.", driver);

  vertex_shader := create_shader_from_source(platform.gpu, #directory + "/shader_default.hlsl", "vs_main", .VERTEX, 1, 0) or_return;
  fragment_shader := create_shader_from_source(platform.gpu, #directory + "/shader_default.hlsl", "ps_main", .FRAGMENT, 0, 1) or_return;

  vertex_buffer, index_buffer, vertex_input_state := upload_static_vertex_data(platform.gpu) or_return;
  platform.vertex_buffer = vertex_buffer;
  platform.index_buffer = index_buffer;
  platform.vertex_input_state = vertex_input_state;

  platform.pipeline = create_graphics_pipeline(platform.gpu, platform.window, vertex_shader, fragment_shader, vertex_input_state) or_return;

  depth_stencil_texture_info: sdl3.GPUTextureCreateInfo;
  depth_stencil_texture_info.type = .D2;
  depth_stencil_texture_info.format = .D32_FLOAT;
  depth_stencil_texture_info.usage = {.DEPTH_STENCIL_TARGET};
  depth_stencil_texture_info.width = WINDOW_WIDTH;
  depth_stencil_texture_info.height = WINDOW_HEIGHT;
  depth_stencil_texture_info.layer_count_or_depth = 1;
  depth_stencil_texture_info.num_levels = 1;
  depth_stencil_texture_info.sample_count = ._1;
  platform.depth_stencil_texture = sdl3.CreateGPUTexture(platform.gpu, depth_stencil_texture_info);
  if platform.depth_stencil_texture == nil do return;

  return platform, true;
}

@(deferred_out=end_render_block)
render_block :: proc(platform: ^SDL3_Platform_State, clear_color: sdl3.FColor) -> (render_commands: ^sdl3.GPUCommandBuffer, render_pass: ^sdl3.GPURenderPass) {
  render_commands = sdl3.AcquireGPUCommandBuffer(platform.gpu);

  swapchain_texture: ^sdl3.GPUTexture;
  back_buffer_width, back_buffer_height: u32;
  swapchain_acquisition := sdl3.WaitAndAcquireGPUSwapchainTexture(render_commands, platform.window, &swapchain_texture, &back_buffer_width, &back_buffer_height);
  assert(swapchain_acquisition);

  back_buffer: sdl3.GPUColorTargetInfo;
  back_buffer.texture = swapchain_texture;
  back_buffer.clear_color = clear_color;
  back_buffer.load_op = .CLEAR;
  back_buffer.store_op = .STORE;

  depth_stencil_target: sdl3.GPUDepthStencilTargetInfo;
  depth_stencil_target.texture = platform.depth_stencil_texture;
  depth_stencil_target.clear_depth = 1.0;
  depth_stencil_target.load_op  = .CLEAR;
  depth_stencil_target.store_op = .DONT_CARE;

  render_pass = sdl3.BeginGPURenderPass(render_commands, &back_buffer, 1, &depth_stencil_target);

  return render_commands, render_pass;
}

end_render_block :: proc(render_commands: ^sdl3.GPUCommandBuffer, render_pass: ^sdl3.GPURenderPass) {
  sdl3.EndGPURenderPass(render_pass);
  render_command_submit_result := sdl3.SubmitGPUCommandBuffer(render_commands);
  assert(render_command_submit_result);
}

load_texture_atlas :: proc(gpu: ^sdl3.GPUDevice) -> (texture: Texture, atlas: map[string]Sprite, ok: bool) {
  copy_commands := sdl3.AcquireGPUCommandBuffer(gpu);
  copy_pass := sdl3.BeginGPUCopyPass(copy_commands);
  texture.data = sdl3_image.LoadGPUTexture(
    gpu,
    copy_pass,
    #directory + "../../assets/broomies/Tileset/0x72_DungeonTilesetII_v1.7.png",
    &texture.width,
    &texture.height
  );
  sdl3.EndGPUCopyPass(copy_pass);
  sdl3.SubmitGPUCommandBuffer(copy_commands) or_return;
  if texture.data == nil {
    fmt.printfln("Unable to load texture atlas: %s", sdl3.GetError());
    return;
  }
  sampler_info: sdl3.GPUSamplerCreateInfo;
  texture.sampler = sdl3.CreateGPUSampler(gpu, sampler_info);
  if texture.sampler == nil {
    fmt.printfln("Unable to create texture sampler: %s", sdl3.GetError());
    return;
  }

  file_size: uint;
  atlas_desc_file := sdl3.LoadFile(#directory + "../../assets/broomies/Tileset/tile_list_v1.7", &file_size);
  defer sdl3.free(atlas_desc_file);
  if atlas_desc_file == nil {
    fmt.printfln("Unable to load texture atlas description: %s", sdl3.GetError());
    return;
  }
  atlas_desc := strings.string_from_ptr(cast(^u8) atlas_desc_file, int(file_size));
  atlas_desc_lines := strings.split_lines(atlas_desc, context.temp_allocator);
  reserve(&atlas, len(atlas_desc_lines));
  for line in atlas_desc_lines {
    info := strings.fields(line, context.temp_allocator);
    name := strings.clone(info[0]);
    index := 0;
    if name[len(name)-3:len(name)-1] == "_f" {
      index = strconv.parse_int(name[len(name)-1:]) or_return;
      name = name[:len(name)-3];
    }
    coords_str := info[1:5];
    coords: AARect;
    for coord, i in coords_str {
      coords[i] = strconv.parse_f32(coord) or_return;
    }
    sprite := atlas[name];
    sprite.frames[index] = coords;
    atlas[name] = sprite;
  }
  shrink(&atlas);

  return texture, atlas, true;
}

main :: proc() {
  platform, platform_init_result := platform_init();
  ensure(platform_init_result);

  texture, atlas, texture_load_result := load_texture_atlas(platform.gpu);
  ensure(texture_load_result);

  instances := make([dynamic]Instance_Data, 0, MAX_INSTANCES, platform.arena_allocator);
  platform.instance_buffer = sdl3.CreateGPUBuffer(platform.gpu, {usage = {.VERTEX}, size = size_of(Instance_Data) * MAX_INSTANCES});

  player: Entity;

  cam: Camera;
  cam.pos = {0.5, 8,  8};
  cam.dir = {0, 0, -8};

  proj := linalg.matrix4_perspective_f32(math.PI/4.0, f32(WINDOW_WIDTH) / WINDOW_HEIGHT, 0.1, 100);

  move_forward, move_left, move_back, move_right, move_up, move_down: bool;
  test_time_counter: f32;
  last := time.tick_now();
  main_loop: for {
    free_all(context.temp_allocator);

    clear(&instances);

    for e: sdl3.Event; sdl3.PollEvent(&e); {
      #partial switch e.type {
        case .QUIT: break main_loop;
        case .KEY_DOWN, .KEY_UP:
          key := cast(^sdl3.KeyboardEvent) &e;

          #partial switch key.scancode {
            case .W: move_forward = key.down;
            case .A: move_left    = key.down;
            case .S: move_back    = key.down;
            case .D: move_right   = key.down;
            case .SPACE:  move_up   = key.down;
            case .LSHIFT: move_down = key.down
          }
      }
    }

    now := time.tick_now();
    elapsed := time.tick_diff(last, now);
    dt := f32(time.duration_seconds(elapsed));
    last = now;

    // NOTE: Test map
    test_time_counter += dt;
    scale := linalg.matrix4_scale_f32({1, 1, 0});
    rotate := linalg.matrix4_rotate_f32(-math.PI/2.0, {1, 0, 0});
    TEST_MAP_DIM :: 10;
    for y in 0..<TEST_MAP_DIM {
      for x in 0..<TEST_MAP_DIM {
        test_pos := Vec3{f32(x), 0 * math.sin_f32(10 * test_time_counter + f32(x + y)), -f32(y)};
        translate := linalg.matrix4_translate_f32(test_pos);
        append(&instances, {
          world = linalg.transpose(translate * rotate * scale),
          coords = atlas["floor_1"].frames[0],
        });
      }
    }

    dir: Vec3;
    if move_forward do dir.z -= 1;
    if move_left    do dir.x -= 1;
    if move_back    do dir.z += 1;
    if move_right   do dir.x += 1;
    if move_up      do dir.y += 1;
    if move_down    do dir.y -= 1;
    if linalg.length(dir) > 1 do dir = linalg.normalize(dir);
    move_amt := dir * CAM_MOVE_SPEED * dt;

    player.pos.xz += move_amt.xz;

    cam.pos += move_amt;
    cam.dir.y = -cam.pos.y;
    target := cam.pos + cam.dir;
    view := linalg.matrix4_look_at_f32(cam.pos, target, {0, 1, 0});
    view_proj := proj * view;

    // NOTE: Test player
    scale = linalg.matrix4_scale_f32({1, 1.75, 0});
    translate := linalg.matrix4_translate_f32(player.pos);
    append(&instances, {
      world = linalg.transpose(translate * scale),
      coords = atlas["knight_m_idle_anim"].frames[0],
    });

    #no_bounds_check full_instance_view := instances[:cap(instances)];
    upload_to_buffer(platform.gpu, full_instance_view, platform.instance_buffer);
    render_commands, render_pass := render_block(platform, {1,1,1,1});

    sdl3.PushGPUVertexUniformData(render_commands, 0, &view_proj, size_of(Mat4));
    sdl3.BindGPUGraphicsPipeline(render_pass, platform.pipeline);
    sdl3.SetGPUViewport(render_pass, {0, 0, WINDOW_WIDTH, WINDOW_HEIGHT, -1, 1});

    vb_bindings := []sdl3.GPUBufferBinding{
      {platform.vertex_buffer, 0},
      {platform.instance_buffer, 0},
    };
    sdl3.BindGPUVertexBuffers(render_pass, 0, raw_data(vb_bindings), u32(len(vb_bindings)));
    sdl3.BindGPUIndexBuffer(render_pass, {platform.index_buffer, 0}, ._16BIT);

    ts_bindings := []sdl3.GPUTextureSamplerBinding{
      {texture.data, texture.sampler},
    }
    sdl3.BindGPUFragmentSamplers(render_pass, 0, raw_data(ts_bindings), u32(len(ts_bindings)));

    sdl3.DrawGPUIndexedPrimitives(render_pass, len(index_buffer_data), u32(len(instances)), 0, 0, 0);
  }
}