# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

class WaveAudioEncoder < AudioEncoder
  def start(output, frequency: 48000, channels: 2, source_channel: nil)
    super(output, :frequency => frequency, :channels => channels, :source_channel => source_channel)
    @format = Audio::Format.new(sample_rate: @frequency, channels: @channels, sample_type: :s16le)
    @data_size = 0
    @sample_bytes = @format.bytes_per_frame
    @queue = "".b
    @output.write(self.class.header(@format, 0))
    self
  end

  def feed(data)
    return 0 if data == nil || data.bytesize <= 0
    @queue << data.to_s.b
    bytes = @queue.bytesize / @sample_bytes * @sample_bytes
    return 0 if bytes <= 0
    chunk = @queue.byteslice(0, bytes)
    @queue = @queue.byteslice(bytes..-1) || "".b
    @output.write(chunk)
    @data_size += chunk.bytesize
    chunk.bytesize
  end

  def finish
    feed("".b)
    @output.rewrite(0, self.class.header(@format, @data_size))
    close
  end

  def self.header(format, size)
    type = format.sample_type == :float32le ? 3 : 1
    fields = [type, format.channels, format.sample_rate, format.bytes_per_second, format.bytes_per_frame, format.bytes_per_sample * 8]
    "RIFF".b << [36 + size].pack("V") << "WAVEfmt " << [16].pack("V") <<
      fields.pack("vvVVvv") << "data" << [size].pack("V")
  end
end
