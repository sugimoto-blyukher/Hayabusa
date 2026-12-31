# frozen_string_literal: true

require "optparse"

validation = false
max_frames = nil
width = 800
height = 600
resize_test = false
offscreen_test = false
mode_2d_only = false

options = OptionParser.new do |parser|
  parser.banner = "Usage: ruby examples/phase2_mixed.rb [options]"
  parser.on("--validation", "Enable VK_LAYER_KHRONOS_validation") { validation = true }
  parser.on("--frames N", Integer, "Stop after N frames") { |value| max_frames = value }
  parser.on("--width W", Integer, "Initial window width (default: 800)") { |value| width = value }
  parser.on("--height H", Integer, "Initial window height (default: 600)") { |value| height = value }
  parser.on("--resize-test", "Resize the window after frame 2 to verify swapchain/depth recreation") { resize_test = true }
  parser.on("--offscreen-test", "Render 3D into a 256x256 OffscreenRenderTarget and sample it zero-copy in 2D") { offscreen_test = true }
  parser.on("--2d-only", "Disable 3D/depth allocations and render only the 2D scene") { mode_2d_only = true }
end

begin
  options.parse!
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?
  raise OptionParser::InvalidArgument, "--frames must be >= 0" if max_frames && max_frames < 0
  raise OptionParser::InvalidArgument, "--width and --height must be > 0" if width <= 0 || height <= 0
rescue OptionParser::ParseError => error
  abort "#{error.message}\n#{options}"
end

def build_checker_pixels(size, cell_size)
  pixels = String.new(capacity: size * size * 4, encoding: Encoding::BINARY)
  size.times do |y|
    size.times do |x|
      even = (((x / cell_size) + (y / cell_size)) % 2).zero?
      pixels << (even ? "\xe8\x9b\x3c\xff" : "\x28\x4e\x8a\xff")
    end
  end
  pixels
end

def build_gradient_pixels(size)
  pixels = String.new(capacity: size * size * 4, encoding: Encoding::BINARY)
  denom = (size - 1).to_f
  size.times do |y|
    v = (y / denom * 255.0).round
    size.times do |x|
      u = (x / denom * 255.0).round
      pixels << [u, v, 220, 235].pack("C4")
    end
  end
  pixels
end

