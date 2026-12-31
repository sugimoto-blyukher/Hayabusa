# frozen_string_literal: true

require_relative "../bindings/vulkan/generated_structs"
require_relative "../lib/hayabusa/graphics/vulkan_probe"
require "open3"
require "rbconfig"
require "tmpdir"

STRUCT_CHECKS = {
  "application_info" => {
    struct: Hayabusa::Graphics::VulkanApplicationInfo,
    size: 48,
    offsets: {
      sType: 0,
      pNext: 8,
      pApplicationName: 16,
      applicationVersion: 24,
      pEngineName: 32,
      engineVersion: 40,
      apiVersion: 44
    }
  },
  "instance_create_info" => {
    struct: Hayabusa::Graphics::VulkanInstanceCreateInfo,
    size: 64,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      pApplicationInfo: 24,
      enabledLayerCount: 32,
      ppEnabledLayerNames: 40,
      enabledExtensionCount: 48,
      ppEnabledExtensionNames: 56
    }
  },
  "extension_properties" => {
    struct: Hayabusa::Graphics::VulkanExtensionProperties,
    size: 260,
    offsets: {
      extensionName: 0,
      specVersion: 256
    }
  },
  "physical_device_features" => {
    struct: Hayabusa::Graphics::VulkanPhysicalDeviceFeatures,
    size: 220,
    offsets: {
      robustBufferAccess: 0,
      geometryShader: 16,
      samplerAnisotropy: 76,
      inheritedQueries: 216
    }
  },
  "physical_device_features_2" => {
    struct: Hayabusa::Graphics::VulkanPhysicalDeviceFeatures2,
    size: 240,
    offsets: {
      sType: 0,
      pNext: 8,
      features: 16
    }
  },
  "physical_device_vulkan_1_2_features" => {
    struct: Hayabusa::Graphics::VulkanPhysicalDeviceVulkan12Features,
    size: 208,
    offsets: {
      sType: 0,
      pNext: 8,
      samplerMirrorClampToEdge: 16,
      descriptorIndexing: 52,
      timelineSemaphore: 164,
      subgroupBroadcastDynamicId: 200
    }
  },
  "device_queue_create_info" => {
    struct: Hayabusa::Graphics::VulkanDeviceQueueCreateInfo,
    size: 40,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      queueFamilyIndex: 20,
      queueCount: 24,
      pQueuePriorities: 32
    }
  },
  "device_create_info" => {
    struct: Hayabusa::Graphics::VulkanDeviceCreateInfo,
    size: 72,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      queueCreateInfoCount: 20,
      pQueueCreateInfos: 24,
      enabledLayerCount: 32,
      ppEnabledLayerNames: 40,
      enabledExtensionCount: 48,
      ppEnabledExtensionNames: 56,
      pEnabledFeatures: 64
    }
  }
}.freeze

OPAQUE_CHECKS = {
  "physical_device_properties" => [
    Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_SIZE,
    Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_API_VERSION_OFFSET,
    Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_TYPE_OFFSET,
    Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_TYPE_SIZE,
    Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_NAME_OFFSET
  ],
  "queue_family_properties" => [
    Hayabusa::Graphics::VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_SIZE,
    Hayabusa::Graphics::VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_QUEUE_FLAGS_OFFSET,
    Hayabusa::Graphics::VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_QUEUE_COUNT_OFFSET
  ],
  "surface_khr" => [FFI.type_size(:uint64)]
}.freeze

