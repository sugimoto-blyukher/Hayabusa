# frozen_string_literal: true

require "ffi"
require "minitest/autorun"
require_relative "../../lib/hayabusa/audio"

class AudioEngineTest < Minitest::Test
  DecodedStub = Struct.new(:format, :channels, :sample_rate, :pcm_bytes, keyword_init: true)

  def test_audio_buffer_metadata_and_from_decoded
    pcm = ("\x00\x00" * 4410).b # 4410 frames mono s16 => 0.1s at 44100 Hz
    decoded = DecodedStub.new(format: :s16, channels: 1, sample_rate: 44_100, pcm_bytes: pcm)
    buffer = Hayabusa::Audio::AudioBuffer.from_decoded(decoded)

    assert_equal :s16, buffer.format
    assert_equal 1, buffer.channels
    assert_equal 44_100, buffer.sample_rate
    assert_equal 2, buffer.bytes_per_sample
    assert_equal 2, buffer.frame_size
    assert_equal 4410, buffer.frame_count
    assert_in_delta 0.1, buffer.duration_seconds, 1e-6
    assert_equal 8820, buffer.cpu_bytes
    assert_equal 0x8010, buffer.sdl_format
    assert_equal Encoding::ASCII_8BIT, buffer.pcm_bytes.encoding
    assert buffer.pcm_bytes.frozen?
  end

  def test_audio_buffer_validates_inputs
    assert_raises(ArgumentError) do
      Hayabusa::Audio::AudioBuffer.new(format: :u16, channels: 1, sample_rate: 44_100, pcm_bytes: "\x00\x00")
    end
    assert_raises(ArgumentError) do
      Hayabusa::Audio::AudioBuffer.new(format: :s16, channels: 0, sample_rate: 44_100, pcm_bytes: "")
    end
    assert_raises(ArgumentError) do
      Hayabusa::Audio::AudioBuffer.new(format: :s16, channels: 1, sample_rate: 0, pcm_bytes: "")
    end
    assert_raises(ArgumentError) do
      # Unaligned for stereo s16 (frame_size = 4)
      Hayabusa::Audio::AudioBuffer.new(format: :s16, channels: 2, sample_rate: 44_100, pcm_bytes: "\x00\x00")
    end
  end

  def test_lazy_initialization_defers_sdl_until_first_play
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)

    refute engine.initialized?
    assert_equal 0, engine.active_voice_count
    assert_equal [], sdl3.calls

    handle = engine.play(build_pcm_buffer)

    assert engine.initialized?
    assert handle.playing?
    assert_equal 1, engine.active_voice_count
    assert_equal %i[
      SDL_InitSubSystem
      SDL_OpenAudioDevice
      SDL_CreateAudioStream
      SDL_SetAudioStreamGain
      SDL_PutAudioStreamData
      SDL_FlushAudioStream
      SDL_BindAudioStream
    ], sdl3.calls

    engine.close
    refute engine.initialized?
  end

  def test_does_not_quit_subsystem_when_init_subsystem_fails
    sdl3 = build_fake_sdl3(init_subsystem: false)
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)

    error = assert_raises(Hayabusa::Audio::AudioError) { engine.start! }
    assert_match(/SDL_InitSubSystem/, error.message)
    refute engine.initialized?
    assert_equal [:SDL_InitSubSystem], sdl3.calls
  end

  def test_rolls_back_subsystem_when_open_audio_device_fails
    sdl3 = build_fake_sdl3(device_id: 0)
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)

    error = assert_raises(Hayabusa::Audio::AudioError) { engine.start! }
    assert_match(/SDL_OpenAudioDevice/, error.message)
    refute engine.initialized?
    assert_equal %i[SDL_InitSubSystem SDL_OpenAudioDevice SDL_QuitSubSystem], sdl3.calls
  end

  def test_bus_and_track_volume_multiplication_updates_active_streams
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(
      master_volume: 0.5,
      bgm_volume: 0.8,
      se_volume: 0.6,
      sdl3: sdl3
    )
    buffer = build_pcm_buffer

    bgm = engine.play(buffer, bus: :bgm, volume: 0.5, loop: true)
    se = engine.play(buffer, bus: :se, volume: 1.0)

    bgm_stream = sdl3.streams[0]
    se_stream = sdl3.streams[1]
    assert_in_delta 0.2, sdl3.gains[bgm_stream], 1e-6 # 0.5 * 0.8 * 0.5
    assert_in_delta 0.3, sdl3.gains[se_stream], 1e-6  # 0.5 * 0.6 * 1.0

    engine.bgm_volume = 1.0
    assert_in_delta 0.25, sdl3.gains[bgm_stream], 1e-6 # 0.5 * 1.0 * 0.5
    assert_in_delta 0.3, sdl3.gains[se_stream], 1e-6

    engine.master_volume = 1.0
    assert_in_delta 0.5, sdl3.gains[bgm_stream], 1e-6 # 1.0 * 1.0 * 0.5
    assert_in_delta 0.6, sdl3.gains[se_stream], 1e-6  # 1.0 * 0.6 * 1.0

    se.volume = 0.5
    assert_in_delta 0.3, sdl3.gains[se_stream], 1e-6  # 1.0 * 0.6 * 0.5

    assert_equal 0.5, bgm.volume
    assert_equal 0.5, se.volume
    engine.close
  end

  def test_pause_resume_and_idempotent_stop
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)
    handle = engine.play(build_pcm_buffer, frequency_ratio: 1.5)
    stream = sdl3.streams.first

    assert_in_delta 1.5, sdl3.ratios[stream], 1e-6
    assert handle.playing?

    assert engine.pause(handle)
    assert handle.paused?
    refute handle.playing?
    refute sdl3.bound[stream]

    # Second pause is a no-op
    refute engine.pause(handle)

    assert engine.resume(handle)
    assert handle.playing?
    assert sdl3.bound[stream]

    assert handle.stop
    assert handle.stopped?
    assert_equal 0, engine.active_voice_count
    assert_includes sdl3.destroyed_streams, stream

    # Double stop is safe and idempotent
    destroyed_count = sdl3.destroyed_streams.size
    refute handle.stop
    assert_equal destroyed_count, sdl3.destroyed_streams.size
    engine.close
  end

  def test_max_voices_evicts_oldest_se_and_bgm_replaces_existing
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(max_voices: 2, sdl3: sdl3)
    buffer = build_pcm_buffer

    se1 = engine.play(buffer, bus: :se)
    se2 = engine.play(buffer, bus: :se)
    assert_equal 2, engine.active_voice_count

    se3 = engine.play(buffer, bus: :se)
    assert se1.stopped?
    assert se2.playing?
    assert se3.playing?
    assert_equal 2, engine.active_voice_count

    bgm1 = engine.play(buffer, bus: :bgm, loop: true)
    assert_equal 2, engine.active_voice_count
    bgm2 = engine.play(buffer, bus: :bgm, loop: true)
    assert bgm1.stopped?
    assert bgm2.playing?

    engine.stop_all(bus: :bgm)
    assert bgm2.stopped?
    assert_equal 1, engine.active_voice_count
    engine.close
  end

  def test_update_reaps_finished_oneshot_and_refills_looping_stream
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)
    buffer = build_pcm_buffer(frames: 16) # 32 bytes

    oneshot = engine.play(buffer, bus: :se, loop: false)
    looping = engine.play(buffer, bus: :bgm, loop: true)
    oneshot_stream = sdl3.streams[0]
    looping_stream = sdl3.streams[1]

    # Simulate playback draining both streams.
    sdl3.queued[oneshot_stream] = 0
    sdl3.queued[looping_stream] = 8
    puts_before = sdl3.put_calls[looping_stream]

    engine.update

    assert oneshot.stopped?
    assert_includes sdl3.destroyed_streams, oneshot_stream
    assert looping.playing?
    assert_equal puts_before + 1, sdl3.put_calls[looping_stream]
    assert_equal 8 + buffer.cpu_bytes, sdl3.queued[looping_stream]
    assert_equal 1, engine.active_voice_count
    engine.close
  end

  def test_finite_loop_refills_then_finishes
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)
    buffer = build_pcm_buffer(frames: 16)
    handle = engine.play(buffer, loop: 2)
    stream = sdl3.streams.last
    2.times do
      sdl3.queued[stream] = 0
      engine.update
      assert handle.playing?
    end
    sdl3.queued[stream] = 0
    engine.update
    assert handle.stopped?
  ensure
    engine&.close
  end

  def test_failed_final_flush_stops_finite_loop
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)
    handle = engine.play(build_pcm_buffer, loop: 1)
    sdl3.queued[sdl3.streams.first] = 0
    sdl3.define_singleton_method(:SDL_FlushAudioStream) { |_stream| false }
    assert_raises(Hayabusa::Audio::AudioError) { engine.update }
    assert handle.stopped?
    assert_equal 0, engine.active_voice_count
  ensure
    engine&.close
  end

  def test_close_is_idempotent_and_tears_down_in_reverse_order
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)
    engine.play(build_pcm_buffer)
    sdl3.calls.clear

    engine.close
    assert_equal %i[
      SDL_ClearAudioStream
      SDL_UnbindAudioStream
      SDL_DestroyAudioStream
      SDL_CloseAudioDevice
      SDL_QuitSubSystem
    ], sdl3.calls

    engine.close
    assert_equal 5, sdl3.calls.size
  end

  def test_rejects_operations_off_main_thread
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)

    error = assert_raises(Hayabusa::Audio::AudioError) do
      Thread.new do
        Thread.current.report_on_exception = false
        engine.start!
      end.value
    end
    assert_match(/main thread/, error.message)

    %i[master_volume= bgm_volume= se_volume=].each do |setter|
      volume_error = assert_raises(Hayabusa::Audio::AudioError) do
        Thread.new do
          Thread.current.report_on_exception = false
          engine.public_send(setter, 0.5)
        end.value
      end
      assert_match(/main thread/, volume_error.message)
    end
  end

  def test_rejects_frequency_ratio_above_maximum
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)
    buffer = build_pcm_buffer

    error = assert_raises(ArgumentError) { engine.play(buffer, frequency_ratio: 100.1) }
    assert_match(/frequency_ratio/, error.message)
    refute engine.initialized?
  end

  def test_play_failure_destroys_new_stream_and_preserves_existing_bgm
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)
    buffer = build_pcm_buffer

    old_bgm = engine.play(buffer, bus: :bgm, loop: true)
    old_stream = sdl3.streams.first

    sdl3.define_singleton_method(:SDL_PutAudioStreamData) { |_stream, _ptr, _len| false }

    error = assert_raises(Hayabusa::Audio::AudioError) { engine.play(buffer, bus: :bgm, loop: true) }
    assert_match(/SDL_PutAudioStreamData/, error.message)

    new_stream = sdl3.streams[1]
    assert_includes sdl3.destroyed_streams, new_stream
    refute_includes sdl3.destroyed_streams, old_stream
    assert old_bgm.playing?
    assert_equal 1, engine.active_voice_count
    engine.close
  end

  def test_update_waits_for_both_queued_and_available_to_reach_zero
    sdl3 = build_fake_sdl3
    engine = Hayabusa::Audio::AudioEngine.new(sdl3: sdl3)
    oneshot = engine.play(build_pcm_buffer(frames: 16), bus: :se, loop: false)
    stream = sdl3.streams.first

    sdl3.queued[stream] = 0
    sdl3.available[stream] = 128

    engine.update
    assert oneshot.playing?
    assert_equal 1, engine.active_voice_count

    sdl3.available[stream] = 0
    engine.update
    assert oneshot.stopped?
    assert_includes sdl3.destroyed_streams, stream
    assert_equal 0, engine.active_voice_count
    engine.close
  end

  private

  def build_pcm_buffer(frames: 64)
    Hayabusa::Audio::AudioBuffer.new(
      format: :s16,
      channels: 1,
      sample_rate: 44_100,
      pcm_bytes: ("\x00\x00" * frames).b
    )
  end

  def build_fake_sdl3(init_subsystem: true, device_id: 7)
    calls = []
    streams = []
    destroyed_streams = []
    gains = {}
    ratios = {}
    bound = {}
    queued = Hash.new(0)
    available = Hash.new(0)
    put_calls = Hash.new(0)
    next_stream_addr = 0x1000

    spec_struct = Class.new(FFI::Struct) do
      layout :format, :uint32,
             :channels, :int,
             :freq, :int
    end

    mod = Module.new
    mod.const_set(:INIT_AUDIO, 0x00000010)
    mod.const_set(:AUDIO_DEVICE_DEFAULT_PLAYBACK, 0xFFFFFFFF)
    mod.const_set(:AUDIO_U8, 0x0008)
    mod.const_set(:AUDIO_S16, 0x8010)
    mod.const_set(:AUDIO_S32, 0x8020)
    mod.const_set(:AUDIO_F32, 0x8120)
    mod.const_set(:AudioSpec, spec_struct)

    mod.define_singleton_method(:calls) { calls }
    mod.define_singleton_method(:streams) { streams }
    mod.define_singleton_method(:destroyed_streams) { destroyed_streams }
    mod.define_singleton_method(:gains) { gains }
    mod.define_singleton_method(:ratios) { ratios }
    mod.define_singleton_method(:bound) { bound }
    mod.define_singleton_method(:queued) { queued }
    mod.define_singleton_method(:available) { available }
    mod.define_singleton_method(:put_calls) { put_calls }

    mod.define_singleton_method(:SDL_GetError) { "stub audio error" }
    mod.define_singleton_method(:SDL_InitSubSystem) do |_flags|
      calls << :SDL_InitSubSystem
      init_subsystem
    end
    mod.define_singleton_method(:SDL_QuitSubSystem) { |_flags| calls << :SDL_QuitSubSystem }
    mod.define_singleton_method(:SDL_OpenAudioDevice) do |_devid, _spec|
      calls << :SDL_OpenAudioDevice
      device_id
    end
    mod.define_singleton_method(:SDL_CloseAudioDevice) { |_devid| calls << :SDL_CloseAudioDevice }
    mod.define_singleton_method(:SDL_CreateAudioStream) do |_src, _dst|
      calls << :SDL_CreateAudioStream
      ptr = FFI::Pointer.new(next_stream_addr)
      next_stream_addr += 0x100
      streams << ptr
      ptr
    end
    mod.define_singleton_method(:SDL_DestroyAudioStream) do |stream|
      calls << :SDL_DestroyAudioStream
      destroyed_streams << stream
    end
    mod.define_singleton_method(:SDL_SetAudioStreamGain) do |stream, gain|
      calls << :SDL_SetAudioStreamGain
      gains[stream] = gain
      true
    end
    mod.define_singleton_method(:SDL_SetAudioStreamFrequencyRatio) do |stream, ratio|
      calls << :SDL_SetAudioStreamFrequencyRatio
      ratios[stream] = ratio
      true
    end
    mod.define_singleton_method(:SDL_BindAudioStream) do |_devid, stream|
      calls << :SDL_BindAudioStream
      bound[stream] = true
      true
    end
    mod.define_singleton_method(:SDL_UnbindAudioStream) do |stream|
      calls << :SDL_UnbindAudioStream
      bound[stream] = false
    end
    mod.define_singleton_method(:SDL_PutAudioStreamData) do |stream, _ptr, len|
      calls << :SDL_PutAudioStreamData
      queued[stream] += len
      put_calls[stream] += 1
      true
    end
    mod.define_singleton_method(:SDL_FlushAudioStream) do |_stream|
      calls << :SDL_FlushAudioStream
      true
    end
    mod.define_singleton_method(:SDL_ClearAudioStream) do |stream|
      calls << :SDL_ClearAudioStream
      queued[stream] = 0
      true
    end
    mod.define_singleton_method(:SDL_GetAudioStreamQueued) do |stream|
      calls << :SDL_GetAudioStreamQueued
      queued[stream]
    end
    mod.define_singleton_method(:SDL_GetAudioStreamAvailable) do |stream|
      calls << :SDL_GetAudioStreamAvailable
      available[stream]
    end
    mod
  end
end
