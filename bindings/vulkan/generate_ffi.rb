# frozen_string_literal: true

require "digest"
require "fileutils"
require "optparse"
require "rexml/document"

PINNED_VULKAN_HEADERS_VERSION = "v1.4.309"
PINNED_VK_XML_SHA256 = "1adbeb17c00be04771aac41bbb33850ff83c3503b42dcb2a25a96b4fd79c7e07"

STRUCT_NAMES = %w[
  VkApplicationInfo
  VkInstanceCreateInfo
  VkExtensionProperties
  VkPhysicalDeviceFeatures
  VkPhysicalDeviceFeatures2
  VkPhysicalDeviceVulkan12Features
  VkDeviceQueueCreateInfo
  VkDeviceCreateInfo
  VkExtent2D
  VkOffset2D
  VkRect2D
  VkSurfaceCapabilitiesKHR
  VkSurfaceFormatKHR
  VkSwapchainCreateInfoKHR
  VkPresentInfoKHR
  VkComponentMapping
  VkImageSubresourceRange
  VkImageViewCreateInfo
  VkAttachmentDescription
  VkAttachmentReference
  VkSubpassDescription
  VkSubpassDependency
  VkRenderPassCreateInfo
  VkRenderPassBeginInfo
  VkFramebufferCreateInfo
  VkShaderModuleCreateInfo
  VkPipelineShaderStageCreateInfo
  VkPipelineVertexInputStateCreateInfo
  VkPipelineInputAssemblyStateCreateInfo
  VkViewport
  VkPipelineViewportStateCreateInfo
  VkPipelineRasterizationStateCreateInfo
  VkPipelineMultisampleStateCreateInfo
  VkPipelineColorBlendAttachmentState
  VkPipelineColorBlendStateCreateInfo
  VkPipelineDynamicStateCreateInfo
  VkPipelineLayoutCreateInfo
  VkGraphicsPipelineCreateInfo
  VkCommandPoolCreateInfo
  VkCommandBufferAllocateInfo
  VkCommandBufferBeginInfo
  VkSemaphoreCreateInfo
  VkSemaphoreTypeCreateInfo
  VkTimelineSemaphoreSubmitInfo
  VkSemaphoreWaitInfo
  VkSubmitInfo
  VkMemoryType
  VkMemoryHeap
  VkPhysicalDeviceMemoryProperties
  VkMemoryRequirements
  VkMemoryAllocateInfo
  VkMappedMemoryRange
  VkBufferCreateInfo
  VkBufferCopy
  VkOffset3D
  VkExtent3D
  VkImageSubresourceLayers
  VkBufferImageCopy
  VkImageCreateInfo
  VkImageMemoryBarrier
  VkSamplerCreateInfo
  VkDescriptorSetLayoutBinding
  VkDescriptorSetLayoutCreateInfo
  VkDescriptorPoolSize
  VkDescriptorPoolCreateInfo
  VkDescriptorSetAllocateInfo
  VkDescriptorBufferInfo
  VkDescriptorImageInfo
  VkWriteDescriptorSet
  VkPushConstantRange
  VkVertexInputBindingDescription
  VkVertexInputAttributeDescription
  VkStencilOpState
  VkPipelineDepthStencilStateCreateInfo
].freeze

SCALAR_TYPES = {
  "char" => ":char",
  "uint8_t" => ":uint8",
  "uint32_t" => ":uint32",
  "int32_t" => ":int32",
  "uint64_t" => ":uint64",
  "int64_t" => ":int64",
  "float" => ":float",
  "double" => ":double",
  "size_t" => ":size_t",
  "VkDeviceSize" => ":uint64",
  "VkFlags64" => ":uint64"
}.freeze

def struct_class_name(struct_name)
  "Vulkan#{struct_name.delete_prefix('Vk')}"
end

def vulkan_api?(element)
  api = element.attributes["api"]
  api.nil? || api.split(",").include?("vulkan")
end

def resolve_aliases(values, aliases)
  aliases.each_key do |name|
    target = name
    visited = {}
    while (next_target = aliases[target]) && !visited[target]
      visited[target] = true
      target = next_target
    end
    values[name] ||= values[target] if values.key?(target)
  end
end

def load_enum_values(document)
  values = {}
  aliases = {}
  document.elements.each("/registry/enums/enum") do |enum_el|
    next unless vulkan_api?(enum_el)

    name = enum_el.attributes["name"]
    next unless name

    if (value = enum_el.attributes["value"]) && value.match?(/\A\d+\z/)
      values[name] = value.to_i
    elsif (target = enum_el.attributes["alias"])
      aliases[name] = target
    end
  end
  resolve_aliases(values, aliases)
  values
end

def load_vk_type_mappings(document)
  mappings = {
    "VkBool32" => ":uint32",
    "VkResult" => ":int32",
    "VkStructureType" => ":uint32"
  }
  aliases = {}
  document.elements.each("/registry/types/type") do |type_el|
    next unless vulkan_api?(type_el)

    category = type_el.attributes["category"]
    name = type_el.attributes["name"] || type_el.elements["name"]&.text
    next unless name

    if (target = type_el.attributes["alias"])
      aliases[name] = target if %w[enum bitmask handle].include?(category)
      next
    end

    underlying = type_el.elements["type"]&.text
    case category
    when "enum"
      mappings[name] ||= ":uint32"
    when "bitmask"
      if underlying == "VkFlags"
        mappings[name] = ":uint32"
      elsif underlying == "VkFlags64"
        mappings[name] = ":uint64"
      end
    when "handle"
      if underlying == "VK_DEFINE_HANDLE"
        mappings[name] = ":pointer"
      elsif underlying == "VK_DEFINE_NON_DISPATCHABLE_HANDLE"
        mappings[name] = ":uint64"
      end
    end
  end
  resolve_aliases(mappings, aliases)
  mappings
