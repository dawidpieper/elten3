# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 



class EltenAPI::Conference::Core
def self.wake_and_join_thread(thread)
  return if thread==nil || thread==Thread.current
  loop do
    begin
      thread.wakeup if thread.alive?
    rescue ThreadError
    end
    break if thread.join(0.05)!=nil
  end
end

  def self.format(channels = 2, float: false)
    Audio::Format.new(sample_rate: 48000, channels: channels, sample_type: float ? :float32le : :s16le)
  end

  class AudioGraph
    attr_reader :channel, :whispers, :streams, :outstreams, :monitor, :upload, :playback,
                :stream_listener, :microphone, :recording, :effects, :output, :echo, :saver

    def initialize
      @nodes = []
      @pcm = EltenAPI::Conference::Core.format
      @float = @pcm.with(sample_type: :float32le)
      @channel = mixer
      @monitor = mixer
      @outstreams = mixer
      @monitor.add(@outstreams)
      @whispers = mixer
      @whisper_playback = @whispers.playback(low_latency: true)

      listen = mixer
      @channel_recording = @channel.tap(capacity_frames: 131072)
      listen.add(@channel)
      listen.add(@monitor)
      reference = listen.tap(capacity_frames: 4800)
      @playback = listen.playback(low_latency: true)
      @echo = mixer(@pcm)
      @echo.add(reference, clock: true)
      @saver = mixer(@float, low_latency: false)
      @saver.add(@channel_recording)

      @recording = mixer(@pcm)
      @effects = Audio::EffectChain.new(@recording)
      @microphone = Audio::PushStream.new(format: @pcm)
      @upload = mixer(@pcm)
      @upload.add(@microphone, clock: true)
      @streams = mixer
      split = Audio::Splitter.new(@streams, outputs: 2, low_latency: true)
      @stream_listener = @monitor.add(split.output(0))
      @upload.add(split.output(1))
    rescue Exception
      close
      raise
    end

    def reset_capture(volume)
      @capture&.close
      @capture = Audio::Capture.try_open
      return unless @capture
      @capture.volume = volume
      @recording.add(@capture)
    end

    def play(device)
      @whisper_playback.stop
      @playback.stop
      @whisper_playback.output_device = nil
      @playback.output_device = device
      @whisper_playback.play
      @playback.play
    end

    def channels=(channels)
      format = @pcm.with(channels: channels)
      @output&.close
      @own_recording&.close
      @output = @upload.open_reader(format: format)
      @own_recording = Audio::PushStream.new(format: format)
      @saver.add(@own_recording)
    end

    def save_output(data)
      @own_recording.write_frames(data)
    end

    def read_save(buffer, drain: false)
      frames = @saver.format.frames_for_bytes(buffer.bytesize)
      if !drain && @own_recording
        low, high = [@channel_recording.available_frames, @own_recording.buffered_frames].minmax
        frames = [frames, [low, high - 12000].max].min
      end
      count = @saver.read_pcm_into(buffer, frames: frames)
      buffer.byteslice(0, @saver.format.bytes_for_frames(count)) if count && count > 0
    end

    def close
      @playback&.close
      @whisper_playback&.close
      @capture&.close
      @effects&.close
      @output&.close
      @own_recording&.close
      @microphone&.close
      @nodes.reverse_each(&:close)
    end

    private

    def mixer(format = @float, low_latency: format == @float)
      node = Audio::Mixer.new(format: format, low_latency: low_latency)
      @nodes << node
      node
    end
  end

class WaitingUser
attr_accessor :id, :name
end

class VorbisSave
  MAX_QUEUED_BYTES = 4 * 1024**2

  def initialize(file, float_input: false)
    @queue = []
    @queued_bytes = 0
    @accepting_pcm = true
    @queue_mutex = Mutex.new
    @mutex = Mutex.new
    @output = File.open(file, "wb")
    @encoder = VorbisAudioEncoder.new(500, float_input: float_input, vbr: true)
    @encoder.start(@output, frequency: 48000, channels: 2)
  rescue Exception
    if @output
      @output.close
      FileUtils.rm_f(file)
    end
    raise
  end

  def push(pcm)
    @queue_mutex.synchronize do
      return false unless @accepting_pcm
      if @queued_bytes + pcm.bytesize > MAX_QUEUED_BYTES
        @accepting_pcm = false
        @overflow = true
        return false
      end

      @queue << pcm
      @queued_bytes += pcm.bytesize
      true
    end
  end

  def flush
    @mutex.synchronize do
      return if @output.closed?

      encode_queued
      report_overflow
    end
  end

  def close
    @mutex.synchronize do
      return if @output.closed?

      @queue_mutex.synchronize { @accepting_pcm = false }
      begin
        encode_queued
        @encoder.finish
        report_overflow
      ensure
        begin
          @encoder.close
        ensure
          @queue_mutex.synchronize do
            @queue.clear
            @queued_bytes = 0
          end
          @output.close
        end
      end
    end
  end

  private

  def encode_queued
    frames = @queue_mutex.synchronize do
      queued, @queue = @queue, []
      @queued_bytes = 0
      queued
    end
    frames.each { |pcm| @encoder.feed(pcm) }
  end

  def report_overflow
    overflow = @queue_mutex.synchronize do
      exceeded, @overflow = @overflow, false
      exceeded
    end
    raise IOError, "Recording track stopped because the audio buffer is full" if overflow
  end
