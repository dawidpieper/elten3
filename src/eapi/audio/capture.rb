# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3.

module Audio
  class Capture < Stream
    MICROPHONE_RATES = [48000, 44100, 96000, 88200, 192000, 176400, 384000, 64000, 32000, 24000, 22050, 16000, 8000].freeze
    CARD_RATES = [192000, 176400, 96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 8000].freeze

    def self.open(device: nil, format: nil, nonblocking: true)
      new(device, format, nonblocking)
    end

    def self.try_open(**options)
      open(**options)
    rescue Error => error
      Log.error(error.message)
      nil
    end

    def initialize(device, format, nonblocking)
      @nonblocking = nonblocking
      device = device.id if device.respond_to?(:id)
      handle = Bass.with_record_device(device) do
        input = if format
          Bass::BASS_RecordStart.call(format.sample_rate, format.channels, Bass.sample_flags(format), nil, nil)
        else
          detect_format(device ? CARD_RATES : MICROPHONE_RATES)
        end
        raise Error, "Cannot start recording: #{Bass.error_name}" if input == 0
        input
      end
      super(handle, format: format)
    end

    def pause
      !closed? && Bass::BASS_ChannelPause.call(@handle) != 0
    end

    def resume
      !closed? && Bass::BASS_ChannelPlay.call(@handle, 0) != 0
    end

    def read_pcm_into(buffer, frames: nil)
      return super if @nonblocking || frames == 0 || buffer.empty?
      loop do
        count = super
        return count if count != 0
        sleep(0.005)
        return nil if closed?
      end
    end

    alias buffered_frames available_frames

    def reset
      discard_frames(available_frames.to_i)
    end

    private

    def detect_format(rates)
      handle = start_recording(0, 0)
      return handle if handle != 0
      rates.each do |rate|
        handle = Bass::BASS_RecordStart.call(rate, 0, Bass::BASS_SAMPLE_FLOAT, nil, nil)
        return handle if handle != 0
        16.downto(1) do |channels|
          handle = start_recording(rate, channels)
          return handle if handle != 0
        end
      end
      0
    end

    def start_recording(rate, channels)
      handle = Bass::BASS_RecordStart.call(rate, channels, Bass::BASS_SAMPLE_FLOAT, nil, nil)
      return handle if handle != 0
      Bass::BASS_RecordStart.call(rate, channels, 0, nil, nil)
    end

    def release(handle)
      Bass::BASS_ChannelStop.call(handle)
    end
  end
end
