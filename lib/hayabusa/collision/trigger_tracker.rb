# frozen_string_literal: true

module Hayabusa
  module Collision
    class TriggerTracker
      Event = Struct.new(:type, :a, :b, keyword_init: true)

      attr_reader :broad_phase

      def initialize(broad_phase: NaiveBroadPhase.new, include_boundary: true)
        @broad_phase = broad_phase
        @include_boundary = include_boundary
        @active_pairs = {}
      end

      def step(entries)
        @broad_phase.update(entries)

        current_pairs = {}
        @broad_phase.candidate_pairs.each do |a, b|
          next unless NarrowPhase.intersects?(a.shape, b.shape, include_boundary: @include_boundary)

          key = pair_key(a.id, b.id)
          current_pairs[key] = [a, b]
        end

        events = []

        current_pairs.each do |key, (a, b)|
          type = @active_pairs.key?(key) ? :stay : :enter
          events << Event.new(type: type, a: a, b: b)
        end

        # Emit :exit for pairs that separated or whose entities were removed/disabled.
        @active_pairs.each do |key, (a, b)|
          next if current_pairs.key?(key)

          events << Event.new(type: :exit, a: a, b: b)
        end

        @active_pairs = current_pairs
        events
      end

      def active_pairs
        @active_pairs.keys
      end

      def clear
        @active_pairs.clear
      end

      private

      def pair_key(id_a, id_b)
        cmp = id_a <=> id_b
        raise ArgumentError, "incomparable collider IDs: #{id_a.inspect} and #{id_b.inspect}" if cmp.nil?

        cmp <= 0 ? [id_a, id_b] : [id_b, id_a]
      end
    end
  end
end
