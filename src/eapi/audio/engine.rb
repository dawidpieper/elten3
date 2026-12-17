# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

module Audio
  class Device
    attr_reader :id, :name, :driver

    def initialize(id:, name:, driver:, flags:)
      @id = Integer(id)
      @name = name.to_s.dup.freeze
      @driver = driver.to_s.dup.freeze
      @flags = Integer(flags)
      freeze
    end

    def enabled?
      (@flags & 1) != 0
    end

    def disabled?
      !enabled?
    end

    def default?
      (@flags & 2) != 0
    end

    def default_alias?
      default? && @driver.empty?
    end

    def initialized?
      (@flags & 4) != 0
    end

    def to_s
      @name
    end

    def ==(other)
      other.instance_of?(self.class) && @id == other.id && @driver == other.driver
    end

    alias eql? ==

    def hash
      [self.class, @id, @driver].hash
    end
  end

  class << self
    def init(window)
      Bass.init(window)
    end

    def update(cleanup: false)
      Sound.update_slide_events if Thread.current == $mainthread
      Bass.cleanup_memory_streams if cleanup
    end

    def version
      "BASS Audio Library #{Bass.version}"
    end

    def credits
      "#{version} (Copyright (c) 1999-2020 Un4seen Developments Ltd. All rights reserved.)"
    end

    def effects_available?
      Bass.effects_available?
    end

    def soundfont=(file)
      Bass::BASS_SetConfigPtr.call(Bass::BASS_CONFIG_MIDI_DEFFONT, file)
    end

    def output_devices
      Bass.soundcards.reject { |device| device.id == 0 }
    end

    def input_devices
      Bass.microphones
    end

    def output_device
      id = Bass.output_device_id
      output_devices.find { |device| device.id == id }
    end

    def configure_devices(output:, input:)
      card = output.empty? ? -1 : output_devices.find { |device| device.name == output }&.id
      Bass.setdevice(card, force: false) if card != nil
      devices = input_devices
      mic = devices.find { |device| device.name == input } || devices.find(&:default?)
      Bass.setrecorddevice(mic&.id || -1)
    end

    def play_once(file = nil, data: nil, volume: 100, pitch: 100, pan: 50, ignore_elten_volume: false)
      return false if !file && data.to_s.empty?
      volume = volume.to_f
      if ignore_elten_volume == true || volume < 0
        volume = [volume.abs, 100].min
      else
        volume = (volume * Configuration.volume.to_f / 100).clamp(1, 100).to_i
      end
      play_stream(file, data, volume / 200.0, pitch, Configuration.usepan ? pan : nil)
    end

    def play_file(file, volume: 100, pitch: 100, pan: 50)
      play_stream(file, nil, volume.to_f / 100.0, pitch, pan, float: true)
    end

    private

    def play_stream(file, data, volume, pitch, pan, float: false)
      flags = Bass::BASS_STREAM_AUTOFREE
      flags |= Bass::BASS_SAMPLE_FLOAT if float
      stream = if data != nil
        Bass.create_file_stream_from_memory(data, flags)
      else
        Bass.create_file_stream_from_path(file, 0, flags)
      end
      if stream == 0
        Log.error("Cannot play sound #{file.inspect}: #{Bass.error_name}")
        return false
      end
      result = Bass.play_autofree_stream(stream) do |channel|
        Bass::BASS_ChannelSetAttribute.call(channel, Bass::BASS_ATTRIB_VOL, volume)
        if pitch.to_f != 100
          frequency = [0].pack("f")
          Bass::BASS_ChannelGetAttribute.call(channel, Bass::BASS_ATTRIB_FREQ, frequency)
          Bass::BASS_ChannelSetAttribute.call(channel, Bass::BASS_ATTRIB_FREQ, frequency.unpack1("f") * pitch.to_f / 100)
        end
        Bass::BASS_ChannelSetAttribute.call(channel, Bass::BASS_ATTRIB_PAN, pan.to_f / 50 - 1) if pan != nil
      end
      result != 0
    end
  end
end

class OutputAudioDevice < Audio::Device
end

class InputAudioDevice < Audio::Device
  def loopback?
    (@flags & 8) != 0
  end
end