end

  class ChannelPosition
    attr_accessor :x, :y, :dir
    attr_reader :mutex

    def initialize
      @x = @y = @dir = 0
      @mutex = Mutex.new
    end

    def self.relative(x, y, listener_x, listener_y, dir, rotate_axes: false)
      rx = (x - listener_x) / 8.0
      ry = (y - listener_y) / 8.0
      return [rx, ry] if dir == 0 || (!rotate_axes && (rx == 0 || ry == 0))

      angle = -dir * Math::PI / 180
      sn, cs = Math.sin(angle), Math.cos(angle)
      [rx * cs - ry * sn, rx * sn + ry * cs]
    end

    def self.gain(rx, ry)
      [1 - Math.hypot(rx, ry) / 2, 0].max
    end
  end

  class FrameQueue
    Limit = 512

    def initialize
      @frames = {}
      @mutex = Mutex.new
    end

    def push(key, frame)
      @mutex.synchronize do
        @frames[key] = frame
        @frames.shift if @frames.size > Limit
      end
    end

    def pop_if_above(buffer_size)
      @mutex.synchronize do
        @frames.delete(@frames.keys.min) if @frames.size > buffer_size
      end
    end

    def take_for_save
      @mutex.synchronize do
        @frames.keys.sort.filter_map do |key|
          entry = @frames[key]
          received_at = entry.last
          next if received_at.nil?
          entry[-1] = nil
          [entry.first, received_at]
        end
      end
    end
  end

  module SaveSilence
    SaveGap = 0.2
    SaveWindow = 1.5
    SaveIdle = 30

    def begin_save(dir, id, savetime)
      @ogg_mutex.synchronize do
        return if @ogg || @closing
        msec = ((Time.now.to_f - savetime) * 1000).round
        @ogg_file = File.open(File.join(dir, save_path(msec, id)), "wb")
        begin
          @ogg = OpusOggWriter.new(@ogg_file, @channels, @preskip)
          start_save_timeline
        rescue Exception
          @ogg_file.close
          raise
        end
      end
    end

    def end_save
      @ogg_mutex.synchronize do
        return unless @ogg
        begin
          time = save_clock
          save_queued_frames(time)
          fill_save_gap(time)
          add_save_silence(1) if @ogg.granulepos == 0
        ensure
          begin
            @ogg.close
          ensure
            @ogg_file.close
            @ogg = @ogg_file = nil
          end
        end
      end
    end

    def fill_save_silence(time = save_clock)
      @ogg_mutex.synchronize do
        next if @ogg.nil?
        commit_save_frames(time)
        next if !@save_pending.empty? || time - @received_at.to_f < SaveIdle
        save_queued_frames(time)
        fill_save_gap(time)
      end
    rescue Exception
      stop_save($!)
    end

    private

    def save_clock
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def save_file_name(text)
      text.to_s.gsub(/[\\\/:*?"<>|\x00-\x1f]/, "_")
    end

    def save_queued_frames(time)
      @queue.take_for_save.each { |frame, received_at| @save_pending << [frame, 0, received_at, time] }
      commit_save_frames(time, true)
    end

    def save_frame(frame, lostframes, received_at)
      return if received_at.nil?
      @ogg_mutex.synchronize do
        next if @ogg.nil?
        time = save_clock
        @save_pending << [frame, lostframes, received_at, time]
        commit_save_frames(time)
      end
    rescue Exception
      stop_save($!)
    end

    def stop_save(error)
      log(2, "Conference: stopping save of #{@username}: #{error.class}: #{error.message}")
      end_save
    rescue Exception
      log(2, "Conference: closing save of #{@username} failed: #{$!.class}: #{$!.message}")
    end

    def start_save_timeline
      @save_started_at = @save_heard_at = save_clock
      @save_pending = []
    end

    def commit_save_frames(time, all = false)
      until @save_pending.empty?
        frame, lostframes, received_at, saved_at = @save_pending.first
        if received_at < @save_started_at
          @save_pending.shift
          next
        end
        samples = opus_packet_samples(frame)
        if received_at - @save_heard_at >= SaveGap
          break if !all && time - saved_at < SaveWindow
          add_save_silence(save_gap_frames(samples), samples)
        else
          add_save_silence(lostframes, samples)
        end
        @save_pending.shift
        @ogg.write_packet(frame, samples)
        @save_heard_at = received_at if received_at > @save_heard_at
      end
    end

    def save_gap_frames(unit)
      return 0 if unit <= 0
      first_at = @save_pending.first[2]
      position = @ogg.granulepos
      missing = nil
      @save_pending.each_with_index do |(frame, lostframes, received_at), i|
        break if received_at - first_at > SaveWindow
        samples = opus_packet_samples(frame)
        position += (i > 0 ? [lostframes, 0].max * samples : 0) + samples
        gap = ((received_at - @save_started_at) * 48000).to_i - position
        missing = gap if missing.nil? || gap < missing
      end
      missing / unit
    end

    def fill_save_gap(time)
      samples = save_frame_samples
      return if samples <= 0
      missing = ((time - @save_started_at) * 48000).to_i - samples - @ogg.granulepos
      add_save_silence(missing / samples)
    end

    def add_save_silence(frames, samples = save_frame_samples)
      return if frames <= 0 || samples <= 0
      total = frames * samples
      [2880, 960, 480, 240, 120].each do |size|
        count, total = total.divmod(size)
        write_silence_packets(count, size)
      end
    end

    def write_silence_packets(count, samples)
      return if count <= 0
      @silence_packets ||= {}
      packet = @silence_packets[samples] ||= encode_silence(samples)
      count.times { @ogg.write_packet(packet, samples) }
    end

    def encode_silence(samples)
      encoder = Opus::Encoder.new(48000, @channels)
      packet = encoder.encode("\0" * (samples * 2 * @channels), samples)
      raise RuntimeError, "Opus could not encode #{samples} samples of silence" if packet.empty?
      packet
    ensure
      encoder&.free
    end

    def save_frame_samples
      (@framesize * 48).to_i
    end

    def opus_packet_samples(packet)
      toc = packet.to_s.getbyte(0)
      return save_frame_samples if toc.nil?
      config = toc >> 3
      frame = if config < 12
        [480, 960, 1920, 2880][config % 4]
      elsif config < 16
        [480, 960][config % 2]
      else
        [120, 240, 480, 960][config % 4]
      end
      count = case toc & 3
      when 0 then 1
      when 3 then packet.getbyte(1).to_i & 0x3f
      else 2
      end
      samples = frame * count
      samples > 0 && samples <= 5760 ? samples : save_frame_samples
    end
  end

  class SpatialReceiver
    attr_reader :stream, :listener_x, :listener_y

    def initialize(position, spatialization, channels, format)
      @position, @spatialization, @channels = position, spatialization, channels
      @mutex = Mutex.new
      @stream = Audio::PushStream.new(format: format)
    end

    def set_mixer(mixer, whisper_mixer = nil)
      @mutex.synchronize do
        return if @closing || @target_mixer == mixer
        mixer.add(@stream)
        whisper_mixer.add(@whisper) if @whisper
        @target_mixer = mixer
      end
    end

    def update_position
      @mutex.synchronize do
        return if @closing
        @listener_x, @listener_y, @listener_dir = @position.x, @position.y, @position.dir
        update_gain
      end
    end

    def set_hrtf(hrtf)
      @mutex.synchronize do
        return if @hrtf.equal?(hrtf) && (!hrtf || @hrtf_effect)
        @hrtf.remove_effect(@hrtf_effect) if @hrtf_effect
        @hrtf = hrtf
        effect = @hrtf&.add_effect(@channels)
        @hrtf_effect = effect && effect >= 0 ? effect : nil
      end
    end

    def free
      return if @closing
      @closing = true
      EltenAPI::Conference::Core.wake_and_join_thread(@thread)
      begin
        set_hrtf(nil)
      ensure
        @mutex.synchronize { close_audio }
      end
    rescue Exception
      log(2, "Conference: #{self.class} free error: #{$!.class}: #{$!.message}")
    end

    private

    def close_audio
      @stream&.close
    end

    def listener_moved?
      @listener_x != @position.x || @listener_y != @position.y || @listener_dir != @position.dir
    end

    def update_gain
      return if @listener_x <= 0 || @listener_y <= 0 || @transmitter_x <= 0 || @transmitter_y <= 0
      @rx, @ry = ChannelPosition.relative(@transmitter_x, @transmitter_y, @listener_x, @listener_y, @listener_dir, rotate_axes: true)
      return if @spatialization == 2

      apply_gain(ChannelPosition.gain(@rx, @ry))
    end

    def apply_gain(gain)
      if @spatialization == 0 && @rx
        pan = @rx.clamp(-1, 1)
        @stream.pan = pan
        @whisper.pan = pan if @whisper
      end
      @stream.volume = gain
      @whisper.volume = gain if @whisper
    end

    def spatialize(pcm)
      x = @absolute_x || @rx
      y = @absolute_y || (@ry == 0 ? -0.075 : @ry)
      @hrtf.set_bilinear(@hrtf_effect, $usebilinearhrtf == 1)
      @hrtf.process(@hrtf_effect, pcm, x, 0, y)
    end
  end

  class Receiver < SpatialReceiver
    include SaveSilence

    attr_reader :decoder, :losses, :username, :volume, :effects

    def initialize(channels, framesize, preskip, spatialization, position, username, volume, whisper: false)
      @framesize, @preskip, @username = framesize, preskip, username
      @pcm_format = EltenAPI::Conference::Core.format(channels)
      format = spatialization == 0 ? @pcm_format : EltenAPI::Conference::Core.format(float: true)
      super(position, spatialization, channels, format)
      @whisper = Audio::PushStream.new(format: format) if whisper
      @effects = Audio::EffectChain.new(@stream)
      @decoder = Opus::Decoder.new(48000, channels)
      @ogg_mutex = Mutex.new
      @queue = FrameQueue.new
      @losses = []
      @lastindex = @last_frame_id = 0
      setvolume(volume)
      @thread = Thread.new { receive }
    rescue Exception
      @decoder&.free
      @whisper&.close
      @stream&.close
      raise
    end

    def setvolume(volume)
      @volume = volume.is_a?(Array) ? volume.first : 100
      update_position
    end

    def reset
      @mutex.synchronize { @decoder.reset }
    end

    def set_vst_target(target = :stream)
      @mutex.synchronize do
        @effects.target = target == :preprocessor ? preprocessor : @stream
      end
    end

    def preprocess(frame, bitrate = 128)
      @mutex.synchronize do
        processor = preprocessor
        pcm = @predecoder.decode(frame)
        return "".b if pcm.empty?
        frames = processor.write_frames(pcm)
        processed = "\0".b * pcm.bytesize
        processor.read_pcm_into(processed, frames: frames)
        @preencoder.bitrate = bitrate * 1000
        @preencoder.encode(processed, frames)
      end
    end

    def put(frame, type = 1, x = -1, y = -1, frame_id = 0, index = -1)
      return if @closing || !@thread.alive? || (index <= @lastindex && index >= 100)
      @received_at = save_clock
      key = index < 100 ? index + 65535 : index
      @queue.push(key, [frame, type, x, y, frame_id, @received_at])
      @lastindex = index
      @thread.wakeup
    end

    private

    def close_audio
      begin
        end_save
      rescue Exception
        log(2, "Conference: #{@username} save close error: #{$!.class}: #{$!.message}")
      end
      @effects.close
      @preprocessor&.close
      @predecoder&.free
      @preencoder&.free
      @decoder.free
      @whisper&.close
      super
    end

    def preprocessor
      @predecoder ||= Opus::Decoder.new(48000, @channels)
      @preencoder ||= Opus::Encoder.new(48000, @channels)
      @preprocessor ||= Audio::PushStream.new(format: @pcm_format)
    end

    def apply_gain(gain)
      level = @volume > 100 ? 1 + (@volume - 100) / 10.0 : @volume / 100.0
      super(gain * level)
    end

    def receive
      until @closing
        sleep(0.001)
        buffer = ($conferencesaudiobuffer || 0).clamp(0, 400)
        while !@closing && (packet = @queue.pop_if_above(buffer))
          process_frame(*packet)
        end
        Thread.stop unless @closing
      end
    rescue Exception
      log(2, "Conference: Decoding error: #{$!} #{$@}") unless @closing
    end

    def process_frame(frame, type, x, y, frame_id, received_at)
      output = type == 3 ? @whisper : @stream
      lost = 0
      if @last_frame_id != 0 && frame_id != 0
        lost = frame_id - @last_frame_id - 1
        lost += 60000 if frame_id < 100 && @last_frame_id > 59000
        @losses << lost
        @losses.shift if @losses.size > 6000
        @mutex.synchronize do
          [lost, 3].min.times do
            pcm = lost == 1 ? @decoder.decode(nil) : @decoder.decode(frame, true)
            write_audio(output, pcm)
          end
        end
      end
      @last_frame_id = frame_id
      update_source(x, y)
      save_frame(frame, lost, received_at)
      @mutex.synchronize do
        written = write_audio(output, @decoder.decode(frame))
        pending = output.buffered_frames
        output.discard_frames(pending) if pending - written > buffer_cutoff
      end
    end

    def write_audio(output, pcm)
      return 0 if pcm.empty?
      return output.write_frames(pcm) if @spatialization == 0

      samples = Audio::PCM.decode(pcm, @pcm_format)
      if @hrtf_effect && (@absolute_x || (@rx && @stream_x != -1))
        pcm = spatialize(samples.pack("e*"))
      elsif @channels == 1
        stereo = []
        samples.each { |sample| stereo << sample << sample }
        pcm = stereo.pack("e*")
      else
        pcm = samples.pack("e*")
      end
      output.write_frames(pcm)
    end
  end

  class Transmitter < Receiver
    attr_reader :transmitter_x, :transmitter_y
    attr_accessor :speech_requested, :chat_temp

    def initialize(channels, framesize, preskip, spatialization, position, username, volume = nil)
      @transmitter_x = @transmitter_y = -1
      @absolute_x = @absolute_y = 0 if spatialization == 2
      @speech_requested = false
      @chat_temp = ""
      super(channels, framesize, preskip, spatialization, position, username, volume, whisper: true)
    end

    def move_absolute(x, y)
      @absolute_x, @absolute_y = x, y
    end

    def move(x, y)
      return if x <= 0 || y <= 0
      @transmitter_x, @transmitter_y = x, y
      update_position
    end

    private

    def save_path(msec, id)
      "transmitters/#{msec}_#{id}_#{save_file_name(@username)}.opus"
    end

    def buffer_cutoff
      @pcm_format.frames_for_seconds([($conferencesaudiobuffercutoff || 250) / 1000.0, 0.01].max)
    end

    def update_source(x, y)
      return if @spatialization == 2 || !x || !y
      move(x, y) if x != @transmitter_x || y != @transmitter_y || listener_moved?
    end
  end

  class Stream < Receiver
    attr_reader :stream_x, :stream_y, :user_x, :user_y, :streamid, :userid
    attr_accessor :name

    def initialize(channels, framesize, preskip, spatialization, position, x, y, streamid, name, userid, username, volume = nil, master_volume = 100)
      @stream_x = @user_x = x
      @stream_y = @user_y = y
      @streamid, @name, @userid = streamid, name, userid
      @master_volume = master_volume.clamp(0, 100)
      super(channels, framesize, preskip, spatialization, position, username, volume)
    end

    def put(frame, frame_id = 0, index = -1)
      super(frame, 1, nil, nil, frame_id, index)
    end

    def master_volume=(volume)
      @master_volume = volume.clamp(0, 100)
      update_position
    end

    def set_user_position(x, y)
      @user_x, @user_y = x, y
      update_position
    end

    def move(x, y)
      return if x <= 0 || y <= 0
      @stream_x, @stream_y = x, y
      update_position
    end

    private

    def save_path(msec, id)
      "streams/#{msec}_#{id}_#{save_file_name(@username)}_#{save_file_name(@streamid)}.opus"
    end

    def buffer_cutoff
      @pcm_format.frames_for_seconds(0.25)
    end

    def update_source(_x, _y)
      update_position if listener_moved?
    end

    def update_gain
      gain = @master_volume / 100.0
      if @spatialization != 2 && @listener_x > 0 && @listener_y > 0
        if @stream_x == -1
          @rx = @ry = 0
        else
          x, y = @stream_x > 0 ? [@stream_x, @stream_y] : [@user_x, @user_y]
          @rx, @ry = ChannelPosition.relative(x, y, @listener_x, @listener_y, @listener_dir)
        end
        gain *= ChannelPosition.gain(@rx, @ry)
      end
      apply_gain(gain)
    end
  end

  class ChannelObject < SpatialReceiver
    attr_reader :id, :resid, :transmitter_x, :transmitter_y

    def initialize(id, resid, position, x, y, spatialization, framesize)
      @id, @resid, @framesize = id, resid, framesize
      @transmitter_x, @transmitter_y = x, y
      super(position, spatialization, 2, EltenAPI::Conference::Core.format(float: true))
      update_position
      @thread = Thread.new { play }
    rescue Audio::Error => error
      playback_failure(error)
    end

    def take_playback_failure
      return false if @closing || !@playback_failed || @failure_reported
      @failure_reported = true
    end

    def set_mixer(mixer)
      super unless @playback_failed
    rescue Audio::Error => error
      playback_failure(error)
    end

    private

    def playback_failure(error)
      return if @closing || @playback_failed
      @playback_failed = true
      log(2, "Conference: object #{@id} playback failed: #{error}")
    end

    def play
      url = @resid.start_with?("$") ? EltenLink::ConferenceResources.download_url(@resid[1..]) : @resid
      source = Audio::Decoder.new(url: url, loop: true, float: true)
      return if @closing
      mixer = Audio::Mixer.new(format: @stream.format)
      mixer.add(source)
      reader = mixer.open_reader
      render(reader)
    rescue Exception => error
      playback_failure(error)
    ensure
      reader&.close
      mixer&.close
      source&.close
    end

    def render(reader)
      format = @stream.format
      frames = format.frames_for_seconds(@framesize / 1000.0)
      size = format.bytes_for_frames(frames)
      buffer = "\0".b * size
      queue = "".b
      delay = @framesize / 1000.0 - 0.02
      limit = format.frames_for_seconds(0.1)
      until @closing
        read = reader.read_pcm_into(buffer, frames: frames)
        break if read.nil?
        queue << buffer.byteslice(0, format.bytes_for_frames(read))
        if queue.bytesize < size
          sleep(0.01)
          next
        end
        pcm = queue.slice!(0, size)
        update_position if listener_moved?
        @mutex.synchronize do
          if @spatialization != 0 && @hrtf_effect && @rx
            pcm = spatialize(pcm)
          end
          @stream.write_frames(pcm)
        end
        buffered = @stream.buffered_frames
        sleep(delay > 0 ? delay : 0.001)
        sleep(0.02) if buffered > limit
      end
    end
  end

class ChatMessage
attr_accessor :userid, :username, :message, :time
def initialize(userid=0, username="", message="")
@userid, @username, @message = userid, username, message
@time=Time.now
end
end

  class StreamSource
    attr_reader :stream
    attr_accessor :name

    def set_mixer(mixer)
      return if @input&.mixer == mixer
      @input&.remove
      @input = mixer.add(@stream)
    end

    def volume
      (@stream.volume * 100).round
    end

    def volume=(value)
      @stream.volume = value.clamp(0, 100) / 100.0
    end

    def frequency
      @stream.format.sample_rate
    end

    def scrollable?
      false
    end

    def toggleable?
      false
    end

    def free
      @stream.close
    end
  end

  class StreamSourceFile < StreamSource
    attr_reader :file

    def initialize(file)
      @file = file
      @name = File.basename(file, File.extname(file)).encode("UTF-8", invalid: :replace, undef: :replace)
      @stream = Audio::Decoder.new(file: file, float: true)
    end

    def position
      @stream.position
    end

    def position=(seconds)
      @stream.position = [seconds, 0].max
    end

    def scrollable?
      true
    end

    def toggleable?
      true
    end

    def playing?
      !@input&.paused?
    end

    def play
      @input&.resume
    end

    def pause
      @input&.pause
    end

    def toggle
      playing? ? pause : play
    end
  end

  class StreamSourceURL < StreamSourceFile
    attr_reader :url

    def initialize(url)
      @url = @name = url
      @stream = Audio::Decoder.new(url: url, float: true)
    end
  end

  class StreamSourceCard < StreamSource
    attr_reader :cardid

    def initialize(cardid)
      @cardid = cardid
      @name = "card"
      @stream = Audio::Capture.open(device: cardid)
    end
  end

  module StreamSources
    def add_source(source, mixer = @stream_mixer)
      source.set_mixer(mixer)
      @sources << source
      source
    rescue Exception
      source.free
      raise
    end

    def add_file(file)
      add_source(StreamSourceFile.new(file))
    end

    def add_url(url)
      add_source(StreamSourceURL.new(url))
    end

    def add_card(cardid)
      add_source(StreamSourceCard.new(cardid))
    end

    def remove_source(index)
      @sources.delete_at(index)&.free
    end
  end

  include StreamSources

  class OutStream
    include StreamSources

    attr_accessor :x, :y, :frame_id, :frames_remaining
    attr_reader :name, :id, :mutex, :buf, :channels, :output, :listener, :encoder, :sources,
                :locally_muted, :start_time, :volume

    def initialize(name, id, channels, x, y, master_volume = 100)
      @mutex = Mutex.new
      @sources = []
      @name = name.encode("UTF-8", invalid: :replace, undef: :replace)
      @id, @channels, @x, @y = id, channels, x, y
      @buf = "".b
      @frame_id = @frames_remaining = 0
      @start_time = Time.now.to_f
      @encoder = Opus::Encoder.new(48000, channels)
      format = EltenAPI::Conference::Core.format(channels)
      @stream_mixer = Audio::Mixer.new(format: format, low_latency: true)
      @splitter = Audio::Splitter.new(@stream_mixer, outputs: 2)
      @output_mixer = Audio::Mixer.new(format: format)
      @out = @output_mixer.add(@splitter.output(0))
      @output = @output_mixer.open_reader
      @listener = @splitter.output(1)
      @locally_muted = false
      @relative_volume = 1.0
      @master_volume = master_volume.clamp(0, 100)
      self.volume = 100
    rescue Exception
      free
      raise
    end

    def set_mixer(mixer)
      @mutex.synchronize do
        return if @listener_input&.mixer == mixer
        @listener_input&.remove
        @listener_input = mixer.add(@listener)
      end
    end

    def toggle_source(source)
      @mutex.synchronize do
        return if !@sources.include?(source) || !source.toggleable?
        source.toggle
        @frames_remaining = 0 if !active_source?
      end
    end

    def active_source?
      @sources.any? { |source| !source.toggleable? || source.playing? }
    end

    def set_user_position(x, y, dir)
      return if x <= 0 || y <= 0
      rx, ry = @x > 0 ? ChannelPosition.relative(@x, @y, x, y, dir) : [0, 0]
      @mutex.synchronize do
        @listener.pan = rx.clamp(-1, 1)
        @relative_volume = ChannelPosition.gain(rx, ry)
        update_listener_volume
      end
    end

    def volume=(value)
      @mutex.synchronize do
        @volume = value.clamp(0, 100)
        @out.volume = @volume / 100.0
        update_listener_volume
      end
    end

    def master_volume=(value)
      @mutex.synchronize do
        @master_volume = value.clamp(0, 100)
        update_listener_volume
      end
    end

    def locally_muted=(muted)
      @mutex.synchronize do
        @locally_muted = muted == true
        update_listener_volume
      end
    end

    def free
      @mutex.synchronize do
        @sources.each(&:free)
        @sources.clear
        @output&.close
        @output_mixer&.close
        @splitter&.close
        @stream_mixer&.close
        @encoder&.free
        @channels = 0
        @output = @encoder = nil
      end
    end

    private

    def update_listener_volume
      @listener.volume = @locally_muted ? 0.0 : @volume * @master_volume * @relative_volume / 10000.0
    end
  end

def initialize(nick=nil)
@closing=false
@freed=false
@free_mutex=Mutex.new
@whisper=0
@channels=0
@position = ChannelPosition.new
@width=15
@height=15
@sltime=0.05
@input_volume=100
@stream_volume=50
@stream_lastfile=nil
@stream_lastposition=nil
@pushtotalk=false
@pushtotalk_keys=[]
@chid=0
@waiting_channel_id=0
@frame_id=0
@fec_enabled=false
@fec_loss=0.0
@fec_last_update=0.0
@chat=[]
if nick==nil
@username=$name
@token = $token
else
@username="guest: #{nick}"
@token="guest"
end
@muteme=true
@transmitters={}
@objects={}
@streams={}
@outstreams=[]
@volumes={@username=>[100,true,false,true]}
@default_self_volume = true
@session_volumes={}
@speakers={}
@volume=100
@muted=false
@stream_mutex = Mutex.new
@saver_mutex=Mutex.new
@fullsave_mutex=Mutex.new
@fullsave_members_mutex = Mutex.new
@lastframe_mutex=Mutex.new
@saver_file=nil
@saver_filename=nil
@waiting_users=[]
@callingplaying=true
@voip=EltenLink::VoIP.new
@voip.set_packet_method(:tcp) if $conferencestcponly==1
@encoder=nil
@speexdsp=nil
@speexdsp_echo=nil
@speexdsp_framesize=0
@encoder_mutex = Mutex.new
@record_mutex = Mutex.new
@lastframe=""
@voip.on_receive {|userid, type, message, p1, p2, p3, p4, index| onreceive(userid, type, message, p1, p2, p3, p4, index)}
@voip.on_status{|latency,sendbytes,receivedbytes,curlost,curpackets,time|onstatus(latency,sendbytes,receivedbytes,curlost,curpackets,time)}
@framesize=0
@bitrate=0
@stream_framesize=0
@stream_bitrate=0
@hrtf=nil
@hrtf_framesize=nil
@hrtf_spatialization=nil
@voip.on_params {|params|onparams(params)}
@voip.on_ping {|t|onping(t)}
@voip.connect(@username, @token)
@volumes.clear if @voip.multi_session
@device = nil
@sources = []
@audio = AudioGraph.new
@stream_mixer = @audio.streams
@audio.stream_listener.volume = @stream_volume / 100.0
snd = getsound("conference_whisper")
@whisper_sound = Sound.new(stream: snd) if snd
reset
@channel_hooks=[]
@waitingchannel_hooks=[]
@volumes_hooks=[]
@streammute_hooks = []
@user_hooks=[]
@waitinguser_hooks=[]
@status_hooks=[]
@text_hooks=[]
@ping_hooks=[]
@diceroll_hooks=[]
@change_hooks=[]
@mystreams_hooks=[]
@streams_hooks=[]
@speaker_hooks=[]
@recorder_thread = Thread.new { recorder_thread }
@output_thread = Thread.new { output_thread }
@saver_thread = Thread.new { saver_thread }
@processor_thread = Thread.new { processor_thread }
rescue Exception
  @closing = true
  @audio&.close
  @whisper_sound&.close
  @voip&.free
  raise
end
def filestream(ind=-1)
if ind==-1
r=@sources.find{|s|s.is_a?(StreamSourceFile)}
return r if r!=nil
for s in @outstreams
r=s.sources.find{|s|s.is_a?(StreamSourceFile)}
return r if r!=nil
end
return nil
else
return nil if @outstreams[ind]==nil
@outstreams[ind].sources.find{|s|s.is_a?(StreamSourceFile)}
end
end
def cardstream(ind=-1)
if ind==-1
@sources.find{|s|s.is_a?(StreamSourceCard)}
else
return nil if @outstreams[ind]==nil
@outstreams[ind].sources.find{|s|s.is_a?(StreamSourceCard)}
end
end
def get_source(ind, sub)
return nil if @outstreams[ind]==nil
return @outstreams[ind].sources[sub]
end
def toggle_source(source)
outstream=@outstreams.find{|stream|stream.sources.include?(source)}
return outstream.toggle_source(source) if outstream!=nil
return nil if !@sources.include?(source)
source.toggle
end
def pushtotalk
return @pushtotalk
end
def pushtotalk=(v)
@pushtotalk=(v==true)
@change_hooks.each{|h|h.call("pushtotalk", v==true)}
end
def pushtotalk_keys
@pushtotalk_keys
end
def pushtotalk_keys=(v)
v=[] if !v.is_a?(Array)
@pushtotalk_keys=v
end
def saving?
return @saver_file!=nil || @fullsave_chat!=nil || @fullsave_myrec!=nil || @fullsave_dir!=nil
end
def begin_fullsave(dir)
end_save if saving?
Dir.mkdir(dir) if !FileTest.exist?(dir)
Dir.mkdir(dir+"/transmitters") if !FileTest.exist?(dir+"/transmitters")
Dir.mkdir(dir+"/streams") if !FileTest.exist?(dir+"/streams")
chat = File.open("#{dir}/chat.csv", "wb")
begin
  chat.write("time,transmitter,username,message\n")
  chat.write("#{Time.now.strftime("%Y-%m-%d %H:%M:%S")},0,,\"Begin of save\"\n")
rescue Exception
  chat.close
  raise
end
myrec = open_vorbis_save("#{dir}/myrec.ogg")
@fullsave_mutex.synchronize {
@fullsave_dir=dir
@fullsave_time=Time.now.to_f
@fullsave_chat = chat
@fullsave_myrec = myrec
}
@transmitters.to_a.each { |id, transmitter| begin_member_save(transmitter, id) }
@streams.to_a.each { |id, stream| begin_member_save(stream, id) }
begin_save(dir+"/mixed.ogg")
rescue Exception
log(2, "Conference: full save error "+$!.to_s+" "+$@.to_s)
end
def begin_member_save(member, id)
  member.begin_save(@fullsave_dir, id, @fullsave_time)
rescue Exception
  log(2, "Conference: cannot start save of #{id}: #{$!.class}: #{$!.message}")
end

def begin_save(file)
end_single_save if @saver_file
log(-1, "Conference: beginning save to file #{file}")
case File.extname(file).downcase
when ".w64"
fp=File.open(file, "wb")
fp.write("\0"*160)
@saver_mutex.synchronize {
drain_saver
@saver_file=fp
@saver_filename=file
}
when ".ogg"
fp = open_vorbis_save(file, float_input: true)
@saver_mutex.synchronize {
drain_saver
@saver_file=fp
@saver_filename=file
}
end
rescue Exception
end
def drain_saver
  buf = "\0".b * 2097152
  while (data = @audio.read_save(buf, drain: true))
    yield data if block_given?
    @shoutcast&.write_pcm(data)
    break if data.bytesize < buf.bytesize
  end
end
def open_vorbis_save(file, float_input: false)
  VorbisSave.new(file, float_input: float_input)
rescue Exception
  log(2, "Conference: cannot start Ogg Vorbis save to #{file}: #{$!.class}: #{$!.message}")
  nil
end
def close_vorbis_save(save)
  save&.close
rescue Exception
  log(2, "Conference: Ogg Vorbis save close error: #{$!.class}: #{$!.message}")
end
def flush_vorbis_save(save)
  save&.flush
  true
rescue Exception
  log(2, "Conference: Ogg Vorbis save error: #{$!.class}: #{$!.message}")
  close_vorbis_save(save)
  false
end
def end_save
log(-1, "Conference: ending save")
return if !saving?
fullsave=false
chat = myrec = nil
@fullsave_members_mutex.synchronize do
@fullsave_mutex.synchronize {
fullsave=@fullsave_dir!=nil
@fullsave_dir=nil
@fullsave_time=nil
chat = @fullsave_chat
@fullsave_chat=nil
myrec = @fullsave_myrec
@fullsave_myrec=nil
}
end
begin
  chat&.close
rescue Exception
  log(2, "Conference: chat save close error: #{$!.class}: #{$!.message}")
end
close_vorbis_save(myrec)
if fullsave
(@transmitters.values + @streams.values).compact.each do |member|
  member.end_save
rescue Exception
  log(2, "Conference: save close error for #{member.username}: #{$!.class}: #{$!.message}")
end
end
end_single_save
end
def end_single_save
saver_filename = @saver_mutex.synchronize { @saver_filename if @saver_file }
if saver_filename
case File.extname(saver_filename).downcase
when ".w64"
guids={
"RIFF"=>["726966662E91CF11A5D628DB04C10000"].pack("H*"),
"WAVE"=>["77617665F3ACD3118CD100C04F8EDB8A"].pack("H*"),
"fmt "=>["666D7420F3ACD3118CD100C04F8EDB8A"].pack("H*"),
"fact"=>["66616374F3ACD3118CD100C04F8EDB8A"].pack("H*"),
"data"=>["64617461F3ACD3118CD100C04F8EDB8A"].pack("H*")
}
@saver_mutex.synchronize {
fp=@saver_file
next if fp.nil?
begin
drain_saver { |data| fp.write(data) }
ns=(fp.pos-160)/4/2
siz=fp.pos
fp.seek(0)
fp.write(guids["RIFF"])
fp.write([siz].pack("q"))
fp.write(guids["WAVE"])
fp.write(guids["fmt "])
fp.write([64].pack("q"))
fp.write([3].pack("s"))
fp.write([2].pack("s"))
fp.write([48000].pack("i"))
fp.write([48000*4*2].pack("i"))
fp.write([4*2].pack("s"))
fp.write([32].pack("s"))
fp.write([22].pack("s"))
fp.write("\0"*22)
fp.write(guids["fact"])
fp.write([32].pack("q"))
fp.write([2*ns].pack("q"))
fp.write(guids["data"])
fp.write([24+4*2*ns].pack("q"))
ensure
begin
fp.close
ensure
@saver_file=nil
@saver_filename=nil
end
end
}
when ".ogg"
@saver_mutex.synchronize {
save = @saver_file
drain_saver { |data| save.push(data) } if save
close_vorbis_save(save)
@saver_file=nil
@saver_filename=nil
}
end
end
end
def addg_card(cardid, listen=false)
log(-1, "Conference: mixing card #{cardid}")
remove_card if cardstream!=nil
add_source(StreamSourceCard.new(cardid), listen ? @stream_mixer : @audio.upload)
end
def remove_card
log(-1, "Conference: unmixing cards")
for s in @sources.find_all{|s|s.is_a?(StreamSourceCard)}.dup
s.free
@sources.delete(s)
end
end
def set_stream(file=nil, position=0)
log(-1, "Conference: setting stream from #{file}")
position=@stream_lastposition if file==nil
file=@stream_lastfile if file==nil
@stream_lastfile=file
if file!=nil
remove_stream if filestream!=nil
@stream_mutex.synchronize { add_file(file) }
self.stream_position=position if position!=0 && position!=nil
@change_hooks.each{|h|h.call("streaming", true)}
end
end
def remove_stream(hook=true)
log(-1, "Conference: removing file stream")
@stream_mutex.synchronize {
for s in @sources.find_all{|s|s.is_a?(StreamSourceFile)}.dup
s.free
@sources.delete(s)
end
}
@change_hooks.each{|h|h.call("streaming", false)} if hook
end
def streaming?
return filestream!=nil
end
attr_reader :input_volume, :volume

def input_volume=(volume)
  @input_volume = volume.clamp(0, 300)
  @audio.microphone.volume = @input_volume <= 100 ? @input_volume / 100.0 : 1 + (@input_volume - 100) / 10.0
  @input_volume
end

def volume=(volume)
  @volume = volume.clamp(0, 100)
  @audio.playback.volume = @volume / 100.0
  @volume
end

def stream_position
  @stream_mutex.synchronize { filestream&.position || 0 }
end

def stream_position=(seconds)
  @stream_mutex.synchronize { filestream&.position = seconds }
end
def toggle_stream
if filestream!=nil
@stream_lastposition=stream_position
remove_stream(false)
else
set_stream
end
end
attr_reader :stream_volume

def stream_volume=(volume)
  @stream_volume = volume.clamp(0, 100)
  @audio.stream_listener.volume = @stream_volume / 100.0
  @streams.each_value { |stream| stream.master_volume = @stream_volume }
  @outstreams.each { |stream| stream.master_volume = @stream_volume }
  @stream_volume
end

def stream_add_file(file, name = "", x = 0, y = 0)
  add_outstream(name, x, y) { |stream| stream.add_file(file) }
end

def stream_add_url(url, name = "", x = 0, y = 0)
  add_outstream(name, x, y) { |stream| stream.add_url(url) }
end

def stream_add_card(cardid, name = "", x = 0, y = 0)
  add_outstream(name, x, y) { |stream| stream.add_card(cardid) }
end

def add_outstream(name, x, y)
  id = @voip.stream_add(name, 2, x, y)
  return unless id
  begin
    stream = OutStream.new(name, id, 2, x, y, @stream_volume)
    yield stream
    stream.set_mixer(@audio.outstreams)
  rescue Exception
    stream&.free
    @voip.stream_remove(id)
    raise
  end
  @outstreams << stream
  streams_callback
  stream
end
private :add_outstream

def stream_remove(ind)
if @outstreams[ind]!=nil
s=@outstreams[ind]
id=s.id
@outstreams.delete_at(ind)
s.free
@voip.stream_remove(id)
streams_callback
end
end
def muted
@muted
end
def muted=(mt)
@muted=(mt!=false)
@change_hooks.each{|h|h.call("muted", mt)}
@muted
end
def reset
  @record_mutex.synchronize do
    @audio.reset_capture(@input_volume / 100.0)
    @encoder_mutex.synchronize do
      @speexdsp.noise_reduction = ($usedenoising || 0) > 0 if @speexdsp
      @encoder&.reset
    end
  end
  @audio.play(current_device)
end

def set_device(dev)
dev=dev.force_encoding("UTF-8") if dev!=nil
log(0, "Conference: changing output device to #{dev}")
@device=dev
reset
end

def current_device
  return unless @device
  device = Audio.output_devices.find { |card| card.name == @device && card.enabled? }
  log(1, "Conference: cannot find device named #{@device}") unless device
  device
end

def effective_volume(id, name)
  account = @volumes[name] || [100, false, false, false]
  device = @session_volumes[id]
  device ||= [account[0], true, false, true] if @voip.multi_session && id == @voip.uid
  return account unless device
  [device[0], account[1] || device[1], account[2] || device[2], account[3] || device[3]]
end

def use_for_legacy_listeners
  @voip.use_for_legacy_listeners
end

def setvolume(user, volume=100, muted=false, chat_muted=false, streams_muted=false)
  settings = [volume.clamp(10, 300), muted, chat_muted, streams_muted]
  if user.is_a?(Integer)
    transmitter = @transmitters[user]
    return unless transmitter && @voip.set_session_mutes(user, muted, chat_muted, streams_muted)
    @session_volumes[user] = settings
    transmitter.setvolume(effective_volume(user, transmitter.username))
  else
    @default_self_volume = false if user == @username
    @volumes[user] = settings
    @transmitters.each do |id, transmitter|
      transmitter.setvolume(effective_volume(id, user)) if transmitter.username == user
    end
    muted ? @voip.mute(user) : @voip.unmute(user)
    chat_muted ? @voip.chat_mute(user) : @voip.chat_unmute(user)
    streams_muted ? @voip.streams_mute(user) : @voip.streams_unmute(user)
  end
  apply_monitor_mutes if user == @username || user == @voip.uid
  @volumes_hooks.each { |hook| hook.call(@volumes) }
end

def apply_monitor_mutes
  _, @muteme, _, streams_muted = effective_volume(@voip.uid, @username)
  @audio.monitor.volume = @muteme ? 1.0 : 0.0
  @audio.outstreams.volume = streams_muted ? 1.0 : 0.0
end
def streamid_setvolume(id, volume, mute)
volume=100 if volume>100
volume=10 if volume<10
v=[volume]
stream=@streams[id]
stream.setvolume(v) if stream!=nil
if mute
@voip.streamid_mute(id)
else
@voip.streamid_unmute(id)
end
@streammute_hooks.each{|h|h.call(id, mute)}
end
def kick(userid)
@voip.kick(userid)
end
def accept(userid)
@voip.accept(userid)
end
def ban(username)
@voip.ban(username)
end
def unban(username)
@voip.unban(username)
end
def admin(username)
@voip.admin(username)
end
def unadmin(username)
@voip.unadmin(username)
end
def whitelist(username)
@voip.whitelist(username)
end
def whiteunlist(username)
@voip.whiteunlist(username)
end
def supervise(userid)
@voip.supervise(userid)
t=@transmitters[userid]
t.set_vst_target(:preprocessor) if t!=nil
end
def unsupervise(userid)
@voip.unsupervise(userid)
t=@transmitters[userid]
t.set_vst_target(:stream) if t!=nil
end
def follow(channel)
@voip.follow(channel)
end
def unfollow(channel)
@voip.unfollow(channel)
end
def speech_request
@voip.speech_request
end
def speech_refrain
@voip.speech_refrain
end
def speech_allow(userid, replace=false)
@voip.speech_allow(userid, replace)
end
def speech_deny(userid)
@voip.speech_deny(userid)
end
def coordinates(userid)
u=@transmitters[userid]
return [-1, -1] if u==nil
return u.transmitter_x, u.transmitter_y
end
def on_channel(&block)
@channel_hooks.push(block) if block!=nil
end
def on_waitingchannel(&block)
@waitingchannel_hooks.push(block) if block!=nil
end
def on_user(&block)
@user_hooks.push(block) if block!=nil
end
def on_waitinguser(&block)
@waitinguser_hooks.push(block) if block!=nil
end
def on_volumes(&block)
@volumes_hooks.push(block) if block!=nil
end
def on_streammute(&block)
@streammute_hooks.push(block) if block!=nil
end
def on_status(&block)
@status_hooks.push(block) if block!=nil
end
def on_text(&block)
@text_hooks.push(block) if block!=nil
end
def on_ping(&block)
@ping_hooks.push(block) if block!=nil
end
def on_diceroll(&block)
@diceroll_hooks.push(block) if block!=nil
end
def on_change(&block)
@change_hooks.push(block) if block!=nil
end
def on_mystreams(&block)
@mystreams_hooks.push(block) if block!=nil
end
def on_streams(&block)
@streams_hooks.push(block) if block!=nil
end
def on_speaker(&block)
@speaker_hooks.push(block) if block!=nil
end
def x
return @position.x
end
def y
return @position.y
end
def dir
return @position.dir
end
def goto(id)
@position.mutex.synchronize {
if id!=@voip.uid && @transmitters[id]!=nil
tx, ty = (@transmitters[id].transmitter_x), (@transmitters[id].transmitter_y)
if tx>0 && ty>0
@position.x=tx
@position.y=ty
end
elsif id==@voip.uid
@position.x=(@width+1)/2
@position.y=(@height+1)/2
end
}
position_changed
end
def x=(nx)
@position.mutex.synchronize {
nx=1 if nx<1
nx=@width if nx>@width
@position.x=nx
}
position_changed
nx
end
def y=(ny)
@position.mutex.synchronize {
ny=1 if ny<1
ny=@height if ny>@height
@position.y=ny
}
position_changed
ny
end
def dir=(d)
@position.mutex.synchronize {
@position.dir=d%360
}
d
end
def request_close
return false if @closing
@closing=true
begin
calling_stop
rescue Exception
log(2, "Conference: calling stop error: "+$!.to_s+" "+$@.to_s)
end
hooks=[
@channel_hooks, @waitingchannel_hooks, @volumes_hooks, @streammute_hooks,
@user_hooks, @waitinguser_hooks, @status_hooks, @text_hooks, @ping_hooks,
@diceroll_hooks, @change_hooks, @mystreams_hooks, @streams_hooks, @speaker_hooks
]
hooks.compact.each{|hook|hook.clear}
begin
@voip.request_close
rescue Exception
log(2, "Conference: VoIP close request error: "+$!.to_s+" "+$@.to_s)
end
[@output_thread, @recorder_thread, @saver_thread, @processor_thread].each do |thread|
begin
thread.wakeup if thread!=nil && thread.alive?
rescue ThreadError
end
end
true
end
def free(subs=true)
@free_mutex.synchronize do
return if @freed
request_close
if subs
begin
@voip.free
rescue Exception
log(2, "Conference: VoIP shutdown error: "+$!.to_s+" "+$@.to_s)
end
end
workers=[@output_thread, @recorder_thread, @saver_thread, @processor_thread]
workers.each do |thread|
begin
EltenAPI::Conference::Core.wake_and_join_thread(thread)
rescue Exception
log(2, "Conference: worker shutdown error: "+$!.to_s+" "+$@.to_s)
end
end
@output_thread=@recorder_thread=@saver_thread=@processor_thread=nil
if subs
begin
end_save if saving?
rescue Exception
log(2, "Conference: save close error: "+$!.to_s+" "+$@.to_s)
end
end
begin
if subs
@transmitters.each_value{|transmitter|transmitter.free}
@streams.each_value{|stream|stream.free}
@sources.each{|source|source.free}
@objects.each_value{|object|object.free}
@transmitters.clear
@streams.clear
@sources.clear
@objects.clear
end
rescue Exception
log(2, "Conference: subs error: "+$!.to_s+" "+$@.to_s)
end
begin
shoutcast_stop
@outstreams.each{|stream|stream.free}
@outstreams.clear
if subs
@encoder_mutex.synchronize do
@encoder.free if @encoder!=nil
@speexdsp.free if @speexdsp!=nil
@speexdsp_echo.free if @speexdsp_echo!=nil
@hrtf.free if @hrtf!=nil
end
end
@whisper_sound&.close
@whisper_sound=nil
rescue Exception
log(2, "Conference: Free error: "+$!.to_s+" "+$@.to_s)
end
begin
@audio.close
rescue Exception
log(2, "Conference: Free error: "+$!.to_s+" "+$@.to_s)
end
@freed=true
end
end
def list_channels
@voip.list_channels||[]
end
def join_channel(ch, password=nil)
calling_stop
@voip.join_channel(ch, password)
end
def session?(name, token)
@username==name && @token==token
end
def message_group_call(group_id, call_id=nil)
calling_stop
@voip.message_group_call(group_id, call_id)
end
def leave_channel
calling_stop
@voip.leave_channel
end
def create_channel(params)
calling_stop
resp=@voip.create_channel(params)
if resp.is_a?(Hash)
return resp['id']
else
return nil
end
end
def edit_channel(id, params)
calling_stop
resp=@voip.edit_channel(id, params)
if resp.is_a?(Hash)
return resp['id']
else
return nil
end
end
def send_text(message)
return if message==nil||message==""
messages=[]
if message.bytesize<($udpmaxpacketsize||1400)
messages=[message]
else
buf=message+""
while buf.bytesize>($udpmaxpacketsize||1400)
lastsp=($udpmaxpacketsize||1400)
i=($udpmaxpacketsize||1400)
while i>1000 && lastsp==($udpmaxpacketsize||1400)
i-=1
lastsp=i if buf.getbyte(i)==32
end
messages.push(buf.byteslice(0..lastsp))
buf=buf.byteslice(lastsp+1..-1)
end
messages.push(buf) if buf.bytesize>0
end
for i in 0...messages.size
@voip.send(2, messages[i], (i==messages.size-1)?(0):(1))
end
end
def whisper
@whisper
end
def whisper=(target)
  return @whisper unless target.is_a?(Integer) && target.between?(0, 65_535)
  @encoder_mutex.synchronize do
    @whisper = target
    @whisper_sender = @voip.uid
    @whisper_unavailable = target.positive? && (!@transmitters.key?(target) || Array(@unreachable_whispers).include?(target))
    @whisper_key = nil
    return target if @whisper_unavailable
    if target.positive?
      @whisper_unavailable = true
      @whisper_key = @voip.public_key(target)
      @whisper_aes = OpenSSL::Cipher::AES128.new(:CBC)
      @whisper_aes_key = @whisper_aes.random_key
      @whisper_unavailable = false
    end
  end
  play_sound(target.positive? ? "recording_start" : "recording_stop")
  target
end
def take_object_playback_failure(id, resid)
  object = @objects[id]
  object && object.resid == resid && object.take_playback_failure
end
def object_add(resid, name, x, y)
log(-1, "Conference: adding object #{name} at #{x}, #{y}")
@voip.object_add(resid, name, x, y)
end
def object_remove(id)
log(-1, "Conference: removing object")
@voip.object_remove(id)
end
def ping
@voip.ping
end
def diceroll(t=6)
@voip.diceroll(t)
end
def packetloss
return 0 if @framesize==0
losses=0
all=0
fs=(5000/@framesize.to_f).to_i
for t in @transmitters.values
if t.losses.size>fs
all+=fs
losses+=t.losses[-fs..-1].sum
end
end
return 0 if all==0
return losses.to_f/(all.to_f+losses.to_f)*100.0
end
def transmitters
@transmitters.dup
end
def streams
@streams.dup
end
def outstreams
@outstreams.dup
end
def sources
@sources.dup
end
def volumes
@volumes.dup
end
def is_muted_user(username)
return false if !@volumes[username].is_a?(Array)
return @volumes[username][1]
end
def toggle_muted_user(username)
v=@volumes[username]
return false if v==nil
v[1]=!v[1]
setvolume(username, v[0], v[1])
return v[1]
end
def chat
@chat.dup
end
def start_group_ringback(call_id)
  @encoder_mutex.synchronize do
    return if @closing || !@voip.connected || Conference.channel.call_id != call_id || Configuration.soundthemeactivation == false
    return if @transmitters.any? { |uid, peer| uid != @voip.uid && !peer.username.casecmp?(@username) }

    calling_play
    if @callingplayer
      @group_ringback_deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + ConferenceCalls::Connection::INVITATION_TIMEOUT
      @group_ringback_id = call_id
      calling_stop if @closing
    end
  end
end
def update_group_ringback(call_id)
  return unless @group_ringback_id
  calling_stop if call_id != @group_ringback_id || !@voip.connected || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= @group_ringback_deadline
end
def calling_play(peer=nil)
@expected_peer=peer
calling_stop
@callingplaying=true
return if Configuration.soundthemeactivation == false
sound=getsound("calling")
return if sound==nil && !FileTest.exists?("calling")
@callingplayer=Sound.new(sound==nil ? "calling" : nil, loop: true, stream: sound)
if @callingplayer!=nil
@callingplayer.volume=Configuration.volume.to_f/200.0
@callingplayer.play
end
rescue Exception
log(2, "Conference: calling sound: "+$!.to_s+" "+$@.to_s)
play_sound("calling") rescue nil
end
def calling_stop
@group_ringback_id=nil
if @callingplayer!=nil
@callingplayer.close rescue nil
@callingplayer=nil
end
if $bgplayer!=nil
$bgplayer.close
$bgplayer=nil
end
@callingplaying=false
end
def effect_chain(userid)
  userid == 0 ? @audio.effects : @transmitters[userid]&.effects
end
private :effect_chain

def vsts(userid = 0)
  effect_chain(userid)&.effects || []
end

def vst_remove(index, userid)
  effect_chain(userid)&.remove(index)
end

def vst_add(file, userid = 0)
  effect_chain(userid)&.add(file)
end

def vst_move(index, pos, userid = 0)
  effect_chain(userid)&.move(index, pos)
end

def shoutcast_start(server, pass, name = nil, pub = false, bitrate = 128)
  shoutcast_stop
  broadcast = Audio::Broadcast.new(server: server, password: pass, name: name,
    public: pub, bitrate: bitrate, format: @audio.saver.format)
  @saver_mutex.synchronize { @shoutcast = broadcast }
  @change_hooks.each { |hook| hook.call("shoutcast", true) }
rescue Audio::EncodingError => error
  log(2, "Conference: #{error.message}")
end

def shoutcast_stop
  @saver_mutex.synchronize do
    return unless @shoutcast
    @shoutcast.close
    @shoutcast = nil
  end
  @change_hooks.each { |hook| hook.call("shoutcast", false) }
end
def streams_callback
hs={streams: @outstreams.map{|s| {name: s.name.encode("UTF-8", invalid: :replace, undef: :replace), sources: sources_builder(s.sources), volume: s.volume, x: s.x, y: s.y, locally_muted: s.locally_muted}}, sources: sources_builder(@sources)}
@mystreams_hooks.each{|h|h.call(hs)}
rescue Exception
log(2, "Conference: streams callback: #{$!.message}")
end
def userid
@voip.uid
end
private
def position_changed
@transmitters[@voip.uid].move(@position.x, @position.y) if @transmitters[@voip.uid]!=nil
for s in @outstreams
s.set_user_position(@position.x, @position.y, @position.dir)
end
if is_muted
@voip.send(31, "", @position.x, @position.y)
end
end
def sources_builder(s)
return s.map{|c| {name: c.name.encode("UTF-8", invalid: :replace, undef: :replace), volume: c.volume, scrollable: c.scrollable?, toggleable: c.toggleable?}}
end
def play_whisper
  return unless @whisper_sound
  @whisper_sound.volume = $volume / 100.0 if $volume
  @whisper_sound.play
end
def onreceive(userid, type, message, p1, p2, p3, p4, index)
return if @closing
if type==1
pos_x=p1
pos_y=p2
pos_x=-1 if pos_x<1||pos_x>255
pos_y=-1 if pos_y<1||pos_y>255
frame_id = p3*256+p4
for s in @streams.values
if s.userid==userid
s.set_user_position(pos_x, pos_y)
end
end
if @transmitters[userid]!=nil
@transmitters[userid].put(message, type, pos_x, pos_y, frame_id, index)
end
elsif type==2
transmitter=@transmitters[userid]
return if transmitter==nil
if p1==0
cmessage=message
cmessage = transmitter.chat_temp + message if transmitter.chat_temp!=nil
transmitter.chat_temp=""
c = ChatMessage.new(userid, transmitter.username, cmessage)
@chat.push(c)
@fullsave_mutex.synchronize {
@fullsave_chat.write("#{Time.now.strftime("%Y-%m-%d %H:%M:%S")},#{userid},#{transmitter.username},\"#{cmessage.gsub("\\","\\\\").gsub("\"","\\\"")}\"\n") if @fullsave_chat!=nil
}
@text_hooks.each{|h|h.call(transmitter.username, userid, cmessage)}
elsif p1==1
transmitter.chat_temp||=""
transmitter.chat_temp+=message
end
elsif type==3
transmitter=@transmitters[userid]
return if transmitter==nil
play_whisper
pos_x=@position.x
pos_y=@position.y
transmitter.put(message, type, pos_x, pos_y, 0, index)
elsif type==4
transmitter=@transmitters[userid]
return if transmitter==nil
play_whisper
pos_x=@position.x
pos_y=@position.y
begin
head = @voip.key.private_decrypt(message.byteslice(0...256))
keysize = head.getbyte(0)
aes=nil
case keysize
when 128
aes=OpenSSL::Cipher::AES128.new(:CBC)
when 192
aes=OpenSSL::Cipher::AES192.new(:CBC)
end
if aes!=nil
aes.decrypt
aes.key=head.byteslice(1..keysize/8)
aes.iv=head[keysize/8+1...keysize/8+1+aes.iv_len]
msg = head.byteslice(1+keysize/8+aes.iv_len..-1)
rest=message.byteslice(256..-1)
if rest!=nil && rest.bytesize>0
msg+=aes.update(rest)+aes.final
end
transmitter.put(msg, 3, pos_x, pos_y, 0, index)
end
rescue Exception
log(2, "Conference: receive encrypted whisper - #{$!.to_s}")
end
elsif type==11
if @transmitters[userid]!=nil
d = @transmitters[userid].preprocess(message, @encoder.bitrate)
@voip.send(1, d, p1, p2, p3, p4, userid, index)
end
elsif type==21
streamid=p1+p2*256
frame_id = p3*256+p4
stream=@streams[streamid]
if stream!=nil
stream.put(message, frame_id, index)
end
elsif type==31
pos_x=p1
pos_y=p2
pos_x=-1 if pos_x<1||pos_x>255
pos_y=-1 if pos_y<1||pos_y>255
for s in @streams.values
if s.userid==userid
s.set_user_position(pos_x, pos_y)
end
end
if @transmitters[userid]!=nil
@transmitters[userid].move(pos_x, pos_y)
end
elsif type==101
if @transmitters[userid]!=nil
@fullsave_mutex.synchronize {
@fullsave_chat.write("#{Time.now.strftime("%Y-%m-%d %H:%M:%S")},#{userid},#{@transmitters[userid].username},\"Dice roll: #{p2}\"\n") if @fullsave_chat!=nil
}
@diceroll_hooks.each{|h|h.call(@transmitters[userid].username, userid, p2, p1)}
end
end
end
def onstatus(latency,sendbytes,receivedbytes,curlost,curpackets,time)
return if @closing
if @fec_enabled && Time.now.to_f-@fec_last_update>=10.0
measured_loss=packetloss
@fec_loss=@fec_loss*0.7+measured_loss*0.3
target_loss=[[@fec_loss.round, 0].max, 10].min
@encoder_mutex.synchronize {@encoder.packetloss=target_loss if @encoder!=nil}
@fec_last_update=Time.now.to_f
end
status={}
status['latency']=latency+@framesize/1000.0
status['latency']=0 if latency==0
status['sendbytes']=sendbytes
status['receivedbytes']=receivedbytes
status['curlostpackets']=curlost
status['curpackets']=curpackets
pc=0
pc=(curlost.to_f/(curpackets+curlost).to_f)*100.0
status['curpacketloss']=packetloss
status['time']=time
status['p2p']=@voip.p2p_status
@status_hooks.each{|h|h.call(status)} if @status_hooks!=nil
end
def onping(t)
return if @closing
@ping_hooks.each{|h|h.call(t)}
end
def round_table_direction(index, listener_index, count)
return [0.0, -1.0] if count<=1 || index==listener_index
angle=2.0*Math::PI*((index-listener_index)%count)/count
x=Math.sin(angle)
y=Math.cos(angle)-1.0
length=Math.sqrt(x*x+y*y)
[x/length, y/length]
end
private :round_table_direction
def onparams(params)
return if @closing
@position.mutex.synchronize {
@encoder_mutex.synchronize {
if params['channel'].is_a?(Hash)
if @local_uid != @voip.uid
  @session_volumes.clear
  @whisper_unavailable = true if @local_uid && @whisper.to_i > 0
  @local_uid = @voip.uid
  if @default_self_volume
    if @voip.multi_session
      @volumes.delete(@username)
    else
      @volumes[@username] = [100, true, false, true]
    end
  end
  apply_monitor_mutes
end
channel_changed=@chid!=params['channel']['id']
if channel_changed
@chid=params['channel']['id']
@position.x=0
@position.y=0
end
app=:voip
app=:audio if params['channel']['codec_application']==1
encoder_changed=channel_changed || @encoder==nil || @encoder.ch!=params['channel']['channels'] || @encoder.app!=app
if encoder_changed
@encoder.free if @encoder!=nil
@encoder = Opus::Encoder.new(48000, params['channel']['channels'], app)
end
case params['channel']['vbr_type']
when 0
@encoder.vbr=0
@encoder.cvbr=0
when 2
@encoder.vbr=1
@encoder.cvbr=1
else
@encoder.vbr=1
@encoder.cvbr=0
end
fec_enabled=params['channel']['fec']==true
fec_changed=@fec_enabled!=fec_enabled
@fec_enabled=fec_enabled
if encoder_changed || fec_changed
@fec_loss=0.0
@fec_last_update=Time.now.to_f
@encoder.packetloss=0
end
@encoder.prediction_disabled=params['channel']['prediction_disabled']==true
@encoder.inband_fec=@fec_enabled
@encoder.bitrate=params['channel']['bitrate']*1000
@sltime=params['channel']['framesize']/1000.0
@sltime=0.01 if @sltime<0.01
@sltime=0.1 if @sltime>0.1
@framesize=params['channel']['framesize']
@bitrate=params['channel']['bitrate']
@stream_framesize=params['channel']['stream_framesize']
@stream_bitrate=params['channel']['stream_bitrate']
@width=params['channel']['width']
@height=params['channel']['height']
px, py = @position.x, @position.y
@position.x=(@width+1)/2 if @position.x==0||@position.x>@width
@position.y=(@height+1)/2 if @position.y==0||@position.y>@height
position_changed if px!=@position.x || py!=@position.y
sfs=20
sfs=params['channel']['framesize'] if params['channel']['framesize']<20
if @speexdsp_framesize!=sfs
@speexdsp.free if @speexdsp!=nil
@speexdsp_echo.free if @speexdsp_echo!=nil
@speexdsp=nil
@speexdsp_echo=nil
end
if sfs>=10
if @speexdsp==nil
@speexdsp=SpeexDSP::Processor.new(48000, 2, sfs)
@speexdsp_echo=SpeexDSP::Echo.new(48000, 2, sfs)
@speexdsp.noise_reduction=($usedenoising||0)>0
@speexdsp_framesize = sfs
end
else
@speexdsp_framesize=0
end
spatialization=params['channel']['spatialization'].to_i
if @hrtf_framesize!=@framesize || @hrtf_spatialization!=spatialization
@hrtf.free if @hrtf!=nil
@hrtf=nil
if spatialization!=0
SteamAudio.load
@hrtf=SteamAudio.new(48000, @framesize)
end
@hrtf_framesize=@framesize
@hrtf_spatialization=spatialization
end
if params['channel']['channels']!=@channels
@saver_mutex.synchronize { @audio.channels = params['channel']['channels'] }
@channels = params['channel']['channels']
for t in @transmitters.keys
@transmitters[t].free
@transmitters.delete(t)
end
end
frs=@transmitters.size==0
upusers=[]
pch=false
@unreachable_whispers = params['channel']['users'].select { |u| u['can_whisper'] == false }.map { |u| u['id'] }
@whisper_unavailable = true if @unreachable_whispers.include?(@whisper)
n=params['channel']['users'].size
c = params['channel']['users'].find_index{|u|u['id']==@voip.uid}
c=0 if c==nil
for i in 0...params['channel']['users'].size
u = params['channel']['users'][i]
uid=u['id']
x, y = round_table_direction(i, c, n)
upusers.push(uid)
if @transmitters.include?(uid)
@transmitters[uid].set_hrtf(@hrtf)
if params['channel']['spatialization']==2
@transmitters[uid].move_absolute(x,y)
end
@transmitters[uid].reset if channel_changed
if @transmitters[uid].speech_requested==false && u['speech_requested']==true
@speaker_hooks.each{|h|h.call(2, u['name'], u['id'])} if params['channel']['administrators'].is_a?(Array) && params['channel']['administrators'].include?(@username)
end
@transmitters[uid].speech_requested=u['speech_requested']
else
calling_stop if @callingplaying && uid != @voip.uid && (@expected_peer ? u['name'].casecmp?(@expected_peer) : !u['name'].casecmp?(@username))
if pch==false
position_changed
pch=true
end
@user_hooks.each{|h|h.call(true, u['name'], uid)} if frs==false
log(-1, "Conference: registering new transmitter #{uid}")
@transmitters[uid] = Transmitter.new(params['channel']['channels'], params['channel']['framesize'], @encoder.preskip, params['channel']['spatialization'], @position, u['name'], effective_volume(uid, u['name']))
@transmitters[uid].set_hrtf(@hrtf) if params['channel']['spatialization']==1 || params['channel']['spatialization']==2
@transmitters[uid].set_mixer(@audio.channel, @audio.whispers)
if params['channel']['spatialization']==2
@transmitters[uid].move_absolute(x,y)
end
@fullsave_members_mutex.synchronize { begin_member_save(@transmitters[uid], uid) if @fullsave_dir }
end
@transmitters[uid].move(@position.x, @position.y) if uid==@voip.uid
end
@channel_hooks.each{|h|h.call(params['channel'])}
@volumes_hooks.each{|h|h.call(@volumes)}
for t in @transmitters.keys
if !upusers.include?(t)
@session_volumes.delete(t)
@whisper_unavailable=true if @whisper==t
@user_hooks.each{|h|h.call(false, @transmitters[t].username, t)} if frs==false
log(-1, "Conference: unregistering transmitter #{t}")
@transmitters[t].free
@transmitters.delete(t)
end
end
upobjects=[]
for o in params['channel']['objects']
oid=o['id']
upobjects.push(oid)
if @objects.include?(oid)
@objects[oid].set_hrtf(@hrtf)
@objects[oid].set_mixer(@audio.channel)
else
log(-1, "Conference: registering new object #{o['name']}")
@objects[oid] = ChannelObject.new(oid, o['resid'], @position, o['x'], o['y'], params['channel']['spatialization'], params['channel']['framesize'])
@objects[oid].set_hrtf(@hrtf) if params['channel']['spatialization']==1 || params['channel']['spatialization']==2
@objects[oid].set_mixer(@audio.channel)
end
end
for o in @objects.keys
if !upobjects.include?(o)
log(-1, "Conference: unregistering object #{o}")
@objects[o].free
@objects.delete(o)
end
end
if params['channel']['streams'].is_a?(Array)
upstreams=[]
for s in params['channel']['streams']
sid=s['id']
upstreams.push(sid)
if @streams.include?(sid)
@streams[sid].set_hrtf(@hrtf)
@streams[sid].set_mixer(@audio.channel)
else
log(-1, "Conference: registering new stream #{s['name']}")
username=""
username=@transmitters[s['user']].username if @transmitters[s['user']]!=nil
@streams[sid] = Stream.new(s['channels'], params['channel']['stream_framesize'], @encoder.preskip, params['channel']['spatialization'], @position, s['x'], s['y'], s['id'], s['name'], s['user'], username, nil, @stream_volume)
@streams[sid].set_hrtf(@hrtf) if params['channel']['spatialization']==1 || params['channel']['spatialization']==2
@streams[sid].set_mixer(@audio.channel)
@streams[sid].set_user_position(@transmitters[s['user']].transmitter_x, @transmitters[s['user']].transmitter_y) if @transmitters[s['user']]!=nil and @transmitters[s['user']].transmitter_x>0
@fullsave_members_mutex.synchronize { begin_member_save(@streams[sid], sid) if @fullsave_dir }
end
end
for s in @streams.keys
if !upstreams.include?(s)
log(-1, "Conference: unregistering stream #{s}")
@voip.streamid_unmute(s)
@streammute_hooks.each{|h|h.call(s, false)}
@streams[s].free
@streams.delete(s)
end
end
@streams_hooks.each{|h|h.call(@streams)}
end
if params['channel']['speakers'].is_a?(Array)
upspeakers=[]
for userid in params['channel']['speakers']
upspeakers.push(userid)
if !@speakers.include?(userid)
username=""
username=@transmitters[userid].username if @transmitters[userid]!=nil
@speakers[userid]=[username, userid]
@speaker_hooks.each{|h|h.call(1, username, userid)} if userid==@voip.uid
end
end
for s in @speakers.keys
username,userid=@speakers[s]
if !upspeakers.include?(userid)
@speaker_hooks.each{|h|h.call(0, username, userid)} if userid==@voip.uid
@speakers.delete(s)
end
end
end
if params['channel']['waiting_users'].is_a?(Array) 
upwaiting=[]
for w in params['channel']['waiting_users']
upwaiting.push(w['id'])
if !@waiting_users.map{|u|u.id}.include?(w['id'])
wu=WaitingUser.new
wu.id=w['id']
wu.name=w['name']
@waiting_users.push(wu)
@waitinguser_hooks.each{|h|h.call(true, w['name'], w['id'])}
end
end
todel=[]
for w in @waiting_users
if !upwaiting.include?(w.id)
todel.push(w)
@waitinguser_hooks.each{|h|h.call(false, w.name, w.id)}
end
end
todel.each{|w|
@waiting_users.delete(w) if w!=nil
}
end
end
if params['waiting_channel'].is_a?(Integer)
if @waiting_channel_id!=params['waiting_channel']
@waiting_channel_id = params['waiting_channel']
@waitingchannel_hooks.each{|h|h.call(params['waiting_channel'])}
end
end
}
}
rescue Exception
log(2, "Conference: Params update: "+$!.to_s+" "+$@.to_s)
end
def is_muted
return true if @muted
return true if $disableconferencemiconrecord==1 && $recording==true
return false if @whisper!=0
if @pushtotalk==true
return true if @pushtotalk_keys.size==0
return $conference_pushtotalk_held != true
end
return false
end

