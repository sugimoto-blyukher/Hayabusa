# frozen_string_literal: true

require "json"
require "optparse"

UNSERIALIZABLE = Object.new.freeze
SKIP_TYPES = [BasicObject, Object, Kernel].freeze
LIFECYCLE_HOOKS = %i[initialize initialize_copy initialize_dup initialize_clone].freeze
KNOWN_TYPE_PATHS = %w[
  DXRuby
  Window
  Image
  Sprite
  Font
  Sound
  SoundEffect
  Input
  RenderTarget
  Shader
  Shader::Core
  DXRubyError
].freeze

options = { output: nil }
parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby tools/dxruby/dump_runtime_api.rb [--output PATH]"
  opts.on("-o", "--output PATH", "Write JSON output to PATH instead of stdout") do |path|
    options[:output] = path
  end
  opts.on("-h", "--help", "Show this help") do
    puts opts
    exit 0
  end
end

begin
  parser.parse!(ARGV)
rescue OptionParser::ParseError => e
  warn e.message
  warn parser.banner
  exit 1
end

def own_autoload?(mod, name)
  # Module#autoload? gained its 2nd (inherit) argument in Ruby 2.7; Ruby 2.6 only accepts 1.
  if Module.instance_method(:autoload?).arity == 1
    mod.const_defined?(name, false) && mod.autoload?(name)
  else
    mod.autoload?(name, false)
  end
end

def resolve_constant_path(path)
  current = Object
  path.split("::").each do |segment|
    return nil unless current.is_a?(Module)
    return nil if own_autoload?(current, segment)
    return nil unless current.const_defined?(segment, false)

    current = current.const_get(segment, false)
  end
  current
rescue NameError
  nil
end

def serialize_value(val, depth = 0)
  case val
  when Integer, TrueClass, FalseClass, NilClass
    val
  when Float
    val.finite? ? val : UNSERIALIZABLE
  when String
    if val.encoding == Encoding::UTF_8
      val.scrub
    else
      val.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
    end
  when Symbol
    val.to_s
  when Array
    return UNSERIALIZABLE if depth >= 2 || val.size > 64

    val.map do |elem|
      converted = serialize_value(elem, depth + 1)
      return UNSERIALIZABLE if converted.equal?(UNSERIALIZABLE)

      converted
    end
  else
    UNSERIALIZABLE
  end
end

def public_constant_value(val)
  converted = serialize_value(val)
  converted.equal?(UNSERIALIZABLE) ? nil : converted
end

def serialize_parameters(params)
  params.map { |param| param[0].to_s }
end

def entry_display_name(entry)
  entry[:mod].name || entry[:aliases].min || "(anonymous)"
end

def register_type(mod, path_label, types_by_id, queue)
  return unless mod.is_a?(Module)
  return if SKIP_TYPES.include?(mod)

  entry = types_by_id[mod.object_id]
  unless entry
    entry = { mod: mod, aliases: [] }
    types_by_id[mod.object_id] = entry
    queue << mod
  end

  if path_label && path_label != mod.name && !entry[:aliases].include?(path_label)
    entry[:aliases] << path_label
  end
end

begin
  before_constants = Object.constants
  require "dxruby"
  after_constants = Object.constants
rescue LoadError => e
  warn "Failed to load dxruby (#{e.message}). Run this script with 32-bit Ruby 2.6 + dxruby 1.4.6 installed."
  exit 1
rescue StandardError => e
  warn "Unexpected error while loading dxruby (#{e.class}: #{e.message})."
  exit 1
end

top_level_added = (after_constants - before_constants).sort
dxruby_version = defined?(Gem) ? Gem.loaded_specs["dxruby"]&.version&.to_s : nil

metadata = {
  "ruby_version" => RUBY_VERSION,
  "ruby_platform" => RUBY_PLATFORM,
  "pointer_bits" => [0].pack("J").bytesize * 8,
  "dxruby_version" => dxruby_version,
  "captured_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ")
}

types_by_id = {}
queue = []
constants = []

KNOWN_TYPE_PATHS.each do |path|
  val = resolve_constant_path(path)
  register_type(val, path, types_by_id, queue) if val.is_a?(Module)
end

top_level_added.each do |sym|
  next if own_autoload?(Object, sym)

  val = begin
    Object.const_get(sym)
  rescue NameError
    next
  end

  if val.is_a?(Module)
    register_type(val, sym.to_s, types_by_id, queue)
  else
    constants << {
      "owner" => "Object",
      "name" => sym.to_s,
      "value_class" => val.class.name,
      "value" => public_constant_value(val)
    }
  end
end

until queue.empty?
  mod = queue.shift
  owner_name = entry_display_name(types_by_id[mod.object_id])

  mod.constants(false).sort.each do |sym|
    next if own_autoload?(mod, sym)

    val = begin
      mod.const_get(sym, false)
    rescue NameError
      next
    end

    if val.is_a?(Module)
      register_type(val, "#{owner_name}::#{sym}", types_by_id, queue)
    else
      constants << {
        "owner" => owner_name,
        "name" => sym.to_s,
        "value_class" => val.class.name,
        "value" => public_constant_value(val)
      }
    end
  end
end

sorted_entries = types_by_id.values.sort_by { |entry| entry_display_name(entry) }

types = []
methods = []
private_hooks = []

sorted_entries.each do |entry|
  mod = entry[:mod]
  type_name = entry_display_name(entry)
  is_class = mod.is_a?(Class)

  types << {
    "name" => type_name,
    "aliases" => entry[:aliases].sort,
    "kind" => is_class ? "class" : "module",
    "superclass" => is_class ? mod.superclass&.name : nil,
    "ancestors" => mod.ancestors.map(&:name).compact
  }

  mod.singleton_methods(false).sort.each do |sym|
    m = mod.method(sym)
    methods << {
      "owner" => type_name,
      "scope" => "singleton",
      "name" => sym.to_s,
      "arity" => m.arity,
      "parameters" => serialize_parameters(m.parameters)
    }
  end

  mod.instance_methods(false).sort.each do |sym|
    next if is_class && LIFECYCLE_HOOKS.include?(sym)

    m = mod.instance_method(sym)
    methods << {
      "owner" => type_name,
      "scope" => "instance",
      "name" => sym.to_s,
      "arity" => m.arity,
      "parameters" => serialize_parameters(m.parameters)
    }
  end

  if is_class
    # C extensions sometimes register initialize/initialize_copy with rb_define_method
    # (public) instead of rb_define_private_method, so check both visibilities here.
    defined_hooks = mod.private_instance_methods(false) | mod.instance_methods(false)
    LIFECYCLE_HOOKS.each do |hook|
      next unless defined_hooks.include?(hook)

      m = mod.instance_method(hook)
      private_hooks << {
        "owner" => type_name,
        "name" => hook.to_s,
        "arity" => m.arity,
        "parameters" => serialize_parameters(m.parameters)
      }
    end
  end
end

constants.sort_by! { |item| [item["owner"], item["name"]] }

payload = {
  "metadata" => metadata,
  "top_level_constants" => top_level_added.map(&:to_s),
  "types" => types,
  "methods" => methods,
  "private_hooks" => private_hooks,
  "constants" => constants
}

json_text = JSON.pretty_generate(payload) + "\n"

if options[:output]
  begin
    # Binary UTF-8 avoids LF->CRLF conversion and CP932 transcoding errors on Windows.
    File.open(options[:output], "wb:UTF-8") { |f| f.write(json_text) }
  rescue SystemCallError => e
    warn "Failed to write #{options[:output]}: #{e.message}"
    exit 1
  end
else
  $stdout.write(json_text)
end
