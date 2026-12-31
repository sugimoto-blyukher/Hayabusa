require_relative "../../../bindings/sdl3/sdl3"

module Hayabusa
  module Platform
    class SDLVulkanWindow
      def self.open(title:, width:, height:)
        window = new(title: title, width: width, height: height)
        begin
          yield window
        ensure
          window.close
        end
      end

      def initialize(title:, width:, height:)
        raise "SDL video must run on the main thread" unless Thread.current == Thread.main
        @initialized = false
        @loaded = false
        @window = nil
        raise "SDL_InitSubSystem failed: #{SDL3.SDL_GetError}" unless SDL3.SDL_InitSubSystem(SDL3::INIT_VIDEO)
        @initialized = true
        completed = false
        begin
          raise "SDL_Vulkan_LoadLibrary failed: #{SDL3.SDL_GetError}" unless SDL3.SDL_Vulkan_LoadLibrary(nil)
          @loaded = true
          @window = SDL3.SDL_CreateWindow(title, width, height, SDL3::WINDOW_VULKAN)
          raise "SDL_CreateWindow failed: #{SDL3.SDL_GetError}" if @window.null?
          completed = true
        ensure
          close unless completed
        end
      end

      def vulkan_proc_address
        pointer = SDL3.SDL_Vulkan_GetVkGetInstanceProcAddr
        raise "SDL_Vulkan_GetVkGetInstanceProcAddr failed: #{SDL3.SDL_GetError}" if pointer.null?
        pointer
      end

      def vulkan_instance_extensions
        count = FFI::MemoryPointer.new(:uint32)
        extensions = SDL3.SDL_Vulkan_GetInstanceExtensions(count)
        raise "SDL_Vulkan_GetInstanceExtensions failed: #{SDL3.SDL_GetError}" if extensions.null?
        extensions.read_array_of_pointer(count.read_uint32).map(&:read_string)
      end

      def create_vulkan_surface(instance)
        surface = FFI::MemoryPointer.new(:uint64)
        unless SDL3.SDL_Vulkan_CreateSurface(@window, instance, nil, surface)
          raise "SDL_Vulkan_CreateSurface failed: #{SDL3.SDL_GetError}"
        end
        surface.read_uint64
      end

      def destroy_vulkan_surface(instance, surface)
        SDL3.SDL_Vulkan_DestroySurface(instance, FFI::Pointer.new(surface), nil)
      end

      def close
        raise "SDL video must run on the main thread" unless Thread.current == Thread.main
        SDL3.SDL_DestroyWindow(@window) if @window && !@window.null?
        @window = nil
        SDL3.SDL_Vulkan_UnloadLibrary if @loaded
        @loaded = false
        SDL3.SDL_QuitSubSystem(SDL3::INIT_VIDEO) if @initialized
        @initialized = false
      end
    end
  end
end
