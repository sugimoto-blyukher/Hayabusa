# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

class GenerateFfiTest < Minitest::Test
  def test_generated_structs_matches_vk_xml_deterministically
    vk_xml = resolve_vk_xml

    root = File.expand_path("../..", __dir__)
    generator = File.join(root, "bindings", "vulkan", "generate_ffi.rb")
    checked_in = File.join(root, "bindings", "vulkan", "generated_structs.rb")

    Dir.mktmpdir("hayabusa-generate-ffi-") do |tmpdir|
      output = File.join(tmpdir, "generated_structs.rb")
      _stdout, stderr, status = Open3.capture3(RbConfig.ruby, generator, "--input", vk_xml, "--output", output)
      assert status.success?, "generate_ffi.rb failed: #{stderr}"

      generated_bytes = File.binread(output)
      refute_includes generated_bytes, "\r\n", "generated_structs.rb must use LF line endings"
      assert_equal File.binread(checked_in).gsub("\r\n", "\n"), generated_bytes
    end
  end

  private

  def resolve_vk_xml
    headers_root = ENV["VULKAN_HEADERS"]
    if headers_root && !headers_root.empty?
      candidates = [
        File.join(headers_root, "registry", "vk.xml"),
        File.join(headers_root, "share", "vulkan", "registry", "vk.xml")
      ]
      found = candidates.find { |path| File.file?(path) }
      flunk "VULKAN_HEADERS=#{headers_root.inspect} does not contain vk.xml (checked: #{candidates.join(', ')})" unless found
      return found
    end

    debian_default = "/usr/share/vulkan/registry/vk.xml"
    skip "vk.xml not found (set VULKAN_HEADERS or install Vulkan headers)" unless File.file?(debian_default)

    debian_default
  end
end
