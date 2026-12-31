# frozen_string_literal: true

require "ffi"
require_relative "../../../bindings/vulkan/generated_structs"

module Hayabusa
  module Graphics
    class VulkanError < StandardError; end

    # P0 startup probe. Vulkan functions are resolved through SDL's loader
    # lookup so the application uses the same loader SDL used for the window.
    class VulkanProbe
      VK_SUCCESS = 0
      VK_INCOMPLETE = 5
      VK_ERROR_LAYER_NOT_PRESENT = -6
      VK_API_VERSION_1_0 = 1 << 22
      VK_API_VERSION_1_2 = (1 << 22) | (2 << 12)
      VK_STRUCTURE_TYPE_APPLICATION_INFO = 0
      VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO = 1
      VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO = 2
      VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO = 3
      VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES = 51
      VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2 = 1000059000
      # ABI values follow Vulkan-Headers v1.4.309 (vulkan_core.h) on the
      # project's Linux/Windows x86-64 targets. The focused ABI check keeps
      # the FFI create-info layouts visible and verifiable.
      VK_MAX_PHYSICAL_DEVICE_NAME_SIZE = 256
      VK_PHYSICAL_DEVICE_PROPERTIES_SIZE = 824
      VK_PHYSICAL_DEVICE_PROPERTIES_API_VERSION_OFFSET = 0
      VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_TYPE_OFFSET = 16
      VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_TYPE_SIZE = 4
      VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_NAME_OFFSET = 20
      VK_PHYSICAL_DEVICE_TYPE_OTHER = 0
      VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU = 1
      VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU = 2
      VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU = 3
      VK_PHYSICAL_DEVICE_TYPE_CPU = 4
      PHYSICAL_DEVICE_TYPE_NAMES = {
        VK_PHYSICAL_DEVICE_TYPE_OTHER => :other,
        VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU => :integrated_gpu,
        VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU => :discrete_gpu,
        VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU => :virtual_gpu,
        VK_PHYSICAL_DEVICE_TYPE_CPU => :cpu
      }.freeze
      PHYSICAL_DEVICE_TYPE_PRIORITY = {
        VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU => 0,
        VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU => 1,
        VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU => 2,
        VK_PHYSICAL_DEVICE_TYPE_OTHER => 3,
        VK_PHYSICAL_DEVICE_TYPE_CPU => 4
      }.freeze
      VK_QUEUE_FAMILY_PROPERTIES_SIZE = 24
      VK_QUEUE_FAMILY_PROPERTIES_QUEUE_FLAGS_OFFSET = 0
      VK_QUEUE_FAMILY_PROPERTIES_QUEUE_COUNT_OFFSET = 4
      VK_VALIDATION_LAYER = "VK_LAYER_KHRONOS_validation"
      VK_KHR_SWAPCHAIN_EXTENSION_NAME = "VK_KHR_swapchain"
      VK_QUEUE_GRAPHICS_BIT = 0x1
      MAX_ENUMERATION_RETRIES = 5

      def self.run(window, validation: false)
        new(window, validation: validation).run
      end

      def self.supports_vulkan_12?(version)
        major = (version >> 22) & 0x7f
        minor = (version >> 12) & 0x3ff
        major > 1 || (major == 1 && minor >= 2)
      end

      def self.select_queue_families(graphics_candidates, present_candidates)
        common = graphics_candidates.find { |index| present_candidates.include?(index) }
        [common || graphics_candidates.first, common || present_candidates.first]
      end

      def self.device_supported?(api_version:, graphics_queue_family:, present_queue_family:, swapchain_supported:, timeline_semaphore:)
        supports_vulkan_12?(api_version) &&
          !graphics_queue_family.nil? &&
          !present_queue_family.nil? &&
          swapchain_supported &&
          timeline_semaphore
      end

      def self.device_type_name(device_type)
        PHYSICAL_DEVICE_TYPE_NAMES.fetch(device_type, :unknown)
      end

      def self.select_device(devices)
        supported = devices.select { |device| device[:supported] }
        return nil if supported.empty?

        supported.each_with_index.min_by do |device, index|
          cpu_penalty = device[:device_type] == VK_PHYSICAL_DEVICE_TYPE_CPU ? 1 : 0
          same_queue = device[:graphics_queue_family] == device[:present_queue_family] ? 0 : 1
          type_priority = PHYSICAL_DEVICE_TYPE_PRIORITY.fetch(device[:device_type], PHYSICAL_DEVICE_TYPE_PRIORITY.length)
          [cpu_penalty, same_queue, type_priority, index]
        end.first
      end

      def initialize(window, validation:)
        raise VulkanError, "Vulkan probe requires a 64-bit process" unless FFI::Pointer.size == 8

        @window = window
        @validation = validation
        @get_instance_proc_address = FFI::Function.new(:pointer, [:pointer, :string], window.vulkan_proc_address)
      end

      def run
        instance = nil
        surface = nil
        logical_device = nil
        get_device_proc_addr = nil

        loader_version = enumerate_instance_version
        ensure_vulkan_12!(loader_version, "Vulkan loader")

        instance = create_instance
        @instance = instance
        surface = @window.create_vulkan_surface(instance)
        raise VulkanError, "create_vulkan_surface returned VK_NULL_HANDLE" if surface.nil? || surface == 0
        devices, physical_device_handles = enumerate_devices(instance, surface)

        selected = self.class.select_device(devices)
        unless selected
          raise VulkanError,
            "no physical device supports Vulkan 1.2 with graphics/present queues, " \
            "#{VK_KHR_SWAPCHAIN_EXTENSION_NAME}, and timelineSemaphore"
        end

        selected_handle = physical_device_handles.fetch(devices.index { |device| device.equal?(selected) })
        get_device_proc_addr = function("vkGetDeviceProcAddr", [:pointer, :string], :pointer, instance)
        logical_device = create_logical_device(instance, selected_handle, selected)
        verify_device_queues(logical_device, selected, get_device_proc_addr)

        {
          loader_version: format_version(loader_version),
          instance_version: format_version(VK_API_VERSION_1_2),
          physical_devices: devices,
          selected_device: {
            name: selected[:name],
            device_type: selected[:device_type],
            device_type_name: selected[:device_type_name],
            api_version: selected[:api_version],
            graphics_queue_family: selected[:graphics_queue_family],
            present_queue_family: selected[:present_queue_family],
            swapchain_supported: selected[:swapchain_supported],
            timeline_semaphore: selected[:timeline_semaphore],
            descriptor_indexing: selected[:descriptor_indexing],
            logical_device_created: true
          },
          validation_enabled: @validation
        }
      ensure
        # Destroy in reverse dependency order regardless of where an error occurred.
        begin
          if logical_device && !logical_device.null?
            destroy_device(logical_device, get_device_proc_addr)
            logical_device = nil
          end
        ensure
          if instance && !instance.null?
            begin
              if surface && surface != 0
                @window.destroy_vulkan_surface(instance, surface)
                surface = nil
              end
            ensure
              destroy_instance(instance)
              instance = nil
              @instance = nil
            end
          end
        end
      end

      private

      def create_instance
        extensions = @window.vulkan_instance_extensions
        raise VulkanError, "SDL returned no Vulkan instance extensions" if extensions.empty?
        layers = @validation ? [FFI::MemoryPointer.from_string(VK_VALIDATION_LAYER)] : []

        names = FFI::MemoryPointer.new(:pointer, extensions.length)
        extension_names = extensions.map { |name| FFI::MemoryPointer.from_string(name) }
        extension_names.each_with_index do |name, index|
          names.put_pointer(index * FFI::Pointer.size, name)
        end
        layer_name_array = FFI::MemoryPointer.new(:pointer, layers.length) unless layers.empty?
        layers.each_with_index do |name, index|
          layer_name_array.put_pointer(index * FFI::Pointer.size, name)
        end

        app_name = FFI::MemoryPointer.from_string("Hayabusa")
        application_info = VulkanApplicationInfo.new
        application_info[:sType] = VK_STRUCTURE_TYPE_APPLICATION_INFO
        application_info[:pApplicationName] = app_name
        application_info[:applicationVersion] = 1
        application_info[:pEngineName] = app_name
        application_info[:engineVersion] = 1
        application_info[:apiVersion] = VK_API_VERSION_1_2

        create_info = VulkanInstanceCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO
        create_info[:pApplicationInfo] = application_info
        create_info[:enabledLayerCount] = layers.length
        create_info[:ppEnabledLayerNames] = layer_name_array if layer_name_array
        create_info[:enabledExtensionCount] = extensions.length
        create_info[:ppEnabledExtensionNames] = names

        output = FFI::MemoryPointer.new(:pointer)
        create = function("vkCreateInstance", [:pointer, :pointer, :pointer], :int32)
        keep_alive = [extension_names, names, layers, layer_name_array, app_name, application_info, create_info]
        result = create.call(create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        if @validation && result == VK_ERROR_LAYER_NOT_PRESENT
          raise VulkanError, "vkCreateInstance failed because #{VK_VALIDATION_LAYER} is unavailable"
        end
        check("vkCreateInstance", result)
        instance = output.read_pointer
        raise VulkanError, "vkCreateInstance returned a NULL instance handle" if instance.null?

        instance
      end

      def enumerate_devices(instance, surface)
        device_handles = enumerate_physical_device_handles(instance)
        return [[], []] if device_handles.empty?

        devices = device_handles.map do |device|
          properties = physical_device_properties(device)
          graphics_family, present_family = queue_families(device, surface)
          swapchain_supported = enumerate_device_extensions(device).include?(VK_KHR_SWAPCHAIN_EXTENSION_NAME)
          features = physical_device_vulkan_12_features(device, properties[:api_version])
          supported = self.class.device_supported?(
            api_version: properties[:api_version],
            graphics_queue_family: graphics_family,
            present_queue_family: present_family,
            swapchain_supported: swapchain_supported,
            timeline_semaphore: features[:timeline_semaphore]
          )
          {
            name: properties[:name],
            device_type: properties[:device_type],
            device_type_name: self.class.device_type_name(properties[:device_type]),
            api_version: format_version(properties[:api_version]),
            graphics_queue_family: graphics_family,
            present_queue_family: present_family,
            swapchain_supported: swapchain_supported,
            timeline_semaphore: features[:timeline_semaphore],
            descriptor_indexing: features[:descriptor_indexing],
            supported: supported
          }
        end
        [devices, device_handles]
      end

      def enumerate_physical_device_handles(instance)
        enumerate = function("vkEnumeratePhysicalDevices", [:pointer, :pointer, :pointer], :int32, instance)
        count = FFI::MemoryPointer.new(:uint32)

        MAX_ENUMERATION_RETRIES.times do
          check("vkEnumeratePhysicalDevices", enumerate.call(instance, count, FFI::Pointer::NULL))
          total = count.read_uint32
          return [] if total.zero?

          handles = FFI::MemoryPointer.new(:pointer, total)
          result = enumerate.call(instance, count, handles)
          next if result == VK_INCOMPLETE

          check("vkEnumeratePhysicalDevices", result)
          available = [count.read_uint32, total].min
          return Array.new(available) { |index| handles.get_pointer(index * FFI::Pointer.size) }
        end

        raise VulkanError, "vkEnumeratePhysicalDevices repeatedly returned VK_INCOMPLETE"
      end

      def physical_device_properties(device)
        bytes = FFI::MemoryPointer.new(:char, VK_PHYSICAL_DEVICE_PROPERTIES_SIZE)
        function("vkGetPhysicalDeviceProperties", [:pointer, :pointer], :void).call(device, bytes)
        {
          api_version: bytes.get_uint32(VK_PHYSICAL_DEVICE_PROPERTIES_API_VERSION_OFFSET),
          device_type: bytes.get_uint32(VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_TYPE_OFFSET),
          name: bytes.get_bytes(VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_NAME_OFFSET, VK_MAX_PHYSICAL_DEVICE_NAME_SIZE).split("\0", 2).first
        }
      end

      def queue_families(device, surface)
        enumerate = function("vkGetPhysicalDeviceQueueFamilyProperties", [:pointer, :pointer, :pointer], :void)
        count = FFI::MemoryPointer.new(:uint32)
        enumerate.call(device, count, FFI::Pointer::NULL)
        total = count.read_uint32
        return [nil, nil] if total.zero?

        bytes = FFI::MemoryPointer.new(:char, VK_QUEUE_FAMILY_PROPERTIES_SIZE * total)
        enumerate.call(device, count, bytes)
        raise VulkanError, "vkGetPhysicalDeviceQueueFamilyProperties returned an inconsistent count" if count.read_uint32 > total
        support = function("vkGetPhysicalDeviceSurfaceSupportKHR", [:pointer, :uint32, :uint64, :pointer], :int32, @instance)

        graphics_candidates = []
        present_candidates = []
        available = [count.read_uint32, bytes.size / VK_QUEUE_FAMILY_PROPERTIES_SIZE].min
        available.times do |index|
          offset = index * VK_QUEUE_FAMILY_PROPERTIES_SIZE
          flags = bytes.get_uint32(offset + VK_QUEUE_FAMILY_PROPERTIES_QUEUE_FLAGS_OFFSET)
          queue_count = bytes.get_uint32(offset + VK_QUEUE_FAMILY_PROPERTIES_QUEUE_COUNT_OFFSET)
          next if queue_count.zero?

          graphics_candidates << index if flags & VK_QUEUE_GRAPHICS_BIT != 0
          supported = FFI::MemoryPointer.new(:uint32)
          check("vkGetPhysicalDeviceSurfaceSupportKHR", support.call(device, index, surface, supported))
          present_candidates << index if supported.read_uint32 != 0
        end
        self.class.select_queue_families(graphics_candidates, present_candidates)
      end

      def enumerate_device_extensions(device)
        enumerate = function("vkEnumerateDeviceExtensionProperties", [:pointer, :pointer, :pointer, :pointer], :int32)
        count = FFI::MemoryPointer.new(:uint32)

        MAX_ENUMERATION_RETRIES.times do
          check("vkEnumerateDeviceExtensionProperties", enumerate.call(device, FFI::Pointer::NULL, count, FFI::Pointer::NULL))
          total = count.read_uint32
          return [] if total.zero?

          properties = FFI::MemoryPointer.new(VulkanExtensionProperties, total)
          result = enumerate.call(device, FFI::Pointer::NULL, count, properties)
          next if result == VK_INCOMPLETE

          check("vkEnumerateDeviceExtensionProperties", result)
          available = [count.read_uint32, total].min
          return Array.new(available) do |index|
            entry = VulkanExtensionProperties.new(properties + index * VulkanExtensionProperties.size)
            entry[:extensionName].to_s
          end
        end

        raise VulkanError, "vkEnumerateDeviceExtensionProperties repeatedly returned VK_INCOMPLETE"
      end

      def physical_device_vulkan_12_features(device, api_version)
        unless self.class.supports_vulkan_12?(api_version)
          return { timeline_semaphore: false, descriptor_indexing: false }
        end

        vk12_features = VulkanPhysicalDeviceVulkan12Features.new
        vk12_features[:sType] = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES
        vk12_features[:pNext] = FFI::Pointer::NULL

        features2 = VulkanPhysicalDeviceFeatures2.new
        features2[:sType] = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2
        features2[:pNext] = vk12_features

        function("vkGetPhysicalDeviceFeatures2", [:pointer, :pointer], :void).call(device, features2)
        {
          timeline_semaphore: vk12_features[:timelineSemaphore] != 0,
          descriptor_indexing: vk12_features[:descriptorIndexing] != 0
        }
      end

      def create_logical_device(instance, physical_device, device_info)
        queue_families = [device_info[:graphics_queue_family], device_info[:present_queue_family]].uniq
        priority = FFI::MemoryPointer.new(:float, 1)
        priority.write_float(1.0)

        queue_create_infos_mem = FFI::MemoryPointer.new(VulkanDeviceQueueCreateInfo, queue_families.length)
        queue_create_infos = queue_families.each_with_index.map do |family_index, index|
          queue_info = VulkanDeviceQueueCreateInfo.new(queue_create_infos_mem + index * VulkanDeviceQueueCreateInfo.size)
          queue_info[:sType] = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO
          queue_info[:pNext] = FFI::Pointer::NULL
          queue_info[:flags] = 0
          queue_info[:queueFamilyIndex] = family_index
          queue_info[:queueCount] = 1
          queue_info[:pQueuePriorities] = priority
          queue_info
        end

        vk12_features = VulkanPhysicalDeviceVulkan12Features.new
        vk12_features[:sType] = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES
        vk12_features[:pNext] = FFI::Pointer::NULL
        vk12_features[:timelineSemaphore] = 1

        extension_name = FFI::MemoryPointer.from_string(VK_KHR_SWAPCHAIN_EXTENSION_NAME)
        extension_names = FFI::MemoryPointer.new(:pointer, 1)
        extension_names.put_pointer(0, extension_name)

        device_create_info = VulkanDeviceCreateInfo.new
        device_create_info[:sType] = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO
        device_create_info[:pNext] = vk12_features
        device_create_info[:flags] = 0
        device_create_info[:queueCreateInfoCount] = queue_families.length
        device_create_info[:pQueueCreateInfos] = queue_create_infos_mem
        device_create_info[:enabledLayerCount] = 0
        device_create_info[:ppEnabledLayerNames] = FFI::Pointer::NULL
        device_create_info[:enabledExtensionCount] = 1
        device_create_info[:ppEnabledExtensionNames] = extension_names
        device_create_info[:pEnabledFeatures] = FFI::Pointer::NULL

        output = FFI::MemoryPointer.new(:pointer)
        create_device = function("vkCreateDevice", [:pointer, :pointer, :pointer, :pointer], :int32, instance)
        # Keep FFI backing pointers referenced until vkCreateDevice returns.
        keep_alive = [
          priority,
          queue_create_infos_mem,
          queue_create_infos,
          vk12_features,
          extension_name,
          extension_names,
          device_create_info
        ]
        result = create_device.call(physical_device, device_create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        check("vkCreateDevice", result)

        logical_device = output.read_pointer
        raise VulkanError, "vkCreateDevice returned a NULL device handle" if logical_device.null?

        logical_device
      end

      def verify_device_queues(logical_device, device_info, get_device_proc_addr)
        get_device_queue = device_function(
          logical_device,
          "vkGetDeviceQueue",
          [:pointer, :uint32, :uint32, :pointer],
          :void,
          get_device_proc_addr
        )
        fetch_device_queue(get_device_queue, logical_device, device_info[:graphics_queue_family], "graphics")
        fetch_device_queue(get_device_queue, logical_device, device_info[:present_queue_family], "present")
      end

      def fetch_device_queue(get_device_queue, logical_device, queue_family_index, label)
        queue_pointer = FFI::MemoryPointer.new(:pointer)
        get_device_queue.call(logical_device, queue_family_index, 0, queue_pointer)
        queue = queue_pointer.read_pointer
        raise VulkanError, "vkGetDeviceQueue returned a NULL #{label} queue" if queue.null?

        queue
      end

      def destroy_device(logical_device, get_device_proc_addr)
        device_function(logical_device, "vkDestroyDevice", [:pointer, :pointer], :void, get_device_proc_addr)
          .call(logical_device, FFI::Pointer::NULL)
      end

      def destroy_instance(instance)
        function("vkDestroyInstance", [:pointer, :pointer], :void, instance).call(instance, FFI::Pointer::NULL)
      end

      def ensure_vulkan_12!(version, label)
        major = (version >> 22) & 0x7f
        minor = (version >> 12) & 0x3ff
        return if self.class.supports_vulkan_12?(version)

        raise VulkanError, "#{label} supports Vulkan #{major}.#{minor}, but Vulkan 1.2 is required"
      end

      def format_version(version)
        "#{(version >> 22) & 0x7f}.#{(version >> 12) & 0x3ff}.#{version & 0xfff}"
      end

      def check(operation, result)
        return if result == VK_SUCCESS

        raise VulkanError, "#{operation} failed with VkResult #{result}"
      end

      def function(name, argument_types, return_type, instance = @instance || FFI::Pointer::NULL)
        address = @get_instance_proc_address.call(instance, name)
        raise VulkanError, "Vulkan loader does not expose #{name}" if address.null?

        FFI::Function.new(return_type, argument_types, address)
      end

      def device_function(logical_device, name, argument_types, return_type, get_device_proc_addr)
        address = get_device_proc_addr.call(logical_device, name)
        raise VulkanError, "Vulkan device does not expose #{name}" if address.null?

        FFI::Function.new(return_type, argument_types, address)
      end

      def enumerate_instance_version
        address = @get_instance_proc_address.call(FFI::Pointer::NULL, "vkEnumerateInstanceVersion")
        return VK_API_VERSION_1_0 if address.null?

        version_pointer = FFI::MemoryPointer.new(:uint32)
        enumerate = FFI::Function.new(:int32, [:pointer], address)
        check("vkEnumerateInstanceVersion", enumerate.call(version_pointer))
        version_pointer.read_uint32
      end
    end
  end
end
