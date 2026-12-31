# frozen_string_literal: true

module Hayabusa
  module Audio
    class PlaybackHandle
      attr_reader :bus, :volume, :frequency_ratio

      def initialize(engine:, bus:, volume: 1.0, loop: false, frequency_ratio: 1.0)
        @engine = engine
        @bus = bus
        @volume = volume.to_f
        @loop = !!loop
        @frequency_ratio = frequency_ratio.to_f
        @state = :playing
      end

      def playing?
        @state == :playing
      end

      def paused?
        @state == :paused
      end

      def stopped?
        @state == :stopped
      end

      def loop?
        @loop
      end

      def volume=(value)
        @volume = @engine.set_track_volume(self, value)
      end

      def frequency_ratio=(value)
        @frequency_ratio = @engine.set_track_frequency_ratio(self, value)
      end

      def pause
        @engine.pause(self)
      end

      def resume
        @engine.resume(self)
      end

      def stop
        @engine.stop(self)
      end

      def mark_playing!
        @state = :playing
      end

      def mark_paused!
        @state = :paused
      end

      def mark_stopped!
        @state = :stopped
      end
    end
  end
end
