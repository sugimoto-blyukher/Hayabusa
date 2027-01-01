# frozen_string_literal: true

require_relative "sound"

WAVE_SIN = 0
WAVE_SAW = 1
WAVE_TRI = 2
WAVE_RECT = 3

class SoundEffect
  SAMPLE_RATE = 44_100
  private_constant :SAMPLE_RATE

  def initialize(time, wave_type = WAVE_RECT, resolution = 1000, &block)
    raise ArgumentError, "time must be a non-negative integer" unless time.is_a?(Integer) && time >= 0

    @samples = Array.new((time * SAMPLE_RATE) / 1000, 0)
    @voice = nil
    add(wave_type, resolution, &block)
  end

  def add(wave_type = WAVE_RECT, resolution = 1000)
    ensure_alive!
    raise ArgumentError, "block required" unless block_given?
    raise ArgumentError, "invalid wave type" unless [WAVE_SIN, WAVE_SAW, WAVE_TRI, WAVE_RECT].include?(wave_type)
    unless resolution.is_a?(Integer) && resolution.between?(1, SAMPLE_RATE)
      raise ArgumentError, "resolution must be between 1 and 44100"
    end

    added = Array.new(@samples.length)
    phase = 0.0
    frequency = volume = duty = nil
    previous_tick = -1
    added.each_index do |index|
      tick = index * resolution / SAMPLE_RATE
      if tick != previous_tick
        frequency, volume, duty = yield
        frequency = Float(frequency)
        volume = Float(volume)
        duty = duty.nil? ? 0.5 : Float(duty)
        unless frequency.finite? && frequency.between?(0, SAMPLE_RATE) &&
               volume.finite? && volume.between?(0, 255) && duty.finite? && duty.between?(0, 1)
          raise ArgumentError, "invalid waveform parameters"
        end
        previous_tick = tick
      end
      if frequency.zero?
        added[index] = 0
        next
      end

      value = case wave_type
              when WAVE_SIN then Math.sin(phase * 2 * Math::PI)
              when WAVE_SAW then 2 * phase - 1
              when WAVE_TRI then 1 - 4 * (phase - 0.5).abs
              when WAVE_RECT then phase < duty ? 1 : -1
              end
      added[index] = (value * volume * 32_767 / 255).round
      phase = (phase + frequency / SAMPLE_RATE) % 1.0
    end
    @samples = @samples.zip(added).map { |a, b| (a + b).clamp(-32_768, 32_767) }
    self
  end

  def play
    ensure_alive!
    stop
    buffer = Hayabusa::Audio::AudioBuffer.new(
      format: :s16, channels: 1, sample_rate: SAMPLE_RATE, pcm_bytes: @samples.pack("s<*")
    )
    @voice = Sound.engine.play(buffer)
    nil
  end

  def stop
    ensure_alive!
    @voice&.stop
    @voice = nil
    nil
  end

  def save(path)
    ensure_alive!
    bytes = Hayabusa::Assets::WavDecoder.encode_pcm16(channels: 1, sample_rate: SAMPLE_RATE, samples: @samples)
    File.binwrite(path, bytes)
    nil
  end

  def dispose
    return if disposed?

    stop
    @samples = nil
    nil
  end

  def disposed?
    @samples.nil?
  end

  private

  def ensure_alive!
    raise RuntimeError, "sound effect has been disposed" if disposed?
  end
end
