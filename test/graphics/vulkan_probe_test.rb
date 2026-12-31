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

  def test_select_device_prefers_hardware_gpu_over_cpu
    probe = Hayabusa::Graphics::VulkanProbe
    cpu = {
      name: "llvmpipe",
      device_type: probe::VK_PHYSICAL_DEVICE_TYPE_CPU,
      graphics_queue_family: 0,
      present_queue_family: 0,
      supported: true
    }
    other = {
      name: "Other",
      device_type: probe::VK_PHYSICAL_DEVICE_TYPE_OTHER,
      graphics_queue_family: 0,
      present_queue_family: 0,
      supported: true
    }
    virtual = {
      name: "VirtualGPU",
      device_type: probe::VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU,
      graphics_queue_family: 0,
      present_queue_family: 0,
      supported: true
    }
    integrated = {
      name: "IntegratedGPU",
      device_type: probe::VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU,
      graphics_queue_family: 0,
      present_queue_family: 0,
      supported: true
    }
    discrete = {
      name: "DiscreteGPU",
      device_type: probe::VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU,
      graphics_queue_family: 0,
      present_queue_family: 0,
      supported: true
    }

    assert_same discrete, probe.select_device([cpu, other, virtual, integrated, discrete])
    assert_same integrated, probe.select_device([cpu, other, virtual, integrated])
    assert_same virtual, probe.select_device([cpu, other, virtual])
    assert_same other, probe.select_device([cpu, other])
  end

  def test_select_device_prefers_non_cpu_over_cpu_even_with_separate_queues
    probe = Hayabusa::Graphics::VulkanProbe
    separate_discrete = {
      name: "DiscreteGPU",
      device_type: probe::VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU,
      graphics_queue_family: 0,
      present_queue_family: 1,
      supported: true
    }
    unified_cpu = {
      name: "llvmpipe",
      device_type: probe::VK_PHYSICAL_DEVICE_TYPE_CPU,
      graphics_queue_family: 0,
      present_queue_family: 0,
      supported: true
    }

    assert_same separate_discrete, probe.select_device([unified_cpu, separate_discrete])
  end

  def test_select_device_prefers_same_queue_among_non_cpu_devices
    probe = Hayabusa::Graphics::VulkanProbe
    separate_discrete = {
      name: "DiscreteGPU",
      device_type: probe::VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU,
      graphics_queue_family: 0,
      present_queue_family: 1,
      supported: true
    }
    unified_integrated = {
      name: "IntegratedGPU",
      device_type: probe::VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU,
      graphics_queue_family: 0,
      present_queue_family: 0,
      supported: true
    }

    assert_same unified_integrated, probe.select_device([separate_discrete, unified_integrated])
  end

  def test_run_succeeds_without_descriptor_indexing
    events = []
    captured = {}
    window = build_fake_window(
      events,
      surface_handle: 0x1_0000_2000,
      queue_handle: FFI::Pointer.new(0x5000),
      descriptor_indexing: 0,
      captured: captured
    )

    report = Hayabusa::Graphics::VulkanProbe.run(window)

    assert_equal false, report[:selected_device][:descriptor_indexing]
    assert_equal true, report[:selected_device][:logical_device_created]
    assert_equal [0x1_0000_2000], captured[:surface_handles]
    assert_equal [0], captured[:queue_families]
    assert_equal %i[destroy_device destroy_vulkan_surface destroy_instance], events
  end

  def test_run_rejects_vulkan_10_loader_when_enumerate_instance_version_is_null
    events = []
    window = build_fake_window(events, surface_handle: 0x2000, loader_version: nil)

    error = assert_raises(Hayabusa::Graphics::VulkanError) do
      Hayabusa::Graphics::VulkanProbe.run(window)
    end

    assert_match(/Vulkan 1\.0, but Vulkan 1\.2 is required/, error.message)
    assert_equal [], events
  end

  def test_run_rejects_vulkan_11_loader
    events = []
    window = build_fake_window(events, surface_handle: 0x2000, loader_version: vk_version(1, 1))

    error = assert_raises(Hayabusa::Graphics::VulkanError) do
      Hayabusa::Graphics::VulkanProbe.run(window)
    end

    assert_match(/Vulkan 1\.1, but Vulkan 1\.2 is required/, error.message)
    assert_equal [], events
  end

  def test_run_skips_physical_device_features2_below_vulkan_12
    events = []
    window = build_fake_window(
      events,
      surface_handle: 0x2000,
      device_api_version: vk_version(1, 1),
      expose_features2: false
    )

    error = assert_raises(Hayabusa::Graphics::VulkanError) do
      Hayabusa::Graphics::VulkanProbe.run(window)
    end

    assert_match(/no physical device supports Vulkan 1\.2/, error.message)
    assert_equal %i[destroy_vulkan_surface destroy_instance], events
  end

  def test_run_enables_validation_layer_in_instance_create_info
    events = []
    captured = {}
    window = build_fake_window(events, surface_handle: 0x2000, captured: captured)

    report = Hayabusa::Graphics::VulkanProbe.run(window, validation: true)

    assert_equal true, report[:validation_enabled]
    assert_equal [Hayabusa::Graphics::VulkanProbe::VK_VALIDATION_LAYER], captured[:layers]
    assert_equal %i[destroy_device destroy_vulkan_surface destroy_instance], events
  end

  def test_run_reports_missing_validation_layer
    events = []
    window = build_fake_window(
      events,
      surface_handle: 0x2000,
      create_instance_result: Hayabusa::Graphics::VulkanProbe::VK_ERROR_LAYER_NOT_PRESENT
    )

    error = assert_raises(Hayabusa::Graphics::VulkanError) do
      Hayabusa::Graphics::VulkanProbe.run(window, validation: true)
    end

    assert_match(/VK_LAYER_KHRONOS_validation is unavailable/, error.message)
    assert_equal [], events
  end

  def test_run_creates_two_queue_infos_when_graphics_and_present_differ
    events = []
    captured = {}
    window = build_fake_window(
      events,
      surface_handle: 0x2000,
      queue_families: [
        { flags: Hayabusa::Graphics::VulkanProbe::VK_QUEUE_GRAPHICS_BIT, count: 1, present: 0 },
        { flags: 0, count: 1, present: 1 }
      ],
      captured: captured
    )

    report = Hayabusa::Graphics::VulkanProbe.run(window)

    assert_equal 0, report[:selected_device][:graphics_queue_family]
    assert_equal 1, report[:selected_device][:present_queue_family]
    assert_equal [0, 1], captured[:queue_families]
    assert_equal %i[destroy_device destroy_vulkan_surface destroy_instance], events
  end

  def test_run_destroys_surface_and_instance_only_when_create_device_fails
    events = []
    window = build_fake_window(events, surface_handle: 0x2000, create_device_result: -1)

    error = assert_raises(Hayabusa::Graphics::VulkanError) do
      Hayabusa::Graphics::VulkanProbe.run(window)
    end

    assert_match(/vkCreateDevice failed with VkResult -1/, error.message)
    assert_equal %i[destroy_vulkan_surface destroy_instance], events
  end

  def test_run_retries_device_extension_enumeration_on_vk_incomplete
    events = []
    window = build_fake_window(events, surface_handle: 0x2000, extension_incomplete_count: 2)

    report = Hayabusa::Graphics::VulkanProbe.run(window)

    assert_equal true, report[:selected_device][:swapchain_supported]
    assert_equal true, report[:selected_device][:logical_device_created]
    assert_equal %i[destroy_device destroy_vulkan_surface destroy_instance], events
  end

  def test_run_passes_api_version_and_timeline_semaphore_and_reads_device_type
    events = []
    captured = {}
    window = build_fake_window(
      events,
      surface_handle: 0x2000,
      device_type: Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU,
      captured: captured
    )

    report = Hayabusa::Graphics::VulkanProbe.run(window)

    assert_equal Hayabusa::Graphics::VulkanProbe::VK_API_VERSION_1_2, captured[:instance_api_version]
    assert_equal 1, captured[:device_timeline_semaphore]
    assert_equal Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU,
                 report[:selected_device][:device_type]
    assert_equal :integrated_gpu, report[:selected_device][:device_type_name]
    assert_equal %i[destroy_device destroy_vulkan_surface destroy_instance], events
  end

  def test_run_retries_physical_device_enumeration_on_vk_incomplete
    events = []
    window = build_fake_window(events, surface_handle: 0x2000, device_incomplete_count: 2)

    report = Hayabusa::Graphics::VulkanProbe.run(window)

    assert_equal true, report[:selected_device][:logical_device_created]
    assert_equal %i[destroy_device destroy_vulkan_surface destroy_instance], events
  end

  def test_run_fails_when_physical_device_enumeration_exceeds_retry_limit
    events = []
    window = build_fake_window(
      events,
      surface_handle: 0x2000,
      device_incomplete_count: Hayabusa::Graphics::VulkanProbe::MAX_ENUMERATION_RETRIES
    )

    error = assert_raises(Hayabusa::Graphics::VulkanError) do
      Hayabusa::Graphics::VulkanProbe.run(window)
    end

    assert_match(/vkEnumeratePhysicalDevices repeatedly returned VK_INCOMPLETE/, error.message)
    assert_equal %i[destroy_vulkan_surface destroy_instance], events
  end

  def test_run_fails_when_device_extension_enumeration_exceeds_retry_limit
    events = []
    window = build_fake_window(
      events,
      surface_handle: 0x2000,
      extension_incomplete_count: Hayabusa::Graphics::VulkanProbe::MAX_ENUMERATION_RETRIES
    )

    error = assert_raises(Hayabusa::Graphics::VulkanError) do
      Hayabusa::Graphics::VulkanProbe.run(window)
    end

    assert_match(/repeatedly returned VK_INCOMPLETE/, error.message)
    assert_equal %i[destroy_vulkan_surface destroy_instance], events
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

  def build_fake_window(
    events,
    surface_handle:,
    queue_handle: FFI::Pointer.new(0x5000),
    descriptor_indexing: 1,
    loader_version: Hayabusa::Graphics::VulkanProbe::VK_API_VERSION_1_2,
    create_instance_result: Hayabusa::Graphics::VulkanProbe::VK_SUCCESS,
    device_api_version: Hayabusa::Graphics::VulkanProbe::VK_API_VERSION_1_2,
    device_type: Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU,
    expose_features2: true,
    queue_families: [{ flags: Hayabusa::Graphics::VulkanProbe::VK_QUEUE_GRAPHICS_BIT, count: 1, present: 1 }],
    device_incomplete_count: 0,
    extension_incomplete_count: 0,
    create_device_result: Hayabusa::Graphics::VulkanProbe::VK_SUCCESS,
    captured: {}
  )
    callbacks = []
    pin = ->(fn) { callbacks << fn; fn }

    vk_enumerate_instance_version = if loader_version
      pin.call(
        FFI::Function.new(:int32, [:pointer]) do |version_ptr|
          version_ptr.write_uint32(loader_version)
          Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
        end
      )
    end

    vk_create_instance = pin.call(
      FFI::Function.new(:int32, %i[pointer pointer pointer]) do |info_ptr, _alloc, out|
        create_info = Hayabusa::Graphics::VulkanInstanceCreateInfo.new(info_ptr)
        app_info_ptr = create_info[:pApplicationInfo]
        unless app_info_ptr.null?
          app_info = Hayabusa::Graphics::VulkanApplicationInfo.new(app_info_ptr)
          captured[:instance_api_version] = app_info[:apiVersion]
        end
        layer_count = create_info[:enabledLayerCount]
        layer_ptrs = create_info[:ppEnabledLayerNames]
        captured[:layers] = Array.new(layer_count) do |index|
          layer_ptrs.get_pointer(index * FFI::Pointer.size).read_string
        end
        out.write_pointer(FFI::Pointer.new(0x1000)) if create_instance_result == Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
        create_instance_result
      end
    )

    vk_destroy_instance = pin.call(
      FFI::Function.new(:void, %i[pointer pointer]) do |_inst, _alloc|
        events << :destroy_instance
      end
    )

    remaining_device_incomplete = device_incomplete_count
    vk_enumerate_physical_devices = pin.call(
      FFI::Function.new(:int32, %i[pointer pointer pointer]) do |_inst, count_ptr, handles_ptr|
        count_ptr.write_uint32(1)
        if handles_ptr.null?
          Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
        elsif remaining_device_incomplete.positive?
          remaining_device_incomplete -= 1
          Hayabusa::Graphics::VulkanProbe::VK_INCOMPLETE
        else
          handles_ptr.put_pointer(0, FFI::Pointer.new(0x3000))
          Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
        end
      end
    )

    vk_get_physical_device_properties = pin.call(
      FFI::Function.new(:void, %i[pointer pointer]) do |_dev, props_ptr|
        props_ptr.put_uint32(Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_API_VERSION_OFFSET, device_api_version)
        props_ptr.put_uint32(Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_TYPE_OFFSET, device_type)
        props_ptr.put_string(Hayabusa::Graphics::VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_NAME_OFFSET, "MockGPU")
      end
    )

    vk_get_queue_family_properties = pin.call(
      FFI::Function.new(:void, %i[pointer pointer pointer]) do |_dev, count_ptr, props_ptr|
        count_ptr.write_uint32(queue_families.length)
        unless props_ptr.null?
          queue_families.each_with_index do |family, index|
            offset = index * Hayabusa::Graphics::VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_SIZE
            props_ptr.put_uint32(offset + Hayabusa::Graphics::VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_QUEUE_FLAGS_OFFSET, family[:flags])
            props_ptr.put_uint32(offset + Hayabusa::Graphics::VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_QUEUE_COUNT_OFFSET, family[:count])
          end
        end
      end
    )

    vk_get_surface_support = pin.call(
      FFI::Function.new(:int32, %i[pointer uint32 uint64 pointer]) do |_dev, idx, surf, supported_ptr|
        (captured[:surface_handles] ||= []) << surf
        supported_ptr.write_uint32(queue_families.fetch(idx)[:present])
        Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
      end
    )

    remaining_incomplete = extension_incomplete_count
    vk_enumerate_device_extensions = pin.call(
      FFI::Function.new(:int32, %i[pointer pointer pointer pointer]) do |_dev, _layer, count_ptr, props_ptr|
        count_ptr.write_uint32(1)
        if props_ptr.null?
          Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
        elsif remaining_incomplete.positive?
          remaining_incomplete -= 1
          Hayabusa::Graphics::VulkanProbe::VK_INCOMPLETE
        else
          props_ptr.put_string(0, Hayabusa::Graphics::VulkanProbe::VK_KHR_SWAPCHAIN_EXTENSION_NAME)
          Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
        end
      end
    )

    vk_get_features2 = if expose_features2
      pin.call(
        FFI::Function.new(:void, %i[pointer pointer]) do |_dev, features2_ptr|
          features2 = Hayabusa::Graphics::VulkanPhysicalDeviceFeatures2.new(features2_ptr)
          vk12 = Hayabusa::Graphics::VulkanPhysicalDeviceVulkan12Features.new(features2[:pNext])
          vk12[:timelineSemaphore] = 1
          vk12[:descriptorIndexing] = descriptor_indexing
        end
      )
    end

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
      FFI::Function.new(:int32, %i[pointer pointer pointer pointer]) do |_phys, info_ptr, _alloc, out|
        create_info = Hayabusa::Graphics::VulkanDeviceCreateInfo.new(info_ptr)
        queue_count = create_info[:queueCreateInfoCount]
        queue_ptr = create_info[:pQueueCreateInfos]
        captured[:queue_families] = Array.new(queue_count) do |index|
          queue_info = Hayabusa::Graphics::VulkanDeviceQueueCreateInfo.new(
            queue_ptr + index * Hayabusa::Graphics::VulkanDeviceQueueCreateInfo.size
          )
          queue_info[:queueFamilyIndex]
        end
        unless create_info[:pNext].null?
          vk12 = Hayabusa::Graphics::VulkanPhysicalDeviceVulkan12Features.new(create_info[:pNext])
          captured[:device_timeline_semaphore] = vk12[:timelineSemaphore]
        end
        out.write_pointer(FFI::Pointer.new(0x4000)) if create_device_result == Hayabusa::Graphics::VulkanProbe::VK_SUCCESS
        create_device_result
      end
    )

    instance_procs = {
      "vkCreateInstance" => vk_create_instance,
      "vkDestroyInstance" => vk_destroy_instance,
      "vkEnumeratePhysicalDevices" => vk_enumerate_physical_devices,
      "vkGetPhysicalDeviceProperties" => vk_get_physical_device_properties,
      "vkGetPhysicalDeviceQueueFamilyProperties" => vk_get_queue_family_properties,
      "vkGetPhysicalDeviceSurfaceSupportKHR" => vk_get_surface_support,
      "vkEnumerateDeviceExtensionProperties" => vk_enumerate_device_extensions,
      "vkGetDeviceProcAddr" => vk_get_device_proc_addr,
      "vkCreateDevice" => vk_create_device
    }
    instance_procs["vkEnumerateInstanceVersion"] = vk_enumerate_instance_version if vk_enumerate_instance_version
    instance_procs["vkGetPhysicalDeviceFeatures2"] = vk_get_features2 if vk_get_features2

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
