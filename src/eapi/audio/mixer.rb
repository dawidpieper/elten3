# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3.

module Audio
  class Mixer < Node
    attr_reader :clock, :mode

    def initialize(format:, mode: :available, end_when_empty: false, low_latency: false)
      raise UnsupportedOperation, "Unknown mixer mode #{mode}" unless [:available, :continuous].include?(mode)
      @mode = mode
      @inputs = []
      flags = Bass::BASS_STREAM_DECODE | Bass::BASS_MIXER_RESUME | Bass.sample_flags(format)
      flags |= Bass::BASS_MIXER_NONSTOP if mode == :continuous
      flags |= Bass::BASS_MIXER_END if end_when_empty
      super(Bass::BASS_Mixer_StreamCreate.call(format.sample_rate, format.channels, flags),
            format: format, low_latency: low_latency)
    end

    def add(source, clock: false, paused: false, matrix: nil, ramp_in: true)
      raise Error, "Stream already belongs to a mixer" if source.mixer_input
      input = MixerInput.new(self, source, clock: clock, paused: paused, matrix: matrix, ramp_in: ramp_in)
      @inputs << input
      source.mixer_input = input
      @clock = input if clock
      input
    end

    def inputs
      @inputs.dup
    end

    def status
      return :eof if super == :eof
      return :waiting if @clock && !@clock.paused? && @clock.source.status == :waiting
      return :ready if @mode == :continuous
      @inputs.any? { |input| !input.paused? && input.source.status == :ready } ? :ready : :waiting
    end

    def clock=(input)
      raise ArgumentError, "Clock must be a mixer input" if input && !@inputs.include?(input)
      (input || @clock)&.set_clock(!input.nil?)
      @clock = input
    end

    def remove(input)
      return unless @inputs.delete(input)
      source = input.source
      Bass::BASS_Mixer_ChannelRemove.call(source.handle)
      source.mixer_input = nil
      @clock = nil if @clock == input
    end

    def clear
      @inputs.last.remove until @inputs.empty?
    end

    def close
      clear
      super
    end
  end

  class MixerInput
    attr_reader :mixer, :source

    def initialize(mixer, source, clock:, paused:, matrix:, ramp_in:)
      @mixer, @source = mixer, source
      @flags = 0
      @flags |= Bass::BASS_MIXER_CHAN_MATRIX if matrix
      @flags |= Bass::BASS_MIXER_CHAN_NORAMPIN unless ramp_in
      connect(paused, clock)
      self.matrix = matrix if matrix.is_a?(Array)
    rescue Exception
      Bass::BASS_Mixer_ChannelRemove.call(source.handle) if @connected
      raise
    end

    def pause
      flag(Bass::BASS_MIXER_CHAN_PAUSE, true)
    end

    def resume
      connect(false, @mixer.clock == self) unless flag(Bass::BASS_MIXER_CHAN_PAUSE, false)
    end

    def paused?
      flags = Bass::BASS_Mixer_ChannelFlags.call(@source.handle, 0, 0)
      flags.anybits?(Bass::BASS_MIXER_CHAN_PAUSE)
    end

    def set_clock(enabled)
      raise Error, Bass.error_name unless flag(Bass::BASS_MIXER_CHAN_LIMIT, enabled)
    end

    def matrix=(matrix)
      raise UnsupportedOperation, "Add this input with matrix: true" unless @flags.anybits?(Bass::BASS_MIXER_CHAN_MATRIX)
      values = matrix.flatten
      unless values.size == @source.format.channels * @mixer.format.channels
        raise FormatMismatch, "Invalid mixer matrix"
      end
      raise Error, Bass.error_name if Bass::BASS_Mixer_ChannelSetMatrix.call(@source.handle, values.pack("f*")) == 0
    end

    def volume
      @source.volume
    end

    def volume=(value)
      @source.volume = value
    end

    def pan
      @source.pan
    end

    def pan=(value)
      @source.pan = value
    end

    def remove
      @mixer.remove(self)
    end

    private

    def connect(paused, clock)
      flags = paused ? @flags | Bass::BASS_MIXER_CHAN_PAUSE : @flags
      flags |= Bass::BASS_MIXER_CHAN_LIMIT if clock
      raise Error, Bass.error_name if Bass::BASS_Mixer_StreamAddChannel.call(@mixer.handle, @source.handle, flags) == 0
      @connected = true
    end

    def flag(mask, enabled)
      raise Error, "Mixer input has been removed" unless @source.mixer_input == self
      Bass::BASS_Mixer_ChannelFlags.call(@source.handle, enabled ? mask : 0, mask) != 0xffffffff
    end
  end

  class GraphReader
    attr_reader :format

    def initialize(node, format)
      @format = format
      if format == node.format
        @node = node
      else
        @node = @converter = Mixer.new(format: format, end_when_empty: true)
        @converter.add(node, matrix: true, clock: true, ramp_in: false)
      end
    rescue Exception
      close
      raise
    end

    def handle
      @node.handle
    end

    def status
      @node.status
    end

    def read_pcm_into(buffer, frames: nil)
      @node.read_pcm_into(buffer, frames: frames)
    end

    def close
      @converter&.close
      @node = nil
    end
  end
end
