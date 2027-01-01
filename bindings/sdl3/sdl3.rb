# SDL 3.2.10: https://github.com/libsdl-org/SDL/tree/release-3.2.10/include/SDL3
require "ffi"

module Hayabusa
  module SDL3
    INIT_VIDEO = 0x00000020
    INIT_AUDIO = 0x00000010
    INIT_GAMEPAD = 0x00002000
    WINDOW_VULKAN = 0x10000000
    WINDOW_RESIZABLE = 0x00000020
    WINDOW_INPUT_FOCUS = 0x00000200

    AUDIO_DEVICE_DEFAULT_PLAYBACK = 0xFFFFFFFF
    AUDIO_U8 = 0x0008
    AUDIO_S16 = 0x8010
    AUDIO_S32 = 0x8020
    AUDIO_F32 = 0x8120

    EVENT_QUIT = 0x100
    EVENT_WINDOW_SHOWN = 0x202
    EVENT_WINDOW_HIDDEN = 0x203
    EVENT_WINDOW_RESIZED = 0x206
    EVENT_WINDOW_PIXEL_SIZE_CHANGED = 0x207
    EVENT_WINDOW_MINIMIZED = 0x209
    EVENT_WINDOW_RESTORED = 0x20B
    EVENT_WINDOW_FOCUS_LOST = 0x20F
    EVENT_WINDOW_CLOSE_REQUESTED = 0x210
    EVENT_KEY_DOWN = 0x300
    EVENT_KEY_UP = 0x301
    EVENT_MOUSE_MOTION = 0x400
    EVENT_MOUSE_BUTTON_DOWN = 0x401
    EVENT_MOUSE_BUTTON_UP = 0x402
    EVENT_MOUSE_WHEEL = 0x403
    MOUSE_MOTION_X_OFFSET = 28
    MOUSE_MOTION_Y_OFFSET = 32
    MOUSE_BUTTON_OFFSET = 24
    MOUSE_BUTTON_X_OFFSET = 28
    MOUSE_BUTTON_Y_OFFSET = 32
    MOUSE_WHEEL_Y_OFFSET = 28
    MOUSE_WHEEL_DIRECTION_OFFSET = 32
    MOUSE_WHEEL_MOUSE_X_OFFSET = 36
    MOUSE_WHEEL_MOUSE_Y_OFFSET = 40
    MOUSE_WHEEL_FLIPPED = 1

    EVENT_SIZE = 128
    WINDOW_EVENT_TYPE_OFFSET = 0
    WINDOW_EVENT_WINDOW_ID_OFFSET = 16
    WINDOW_EVENT_DATA1_OFFSET = 20
    WINDOW_EVENT_DATA2_OFFSET = 24
    KEY_EVENT_SCANCODE_OFFSET = 24
    KEY_EVENT_REPEAT_OFFSET = 37

    class AudioSpec < FFI::Struct
      layout :format, :uint32,
             :channels, :int,
             :freq, :int
    end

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
    attach_function :SDL_GetWindowFlags, [:pointer], :uint64
    attach_function :SDL_SetWindowTitle, [:pointer, :string], :bool
    attach_function :SDL_GetWindowSizeInPixels, [:pointer, :pointer, :pointer], :bool
    attach_function :SDL_SetWindowSize, [:pointer, :int, :int], :bool
    attach_function :SDL_PollEvent, [:pointer], :bool
    attach_function :SDL_GetGamepads, [:pointer], :pointer
    attach_function :SDL_OpenGamepad, [:uint32], :pointer
    attach_function :SDL_CloseGamepad, [:pointer], :void
    attach_function :SDL_GetGamepadAxis, [:pointer, :int], :int16
    attach_function :SDL_GetGamepadButton, [:pointer, :int], :bool
    attach_function :SDL_UpdateGamepads, [], :void
    attach_function :SDL_free, [:pointer], :void
    attach_function :SDL_WarpMouseInWindow, [:pointer, :float, :float], :void
    attach_function :SDL_ShowCursor, [], :bool
    attach_function :SDL_HideCursor, [], :bool
    attach_function :SDL_CreateSystemCursor, [:int], :pointer
    attach_function :SDL_SetCursor, [:pointer], :bool
    attach_function :SDL_DestroyCursor, [:pointer], :void
    attach_function :SDL_Vulkan_LoadLibrary, [:string], :bool
    attach_function :SDL_Vulkan_UnloadLibrary, [], :void
    attach_function :SDL_Vulkan_GetVkGetInstanceProcAddr, [], :pointer
    attach_function :SDL_Vulkan_GetInstanceExtensions, [:pointer], :pointer
    attach_function :SDL_Vulkan_CreateSurface, [:pointer, :pointer, :pointer, :pointer], :bool
    attach_function :SDL_Vulkan_DestroySurface, [:pointer, :uint64, :pointer], :void

    # Audio APIs (SDL 3.2.0+)
    attach_function :SDL_OpenAudioDevice, [:uint32, :pointer], :uint32
    attach_function :SDL_CloseAudioDevice, [:uint32], :void
    attach_function :SDL_SetAudioDeviceGain, [:uint32, :float], :bool
    attach_function :SDL_PauseAudioDevice, [:uint32], :bool
    attach_function :SDL_ResumeAudioDevice, [:uint32], :bool
    attach_function :SDL_CreateAudioStream, [:pointer, :pointer], :pointer
    attach_function :SDL_DestroyAudioStream, [:pointer], :void
    attach_function :SDL_BindAudioStream, [:uint32, :pointer], :bool
    attach_function :SDL_UnbindAudioStream, [:pointer], :void
    attach_function :SDL_PutAudioStreamData, [:pointer, :pointer, :int], :bool
    attach_function :SDL_ClearAudioStream, [:pointer], :bool
    attach_function :SDL_GetAudioStreamQueued, [:pointer], :int
    attach_function :SDL_GetAudioStreamAvailable, [:pointer], :int
    attach_function :SDL_SetAudioStreamGain, [:pointer, :float], :bool
    attach_function :SDL_SetAudioStreamFrequencyRatio, [:pointer, :float], :bool
    attach_function :SDL_FlushAudioStream, [:pointer], :bool
  end
end
