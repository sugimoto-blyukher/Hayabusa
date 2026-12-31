# frozen_string_literal: true

require_relative "../../platform/sdl_vulkan_window"
require_relative "../../renderer/forward_renderer"
require_relative "../../renderer/sprite"

module Input
  def self.requested_close?
    Window.__send__(:close_requested?)
  end
end

module Window
  @width = 640
  @height = 480
  @caption = "DXRubyApplication"
  @fps = 60
  @ox = @oy = 0
  @closed = false

  class << self
    attr_reader :width, :height, :caption, :fps
    attr_accessor :ox, :oy

    def width=(value)
      raise "window already created" if created?
      @width = value
    end

    def height=(value)
      raise "window already created" if created?
      @height = value
    end

    def caption=(title)
      raise "window already created" if created?
      @caption = title
    end

    def fps=(value)
      unless value.nil? || (value.is_a?(Integer) && value >= 0)
        raise ArgumentError, "fps must be a non-negative integer or nil"
      end
      @fps = value
    end

    def created?
      !@renderer.nil?
    end

    def closed?
      @closed
    end

    def close
      @closed = true
    end

    def loop(close_cancel = false)
      raise "Window.loop is already running" if created?
      raise ArgumentError, "block required" unless block_given?

      Hayabusa::Platform::SDLVulkanWindow.open(title: @caption, width: @width, height: @height) do |window|
        Hayabusa::Graphics::VulkanContext.open(window, validation: ENV["HAYABUSA_VULKAN_VALIDATION"] == "1") do |context|
          @renderer = Hayabusa::Renderer::ForwardRenderer.new(
            context, window, enable_3d: false, clear_color: [0, 0, 0, 1]
          )
          begin
            @closed = false
            run_frames(window, close_cancel) { yield }
          ensure
            shutdown
          end
        end
      end
      true
    end

    def draw(x, y, image, z = 0)
      draw_ex(x, y, image, z: z)
    end

    def draw_scale(x, y, image, scale_x, scale_y, center_x = nil, center_y = nil, z = 0)
      draw_ex(x, y, image, scale_x: scale_x, scale_y: scale_y, center_x: center_x, center_y: center_y, z: z)
    end

    def draw_rot(x, y, image, angle, center_x = nil, center_y = nil, z = 0)
      draw_ex(x, y, image, angle: angle, center_x: center_x, center_y: center_y, z: z)
    end

    def draw_alpha(x, y, image, alpha, z = 0)
      draw_ex(x, y, image, alpha: alpha, z: z)
    end

    def draw_add(x, y, image, z = 0)
      draw_ex(x, y, image, blend: :add, z: z)
    end

    def draw_sub(x, y, image, z = 0)
      draw_ex(x, y, image, blend: :sub, z: z)
    end

    def draw_ex(x, y, image, option = {})
      raise "Window.loop is required" unless created?

      cx = option[:center_x] || image.width / 2
      cy = option[:center_y] || image.height / 2
      blend = option.fetch(:blend, :alpha)
      rgb = option.fetch(:color, C_WHITE).last(3)
      color = [*rgb, option.fetch(:alpha, 255)].map { |component| component / 255.0 }
      @sprites << Hayabusa::Renderer::Sprite.new(
        texture: image, x: x + cx, y: y + cy, z: option.fetch(:z, 0),
        center_x: cx, center_y: cy, rotation: option.fetch(:angle, 0) * Math::PI / 180,
        scale_x: option.fetch(:scale_x, 1), scale_y: option.fetch(:scale_y, 1),
        color: color, blend_mode: blend == :none ? :opaque : blend
      )
      nil
    end

    private

    def run_frames(window, close_cancel)
      @queue = Hayabusa::Renderer::RenderQueue.new
      @sprites = []
      @textures = {}
      @disposals = []
      until @closed
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        poll_events(window)
        break if @close_requested && !close_cancel

        yield
        present
        next if @closed || !@fps || @fps.zero?

        remaining = 1.0 / @fps - (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
        sleep(remaining) if remaining.positive?
      end
    end

    def close_requested?
      !!@close_requested
    end

    def poll_events(window)
      @close_requested = false
      window.poll_events do |kind|
        case kind
        when :quit then @close_requested = true
        when :resized then @renderer.notify_resized
        when :minimized then @renderer.notify_minimized
        when :restored then @renderer.notify_restored
        end
      end
    end

    def schedule_disposal(image)
      raise "Window.loop is required" unless created?

      @disposals << image
      nil
    end

    def present
      @queue.clear
      used = {}
      @sprites.each do |sprite|
        image = sprite.texture
        unless used.key?(image)
          @textures[image] = image.__send__(:upload_texture, @renderer, @textures[image])
          used[image] = true
        end
        sprite.texture = @textures[image].first
        @queue.submit_sprite(sprite)
      end
      @sprites.clear
      result = @renderer.render_frame(@queue, ox: @ox, oy: @oy)
      @disposals.each(&:dispose)
      @disposals.clear
      @textures.delete_if do |image, (texture, _)|
        next false if used.key?(image) && !image.disposed?

        @renderer.defer_release_after_last_submit(&texture.method(:close))
        true
      end
      # A skipped frame never acquires a slot, so it bypasses the usual reap.
      @renderer.reap_deferred if result == :skipped
    end

    def shutdown
      @disposals.each(&:dispose)
      @textures.each_value do |texture, _|
        @renderer.defer_release_after_last_submit(&texture.method(:close))
      end
      @renderer.close
    ensure
      @renderer = @queue = @sprites = @textures = @disposals = nil
      @closed = true
      @close_requested = false
    end
  end
end
