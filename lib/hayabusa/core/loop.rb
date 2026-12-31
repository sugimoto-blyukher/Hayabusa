# frozen_string_literal: true

module Hayabusa
  module Core
    # Fixed-timestep game loop with interpolation alpha and spiral-of-death clamping.
    class Loop
      DEFAULT_FIXED_DT = 1.0 / 60.0
      DEFAULT_MAX_DELTA = 0.25
      DEFAULT_MAX_FIXED_STEPS = 5
      DEFAULT_CLOCK = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }

      attr_reader :fixed_dt, :max_delta, :max_fixed_steps

      def initialize(
        fixed_dt: DEFAULT_FIXED_DT,
        max_delta: DEFAULT_MAX_DELTA,
        max_fixed_steps: DEFAULT_MAX_FIXED_STEPS,
        clock: nil
      )
        @fixed_dt = validate_positive_number(fixed_dt, "fixed_dt")
        @max_delta = validate_positive_number(max_delta, "max_delta")
        @max_fixed_steps = validate_integer_at_least(max_fixed_steps, 1, "max_fixed_steps")
        if !clock.nil? && !clock.respond_to?(:call)
          raise ArgumentError, "clock must respond to #call"
        end

        @clock = clock || DEFAULT_CLOCK
        @running = false
        reset_stats
      end

      def running?
        @running
      end

      def stop!
        @running = false
      end

      def stats
        {
          frames: @frames,
          fixed_steps: @fixed_steps,
          overload_frames: @overload_frames,
          discarded_ticks: @discarded_ticks,
          elapsed_total: @elapsed_total,
          last_dt: @last_dt
        }.freeze
      end

      def run(max_frames: nil, on_events: nil, fixed_update: nil, update: nil, draw: nil)
        raise "Loop is already running" if @running
        unless max_frames.nil?
          max_frames = validate_integer_at_least(max_frames, 0, "max_frames")
        end

        reset_stats
        return stats if max_frames == 0

        accumulator = 0.0
        @running = true
        begin
          previous_time = @clock.call

          while @running
            now = @clock.call
            elapsed = clamp_elapsed(now - previous_time)
            previous_time = now

            on_events&.call(self)
            # Stop immediately on quit/stop events so no update or draw runs for a cancelled frame.
            break unless @running

            accumulator += elapsed
            steps = 0
            while accumulator >= @fixed_dt && steps < @max_fixed_steps && @running
              fixed_update&.call(@fixed_dt)
              accumulator -= @fixed_dt
              steps += 1
              @fixed_steps += 1
            end
            break unless @running

            # Prevent spiral of death on slow frames by discarding excess whole fixed ticks.
            if steps == @max_fixed_steps && accumulator >= @fixed_dt
              excess_ticks = (accumulator / @fixed_dt).floor
              accumulator -= excess_ticks * @fixed_dt
              accumulator = 0.0 if accumulator < 0.0
              @overload_frames += 1
              @discarded_ticks += excess_ticks
            end

            update&.call(elapsed)
            break unless @running

            alpha = accumulator / @fixed_dt
            draw&.call(alpha)

            @frames += 1
            @elapsed_total += elapsed
            @last_dt = elapsed

            break if max_frames && @frames >= max_frames
          end
        ensure
          @running = false
        end

        stats
      end

      private

      def reset_stats
        @frames = 0
        @fixed_steps = 0
        @overload_frames = 0
        @discarded_ticks = 0
        @elapsed_total = 0.0
        @last_dt = 0.0
      end

      def clamp_elapsed(delta)
        elapsed = delta.to_f
        return 0.0 unless elapsed.finite? && elapsed > 0.0
        return @max_delta if elapsed > @max_delta

        elapsed
      end

      def validate_positive_number(value, name)
        unless value.is_a?(Numeric) && value.finite? && value > 0
          raise ArgumentError, "#{name} must be a finite number > 0"
        end

        converted = value.to_f
        raise ArgumentError, "#{name} must be > 0" unless converted > 0.0

        converted
      end

      def validate_integer_at_least(value, minimum, name)
        unless value.is_a?(Integer) && value >= minimum
          raise ArgumentError, "#{name} must be an Integer >= #{minimum}"
        end

        value
      end
    end
  end
end
