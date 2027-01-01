# frozen_string_literal: true

require_relative "../../platform/sdl_gamepads"

P_UP = 0
P_LEFT = 1
P_RIGHT = 2
P_DOWN = 3
P_BUTTON0 = 4
P_BUTTON1 = 5
P_BUTTON2 = 6
P_BUTTON3 = 7
P_BUTTON4 = 8
P_BUTTON5 = 9
P_BUTTON6 = 10
P_BUTTON7 = 11
P_BUTTON8 = 12
P_BUTTON9 = 13
P_BUTTON10 = 14
P_BUTTON11 = 15
P_BUTTON12 = 16
P_BUTTON13 = 17
P_BUTTON14 = 18
P_BUTTON15 = 19
P_L_UP = 20
P_L_LEFT = 21
P_L_RIGHT = 22
P_L_DOWN = 23
P_R_UP = 24
P_R_LEFT = 25
P_R_RIGHT = 26
P_R_DOWN = 27
P_D_UP = 28
P_D_LEFT = 29
P_D_RIGHT = 30
P_D_DOWN = 31

module Input
  DEFAULT_MAPPING = {
    P_UP => K_UP, P_LEFT => K_LEFT, P_RIGHT => K_RIGHT, P_DOWN => K_DOWN,
    P_BUTTON0 => K_Z, P_BUTTON1 => K_X, P_BUTTON2 => K_C
  }.freeze
  # SDL's four D-pad entries are exposed separately as POV directions.
  BUTTON_INDICES = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 15, 16, 17, 18, 19].freeze
  DPAD = [[11, P_UP, P_D_UP], [12, P_DOWN, P_D_DOWN], [13, P_LEFT, P_D_LEFT], [14, P_RIGHT, P_D_RIGHT]].freeze
  STICK_DIRECTIONS = [[P_L_LEFT, P_L_RIGHT], [P_L_UP, P_L_DOWN], [P_R_LEFT, P_R_RIGHT], [P_R_UP, P_R_DOWN]].freeze
  POV_ANGLES = {
    [0, -1] => 0, [1, -1] => 4500, [1, 0] => 9000, [1, 1] => 13_500,
    [0, 1] => 18_000, [-1, 1] => 22_500, [-1, 0] => 27_000, [-1, -1] => 31_500
  }.freeze
  private_constant :DEFAULT_MAPPING, :BUTTON_INDICES, :DPAD, :STICK_DIRECTIONS, :POV_ANGLES

  @pads = []
  @pad_held = {}
  @pad_released = {}
  @pad_repeats = {}
  @mapping = { 0 => DEFAULT_MAPPING.transform_values { |key| [key] } }

  class << self
    def pad_num
      @pads.size
    end

    def pads(pad_number = 0)
      (P_UP..P_D_DOWN).select { |button| pad_down?(button, pad_number) }
    end

    def pad_down?(button, pad_number = 0)
      @pad_held.key?([pad_number, button]) || mapped_keys(button, pad_number).any? { |key| @held.key?(key) }
    end

    def pad_push?(button, pad_number = 0)
      keys = mapped_keys(button, pad_number)
      id = [pad_number, button]
      frames = [@pad_held[id], *keys.map { |key| @held[key] }].compact.max
      return true if !frames && keys.any? { |key| @pressed.key?(key) }

      repeat_pressed?(frames, @pad_repeats.fetch(id, @default_repeat))
    end

    def pad_release?(button, pad_number = 0)
      return false if pad_down?(button, pad_number)

      @pad_released.key?([pad_number, button]) || mapped_keys(button, pad_number).any? { |key| @released.key?(key) }
    end

    def set_pad_repeat(button, wait, interval, pad_number = 0)
      @pad_repeats[[pad_number, button]] = repeat_settings(wait, interval)
      nil
    end

    def set_config(button, key, pad_number = 0)
      mapping = (@mapping[pad_number] ||= {})
      if button.nil?
        mapping.each_value { |keys| keys.delete(key) }
        mapping.delete_if { |_button, keys| keys.empty? }
      elsif key.nil?
        mapping.delete(button)
      else
        keys = (mapping[button] ||= [])
        keys << key unless keys.include?(key)
      end
      nil
    end

    def pad_axis(pad_number = 0)
      axes = @pads.dig(pad_number, :axes)
      return Array.new(6, 0.0) unless axes

      left_x, left_y, right_x, right_y = axes.first(4).map { |value| (value + 32_768) / 65_535.0 }
      [left_x, left_y, right_x, axes[4] / 32_767.0, axes[5] / 32_767.0, right_y]
    end

    def pad_lstick(pad_number = 0)
      stick(pad_number, 0)
    end

    def pad_rstick(pad_number = 0)
      stick(pad_number, 2)
    end

    def pad_lx(pad_number = 0)
      direction(P_L_LEFT, P_L_RIGHT, pad_number)
    end

    def pad_ly(pad_number = 0)
      direction(P_L_UP, P_L_DOWN, pad_number)
    end

    def pad_rx(pad_number = 0)
      direction(P_R_LEFT, P_R_RIGHT, pad_number)
    end

    def pad_ry(pad_number = 0)
      direction(P_R_UP, P_R_DOWN, pad_number)
    end

    def pad_pov_x(pad_number = 0)
      direction(P_D_LEFT, P_D_RIGHT, pad_number)
    end

    def pad_pov_y(pad_number = 0)
      direction(P_D_UP, P_D_DOWN, pad_number)
    end

    def pad_pov(pad_number = 0)
      POV_ANGLES.fetch([pad_pov_x(pad_number), pad_pov_y(pad_number)], -1)
    end

    private

    def mapped_keys(button, pad_number)
      @mapping.dig(pad_number, button) || []
    end

    def direction(negative, positive, pad_number)
      (pad_down?(positive, pad_number) ? 1 : 0) - (pad_down?(negative, pad_number) ? 1 : 0)
    end

    def stick(pad_number, offset)
      axes = @pads.dig(pad_number, :axes)
      return [0.0, 0.0] unless axes

      axes.slice(offset, 2).map { |axis| axis / (axis.negative? ? 32_768.0 : 32_767.0) }
    end

    def mapped_pad_button?(key, states)
      @mapping.any? do |index, mapping|
        mapping.any? { |button, keys| keys.include?(key) && states.key?([index, button]) }
      end
    end

    def mapped_pad_frames(key)
      longest = nil
      @mapping.each do |index, mapping|
        mapping.each do |button, keys|
          next unless keys.include?(key)

          frames = @pad_held[[index, button]]
          longest = frames if frames && (!longest || frames > longest)
        end
      end
      longest
    end

    def poll_gamepads
      previous = @pads
      @pads = @gamepads ? @gamepads.poll : []
      next_held = {}
      @pads.each_with_index do |pad, index|
        same_device = previous.dig(index, :id) == pad.fetch(:id)
        digital_buttons(pad).each do |button|
          id = [index, button]
          next_held[id] = same_device ? @pad_held.fetch(id, -1) + 1 : 0
        end
      end
      @pad_held.each_key { |id| @pad_released[id] = true unless next_held.key?(id) }
      @pad_held = next_held
    end

    def digital_buttons(pad)
      buttons = pad.fetch(:buttons)
      axes = pad.fetch(:axes)
      codes = []
      BUTTON_INDICES.each_with_index { |button, index| codes << P_BUTTON0 + index if buttons[button] }
      DPAD.each do |index, code, pov|
        codes.push(code, pov) if buttons[index]
      end
      STICK_DIRECTIONS.each_with_index do |pair, index|
        codes << pair.first if axes[index] < -16_384
        codes << pair.last if axes[index] > 16_384
      end
      codes
    end
  end
end
