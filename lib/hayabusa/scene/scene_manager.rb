# frozen_string_literal: true

module Hayabusa
  module Scene
    # Stack-based scene manager that defers push/pop/replace transitions to apply_pending!.
    class SceneManager
      def initialize
        @stack = []
        @pending = []
      end

      def push(scene)
        raise ArgumentError, "scene must not be nil" if scene.nil?

        @pending << [:push, scene]
        self
      end

      def pop
        @pending << [:pop]
        self
      end

      def replace(scene)
        raise ArgumentError, "scene must not be nil" if scene.nil?

        @pending << [:replace, scene]
        self
      end

      def apply_pending!
        return if @pending.empty?

        transitions = @pending
        @pending = []

        transitions.each do |action, scene|
          case action
          when :push
            current&.pause
            @stack.push(scene)
            scene.enter(self)
          when :pop
            next if @stack.empty?

            old = @stack.pop
            teardown_scene(old)
            current&.resume
          when :replace
            old = @stack.pop
            teardown_scene(old) if old
            @stack.push(scene)
            scene.enter(self)
          end
        end
        nil
      end

      def fixed_update(dt)
        current&.fixed_update(dt)
      end

      def update(dt)
        current&.update(dt)
      end

      def draw(render_queue)
        return if @stack.empty?

        visible = []
        (@stack.length - 1).downto(0) do |idx|
          scene = @stack[idx]
          visible << scene
          break unless scene.draw_below
        end

        visible.reverse_each { |scene| scene.draw(render_queue) }
        nil
      end

      def shutdown
        @pending.clear
        first_error = nil
        while (scene = @stack.pop)
          begin
            teardown_scene(scene)
          rescue StandardError => error
            first_error ||= error
          end
        end
        raise first_error if first_error

        nil
      end

      def current
        @stack.last
      end

      def depth
        @stack.length
      end

      def empty?
        @stack.empty?
      end

      def pending_count
        @pending.length
      end

      private

      def teardown_scene(scene)
        first_error = nil
        begin
          scene.exit
        rescue StandardError => error
          first_error ||= error
        end
        begin
          scene.release_tracked_resources!
        rescue StandardError => error
          first_error ||= error
        end
        raise first_error if first_error
      end
    end
  end
end
