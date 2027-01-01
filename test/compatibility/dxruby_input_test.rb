# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/dxruby"

class DXRubyInputTest < Minitest::Test
  def teardown
    Input.__send__(:reset)
    Input.set_repeat(0, 0)
  end

  def test_key_edges_and_direction
    frame([:key_down, 79], [:key_down, 82], [:key_down, 4])
    assert_equal [K_A, K_UP, K_RIGHT], Input.keys
    assert_equal [1, -1], [Input.x, Input.y]
    assert Input.key_push?(K_RIGHTARROW)
    frame([:key_down, 79], [:key_down, 80])
    refute Input.key_push?(K_RIGHT)
    assert_equal 0, Input.x
    frame([:key_up, 79])
    assert Input.key_release?(K_RIGHT)
    refute Input.key_down?(K_RIGHT)
    assert_equal(-1, Input.x)
    frame([:focus_lost])
    assert_empty Input.keys
    assert Input.key_release?(K_A)
    frame
    refute Input.key_release?(K_A)
  end

  def test_short_press_and_close_request_are_visible_for_one_frame
    frame([:key_down, 44], [:key_up, 44], [:quit])
    assert Input.key_push?(K_SPACE)
    assert Input.key_release?(K_SPACE)
    refute Input.key_down?(K_SPACE)
    assert Input.requested_close?
    frame
    refute Input.key_push?(K_SPACE)
    refute Input.requested_close?
  end

  def test_repeat_is_counted_in_game_frames
    Input.set_repeat(2, 2)
    Input.set_key_repeat(K_Z, 1, 1)
    frame([:key_down, 29], [:key_down, 4])
    assert Input.key_push?(K_A)
    frame
    refute Input.key_push?(K_A)
    assert Input.key_push?(K_Z)
    frame
    assert Input.key_push?(K_A)
    frame
    refute Input.key_push?(K_A)
    Input.set_repeat(0, 0)
    frame
    refute Input.key_push?(K_Z)
  end

  def test_main_and_numpad_keys_are_distinct
    frame([:key_down, 30], [:key_down, 89], [:key_down, 88], [:key_down, 999])
    assert_equal [K_1, K_NUMPAD1, K_NUMPADENTER], Input.keys
    refute Input.key_down?(K_RETURN)
  end

  def test_pad_axes_pov_and_keyboard_mapping
    buttons = Array.new(21, false)
    [0, 11, 14].each { |index| buttons[index] = true }
    state = { id: 7, axes: [-32_768, 0, 32_767, -20_000, 0, 32_767], buttons: buttons }
    pad_frame(state)
    assert_equal 1, Input.pad_num
    assert_equal [1, -1], [Input.x, Input.y]
    assert_equal [-1, 0], [Input.pad_lx, Input.pad_ly]
    assert_equal [1, -1], [Input.pad_rx, Input.pad_ry]
    assert_equal [1, -1], [Input.pad_pov_x, Input.pad_pov_y]
    assert_equal 4500, Input.pad_pov
    assert_equal [-1.0, 0.0], Input.pad_lstick
    assert_equal 1.0, Input.pad_rstick.first
    assert_equal [0.0, 1.0], Input.pad_axis[3, 2]
    assert_includes Input.pads, P_BUTTON0
    assert Input.key_push?(K_Z)
    assert Input.pad_push?(P_BUTTON0)
    pad_frame(state)
    refute Input.key_push?(K_Z)
    assert Input.key_down?(K_Z)
    pad_frame
    assert Input.pad_release?(P_BUTTON0)
    assert Input.key_release?(K_Z)
    assert_equal 0, Input.pad_num
    assert_equal(-1, Input.pad_pov)
    assert_empty Input.pads
  end

  def test_pad_binding_and_repeat_for_keyboard
    Input.set_config(P_BUTTON3, K_A)
    Input.set_config(P_BUTTON3, K_B)
    Input.set_pad_repeat(P_BUTTON3, 1, 1)
    frame([:key_down, 4])
    assert Input.pad_push?(P_BUTTON3)
    frame
    assert Input.pad_push?(P_BUTTON3)
    Input.set_config(nil, K_A)
    refute Input.pad_down?(P_BUTTON3)
    frame([:key_down, 5])
    assert Input.pad_down?(P_BUTTON3)
    Input.set_config(P_BUTTON3, K_A)
    Input.set_config(P_BUTTON3, nil)
    refute Input.pad_down?(P_BUTTON3)
  ensure
    Input.set_config(P_BUTTON3, nil)
  end

  def test_replaced_pad_gets_a_new_press
    buttons = Array.new(21, false)
    buttons[0] = true
    pad = { id: 1, axes: Array.new(6, 0), buttons: buttons }
    pad_frame(pad)
    pad_frame(pad)
    refute Input.pad_push?(P_BUTTON0)
    pad_frame(pad.merge(id: 2))
    assert Input.pad_push?(P_BUTTON0)
  end

  def test_mouse_motion_buttons_and_focus_loss
    frame([:mouse_motion, 7.5, 9.5], [:mouse_down, 1], [:mouse_down, 3])
    assert_equal [7, 9], [Input.mouse_x, Input.mouse_y]
    assert_equal [7, 9], [Input.mouse_pos_x, Input.mouse_pos_y]
    assert Input.mouse_push?(M_LBUTTON)
    assert Input.mouse_down?(M_RBUTTON)
    refute Input.mouse_down?(M_MBUTTON)
    frame([:mouse_up, 1, 11, 21], [:mouse_down, 2, 12, 22])
    assert_equal [12, 22], [Input.mouse_x, Input.mouse_y]
    assert Input.mouse_release?(M_LBUTTON)
    assert Input.mouse_push?(M_MBUTTON)
    refute Input.mouse_push?(M_RBUTTON)
    frame([:focus_lost])
    assert Input.mouse_release?(M_MBUTTON)
    assert Input.mouse_release?(M_RBUTTON)
    refute Input.mouse_down?(M_RBUTTON)
    frame
    refute Input.mouse_release?(M_RBUTTON)
  end

  def test_wheel_accumulates_fractional_steps_and_accepts_reset
    frame([:mouse_wheel, 0.5])
    assert_equal 0, Input.mouse_wheel_pos
    frame([:mouse_wheel, 0.5])
    assert_equal 1, Input.mouse_wheel_pos
    Input.mouse_wheel_pos = 0
    frame([:mouse_wheel, -2, 10, 20])
    assert_equal(-2, Input.mouse_wheel_pos)
    assert_equal [10, 20], [Input.mouse_x, Input.mouse_y]
  end

  def test_cursor_visibility_is_restored_on_window_close
    calls = []
    window = Object.new
    window.define_singleton_method(:set_mouse_pos) { |x, y| calls << [x, y] }
    window.define_singleton_method(:mouse_visible=) { |visible| calls << visible }
    Input.__send__(:attach_window, window)
    Input.set_mouse_pos(12, 34)
    assert_equal [12, 34], [Input.mouse_x, Input.mouse_y]
    Input.mouse_enable = false
    Input.__send__(:reset)
    assert_equal [[12, 34], false, true], calls
  ensure
    Input.mouse_enable = true
  end

  private

  def pad_frame(*states)
    frame
    source = Object.new
    source.define_singleton_method(:poll) { states }
    source.define_singleton_method(:close) {}
    Input.instance_variable_set(:@gamepads, source)
    Input.__send__(:poll_gamepads)
  end

  def frame(*events)
    Input.__send__(:begin_frame)
    events.each { |event| Input.__send__(:handle_event, *event) }
  end
end
