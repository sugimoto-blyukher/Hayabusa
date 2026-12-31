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
  },
  "extent_2d" => {
    struct: Hayabusa::Graphics::VulkanExtent2D,
    size: 8,
    offsets: {
      width: 0,
      height: 4
    }
  },
  "offset_2d" => {
    struct: Hayabusa::Graphics::VulkanOffset2D,
    size: 8,
    offsets: {
      x: 0,
      y: 4
    }
  },
  "rect_2d" => {
    struct: Hayabusa::Graphics::VulkanRect2D,
    size: 16,
    offsets: {
      offset: 0,
      extent: 8
    }
  },
  "surface_capabilities_khr" => {
    struct: Hayabusa::Graphics::VulkanSurfaceCapabilitiesKHR,
    size: 52,
    offsets: {
      minImageCount: 0,
      maxImageCount: 4,
      currentExtent: 8,
      minImageExtent: 16,
      maxImageExtent: 24,
      maxImageArrayLayers: 32,
      supportedTransforms: 36,
      currentTransform: 40,
      supportedCompositeAlpha: 44,
      supportedUsageFlags: 48
    }
  },
  "surface_format_khr" => {
    struct: Hayabusa::Graphics::VulkanSurfaceFormatKHR,
    size: 8,
    offsets: {
      format: 0,
      colorSpace: 4
    }
  },
  "swapchain_create_info_khr" => {
    struct: Hayabusa::Graphics::VulkanSwapchainCreateInfoKHR,
    size: 104,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      surface: 24,
      minImageCount: 32,
      imageFormat: 36,
      imageColorSpace: 40,
      imageExtent: 44,
      imageArrayLayers: 52,
      imageUsage: 56,
      imageSharingMode: 60,
      queueFamilyIndexCount: 64,
      pQueueFamilyIndices: 72,
      preTransform: 80,
      compositeAlpha: 84,
      presentMode: 88,
      clipped: 92,
      oldSwapchain: 96
    }
  },
  "present_info_khr" => {
    struct: Hayabusa::Graphics::VulkanPresentInfoKHR,
    size: 64,
    offsets: {
      sType: 0,
      pNext: 8,
      waitSemaphoreCount: 16,
      pWaitSemaphores: 24,
      swapchainCount: 32,
      pSwapchains: 40,
      pImageIndices: 48,
      pResults: 56
    }
  },
  "component_mapping" => {
    struct: Hayabusa::Graphics::VulkanComponentMapping,
    size: 16,
    offsets: {
      r: 0,
      g: 4,
      b: 8,
      a: 12
    }
  },
  "image_subresource_range" => {
    struct: Hayabusa::Graphics::VulkanImageSubresourceRange,
    size: 20,
    offsets: {
      aspectMask: 0,
      baseMipLevel: 4,
      levelCount: 8,
      baseArrayLayer: 12,
      layerCount: 16
    }
  },
  "image_view_create_info" => {
    struct: Hayabusa::Graphics::VulkanImageViewCreateInfo,
    size: 80,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      image: 24,
      viewType: 32,
      format: 36,
      components: 40,
      subresourceRange: 56
    }
  },
  "attachment_description" => {
    struct: Hayabusa::Graphics::VulkanAttachmentDescription,
    size: 36,
    offsets: {
      flags: 0,
      format: 4,
      samples: 8,
      loadOp: 12,
      storeOp: 16,
      stencilLoadOp: 20,
      stencilStoreOp: 24,
      initialLayout: 28,
      finalLayout: 32
    }
  },
  "attachment_reference" => {
    struct: Hayabusa::Graphics::VulkanAttachmentReference,
    size: 8,
    offsets: {
      attachment: 0,
      layout: 4
    }
  },
  "subpass_description" => {
    struct: Hayabusa::Graphics::VulkanSubpassDescription,
    size: 72,
    offsets: {
      flags: 0,
      pipelineBindPoint: 4,
      inputAttachmentCount: 8,
      pInputAttachments: 16,
      colorAttachmentCount: 24,
      pColorAttachments: 32,
      pResolveAttachments: 40,
      pDepthStencilAttachment: 48,
      preserveAttachmentCount: 56,
      pPreserveAttachments: 64
    }
  },
  "subpass_dependency" => {
    struct: Hayabusa::Graphics::VulkanSubpassDependency,
    size: 28,
    offsets: {
      srcSubpass: 0,
      dstSubpass: 4,
      srcStageMask: 8,
      dstStageMask: 12,
      srcAccessMask: 16,
      dstAccessMask: 20,
      dependencyFlags: 24
    }
  },
  "render_pass_create_info" => {
    struct: Hayabusa::Graphics::VulkanRenderPassCreateInfo,
    size: 64,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      attachmentCount: 20,
      pAttachments: 24,
      subpassCount: 32,
      pSubpasses: 40,
      dependencyCount: 48,
      pDependencies: 56
    }
  },
  "render_pass_begin_info" => {
    struct: Hayabusa::Graphics::VulkanRenderPassBeginInfo,
    size: 64,
    offsets: {
      sType: 0,
      pNext: 8,
      renderPass: 16,
      framebuffer: 24,
      renderArea: 32,
      clearValueCount: 48,
      pClearValues: 56
    }
  },
  "framebuffer_create_info" => {
    struct: Hayabusa::Graphics::VulkanFramebufferCreateInfo,
    size: 64,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      renderPass: 24,
      attachmentCount: 32,
      pAttachments: 40,
      width: 48,
      height: 52,
      layers: 56
    }
  },
  "shader_module_create_info" => {
    struct: Hayabusa::Graphics::VulkanShaderModuleCreateInfo,
    size: 40,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      codeSize: 24,
      pCode: 32
    }
  },
  "pipeline_shader_stage_create_info" => {
    struct: Hayabusa::Graphics::VulkanPipelineShaderStageCreateInfo,
    size: 48,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      stage: 20,
      module: 24,
      pName: 32,
      pSpecializationInfo: 40
    }
  },
  "pipeline_vertex_input_state_create_info" => {
    struct: Hayabusa::Graphics::VulkanPipelineVertexInputStateCreateInfo,
    size: 48,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      vertexBindingDescriptionCount: 20,
      pVertexBindingDescriptions: 24,
      vertexAttributeDescriptionCount: 32,
      pVertexAttributeDescriptions: 40
    }
  },
  "pipeline_input_assembly_state_create_info" => {
    struct: Hayabusa::Graphics::VulkanPipelineInputAssemblyStateCreateInfo,
    size: 32,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      topology: 20,
      primitiveRestartEnable: 24
    }
  },
  "viewport" => {
    struct: Hayabusa::Graphics::VulkanViewport,
    size: 24,
    offsets: {
      x: 0,
      y: 4,
      width: 8,
      height: 12,
      minDepth: 16,
      maxDepth: 20
    }
  },
  "pipeline_viewport_state_create_info" => {
    struct: Hayabusa::Graphics::VulkanPipelineViewportStateCreateInfo,
    size: 48,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      viewportCount: 20,
      pViewports: 24,
      scissorCount: 32,
      pScissors: 40
    }
  },
  "pipeline_rasterization_state_create_info" => {
    struct: Hayabusa::Graphics::VulkanPipelineRasterizationStateCreateInfo,
    size: 64,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      depthClampEnable: 20,
      rasterizerDiscardEnable: 24,
      polygonMode: 28,
      cullMode: 32,
      frontFace: 36,
      depthBiasEnable: 40,
      depthBiasConstantFactor: 44,
      depthBiasClamp: 48,
      depthBiasSlopeFactor: 52,
      lineWidth: 56
    }
  },
  "pipeline_multisample_state_create_info" => {
    struct: Hayabusa::Graphics::VulkanPipelineMultisampleStateCreateInfo,
    size: 48,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      rasterizationSamples: 20,
      sampleShadingEnable: 24,
      minSampleShading: 28,
      pSampleMask: 32,
      alphaToCoverageEnable: 40,
      alphaToOneEnable: 44
    }
  },
  "pipeline_color_blend_attachment_state" => {
    struct: Hayabusa::Graphics::VulkanPipelineColorBlendAttachmentState,
    size: 32,
    offsets: {
      blendEnable: 0,
      srcColorBlendFactor: 4,
      dstColorBlendFactor: 8,
      colorBlendOp: 12,
      srcAlphaBlendFactor: 16,
      dstAlphaBlendFactor: 20,
      alphaBlendOp: 24,
      colorWriteMask: 28
    }
  },
  "pipeline_color_blend_state_create_info" => {
    struct: Hayabusa::Graphics::VulkanPipelineColorBlendStateCreateInfo,
    size: 56,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      logicOpEnable: 20,
      logicOp: 24,
      attachmentCount: 28,
      pAttachments: 32,
      blendConstants: 40
    }
  },
  "pipeline_dynamic_state_create_info" => {
    struct: Hayabusa::Graphics::VulkanPipelineDynamicStateCreateInfo,
    size: 32,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      dynamicStateCount: 20,
      pDynamicStates: 24
    }
  },
  "pipeline_layout_create_info" => {
    struct: Hayabusa::Graphics::VulkanPipelineLayoutCreateInfo,
    size: 48,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      setLayoutCount: 20,
      pSetLayouts: 24,
      pushConstantRangeCount: 32,
      pPushConstantRanges: 40
    }
  },
  "graphics_pipeline_create_info" => {
    struct: Hayabusa::Graphics::VulkanGraphicsPipelineCreateInfo,
    size: 144,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      stageCount: 20,
      pStages: 24,
      pVertexInputState: 32,
      pInputAssemblyState: 40,
      pTessellationState: 48,
      pViewportState: 56,
      pRasterizationState: 64,
      pMultisampleState: 72,
      pDepthStencilState: 80,
      pColorBlendState: 88,
      pDynamicState: 96,
      layout: 104,
      renderPass: 112,
      subpass: 120,
      basePipelineHandle: 128,
      basePipelineIndex: 136
    }
  },
  "command_pool_create_info" => {
    struct: Hayabusa::Graphics::VulkanCommandPoolCreateInfo,
    size: 24,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      queueFamilyIndex: 20
    }
  },
  "command_buffer_allocate_info" => {
    struct: Hayabusa::Graphics::VulkanCommandBufferAllocateInfo,
    size: 32,
    offsets: {
      sType: 0,
      pNext: 8,
      commandPool: 16,
      level: 24,
      commandBufferCount: 28
    }
  },
  "command_buffer_begin_info" => {
    struct: Hayabusa::Graphics::VulkanCommandBufferBeginInfo,
    size: 32,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      pInheritanceInfo: 24
    }
  },
  "semaphore_create_info" => {
    struct: Hayabusa::Graphics::VulkanSemaphoreCreateInfo,
    size: 24,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16
    }
  },
  "semaphore_type_create_info" => {
    struct: Hayabusa::Graphics::VulkanSemaphoreTypeCreateInfo,
    size: 32,
    offsets: {
      sType: 0,
      pNext: 8,
      semaphoreType: 16,
      initialValue: 24
    }
  },
  "timeline_semaphore_submit_info" => {
    struct: Hayabusa::Graphics::VulkanTimelineSemaphoreSubmitInfo,
    size: 48,
    offsets: {
      sType: 0,
      pNext: 8,
      waitSemaphoreValueCount: 16,
      pWaitSemaphoreValues: 24,
      signalSemaphoreValueCount: 32,
      pSignalSemaphoreValues: 40
    }
  },
  "semaphore_wait_info" => {
    struct: Hayabusa::Graphics::VulkanSemaphoreWaitInfo,
    size: 40,
    offsets: {
      sType: 0,
      pNext: 8,
      flags: 16,
      semaphoreCount: 20,
      pSemaphores: 24,
      pValues: 32
    }
  },
  "submit_info" => {
    struct: Hayabusa::Graphics::VulkanSubmitInfo,
    size: 72,
    offsets: {
      sType: 0,
      pNext: 8,
      waitSemaphoreCount: 16,
      pWaitSemaphores: 24,
      pWaitDstStageMask: 32,
      commandBufferCount: 40,
      pCommandBuffers: 48,
      signalSemaphoreCount: 56,
      pSignalSemaphores: 64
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
  "surface_khr" => [FFI.type_size(:uint64)],
  "clear_value" => [16],
  "swapchain_khr" => [FFI.type_size(:uint64)],
  "semaphore" => [FFI.type_size(:uint64)],
  "image" => [FFI.type_size(:uint64)]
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