begin
  require_relative "../lib/hayabusa/core/loop"
  require_relative "../lib/hayabusa/platform/sdl_vulkan_window"
  require_relative "../lib/hayabusa/graphics/vulkan_context"
  require_relative "../lib/hayabusa/renderer/forward_renderer"
  require_relative "../lib/hayabusa/renderer/sprite"

  frames_drawn = 0
  draw_calls = 0
  resize_count = 0
  last_stats = {}
  selected_name = nil
  resized_once = false
  elapsed = 0.0
  enable_3d = !mode_2d_only
  use_offscreen = offscreen_test && enable_3d

  Hayabusa::Platform::SDLVulkanWindow.open(
    title: mode_2d_only ? "Hayabusa Phase 2 (2D Only)" : "Hayabusa Phase 2 Mixed 2D/3D",
    width: width,
    height: height,
    resizable: true
  ) do |window|
    Hayabusa::Graphics::VulkanContext.open(window, validation: validation) do |context|
      selected_name = context.selected_device.fetch(:name)
      renderer = Hayabusa::Renderer::ForwardRenderer.new(context, window, enable_3d: enable_3d)
      gradient_tex = nil
      checker_tex = nil
      cube_mesh = nil
      plane_mesh = nil
      offscreen_target = nil

      begin
        gradient_tex = renderer.create_texture(width: 64, height: 64, pixels: build_gradient_pixels(64))

        camera = nil
        ambient = nil
        directional = nil
        cube_material = nil
        plate_far_material = nil
        plate_near_material = nil

        if enable_3d
          checker_tex = renderer.create_texture(width: 64, height: 64, pixels: build_checker_pixels(64, 8))
          cube_mesh = renderer.create_mesh(Hayabusa::Renderer::MeshData.cube(size: 1.5))
          plane_mesh = renderer.create_mesh(Hayabusa::Renderer::MeshData.plane(width: 1.8, depth: 1.8))

          camera = Hayabusa::Renderer::Camera3D.new(
            position: Hayabusa::Math::Vector3.new(0.0, 1.4, 4.6),
            target: Hayabusa::Math::Vector3.new(0.0, 0.0, 0.0),
            aspect: width.to_f / height.to_f
          )
          ambient = Hayabusa::Renderer::AmbientLight.new(color: [0.22, 0.24, 0.3], intensity: 1.0)
          directional = Hayabusa::Renderer::DirectionalLight.new(
            direction: Hayabusa::Math::Vector3.new(0.6, 0.9, 0.7),
            color: [1.0, 0.96, 0.9],
            intensity: 1.1
          )
          cube_material = Hayabusa::Renderer::Material.new(
            shading: :diffuse,
            color: [1.0, 1.0, 1.0, 1.0],
            texture: checker_tex,
            blend_mode: :opaque
          )
          plate_far_material = Hayabusa::Renderer::Material.new(
            shading: :diffuse,
            color: [0.2, 0.85, 0.95, 0.45],
            blend_mode: :alpha
          )
          plate_near_material = Hayabusa::Renderer::Material.new(
            shading: :diffuse,
            color: [0.95, 0.35, 0.65, 0.45],
            blend_mode: :alpha
          )

          if use_offscreen
            offscreen_target = renderer.create_offscreen_target(width: 256, height: 256, with_depth: true)
          end
        end

        main_queue = Hayabusa::Renderer::RenderQueue.new
        offscreen_queue = Hayabusa::Renderer::RenderQueue.new

        populate_3d = lambda do |queue|
          cube_transform = Hayabusa::Math::Matrix4.rotation_y(elapsed * 0.9) *
            Hayabusa::Math::Matrix4.rotation_x(elapsed * 0.5)
          queue.submit_mesh(mesh: cube_mesh, transform: cube_transform, material: cube_material)

          plate_rot = Hayabusa::Math::Matrix4.rotation_x(Hayabusa::Math.deg_to_rad(90.0))
          far_transform = Hayabusa::Math::Matrix4.translation(-0.6, 0.1, -1.6) * plate_rot
          near_transform = Hayabusa::Math::Matrix4.translation(0.55, -0.1, 1.5) * plate_rot
          # Submit near before far to exercise back-to-front sorting in RenderQueue.
          queue.submit_mesh(mesh: plane_mesh, transform: near_transform, material: plate_near_material)
          queue.submit_mesh(mesh: plane_mesh, transform: far_transform, material: plate_far_material)
        end

        loop_runner = Hayabusa::Core::Loop.new
        stats = loop_runner.run(
          max_frames: max_frames,
          on_events: lambda do |runner|
            window.poll_events do |kind, _d1, _d2|
              case kind
              when :quit
                runner.stop!
              when :resized
                renderer.notify_resized
              when :minimized
                renderer.notify_minimized
              when :restored
                renderer.notify_restored
              end
            end
          end,
          update: lambda do |dt|
            elapsed += dt
          end,
          draw: lambda do |_alpha|
            if use_offscreen
              offscreen_queue.clear
              populate_3d.call(offscreen_queue)
              renderer.render_to_target(
                offscreen_target,
                offscreen_queue,
                camera: camera,
                ambient_light: ambient,
                directional_light: directional
              )
            end

            main_queue.clear
            populate_3d.call(main_queue) if enable_3d

            # Rotating gradient sprite + batched opaque-like sprites sharing the same texture.
            main_queue.submit_sprite(
              Hayabusa::Renderer::Sprite.new(
                texture: gradient_tex,
                x: 110.0,
                y: 110.0,
                z: 1.0,
                width: 80.0,
                height: 80.0,
                rotation: elapsed * 1.4,
                blend_mode: :alpha
              )
            )
            3.times do |i|
              main_queue.submit_sprite(
                Hayabusa::Renderer::Sprite.new(
                  texture: gradient_tex,
                  x: 80.0 + i * 56.0,
                  y: 230.0,
                  z: 2.0,
                  width: 44.0,
                  height: 44.0,
                  color: [1.0, 0.9 - i * 0.15, 0.8 + i * 0.05, 0.9],
                  blend_mode: :alpha
                )
              )
            end
            # Additive-blended sprite.
            main_queue.submit_sprite(
              Hayabusa::Renderer::Sprite.new(
                texture: gradient_tex,
                x: 145.0,
                y: 120.0,
                z: 3.0,
                width: 64.0,
                height: 64.0,
                color: [0.6, 0.8, 1.0, 0.7],
                blend_mode: :add
              )
            )

            # 2D primitives: rect, line, circle.
            main_queue.submit_rect(24.0, 290.0, 180.0, 18.0, color: [0.9, 0.55, 0.2, 0.85], z: 4.0)
            main_queue.submit_line(24.0, 326.0, 204.0, 344.0, color: [0.3, 0.95, 0.65, 1.0], thickness: 4.0, z: 4.0)
            main_queue.submit_circle(64.0, 385.0, 24.0, color: [0.95, 0.85, 0.25, 0.9], segments: 24, z: 4.0)

            # Zero-copy offscreen preview sampled directly as a 2D sprite.
            if use_offscreen
              preview_size = 180.0
              win_w, = window.pixel_size
              main_queue.submit_rect(
                win_w - preview_size - 20.0,
                16.0,
                preview_size + 8.0,
                preview_size + 8.0,
                color: [0.9, 0.95, 1.0, 0.75],
                z: 5.0
              )
              main_queue.submit_sprite(
                Hayabusa::Renderer::Sprite.new(
                  texture: offscreen_target,
                  x: win_w - preview_size * 0.5 - 16.0,
                  y: preview_size * 0.5 + 20.0,
                  z: 6.0,
                  width: preview_size,
                  height: preview_size,
                  blend_mode: :opaque
                )
              )
            end

            renderer.render_frame(
              main_queue,
              camera: camera,
              ambient_light: ambient,
              directional_light: directional
            )
            last_stats = renderer.stats
            draw_calls += 1
            if resize_test && !resized_once && draw_calls == 2
              window.resize(width + 160, height + 120)
              resized_once = true
            end
          end
        )
        frames_drawn = stats.fetch(:frames)
        resize_count = renderer.resize_count
      ensure
        begin
          context.device_wait_idle unless context.closed?
        rescue StandardError => error
          warn "Hayabusa Phase 2: device_wait_idle during cleanup failed: #{error.message}"
        end
        offscreen_target&.close
        plane_mesh&.close
        cube_mesh&.close
        checker_tex&.close
        gradient_tex&.close
        renderer&.close
      end
    end
  end

  puts "Frames: #{frames_drawn}, Resizes: #{resize_count}, " \
       "DrawCalls: #{last_stats[:draw_calls] || 0}, Triangles: #{last_stats[:triangles] || 0}, " \
       "GpuAllocatedBytes: #{last_stats[:gpu_allocated_bytes] || 0}, Device: #{selected_name}"
rescue LoadError, StandardError => error
  abort "Hayabusa Phase 2: #{error.message}"
end