def recorder_thread
  input = @audio.recording
  buffer = "\0".b * 384000
  queued = "".b
  until @closing
    sleep(@sltime)
    break if @closing
    duration = @speexdsp_framesize.to_f > 0 ? @speexdsp_framesize : @framesize
    samples = input.format.frames_for_seconds(duration.to_f / 1000)
    size = input.format.bytes_for_frames(samples > 0 ? samples : 120)
    count = @record_mutex.synchronize { input.read_pcm_into(buffer) }.to_i
    next if count == 0
    queued << buffer.byteslice(0, input.format.bytes_for_frames(count))
    processed = "".b
    while queued.bytesize >= size
      frame = queued.slice!(0, size)
      muted = is_muted
      if muted != !!@last_muted
        @last_muted = muted
        play_sound(muted ? "conference_pushout" : "conference_pushin") if @pushtotalk
      end
      if !muted && @chid && @chid != 0
        if $useechocancellation.to_i > 0 && @speexdsp_echo
          reference = @lastframe_mutex.synchronize { @lastframe }
          frame = @speexdsp_echo.cancellation(frame, reference.byteslice(0, size)) if reference.bytesize >= size
        end
        frame = @speexdsp.process(frame) if @speexdsp && $usedenoising.to_i > 0
      else
        frame = "\0".b * size
      end
      processed << frame
      @audio.microphone.write_frames(frame)
    end
    @fullsave_mutex.synchronize { @fullsave_myrec&.push(processed) } unless processed.empty?
    reset if count > 24000
  end
