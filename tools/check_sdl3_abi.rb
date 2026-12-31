# frozen_string_literal: true

require "ffi"
require "open3"
require "rbconfig"
require "tmpdir"

sdl3_runtime_loaded = true
begin
  require_relative "../bindings/sdl3/sdl3"
rescue LoadError => error
  # FFI::NotFoundError (< LoadError) indicates a missing symbol in a loaded SDL3 library;
  # only fall back when the shared library itself is unavailable and no explicit path is set.
  raise if error.is_a?(FFI::NotFoundError)

  explicit_library = ENV["HAYABUSA_SDL3_LIBRARY"]
  raise if explicit_library && !explicit_library.empty?
  raise unless defined?(Hayabusa::SDL3) &&
               Hayabusa::SDL3.const_defined?(:INIT_VIDEO, false) &&
               Hayabusa::SDL3.const_defined?(:WINDOW_VULKAN, false)

  sdl3_runtime_loaded = false
end

CONSTANT_CHECKS = {
  "SDL_INIT_VIDEO" => [Hayabusa::SDL3::INIT_VIDEO, 0x00000020],
  "SDL_INIT_AUDIO" => [Hayabusa::SDL3::INIT_AUDIO, 0x00000010],
  "SDL_WINDOW_VULKAN" => [Hayabusa::SDL3::WINDOW_VULKAN, 0x10000000],
  "SDL_WINDOW_RESIZABLE" => [Hayabusa::SDL3::WINDOW_RESIZABLE, 0x00000020],
  "SDL_EVENT_QUIT" => [Hayabusa::SDL3::EVENT_QUIT, 0x100],
  "SDL_EVENT_WINDOW_SHOWN" => [Hayabusa::SDL3::EVENT_WINDOW_SHOWN, 0x202],
  "SDL_EVENT_WINDOW_HIDDEN" => [Hayabusa::SDL3::EVENT_WINDOW_HIDDEN, 0x203],
  "SDL_EVENT_WINDOW_RESIZED" => [Hayabusa::SDL3::EVENT_WINDOW_RESIZED, 0x206],
  "SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED" => [Hayabusa::SDL3::EVENT_WINDOW_PIXEL_SIZE_CHANGED, 0x207],
  "SDL_EVENT_WINDOW_MINIMIZED" => [Hayabusa::SDL3::EVENT_WINDOW_MINIMIZED, 0x209],
  "SDL_EVENT_WINDOW_RESTORED" => [Hayabusa::SDL3::EVENT_WINDOW_RESTORED, 0x20B],
  "SDL_EVENT_WINDOW_CLOSE_REQUESTED" => [Hayabusa::SDL3::EVENT_WINDOW_CLOSE_REQUESTED, 0x210],
  "SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK" => [Hayabusa::SDL3::AUDIO_DEVICE_DEFAULT_PLAYBACK, 0xFFFFFFFF],
  "SDL_AUDIO_U8" => [Hayabusa::SDL3::AUDIO_U8, 0x0008],
  "SDL_AUDIO_S16" => [Hayabusa::SDL3::AUDIO_S16, 0x8010],
  "SDL_AUDIO_S32" => [Hayabusa::SDL3::AUDIO_S32, 0x8020],
  "SDL_AUDIO_F32" => [Hayabusa::SDL3::AUDIO_F32, 0x8120]
}.freeze

