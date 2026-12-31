require "ffi"

module Hayabusa
  module Platform
    class SDLVulkanWindow
      def self.open(title:, width:, height:, sdl3: nil)
        window = new(title: title, width: width, height: height, sdl3: sdl3)
        begin
          yield window
        ensure
          window.close
        end
      end

      def initialize(title:, width:, height:, sdl3: nil)
        ensure_main_thread!
        raise "SDLVulkanWindow requires a 64-bit process" unless FFI::Pointer.size == 8
        if sdl3.nil?
          require_relative "../../../bindings/sdl3/sdl3"
          @sdl3 = SDL3
        else
          @sdl3 = sdl3
        end
        @initialized = false
        @loaded = false
        @window = nil
        raise "SDL_InitSubSystem failed: #{@sdl3.SDL_GetError}" unless @sdl3.SDL_InitSubSystem(@sdl3::INIT_VIDEO)
        @initialized = true
        completed = false
        begin
          raise "SDL_Vulkan_LoadLibrary failed: #{@sdl3.SDL_GetError}" unless @sdl3.SDL_Vulkan_LoadLibrary(nil)
          @loaded = true
          @window = @sdl3.SDL_CreateWindow(title, width, height, @sdl3::WINDOW_VULKAN)
          raise "SDL_CreateWindow failed: #{@sdl3.SDL_GetError}" if @window.null?
          completed = true
        ensure
          close unless completed
        end
      end

      def vulkan_proc_address
        ensure_main_thread!
        ensure_open!
        pointer = @sdl3.SDL_Vulkan_GetVkGetInstanceProcAddr
        raise "SDL_Vulkan_GetVkGetInstanceProcAddr failed: #{@sdl3.SDL_GetError}" if pointer.null?
        pointer
      end

      def vulkan_instance_extensions
        ensure_main_thread!
        ensure_open!
        count = FFI::MemoryPointer.new(:uint32)
        extensions = @sdl3.SDL_Vulkan_GetInstanceExtensions(count)
        raise "SDL_Vulkan_GetInstanceExtensions failed: #{@sdl3.SDL_GetError}" if extensions.null?
        extensions.read_array_of_pointer(count.read_uint32).map(&:read_string)
      end

      def create_vulkan_surface(instance)
        ensure_main_thread!
        ensure_open!
        surface = FFI::MemoryPointer.new(:uint64)
        unless @sdl3.SDL_Vulkan_CreateSurface(@window, instance, nil, surface)
          raise "SDL_Vulkan_CreateSurface failed: #{@sdl3.SDL_GetError}"
        end
        surface.read_uint64
      end

      def destroy_vulkan_surface(instance, surface)
        ensure_main_thread!
        ensure_open!
        @sdl3.SDL_Vulkan_DestroySurface(instance, surface, nil)
      end

      def close
        ensure_main_thread!
        begin
          window = @window
          @window = nil
          @sdl3.SDL_DestroyWindow(window) if window && !window.null?
        ensure
          begin
            loaded = @loaded
            @loaded = false
            @sdl3.SDL_Vulkan_UnloadLibrary if loaded
          ensure
            initialized = @initialized
            @initialized = false
            @sdl3.SDL_QuitSubSystem(@sdl3::INIT_VIDEO) if initialized
          end
        end
      end

      private

      def ensure_main_thread!
        raise "SDL video must run on the main thread" unless Thread.current == Thread.main
      end

      def ensure_open!
        raise "SDLVulkanWindow is closed" if @window.nil? || @window.null?
      end
    end
  end
end