end

def output_thread
  buffer = "\0".b * 384000
  previous_output = nil
  audio = "".b
  packets = []
  until @closing
    sleep(0.01)
    break if @closing
    frames = @encoder_mutex.synchronize do
      output = @audio.output
      if output != previous_output
        audio.clear
        previous_output = output
      end
      count = output&.read_pcm_into(buffer).to_i
      if count > 0
        audio << buffer.byteslice(0, output.format.bytes_for_frames(count))
        each_packet(audio, output.format, @framesize) do |part, samples|
          @audio.save_output(@muteme && @whisper == 0 ? part : "\0".b * part.bytesize)
          next if @whisper_unavailable || (@whisper != 0 && @whisper_sender != @voip.uid)
          frame = encode_packet(@encoder, part, samples)
          next unless frame
          if @whisper == 0
            @frame_id = @frame_id > 60000 ? 1 : @frame_id + 1
            packets << [1, frame, @position.x, @position.y, @frame_id / 256, @frame_id % 256]
          elsif @whisper_key.nil? || @framesize < 10
            packets << [3, frame, @whisper % 256, @whisper / 256]
          else
            send_whisper(packets, frame)
          end
        end
      end
      count
    end
    if @bitrate != 0 && @stream_bitrate != 0
      @outstreams.each do |stream|
        stream.mutex.synchronize { send_stream(packets, stream, frames, buffer) }
      end
    end
    unless packets.empty?
      @voip.send_multi(packets)
      packets.clear
    end
  end
