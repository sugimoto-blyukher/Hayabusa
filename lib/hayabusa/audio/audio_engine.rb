# frozen_string_literal: true

require "ffi"
require_relative "audio_buffer"
require_relative "playback_handle"

module Hayabusa
  module Audio
    class AudioError < StandardError; end

    class AudioEngine
      VALID_BUSES = %i[se bgm].freeze
      MIN_GAIN = 0.0
      MAX_GAIN = 2.0
      MIN_FREQUENCY_RATIO = 0.01
      MAX_FREQUENCY_RATIO = 100.0

      Voice = Struct.new(:handle, :stream, :buffer, :bus, :loop, :paused, :remaining_loops, keyword_init: true)

      attr_reader :max_voices, :master_volume, :bgm_volume, :se_volume

      def initialize(max_voices: 16, master_volume: 1.0, bgm_volume: 1.0, se_volume: 1.0, sdl3: nil)
        unless max_voices.is_a?(Integer) && max_voices > 0
          raise ArgumentError, "max_voices must be a positive integer"
        end

        @max_voices = max_voices
        @master_volume = clamp_gain(master_volume)
        @bgm_volume = clamp_gain(bgm_volume)
        @se_volume = clamp_gain(se_volume)
        @sdl3 = sdl3
        @subsystem_initialized = false
        @device_id = 0
        @voices = {}
      end

      def initialized?
        @subsystem_initialized && @device_id != 0
      end

      def active_voice_count
        @voices.size
      end

      def create_audio_buffer(decoded)
        AudioBuffer.from_decoded(decoded)
      end

      def start!
        ensure_main_thread!
        return self if initialized?

        load_sdl3!
        unless @sdl3.SDL_InitSubSystem(@sdl3::INIT_AUDIO)
          raise AudioError, "SDL_InitSubSystem(INIT_AUDIO) failed: #{sdl_error}"
        end
        @subsystem_initialized = true

        completed = false
        begin
          device_id = @sdl3.SDL_OpenAudioDevice(@sdl3::AUDIO_DEVICE_DEFAULT_PLAYBACK, nil)
          if device_id.nil? || device_id == 0
            raise AudioError, "SDL_OpenAudioDevice failed: #{sdl_error}"
          end
          @device_id = device_id
          completed = true
        ensure
          close unless completed
        end

        self
      end

      def play(audio_buffer, bus: :se, volume: 1.0, loop: false, frequency_ratio: 1.0)
        ensure_main_thread!
        unless audio_buffer.is_a?(AudioBuffer)
          raise ArgumentError, "audio_buffer must be a Hayabusa::Audio::AudioBuffer"
        end
        unless VALID_BUSES.include?(bus)
          raise ArgumentError, "invalid bus: #{bus.inspect} (expected :se or :bgm)"
        end
        unless loop == true || loop == false || (loop.is_a?(Integer) && loop >= 0)
          raise ArgumentError, "loop must be a boolean or a non-negative integer"
        end
        remaining_loops = loop == true ? nil : (loop == false ? 0 : loop)
        looping = remaining_loops.nil? || remaining_loops.positive?
        raise ArgumentError, "cannot loop an empty buffer" if looping && audio_buffer.cpu_bytes.zero?

        track_volume = clamp_gain(volume)
        ratio = validate_frequency_ratio!(frequency_ratio)

        start! unless initialized?

        src_spec = build_audio_spec(audio_buffer)
        # SDL 3.2 rejects SDL_PutAudioStreamData when dst_spec is NULL before binding;
        # pass src_spec initially so data/flush run before SDL_BindAudioStream updates dst_spec.
        stream = @sdl3.SDL_CreateAudioStream(src_spec.pointer, src_spec.pointer)
        if stream.nil? || stream.null?
          raise AudioError, "SDL_CreateAudioStream failed: #{sdl_error}"
        end

        completed = false
        bound = false
        begin
          gain = effective_gain(bus, track_volume)
          unless @sdl3.SDL_SetAudioStreamGain(stream, gain)
            raise AudioError, "SDL_SetAudioStreamGain failed: #{sdl_error}"
          end

          if ratio != 1.0
            unless @sdl3.SDL_SetAudioStreamFrequencyRatio(stream, ratio)
              raise AudioError, "SDL_SetAudioStreamFrequencyRatio failed: #{sdl_error}"
            end
          end

          put_audio_data!(stream, audio_buffer.pcm_bytes)

          unless looping
            unless @sdl3.SDL_FlushAudioStream(stream)
              raise AudioError, "SDL_FlushAudioStream failed: #{sdl_error}"
            end
          end

          unless @sdl3.SDL_BindAudioStream(@device_id, stream)
            raise AudioError, "SDL_BindAudioStream failed: #{sdl_error}"
          end
          bound = true

          # Replace existing BGM and evict voices only after the new stream is ready and bound,
          # so a creation/setup failure leaves current playback intact.
          stop_all(bus: :bgm) if bus == :bgm
          make_room_for_voice! if @voices.size >= @max_voices

          completed = true
        ensure
          if !completed && stream && !stream.null?
            if bound
              begin
                @sdl3.SDL_UnbindAudioStream(stream)
              rescue StandardError
                # Preserve the original failure from stream setup/binding.
              end
            end
            begin
              @sdl3.SDL_DestroyAudioStream(stream)
            rescue StandardError
              # Preserve the original failure from stream setup/binding.
            end
          end
        end

        handle = PlaybackHandle.new(
          engine: self,
          bus: bus,
          volume: track_volume,
          loop: looping,
          frequency_ratio: ratio
        )
        @voices[handle] = Voice.new(
          handle: handle,
          stream: stream,
          buffer: audio_buffer,
          bus: bus,
          loop: looping,
          paused: false,
          remaining_loops: remaining_loops
        )
        handle
      end

      def pause(handle)
        ensure_main_thread!
        voice = @voices[handle]
        return false unless voice && !voice.paused

        @sdl3.SDL_UnbindAudioStream(voice.stream)
        voice.paused = true
        handle.mark_paused!
        true
      end

      def resume(handle)
        ensure_main_thread!
        voice = @voices[handle]
        return false unless voice && voice.paused

        unless @sdl3.SDL_BindAudioStream(@device_id, voice.stream)
          raise AudioError, "SDL_BindAudioStream failed: #{sdl_error}"
        end
        voice.paused = false
        handle.mark_playing!
        true
      end

      def stop(handle)
        ensure_main_thread!
        voice = @voices.delete(handle)
        unless voice
          handle.mark_stopped! if handle.respond_to?(:mark_stopped!)
          return false
        end

        destroy_voice!(voice)
        true
      end

      def stop_all(bus: nil)
        ensure_main_thread!
        if bus && !VALID_BUSES.include?(bus)
          raise ArgumentError, "invalid bus: #{bus.inspect} (expected :se, :bgm, or nil)"
        end

        targets = @voices.values.select { |voice| bus.nil? || voice.bus == bus }
        first_error = nil
        targets.each do |voice|
          stop(voice.handle)
        rescue StandardError => error
          first_error ||= error
        end
        raise first_error if first_error

        targets.size
      end

      def update
        ensure_main_thread!
        return unless initialized?

        @voices.values.dup.each do |voice|
          next if voice.paused

          queued = stream_queued_bytes(voice.stream)

          if voice.loop
            refill_loop(voice) if queued < voice.buffer.cpu_bytes
          elsif voice_finished?(voice, queued)
            stop(voice.handle)
          end
        end
      end

      def master_volume=(value)
        ensure_main_thread!
        @master_volume = clamp_gain(value)
        apply_bus_gains! if initialized?
        @master_volume
      end

      def bgm_volume=(value)
        ensure_main_thread!
        @bgm_volume = clamp_gain(value)
        apply_bus_gains!(bus: :bgm) if initialized?
        @bgm_volume
      end

      def se_volume=(value)
        ensure_main_thread!
        @se_volume = clamp_gain(value)
        apply_bus_gains!(bus: :se) if initialized?
        @se_volume
      end

      def set_track_volume(handle, value)
        ensure_main_thread!
        volume = clamp_gain(value)
        voice = @voices[handle]
        if voice && initialized?
          gain = effective_gain(voice.bus, volume)
          unless @sdl3.SDL_SetAudioStreamGain(voice.stream, gain)
            raise AudioError, "SDL_SetAudioStreamGain failed: #{sdl_error}"
          end
        end
        volume
      end

      def set_track_frequency_ratio(handle, value)
        ensure_main_thread!
        ratio = validate_frequency_ratio!(value)
        voice = @voices[handle]
        if voice && initialized?
          unless @sdl3.SDL_SetAudioStreamFrequencyRatio(voice.stream, ratio)
            raise AudioError, "SDL_SetAudioStreamFrequencyRatio failed: #{sdl_error}"
          end
        end
        ratio
      end

      def close
        ensure_main_thread!
        first_error = nil

        @voices.values.dup.each do |voice|
          begin
            @voices.delete(voice.handle)
            destroy_voice!(voice)
          rescue StandardError => error
            first_error ||= error
          end
        end
        @voices.clear

        device_id = @device_id
        @device_id = 0
        if device_id && device_id != 0
          begin
            @sdl3.SDL_CloseAudioDevice(device_id)
          rescue StandardError => error
            first_error ||= error
          end
        end

        subsystem_initialized = @subsystem_initialized
        @subsystem_initialized = false
        if subsystem_initialized
          begin
            @sdl3.SDL_QuitSubSystem(@sdl3::INIT_AUDIO)
          rescue StandardError => error
            first_error ||= error
          end
        end

        raise first_error if first_error

        nil
      end

      private

      def refill_loop(voice)
        put_audio_data!(voice.stream, voice.buffer.pcm_bytes)
        return if voice.remaining_loops.nil?

        voice.remaining_loops -= 1
        return unless voice.remaining_loops.zero?

        voice.loop = false
        return if @sdl3.SDL_FlushAudioStream(voice.stream)

        error = AudioError.new("SDL_FlushAudioStream failed: #{sdl_error}")
        stop(voice.handle)
        raise error
      end

      def load_sdl3!
        return @sdl3 unless @sdl3.nil?

        require_relative "../../../bindings/sdl3/sdl3"
        @sdl3 = Hayabusa::SDL3
      end

      def build_audio_spec(audio_buffer)
        spec_class = @sdl3::AudioSpec
        spec = spec_class.new
        spec[:format] = audio_buffer.sdl_format
        spec[:channels] = audio_buffer.channels
        spec[:freq] = audio_buffer.sample_rate
        spec
      end

      def put_audio_data!(stream, pcm_bytes)
        return if pcm_bytes.empty?

        # SDL_PutAudioStreamData copies the samples synchronously into the stream (SDL 3.2+).
        FFI::MemoryPointer.new(:uint8, pcm_bytes.bytesize) do |buffer_ptr|
          buffer_ptr.put_bytes(0, pcm_bytes)
          unless @sdl3.SDL_PutAudioStreamData(stream, buffer_ptr, pcm_bytes.bytesize)
            raise AudioError, "SDL_PutAudioStreamData failed: #{sdl_error}"
          end
        end
      end

      def destroy_voice!(voice)
        first_error = nil
        stream = voice.stream
        voice.handle.mark_stopped!

        return unless stream && !stream.null?

        begin
          @sdl3.SDL_ClearAudioStream(stream)
        rescue StandardError => error
          first_error ||= error
        end

        begin
          @sdl3.SDL_UnbindAudioStream(stream)
        rescue StandardError => error
          first_error ||= error
        end

        begin
          @sdl3.SDL_DestroyAudioStream(stream)
        rescue StandardError => error
          first_error ||= error
        end

        raise first_error if first_error
      end

      def stream_queued_bytes(stream)
        queued = @sdl3.SDL_GetAudioStreamQueued(stream)
        if queued < 0
          raise AudioError, "SDL_GetAudioStreamQueued failed: #{sdl_error}"
        end
        queued
      end

      def voice_finished?(voice, queued = stream_queued_bytes(voice.stream))
        return false unless queued == 0
        return true unless @sdl3.respond_to?(:SDL_GetAudioStreamAvailable)

        available = @sdl3.SDL_GetAudioStreamAvailable(voice.stream)
        if available < 0
          raise AudioError, "SDL_GetAudioStreamAvailable failed: #{sdl_error}"
        end
        available == 0
      end

      def make_room_for_voice!
        # Reap completed non-looping streams first so active voices are not evicted unnecessarily.
        @voices.values.dup.each do |voice|
          next if voice.paused || voice.loop

          stop(voice.handle) if voice_finished?(voice)
        end
        return if @voices.size < @max_voices

        victim = @voices.values.find { |voice| voice.bus == :se } || @voices.values.first
        stop(victim.handle) if victim
      end

      def apply_bus_gains!(bus: nil)
        @voices.each_value do |voice|
          next if bus && voice.bus != bus

          gain = effective_gain(voice.bus, voice.handle.volume)
          unless @sdl3.SDL_SetAudioStreamGain(voice.stream, gain)
            raise AudioError, "SDL_SetAudioStreamGain failed: #{sdl_error}"
          end
        end
      end

      def bus_volume_for(bus)
        bus == :bgm ? @bgm_volume : @se_volume
      end

      def effective_gain(bus, track_volume)
        clamp_gain(@master_volume * bus_volume_for(bus) * track_volume)
      end

      def clamp_gain(value)
        unless value.is_a?(Numeric) && value.to_f.finite?
          raise ArgumentError, "volume must be a finite number"
        end

        value.to_f.clamp(MIN_GAIN, MAX_GAIN)
      end

      def validate_frequency_ratio!(value)
        ratio = value.to_f if value.is_a?(Numeric)
        if ratio.nil? || !ratio.finite? || ratio < MIN_FREQUENCY_RATIO || ratio > MAX_FREQUENCY_RATIO
          raise ArgumentError,
                "frequency_ratio must be a finite number in #{MIN_FREQUENCY_RATIO}..#{MAX_FREQUENCY_RATIO}"
        end

        ratio
      end

      def ensure_main_thread!
        raise AudioError, "SDL audio must run on the main thread" unless Thread.current == Thread.main
      end

      def sdl_error
        @sdl3.SDL_GetError
      rescue StandardError
        "unknown SDL error"
      end
    end
  end
end
