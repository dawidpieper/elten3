# Part of Elten. Licensed under GPL-3.0-or-later.
require "fiddle"

module EltenAPI
  # Only an explicitly started Player owns the Windows media session.
  module MediaControls
    PLAY, PAUSE, STOP = 0, 1, 2 # Windows.Media.SystemMediaTransportControlsButton
    @commands = Queue.new
    @background = []
    @generation = 0

    class << self
      def started(player)
        return if @disabled || !player.sound&.opened?
        unless current?(player)
          @background.delete_if { |other| other.equal?(player) || !active_playback?(other) }
          @background << @owner if @owner && active_playback?(@owner)
          select_player(player)
        end
        @check_at = 0
      end

      def current?(player)
        @owner.equal?(player)
      end

      def release(player)
        @background.delete(player)
        return unless current?(player)
        return if restore_playing
        @owner = nil
        @commands.clear
        publish(0)
      end

      # The window procedure only enqueues. Run player callbacks in the UI loop.
      def button(generation, command)
        return unless @owner && generation == @generation && command.between?(PLAY, STOP)
        @commands << [generation, command] if @commands.size < 32
      end

      def tick
        player = @owner
        return unless player && !@dispatching
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        return if @commands.empty? && now < @check_at
        @check_at = now + 0.15
        @dispatching = true
        begin
          sound = player.sound
          return release(player) if !sound&.opened? || sound.finished?
          generation, command = @commands.pop(timeout: 0) unless @commands.empty?
          if generation == @generation && @owner.equal?(player)
            case command
            when PLAY then player.play if player.paused?
            when PAUSE then player.pause unless player.paused?
            when STOP
              player.stop
              return release(player)
            end
          end
          publish(player.paused? ? 2 : 1) if @owner.equal?(player)
        rescue StandardError => error
          Log.error("Windows media command: #{error.message}")
          release(player)
        ensure
          @dispatching = false
        end
      end

      # Called on the window thread while its HWND is still valid.
      def shutdown
        @background.clear
        @owner = @requested = nil
        @commands.clear
        sync(0, 0) if @sync
      end

      private

      # A buffering recording can resume without another call to play.
      def active_playback?(player)
        status = player.sound&.status
        status && (status.playing? || status.stalled?)
      end

      def select_player(player)
        @generation = @generation % 0x7fffffff + 1
        @owner = player
        @commands.clear
      end

      # Give the buttons back without restarting or resuming any recording.
      def restore_playing
        while (player = @background.pop)
          next unless active_playback?(player)
          select_player(player)
          publish(1)
          return true
        end
        false
      end

      def publish(state)
        request = [@generation, state]
        return if @requested == request || @disabled
        @requested = request
        EltenWindow.post_window_action do
          sync(*request) if @requested.equal?(request)
        end
      rescue StandardError => error
        disable(error)
      end

      def sync(generation, state)
        unless @sync
          path = File.join(EltenRuntimePaths.bin_root, "ext", "windows",
                           "EltenMediaControls-#{EltenRuntimePaths.architecture}.dll")
          @library = Fiddle.dlopen(path)
          int = Fiddle::TYPE_INT
          @sync = Fiddle::Function.new(@library["EltenMediaSync"], [Fiddle::TYPE_VOIDP, int, int, int], int)
        end
        result = @sync.call(EltenWindow.hwnd, EltenWindow::WM_MEDIA_BUTTON, generation, state)
        raise "SMTC HRESULT 0x%08X" % (result & 0xffffffff) if result < 0
      rescue StandardError, LoadError => error
        disable(error)
      end

      def disable(error)
        @disabled = true
        @background.clear
        @owner = @requested = nil
        @commands.clear
        Log.debug("Windows media controls unavailable: #{error.message}")
      end
    end
  end
end