rescue Exception
  unless @closing
    log(2, "Conference, output error: #{$!} #{$@}")
    retry
  end
end

def each_packet(buffer, format, duration)
  samples = format.frames_for_seconds(duration.to_f / 1000)
  return buffer.clear if samples <= 0
  size = format.bytes_for_frames(samples)
  yield buffer.slice!(0, size), samples while buffer.bytesize >= size
end

def encode_packet(encoder, pcm, samples)
  encoder.encode(pcm, samples) if encoder && pcm.count("\0") != pcm.bytesize
end

def send_stream(packets, stream, frames, buffer)
  return unless stream.output && stream.encoder && !stream.encoder.closed?
  requested = frames + stream.frames_remaining
  stream.frames_remaining = 0
  return unless requested > 0 && stream.active_source?
  format = stream.output.format
  size = format.bytes_for_frames(requested)
  buffer = "\0".b * size if size > buffer.bytesize
  count = stream.output.read_pcm_into(buffer, frames: requested)
  return unless count && count > 0
  stream.frames_remaining = requested - count
  stream.buf << buffer.byteslice(0, format.bytes_for_frames(count))
  stream.encoder.bitrate = [@stream_bitrate * 1000, 5000].max
  each_packet(stream.buf, format, @stream_framesize) do |part, samples|
    frame = encode_packet(stream.encoder, part, samples)
    next unless frame
    stream.frame_id = stream.frame_id > 60000 ? 1 : stream.frame_id + 1
    sid = @voip.stream_id(stream.id)
    packets << [21, frame, sid % 256, sid / 256, stream.frame_id / 256, stream.frame_id % 256]
  end
