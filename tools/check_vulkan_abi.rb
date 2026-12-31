# frozen_string_literal: true

require_relative "../lib/hayabusa/graphics/vulkan_probe"
require "open3"
require "tmpdir"

checks = {
  Hayabusa::Graphics::VulkanApplicationInfo => {
    size: 48,
    offsets: { sType: 0, pNext: 8, pApplicationName: 16, applicationVersion: 24, pEngineName: 32, engineVersion: 40, apiVersion: 44 }
  },
  Hayabusa::Graphics::VulkanInstanceCreateInfo => {
    size: 64,
    offsets: { sType: 0, pNext: 8, flags: 16, pApplicationInfo: 24, enabledLayerCount: 32, ppEnabledLayerNames: 40, enabledExtensionCount: 48, ppEnabledExtensionNames: 56 }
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

headers_root = ENV["VULKAN_HEADERS"]
if headers_root
  Dir.mktmpdir("hayabusa-vulkan-abi-") do |directory|
    executable = File.join(directory, "vulkan_abi_probe")
    source = File.expand_path("vulkan_abi_probe.c", __dir__)
    header = File.join(headers_root, "include")
    _stdout, stderr, status = Open3.capture3("cc", "-I#{header}", source, "-o", executable)
    abort "C ABI probe compilation failed\n#{stderr}" unless status.success?

    output, stderr, status = Open3.capture3(executable)
    abort "C ABI probe failed\n#{stderr}" unless status.success?

    expected = {
      "application_info" => [48, 0, 8, 16, 24, 32, 40, 44],
      "instance_create_info" => [64, 0, 8, 16, 24, 32, 40, 48, 56],
      "physical_device_properties" => [824, 0, 20],
      "queue_family_properties" => [24, 0, 4]
    }
    seen = []
    output.each_line do |line|
      name, *values = line.split
      actual = values.map(&:to_i)
      abort "#{name} C ABI differs from the expected Vulkan 1.4.309 x86-64 layout: #{actual.inspect}" unless actual == expected.fetch(name)
      seen << name
    end
    abort "C ABI probe omitted #{(expected.keys - seen).join(', ')}" unless seen.sort == expected.keys.sort
  end
  puts "Vulkan-Headers C layouts match the FFI layouts and opaque buffer accesses"
else
  puts "Set VULKAN_HEADERS to compare against the pinned C headers"
end
