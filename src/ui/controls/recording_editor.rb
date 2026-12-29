module EltenAPI
  module Controls
    class RecordingEditor < FormField
      DURATIONS = [0.1, 0.25, 0.5, 1, 2, 3, 5, 10].freeze

      def initialize(edit)
        @edit = edit
        @playback = RecordingPlayback.new(edit)
        @fade_duration = LocalConfig["RecordingFadeDuration", 1, type: :numeric]
        @fade_duration = 1 unless @fade_duration == 0 || DURATIONS.include?(@fade_duration)
        bind_context { |menu| editing_menu(menu) }
      end

      def show
        preview = Button.new(p_("EAPI_Form", "Preview"))
        apply = Button.new(_("Apply"))
        cancel = Button.new(_("Cancel"))
        form = Form.new([self, preview, apply, cancel])
        form.accept_button = apply
        form.cancel_button = cancel
        preview.on(:press) do
          KeyboardState.clear_current_frame
          form.index = self
          @playback.seek(0)
          @playback.play(rendered: true)
        end
        apply.on(:press) do
          @playback.stop
          form.resume if !@edit.changed? || yield(@edit)
        end
        cancel.on(:press) { form.resume }
        form.wait
      ensure
        @playback.close
      end

      def focus(index = nil, count = nil)
        announce([p_("EAPI_Form", "Recording volume"), volume, selection_info].join(", "))
      end

      def blur
        @playback.pause
      end

      def tips
        main = main_modifier_name
        nav = fragment_modifier
        [
          p_("EAPI_Form", "Up and Down change the volume of the selection or the whole recording by one percentage point."),
          p_("EAPI_Form", "Press M to mute or unmute."),
          p_("EAPI_Form", "Press Space to play or pause, Shift+Space to play the current fragment or %{main}+Shift+Space to play the selection.") % {main: main},
          p_("EAPI_Form", "Use Left and Right to seek by 5 seconds or %{main}+Comma and %{main}+Period to seek by 0.1 seconds.") % {main: main},
          p_("EAPI_Form", "Press %{start} to go to the start or %{finish} to go to the end.") %
            {start: keyboard_action_label(:player_start), finish: keyboard_action_label(:player_end)},
          p_("EAPI_Form", "Press T to hear the current position, fragment and selection details."),
          p_("EAPI_Form", "Press B to mark the start of a selection and N to mark its end."),
          p_("EAPI_Form", "Use 1 and 2 to move the start back and forward by 0.1 seconds, or 3 and 4 to adjust the end."),
          p_("EAPI_Form", "Press S to split at the current position."),
          p_("EAPI_Form", "Use %{nav}+Left or %{nav}+Right to move between fragments and %{main}+Space to toggle selection of the current fragment.") %
            {nav: nav, main: main},
          p_("EAPI_Form", "Press %{all} to select all fragments or %{clear} to clear the selection.") %
            {all: keyboard_action_label(:select_all), clear: keyboard_action_label(:deselect_all)},
          p_("EAPI_Form", "Press O to preview a cut or Delete to remove the selection."),
          p_("EAPI_Form", "Use %{main}+X to cut, %{main}+C to copy and %{main}+V to paste at the current position.") % {main: main},
          p_("EAPI_Form", "Use %{nav}+Shift+Left or %{nav}+Shift+Right to move the selection or the current fragment.") % {nav: nav},
          p_("EAPI_Form", "Press F to fade in or Shift+F to fade out. Set the fade duration in the context menu."),
          p_("EAPI_Form", "Press %{undo} to undo or %{redo} to redo.") %
            {undo: keyboard_action_label(:undo), redo: keyboard_action_label(:redo)},
          p_("EAPI_Form", "Use Ctrl+Up/Down Arrow to change tempo").sub(/Ctrl/i, main),
          p_("EAPI_Form", "Use Shift+Left/Right Arrow to change panning"),
          p_("EAPI_Form", "Use Shift+Up/Down Arrow to change pitch"),
          p_("EAPI_Form", "Press Backspace to reset playback settings."),
          p_("EAPI_Form", "Open the context menu for more options, including inserting silence and looping the selection."),
          p_("EAPI_Form", "Press Tab for Preview, Enter to apply changes or Escape to cancel.")
        ]
      end

      def key_processed(key)
        [:space, :left, :right, :up, :down, :home, :end, :del].include?(key)
      end

      def update
        super
        @playback.tick
        return if keyboard_idle_frame?
        case keyboard_action_pressed?(:player_start, :player_end)
        when :player_start then return seek(0)
        when :player_end then return seek(@edit.duration)
        end
        if main_shortcut_pressed?(:space, first: true)
          perform(:toggle_selection)
        elsif main_shortcut_pressed?(:space, shift: true, first: true)
          listen(:selection)
        elsif keyboard_binding_pressed?([:space, :shift], first: true)
          listen(:current)
        elsif keyboard_binding_pressed?([:space], first: true)
          listen(:all)
        else
          handle_arrows
        end
      end

      private

      def fragment_modifier
        KeyboardScheme.modifier_name(KeyboardScheme.word_modifier)
      end

      def handle_arrows
        shift = raw_key_held?(:key_shift)
        key = [:up, :down, :left, :right].find { |arrow| key_pressed?(arrow, repeat: true) }
        return @playback.reset if keyboard_binding_pressed?([:backspace], first: true)
        return unless key
        direction = [:up, :right].include?(key) ? 1 : -1
        if [:up, :down].include?(key)
          if main_modifier_held? && !shift
            @playback.adjust_tempo(direction)
          elsif navigation_modifier_held?
            return
          elsif shift
            @playback.adjust_pitch(direction)
          else
            perform(:adjust_gain, direction)
          end
        elsif modifier_held?(:word_modifier)
          if shift
            perform(:move, direction) if key_first_pressed?(key)
          else
            perform(:navigate, direction)
          end
        elsif !navigation_modifier_held?
          shift ? @playback.adjust_pan(direction) : seek(@edit.position + 5 * direction)
        end
      end

      def editing_menu(menu)
        menu.option(p_("EAPI_Form", "Split here"), nil, :s) { perform(:split) }
        menu.option(p_("EAPI_Form", "Set selection start"), nil, :b) { perform(:mark_start) }
        menu.option(p_("EAPI_Form", "Set selection end"), nil, :n) { perform(:mark_end) }
        menu.option(p_("EAPI_Form", "Delete selection"), nil, :del) { perform(:delete) }
        menu.submenu(p_("EAPI_Form", "Selection")) do |m|
          m.option(p_("EAPI_Form", "Toggle current fragment (Ctrl+Space)").sub("Ctrl", main_modifier_name)) { perform(:toggle_selection) }
          m.option(_("Select all"), nil, KeyboardScheme.action(:select_all)) { perform(:select_all) }
          m.option(p_("EAPI_Form", "Clear selection"), nil, KeyboardScheme.action(:deselect_all)) { perform(:clear_selection) }
          m.option(p_("EAPI_Form", "Move start back by 0.1 seconds"), nil, :"1") { perform(:adjust_boundary, :start, -0.1) }
          m.option(p_("EAPI_Form", "Move start forward by 0.1 seconds"), nil, :"2") { perform(:adjust_boundary, :start, 0.1) }
          m.option(p_("EAPI_Form", "Move end back by 0.1 seconds"), nil, :"3") { perform(:adjust_boundary, :end, -0.1) }
          m.option(p_("EAPI_Form", "Move end forward by 0.1 seconds"), nil, :"4") { perform(:adjust_boundary, :end, 0.1) }
          m.option(p_("EAPI_Form", "Position and selection details"), nil, :t) { announce(details) }
        end
        menu.submenu(p_("EAPI_Form", "Playback")) do |m|
          m.option(p_("EAPI_Form", "Play or pause (Space)")) { listen(:all) }
          m.option(p_("EAPI_Form", "Play current fragment (Shift+Space)")) { listen(:current) }
          m.option(p_("EAPI_Form", "Play selection (Ctrl+Shift+Space)").sub("Ctrl", main_modifier_name)) { listen(:selection) }
          m.option(p_("EAPI_Form", "Loop selection")) { listen(:selection, looped: true) }
          m.option(p_("EAPI_Form", "Preview deletion"), nil, :o) { listen(:without) }
          m.option(p_("EAPI_Form", "Seek back by 0.1 seconds"), nil, ",") { seek(@edit.position - 0.1) }
          m.option(p_("EAPI_Form", "Seek forward by 0.1 seconds"), nil, ".") { seek(@edit.position + 0.1) }
        end
        menu.submenu(p_("EAPI_Form", "Edit fragments")) do |m|
          m.option(_("Cut"), nil, "x") { perform(:cut) }
          m.option(_("Copy"), nil, "c") { perform(:copy) }
          m.option(_("Paste"), nil, "v") { perform(:paste) }
          m.option(p_("EAPI_Form", "Move left (Ctrl+Shift+Left)").sub("Ctrl", fragment_modifier)) { perform(:move, -1) }
          m.option(p_("EAPI_Form", "Move right (Ctrl+Shift+Right)").sub("Ctrl", fragment_modifier)) { perform(:move, 1) }
          m.option(p_("EAPI_Form", "Keep only the selection")) { perform(:trim) }
          m.option(p_("EAPI_Form", "Join adjacent fragments")) { perform(:join) }
          m.submenu(p_("EAPI_Form", "Insert silence")) do |options|
            DURATIONS.each { |seconds| options.option(duration_label(seconds)) { perform(:insert_silence, seconds) } }
          end
        end
        menu.option(p_("EAPI_Form", "Mute or unmute"), nil, :m) { perform(:toggle_mute) }
        menu.option(p_("EAPI_Form", "Fade in"), nil, :f) { fade(:in) }
        menu.option(p_("EAPI_Form", "Fade out"), nil, :F) { fade(:out) }
        menu.submenu(p_("EAPI_Form", "Fade duration")) do |m|
          (DURATIONS + [0]).each do |seconds|
            label = duration_label(seconds)
            label = p_("EAPI_Form", "%{duration} (current)") % {duration: label} if seconds == @fade_duration
            m.option(label) do
              LocalConfig["RecordingFadeDuration"] = seconds
              @fade_duration = seconds
              announce(duration_label(seconds))
            end
          end
        end
        menu.option(p_("EAPI_Form", "Normalise volume")) { perform(:normalize) }
        menu.option(_("Undo"), nil, KeyboardScheme.action(:undo)) { perform(:undo) }
        menu.option(_("Redo"), nil, KeyboardScheme.action(:redo)) { perform(:redo) }
        menu.option(p_("EAPI_Form", "Restore original recording")) { perform(:reset) }
      end

      def duration_label(seconds)
        return p_("EAPI_Form", "Entire range") if seconds == 0
        p_("EAPI_Form", "%{seconds} s") % {seconds: seconds}
      end

      def fade(direction)
        perform(:fade, direction, @fade_duration == 0 ? nil : @fade_duration)
      end

      def seek(position)
        @playback.seek(position.clamp(0, @edit.duration))
        announce(timestamp(@edit.position))
      end

      def listen(mode, looped: false)
        if !looped && @playback.playing? && (mode == :all || @playback.mode == mode)
          @playback.pause
        elsif [:selection, :without].include?(mode) && @edit.selected.empty?
          unavailable(:selection)
        elsif mode == :without && @edit.selected.size == @edit.clips.size
          unavailable(:empty)
        else
          @playback.play(mode, looped: looped)
        end
      end

      def perform(action, *args)
        @playback.tick
        live = [:mark_start, :mark_end, :split, :select_all, :clear_selection, :toggle_selection, :copy].include?(action)
        live ||= [:adjust_gain, :toggle_mute].include?(action) && @playback.live_gain?
        @playback.pause unless live && @playback.mode == :all
        success = if action == :normalize
          peak = Tasks.run(title: p_("EAPI_Form", "Normalising recording. Press Escape to cancel.")) do |_, token|
            @edit.peak { token.raise_if_cancelled! }
          end
          @edit.normalize(peak)
        else
          @edit.public_send(action, *args)
        end
        return unavailable(@edit.error, action) unless success
        @playback.tick if live
        announce(feedback(action, *args))
      rescue Tasks::Cancelled
        KeyboardState.clear_current_frame
      rescue StandardError => error
        Log.error("Recording edit failed: #{error.class}: #{error.message}")
        alert(p_("EAPI_Form", "The recording could not be adjusted."))
      end

      def feedback(action, *args)
        case action
        when :adjust_gain, :toggle_mute
          play_sound("listbox_focus") if action == :adjust_gain && volume == "100%"
          volume
        when :mark_start
          p_("EAPI_Form", "Start %{time}") % {time: timestamp(@edit.marker)}
        when :adjust_boundary, :mark_end
          edge = args.first == :start ? @edit.position : @edit.start_of(@edit.selected.last + 1)
          [timestamp(edge), selection_info].join(", ")
        when :clear_selection, :select_all, :paste, :insert_silence then selection_info
        when :navigate, :move, :split then fragment_info
        when :toggle_selection then [fragment_info, selection_info].join(", ")
        when :copy then p_("EAPI_Form", "Selection copied")
        when :fade
          [args.first == :in ? p_("EAPI_Form", "Fade in") : p_("EAPI_Form", "Fade out"), duration_label(@fade_duration)].join(", ")
        when :undo then [_("Undo"), details].join(", ")
        when :redo then [_("Redo"), details].join(", ")
        when :normalize then p_("EAPI_Form", "Volume normalised")
        else details
        end
      end

      def unavailable(error, action = nil)
        play_sound("border")
        message = case error
        when :selection
          case action
          when :mark_end then p_("EAPI_Form", "Use B to mark a start before this position.")
          when :adjust_boundary then p_("EAPI_Form", "Select one continuous range first.")
          when :join then p_("EAPI_Form", "Select at least two adjacent fragments.")
          else p_("EAPI_Form", "Select the fragments first.")
          end
        when :empty then p_("EAPI_Form", "The recording cannot be empty.")
        when :limit then p_("EAPI_Form", "This would exceed the recording time limit.")
        else
          case action
          when :undo then p_("EAPI_Form", "Nothing to undo")
          when :redo then p_("EAPI_Form", "Nothing to redo")
          when :paste then p_("EAPI_Form", "Copy or cut fragments first.")
          when :normalize then p_("EAPI_Form", "The volume is unchanged.")
          when :split then p_("EAPI_Form", "Already at a fragment boundary")
          when :adjust_gain then volume
          end
        end
        announce(message) if message
      end

      def volume
        clips = @edit.selected.empty? ? @edit.clips : @edit.clips.values_at(*@edit.selected)
        low, high = clips.map { |clip| clip.muted ? 0 : clip.gain }.minmax
        return p_("EAPI_Form", "Muted") if high == 0
        low == high ? "#{low}%" : p_("EAPI_Form", "%{low} to %{high} percent") % {low: low, high: high}
      end

      def selection_info
        count = @edit.selected.size
        return p_("EAPI_Form", "No selection") if count == 0
        np_("EAPI_Form", "%{count} fragment selected, %{duration}", "%{count} fragments selected, %{duration}", count) %
          {count: count, duration: timestamp(@edit.selection_duration)}
      end

      def fragment_info
        index = @edit.index
        clip = @edit.clips[index]
        fragment = p_("EAPI_Form", "Fragment %{number} of %{count}") % {number: index + 1, count: @edit.clips.size}
        state = @edit.selected.include?(index) ? p_("EAPI_Form", "Selected") : p_("EAPI_Form", "Not selected")
        gain = clip.muted ? p_("EAPI_Form", "Muted") : "#{clip.gain}%"
        length = p_("EAPI_Form", "Duration %{time}") % {time: timestamp(clip.duration)}
        [fragment, state, length, gain].join(", ")
      end

      def details
        position = p_("EAPI_Form", "Position %{time} of %{total}") % {time: timestamp(@edit.position), total: timestamp(@edit.duration)}
        [fragment_info, position, selection_info].join(", ")
      end

      def timestamp(seconds)
        minutes, ms = (seconds * 1000).round.divmod(60_000)
        format("%02d:%02d.%03d", minutes, ms / 1000, ms % 1000)
      end

      def announce(text)
        speak(text)
        NVDA.braille(text) if defined?(NVDA) && NVDA.check
      end
    end
  end
end
