package main

import "core:fmt"
import "core:strings"
import "vendor:sdl3"
import "vendor:directx/dxc"
import win32 "core:sys/windows"

Dxc_Lib :: struct {
  lib: win32.HMODULE,
  create_instance: dxc.pCreateInstanceProc,
}

load_dxc :: proc() -> (d: Dxc_Lib, ok := true) {
  d.lib = win32.LoadLibraryW("dxcompiler.dll");
  d.create_instance = cast(dxc.pCreateInstanceProc) win32.GetProcAddress(d.lib, dxc.CreateInstance_ProcName);
  if d.create_instance == nil {
    fmt.println("Unable to load dxcompiler.dll.");
    ok = false;
  }

  return;
}

create_shader_from_source :: proc(
  gpu: ^sdl3.GPUDevice,
  source_path: string,
  entry: string,
  stage: sdl3.GPUShaderStage,
  num_uniform_buffers: u32,
  num_samplers: u32,
  extra_args: ..cstring16
) -> (result: ^sdl3.GPUShader, ok: bool) {
  release :: proc(objs: ..^dxc.IUnknown) {
    #reverse for obj in objs {
      if obj != nil do obj->Release();
    }
  }

  @(static) d: Dxc_Lib;
  if d.lib == nil {
    d = load_dxc() or_return;
  }

  utils:           ^dxc.IUtils;
  compiler:        ^dxc.ICompiler3;
  include_handler: ^dxc.IIncludeHandler;
  args:            ^dxc.ICompilerArgs;
  file:            ^dxc.IBlobEncoding;
  results:         ^dxc.IResult;
  messages:        ^dxc.IBlobUtf8;
  output:          ^dxc.IBlob;
  name:            ^dxc.IBlobUtf16;
  defer release(
    utils, compiler, include_handler, args, file, results, messages,
    output, name
  );

  d.create_instance(dxc.Utils_CLSID, dxc.IUtils_UUID, &utils);
  d.create_instance(dxc.Compiler_CLSID, dxc.ICompiler3_UUID, &compiler);
  utils->CreateDefaultIncludeHandler(&include_handler);

  source_name := win32.utf8_to_wstring(source_path);
  utils->LoadFile(source_name, nil, &file);

  utils->BuildArguments(
    source_name,
    win32.utf8_to_wstring(entry),
    stage == .VERTEX ? "vs_6_0" : "ps_6_0",
    raw_data(extra_args), u32(len(extra_args)),
    nil, 0,
    &args
  );
  fmt.assertf(file != nil, "Unable to find shader source file: %s", source_path);
  source := dxc.Buffer{file->GetBufferPointer(), file->GetBufferSize(), dxc.CP_ACP};

  compiler->Compile(
    &source,
    args->GetArguments(),
    args->GetCount(),
    include_handler,
    dxc.IResult_UUID,
    &results
  );
  results->GetOutput(.ERRORS, dxc.IBlobUtf8_UUID, &messages, nil);
  if messages != nil && messages->GetStringLength() > 0 {
    fmt.printfln("%s", messages->GetStringPointer());
  }
  status: dxc.HRESULT;
  results->GetStatus(&status);
  if win32.FAILED(status) {
    return result, ok;
  } else {
    fmt.printfln("Shader compilation successful for %s in %s.", entry, source_path);
  }

  results->GetOutput(.OBJECT, dxc.IBlob_UUID, &output, &name);
  info: sdl3.GPUShaderCreateInfo;
  info.code_size = output->GetBufferSize();
  info.code = cast([^]u8) output->GetBufferPointer();
  info.entrypoint = strings.clone_to_cstring(entry, context.temp_allocator);
  info.format = {.DXIL};
  info.stage = stage;
  info.num_samplers = num_samplers;
  info.num_uniform_buffers = num_uniform_buffers;
  result = sdl3.CreateGPUShader(gpu, info);
  ok = result != nil;

  return result, ok;
}