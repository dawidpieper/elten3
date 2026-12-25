# Part of Elten. Licensed under GPL-3.0-or-later.
require "fiddle"

module EltenAPI
  # The most recently started Player or Invisible Interface recording owns the session.
  module MediaControls
    PLAY, PAUSE, STOP = 0, 1, 2 # Windows.Media.SystemMediaTransportControlsButton
    @commands = Queue.new
    @background = []
    @generation = 0

    class << self
      # Restoring a previous recording invalidates its old button events, but
      # must not invalidate a new II recording waiting for the UI thread.
      attr_reader :last_start

      def started(player, &dispatch)
        return if @disabled || !sound_for(player, dispatch)&.opened?
        unless current?(player)
          @background.delete_if { |other, callback| other.equal?(player) || !active_playback?(other, callback) }
          @background << [@owner, @dispatch] if @owner && !@replay && active_playback?(@owner, @dispatch)
          select_player(player, dispatch)
          @last_start = @generation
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

      def current?(player, generation = @generation)
        @owner.equal?(player) && generation == @generation
      end

      def release(player)
        @background.delete_if { |other, _| other.equal?(player) }
        return unless current?(player)
        return if restore_playing
        @owner = @dispatch = @replay = nil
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

          # A worker-owned Sound exposes its status here, but all playback
          # operations (including seeking for replay) belong to its worker.
          if @dispatch
            return release(player) unless player.opened?
            status = player.status
            return if status.stopped? && restore_playing
            @dispatch.call(command, generation) if command
            return publish(status.stopped? ? 3 : (status.paused? ? 2 : 1))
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
        @owner = @dispatch = @replay = @requested = nil
        @commands.clear
        sync(0, 0) if @sync
      end

      private

      def sound_for(player, dispatch)
        dispatch ? player : player.sound
      end

      # A buffering recording can resume without another call to play.
      def active_playback?(player, dispatch)
        status = sound_for(player, dispatch)&.status
        status && (status.playing? || status.stalled?)
      end

      def select_player(player, dispatch)
        @generation = @generation % 0x7fffffff + 1
        @owner = player
        @dispatch = dispatch
        @replay = nil
        @commands.clear
      end

      # Give the buttons back without restarting or resuming any recording.
      def restore_playing
        while (entry = @background.pop)
          player, dispatch = entry
          next unless active_playback?(player, dispatch)
          select_player(player, dispatch)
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
        @owner = @dispatch = @replay = @requested = nil
        @commands.clear
        Log.debug("Windows media controls unavailable: #{error.message}")
      end
    end
  end
end
