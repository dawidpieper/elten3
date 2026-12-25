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
          @background << @owner if @owner && !@replay && active_playback?(@owner)
          select_player(player)
        end
        @check_at = 0
      end

      # A completed list item closes its Player. Retain only the selected entry
      # and its normal playback action until it loses focus.
      def offer_replay(player, entry, action)
        return false unless action && current?(player)
        return false if restore_playing
        @owner = entry
        @replay = action
        publish(3)
        true
      end

      def stopped?(player)
        @owner.equal?(player) && player.paused? && player.sound&.finished?
      end

      def replay_pending?(entry)
        @owner.equal?(entry) && !@replay.nil?
      end

      def current?(player)
        @owner.equal?(player)
      end

      def release(player)
        @background.delete(player)
        return unless current?(player)
        return if restore_playing
        @owner = @replay = nil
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
          generation, command = @commands.pop(timeout: 0) unless @commands.empty?
          command = nil unless generation == @generation && @owner.equal?(player)
          if @replay
            return unless command == PLAY
            replay = @replay
            release(player)
            return replay.call
          end

          sound = player.sound
          return release(player) unless sound&.opened?
          case command
          when PLAY
            if sound.finished?
              return if restore_playing
              sound.position = 0
              player.play
            elsif player.paused?
              player.play
            end
          when PAUSE then player.pause unless player.paused? || sound.finished?
          when STOP then player.stop unless sound.finished?
          end
          return unless @owner.equal?(player)
          state = sound.finished? ? 3 : (player.paused? ? 2 : 1)
          publish(state) unless state == 3 && restore_playing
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
        @owner = @replay = @requested = nil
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
        @replay = nil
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
        @owner = @replay = @requested = nil
        @commands.clear
        Log.debug("Windows media controls unavailable: #{error.message}")
      end
    end
  end
end
