# frozen_string_literal: true

require_relative "../../platform/sdl_vulkan_window"
require_relative "../../renderer/forward_renderer"
require_relative "../../renderer/sprite"

TEXF_POINT = 1
TEXF_LINEAR = 2

module Window
  FILTERS = { TEXF_POINT => :nearest, TEXF_LINEAR => :linear }.freeze
  private_constant :FILTERS

  @width = 640
  @height = 480
  @caption = "DXRubyApplication"
  @fps = 60
  @ox = @oy = 0
  @closed = false
  @before_call = {}
  @after_call = {}
  @bgcolor = C_BLACK
  @min_filter = @mag_filter = TEXF_LINEAR
  @running_time = 0.0
  @real_fps = 0
  @load = 0.0

  class << self
    attr_reader :width, :height, :caption, :fps
    attr_reader :before_call, :after_call, :running_time, :real_fps, :min_filter, :mag_filter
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
      @window.title = title if created?
      @caption = title
    end

    def active?
      created? && @window.active?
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
      shutdown if created? && !@running
      nil
    end

    def create
      return if created?

      @window = Hayabusa::Platform::SDLVulkanWindow.new(
        title: @caption, width: @width, height: @height, resizable: true
      )
      @context = Hayabusa::Graphics::VulkanContext.new(@window, validation: ENV["HAYABUSA_VULKAN_VALIDATION"] == "1")
      @renderer = Hayabusa::Renderer::ForwardRenderer.new(
        @context, @window, enable_3d: false, clear_color: primitive_color(@bgcolor)
      )
      @queue = Hayabusa::Renderer::RenderQueue.new
      @commands = []
      @textures = {}
      @disposals = []
      @decided = 0
      @closed = false
      @started = @frame_start = @fps_start = monotonic_time
      @running_time = @load = 0.0
      @frame_count = @real_fps = 0
      Input.__send__(:attach_window, @window)
      nil
    rescue StandardError
      shutdown
      raise
    end

    def loop(close_cancel = false)
      raise "Window.loop is already running" if @running
      raise ArgumentError, "block required" unless block_given?

      create
      @running = true
      begin
        until @closed
          break if Input.update && !close_cancel

          yield
          update
          sync unless @closed
        end
      ensure
        @running = false
        shutdown
      end
      true
    end

    def update
      raise "Window.create is required" unless created?

      @after_call.values.each(&:call)
      return unless created?

      Sound.update_all
      present
      now = monotonic_time
      @load = @fps && @fps.positive? ? (now - @frame_start) * @fps : 0.0
      @frame_count += 1
      if now - @fps_start >= 1
        @real_fps = (@frame_count / (now - @fps_start)).round
        @fps_start = now
        @frame_count = 0
      end
      nil
    end

    def sync
      raise "Window.create is required" unless created?
      return if !@fps || @fps.zero?

      remaining = 1.0 / @fps - (monotonic_time - @frame_start)
      sleep(remaining) if remaining.positive?
      nil
    end

    def get_load
      @load
    end

    def resize(width, height)
      unless [width, height].all? { |value| value.is_a?(Integer) && value.positive? }
        raise ArgumentError, "width and height must be positive integers"
      end

      @window&.resize(width, height)
      @width, @height = width, height
      @renderer&.notify_resized
      nil
    end

    def bgcolor
      @bgcolor.dup
    end

    def bgcolor=(color)
      rgba = primitive_color(color)
      @renderer.clear_color = rgba if created?
      @bgcolor = color.dup
    end

    def min_filter=(value)
      raise ArgumentError, "unsupported filter" unless FILTERS.key?(value)
      @min_filter = value
    end

    def mag_filter=(value)
      raise ArgumentError, "unsupported filter" unless FILTERS.key?(value)
      @mag_filter = value
    end

    def decide
      raise "Window.create is required" unless created?
      @decided = @commands.length
      nil
    end

    def discard
      raise "Window.create is required" unless created?
      @commands.slice!(@decided..)
      nil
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
      raise "Window.create is required" unless created?

      cx = option[:center_x] || image.width / 2
      cy = option[:center_y] || image.height / 2
      sprite = Hayabusa::Renderer::Sprite.new(
        texture: image, x: x + cx, y: y + cy,
        center_x: cx, center_y: cy, rotation: option.fetch(:angle, 0) * Math::PI / 180,
        scale_x: option.fetch(:scale_x, 1), scale_y: option.fetch(:scale_y, 1),
        **draw_style(option)
      )
      @commands << lambda do
        sprite.texture, region = texture_for(image)
        sprite.uv = region if region
        @queue.submit_sprite(sprite)
      end
      nil
    end

    def draw_morph(x1, y1, x2, y2, x3, y3, x4, y4, image, option = {})
      raise "Window.create is required" unless created?

      columns = option.fetch(:dividex, 1)
      rows = option.fetch(:dividey, 1)
      unless [columns, rows].all? { |n| n.is_a?(Integer) && n.positive? }
        raise ArgumentError, "subdivision counts must be positive integers"
      end

      corners = [[x1, y1], [x2, y2], [x3, y3], [x4, y4]].map { |xy| Hayabusa::Math::Vector2.new(*xy) }
      style = draw_style(option)
      @commands << lambda do
        texture, region = texture_for(image)
        upper = morph_row(corners, columns, 0.0)
        rows.times do |row|
          v0 = row.fdiv(rows)
          v1 = (row + 1).fdiv(rows)
          lower = morph_row(corners, columns, v1)
          columns.times do |col|
            u0 = col.fdiv(columns)
            u1 = (col + 1).fdiv(columns)
            uv = [u0, v0, u1, v1]
            if region
              left, top, right, bottom = region
              uv = [left + u0 * (right - left), top + v0 * (bottom - top),
                    left + u1 * (right - left), top + v1 * (bottom - top)]
            end
            @queue.submit_quad(*upper[col], *upper[col + 1], *lower[col + 1], *lower[col],
                               texture: texture, uv: uv, **style)
          end
          upper = lower
        end
      end
      nil
    end

    def draw_tile(base_x, base_y, map, image_array, start_x, start_y, size_x, size_y, z = 0)
      tiles = image_array.flatten
      raise ArgumentError, "empty tile map" if map.empty? || map.first.empty? || tiles.empty?

      tile_width = tiles.first.width
      tile_height = tiles.first.height
      first_column, offset_x = (start_x || 0).divmod(tile_width)
      first_row, offset_y = (start_y || 0).divmod(tile_height)
      columns = size_x || (@width + tile_width - 1) / tile_width
      rows = size_y || (@height + tile_height - 1) / tile_height
      columns += 1 unless offset_x.zero?
      rows += 1 unless offset_y.zero?
      rows.times do |dy|
        row = map[(first_row + dy) % map.length]
        columns.times do |dx|
          tile = tiles.fetch(row[(first_column + dx) % row.length])
          draw((base_x || 0) + dx * tile_width - offset_x, (base_y || 0) + dy * tile_height - offset_y, tile, z)
        end
      end
      nil
    end

    def draw_pixel(x, y, color, z = 0)
      draw_box_fill(x, y, x, y, color, z)
    end

    def draw_line(x1, y1, x2, y2, color, z = 0)
      return draw_box_fill(x1, y1, x2, y2, color, z) if x1 == x2 || y1 == y2

      raise "Window.create is required" unless created?
      rgba = primitive_color(color)
      length = Math.hypot(x2 - x1, y2 - y1)
      dx = (x2 - x1) / (2 * length)
      dy = (y2 - y1) / (2 * length)
      @commands << lambda do
        @queue.submit_line(x1 + 0.5 - dx, y1 + 0.5 - dy, x2 + 0.5 + dx, y2 + 0.5 + dy, color: rgba, z: z)
      end
      nil
    end

    def draw_box(x1, y1, x2, y2, color, z = 0)
      left, right = [x1, x2].minmax
      top, bottom = [y1, y2].minmax
      draw_box_fill(left, top, right, top, color, z)
      draw_box_fill(left, bottom, right, bottom, color, z) if bottom > top
      if bottom - top > 1
        draw_box_fill(left, top + 1, left, bottom - 1, color, z)
        draw_box_fill(right, top + 1, right, bottom - 1, color, z) if right > left
      end
      nil
    end

    def draw_box_fill(x1, y1, x2, y2, color, z = 0)
      raise "Window.create is required" unless created?
      rgba = primitive_color(color)
      left, right = [x1, x2].minmax
      top, bottom = [y1, y2].minmax
      @commands << lambda do
        @queue.submit_rect(left, top, right - left + 1, bottom - top + 1, color: rgba, z: z)
      end
      nil
    end

    def draw_circle(x, y, r, color, z = 0)
      submit_circle(x, y, r, color, z, 1)
    end

    def draw_circle_fill(x, y, r, color, z = 0)
      submit_circle(x, y, r, color, z, nil)
    end

    private

    def draw_style(option)
      blend = option.fetch(:blend, :alpha)
      rgb = option.fetch(:color, C_WHITE).last(3)
      color = [*rgb, option.fetch(:alpha, 255)].map { |component| component / 255.0 }
      { color: color, z: option.fetch(:z, 0), blend_mode: blend == :none ? :opaque : blend,
        sampler_key: { min_filter: FILTERS.fetch(@min_filter), mag_filter: FILTERS.fetch(@mag_filter) } }
    end

    def morph_row(corners, columns, v)
      left = corners[0].lerp(corners[3], v)
      right = corners[1].lerp(corners[2], v)
      Array.new(columns + 1) { |i| left.lerp(right, i.fdiv(columns)).to_a }
    end

    def primitive_color(color)
      unless color.is_a?(Array) && [3, 4].include?(color.length)
        raise ArgumentError, "expected RGB or ARGB color"
      end

      color.last(3).map { |channel| channel / 255.0 } << 1.0
    end

    def submit_circle(x, y, radius, color, z, stroke)
      raise "Window.create is required" unless created?
      raise ArgumentError, "negative radius" if radius.negative?
      return draw_pixel(x, y, color, z) if radius.zero?

      rgba = primitive_color(color)
      segments = (radius * 2).clamp(24, 256)
      @commands << lambda do
        @queue.submit_circle(x + 0.5, y + 0.5, radius + 0.5, color: rgba, z: z,
                             segments: segments, stroke_width: stroke)
      end
      nil
    end

    def monotonic_time
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def update_input
      raise "Window.create is required" unless created?

      @frame_start = monotonic_time
      @running_time = (@frame_start - @started) * 1000
      Input.__send__(:begin_frame)
      @window.poll_events do |kind, *data|
        Input.__send__(:handle_event, kind, *data)
        case kind
        when :resized
          @width, @height = data if data.all?(&:positive?)
          @renderer.notify_resized
        when :minimized then @renderer.notify_minimized
        when :restored then @renderer.notify_restored
        end
      end
      Input.__send__(:poll_gamepads)
      @before_call.values.each(&:call)
      Input.requested_close?
    end

    def schedule_disposal(image)
      raise "Window.create is required" unless created?

      @disposals << image
      nil
    end

    def texture_for(image)
      source, region = image.__send__(:texture_region)
      unless @used.key?(source)
        @textures[source] = source.__send__(:upload_texture, @renderer, @textures[source])
        @used[source] = true
      end
      [@textures[source].first, region]
    end

    def present
      @queue.clear
      @used = {}
      @commands.each(&:call)
      @commands.clear
      @decided = 0
      result = @renderer.render_frame(@queue, ox: @ox, oy: @oy)
      dispose_images
      @textures.delete_if do |image, (texture, _)|
        next false if @used.key?(image) && !image.disposed?

        @renderer.defer_release_after_last_submit(&texture.method(:close))
        true
      end
      # A skipped frame never acquires a slot, so it bypasses the usual reap.
      @renderer.reap_deferred if result == :skipped
    end

    def dispose_images
      images = @disposals
      @disposals = []
      first_error = nil
      images&.each do |image|
        image.dispose
      rescue StandardError => error
        first_error ||= error
      end
      raise first_error if first_error
    end

    def shutdown
      # Keep the device and the SDL window alive until all dependent resources are released.
      first_error = nil
      release = lambda do |&operation|
        operation.call
      rescue StandardError => error
        first_error ||= error
      end
      release.call { dispose_images }
      @textures&.each_value do |texture, _|
        release.call { @renderer.defer_release_after_last_submit(&texture.method(:close)) }
      end
      release.call { @renderer&.close }
      release.call { Sound.close_audio }
      release.call { Input.__send__(:reset) }
      release.call { @context&.close }
      release.call { @window&.close }
      raise first_error if first_error && $!.nil?
    ensure
      @renderer = @queue = @commands = @textures = @disposals = @used = nil
      @context = @window = nil
      @closed = true
    end
  end
end