end

def send_whisper(packets, frame)
  @whisper_aes.encrypt
  iv = @whisper_aes.random_iv
  @whisper_aes.key = @whisper_aes_key
  header = [128].pack("C") + @whisper_aes_key + iv
  size = 245 - header.bytesize
  msg = @whisper_key.public_encrypt(header + frame.byteslice(0, size))
  rest = frame.byteslice(size..)
  msg << @whisper_aes.update(rest) << @whisper_aes.final if rest && !rest.empty?
  packets << [4, msg, @whisper % 256, @whisper / 256]
rescue Exception
  log(2, "Conference: whisper error: #{$!} - #{$@}")
end

def saver_thread
  buffer = "\0".b * 2097152
  until @closing
    sleep(1.2)
    break if @closing
    @saver_mutex.synchronize do
      data = @audio.read_save(buffer)
      next unless data
      if @saver_file
        case File.extname(@saver_filename).downcase
        when ".w64"
          @saver_file.write(data)
        when ".ogg"
          @saver_file.push(data)
          @saver_file = @saver_filename = nil unless flush_vorbis_save(@saver_file)
        end
      end
      @shoutcast&.write_pcm(data)
    end
    myrec = @fullsave_myrec
    unless flush_vorbis_save(myrec)
      @fullsave_mutex.synchronize { @fullsave_myrec = nil if @fullsave_myrec.equal?(myrec) }
    end
    if @fullsave_dir
      @transmitters.each_value(&:fill_save_silence)
      @streams.each_value(&:fill_save_silence)
    end
  end
rescue Exception
  unless @closing
    log(2, "Conference saver: #{$!} #{$@}")
    retry
  end
end

def processor_thread
  echo = @audio.echo
  buffer = "\0".b * echo.format.bytes_for_frames(4800)
  audio = "".b
  until @closing
    sleep(0.01)
    break if @closing
    next unless $useechocancellation.to_i > 0
    count = echo.read_pcm_into(buffer)
    next unless count && count > 0
    duration = @speexdsp_framesize.to_f > 0 ? @speexdsp_framesize : 2.5
    size = echo.format.bytes_for_frames(echo.format.frames_for_seconds(duration / 1000.0))
    audio << buffer.byteslice(0, echo.format.bytes_for_frames(count))
    audio = audio.byteslice(-size, size) if audio.bytesize > size
    @lastframe_mutex.synchronize { @lastframe = audio.dup }
  end
end
end
