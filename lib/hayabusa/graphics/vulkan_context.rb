# frozen_string_literal: true

require "ffi"
require_relative "../../../bindings/vulkan/generated_structs"
require_relative "vulkan_probe"

module Hayabusa
  module Graphics
    # Fatal GPU loss reported by Vulkan API calls (VK_ERROR_DEVICE_LOST).
    class VulkanDeviceLostError < VulkanError; end

    # Owns the Vulkan 1.2 instance, window surface, selected physical device,
    # logical device, graphics/present queues, and cached dispatch lookups.
    class VulkanContext
      VK_SUCCESS = VulkanProbe::VK_SUCCESS
      VK_INCOMPLETE = VulkanProbe::VK_INCOMPLETE
      VK_ERROR_DEVICE_LOST = -4
      VK_ERROR_OUT_OF_DATE_KHR = -1000001004
      VK_SUBOPTIMAL_KHR = 1000001003
      UINT64_MAX = 0xffff_ffff_ffff_ffff

      attr_reader :window, :instance, :surface, :physical_device, :device,
        :graphics_queue, :present_queue, :graphics_queue_family, :present_queue_family,
        :selected_device, :physical_devices, :loader_version, :instance_version,
        :validation_enabled

      def self.open(window, validation: false, wait_idle_on_close: true)
        context = new(window, validation: validation, wait_idle_on_close: wait_idle_on_close)
        begin
          yield context
        ensure
          context.close
        end
      end

      def self.check_result!(operation, result)
        return result if result == VK_SUCCESS

        if result == VK_ERROR_DEVICE_LOST
          raise VulkanDeviceLostError, "#{operation} failed with VK_ERROR_DEVICE_LOST (#{result})"
        end

        raise VulkanError, "#{operation} failed with VkResult #{result}"
      end

      def initialize(window, validation: false, wait_idle_on_close: true)
        raise VulkanError, "VulkanContext requires a 64-bit process" unless FFI::Pointer.size == 8

        @window = window
        @validation_enabled = validation
        @wait_idle_on_close = wait_idle_on_close
        @instance = nil
        @surface = 0
        @physical_device = nil
        @device = nil
        @graphics_queue = nil
        @present_queue = nil
        @graphics_queue_family = nil
        @present_queue_family = nil
        @selected_device = nil
        @physical_devices = []
        @instance_fns = {}
        @device_fns = {}
        @get_device_proc_addr = nil
        @closed = false
        @get_instance_proc_address = FFI::Function.new(:pointer, [:pointer, :string], window.vulkan_proc_address)

        completed = false
        begin
          loader_ver = enumerate_instance_version
          ensure_vulkan_12!(loader_ver, "Vulkan loader")
          @loader_version = format_version(loader_ver)
          @instance_version = format_version(VulkanProbe::VK_API_VERSION_1_2)

          @instance = create_instance
          @surface = @window.create_vulkan_surface(@instance)
          if @surface.nil? || @surface == 0
            raise VulkanError, "create_vulkan_surface returned VK_NULL_HANDLE"
          end

          @physical_devices, device_handles = enumerate_devices
          @selected_device = VulkanProbe.select_device(@physical_devices)
          unless @selected_device
            raise VulkanError,
              "no physical device supports Vulkan 1.2 with graphics/present queues, " \
              "#{VulkanProbe::VK_KHR_SWAPCHAIN_EXTENSION_NAME}, and timelineSemaphore"
          end

          selected_index = @physical_devices.index { |info| info.equal?(@selected_device) }
          @physical_device = device_handles.fetch(selected_index)
          @graphics_queue_family = @selected_device.fetch(:graphics_queue_family)
          @present_queue_family = @selected_device.fetch(:present_queue_family)

          @get_device_proc_addr = instance_fn("vkGetDeviceProcAddr", [:pointer, :string], :pointer)
          @device = create_logical_device
          @graphics_queue = fetch_device_queue(@graphics_queue_family, "graphics")
          @present_queue = fetch_device_queue(@present_queue_family, "present")
          completed = true
        ensure
          close unless completed
        end
      end

      def closed?
        @closed
      end

      def instance_fn(name, argument_types, return_type)
        if @instance && !@instance.null?
          cached = @instance_fns[name]
          return cached if cached

          fn = resolve_proc(@get_instance_proc_address, @instance, name, argument_types, return_type, "loader")
          @instance_fns[name] = fn
          return fn
        end

        resolve_proc(@get_instance_proc_address, FFI::Pointer::NULL, name, argument_types, return_type, "loader")
      end

      def device_fn(name, argument_types, return_type)
        raise VulkanError, "Vulkan logical device is not available" if @device.nil? || @device.null?

        cached = @device_fns[name]
        return cached if cached

        fn = resolve_proc(@get_device_proc_addr, @device, name, argument_types, return_type, "device")
        @device_fns[name] = fn
        fn
      end

      def check_result!(operation, result)
        self.class.check_result!(operation, result)
      end

      # Only call during swapchain recreation or shutdown — never per frame.
      def device_wait_idle
        return if @device.nil? || @device.null?

        wait_idle = device_fn("vkDeviceWaitIdle", [:pointer], :int32)
        check_result!("vkDeviceWaitIdle", wait_idle.call(@device))
      end

      def close
        return if @closed

        wait_error = nil
        begin
          if @device && !@device.null?
            begin
              device_wait_idle if @wait_idle_on_close
            rescue StandardError => error
              wait_error = error
            ensure
              begin
                destroy_device = device_fn("vkDestroyDevice", [:pointer, :pointer], :void)
                destroy_device.call(@device, FFI::Pointer::NULL)
              rescue StandardError => error
                wait_error ||= error
              ensure
                @device = nil
                @graphics_queue = nil
                @present_queue = nil
                @device_fns.clear
              end
            end
          end
        ensure
          if @instance && !@instance.null?
            begin
              if @surface && @surface != 0
                @window.destroy_vulkan_surface(@instance, @surface)
                @surface = 0
              end
            rescue StandardError => error
              wait_error ||= error
            ensure
              begin
                destroy_instance = instance_fn("vkDestroyInstance", [:pointer, :pointer], :void)
                destroy_instance.call(@instance, FFI::Pointer::NULL)
              rescue StandardError => error
                wait_error ||= error
              ensure
                @instance = nil
                @instance_fns.clear
              end
            end
          end
          @closed = true
        end

        raise wait_error if wait_error && $!.nil?
      end

      private

      def resolve_proc(loader, handle, name, argument_types, return_type, scope)
        address = loader.call(handle, name)
        raise VulkanError, "Vulkan #{scope} does not expose #{name}" if address.null?

        FFI::Function.new(return_type, argument_types, address)
      end

      def enumerate_instance_version
        address = @get_instance_proc_address.call(FFI::Pointer::NULL, "vkEnumerateInstanceVersion")
        return VulkanProbe::VK_API_VERSION_1_0 if address.null?

        version_ptr = FFI::MemoryPointer.new(:uint32)
        enumerate = FFI::Function.new(:int32, [:pointer], address)
        check_result!("vkEnumerateInstanceVersion", enumerate.call(version_ptr))
        version_ptr.read_uint32
      end

      def create_instance
        extensions = @window.vulkan_instance_extensions
        raise VulkanError, "SDL returned no Vulkan instance extensions" if extensions.empty?

        ext_ptrs = extensions.map { |name| FFI::MemoryPointer.from_string(name) }
        ext_array = FFI::MemoryPointer.new(:pointer, ext_ptrs.length)
        ext_ptrs.each_with_index { |ptr, idx| ext_array.put_pointer(idx * FFI::Pointer.size, ptr) }

        layer_ptrs = @validation_enabled ? [FFI::MemoryPointer.from_string(VulkanProbe::VK_VALIDATION_LAYER)] : []
        layer_array = nil
        unless layer_ptrs.empty?
          layer_array = FFI::MemoryPointer.new(:pointer, layer_ptrs.length)
          layer_ptrs.each_with_index { |ptr, idx| layer_array.put_pointer(idx * FFI::Pointer.size, ptr) }
        end

        app_name = FFI::MemoryPointer.from_string("Hayabusa")
        app_info = VulkanApplicationInfo.new
        app_info[:sType] = VulkanProbe::VK_STRUCTURE_TYPE_APPLICATION_INFO
        app_info[:pApplicationName] = app_name
        app_info[:applicationVersion] = 1
        app_info[:pEngineName] = app_name
        app_info[:engineVersion] = 1
        app_info[:apiVersion] = VulkanProbe::VK_API_VERSION_1_2

        create_info = VulkanInstanceCreateInfo.new
        create_info[:sType] = VulkanProbe::VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO
        create_info[:pApplicationInfo] = app_info
        create_info[:enabledLayerCount] = layer_ptrs.length
        create_info[:ppEnabledLayerNames] = layer_array if layer_array
        create_info[:enabledExtensionCount] = extensions.length
        create_info[:ppEnabledExtensionNames] = ext_array

        output = FFI::MemoryPointer.new(:pointer)
        create = instance_fn("vkCreateInstance", [:pointer, :pointer, :pointer], :int32)
        keep_alive = [ext_ptrs, ext_array, layer_ptrs, layer_array, app_name, app_info, create_info]
        result = create.call(create_info, FFI::Pointer::NULL, output)
        keep_alive.clear

        if @validation_enabled && result == VulkanProbe::VK_ERROR_LAYER_NOT_PRESENT
          raise VulkanError, "vkCreateInstance failed because #{VulkanProbe::VK_VALIDATION_LAYER} is unavailable"
        end

        check_result!("vkCreateInstance", result)
        instance = output.read_pointer
        raise VulkanError, "vkCreateInstance returned a NULL instance handle" if instance.null?

        instance
      end

      def enumerate_devices
        handles = enumerate_physical_device_handles
        return [[], []] if handles.empty?

        devices = handles.map do |device|
          properties = physical_device_properties(device)
          graphics_family, present_family = queue_families(device)
          swapchain_supported = enumerate_device_extensions(device).include?(VulkanProbe::VK_KHR_SWAPCHAIN_EXTENSION_NAME)
          features = physical_device_vulkan_12_features(device, properties[:api_version])
          supported = VulkanProbe.device_supported?(
            api_version: properties[:api_version],
            graphics_queue_family: graphics_family,
            present_queue_family: present_family,
            swapchain_supported: swapchain_supported,
            timeline_semaphore: features[:timeline_semaphore]
          )
          {
            name: properties[:name],
            device_type: properties[:device_type],
            device_type_name: VulkanProbe.device_type_name(properties[:device_type]),
            api_version: format_version(properties[:api_version]),
            graphics_queue_family: graphics_family,
            present_queue_family: present_family,
            swapchain_supported: swapchain_supported,
            timeline_semaphore: features[:timeline_semaphore],
            descriptor_indexing: features[:descriptor_indexing],
            supported: supported
          }
        end
        [devices, handles]
      end

      def enumerate_physical_device_handles
        enumerate = instance_fn("vkEnumeratePhysicalDevices", [:pointer, :pointer, :pointer], :int32)
        count = FFI::MemoryPointer.new(:uint32)

        VulkanProbe::MAX_ENUMERATION_RETRIES.times do
          check_result!("vkEnumeratePhysicalDevices", enumerate.call(@instance, count, FFI::Pointer::NULL))
          total = count.read_uint32
          return [] if total.zero?

          handles = FFI::MemoryPointer.new(:pointer, total)
          result = enumerate.call(@instance, count, handles)
          next if result == VK_INCOMPLETE

          check_result!("vkEnumeratePhysicalDevices", result)
          available = [count.read_uint32, total].min
          return Array.new(available) { |idx| handles.get_pointer(idx * FFI::Pointer.size) }
        end

        raise VulkanError, "vkEnumeratePhysicalDevices repeatedly returned VK_INCOMPLETE"
      end

      def physical_device_properties(device)
        bytes = FFI::MemoryPointer.new(:char, VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_SIZE)
        instance_fn("vkGetPhysicalDeviceProperties", [:pointer, :pointer], :void).call(device, bytes)
        {
          api_version: bytes.get_uint32(VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_API_VERSION_OFFSET),
          device_type: bytes.get_uint32(VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_TYPE_OFFSET),
          name: bytes.get_bytes(
            VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_DEVICE_NAME_OFFSET,
            VulkanProbe::VK_MAX_PHYSICAL_DEVICE_NAME_SIZE
          ).split("\0", 2).first
        }
      end

      def queue_families(device)
        enumerate = instance_fn("vkGetPhysicalDeviceQueueFamilyProperties", [:pointer, :pointer, :pointer], :void)
        count = FFI::MemoryPointer.new(:uint32)
        enumerate.call(device, count, FFI::Pointer::NULL)
        total = count.read_uint32
        return [nil, nil] if total.zero?

        bytes = FFI::MemoryPointer.new(:char, VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_SIZE * total)
        enumerate.call(device, count, bytes)
        if count.read_uint32 > total
          raise VulkanError, "vkGetPhysicalDeviceQueueFamilyProperties returned an inconsistent count"
        end

        surface_support = instance_fn(
          "vkGetPhysicalDeviceSurfaceSupportKHR",
          [:pointer, :uint32, :uint64, :pointer],
          :int32
        )
        graphics_candidates = []
        present_candidates = []
        supported_flag = FFI::MemoryPointer.new(:uint32)
        available = [count.read_uint32, bytes.size / VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_SIZE].min

        available.times do |idx|
          offset = idx * VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_SIZE
          flags = bytes.get_uint32(offset + VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_QUEUE_FLAGS_OFFSET)
          queue_count = bytes.get_uint32(offset + VulkanProbe::VK_QUEUE_FAMILY_PROPERTIES_QUEUE_COUNT_OFFSET)
          next if queue_count.zero?

          graphics_candidates << idx if flags & VulkanProbe::VK_QUEUE_GRAPHICS_BIT != 0
          check_result!("vkGetPhysicalDeviceSurfaceSupportKHR", surface_support.call(device, idx, @surface, supported_flag))
          present_candidates << idx if supported_flag.read_uint32 != 0
        end

        VulkanProbe.select_queue_families(graphics_candidates, present_candidates)
      end

      def enumerate_device_extensions(device)
        enumerate = instance_fn("vkEnumerateDeviceExtensionProperties", [:pointer, :pointer, :pointer, :pointer], :int32)
        count = FFI::MemoryPointer.new(:uint32)

        VulkanProbe::MAX_ENUMERATION_RETRIES.times do
          check_result!(
            "vkEnumerateDeviceExtensionProperties",
            enumerate.call(device, FFI::Pointer::NULL, count, FFI::Pointer::NULL)
          )
          total = count.read_uint32
          return [] if total.zero?

          properties = FFI::MemoryPointer.new(VulkanExtensionProperties, total)
          result = enumerate.call(device, FFI::Pointer::NULL, count, properties)
          next if result == VK_INCOMPLETE

          check_result!("vkEnumerateDeviceExtensionProperties", result)
          available = [count.read_uint32, total].min
          return Array.new(available) do |idx|
            VulkanExtensionProperties.new(properties + idx * VulkanExtensionProperties.size)[:extensionName].to_s
          end
        end

        raise VulkanError, "vkEnumerateDeviceExtensionProperties repeatedly returned VK_INCOMPLETE"
      end

      def physical_device_vulkan_12_features(device, api_version)
        unless VulkanProbe.supports_vulkan_12?(api_version)
          return { timeline_semaphore: false, descriptor_indexing: false }
        end

        vk12_features = VulkanPhysicalDeviceVulkan12Features.new
        vk12_features[:sType] = VulkanProbe::VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES
        vk12_features[:pNext] = FFI::Pointer::NULL

        features2 = VulkanPhysicalDeviceFeatures2.new
        features2[:sType] = VulkanProbe::VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2
        features2[:pNext] = vk12_features

        keep_alive = [vk12_features, features2]
        instance_fn("vkGetPhysicalDeviceFeatures2", [:pointer, :pointer], :void).call(device, features2)
        keep_alive.clear
        {
          timeline_semaphore: vk12_features[:timelineSemaphore] != 0,
          descriptor_indexing: vk12_features[:descriptorIndexing] != 0
        }
      end

      def create_logical_device
        families = [@graphics_queue_family, @present_queue_family].uniq
        priority = FFI::MemoryPointer.new(:float, 1)
        priority.write_float(1.0)

        queue_infos_mem = FFI::MemoryPointer.new(VulkanDeviceQueueCreateInfo, families.length)
        queue_infos = families.each_with_index.map do |family_index, idx|
          info = VulkanDeviceQueueCreateInfo.new(queue_infos_mem + idx * VulkanDeviceQueueCreateInfo.size)
          info[:sType] = VulkanProbe::VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO
          info[:pNext] = FFI::Pointer::NULL
          info[:flags] = 0
          info[:queueFamilyIndex] = family_index
          info[:queueCount] = 1
          info[:pQueuePriorities] = priority
          info
        end

        vk12_features = VulkanPhysicalDeviceVulkan12Features.new
        vk12_features[:sType] = VulkanProbe::VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES
        vk12_features[:pNext] = FFI::Pointer::NULL
        vk12_features[:timelineSemaphore] = 1

        ext_name = FFI::MemoryPointer.from_string(VulkanProbe::VK_KHR_SWAPCHAIN_EXTENSION_NAME)
        ext_names = FFI::MemoryPointer.new(:pointer, 1)
        ext_names.put_pointer(0, ext_name)

        device_info = VulkanDeviceCreateInfo.new
        device_info[:sType] = VulkanProbe::VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO
        device_info[:pNext] = vk12_features
        device_info[:flags] = 0
        device_info[:queueCreateInfoCount] = families.length
        device_info[:pQueueCreateInfos] = queue_infos_mem
        device_info[:enabledLayerCount] = 0
        device_info[:ppEnabledLayerNames] = FFI::Pointer::NULL
        device_info[:enabledExtensionCount] = 1
        device_info[:ppEnabledExtensionNames] = ext_names
        device_info[:pEnabledFeatures] = FFI::Pointer::NULL

        output = FFI::MemoryPointer.new(:pointer)
        create_device = instance_fn("vkCreateDevice", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [priority, queue_infos_mem, queue_infos, vk12_features, ext_name, ext_names, device_info]
        result = create_device.call(@physical_device, device_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        check_result!("vkCreateDevice", result)

        logical_device = output.read_pointer
        raise VulkanError, "vkCreateDevice returned a NULL device handle" if logical_device.null?

        logical_device
      end

      def fetch_device_queue(queue_family_index, label)
        get_queue = device_fn("vkGetDeviceQueue", [:pointer, :uint32, :uint32, :pointer], :void)
        queue_ptr = FFI::MemoryPointer.new(:pointer)
        get_queue.call(@device, queue_family_index, 0, queue_ptr)
        queue = queue_ptr.read_pointer
        raise VulkanError, "vkGetDeviceQueue returned a NULL #{label} queue" if queue.null?

        queue
      end

      def ensure_vulkan_12!(version, label)
        return if VulkanProbe.supports_vulkan_12?(version)

        major = (version >> 22) & 0x7f
        minor = (version >> 12) & 0x3ff
        raise VulkanError, "#{label} supports Vulkan #{major}.#{minor}, but Vulkan 1.2 is required"
      end

      def format_version(version)
        "#{(version >> 22) & 0x7f}.#{(version >> 12) & 0x3ff}.#{version & 0xfff}"
      end
    end
  end
end