end

def resolve_array_length(member, declaration, enum_values, struct_name, field_name)
  name_end = declaration.index("</name>")
  abort "missing </name> in #{struct_name}.#{field_name}" unless name_end

  suffix = declaration[(name_end + "</name>".length)..].strip
  return nil if suffix.empty?

  enum_el = member.elements["enum"]
  if enum_el && suffix.match?(/\A\[<enum>[^<]+<\/enum>\]\z/)
    enum_name = enum_el.text.strip
    return enum_values.fetch(enum_name) do
      abort "unresolved array enum #{enum_name} in #{struct_name}.#{field_name}"
    end
  end

  if (match = suffix.match(/\A\[(\d+)\]\z/))
    return match[1].to_i
  end

  abort "unsupported array field in #{struct_name}.#{field_name}: #{suffix}"
end

def order_structs(struct_names, dependencies)
  ordered = []
  state = {}
  visit = lambda do |name|
    case state[name]
    when :done
      return
    when :visiting
      abort "cyclic struct dependency involving #{name}"
    end

    state[name] = :visiting
    dependencies.fetch(name).each { |dep| visit.call(dep) }
    state[name] = :done
    ordered << name
  end
  struct_names.each { |name| visit.call(name) }
  ordered
end

def run_cli(argv = ARGV)
  options = { output: File.expand_path("generated_structs.rb", __dir__) }
  OptionParser.new do |parser|
    parser.on("--input PATH", "Vulkan-Headers registry/vk.xml") { |value| options[:input] = value }
    parser.on("--output PATH", "Generated Ruby FFI declarations") { |value| options[:output] = value }
  end.parse!(argv)

  unless options[:input]
    headers_root = ENV["VULKAN_HEADERS"]
    abort "set VULKAN_HEADERS or pass --input PATH" unless headers_root

    upstream_registry = File.join(headers_root, "registry/vk.xml")
    debian_registry = File.join(headers_root, "share/vulkan/registry/vk.xml")
    options[:input] = File.file?(upstream_registry) ? upstream_registry : debian_registry
  end

  document = REXML::Document.new(File.read(options[:input]))
  enum_values = load_enum_values(document)
  vk_type_mappings = load_vk_type_mappings(document)

  struct_set = STRUCT_NAMES.to_h { |name| [name, true] }
  struct_elements = {}
  document.elements.each("/registry/types/type[@category='struct']") do |type_el|
    next unless vulkan_api?(type_el)

    name = type_el.attributes["name"]
    struct_elements[name] = type_el if struct_set[name]
  end

  members_by_struct = {}
  dependencies = {}

  STRUCT_NAMES.each do |struct_name|
    element = struct_elements[struct_name] || abort("#{struct_name} missing from #{options[:input]}")
    deps = []
    members = element.get_elements("member").select { |member| vulkan_api?(member) }.map do |member|
      name = member.elements["name"].text
      declared_type = member.elements["type"].text
      declaration = member.children
        .reject { |node| node.is_a?(REXML::Element) && node.name == "comment" }
        .map(&:to_s)
        .join

      array_length = resolve_array_length(member, declaration, enum_values, struct_name, name)
      ffi_type = if declaration.include?("*")
                   ":pointer"
                 elsif struct_set[declared_type]
                   deps << declared_type unless deps.include?(declared_type)
                   struct_class_name(declared_type)
                 elsif SCALAR_TYPES.key?(declared_type)
                   SCALAR_TYPES.fetch(declared_type)
                 elsif vk_type_mappings.key?(declared_type)
                   vk_type_mappings.fetch(declared_type)
                 else
                   abort "unsupported ABI field in #{struct_name}.#{name} (#{declared_type})"
                 end

      formatted_type = array_length ? "[#{ffi_type}, #{array_length}]" : ffi_type
      [name, formatted_type]
    end

    members_by_struct[struct_name] = members
    dependencies[struct_name] = deps
  end

  ordered_structs = order_structs(STRUCT_NAMES, dependencies)

  input_sha256 = Digest::SHA256.file(options[:input]).hexdigest
  source_label = if input_sha256 == PINNED_VK_XML_SHA256
                   "Vulkan-Headers #{PINNED_VULKAN_HEADERS_VERSION} registry/vk.xml"
                 else
                   "vk.xml (non-pinned input)"
                 end

  FileUtils.mkdir_p(File.dirname(options[:output]))
  File.open(options[:output], "wb") do |file|
    file.puts "# Generated by bindings/vulkan/generate_ffi.rb from #{source_label}."
    file.puts "# Source vk.xml SHA-256: #{input_sha256}"
    file.puts "# Do not edit this file directly."
    file.puts "require \"ffi\""
    file.puts
    file.puts "module Hayabusa"
    file.puts "  module Graphics"
    ordered_structs.each do |struct_name|
      class_name = struct_class_name(struct_name)
      file.puts "    class #{class_name} < FFI::Struct"
      file.puts "      layout("
      members_by_struct.fetch(struct_name).each do |name, type|
        file.puts "        :#{name}, #{type},"
      end
      file.puts "      )"
      file.puts "    end"
      file.puts
    end
    file.puts "  end"
    file.puts "end"
  end
end

run_cli if __FILE__ == $PROGRAM_NAME
