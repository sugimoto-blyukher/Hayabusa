# frozen_string_literal: true

require "ffi"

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
      VK_QUEUE_GRAPHICS_BIT = 0x1

      class ApplicationInfo < FFI::Struct
        layout :s_type, :uint32,
               :next, :pointer,
               :application_name, :pointer,
               :application_version, :uint32,
               :engine_name, :pointer,
               :engine_version, :uint32,
               :api_version, :uint32
      end

      class InstanceCreateInfo < FFI::Struct
        layout :s_type, :uint32,
               :next, :pointer,
               :flags, :uint32,
               :application_info, :pointer,
               :layer_count, :uint32,
               :layer_names, :pointer,
               :extension_count, :uint32,
               :extension_names, :pointer
      end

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
        if @validation
          raise VulkanError, "Vulkan validation layer support is not implemented in the P0 probe"
        end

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
          validation_enabled: false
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

        names = FFI::MemoryPointer.new(:pointer, extensions.length)
        extension_names = extensions.map { |name| FFI::MemoryPointer.from_string(name) }
        extension_names.each_with_index do |name, index|
          names.put_pointer(index * FFI::Pointer.size, name)
        end

        app_name = FFI::MemoryPointer.from_string("Hayabusa")
        application_info = ApplicationInfo.new
        application_info[:s_type] = VK_STRUCTURE_TYPE_APPLICATION_INFO
        application_info[:application_name] = app_name
        application_info[:application_version] = 1
        application_info[:engine_name] = app_name
        application_info[:engine_version] = 1
        application_info[:api_version] = VK_API_VERSION_1_2

        create_info = InstanceCreateInfo.new
        create_info[:s_type] = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO
        create_info[:application_info] = application_info
        create_info[:extension_count] = extensions.length
        create_info[:extension_names] = names

        output = FFI::MemoryPointer.new(:pointer)
        create = function("vkCreateInstance", [:pointer, :pointer, :pointer], :int32)
        check("vkCreateInstance", create.call(create_info, FFI::Pointer::NULL, output))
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
        support = function("vkGetPhysicalDeviceSurfaceSupportKHR", [:pointer, :uint32, :uint64, :pointer], :int32, @instance)

        graphics = nil
        present = nil
        graphics_candidates = []
        present_candidates = []
        total.times do |index|
          offset = index * VK_QUEUE_FAMILY_PROPERTIES_SIZE
          flags = bytes.get_uint32(offset)
          graphics_candidates << index if flags & VK_QUEUE_GRAPHICS_BIT != 0
          supported = FFI::MemoryPointer.new(:uint32)
          check("vkGetPhysicalDeviceSurfaceSupportKHR", support.call(device, index, surface, supported))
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
