# frozen_string_literal: true

require "optparse"

validation = false
options = OptionParser.new do |parser|
  parser.banner = "Usage: ruby examples/phase0_probe.rb [--validation]"
  parser.on("--validation", "Enable VK_LAYER_KHRONOS_validation") { validation = true }
end

begin
  options.parse!
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?
rescue OptionParser::ParseError => error
  abort "#{error.message}\n#{options}"
end

begin
  require_relative "../lib/hayabusa/platform/sdl_vulkan_window"
  require_relative "../lib/hayabusa/graphics/vulkan_probe"

  info = Hayabusa::Platform::SDLVulkanWindow.open(title: "Hayabusa Phase 0", width: 640, height: 480) do |window|
    Hayabusa::Graphics::VulkanProbe.run(window, validation: validation)
  end

  puts "Vulkan loader #{info.fetch(:loader_version)}, instance #{info.fetch(:instance_version)}"
  puts "Validation #{info.fetch(:validation_enabled) ? 'enabled' : 'disabled'}"
  info.fetch(:physical_devices).each do |device|
    graphics = device.fetch(:graphics_queue_family) || "none"
    present = device.fetch(:present_queue_family) || "none"
    puts "#{device.fetch(:name)} (type #{device.fetch(:device_type_name)}, Vulkan #{device.fetch(:api_version)}, graphics queue #{graphics}, present queue #{present}, swapchain #{device.fetch(:swapchain_supported)}, timeline_semaphore #{device.fetch(:timeline_semaphore)}, descriptor_indexing #{device.fetch(:descriptor_indexing)}, supported #{device.fetch(:supported)})"
  end
  selected = info.fetch(:selected_device)
  puts "Selected device: #{selected.fetch(:name)} (type #{selected.fetch(:device_type_name)}, graphics queue #{selected.fetch(:graphics_queue_family)}, present queue #{selected.fetch(:present_queue_family)}, logical device #{selected.fetch(:logical_device_created) ? 'created' : 'not created'})"
rescue LoadError, StandardError => error
  abort "Hayabusa Phase 0: #{error.message}"
end
