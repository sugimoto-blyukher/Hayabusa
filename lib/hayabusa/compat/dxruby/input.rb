# frozen_string_literal: true

require_relative "key_codes"
require_relative "gamepad"

M_LBUTTON = 0
M_RBUTTON = 1
M_MBUTTON = 2

IDC_ARROW = 32_512
IDC_IBEAM = 32_513
IDC_WAIT = 32_514
IDC_CROSS = 32_515
IDC_UPARROW = 32_516
IDC_SIZENWSE = 32_642
IDC_SIZENESW = 32_643
IDC_SIZEWE = 32_644
IDC_SIZENS = 32_645
IDC_SIZEALL = 32_646
IDC_NO = 32_648
IDC_HAND = 32_649
IDC_APPSTARTING = 32_650
IDC_HELP = 32_651

module Input
  SDL_BUTTONS = { 1 => M_LBUTTON, 2 => M_MBUTTON, 3 => M_RBUTTON }.freeze
  private_constant :SDL_BUTTONS
  CURSORS = {
    IDC_ARROW => 0, IDC_IBEAM => 1, IDC_WAIT => 2, IDC_CROSS => 3,
    IDC_APPSTARTING => 4, IDC_SIZENWSE => 5, IDC_SIZENESW => 6, IDC_SIZEWE => 7,
    IDC_SIZENS => 8, IDC_SIZEALL => 9, IDC_NO => 10, IDC_HAND => 11,
    IDC_HELP => 0, IDC_UPARROW => 13
  }.freeze
  private_constant :CURSORS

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

    def set_cursor(cursor_type)
      shape = CURSORS.fetch(cursor_type) { raise ArgumentError, "invalid cursor type" }
      @window&.set_cursor(shape)
      @cursor_shape = shape
      nil
    end

    def key_down?(key_code)
      @held.key?(key_code) || mapped_pad_button?(key_code, @pad_held)
    end

    def key_push?(key_code)
      frames = [@held[key_code], mapped_pad_frames(key_code)].compact.max
      return true if !frames && @pressed.key?(key_code)

      repeat_pressed?(frames, @repeats.fetch(key_code, @default_repeat))
    end

    def key_release?(key_code)
      return false if key_down?(key_code)

      @released.key?(key_code) || mapped_pad_button?(key_code, @pad_released)
    end

    def keys
      @held.keys.sort
    end

    def x(pad_number = 0)
      direction(P_LEFT, P_RIGHT, pad_number)
    end

    def y(pad_number = 0)
      direction(P_UP, P_DOWN, pad_number)
    end

    def set_repeat(wait, interval)
      @default_repeat = repeat_settings(wait, interval)
      @repeats.clear
      @pad_repeats.clear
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
      window.set_cursor(@cursor_shape) if @cursor_shape
      @gamepads = Hayabusa::Platform::SDLGamepads.new
    end

    def repeat_settings(wait, interval)
      unless [wait, interval].all? { |n| n.is_a?(Integer) && n >= 0 }
        raise ArgumentError, "repeat timings must be non-negative integers"
      end

      [wait, interval]
    end

    def repeat_pressed?(frames, settings)
      return false unless frames
      return true if frames.zero?

      wait, interval = settings
      interval.positive? && frames >= wait && ((frames - wait) % interval).zero?
    end

    def begin_frame
      @button_presses.clear
      @button_releases.clear
      @pressed.clear
      @released.clear
      @close_requested = false
      @held.transform_values! { |frames| frames + 1 }
      @pad_released.clear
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
      gamepads = @gamepads
      @gamepads = nil
      @pads = []
      @pad_held.clear
      @window = nil
      @buttons.clear
      @mouse_x = @mouse_y = @mouse_wheel_pos = 0
      @held.clear
      begin_frame
      gamepads&.close
    end
  end
end
