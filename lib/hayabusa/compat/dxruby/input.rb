# frozen_string_literal: true

require_relative "key_codes"

M_LBUTTON = 0
M_RBUTTON = 1
M_MBUTTON = 2

module Input
  SDL_BUTTONS = { 1 => M_LBUTTON, 2 => M_MBUTTON, 3 => M_RBUTTON }.freeze
  private_constant :SDL_BUTTONS

  @mouse_x = @mouse_y = @mouse_wheel_pos = 0
  @mouse_visible = true
  @buttons = {}
  @button_presses = {}
  @button_releases = {}
  @held = {}
  @pressed = {}
  @released = {}
  @repeats = {}
  @default_repeat = [0, 0]

  class << self
    attr_reader :mouse_x, :mouse_y
    alias mouse_pos_x mouse_x
    alias mouse_pos_y mouse_y

    def mouse_down?(mouse_code)
      @buttons.key?(mouse_code)
    end

    def mouse_push?(mouse_code)
      @button_presses.key?(mouse_code)
    end

    def mouse_release?(mouse_code)
      @button_releases.key?(mouse_code)
    end

    def mouse_wheel_pos
      @mouse_wheel_pos.to_i
    end

    def mouse_wheel_pos=(pos)
      @mouse_wheel_pos = Integer(pos)
    end

    def set_mouse_pos(x, y)
      raise "Window.loop is required" unless @window

      x, y = Integer(x), Integer(y)
      @window.set_mouse_pos(x, y)
      @mouse_x, @mouse_y = x, y
      nil
    end

    def mouse_enable=(visible)
      enabled = !!visible
      @window.mouse_visible = enabled if @window
      @mouse_visible = enabled
    end

    def key_down?(key_code)
      @held.key?(key_code)
    end

    def key_push?(key_code)
      return true if @pressed.key?(key_code)

      held_frames = @held[key_code]
      return false unless held_frames

      wait, interval = @repeats.fetch(key_code, @default_repeat)
      interval.positive? && held_frames >= wait && ((held_frames - wait) % interval).zero?
    end

    def key_release?(key_code)
      @released.key?(key_code)
    end

    def keys
      @held.keys.sort
    end

    def x(pad_number = 0)
      return 0 unless pad_number.zero?

      (key_down?(K_RIGHT) ? 1 : 0) - (key_down?(K_LEFT) ? 1 : 0)
    end

    def y(pad_number = 0)
      return 0 unless pad_number.zero?

      (key_down?(K_DOWN) ? 1 : 0) - (key_down?(K_UP) ? 1 : 0)
    end

    def set_repeat(wait, interval)
      @default_repeat = repeat_settings(wait, interval)
      @repeats.clear
      nil
    end

    def set_key_repeat(key_code, wait, interval)
      @repeats[key_code] = repeat_settings(wait, interval)
      nil
    end

    def requested_close?
      !!@close_requested
    end

    def update
      Window.__send__(:update_input)
    end

    private

    def attach_window(window)
      @window = window
      window.mouse_visible = false unless @mouse_visible
    end

    def repeat_settings(wait, interval)
      unless [wait, interval].all? { |n| n.is_a?(Integer) && n >= 0 }
        raise ArgumentError, "repeat timings must be non-negative integers"
      end

      [wait, interval]
    end

    def begin_frame
      @button_presses.clear
      @button_releases.clear
      @pressed.clear
      @released.clear
      @close_requested = false
      @held.transform_values! { |frames| frames + 1 }
    end

    def handle_event(kind, data = nil, x = nil, y = nil)
      @mouse_x, @mouse_y = x.to_i, y.to_i if y
      case kind
      when :quit
        @close_requested = true
      when :focus_lost
        @buttons.each_key { |button| @button_releases[button] = true }
        @buttons.clear
        @held.each_key { |key| @released[key] = true }
        @held.clear
      when :mouse_motion
        @mouse_x, @mouse_y = data.to_i, x.to_i
      when :mouse_wheel
        @mouse_wheel_pos += data
      when :mouse_down
        button = SDL_BUTTONS[data]
        return unless button && !@buttons.key?(button)

        @buttons[button] = @button_presses[button] = true
      when :mouse_up
        button = SDL_BUTTONS[data]
        @button_releases[button] = true if @buttons.delete(button)
      when :key_down
        key = SDL_KEYS[data]
        return unless key && !@held.key?(key)

        @held[key] = 0
        @pressed[key] = true
      when :key_up
        key = SDL_KEYS[data]
        @released[key] = true if @held.delete(key)
      end
    end

    def reset
      @window.mouse_visible = true if @window && !@mouse_visible
    ensure
      @window = nil
      @buttons.clear
      @mouse_x = @mouse_y = @mouse_wheel_pos = 0
      @held.clear
      begin_frame
    end
  end
end
