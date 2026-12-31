# frozen_string_literal: true

require "optparse"

validation = false
max_frames = nil
width = 640
height = 480
resize_test = false

options = OptionParser.new do |parser|
  parser.banner = "Usage: ruby examples/phase1_triangle.rb [options]"
  parser.on("--validation", "Enable VK_LAYER_KHRONOS_validation") { validation = true }
  parser.on("--frames N", Integer, "Stop after N frames") { |value| max_frames = value }
  parser.on("--width W", Integer, "Initial window width (default: 640)") { |value| width = value }
  parser.on("--height H", Integer, "Initial window height (default: 480)") { |value| height = value }
  parser.on("--resize-test", "Resize the window after frame 2 to verify swapchain recreation") { resize_test = true }
end

begin
  options.parse!
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?
  raise OptionParser::InvalidArgument, "--frames must be >= 0" if max_frames && max_frames < 0
  raise OptionParser::InvalidArgument, "--width and --height must be > 0" if width <= 0 || height <= 0
rescue OptionParser::ParseError => error
  abort "#{error.message}\n#{options}"
end

begin
  require_relative "../lib/hayabusa/core/loop"
  require_relative "../lib/hayabusa/platform/sdl_vulkan_window"
  require_relative "../lib/hayabusa/graphics/vulkan_context"
  require_relative "../lib/hayabusa/graphics/triangle_renderer"

  frames_drawn = 0
  draw_calls = 0
  resize_count = 0
  selected_name = nil
  resized_once = false

  Hayabusa::Platform::SDLVulkanWindow.open(
    title: "Hayabusa Phase 1 Triangle",
    width: width,
    height: height,
    resizable: true
  ) do |window|
    Hayabusa::Graphics::VulkanContext.open(window, validation: validation) do |context|
      selected_name = context.selected_device.fetch(:name)
      renderer = Hayabusa::Graphics::TriangleRenderer.new(context, window)
      begin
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
          draw: lambda do |_alpha|
            renderer.draw_frame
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
        renderer.close
      end
    end
  end

  puts "Frames: #{frames_drawn}, Resizes: #{resize_count}, Device: #{selected_name}"
rescue LoadError, StandardError => error
  abort "Hayabusa Phase 1: #{error.message}"
end
