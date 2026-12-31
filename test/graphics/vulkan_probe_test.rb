# frozen_string_literal: true

require "ffi"
require "minitest/autorun"
require_relative "../../lib/hayabusa/graphics/vulkan_probe"

class VulkanProbeTest < Minitest::Test
  def vk_version(major, minor, patch = 0)
    (major << 22) | (minor << 12) | patch
  end

  def test_supports_vulkan_12_version_threshold
    probe = Hayabusa::Graphics::VulkanProbe

    refute probe.supports_vulkan_12?(vk_version(1, 0))
    refute probe.supports_vulkan_12?(vk_version(1, 1))
    assert probe.supports_vulkan_12?(vk_version(1, 2))
    assert probe.supports_vulkan_12?(vk_version(1, 3))
    assert probe.supports_vulkan_12?(vk_version(2, 0))
  end

  def test_select_queue_families_prefers_combined_and_handles_missing
    probe = Hayabusa::Graphics::VulkanProbe

    assert_equal [2, 2], probe.select_queue_families([0, 2], [1, 2])
    assert_equal [0, 1], probe.select_queue_families([0], [1])
    assert_equal [0, nil], probe.select_queue_families([0], [])
    assert_equal [nil, 1], probe.select_queue_families([], [1])
  end

  def test_device_supported_checks_required_capabilities
    probe = Hayabusa::Graphics::VulkanProbe
    valid = {
      api_version: vk_version(1, 2),
      graphics_queue_family: 0,
      present_queue_family: 0,
      swapchain_supported: true,
      timeline_semaphore: true
    }

    assert probe.device_supported?(**valid)
    refute probe.device_supported?(**valid, api_version: vk_version(1, 1))
    refute probe.device_supported?(**valid, graphics_queue_family: nil)
    refute probe.device_supported?(**valid, present_queue_family: nil)
    refute probe.device_supported?(**valid, swapchain_supported: false)
    refute probe.device_supported?(**valid, timeline_semaphore: false)
  end

  def test_select_device_prefers_same_graphics_and_present_queue_family
    probe = Hayabusa::Graphics::VulkanProbe
    separate = { name: "Separate", graphics_queue_family: 0, present_queue_family: 1, supported: true }
    unified = { name: "Unified", graphics_queue_family: 2, present_queue_family: 2, supported: true }
    unsupported = { name: "Old", graphics_queue_family: 0, present_queue_family: 0, supported: false }

    assert_same unified, probe.select_device([unsupported, separate, unified])
    assert_nil probe.select_device([unsupported])
  end

  def test_run_succeeds_without_descriptor_indexing
    events = []
    window = build_fake_window(events, surface_handle: 0x2000, queue_handle: FFI::Pointer.new(0x5000), descriptor_indexing: 0)

    report = Hayabusa::Graphics::VulkanProbe.run(window)

    assert_equal false, report[:selected_device][:descriptor_indexing]
    assert_equal true, report[:selected_device][:logical_device_created]
    assert_equal %i[destroy_device destroy_vulkan_surface destroy_instance], events
  end

  def test_run_destroys_only_instance_when_surface_is_null_handle
    events = []
    window = build_fake_window(events, surface_handle: 0)

    error = assert_raises(Hayabusa::Graphics::VulkanError) do
      Hayabusa::Graphics::VulkanProbe.run(window)
    end

    assert_match(/VK_NULL_HANDLE/, error.message)
    assert_equal [:destroy_instance], events
  end

  def test_run_destroys_in_reverse_order_when_verify_device_queues_fails
    events = []
    window = build_fake_window(events, surface_handle: 0x2000, queue_handle: FFI::Pointer::NULL)

    error = assert_raises(Hayabusa::Graphics::VulkanError) do
      Hayabusa::Graphics::VulkanProbe.run(window)
    end

    assert_match(/NULL graphics queue/, error.message)
    assert_equal %i[destroy_device destroy_vulkan_surface destroy_instance], events
  end

  private

  def build_fake_window(events, surface_handle:, queue_handle: FFI::Pointer.new(0x5000), descriptor_indexing: 1)
    callbacks = []
    pin = ->(fn) { callbacks << fn; fn }

    vk_enumerate_instance_version = pin.call(
      FFI::Function.new(:int32, [:pointer]) do |version_ptr|
        version_ptr.write_uint32(Hayabusa::Graphics::VulkanProbe::VK_API_VERSION_1_2)
        Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
      end
    )

    vk_create_instance = pin.call(
      FFI::Function.new(:int32, %i[pointer pointer pointer]) do |_info, _alloc, out|
        out.write_pointer(FFI::Pointer.new(0x1000))
        Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
      end
    )

    vk_destroy_instance = pin.call(
      FFI::Function.new(:void, %i[pointer pointer]) do |_inst, _alloc|
        events << :destroy_instance
      end
    )

    vk_enumerate_physical_devices = pin.call(
      FFI::Function.new(:int32, %i[pointer pointer pointer]) do |_inst, count_ptr, handles_ptr|
        count_ptr.write_uint32(1)
        handles_ptr.put_pointer(0, FFI::Pointer.new(0x3000)) unless handles_ptr.null?
        Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
      end
    )

    vk_get_physical_device_properties = pin.call(
      FFI::Function.new(:void, %i[pointer pointer]) do |_dev, props_ptr|
        props_ptr.put_uint32(0, Hayabusa::Graphics::VulkanProbe::VK_API_VERSION_1_2)
        props_ptr.put_string(20, "MockGPU")
      end
    )

    vk_get_queue_family_properties = pin.call(
      FFI::Function.new(:void, %i[pointer pointer pointer]) do |_dev, count_ptr, props_ptr|
        count_ptr.write_uint32(1)
        unless props_ptr.null?
          props_ptr.put_uint32(0, Hayabusa::Graphics::VulkanProbe::VK_QUEUE_GRAPHICS_BIT)
          props_ptr.put_uint32(4, 1)
        end
      end
    )

    vk_get_surface_support = pin.call(
      FFI::Function.new(:int32, %i[pointer uint32 pointer pointer]) do |_dev, _idx, _surf, supported_ptr|
        supported_ptr.write_uint32(1)
        Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
      end
    )

    vk_enumerate_device_extensions = pin.call(
      FFI::Function.new(:int32, %i[pointer pointer pointer pointer]) do |_dev, _layer, count_ptr, props_ptr|
        count_ptr.write_uint32(1)
        props_ptr.put_string(0, Hayabusa::Graphics::VulkanProbe::VK_KHR_SWAPCHAIN_EXTENSION_NAME) unless props_ptr.null?
        Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
      end
    )

    vk_get_features2 = pin.call(
      FFI::Function.new(:void, %i[pointer pointer]) do |_dev, features2_ptr|
        features2 = Hayabusa::Graphics::VulkanPhysicalDeviceFeatures2.new(features2_ptr)
        vk12 = Hayabusa::Graphics::VulkanPhysicalDeviceVulkan12Features.new(features2[:pNext])
        vk12[:timelineSemaphore] = 1
        vk12[:descriptorIndexing] = descriptor_indexing
      end
    )

    vk_get_device_queue = pin.call(
      FFI::Function.new(:void, %i[pointer uint32 uint32 pointer]) do |_dev, _family, _idx, queue_ptr|
        queue_ptr.write_pointer(queue_handle)
      end
    )

    vk_destroy_device = pin.call(
      FFI::Function.new(:void, %i[pointer pointer]) do |_dev, _alloc|
        events << :destroy_device
      end
    )

    device_procs = {
      "vkGetDeviceQueue" => vk_get_device_queue,
      "vkDestroyDevice" => vk_destroy_device
    }
    vk_get_device_proc_addr = pin.call(
      FFI::Function.new(:pointer, %i[pointer string]) do |_dev, name|
        device_procs[name] || FFI::Pointer::NULL
      end
    )

    vk_create_device = pin.call(
      FFI::Function.new(:int32, %i[pointer pointer pointer pointer]) do |_phys, _info, _alloc, out|
        out.write_pointer(FFI::Pointer.new(0x4000))
        Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
      end
    )

    instance_procs = {
      "vkEnumerateInstanceVersion" => vk_enumerate_instance_version,
      "vkCreateInstance" => vk_create_instance,
      "vkDestroyInstance" => vk_destroy_instance,
      "vkEnumeratePhysicalDevices" => vk_enumerate_physical_devices,
      "vkGetPhysicalDeviceProperties" => vk_get_physical_device_properties,
      "vkGetPhysicalDeviceQueueFamilyProperties" => vk_get_queue_family_properties,
      "vkGetPhysicalDeviceSurfaceSupportKHR" => vk_get_surface_support,
      "vkEnumerateDeviceExtensionProperties" => vk_enumerate_device_extensions,
      "vkGetPhysicalDeviceFeatures2" => vk_get_features2,
      "vkGetDeviceProcAddr" => vk_get_device_proc_addr,
      "vkCreateDevice" => vk_create_device
    }
    vk_get_instance_proc_addr = pin.call(
      FFI::Function.new(:pointer, %i[pointer string]) do |_inst, name|
        instance_procs[name] || FFI::Pointer::NULL
      end
    )

    window = Object.new
    window.instance_variable_set(:@callbacks, callbacks)
    window.define_singleton_method(:vulkan_proc_address) { vk_get_instance_proc_addr }
    window.define_singleton_method(:vulkan_instance_extensions) { ["VK_KHR_surface"] }
    window.define_singleton_method(:create_vulkan_surface) { |_inst| surface_handle }
    window.define_singleton_method(:destroy_vulkan_surface) { |_inst, _surf| events << :destroy_vulkan_surface }
    window
  end
end
