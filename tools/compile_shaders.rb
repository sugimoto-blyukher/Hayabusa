# frozen_string_literal: true

require "open3"
require "optparse"
require "rbconfig"

SPIRV_MAGIC = 0x07230203
SHADER_PATTERNS = %w[*.vert *.frag].freeze
COMPILER_CANDIDATES = %w[glslangValidator glslang glslc].freeze

def find_executable(name)
  exeext = RbConfig::CONFIG["EXEEXT"]
  ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).each do |dir|
    next if dir.empty?

    candidate = File.join(dir, "#{name}#{exeext}")
    return candidate if File.file?(candidate) && File.executable?(candidate)
  end
  nil
end

def resolve_compiler
  env_path = ENV["GLSLANG_VALIDATOR"]
  if env_path && !env_path.empty?
    abort "GLSLANG_VALIDATOR=#{env_path.inspect} is not executable" unless File.file?(env_path) && File.executable?(env_path)

    return env_path
  end

  COMPILER_CANDIDATES.each do |candidate|
    found = find_executable(candidate)
    return found if found
  end

  abort "No SPIR-V compiler found (set GLSLANG_VALIDATOR or install glslangValidator / glslang / glslc)"
end

def validate_spv!(spv_path)
  abort "Missing compiled SPIR-V shader: #{spv_path}" unless File.file?(spv_path)

  bytes = File.binread(spv_path)
  if bytes.bytesize < 20 || !(bytes.bytesize % 4).zero?
    abort "Invalid SPIR-V byte size (#{bytes.bytesize}) in #{spv_path}"
  end

  magic = bytes.unpack1("V")
  unless magic == SPIRV_MAGIC
    abort format("Invalid SPIR-V magic 0x%08x (expected 0x%08x) in %s", magic, SPIRV_MAGIC, spv_path)
  end

  bytes.bytesize
end

def compile_shader(compiler, source_path, output_path)
  args = if File.basename(compiler, ".*").casecmp?("glslc")
           ["--target-env=vulkan1.2", "-o", output_path, source_path]
         else
           ["-V", "--target-env", "vulkan1.2", "-o", output_path, source_path]
         end

  stdout, stderr, status = Open3.capture3(compiler, *args)
  unless status.success?
    details = [stdout, stderr].reject(&:empty?).join("\n")
    abort "Failed to compile #{source_path} with #{compiler}:\n#{details}"
  end
end

def run_cli(argv = ARGV)
  check_only = false
  parser = OptionParser.new do |opts|
    opts.on("--check", "Verify existing .spv files without invoking a compiler") { check_only = true }
  end
  begin
    parser.parse!(argv)
  rescue OptionParser::ParseError => e
    abort "#{e.message}\n#{parser}"
  end
  abort "Unexpected arguments: #{argv.join(' ')}\n#{parser}" unless argv.empty?

  root = File.expand_path("..", __dir__)
  shaders_dir = File.join(root, "shaders")
  sources = SHADER_PATTERNS.flat_map { |pattern| Dir.glob(File.join(shaders_dir, pattern)) }.sort
  abort "No shaders found in #{shaders_dir}" if sources.empty?

  compiler = check_only ? nil : resolve_compiler

  sources.each do |source_path|
    spv_path = "#{source_path}.spv"
    compile_shader(compiler, source_path, spv_path) unless check_only
    byte_size = validate_spv!(spv_path)
    relative_spv = spv_path.delete_prefix("#{root}/")
    action = check_only ? "Checked" : "Compiled"
    puts "#{action} #{relative_spv} (#{byte_size} bytes)"
  end
end

run_cli if __FILE__ == $PROGRAM_NAME
