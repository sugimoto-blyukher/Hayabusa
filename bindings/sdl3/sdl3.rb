# SDL 3.2.10: https://github.com/libsdl-org/SDL/tree/release-3.2.10/include/SDL3
require "ffi"

module Hayabusa
  module SDL3
    INIT_VIDEO = 0x00000020
    WINDOW_VULKAN = 0x10000000
    WINDOW_RESIZABLE = 0x00000020

    EVENT_QUIT = 0x100
    EVENT_WINDOW_SHOWN = 0x202
    EVENT_WINDOW_HIDDEN = 0x203
    EVENT_WINDOW_RESIZED = 0x206
    EVENT_WINDOW_PIXEL_SIZE_CHANGED = 0x207
    EVENT_WINDOW_MINIMIZED = 0x209
    EVENT_WINDOW_RESTORED = 0x20B
    EVENT_WINDOW_CLOSE_REQUESTED = 0x210

    EVENT_SIZE = 128
    WINDOW_EVENT_TYPE_OFFSET = 0
    WINDOW_EVENT_WINDOW_ID_OFFSET = 16
    WINDOW_EVENT_DATA1_OFFSET = 20
    WINDOW_EVENT_DATA2_OFFSET = 24

    extend FFI::Library
    library_path = ENV["HAYABUSA_SDL3_LIBRARY"]
    library_path = nil if library_path&.empty?
    ffi_lib(library_path || ["SDL3", "libSDL3.so.0", "SDL3.dll"])

    attach_function :SDL_InitSubSystem, [:uint32], :bool
    attach_function :SDL_QuitSubSystem, [:uint32], :void
    attach_function :SDL_GetError, [], :string
    attach_function :SDL_CreateWindow, [:string, :int, :int, :uint64], :pointer
    attach_function :SDL_DestroyWindow, [:pointer], :void
    attach_function :SDL_GetWindowID, [:pointer], :uint32
    attach_function :SDL_GetWindowSizeInPixels, [:pointer, :pointer, :pointer], :bool
    attach_function :SDL_SetWindowSize, [:pointer, :int, :int], :bool
    attach_function :SDL_PollEvent, [:pointer], :bool
    attach_function :SDL_Vulkan_LoadLibrary, [:string], :bool
    attach_function :SDL_Vulkan_UnloadLibrary, [], :void
    attach_function :SDL_Vulkan_GetVkGetInstanceProcAddr, [], :pointer
    attach_function :SDL_Vulkan_GetInstanceExtensions, [:pointer], :pointer
    attach_function :SDL_Vulkan_CreateSurface, [:pointer, :pointer, :pointer, :pointer], :bool
    attach_function :SDL_Vulkan_DestroySurface, [:pointer, :uint64, :pointer], :void
  end
end
