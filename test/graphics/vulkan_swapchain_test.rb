# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/hayabusa/graphics/vulkan_swapchain"

class VulkanSwapchainTest < Minitest::Test
  Swapchain = Hayabusa::Graphics::VulkanSwapchain

  def build_capabilities(
    min_images: 2,
    max_images: 8,
    current: [640, 480],
    min_extent: [1, 1],
    max_extent: [4096, 4096]
  )
    caps = Hayabusa::Graphics::VulkanSurfaceCapabilitiesKHR.new
    caps[:minImageCount] = min_images
    caps[:maxImageCount] = max_images
    caps[:currentExtent][:width] = current[0]
    caps[:currentExtent][:height] = current[1]
    caps[:minImageExtent][:width] = min_extent[0]
    caps[:minImageExtent][:height] = min_extent[1]
    caps[:maxImageExtent][:width] = max_extent[0]
    caps[:maxImageExtent][:height] = max_extent[1]
    caps
  end

  def test_choose_surface_format_prefers_b8g8r8a8_srgb_nonlinear
    fallback = { format: 44, color_space: 0 }
    wrong_space = { format: Swapchain::VK_FORMAT_B8G8R8A8_SRGB, color_space: 1 }
    preferred = {
      format: Swapchain::VK_FORMAT_B8G8R8A8_SRGB,
      color_space: Swapchain::VK_COLOR_SPACE_SRGB_NONLINEAR_KHR
    }

    assert_equal preferred, Swapchain.choose_surface_format([fallback, wrong_space, preferred])
    assert_equal fallback, Swapchain.choose_surface_format([fallback, wrong_space])
    assert_raises(Hayabusa::Graphics::VulkanError) { Swapchain.choose_surface_format([]) }
  end

  def test_choose_present_mode_prefers_fifo
    assert_equal Swapchain::VK_PRESENT_MODE_FIFO_KHR, Swapchain.choose_present_mode([0, 1, 2, 3])
    assert_equal 3, Swapchain.choose_present_mode([3, 1])
    assert_raises(Hayabusa::Graphics::VulkanError) { Swapchain.choose_present_mode([]) }
  end

  def test_choose_extent_uses_fixed_extent_or_clamps_special_value
    fixed_caps = build_capabilities(current: [800, 600])
    assert_equal [800, 600], Swapchain.choose_extent(fixed_caps, 1280, 720)

    minimized_caps = build_capabilities(current: [0, 0])
    assert_equal [0, 0], Swapchain.choose_extent(minimized_caps, 640, 480)

    special = Swapchain::UINT32_MAX
    dynamic_caps = build_capabilities(
      current: [special, special],
      min_extent: [320, 240],
      max_extent: [1920, 1080]
    )
    assert_equal [1280, 720], Swapchain.choose_extent(dynamic_caps, 1280, 720)
    assert_equal [320, 1080], Swapchain.choose_extent(dynamic_caps, 100, 2000)

    partial_width_caps = build_capabilities(
      current: [special, 500],
      min_extent: [320, 240],
      max_extent: [1920, 1080]
    )
    assert_equal [1920, 500], Swapchain.choose_extent(partial_width_caps, 2500, 999)

    partial_height_caps = build_capabilities(
      current: [640, special],
      min_extent: [320, 240],
      max_extent: [1920, 1080]
    )
    assert_equal [640, 240], Swapchain.choose_extent(partial_height_caps, 999, 100)
  end

  def test_choose_image_count_adds_one_and_respects_max_limit
    assert_equal 3, Swapchain.choose_image_count(build_capabilities(min_images: 2, max_images: 8))
    assert_equal 3, Swapchain.choose_image_count(build_capabilities(min_images: 3, max_images: 3))
    assert_equal 4, Swapchain.choose_image_count(build_capabilities(min_images: 3, max_images: 0))
  end
end
