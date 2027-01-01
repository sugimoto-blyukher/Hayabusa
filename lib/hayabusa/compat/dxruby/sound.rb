# frozen_string_literal: true

require_relative "../../assets"
require_relative "../../audio"

TYPE_WAV = 1
TYPE_MIDI = 0

class Sound
  @fades = {}

  class << self
    def load_from_memory(bytes, type)
      raise NotImplementedError, "MIDI playback is not supported" if type == TYPE_MIDI
      raise ArgumentError, "unknown sound type" unless type == TYPE_WAV

      allocate.tap { |sound| sound.send(:initialize_decoded, Hayabusa::Assets::WavDecoder.decode_bytes(bytes)) }
    end

    def update_all
      @engine&.update
      return if @fades.empty?

      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @fades.delete_if { |sound, _| sound.__send__(:advance_fade, now) }
    end

    def close_audio
      @engine&.close
    ensure
      @engine = nil
      @fades.clear
    end

    def engine
      @engine ||= Hayabusa::Audio::AudioEngine.new
    end

    private

    def track_fade(sound, active)
      active ? @fades[sound] = true : @fades.delete(sound)
    end
  end

  def initialize(path)
    initialize_decoded(Hayabusa::Assets::WavDecoder.decode(path))
  end

  def play
    ensure_alive!
    @voices.reject!(&:stopped?)
    @voices << Sound.engine.play(
      @buffer, volume: gain(@volume), frequency_ratio: @frequency.to_f / @buffer.sample_rate,
      loop: @loop_count == -1 ? true : @loop_count
    )
    nil
  end

  def stop
    ensure_alive!
    @voices.each(&:stop)
    @voices.clear
    nil
  end

  def dispose
    return if disposed?

    stop
    Sound.__send__(:track_fade, self, false)
    @buffer = nil
    nil
  end

  def disposed?
    @buffer.nil?
  end

  def set_volume(volume, time = 0)
    ensure_alive!
    raise ArgumentError, "volume must be in 0..255" unless volume.is_a?(Integer) && volume.between?(0, 255)
    raise ArgumentError, "time must be a non-negative integer" unless time.is_a?(Integer) && time >= 0

    if time.zero?
      @fade = nil
      apply_volume(volume)
    else
      @fade = [Process.clock_gettime(Process::CLOCK_MONOTONIC), time / 1000.0, @volume, volume]
    end
    Sound.__send__(:track_fade, self, !@fade.nil?)
    nil
  end

  def frequency
    ensure_alive!
    @frequency
  end

  def loop_count=(value)
    ensure_alive!
    unless value.is_a?(Integer) && value >= -1
      raise ArgumentError, "loop count must be an integer >= -1"
    end

    @loop_count = value
  end

  def frequency=(value)
    ensure_alive!
    raise ArgumentError, "frequency must be positive" unless value.is_a?(Integer) && value.positive?

    ratio = value.to_f / @buffer.sample_rate
    @voices.each { |voice| voice.frequency_ratio = ratio unless voice.stopped? }
    @frequency = value
  end

  private

  def gain(volume)
    # DXRuby uses a logarithmic scale with -96 dB at 0 and 0 dB at 255.
    10.0**((volume - 255) * 96.0 / (255 * 20))
  end

  def apply_volume(volume)
    level = gain(volume)
    @voices.each { |voice| voice.volume = level unless voice.stopped? }
    @volume = volume
  end

  def advance_fade(now)
    start, duration, from, to = @fade
    fraction = ((now - start) / duration).clamp(0.0, 1.0)
    apply_volume(from + (to - from) * fraction)
    return false if fraction < 1.0

    @fade = nil
    true
  end

  def initialize_decoded(decoded)
    @buffer = Hayabusa::Audio::AudioBuffer.from_decoded(decoded)
    @frequency = @buffer.sample_rate
    @volume = 230
    @loop_count = 0
    @voices = []
  end

  def ensure_alive!
    raise RuntimeError, "sound has been disposed" if disposed?
  end
end
