require "ffi"

module Hayabusa
  module Platform
    class SDLVulkanWindow
      def self.open(title:, width:, height:, resizable: false, sdl3: nil)
        window = new(title: title, width: width, height: height, resizable: resizable, sdl3: sdl3)
        begin
          yield window
        ensure
          window.close
        end
      end

      def initialize(title:, width:, height:, resizable: false, sdl3: nil)
        ensure_main_thread!
        raise "SDLVulkanWindow requires a 64-bit process" unless FFI::Pointer.size == 8
        validate_dimensions!(width, height)
        if sdl3.nil?
          require_relative "../../../bindings/sdl3/sdl3"
          @sdl3 = SDL3
        else
          @sdl3 = sdl3
        end
        @initialized = false
        @loaded = false
        @window = nil
        @window_id = 0
        event_size = @sdl3.const_defined?(:EVENT_SIZE, false) ? @sdl3::EVENT_SIZE : 128
        @event_buffer = FFI::MemoryPointer.new(:uint8, event_size)
        @pixel_width = FFI::MemoryPointer.new(:int)
        @pixel_height = FFI::MemoryPointer.new(:int)
        raise "SDL_InitSubSystem failed: #{@sdl3.SDL_GetError}" unless @sdl3.SDL_InitSubSystem(@sdl3::INIT_VIDEO)
        @initialized = true
        completed = false
        begin
          raise "SDL_Vulkan_LoadLibrary failed: #{@sdl3.SDL_GetError}" unless @sdl3.SDL_Vulkan_LoadLibrary(nil)
          @loaded = true
          flags = @sdl3::WINDOW_VULKAN
          flags |= @sdl3::WINDOW_RESIZABLE if resizable
          @window = @sdl3.SDL_CreateWindow(title, width, height, flags)
          raise "SDL_CreateWindow failed: #{@sdl3.SDL_GetError}" if @window.null?
          @window_id = if @sdl3.respond_to?(:SDL_GetWindowID)
                         window_id = @sdl3.SDL_GetWindowID(@window)
                         raise "SDL_GetWindowID failed: #{@sdl3.SDL_GetError}" if window_id == 0
                         window_id
                       else
                         0
                       end
          completed = true
        ensure
          close unless completed
        end
      end

      def closed?
        ensure_main_thread!
        @window.nil? || @window.null?
      end

      def window_id
        ensure_main_thread!
        ensure_open!
        @window_id
      end

      def pixel_size
        ensure_main_thread!
        ensure_open!
        unless @sdl3.SDL_GetWindowSizeInPixels(@window, @pixel_width, @pixel_height)
          raise "SDL_GetWindowSizeInPixels failed: #{@sdl3.SDL_GetError}"
        end
        [@pixel_width.read_int, @pixel_height.read_int]
      end

      def active?
        ensure_main_thread!
        ensure_open!
        (@sdl3.SDL_GetWindowFlags(@window) & @sdl3::WINDOW_INPUT_FOCUS) != 0
      end

      def title=(title)
        ensure_main_thread!
        ensure_open!
        raise "SDL_SetWindowTitle failed: #{@sdl3.SDL_GetError}" unless @sdl3.SDL_SetWindowTitle(@window, title)
      end

      def set_cursor(shape)
        ensure_main_thread!
        ensure_open!
        cursor = @sdl3.SDL_CreateSystemCursor(shape)
        raise "SDL_CreateSystemCursor failed: #{@sdl3.SDL_GetError}" if cursor.null?
        unless @sdl3.SDL_SetCursor(cursor)
          error = @sdl3.SDL_GetError
          @sdl3.SDL_DestroyCursor(cursor)
          raise "SDL_SetCursor failed: #{error}"
        end

        previous = @cursor
        @cursor = cursor
        @sdl3.SDL_DestroyCursor(previous) if previous
        nil
      end

      def resize(width, height)
        ensure_main_thread!
        ensure_open!
        validate_dimensions!(width, height)
        unless @sdl3.SDL_SetWindowSize(@window, width, height)
          raise "SDL_SetWindowSize failed: #{@sdl3.SDL_GetError}"
        end
        nil
      end

      def poll_events
        ensure_main_thread!
        ensure_open!
        events = block_given? ? nil : []

        while !closed? && @sdl3.SDL_PollEvent(@event_buffer)
          event = read_event
          next unless event

          events ? (events << event) : yield(*event)
        end

        events
      end

      def set_mouse_pos(x, y)
        ensure_main_thread!
        ensure_open!
        @sdl3.SDL_WarpMouseInWindow(@window, x, y)
        nil
      end

      def mouse_visible=(visible)
        ensure_main_thread!
        ensure_open!
        success = visible ? @sdl3.SDL_ShowCursor : @sdl3.SDL_HideCursor
        raise "SDL cursor visibility failed: #{@sdl3.SDL_GetError}" unless success

        visible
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
          @window_id = 0
          begin
            @sdl3.SDL_DestroyCursor(@cursor) if @cursor
          ensure
            @cursor = nil
            @sdl3.SDL_DestroyWindow(window) if window && !window.null?
          end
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

      def read_event
        type = @event_buffer.get_uint32(@sdl3::WINDOW_EVENT_TYPE_OFFSET)
        return [:quit] if type == @sdl3::EVENT_QUIT

        window_id = @event_buffer.get_uint32(@sdl3::WINDOW_EVENT_WINDOW_ID_OFFSET)
        return if @window_id != 0 && window_id != @window_id

        case type
        when @sdl3::EVENT_KEY_DOWN, @sdl3::EVENT_KEY_UP
          return unless @event_buffer.get_uint8(@sdl3::KEY_EVENT_REPEAT_OFFSET).zero?

          kind = type == @sdl3::EVENT_KEY_DOWN ? :key_down : :key_up
          [kind, @event_buffer.get_int32(@sdl3::KEY_EVENT_SCANCODE_OFFSET)]
        when @sdl3::EVENT_MOUSE_MOTION
          [:mouse_motion, @event_buffer.get_float(@sdl3::MOUSE_MOTION_X_OFFSET),
           @event_buffer.get_float(@sdl3::MOUSE_MOTION_Y_OFFSET)]
        when @sdl3::EVENT_MOUSE_BUTTON_DOWN, @sdl3::EVENT_MOUSE_BUTTON_UP
          kind = type == @sdl3::EVENT_MOUSE_BUTTON_DOWN ? :mouse_down : :mouse_up
          [kind, @event_buffer.get_uint8(@sdl3::MOUSE_BUTTON_OFFSET),
           @event_buffer.get_float(@sdl3::MOUSE_BUTTON_X_OFFSET),
           @event_buffer.get_float(@sdl3::MOUSE_BUTTON_Y_OFFSET)]
        when @sdl3::EVENT_MOUSE_WHEEL
          delta = @event_buffer.get_float(@sdl3::MOUSE_WHEEL_Y_OFFSET)
          delta = -delta if @event_buffer.get_uint32(@sdl3::MOUSE_WHEEL_DIRECTION_OFFSET) == @sdl3::MOUSE_WHEEL_FLIPPED
          [:mouse_wheel, delta, @event_buffer.get_float(@sdl3::MOUSE_WHEEL_MOUSE_X_OFFSET),
           @event_buffer.get_float(@sdl3::MOUSE_WHEEL_MOUSE_Y_OFFSET)]
        else
          kind = window_event_kind(type)
          return unless kind
          return [kind] unless kind == :resized

          [kind, @event_buffer.get_int32(@sdl3::WINDOW_EVENT_DATA1_OFFSET),
           @event_buffer.get_int32(@sdl3::WINDOW_EVENT_DATA2_OFFSET)]
        end
      end

      def window_event_kind(type)
        case type
        when @sdl3::EVENT_WINDOW_CLOSE_REQUESTED
          :quit
        when @sdl3::EVENT_WINDOW_RESIZED, @sdl3::EVENT_WINDOW_PIXEL_SIZE_CHANGED
          :resized
        when @sdl3::EVENT_WINDOW_MINIMIZED
          :minimized
        when @sdl3::EVENT_WINDOW_RESTORED
          :restored
        when @sdl3::EVENT_WINDOW_FOCUS_LOST
          :focus_lost
        end
      end

      def ensure_main_thread!
        raise "SDL video must run on the main thread" unless Thread.current == Thread.main
      end

      def ensure_open!
        raise "SDLVulkanWindow is closed" if @window.nil? || @window.null?
      end

      def validate_dimensions!(width, height)
        return if width.is_a?(Integer) && height.is_a?(Integer) && width > 0 && height > 0

        raise ArgumentError, "width and height must be positive integers"
      end
    end
  end
end
