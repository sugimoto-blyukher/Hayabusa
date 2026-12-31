# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/hayabusa/core/loop"

class CoreLoopTest < Minitest::Test
  def test_rejects_invalid_constructor_and_run_arguments
    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(fixed_dt: 0) }
    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(fixed_dt: -0.01) }
    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(fixed_dt: Float::NAN) }
    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(fixed_dt: Float::INFINITY) }
    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(fixed_dt: "0.016") }

    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(max_delta: 0) }
    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(max_delta: -0.1) }
    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(max_delta: Float::INFINITY) }

    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(max_fixed_steps: 0) }
    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(max_fixed_steps: 1.5) }
    assert_raises(ArgumentError) { Hayabusa::Core::Loop.new(clock: Object.new) }

    loop_runner = Hayabusa::Core::Loop.new(clock: sequence_clock([0.0]))
    assert_raises(ArgumentError) { loop_runner.run(max_frames: -1) }
    assert_raises(ArgumentError) { loop_runner.run(max_frames: 1.5) }
  end

  def test_accumulates_fixed_steps_across_frames_and_computes_interpolation_alpha
    # fixed_dt = 0.1s; frame deltas: 0.04s (0 steps), 0.08s (1 step, 0.02s left), 0.23s (2 steps, 0.05s left)
    clock = sequence_clock([10.0, 10.04, 10.12, 10.35])
    loop_runner = Hayabusa::Core::Loop.new(fixed_dt: 0.1, max_delta: 1.0, max_fixed_steps: 5, clock: clock)

    fixed_calls = []
    update_calls = []
    alphas = []

    stats = loop_runner.run(
      max_frames: 3,
      fixed_update: ->(dt) { fixed_calls << dt },
      update: ->(dt) { update_calls << dt },
      draw: ->(alpha) { alphas << alpha }
    )

    assert_equal [0.1, 0.1, 0.1], fixed_calls
    assert_equal 3, update_calls.size
    assert_in_delta 0.04, update_calls[0], 1e-9
    assert_in_delta 0.08, update_calls[1], 1e-9
    assert_in_delta 0.23, update_calls[2], 1e-9

    assert_equal 3, alphas.size
    assert_in_delta 0.4, alphas[0], 1e-9
    assert_in_delta 0.2, alphas[1], 1e-9
    assert_in_delta 0.5, alphas[2], 1e-9

    assert_equal 3, stats[:frames]
    assert_equal 3, stats[:fixed_steps]
    assert_equal 0, stats[:overload_frames]
    assert_equal 0, stats[:discarded_ticks]
    assert_in_delta 0.35, stats[:elapsed_total], 1e-9
    assert_in_delta 0.23, stats[:last_dt], 1e-9
  end

  def test_clamps_spike_to_max_delta_and_negative_clock_delta_to_zero
    clock = sequence_clock([5.0, 4.5, 10.0])
    loop_runner = Hayabusa::Core::Loop.new(fixed_dt: 0.1, max_delta: 0.25, max_fixed_steps: 5, clock: clock)

    update_dts = []
    fixed_count = 0

    stats = loop_runner.run(
      max_frames: 2,
      fixed_update: ->(_dt) { fixed_count += 1 },
      update: ->(dt) { update_dts << dt }
    )

    assert_equal 2, update_dts.size
    assert_in_delta 0.0, update_dts[0], 1e-9
    assert_in_delta 0.25, update_dts[1], 1e-9
    assert_equal 2, fixed_count
    assert_in_delta 0.25, stats[:elapsed_total], 1e-9
    assert_in_delta 0.25, stats[:last_dt], 1e-9
  end

  def test_discards_excess_ticks_when_max_fixed_steps_is_exceeded
    # Frame 1: 0.45s elapsed with fixed_dt=0.1 and max_fixed_steps=2 -> 2 steps run, 0.25s left -> 2 ticks discarded, 0.05s remainder
    # Frame 2: 0.06s elapsed -> accumulator=0.11s -> 1 step runs, alpha=0.1
    clock = sequence_clock([0.0, 0.45, 0.51])
    loop_runner = Hayabusa::Core::Loop.new(fixed_dt: 0.1, max_delta: 0.5, max_fixed_steps: 2, clock: clock)

    alphas = []
    stats = loop_runner.run(
      max_frames: 2,
      draw: ->(alpha) { alphas << alpha }
    )

    assert_equal 2, stats[:frames]
    assert_equal 3, stats[:fixed_steps]
    assert_equal 1, stats[:overload_frames]
    assert_equal 2, stats[:discarded_ticks]
    assert_in_delta 0.5, alphas[0], 1e-9
    assert_in_delta 0.1, alphas[1], 1e-9
  end

  def test_stop_in_on_events_aborts_frame_before_update_and_draw
    clock = sequence_clock([0.0, 0.05, 0.10])
    loop_runner = Hayabusa::Core::Loop.new(fixed_dt: 0.02, clock: clock)
    events = []

    stats = loop_runner.run(
      on_events: ->(l) {
        events << :on_events
        l.stop! if events.count(:on_events) == 2
      },
      fixed_update: ->(_dt) { events << :fixed_update },
      update: ->(_dt) { events << :update },
      draw: ->(_alpha) { events << :draw }
    )

    assert_equal %i[on_events fixed_update fixed_update update draw on_events], events
    assert_equal 1, stats[:frames]
    assert_equal 2, stats[:fixed_steps]
    assert_in_delta 0.05, stats[:elapsed_total], 1e-9
    assert_in_delta 0.05, stats[:last_dt], 1e-9
    refute loop_runner.running?
  end

  def test_max_frames_zero_exits_immediately_and_returns_zeroed_stats
    clock = sequence_clock([])
    loop_runner = Hayabusa::Core::Loop.new(clock: clock)
    called = false

    stats = loop_runner.run(
      max_frames: 0,
      on_events: ->(_l) { called = true },
      fixed_update: ->(_dt) { called = true },
      update: ->(_dt) { called = true },
      draw: ->(_alpha) { called = true }
    )

    refute called
    refute loop_runner.running?
    assert_equal(
      {
        frames: 0,
        fixed_steps: 0,
        overload_frames: 0,
        discarded_ticks: 0,
        elapsed_total: 0.0,
        last_dt: 0.0
      },
      stats
    )
    assert stats.frozen?
  end

  def test_running_flag_resets_when_callback_raises_and_stats_reset_on_next_run
    clock = sequence_clock([0.0, 0.02, 1.0, 1.05])
    loop_runner = Hayabusa::Core::Loop.new(fixed_dt: 0.02, clock: clock)
    running_during_update = nil

    assert_raises(RuntimeError) do
      loop_runner.run(
        update: ->(_dt) {
          running_during_update = loop_runner.running?
          raise "boom"
        }
      )
    end

    assert running_during_update
    refute loop_runner.running?

    stats = loop_runner.run(max_frames: 1)
    assert_equal 1, stats[:frames]
    assert_equal 2, stats[:fixed_steps]
    assert_in_delta 0.05, stats[:elapsed_total], 1e-9
  end

  private

  def sequence_clock(samples)
    index = 0
    -> {
      value = samples.fetch(index) { raise "clock exhausted at index #{index}" }
      index += 1
      value
    }
  end
end