CONSTANT_CHECKS = {
  "VK_SUCCESS" => Hayabusa::Graphics::VulkanProbe::VK_SUCCESS,
  "VK_INCOMPLETE" => Hayabusa::Graphics::VulkanProbe::VK_INCOMPLETE,
  "VK_ERROR_LAYER_NOT_PRESENT" => Hayabusa::Graphics::VulkanProbe::VK_ERROR_LAYER_NOT_PRESENT,
  "VK_STRUCTURE_TYPE_APPLICATION_INFO" => Hayabusa::Graphics::VulkanProbe::VK_STRUCTURE_TYPE_APPLICATION_INFO,
  "VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO" => Hayabusa::Graphics::VulkanProbe::VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
  "VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO" => Hayabusa::Graphics::VulkanProbe::VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
  "VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO" => Hayabusa::Graphics::VulkanProbe::VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
  "VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2" => Hayabusa::Graphics::VulkanProbe::VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,
  "VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES" => Hayabusa::Graphics::VulkanProbe::VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES,
  "VK_QUEUE_GRAPHICS_BIT" => Hayabusa::Graphics::VulkanProbe::VK_QUEUE_GRAPHICS_BIT,
  "VK_MAX_PHYSICAL_DEVICE_NAME_SIZE" => Hayabusa::Graphics::VulkanProbe::VK_MAX_PHYSICAL_DEVICE_NAME_SIZE,
  "VK_PHYSICAL_DEVICE_TYPE_OTHER" => Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_TYPE_OTHER,
  "VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU" => Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU,
  "VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU" => Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU,
  "VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU" => Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU,
  "VK_PHYSICAL_DEVICE_TYPE_CPU" => Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_TYPE_CPU
}.freeze

STRUCT_CHECKS.each_value do |check|
  struct = check[:struct]
  abort "#{struct} size is #{struct.size}, expected #{check[:size]}" unless struct.size == check[:size]

  check[:offsets].each do |field, offset|
    actual = struct.offset_of(field)
    abort "#{struct}.#{field} offset is #{actual}, expected #{offset}" unless actual == offset
  end
end

puts "Vulkan 64-bit FFI structure layout matches the expected ABI"

headers_root = ENV["VULKAN_HEADERS"]
if headers_root && !headers_root.empty?
  cc = ENV["CC"]
  cc = "cc" if cc.nil? || cc.empty?
  Dir.mktmpdir("hayabusa-vulkan-abi-") do |directory|
    executable = File.join(directory, "vulkan_abi_probe#{RbConfig::CONFIG['EXEEXT']}")
    source = File.expand_path("vulkan_abi_probe.c", __dir__)
    header = File.join(headers_root, "include")
    compiler_args = if File.basename(cc, ".*").casecmp?("cl")
                      [
                        "/nologo",
                        "/I#{header}",
                        source,
                        "/Fo:#{File.join(directory, 'vulkan_abi_probe.obj')}",
                        "/Fe:#{executable}"
                      ]
                    else
                      ["-I#{header}", source, "-o", executable]
                    end
    begin
      _stdout, stderr, status = Open3.capture3(cc, *compiler_args)
    rescue Errno::ENOENT => error
      abort "C compiler '#{cc}' not found: #{error.message}"
    end
    abort "C ABI probe compilation failed\n#{stderr}" unless status.success?

    output, stderr, status = Open3.capture3(executable)
    abort "C ABI probe failed\n#{stderr}" unless status.success?

    expected = STRUCT_CHECKS.transform_values do |check|
      struct = check[:struct]
      [struct.size, *check[:offsets].keys.map { |field| struct.offset_of(field) }]
    end.merge(OPAQUE_CHECKS).merge(CONSTANT_CHECKS.transform_values { |value| [value] })

    seen = []
    output.each_line do |line|
      name, *values = line.split
      actual = values.map(&:to_i)
      expected_values = expected.fetch(name)
      unless actual == expected_values
        abort "#{name} C ABI (#{actual.inspect}) differs from Ruby FFI / expected value (#{expected_values.inspect})"
      end
      seen << name
    end
    abort "C ABI probe omitted #{(expected.keys - seen).join(', ')}" unless seen.sort == expected.keys.sort
  end
  puts "Vulkan-Headers C layouts and constants match the FFI layouts and expected values"
else
  puts "Set VULKAN_HEADERS to compare against the pinned C headers"
end
