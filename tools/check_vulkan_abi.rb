# frozen_string_literal: true

require_relative "../lib/hayabusa/graphics/vulkan_probe"

checks = {
  Hayabusa::Graphics::VulkanProbe::ApplicationInfo => {
    size: 48,
    offsets: { s_type: 0, next: 8, application_name: 16, application_version: 24, engine_name: 32, engine_version: 40, api_version: 44 }
  },
  Hayabusa::Graphics::VulkanProbe::InstanceCreateInfo => {
    size: 64,
    offsets: { s_type: 0, next: 8, flags: 16, application_info: 24, layer_count: 32, layer_names: 40, extension_count: 48, extension_names: 56 }
  }
}

checks.each do |struct, expected|
  abort "#{struct} size is #{struct.size}, expected #{expected[:size]}" unless struct.size == expected[:size]

  expected[:offsets].each do |field, offset|
    actual = struct.offset_of(field)
    abort "#{struct}.#{field} offset is #{actual}, expected #{offset}" unless actual == offset
  end
end

puts "Vulkan 64-bit FFI structure layout matches the expected ABI"
