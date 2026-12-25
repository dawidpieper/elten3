# Part of Elten. Licensed under GPL-3.0-or-later.
require "fiddle"

module EltenAPI
  # Only an explicitly started Player owns the Windows media session.
  module MediaControls
    PLAY, PAUSE, STOP = 0, 1, 2 # Windows.Media.SystemMediaTransportControlsButton
    @commands = Queue.new
    @generation = 0

    class << self
      def started(player)
        return if @disabled
        unless @owner.equal?(player)
          @generation = @generation % 0x7fffffff + 1
          @owner = player
          @commands.clear
        end
        @check_at = 0
      end

      def release(player)
        return unless @owner.equal?(player)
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
          return release(player) if !sound || sound.closed? || sound.finished?
          generation, command = @commands.pop(timeout: 0) unless @commands.empty?
          if generation == @generation && @owner.equal?(player)
            case command
            when PLAY then player.play if player.paused?
            when PAUSE then player.pause unless player.paused?
            when STOP then player.stop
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
        @owner = @requested = nil
        @commands.clear
        sync(0, 0) if @sync
      end

      private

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
        @owner = @requested = nil
        @commands.clear
        Log.debug("Windows media controls unavailable: #{error.message}")
      end
    end
  end
end
