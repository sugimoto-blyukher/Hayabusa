# frozen_string_literal: true

require "ffi"
require "minitest/autorun"
require_relative "../../lib/hayabusa/platform/sdl_vulkan_window"

class SDLVulkanWindowTest < Minitest::Test
  def test_rejects_window_and_surface_operations_off_main_thread
    sdl3 = build_fake_sdl3
    instance = FFI::Pointer.new(0x2000)

    init_error = assert_raises(RuntimeError) do
      run_off_main_thread do
        Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: sdl3)
      end
    end
    assert_match(/main thread/, init_error.message)

    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3) do |window|
      [
        -> { window.vulkan_proc_address },
        -> { window.vulkan_instance_extensions },
        -> { window.create_vulkan_surface(instance) },
        -> { window.destroy_vulkan_surface(instance, 0x3000) },
        -> { window.close }
      ].each do |operation|
        error = assert_raises(RuntimeError) { run_off_main_thread(&operation) }
        assert_match(/main thread/, error.message)
      end
    end
  end

  def test_does_not_quit_subsystem_when_init_subsystem_fails
    sdl3 = build_fake_sdl3(init_subsystem: false)

    error = assert_raises(RuntimeError) do
      Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: sdl3)
    end

    assert_match(/SDL_InitSubSystem failed/, error.message)
    assert_equal [:SDL_InitSubSystem], sdl3.calls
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

  def test_rejects_operations_after_close
    sdl3 = build_fake_sdl3
    instance = FFI::Pointer.new(0x2000)
    window = Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: sdl3)
    window.close
    calls_after_close = sdl3.calls.dup

    [
      -> { window.vulkan_proc_address },
      -> { window.vulkan_instance_extensions },
      -> { window.create_vulkan_surface(instance) },
      -> { window.destroy_vulkan_surface(instance, 0x3000) }
    ].each do |operation|
      error = assert_raises(RuntimeError, &operation)
      assert_match(/closed/, error.message)
    end

    assert_equal calls_after_close, sdl3.calls
  end

  def test_close_continues_cleanup_when_destroy_or_unload_raises
    destroy_error_sdl3 = build_fake_sdl3(destroy_window_error: "destroy failed")
    window = Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: destroy_error_sdl3)

    error = assert_raises(RuntimeError) { window.close }
    assert_equal "destroy failed", error.message
    assert_equal(
      %i[
        SDL_InitSubSystem
        SDL_Vulkan_LoadLibrary
        SDL_CreateWindow
        SDL_DestroyWindow
        SDL_Vulkan_UnloadLibrary
        SDL_QuitSubSystem
      ],
      destroy_error_sdl3.calls
    )

    unload_error_sdl3 = build_fake_sdl3(unload_library_error: "unload failed")
    window = Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: unload_error_sdl3)

    error = assert_raises(RuntimeError) { window.close }
    assert_equal "unload failed", error.message
    assert_equal(
      %i[
        SDL_InitSubSystem
        SDL_Vulkan_LoadLibrary
        SDL_CreateWindow
        SDL_DestroyWindow
        SDL_Vulkan_UnloadLibrary
        SDL_QuitSubSystem
      ],
      unload_error_sdl3.calls
    )
  end

  def test_vulkan_proc_address_returns_pointer_and_raises_on_null
    proc_address = FFI::Pointer.new(0x5678)
    sdl3 = build_fake_sdl3(proc_address: proc_address)

    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3) do |window|
      assert_equal proc_address, window.vulkan_proc_address
    end

    null_sdl3 = build_fake_sdl3(proc_address: FFI::Pointer::NULL)
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: null_sdl3) do |window|
      error = assert_raises(RuntimeError) { window.vulkan_proc_address }
      assert_match(/SDL_Vulkan_GetVkGetInstanceProcAddr failed/, error.message)
    end
  end

  def test_vulkan_instance_extensions_reads_string_array_and_raises_on_null
    names = ["VK_KHR_surface", "VK_KHR_xcb_surface"]
    c_strings = names.map { |name| FFI::MemoryPointer.from_string(name) }
    pointer_array = FFI::MemoryPointer.new(:pointer, c_strings.length)
    c_strings.each_with_index { |ptr, index| pointer_array.put_pointer(index * FFI::Pointer.size, ptr) }

    sdl3 = build_fake_sdl3(extensions_pointer: pointer_array, extensions_count: c_strings.length)
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3) do |window|
      assert_equal names, window.vulkan_instance_extensions
    end

    null_sdl3 = build_fake_sdl3(extensions_pointer: FFI::Pointer::NULL, extensions_count: 0)
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: null_sdl3) do |window|
      error = assert_raises(RuntimeError) { window.vulkan_instance_extensions }
      assert_match(/SDL_Vulkan_GetInstanceExtensions failed/, error.message)
    end
  end

  def test_create_and_destroy_vulkan_surface_pass_uint64_handle_directly_and_raise_on_failure
    instance = FFI::Pointer.new(0x2000)
    surface_handle = 0x1234_5678_9abc_def0
    sdl3 = build_fake_sdl3(surface_handle: surface_handle)

    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3) do |window|
      created = window.create_vulkan_surface(instance)
      assert_kind_of Integer, created
      assert_equal surface_handle, created

      window.destroy_vulkan_surface(instance, created)
      assert_equal [[instance, surface_handle, nil]], sdl3.destroyed_surfaces
      assert_kind_of Integer, sdl3.destroyed_surfaces.first[1]
    end

    failing_sdl3 = build_fake_sdl3(create_surface: false)
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: failing_sdl3) do |window|
      error = assert_raises(RuntimeError) { window.create_vulkan_surface(instance) }
      assert_match(/SDL_Vulkan_CreateSurface failed/, error.message)
    end
  end

  private

  def run_off_main_thread(&block)
    Thread.new do
      Thread.current.report_on_exception = false
      block.call
    end.value
  end

  def build_fake_sdl3(
    init_subsystem: true,
    load_library: true,
    window_handle: FFI::Pointer.new(0x1234),
    proc_address: FFI::Pointer.new(0x5678),
    extensions_pointer: FFI::Pointer::NULL,
    extensions_count: 0,
    create_surface: true,
    surface_handle: 0x9000,
    destroy_window_error: nil,
    unload_library_error: nil
  )
    calls = []
    destroyed_surfaces = []
    mod = Module.new
    mod.const_set(:INIT_VIDEO, 0x00000020)
    mod.const_set(:WINDOW_VULKAN, 0x10000000)
    mod.define_singleton_method(:calls) { calls }
    mod.define_singleton_method(:destroyed_surfaces) { destroyed_surfaces }
    mod.define_singleton_method(:SDL_InitSubSystem) do |_flags|
      calls << :SDL_InitSubSystem
      init_subsystem
    end
    mod.define_singleton_method(:SDL_QuitSubSystem) { |_flags| calls << :SDL_QuitSubSystem }
    mod.define_singleton_method(:SDL_Vulkan_LoadLibrary) do |_path|
      calls << :SDL_Vulkan_LoadLibrary
      load_library
    end
    mod.define_singleton_method(:SDL_Vulkan_UnloadLibrary) do
      calls << :SDL_Vulkan_UnloadLibrary
      raise unload_library_error if unload_library_error
    end
    mod.define_singleton_method(:SDL_CreateWindow) do |_title, _width, _height, _flags|
      calls << :SDL_CreateWindow
      window_handle
    end
    mod.define_singleton_method(:SDL_DestroyWindow) do |_window|
      calls << :SDL_DestroyWindow
      raise destroy_window_error if destroy_window_error
    end
    mod.define_singleton_method(:SDL_Vulkan_GetVkGetInstanceProcAddr) do
      calls << :SDL_Vulkan_GetVkGetInstanceProcAddr
      proc_address
    end
    mod.define_singleton_method(:SDL_Vulkan_GetInstanceExtensions) do |count_ptr|
      calls << :SDL_Vulkan_GetInstanceExtensions
      count_ptr.write_uint32(extensions_count)
      extensions_pointer
    end
    mod.define_singleton_method(:SDL_Vulkan_CreateSurface) do |_window, _instance, _allocator, surface_ptr|
      calls << :SDL_Vulkan_CreateSurface
      surface_ptr.write_uint64(surface_handle) if create_surface
      create_surface
    end
    mod.define_singleton_method(:SDL_Vulkan_DestroySurface) do |instance, surface, allocator|
      calls << :SDL_Vulkan_DestroySurface
      destroyed_surfaces << [instance, surface, allocator]
    end
    mod.define_singleton_method(:SDL_GetError) { "stub error" }
    mod
  end
end
