# frozen_string_literal: true

require "ffi"

module Hayabusa
  module Platform
    class SDLGamepads
      AXIS_COUNT = 6
      BUTTON_COUNT = 21

      def initialize(sdl3: nil)
        raise "SDL gamepads must run on the main thread" unless Thread.current == Thread.main
        require_relative "../../../bindings/sdl3/sdl3" unless sdl3
        @sdl3 = sdl3 || Hayabusa::SDL3
        @pads = {}
        @count = FFI::MemoryPointer.new(:int)
        @initialized = false
        raise "SDL_InitSubSystem failed: #{@sdl3.SDL_GetError}" unless @sdl3.SDL_InitSubSystem(@sdl3::INIT_GAMEPAD)

        @initialized = true
      end

      def poll
        ensure_open!
        @sdl3.SDL_UpdateGamepads
        list = @sdl3.SDL_GetGamepads(@count)
        raise "SDL_GetGamepads failed: #{@sdl3.SDL_GetError}" if list.null?

        begin
          ids = list.read_array_of_uint32(@count.read_int)
        ensure
          @sdl3.SDL_free(list)
        end
        (@pads.keys - ids).each { |id| @sdl3.SDL_CloseGamepad(@pads.delete(id)) }
        ids.each do |id|
          next if @pads.key?(id)

          handle = @sdl3.SDL_OpenGamepad(id)
          raise "SDL_OpenGamepad failed: #{@sdl3.SDL_GetError}" if handle.null?

          @pads[id] = handle
        end
        @pads.map do |id, handle|
          { id: id, axes: Array.new(AXIS_COUNT) { |axis| @sdl3.SDL_GetGamepadAxis(handle, axis) },
            buttons: Array.new(BUTTON_COUNT) { |button| @sdl3.SDL_GetGamepadButton(handle, button) } }
        end
      end

      def close
        return unless @initialized
        raise "SDL gamepads must run on the main thread" unless Thread.current == Thread.main

        @pads.each_value { |pad| @sdl3.SDL_CloseGamepad(pad) }
        @pads.clear
        @initialized = false
        @sdl3.SDL_QuitSubSystem(@sdl3::INIT_GAMEPAD)
        nil
      end

      private

      def ensure_open!
        raise "SDL gamepads must run on the main thread" unless Thread.current == Thread.main
        raise "SDL gamepads are closed" unless @initialized
      end
    end
  end
end
