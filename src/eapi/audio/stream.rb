# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3.

module Audio
  class Node
    attr_reader :format, :handle, :mixer_input

    def initialize(handle, format: nil, low_latency: false, source: nil)
      raise Error, "Cannot open audio stream: #{Bass.error_name}" if handle == 0
      @handle = handle
      @format = format || Bass.stream_format(handle)
      @source = source
      @source.branches << self if @source
      if low_latency
        Bass::BASS_ChannelSetAttribute.call(handle, Bass::BASS_ATTRIB_NOBUFFER, 1)
        Bass::BASS_ChannelSetAttribute.call(handle, Bass::BASS_ATTRIB_BUFFER, 0.1)
      end
    rescue Exception
      close
      raise
    end

    def closed?
      @handle.to_i == 0
    end

    def close
      return if closed?
      @mixer_input&.remove
      @source&.branches&.delete(self)
      @branches&.dup&.each(&:close)
      handle, @handle = @handle, 0
      release(handle)
    end

    def open_reader(format: nil)
      GraphReader.new(self, format || @format)
    end

    def playback(output_device: nil, low_latency: false)
      Playback.new(self, output_device: output_device, low_latency: low_latency)
    end

    def tap(capacity_frames: nil)
      Tap.new(self, capacity_frames: capacity_frames)
    end

    def status
      case Bass::BASS_ChannelIsActive.call(@handle)
      when 0 then :eof
      when 1 then :ready
      else :waiting
      end
    end

    def position_frames
      bytes = Bass::BASS_ChannelGetPosition.call(@handle, 0)
      @format.frames_for_bytes(bytes) if bytes >= 0
    end

    def available_frames
      bytes = Bass::BASS_ChannelGetData.call(@handle, nil, 0)
      @format.frames_for_bytes(bytes) if bytes >= 0
    end

    def read_pcm_into(buffer, frames: nil)
      frames ||= @format.frames_for_bytes(buffer.bytesize)
      size = @format.bytes_for_frames(frames)
      raise ArgumentError, "Invalid PCM read size" if size < 0 || size > buffer.bytesize || size >= 0x10000000
      return 0 if size == 0
      # Fiddle writes bypass Ruby's copy-on-write for shared string slices.
      buffer.setbyte(0, buffer.getbyte(0))
      read_frames(buffer, size)
    end

    def volume
      attribute(Bass::BASS_ATTRIB_VOL)
    end

    def volume=(value)
      set_attribute(Bass::BASS_ATTRIB_VOL, value)
    end

    def pan
      attribute(Bass::BASS_ATTRIB_PAN)
    end

    def pan=(value)
      set_attribute(Bass::BASS_ATTRIB_PAN, value)
    end

    protected

    attr_writer :mixer_input

    def branches
      @branches ||= []
    end

    private

    def read_frames(buffer, size)
      bytes = Bass::BASS_ChannelGetData.call(@handle, buffer, size)
      return @format.frames_for_bytes(bytes) if bytes >= 0
      error = Bass::BASS_ErrorGetCode.call
      raise Error, Bass.error_name(error) unless error == Bass::BASS_ERROR_ENDED
      nil
    end

    def attribute(id)
      data = "\0".b * 4
      raise Error, Bass.error_name if Bass::BASS_ChannelGetAttribute.call(@handle, id, data) == 0
      data.unpack1("f")
    end

    def set_attribute(id, value)
      raise Error, Bass.error_name if Bass::BASS_ChannelSetAttribute.call(@handle, id, value.to_f) == 0
    end

    def release(handle)
      Bass.free_stream(handle)
    end
  end

  class Stream < Node
    def length_frames
      bytes = Bass::BASS_ChannelGetLength.call(@handle, 0)
      @format.frames_for_bytes(bytes) if bytes >= 0
    end

    def seekable?
      false
    end

    def seek(frame)
      Bass::BASS_ChannelSetPosition.call(@handle, @format.bytes_for_frames(frame), 0) != 0
    end

    def position
      @format.seconds_for_frames(position_frames.to_i)
    end

    def position=(seconds)
      seek(@format.frames_for_seconds(seconds))
    end

    def frequency
      attribute(Bass::BASS_ATTRIB_FREQ)
    end

    def frequency=(hz)
      set_attribute(Bass::BASS_ATTRIB_FREQ, hz)
    end

    def discard_frames(frames)
      count = 0
      while count < frames
        size = @format.bytes_for_frames([frames - count, 65536].min)
        read = read_frames(nil, size)
        break unless read && read > 0
        count += read
      end
      count
    end
  end

  class PushStream < Stream
    attr_reader :capacity_frames

    def initialize(format:, capacity_frames: nil)
      raise ArgumentError, "Invalid buffer capacity" if capacity_frames && capacity_frames <= 0
      @capacity_frames = capacity_frames
      flags = Bass::BASS_STREAM_DECODE | Bass.sample_flags(format)
      super(Bass::BASS_StreamCreate.call(format.sample_rate, format.channels, flags, Bass::STREAMPROC_PUSH, nil), format: format)
    end

    def buffered_frames
      bytes = Bass::BASS_StreamPutData.call(@handle, nil, 0)
      raise Error, Bass.error_name if bytes < 0
      @format.frames_for_bytes(bytes)
    end

    alias available_frames buffered_frames

    def status
      return :eof if closed?
      return :ready if buffered_frames > 0
      @finished ? :eof : :waiting
    end

    def write_frames(buffer, frames: nil, offset_frames: 0)
      raise Error, "Stream already finished" if @finished
      offset = @format.bytes_for_frames(offset_frames)
      frames ||= @format.frames_for_bytes(buffer.bytesize - offset)
      size = @format.bytes_for_frames(frames)
      raise ArgumentError, "Invalid PCM write size" if offset < 0 || size < 0 || offset + size > buffer.bytesize
      if @capacity_frames
        frames = [frames, @capacity_frames - buffered_frames].min
        return 0 if frames <= 0
        size = @format.bytes_for_frames(frames)
      end
      buffer = buffer.byteslice(offset, size) if offset != 0
      raise Error, Bass.error_name if Bass::BASS_StreamPutData.call(@handle, buffer, size) < 0
      frames
    end

    def finish
      raise Error, Bass.error_name if Bass::BASS_StreamPutData.call(@handle, nil, Bass::BASS_STREAMPROC_END) < 0
      @finished = true
    end

    def reset
      raise Error, Bass.error_name unless seek(0)
      @finished = false
      self
    end
  end
end
