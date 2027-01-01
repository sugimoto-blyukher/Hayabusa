# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/dxruby"

class DXRubySoundTest < Minitest::Test
  def test_wav_load_and_dispose
    bytes = Hayabusa::Assets::WavDecoder.encode_pcm16(channels: 1, sample_rate: 44_100, samples: [0, 1])
    sound = Sound.load_from_memory(bytes, TYPE_WAV)
    assert_equal 44_100, sound.frequency
    sound.frequency = 22_050
    assert_equal 22_050, sound.frequency
    sound.set_volume(128)
    assert_raises(ArgumentError) { sound.set_volume(128, -1) }
    sound.dispose
    assert sound.disposed?
    assert_raises(RuntimeError) { sound.play }
    assert_raises(NotImplementedError) { Sound.load_from_memory(bytes, TYPE_MIDI) }
  end

  def test_fade_progresses_and_immediate_volume_cancels_it
    bytes = Hayabusa::Assets::WavDecoder.encode_pcm16(channels: 1, sample_rate: 44_100, samples: [0, 1])
    sound = Sound.load_from_memory(bytes, TYPE_WAV)
    sound.set_volume(255, 1000)
    start = sound.instance_variable_get(:@fade).first
    refute sound.__send__(:advance_fade, start + 0.5)
    assert_in_delta 242.5, sound.instance_variable_get(:@volume), 0.001
    sound.set_volume(0)
    Sound.update_all
    assert_equal 0, sound.instance_variable_get(:@volume)
  ensure
    sound&.dispose
  end
end
