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
      VK_API_VERSION_1_2 = (1 << 22) | (2 << 12)
      VK_STRUCTURE_TYPE_APPLICATION_INFO = 0
      VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO = 1
      # ABI values follow Vulkan-Headers v1.4.309 (vulkan_core.h) on the
      # project's Linux/Windows x86-64 targets. The focused ABI check keeps
      # the FFI create-info layouts visible and verifiable.
      VK_MAX_PHYSICAL_DEVICE_NAME_SIZE = 256
      VK_PHYSICAL_DEVICE_PROPERTIES_SIZE = 824
      VK_QUEUE_FAMILY_PROPERTIES_SIZE = 24
      VK_VALIDATION_LAYER = "VK_LAYER_KHRONOS_validation"
      VK_QUEUE_GRAPHICS_BIT = 0x1

      def self.run(window, validation: false)
        new(window, validation: validation).run
      end

      def initialize(window, validation:)
        raise VulkanError, "Vulkan probe requires a 64-bit process" unless FFI::Pointer.size == 8

        @window = window
        @validation = validation
        @get_instance_proc_address = FFI::Function.new(:pointer, [:pointer, :string], window.vulkan_proc_address)
      end

      def run
        version_pointer = FFI::MemoryPointer.new(:uint32)
        enumerate_version = instance_function("vkEnumerateInstanceVersion", [:pointer])
        check("vkEnumerateInstanceVersion", enumerate_version.call(version_pointer))
        loader_version = version_pointer.read_uint32
        ensure_vulkan_12!(loader_version, "Vulkan loader")

        instance = create_instance
        @instance = instance
        surface = @window.create_vulkan_surface(instance)
        devices = enumerate_devices(instance, surface)

        {
          loader_version: format_version(loader_version),
          instance_version: format_version(VK_API_VERSION_1_2),
          physical_devices: devices,
          validation_enabled: @validation
        }
      ensure
        if instance
          begin
            @window.destroy_vulkan_surface(instance, surface) if surface
          ensure
            destroy_instance(instance)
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
        result = create.call(create_info, FFI::Pointer::NULL, output)
        if @validation && result == -6
          raise VulkanError, "vkCreateInstance failed because #{VK_VALIDATION_LAYER} is unavailable"
        end
        check("vkCreateInstance", result)
        output.read_pointer
      end

      def enumerate_devices(instance, surface)
        enumerate = function("vkEnumeratePhysicalDevices", [:pointer, :pointer, :pointer], :int32, instance)
        count = FFI::MemoryPointer.new(:uint32)
        result = enumerate.call(instance, count, FFI::Pointer::NULL)
        check("vkEnumeratePhysicalDevices", result)
        handles = FFI::MemoryPointer.new(:pointer, count.read_uint32)
        result = enumerate.call(instance, count, handles)
        raise VulkanError, "vkEnumeratePhysicalDevices returned VK_INCOMPLETE while filling the allocated handle array" if result == VK_INCOMPLETE
        check("vkEnumeratePhysicalDevices", result)

        devices = (0...[count.read_uint32, handles.size / FFI::Pointer.size].min).map do |index|
          device = handles.get_pointer(index * FFI::Pointer.size)
          properties = physical_device_properties(device)
          graphics_family, present_family = queue_families(device, surface)
          {
            name: properties[:name],
            api_version: format_version(properties[:api_version]),
            graphics_queue_family: graphics_family,
            present_queue_family: present_family,
            supported: supports_vulkan_12?(properties[:api_version]) && !graphics_family.nil? && !present_family.nil?
          }
        end
        unless devices.any? { |device| device[:supported] }
          raise VulkanError, "no physical device supports Vulkan 1.2 with graphics and presentation queues"
        end
        devices
      end

      def physical_device_properties(device)
        bytes = FFI::MemoryPointer.new(:char, VK_PHYSICAL_DEVICE_PROPERTIES_SIZE)
        function("vkGetPhysicalDeviceProperties", [:pointer, :pointer], :void).call(device, bytes)
        {
          api_version: bytes.get_uint32(0),
          name: bytes.get_bytes(20, VK_MAX_PHYSICAL_DEVICE_NAME_SIZE).split("\0", 2).first
        }
      end

      def queue_families(device, surface)
        enumerate = function("vkGetPhysicalDeviceQueueFamilyProperties", [:pointer, :pointer, :pointer], :void)
        count = FFI::MemoryPointer.new(:uint32)
        enumerate.call(device, count, FFI::Pointer::NULL)
        total = count.read_uint32
        bytes = FFI::MemoryPointer.new(:char, VK_QUEUE_FAMILY_PROPERTIES_SIZE * total)
        enumerate.call(device, count, bytes)
        raise VulkanError, "vkGetPhysicalDeviceQueueFamilyProperties returned an inconsistent count" if count.read_uint32 > total
        support = function("vkGetPhysicalDeviceSurfaceSupportKHR", [:pointer, :uint32, :pointer, :pointer], :int32, @instance)

        graphics = nil
        present = nil
        graphics_candidates = []
        present_candidates = []
        available = [count.read_uint32, bytes.size / VK_QUEUE_FAMILY_PROPERTIES_SIZE].min
        available.times do |index|
          offset = index * VK_QUEUE_FAMILY_PROPERTIES_SIZE
          flags = bytes.get_uint32(offset)
          queue_count = bytes.get_uint32(offset + 4)
          next if queue_count.zero?

          graphics_candidates << index if flags & VK_QUEUE_GRAPHICS_BIT != 0
          supported = FFI::MemoryPointer.new(:uint32)
          check("vkGetPhysicalDeviceSurfaceSupportKHR", support.call(device, index, FFI::Pointer.new(surface), supported))
          present_candidates << index if supported.read_uint32 != 0
        end
        common = graphics_candidates.find { |index| present_candidates.include?(index) }
        graphics = common || graphics_candidates.first
        present = common || present_candidates.first
        [graphics, present]
      end

      def destroy_instance(instance)
        function("vkDestroyInstance", [:pointer, :pointer], :void, instance).call(instance, FFI::Pointer::NULL)
      end

      def ensure_vulkan_12!(version, label)
        major = (version >> 22) & 0x7f
        minor = (version >> 12) & 0x3ff
        return if major > 1 || (major == 1 && minor >= 2)

        raise VulkanError, "#{label} supports Vulkan #{major}.#{minor}, but Vulkan 1.2 is required"
      end

      def supports_vulkan_12?(version)
        major = (version >> 22) & 0x7f
        minor = (version >> 12) & 0x3ff
        major > 1 || (major == 1 && minor >= 2)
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

      def instance_function(name, argument_types)
        function(name, argument_types, :int32)
      rescue VulkanError => error
        raise unless error.message.include?("does not expose")

        FFI::Function.new(:int32, [:pointer]) do |version|
          version.write_uint32((1 << 22) | (0 << 12))
          VK_SUCCESS
        end
      end
    end
  end
end
