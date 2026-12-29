require "tempfile"

module EltenAPI
  module Controls
    class RecordingPlayback
      attr_reader :mode

      def initialize(edit)
        @edit = edit
        @active = false
        reset
      end

      def play(mode = :all, looped: false, rendered: false)
        pause
        return false unless prepare(mode, looped, rendered)
        @mode = mode
        @edit.position = 0 if mode == :all && @edit.position >= @edit.duration
        @sound.position = mode == :all ? @edit.position : 0
        @sound.play
        @active = true
      rescue Tasks::Cancelled
        close
        KeyboardState.clear_current_frame
        false
      rescue StandardError => error
        close
        Log.error("Recording preview failed: #{error.class}: #{error.message}")
        alert(p_("EAPI_Common", "This file cannot be played."))
        false
      end

      def playing?
        @active && !@sound.finished?
      end

      def live_gain?
        @single && @edit.clips.one?
      end

      def tick
        return unless @active
        @active = false if @sound.finished?
        @edit.position = @active ? @sound.position : @edit.duration if @mode == :all
        apply_gain if live_gain? && @revision != @edit.revision
      end

      def pause
        tick
        @sound.pause if @active
        @active = false
      end

      def stop
        @sound&.stop
        @active = false
        @mode = nil
      end

      def seek(seconds)
        @edit.position = seconds
        if @mode == :all && @edit.position < @edit.duration
          @sound.position = @edit.position
        else
          stop
        end
      end

      def close
        stop
        @sound&.close
        @sound = @key = @single = nil
        File.delete(@path) if @path && File.file?(@path)
        @path = nil
      end

      def adjust_tempo(direction)
        @tempo = (@tempo + direction * 2).clamp(-50, 100)
        @sound.tempo = @tempo if @sound
        play_sound("listbox_focus") if @tempo.zero?
      end

      def adjust_pitch(direction)
        @pitch = (@pitch + direction).clamp(-125, 250)
        @sound.frequency = frequency if @sound
        play_sound("listbox_focus") if @pitch.zero?
      end

      def adjust_pan(direction)
        @pan = (@pan + direction * 2).clamp(-100, 100)
        @sound.pan = @pan / 100.0 if @sound
        play_sound("listbox_focus") if @pan.zero?
      end

      def reset
        @tempo = @pitch = @pan = 0
        apply_settings if @sound
      end

      private

      def prepare(mode, looped, rendered)
        clip = @edit.clips.first if !rendered && @edit.clips.one? &&
          (mode == :all || mode == :current || (mode == :selection && !@edit.selected.empty?))
        key = if clip
          [looped, clip.input, clip.first, clip.frames]
        else
          target = mode == :current ? @edit.index : @edit.selected unless mode == :all
          [looped, mode, @edit.revision, target, rendered]
        end
        if key != @key
          source = clip ? clip.source : @edit.source(mode)
          return false unless source
          close
          format = OpusEncoder.input_constraints.negotiate(source.format)
          format = source.format.with(channels: format.channels) unless rendered
          render(source.convert(format: format))
          @sound = Sound.new(@path, loop: looped)
          raise Audio::DecodeError, "Cannot open recording preview" unless @sound.opened?
          @key = key
          @single = !clip.nil?
          apply_settings
        end
        apply_gain
        true
      end

      def render(source)
        size = source.format.bytes_for_frames(source.frame_count)
        raise Audio::EncodingError, "Recording preview exceeds the WAV size limit" if size > 0xffffffff - 36
        output = Tempfile.create(["elten-preview-", ".wav"], Dirs.temp, binmode: true)
        @path = output.path
        Tasks.run(title: p_("EAPI_Form", "Preparing preview. Press Escape to cancel.")) do
          header = WaveAudioEncoder.header(source.format, 0)
          output.write(header)
          source.each_pcm { |data| output.write(data) }
          size = output.pos - header.bytesize
          raise Audio::EncodingError, "Empty or oversized recording preview" unless size.between?(1, 0xffffffff - 36)
          output.rewind
          output.write(WaveAudioEncoder.header(source.format, size))
        end
      ensure
        output&.close
      end

      def apply_gain
        clip = @edit.clips.first
        volume = live_gain? ? (clip.muted ? 0 : clip.gain) : 100
        @sound.volume = 0.8 * volume / 100.0
        @revision = @edit.revision
      end

      def frequency
        @sound.basefrequency * (1 + @pitch / 250.0)
      end

      def apply_settings
        @sound.tempo = @tempo
        @sound.pan = @pan / 100.0
        @sound.frequency = frequency
      end
    end
  end
end
