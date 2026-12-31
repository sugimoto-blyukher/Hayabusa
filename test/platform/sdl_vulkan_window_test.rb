# frozen_string_literal: true

require "ffi"
require "minitest/autorun"

begin
  require_relative "../../lib/hayabusa/platform/sdl_vulkan_window"
rescue LoadError
  sdl3_path = File.expand_path("../../bindings/sdl3/sdl3.rb", __dir__)
  sdl3_realpath = File.exist?(sdl3_path) ? File.realpath(sdl3_path) : sdl3_path
  added = []
  [sdl3_realpath, sdl3_path].uniq.each do |path|
    next if $LOADED_FEATURES.include?(path)

    $LOADED_FEATURES << path
    added << path
  end

  begin
    require_relative "../../lib/hayabusa/platform/sdl_vulkan_window"
  ensure
    added.each { |path| $LOADED_FEATURES.delete(path) }
  end
end

class SDLVulkanWindowTest < Minitest::Test
  def test_rejects_initialize_and_close_off_main_thread
    sdl3 = build_fake_sdl3

    init_error = assert_raises(RuntimeError) do
      Thread.new do
        Thread.current.report_on_exception = false
        Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: sdl3)
      end.value
    end
    assert_match(/main thread/, init_error.message)

    window = Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: sdl3)
    begin
      close_error = assert_raises(RuntimeError) do
        Thread.new do
          Thread.current.report_on_exception = false
          window.close
        end.value
      end
      assert_match(/main thread/, close_error.message)
    ensure
      window.close
    end
  end

  def test_rolls_back_only_subsystem_when_vulkan_load_library_fails
    sdl3 = build_fake_sdl3(load_library: false)

    error = assert_raises(RuntimeError) do
      Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: sdl3)
    end

    assert_match(/SDL_Vulkan_LoadLibrary failed/, error.message)
    assert_equal %i[SDL_InitSubSystem SDL_Vulkan_LoadLibrary SDL_QuitSubSystem], sdl3.calls
  end

  def test_rolls_back_in_reverse_order_when_create_window_returns_null
    sdl3 = build_fake_sdl3(window_handle: FFI::Pointer::NULL)

    error = assert_raises(RuntimeError) do
      Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: sdl3)
    end

    assert_match(/SDL_CreateWindow failed/, error.message)
    assert_equal(
      %i[SDL_InitSubSystem SDL_Vulkan_LoadLibrary SDL_CreateWindow SDL_Vulkan_UnloadLibrary SDL_QuitSubSystem],
      sdl3.calls
    )
  end

  def test_close_is_idempotent
    sdl3 = build_fake_sdl3
    window = Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: sdl3)

    window.close
    window.close

    assert_equal(
      %i[
        SDL_InitSubSystem
        SDL_Vulkan_LoadLibrary
        SDL_CreateWindow
        SDL_DestroyWindow
        SDL_Vulkan_UnloadLibrary
        SDL_QuitSubSystem
      ],
      sdl3.calls
    )
  end

  def test_open_closes_window_even_when_block_raises
    sdl3 = build_fake_sdl3

    error = assert_raises(RuntimeError) do
      Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3) do
        raise "boom"
      end
    end

    assert_equal "boom", error.message
    assert_equal(
      %i[
        SDL_InitSubSystem
        SDL_Vulkan_LoadLibrary
        SDL_CreateWindow
        SDL_DestroyWindow
        SDL_Vulkan_UnloadLibrary
        SDL_QuitSubSystem
      ],
      sdl3.calls
    )
  end

  private

  def build_fake_sdl3(load_library: true, window_handle: FFI::Pointer.new(0x1234))
    calls = []
    mod = Module.new
    mod.const_set(:INIT_VIDEO, 0x00000020)
    mod.const_set(:WINDOW_VULKAN, 0x10000000)
    mod.define_singleton_method(:calls) { calls }
    mod.define_singleton_method(:SDL_InitSubSystem) do |_flags|
      calls << :SDL_InitSubSystem
      true
    end
    mod.define_singleton_method(:SDL_QuitSubSystem) { |_flags| calls << :SDL_QuitSubSystem }
    mod.define_singleton_method(:SDL_Vulkan_LoadLibrary) do |_path|
      calls << :SDL_Vulkan_LoadLibrary
      load_library
    end
    mod.define_singleton_method(:SDL_Vulkan_UnloadLibrary) { calls << :SDL_Vulkan_UnloadLibrary }
    mod.define_singleton_method(:SDL_CreateWindow) do |_title, _width, _height, _flags|
      calls << :SDL_CreateWindow
      window_handle
    end
    mod.define_singleton_method(:SDL_DestroyWindow) { |_window| calls << :SDL_DestroyWindow }
    mod.define_singleton_method(:SDL_GetError) { "stub error" }
    mod
  end
end
