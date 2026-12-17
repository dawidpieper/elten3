# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3.

module Audio
  class GainSource < Source
    attr_reader :source, :format, :value, :envelope

    def initialize(source, value: nil, envelope: nil)
      @source = source.format.sample_type == :float32le ? source : SampleFormatSource.new(source, :sample_type => :float32le)
      @format = @source.format
      @envelope = normalize_envelope(envelope)
      @value = value == nil ? 1.0 : Float(value)
      raise ArgumentError, "Audio volume must be finite" if !@value.finite?
    end

    def duration
      @source.duration
    end

    def metadata
      @source.metadata
    end

    def each_full_buffer(chunk_frames: DEFAULT_CHUNK_FRAMES)
      return enum_for(__method__, :chunk_frames => chunk_frames) if !block_given?
      frame_offset = 0
      channels = @format.channels
      @source.each_buffer(:chunk_frames => chunk_frames) do |buffer|
        samples = PCM.decode(buffer.data, buffer.format)
        for frame in 0...buffer.frame_count
          gain = @envelope == nil ? @value : @envelope.value_at(@format.seconds_for_frames(frame_offset + frame))
          for channel in 0...channels
            index = frame * channels + channel
            samples[index] *= gain
          end
        end
        frame_offset += buffer.frame_count
        yield Buffer.new(:data => PCM.encode(samples, @format), :format => @format, :metadata => buffer.metadata)
      end
      self
    end

    private

    def normalize_envelope(envelope)
      return nil if envelope == nil
      return envelope if envelope.is_a?(Envelope)
      Envelope.new(envelope)
    end
  end

  class PanSource < Source
    attr_reader :source, :format, :value, :envelope

    def initialize(source, value: nil, envelope: nil)
      @source = source.format.sample_type == :float32le ? source : SampleFormatSource.new(source, :sample_type => :float32le)
      @format = @source.format
      @envelope = envelope == nil || envelope.is_a?(Envelope) ? envelope : Envelope.new(envelope)
      @value = value == nil ? 0.0 : Float(value)
      raise ArgumentError, "Audio pan must be finite" if !@value.finite?
    end

    def duration
      @source.duration
    end

    def metadata
      @source.metadata
    end

    def each_full_buffer(chunk_frames: DEFAULT_CHUNK_FRAMES)
      return enum_for(__method__, :chunk_frames => chunk_frames) if !block_given?
      return @source.each_buffer(:chunk_frames => chunk_frames) { |buffer| yield buffer } if @format.channels < 2
      frame_offset = 0
      channels = @format.channels
      @source.each_buffer(:chunk_frames => chunk_frames) do |buffer|
        samples = PCM.decode(buffer.data, buffer.format)
        for frame in 0...buffer.frame_count
          pan = (@envelope == nil ? @value : @envelope.value_at(@format.seconds_for_frames(frame_offset + frame))).clamp(-1.0, 1.0)
          left_gain = pan > 0.0 ? 1.0 - pan : 1.0
          right_gain = pan < 0.0 ? 1.0 + pan : 1.0
          samples[frame * channels] *= left_gain
          samples[frame * channels + 1] *= right_gain
        end
        frame_offset += buffer.frame_count
        yield Buffer.new(:data => PCM.encode(samples, @format), :format => @format, :metadata => buffer.metadata)
      end
      self
    end
  end

  class ProcessorSource < Source
    attr_reader :source, :format

    def initialize(source)
      @source = source.format.sample_type == :float32le ? source : SampleFormatSource.new(source, :sample_type => :float32le)
      @format = @source.format
    end

    def duration
      @source.duration
    end

    def metadata
      @source.metadata
    end

    def each_full_buffer(chunk_frames: DEFAULT_CHUNK_FRAMES, &block)
      return enum_for(__method__, chunk_frames: chunk_frames) if !block
      input = PushStream.new(format: @format)
      with_output(input) do |output|
        buffer = "\0".b * @format.bytes_for_frames(chunk_frames)
        @source.each_buffer(chunk_frames: chunk_frames) do |chunk|
          written = input.write_frames(chunk.data, frames: chunk.frame_count)
          raise Error, "Incomplete audio processor input" if written != chunk.frame_count
          drain(output, buffer, chunk_frames, &block)
        end
        input.finish
        drain(output, buffer, chunk_frames, finishing: true, &block)
      end
      self
    ensure
      input&.close
    end

    private

    def drain(output, buffer, frames, finishing: false)
      loop do
        count = finishing ? frames : [frames, output.available_frames.to_i].min
        break if count <= 0
        read = output.read_pcm_into(buffer, frames: count)
        break if read.to_i <= 0
        data = buffer.byteslice(0, @format.bytes_for_frames(read))
        yield Buffer.new(data: data, format: @format, metadata: metadata)
      end
    end
  end

  class TempoSource < ProcessorSource
    def initialize(source, attribute:, value:)
      super(source)
      @attribute = Integer(attribute)
      @value = Float(value)
      raise ArgumentError, "Audio tempo attribute must be finite" if !@value.finite?
      if @attribute == Bass::BASS_ATTRIB_TEMPO && @value <= -100.0
        raise ArgumentError, "Audio tempo must be greater than -100%"
      end
      if @attribute == Bass::BASS_ATTRIB_TEMPO_FREQ && @value <= 0.0
        raise ArgumentError, "Audio tempo frequency must be positive"
      end
    end

    def duration
      value = @source.duration
      return nil if value == nil
      case @attribute
      when Bass::BASS_ATTRIB_TEMPO
        value / (1.0 + @value / 100.0)
      when Bass::BASS_ATTRIB_TEMPO_FREQ
        value * @format.sample_rate / @value
      else
        value
      end
    end

    private

    def with_output(input)
      handle = Bass::BASS_FX_TempoCreate.call(input.handle, Bass::BASS_STREAM_DECODE | Bass::BASS_SAMPLE_FLOAT)
      raise UnsupportedOperation, "Tempo processing is unavailable" if handle == 0
      output = Stream.new(handle, format: @format)
      if Bass::BASS_ChannelSetAttribute.call(handle, @attribute, @value) == 0
        raise UnsupportedOperation, "Cannot set offline audio attribute: #{Bass.error_name}"
      end
      yield output
    ensure
      output&.close
    end
  end

  class NativeEffectSource < ProcessorSource
    def initialize(source, effect)
      super(source)
      @effect = effect
    end

    private

    def with_output(input)
      effect = @effect.respond_to?(:audio_clone) ? @effect.audio_clone : @effect.dup
      raise UnsupportedOperation, "Cannot attach native audio effect" if !effect.__send__(:bind, input.handle)
      yield input
    ensure
      effect.close if effect.respond_to?(:close)
    end
  end

  class EffectSource < Source
    attr_reader :source, :effect, :format

    def initialize(source, effect)
      raise ArgumentError, "Audio effect must respond to #process" if !effect.respond_to?(:process)
      @effect = effect
      if native_effect?(effect)
        @delegate = NativeEffectSource.new(source, effect)
        @source = source
        @format = @delegate.format
      else
        source = source.format.sample_type == :float32le ? source : SampleFormatSource.new(source, :sample_type => :float32le)
        target_frequency = effect.respond_to?(:output_frequency) ? effect.output_frequency(source.format.sample_rate, source.format.channels) : source.format.sample_rate
        target_frequency = source.format.sample_rate if target_frequency == nil || target_frequency.to_i <= 0
        source = source.resample(:to => target_frequency.to_i) if source.format.sample_rate != target_frequency.to_i
        output_channels = effect.respond_to?(:output_channels) ? effect.output_channels(source.format.channels, source.format.sample_rate) : source.format.channels
        @source = source
        @format = source.format.with(:channels => output_channels.to_i, :sample_type => :float32le)
        @delegate = nil
      end
    end

    def duration
      return @delegate.duration if @delegate != nil
      tail = @effect.respond_to?(:tail_duration) ? @effect.tail_duration : 0.0
      @source.duration != nil && tail != nil ? @source.duration + tail : nil
    end

    def metadata
      @source.metadata
    end

    def each_full_buffer(chunk_frames: DEFAULT_CHUNK_FRAMES)
      return enum_for(__method__, :chunk_frames => chunk_frames) if !block_given?
      if @delegate != nil
        @delegate.each_buffer(:chunk_frames => chunk_frames) { |buffer| yield buffer }
        return self
      end
      instance = @effect.respond_to?(:audio_clone) ? @effect.audio_clone : @effect.dup
      instance.reset if instance.respond_to?(:reset)
      processing_frames = [(@source.format.sample_rate * 0.02).round, 1].max
      @source.each_buffer(:chunk_frames => processing_frames) do |buffer|
        data = SoundEffect.process_frame(instance, buffer.data, @source.format.sample_rate, @source.format.channels)
        @format.frames_for_bytes(data.bytesize)
        yield Buffer.new(:data => data, :format => @format, :metadata => buffer.metadata)
      end
      SoundEffect.each_tail([instance], @source.format.sample_rate, @source.format.channels) do |data|
        yield Buffer.new(:data => data, :format => @format, :metadata => metadata)
      end
      self
    ensure
      begin
        instance.close if instance != nil && instance.respond_to?(:close)
      rescue Exception
      end
    end

    private

    def native_effect?(effect)
      effect.respond_to?(:native?) && effect.native? == true
    end
  end
end
