# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/dxruby"

class DXRubySoundEffectTest < Minitest::Test
  def test_short_waveform_mix_and_save
    effect = SoundEffect.new(10, WAVE_RECT, 1000) { [440, 64] }
    effect.add(WAVE_RECT, 1000) { [440, 64] }
    Dir.mktmpdir do |dir|
      path = File.join(dir, "effect.wav")
      effect.save(path)
      data = Hayabusa::Assets::WavDecoder.decode(path)
      assert_equal 441, data.frame_count
      assert_equal 44_100, data.sample_rate
      assert_equal((2 * (64 * 32_767 / 255.0).round), data.pcm_bytes.unpack1("s<"))
    end
    effect.dispose
    assert effect.disposed?
    assert_raises(RuntimeError) { effect.play }
  end

  def test_invalid_add_keeps_existing_samples
    effect = SoundEffect.new(1) { [440, 100] }
    assert_raises(ArgumentError) { effect.add { [440, 1000] } }
    Dir.mktmpdir do |dir|
      path = File.join(dir, "effect.wav")
      effect.save(path)
      assert_operator Hayabusa::Assets::WavDecoder.decode(path).pcm_bytes.unpack1("s<"), :>, 0
    end
  end

  def test_waveforms_and_resolution
    [WAVE_SIN, WAVE_SAW, WAVE_TRI, WAVE_RECT].each do |wave|
      calls = 0
      effect = SoundEffect.new(10, wave, 1000) do
        calls += 1
        [440, 64, 0.25]
      end
      assert_equal 10, calls
      effect.dispose
    end
  end

  def test_zero_frequency_produces_silence
    effect = SoundEffect.new(1) { [0, 255] }
    Dir.mktmpdir do |dir|
      path = File.join(dir, "silence.wav")
      effect.save(path)
      data = Hayabusa::Assets::WavDecoder.decode(path)
      assert data.pcm_bytes.bytes.all?(&:zero?)
    end
  end
end
