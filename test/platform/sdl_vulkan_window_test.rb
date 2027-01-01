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
        -> { window.closed? },
        -> { window.window_id },
        -> { window.pixel_size },
        -> { window.resize(800, 600) },
        -> { window.poll_events },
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

  def test_initialize_rejects_non_positive_dimensions_before_init_subsystem
    sdl3 = build_fake_sdl3

    assert_raises(ArgumentError) do
      Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 0, height: 480, sdl3: sdl3)
    end
    assert_raises(ArgumentError) do
      Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: -1, sdl3: sdl3)
    end

    assert_equal [], sdl3.calls
  end

  def test_rolls_back_in_reverse_order_when_get_window_id_returns_zero
    sdl3 = build_fake_sdl3(window_id: 0)

    error = assert_raises(RuntimeError) do
      Hayabusa::Platform::SDLVulkanWindow.new(title: "Test", width: 640, height: 480, sdl3: sdl3)
    end

    assert_match(/SDL_GetWindowID failed/, error.message)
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
    refute window.closed?
    window.close
    assert window.closed?
    calls_after_close = sdl3.calls.dup

    [
      -> { window.window_id },
      -> { window.pixel_size },
      -> { window.resize(800, 600) },
      -> { window.poll_events },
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

  def test_resizable_flag_combines_window_vulkan_and_resizable_flags
    fixed_sdl3 = build_fake_sdl3
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Fixed", width: 640, height: 480, sdl3: fixed_sdl3) do |window|
      assert_equal 42, window.window_id
      assert_equal [fixed_sdl3::WINDOW_VULKAN], fixed_sdl3.window_flags
    end

    resizable_sdl3 = build_fake_sdl3
    Hayabusa::Platform::SDLVulkanWindow.open(
      title: "Resizable",
      width: 640,
      height: 480,
      resizable: true,
      sdl3: resizable_sdl3
    ) do
      assert_equal [resizable_sdl3::WINDOW_VULKAN | resizable_sdl3::WINDOW_RESIZABLE], resizable_sdl3.window_flags
    end
  end

  def test_pixel_size_returns_pixel_dimensions_and_raises_on_failure
    sdl3 = build_fake_sdl3(pixel_size: [1920, 1080])
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 960, height: 540, sdl3: sdl3) do |window|
      assert_equal [1920, 1080], window.pixel_size
    end

    failing_sdl3 = build_fake_sdl3(get_pixel_size: false)
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: failing_sdl3) do |window|
      error = assert_raises(RuntimeError) { window.pixel_size }
      assert_match(/SDL_GetWindowSizeInPixels failed/, error.message)
    end
  end

  def test_resize_validates_positive_integers_and_raises_on_sdl_failure
    sdl3 = build_fake_sdl3
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3) do |window|
      window.resize(1024, 768)
      assert_equal [[1024, 768]], sdl3.resized_to

      assert_raises(ArgumentError) { window.resize(0, 480) }
      assert_raises(ArgumentError) { window.resize(640, -1) }
      assert_raises(ArgumentError) { window.resize(640.5, 480) }
    end

    failing_sdl3 = build_fake_sdl3(set_window_size: false)
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: failing_sdl3) do |window|
      error = assert_raises(RuntimeError) { window.resize(800, 600) }
      assert_match(/SDL_SetWindowSize failed/, error.message)
    end
  end

  def test_poll_events_filters_and_yields_or_returns_tuples
    sample_events = lambda do |mod|
      [
        { type: mod::EVENT_WINDOW_RESIZED, window_id: 99, data1: 111, data2: 222 },
        { type: mod::EVENT_WINDOW_RESIZED, window_id: 42, data1: 800, data2: 600 },
        { type: mod::EVENT_WINDOW_PIXEL_SIZE_CHANGED, window_id: 42, data1: 1600, data2: 1200 },
        { type: mod::EVENT_WINDOW_MINIMIZED, window_id: 42 },
        { type: mod::EVENT_WINDOW_RESTORED, window_id: 42 },
        { type: mod::EVENT_WINDOW_CLOSE_REQUESTED, window_id: 42 },
        { type: mod::EVENT_QUIT }
      ]
    end

    sdl3_array = build_fake_sdl3(window_id: 42)
    sdl3_array.queued_events.concat(sample_events.call(sdl3_array))
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3_array) do |window|
      assert_equal(
        [
          [:resized, 800, 600],
          [:resized, 1600, 1200],
          [:minimized],
          [:restored],
          [:quit],
          [:quit]
        ],
        window.poll_events
      )
      assert_equal [], window.poll_events
    end

    sdl3_block = build_fake_sdl3(window_id: 42)
    sdl3_block.queued_events.concat(sample_events.call(sdl3_block))
    yielded = []
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3_block) do |window|
      result = window.poll_events { |kind, data1, data2| yielded << [kind, data1, data2] }
      assert_nil result
    end
    assert_equal(
      [
        [:resized, 800, 600],
        [:resized, 1600, 1200],
        [:minimized, nil, nil],
        [:restored, nil, nil],
        [:quit, nil, nil],
        [:quit, nil, nil]
      ],
      yielded
    )
  end

  def test_keyboard_events_filter_window_and_repeat
    sdl3 = build_fake_sdl3
    sdl3.queued_events.concat([
      { type: sdl3::EVENT_KEY_DOWN, window_id: 99, scancode: 4 },
      { type: sdl3::EVENT_KEY_DOWN, window_id: 42, scancode: 4 },
      { type: sdl3::EVENT_KEY_DOWN, window_id: 42, scancode: 4, repeat: 1 },
      { type: sdl3::EVENT_KEY_UP, window_id: 42, scancode: 4 },
      { type: sdl3::EVENT_WINDOW_FOCUS_LOST, window_id: 42 }
    ])
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3) do |window|
      assert_equal [[:key_down, 4], [:key_up, 4], [:focus_lost]], window.poll_events
    end
  end

  def test_cursor_replacement_releases_old_cursor_and_preserves_it_on_failure
    sdl3 = build_fake_sdl3
    destroyed = []
    sdl3.define_singleton_method(:SDL_CreateSystemCursor) { |shape| FFI::Pointer.new(shape + 1) }
    sdl3.define_singleton_method(:SDL_SetCursor) { |cursor| cursor.address != 3 }
    sdl3.define_singleton_method(:SDL_DestroyCursor) { |cursor| destroyed << cursor.address }
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3) do |window|
      window.set_cursor(0)
      assert_raises(RuntimeError) { window.set_cursor(2) }
      assert_equal [3], destroyed
      window.set_cursor(1)
      assert_equal [3, 1], destroyed
    end
    assert_equal [3, 1, 2], destroyed
  end

  def test_mouse_events_and_cursor_operations
    sdl3 = build_fake_sdl3
    sdl3.queued_events.concat([
      { type: sdl3::EVENT_MOUSE_MOTION, window_id: 99, x: 7, y: 9 },
      { type: sdl3::EVENT_MOUSE_MOTION, window_id: 42, x: 7.5, y: 9.5 },
      { type: sdl3::EVENT_MOUSE_BUTTON_DOWN, window_id: 42, button: 1, x: 10, y: 20 },
      { type: sdl3::EVENT_MOUSE_BUTTON_UP, window_id: 42, button: 1, x: 11, y: 21 },
      { type: sdl3::EVENT_MOUSE_WHEEL, window_id: 42, y: 2.0, direction: 1, mouse_x: 12, mouse_y: 22 }
    ])
    Hayabusa::Platform::SDLVulkanWindow.open(title: "Test", width: 640, height: 480, sdl3: sdl3) do |window|
      assert_equal [[:mouse_motion, 7.5, 9.5], [:mouse_down, 1, 10, 20], [:mouse_up, 1, 11, 21],
                    [:mouse_wheel, -2.0, 12, 22]],
                   window.poll_events
      window.set_mouse_pos(12, 34)
      window.mouse_visible = false
      window.mouse_visible = true
      assert_includes sdl3.calls, [:warp_mouse, 12, 34]
      assert_includes sdl3.calls, :hide_cursor
      assert_includes sdl3.calls, :show_cursor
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
    window_id: 42,
    pixel_size: [640, 480],
    get_pixel_size: true,
    set_window_size: true,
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
    window_flags = []
    resized_to = []
    queued_events = []
    mod = Module.new
    mod.const_set(:INIT_VIDEO, 0x00000020)
    mod.const_set(:WINDOW_VULKAN, 0x10000000)
    mod.const_set(:WINDOW_RESIZABLE, 0x00000020)
    mod.const_set(:EVENT_QUIT, 0x100)
    mod.const_set(:EVENT_KEY_DOWN, 0x300)
    mod.const_set(:EVENT_KEY_UP, 0x301)
    mod.const_set(:EVENT_MOUSE_MOTION, 0x400)
    mod.const_set(:EVENT_MOUSE_BUTTON_DOWN, 0x401)
    mod.const_set(:EVENT_MOUSE_BUTTON_UP, 0x402)
    mod.const_set(:EVENT_MOUSE_WHEEL, 0x403)
    mod.const_set(:MOUSE_MOTION_X_OFFSET, 28)
    mod.const_set(:MOUSE_MOTION_Y_OFFSET, 32)
    mod.const_set(:MOUSE_BUTTON_OFFSET, 24)
    mod.const_set(:MOUSE_BUTTON_X_OFFSET, 28)
    mod.const_set(:MOUSE_BUTTON_Y_OFFSET, 32)
    mod.const_set(:MOUSE_WHEEL_MOUSE_X_OFFSET, 36)
    mod.const_set(:MOUSE_WHEEL_MOUSE_Y_OFFSET, 40)
    mod.const_set(:MOUSE_WHEEL_Y_OFFSET, 28)
    mod.const_set(:MOUSE_WHEEL_DIRECTION_OFFSET, 32)
    mod.const_set(:MOUSE_WHEEL_FLIPPED, 1)
    mod.const_set(:EVENT_WINDOW_FOCUS_LOST, 0x20F)
    mod.const_set(:KEY_EVENT_SCANCODE_OFFSET, 24)
    mod.const_set(:KEY_EVENT_REPEAT_OFFSET, 37)
    mod.const_set(:EVENT_WINDOW_SHOWN, 0x202)
    mod.const_set(:EVENT_WINDOW_HIDDEN, 0x203)
    mod.const_set(:EVENT_WINDOW_RESIZED, 0x206)
    mod.const_set(:EVENT_WINDOW_PIXEL_SIZE_CHANGED, 0x207)
    mod.const_set(:EVENT_WINDOW_MINIMIZED, 0x209)
    mod.const_set(:EVENT_WINDOW_RESTORED, 0x20B)
    mod.const_set(:EVENT_WINDOW_CLOSE_REQUESTED, 0x210)
    mod.const_set(:EVENT_SIZE, 128)
    mod.const_set(:WINDOW_EVENT_TYPE_OFFSET, 0)
    mod.const_set(:WINDOW_EVENT_WINDOW_ID_OFFSET, 16)
    mod.const_set(:WINDOW_EVENT_DATA1_OFFSET, 20)
    mod.const_set(:WINDOW_EVENT_DATA2_OFFSET, 24)
    mod.define_singleton_method(:calls) { calls }
    mod.define_singleton_method(:destroyed_surfaces) { destroyed_surfaces }
    mod.define_singleton_method(:window_flags) { window_flags }
    mod.define_singleton_method(:resized_to) { resized_to }
    mod.define_singleton_method(:queued_events) { queued_events }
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
    mod.define_singleton_method(:SDL_CreateWindow) do |_title, _width, _height, flags|
      calls << :SDL_CreateWindow
      window_flags << flags
      window_handle
    end
    mod.define_singleton_method(:SDL_DestroyWindow) do |_window|
      calls << :SDL_DestroyWindow
      raise destroy_window_error if destroy_window_error
    end
    mod.define_singleton_method(:SDL_GetWindowID) { |_window| window_id }
    mod.define_singleton_method(:SDL_GetWindowSizeInPixels) do |_window, w_ptr, h_ptr|
      calls << :SDL_GetWindowSizeInPixels
      if get_pixel_size
        w_ptr.write_int(pixel_size[0])
        h_ptr.write_int(pixel_size[1])
      end
      get_pixel_size
    end
    mod.define_singleton_method(:SDL_SetWindowSize) do |_window, width, height|
      calls << :SDL_SetWindowSize
      resized_to << [width, height] if set_window_size
      set_window_size
    end
    mod.define_singleton_method(:SDL_WarpMouseInWindow) { |_window, x, y| calls << [:warp_mouse, x, y] }
    mod.define_singleton_method(:SDL_ShowCursor) { calls << :show_cursor; true }
    mod.define_singleton_method(:SDL_HideCursor) { calls << :hide_cursor; true }
    mod.define_singleton_method(:SDL_PollEvent) do |event_ptr|
      calls << :SDL_PollEvent
      event = queued_events.shift
      next false unless event

      event_ptr.put_uint32(mod::WINDOW_EVENT_TYPE_OFFSET, event.fetch(:type))
      event_ptr.put_uint32(mod::WINDOW_EVENT_WINDOW_ID_OFFSET, event.fetch(:window_id, 0))
      event_ptr.put_int32(mod::WINDOW_EVENT_DATA1_OFFSET, event.fetch(:data1, 0))
      event_ptr.put_int32(mod::WINDOW_EVENT_DATA2_OFFSET, event.fetch(:data2, 0))
      event_ptr.put_int32(mod::KEY_EVENT_SCANCODE_OFFSET, event[:scancode]) if event.key?(:scancode)
      event_ptr.put_uint8(mod::KEY_EVENT_REPEAT_OFFSET, event.fetch(:repeat, 0))
      case event[:type]
      when mod::EVENT_MOUSE_MOTION
        event_ptr.put_float(mod::MOUSE_MOTION_X_OFFSET, event[:x])
        event_ptr.put_float(mod::MOUSE_MOTION_Y_OFFSET, event[:y])
      when mod::EVENT_MOUSE_BUTTON_DOWN, mod::EVENT_MOUSE_BUTTON_UP
        event_ptr.put_uint8(mod::MOUSE_BUTTON_OFFSET, event[:button])
        event_ptr.put_float(mod::MOUSE_BUTTON_X_OFFSET, event[:x])
        event_ptr.put_float(mod::MOUSE_BUTTON_Y_OFFSET, event[:y])
      when mod::EVENT_MOUSE_WHEEL
        event_ptr.put_float(mod::MOUSE_WHEEL_Y_OFFSET, event[:y])
        event_ptr.put_uint32(mod::MOUSE_WHEEL_DIRECTION_OFFSET, event[:direction])
        event_ptr.put_float(mod::MOUSE_WHEEL_MOUSE_X_OFFSET, event[:mouse_x])
        event_ptr.put_float(mod::MOUSE_WHEEL_MOUSE_Y_OFFSET, event[:mouse_y])
      end
      true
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
