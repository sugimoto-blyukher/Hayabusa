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
        # Deferred require avoids circular load order since VulkanContext reuses VulkanProbe constants.
        require_relative "vulkan_context"

        VulkanContext.open(window, validation: validation, wait_idle_on_close: false) do |context|
          {
            loader_version: context.loader_version,
            instance_version: context.instance_version,
            physical_devices: context.physical_devices,
            selected_device: context.selected_device.merge(logical_device_created: true),
            validation_enabled: context.validation_enabled
          }
        end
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
    end
  end
end