TYPE_WIDTH_CHECKS = {
  "sizeof_SDL_InitFlags" => [FFI.type_size(:uint32), 4],
  "sizeof_SDL_WindowFlags" => [FFI.type_size(:uint64), 8],
  "sizeof_bool" => [FFI.type_size(:bool), 1],
  "sizeof_int" => [FFI.type_size(:int), 4],
  "sizeof_VkSurfaceKHR" => [FFI.type_size(:uint64), 8],
  "sizeof_SDL_Event" => [Hayabusa::SDL3::EVENT_SIZE, 128],
  "sizeof_SDL_EventType" => [FFI.type_size(:uint32), 4],
  "sizeof_SDL_WindowID" => [FFI.type_size(:uint32), 4],
  "offsetof_SDL_WindowEvent_type" => [Hayabusa::SDL3::WINDOW_EVENT_TYPE_OFFSET, 0],
  "offsetof_SDL_WindowEvent_windowID" => [Hayabusa::SDL3::WINDOW_EVENT_WINDOW_ID_OFFSET, 16],
  "offsetof_SDL_WindowEvent_data1" => [Hayabusa::SDL3::WINDOW_EVENT_DATA1_OFFSET, 20],
  "offsetof_SDL_WindowEvent_data2" => [Hayabusa::SDL3::WINDOW_EVENT_DATA2_OFFSET, 24],
  "sizeof_SDL_AudioSpec" => [Hayabusa::SDL3::AudioSpec.size, 12],
  "offsetof_SDL_AudioSpec_format" => [Hayabusa::SDL3::AudioSpec.offset_of(:format), 0],
  "offsetof_SDL_AudioSpec_channels" => [Hayabusa::SDL3::AudioSpec.offset_of(:channels), 4],
  "offsetof_SDL_AudioSpec_freq" => [Hayabusa::SDL3::AudioSpec.offset_of(:freq), 8],
  "sizeof_SDL_AudioDeviceID" => [FFI.type_size(:uint32), 4],
  "sizeof_SDL_AudioFormat" => [FFI.type_size(:uint32), 4]
}.freeze

abort "SDL3 64-bit FFI check requires 64-bit pointers, got #{FFI::Pointer.size}" unless FFI::Pointer.size == 8

CONSTANT_CHECKS.merge(TYPE_WIDTH_CHECKS).each do |name, (actual, expected)|
  abort "#{name} is #{actual.inspect}, expected #{expected.inspect}" unless actual == expected
end

puts "SDL3 64-bit FFI constants and scalar widths match the expected ABI"
unless sdl3_runtime_loaded
  puts "Note: SDL3 runtime library was not loaded; checked constants and scalar widths only"
end

headers_root = ENV["SDL3_HEADERS"]
if headers_root && !headers_root.empty?
  cc = ENV["CC"]
  cc = "cc" if cc.nil? || cc.empty?
  Dir.mktmpdir("hayabusa-sdl3-abi-") do |directory|
    executable = File.join(directory, "sdl3_abi_probe#{RbConfig::CONFIG['EXEEXT']}")
    source = File.expand_path("sdl3_abi_probe.c", __dir__)
    include_dir = File.join(headers_root, "include")
    include_dir = headers_root if !File.directory?(File.join(include_dir, "SDL3")) && File.directory?(File.join(headers_root, "SDL3"))

    compiler_args = if File.basename(cc, ".*").casecmp?("cl")
                      [
                        "/nologo",
                        "/we4133",
                        "/I#{include_dir}",
                        source,
                        "/Fo:#{File.join(directory, 'sdl3_abi_probe.obj')}",
                        "/Fe:#{executable}"
                      ]
                    else
                      ["-Werror=incompatible-pointer-types", "-I#{include_dir}", source, "-o", executable]
                    end
    begin
      _stdout, stderr, status = Open3.capture3(cc, *compiler_args)
    rescue Errno::ENOENT => error
      abort "C compiler '#{cc}' not found: #{error.message}"
    end
    abort "C ABI probe compilation failed\n#{stderr}" unless status.success?

    output, stderr, status = Open3.capture3(executable)
    abort "C ABI probe failed\n#{stderr}" unless status.success?

    expected = CONSTANT_CHECKS.merge(TYPE_WIDTH_CHECKS).transform_values { |(actual, _)| actual }
    seen = []
    output.each_line do |line|
      name, value = line.split
      actual = Integer(value, 10)
      expected_value = expected.fetch(name)
      unless actual == expected_value
        abort "#{name} C ABI (#{actual}) differs from Ruby FFI / expected value (#{expected_value})"
      end
      seen << name
    end
    abort "C ABI probe omitted #{(expected.keys - seen).join(', ')}" unless seen.sort == expected.keys.sort
  end
  puts "SDL3 C headers and constants match the Ruby FFI definitions"
else
  puts "Set SDL3_HEADERS to compare against the pinned C headers"
end
