# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

class Recorder
  def initialize(file, encoder = nil)
    encoder ||= WaveAudioEncoder.new
    @output = FileRecorderOutput.new(file)
    @paused = @stopping = false
    @mutex = Mutex.new
    @pending_pcm = "".b
    format = Audio::Format.new(sample_rate: 48000, channels: 2, sample_type: :s16le)
    @capture = Audio::Capture.open(format: format)
    $recording = true
    buffer_bytes = [encoder.recording_buffer_bytes.to_i, 4096].max
    @thread = Thread.new { reader_thread(buffer_bytes) }
    session = encoder.start(@output, frequency: format.sample_rate, channels: format.channels)
    @mutex.synchronize do
      @session = session
      session.process_pcm(@pending_pcm) unless @pending_pcm.empty?
      @pending_pcm = nil
    end
  rescue Exception
    stop_reader if @capture
    session&.close
    @output&.close
    raise
  end

  def stop
    return if @stopping
    stop_reader
    @mutex.synchronize { @session.finish }
  ensure
    @output&.close
    @output = nil
  end

  def pause
    return if @stopping
    $recording = false
    @paused = true
    @capture.pause
  end

  def resume
    return if @stopping
    @capture.resume
    @paused = false
    $recording = true
  end

  def paused
    @paused && !@stopping
  end

  private

  def stop_reader
    $recording = false
    @stopping = true
    @thread&.join(1)
    @capture.close
  end

  def reader_thread(buffer_bytes)
    format = @capture.format
    frames = format.frames_for_bytes(buffer_bytes, strict: false)
    buffer = "\0".b * format.bytes_for_frames(frames)
    until @stopping
      if @paused
        sleep(0.02)
        next
      end
      count = @capture.read_pcm_into(buffer)
      break if count == nil
      if count == 0
        sleep(0.01)
        next
      end
      data = buffer.byteslice(0, format.bytes_for_frames(count))
      @mutex.synchronize do
        if @session
          @session.process_pcm(data)
        else
          @pending_pcm << data
        end
      end
    end
  rescue Exception
    Log.error("Recorder reader error: #{$!.class}: #{$!.message} #{$@}")
  end

  class << self
    def start(file, encoder = nil)
      new(file, encoder)
    end

    def opus_recording(file, bitrate = 64, framesize = 60, application = 2048, usevbr = 1, timelimit = 0, tags: nil, denoise: nil)
      denoise = (Configuration.usedenoising == :conferences_and_recording) if denoise == nil
      new(file, OpusAudioEncoder.new(bitrate, framesize, application, usevbr, :tags => tags, :denoise => denoise))
    end

    def vorbis_recording(file, bitrate = 64)
      new(file, VorbisAudioEncoder.new(bitrate))
    end

    def wave_recording(file)
      new(file, WaveAudioEncoder.new)
    end

    def encode_file(source, output, encoder = nil, max_duration_seconds: 0)
      sink = FileRecorderOutput.new(output)
      encode_to_output(source, sink, encoder || WaveAudioEncoder.new, :max_duration_seconds => max_duration_seconds)
    ensure
      sink.close if sink != nil
    end

    def encode_data(source, encoder = nil)
      sink = MemoryRecorderOutput.new
      encode_to_output(source, sink, encoder || WaveAudioEncoder.new)
      sink.data
    ensure
      sink.close if sink != nil
    end

    def encode_pcm_file(pcm, output, encoder = nil, frequency: 48000, channels: 1, interactive: true)
      sink = FileRecorderOutput.new(output)
      encode_pcm_to_output(pcm, sink, encoder || WaveAudioEncoder.new, :frequency => frequency, :channels => channels, :interactive => interactive)
    ensure
      sink.close if sink != nil
    end

    def encode_pcm_data(pcm, encoder = nil, frequency: 48000, channels: 1, interactive: true)
      sink = MemoryRecorderOutput.new
      encode_pcm_to_output(pcm, sink, encoder || WaveAudioEncoder.new, :frequency => frequency, :channels => channels, :interactive => interactive)
      sink.data
    ensure
      sink.close if sink != nil
    end

    def opus_encoder(bitrate = 64, framesize = 60, application = 2048, usevbr = 1, tags: nil, denoise: false)
      OpusAudioEncoder.new(bitrate, framesize, application, usevbr, :tags => tags, :denoise => denoise)
    end

    def vorbis_encoder(bitrate = 64, tags: nil)
      VorbisAudioEncoder.new(bitrate, :tags => tags)
    end

    def wave_encoder
      WaveAudioEncoder.new
    end

    def encode_opus_file(source, output, bitrate = 64, framesize = 60, application = 2048, usevbr = 1, timelimit = 0, tags = nil)
      encode_file(
        source,
        output,
        opus_encoder(bitrate, framesize, application, usevbr, :tags => tags),
        :max_duration_seconds => timelimit
      )
    end

    def copy_opus_file(source, output, tags)
      encode_opus_file(source, output, 64, 20, 2048, 0, 0, tags)
    end

    def encode_vorbis_file(source, output, bitrate = 64)
      encode_file(source, output, vorbis_encoder(bitrate))
    end

    def get_vorbis_data(source, bitrate = 64)
      encode_data(source, vorbis_encoder(bitrate))
    end

    def encode_wave_file(source, output)
      encode_file(source, output, wave_encoder)
    end

    private

    def encode_pcm_to_output(pcm, output, encoder, frequency: 48000, channels: 1, interactive: true)
      frequency = frequency.to_i > 0 ? frequency.to_i : 48000
      channels = [[channels.to_i, 1].max, 2].min
      pcm = pcm.to_s.b
      if encoder.normalize_source? && frequency != encoder.source_frequency
        format = Audio::Format.new(sample_rate: frequency, channels: channels, sample_type: :s16le)
        decoder = Audio.from_pcm(pcm, format: format).open_stream
        return encode_stream(decoder, output, encoder, interactive: interactive)
      end
      session = encoder.start(output, :frequency => frequency, :channels => channels)
      offset = 0
      chunk_size = 262144
      while offset < pcm.bytesize
        loop_update if interactive
        raise Interrupt if interactive && key_pressed?(:key_escape)
        chunk = pcm.byteslice(offset, chunk_size)
        session.process_pcm(chunk)
        offset += chunk.bytesize
      end
      pcm.bytesize
    ensure
      session.finish if session != nil
    end

    def encode_to_output(source, output, encoder, max_duration_seconds: 0)
      decoder = Audio::Decoder.new(file: source, float: false, prescan: true)
      encode_stream(decoder, output, encoder, max_duration_seconds: max_duration_seconds)
    end

    def encode_stream(decoder, output, encoder, max_duration_seconds: 0, interactive: true)
      rate = encoder.normalize_source? ? encoder.source_frequency : decoder.format.sample_rate
      format = decoder.format.with(sample_rate: rate, channels: encoder.source_channels(decoder), sample_type: :s16le)
      reader = decoder.open_reader(format: format)
      session = encoder.start(output, frequency: format.sample_rate, channels: format.channels, source_channel: decoder)
      pump_stream(reader, decoder, session, interactive, max_duration_seconds)
    ensure
      begin
        session&.finish
      ensure
        reader&.close
        decoder.close
      end
    end

    def pump_stream(stream, decoder, session, interactive, max_duration_seconds)
      format = stream.format
      frames = format.frames_for_bytes(2_097_152, strict: false)
      limit = (format.sample_rate * max_duration_seconds.to_f).floor if max_duration_seconds.to_f > 0
      buffer = "\0".b * format.bytes_for_frames(frames)
      total = 0
      loop do
        count = stream.read_pcm_into(buffer, frames: frames).to_i
        break if count == 0 && !decoder.connected?
        loop_update if interactive
        if count > 0
          take = limit ? [count, limit - total].min : count
          session.process_pcm(buffer.byteslice(0, format.bytes_for_frames(take))) if take > 0
          total += count
          break if limit && total >= limit
          break if session.respond_to?(:completed?) && session.completed?
        else
          sleep(0.01)
        end
        if interactive && key_pressed?(:key_escape)
          play_sound("cancel")
          break
        end
      end
      format.bytes_for_frames(total)
    end
  end
end
