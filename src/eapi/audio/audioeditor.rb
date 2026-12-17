# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

module EltenAPI
  class AudioEditor
    def verify
      raise RuntimeError, "Already closed" if @tempfile == nil
    end

    def initialize(type = :file, content = nil, frequency = nil, channels = nil)
      @tempfilename = EltenPath.join(Dirs.temp, "audioedit_#{rand(36**16).to_s(36)}.tmp")
      @tempfile = File.open(@tempfilename, "w+b")
      if type == :file
        import_file(content)
      else
        @frequency = frequency
        @channels = channels
        @tempfile.write([@frequency, @channels, content.bytesize / 4].pack("IIQ"))
        @tempfile.write(content)
      end
      @left = 0
      @right = size
    rescue Exception
      free if @tempfile
      raise
    end

    def size
      verify
      @tempfile.pos = 8
      @tempfile.read(8).unpack1("Q")
    end

    def play(from = 0, to = -1)
      verify
      to = size + to if to < 0
      from, to = to, from if to < from
    end

    def stop
      verify
    end

    def free
      verify
      stop
      @tempfile.close
      File.delete(@tempfilename) if File.file?(@tempfilename)
      @tempfile = nil
    end

    private

    def import_file(file)
      stream = Audio.open(file).open_stream
      @frequency = stream.format.sample_rate
      @channels = stream.format.channels
      @tempfile.write([@frequency, @channels, 0].pack("IIQ"))
      chunk_frames = stream.format.frames_for_bytes(2_097_152, strict: false)
      buffer = "\0".b * stream.format.bytes_for_frames(chunk_frames)
      total = 0
      loop do
        frames = stream.read_pcm_into(buffer)
        if frames.to_i > 0
          total += @tempfile.write(buffer.byteslice(0, stream.format.bytes_for_frames(frames)))
        elsif stream.connected?
          sleep(0.01)
        else
          break
        end
        loop_update
      end
      @tempfile.seek(8)
      @tempfile.write([total].pack("Q"))
    ensure
      stream&.close
    end
  end
end
