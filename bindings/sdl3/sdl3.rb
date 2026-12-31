# SDL 3.2.10 include/SDL3/SDL_init.h, SDL_video.h, SDL_vulkan.h.
require "ffi"

module Hayabusa
  module SDL3
    extend FFI::Library
    ffi_lib ["SDL3", "libSDL3.so.0", "SDL3.dll"]

    INIT_VIDEO = 0x00000020
    WINDOW_VULKAN = 0x10000000

    attach_function :SDL_Init, [:uint32], :bool
    attach_function :SDL_Quit, [], :void
    attach_function :SDL_GetError, [], :string
    attach_function :SDL_CreateWindow, [:string, :int, :int, :uint64], :pointer
    attach_function :SDL_DestroyWindow, [:pointer], :void
    attach_function :SDL_Vulkan_LoadLibrary, [:string], :bool
    attach_function :SDL_Vulkan_UnloadLibrary, [], :void
    attach_function :SDL_Vulkan_GetVkGetInstanceProcAddr, [], :pointer
    attach_function :SDL_Vulkan_GetInstanceExtensions, [:pointer], :pointer
    attach_function :SDL_Vulkan_CreateSurface, [:pointer, :pointer, :pointer, :pointer], :bool
    attach_function :SDL_Vulkan_DestroySurface, [:pointer, :uint64, :pointer], :void
  end
end
