# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3.

module Audio
  class Splitter
    def initialize(source, outputs:, low_latency: false)
      raise ArgumentError, "Expected at least one output" if outputs < 1
      @outputs = []
      outputs.times { @outputs << SplitStream.new(source, low_latency: low_latency) }
    rescue Exception
      close
      raise
    end

    def output(index)
      @outputs.fetch(index)
    end

    def close
      @outputs&.each(&:close)
    end
  end

  class SplitStream < Node
    BUFFER_LOCK = Mutex.new

    attr_reader :capacity_frames

    def initialize(source, low_latency: false, capacity_frames: nil)
      raise ArgumentError, "Invalid buffer capacity" if capacity_frames && capacity_frames <= 0
      format = source.format
      BUFFER_LOCK.synchronize do
        sibling = source.branches.find { |branch| branch.is_a?(SplitStream) }
        flags = split_flags(sibling)
        handle = create_split(source, flags, sibling, capacity_frames)
        super(handle, format: format, low_latency: low_latency, source: source)
      end
      @start = source.position_frames.to_i
      @read = 0
    end

    def reset
      raise Error, Bass.error_name if Bass::BASS_Split_StreamReset.call(@handle) == 0
      @start = @source.position_frames.to_i
      @read = 0
    end

    def available_frames
      size = Bass::BASS_Split_StreamGetAvailable.call(@handle)
      raise Error, Bass.error_name if size == 0xffffffff
      @format.frames_for_bytes(size)
    end

    def read_pcm_into(buffer, frames: nil)
      count = super
      @read += count.to_i
      count
    end

    def dropped_frames
      played = @mixer_input ? position_frames.to_i : @read
      [@source.position_frames.to_i - @start - played - available_frames, 0].max
    end

    private

    def split_flags(_sibling)
      Bass::BASS_STREAM_DECODE
    end

    def create_split(source, flags, sibling, capacity)
      if sibling
        @capacity_frames = sibling.capacity_frames
        raise ArgumentError, "Split outputs share a buffer" if capacity && capacity > @capacity_frames
      else
        original = Bass::BASS_GetConfig.call(Bass::BASS_CONFIG_SPLIT_BUFFER)
        length = capacity ? (1000.0 * capacity / source.format.sample_rate).ceil : original
        if original != length
          raise Error, Bass.error_name if Bass::BASS_SetConfig.call(Bass::BASS_CONFIG_SPLIT_BUFFER, length) == 0
        end
        @capacity_frames = source.format.frames_for_seconds(length / 1000.0)
      end
      Bass::BASS_Split_StreamCreate.call(source.handle, flags, nil)
    ensure
      Bass::BASS_SetConfig.call(Bass::BASS_CONFIG_SPLIT_BUFFER, original) if original && original != length
    end
  end

  class Tap < SplitStream
    def status
      return :ready if available_frames > 0
      @source.status == :eof ? :eof : :waiting
    end

    private

    def split_flags(sibling)
      mode = sibling && !sibling.is_a?(Tap) ? Bass::BASS_SPLIT_SLAVE : Bass::BASS_SPLIT_DSP
      super | mode
    end
  end

  class Playback < Node
    attr_reader :output_device

    def initialize(source, output_device: nil, low_latency: false)
      @output_device = output_device
      format = source.format
      flags = Bass::BASS_MIXER_RESUME | Bass::BASS_MIXER_END | Bass.sample_flags(format)
      handle = Bass.with_output_device(output_device&.id) do
        Bass::BASS_Mixer_StreamCreate.call(format.sample_rate, format.channels, flags)
      end
      super(handle, format: format, low_latency: low_latency, source: source)
      if Bass::BASS_Mixer_StreamAddChannel.call(handle, source.handle, Bass::BASS_MIXER_CHAN_NORAMPIN) == 0
        raise Error, Bass.error_name
      end
    rescue Exception
      close
      raise
    end

    def play
      raise Error, Bass.error_name if Bass.play_stream(@handle) == 0
    end

    alias resume play

    def pause
      Bass::BASS_ChannelPause.call(@handle) != 0
    end

    def stop
      Bass::BASS_ChannelStop.call(@handle) != 0
    end

    def playing?
      Bass::BASS_ChannelIsActive.call(@handle) == 1
    end

    def paused?
      Bass::BASS_ChannelIsActive.call(@handle) == 3
    end

    def output_device=(device)
      id = Bass.ensure_output_device(device&.id)
      raise Error, Bass.error_name if Bass::BASS_ChannelSetDevice.call(@handle, id) == 0
      @output_device = device
    end
  end
end
