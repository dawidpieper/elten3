# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

module EltenWindow
  module BrailleAPI
    extend Fiddle::Importer
    dlload "ole32.dll", "user32.dll"
    extern "long OleInitialize(void*)", :stdcall
    extern "void OleUninitialize()", :stdcall
    extern "void* GetFocus()", :stdcall
    extern "int GetClientRect(void*, void*)", :stdcall

    ES_READONLY = 0x0800
    SS_NOPREFIX = 0x0080
    EM_SCROLLCARET = 0x00b7
  end

  class << self
    # Keep one real document under the PC cursor. Panning the braille cursor
    # does not change EM_GETSEL unless the user routes the PC cursor too.
    def braille_view(label, text, selection)
      return if @message_loop_stopped
      return post_window_action(true) { braille_view(label, text, selection) } unless window_thread?
      return if @hwnd.to_i.zero?

      api = EltenAPI::InvisibleInterface::NativeDialogs.api
      return unless @braille_hwnd || text
      open_braille_view(api) unless @braille_hwnd
      if text
        api.set_window_text.call(@braille_label, api.wide(label))
        raise IOError, "Could not set the braille text" if api.set_window_text.call(@braille_hwnd, api.wide(text)).zero?
      end
      api.set_focus.call(@braille_hwnd) if foreground_window_active? && BrailleAPI.GetFocus().to_i == @hwnd
      if selection
        api.send_message.call(@braille_hwnd, api::EM_SETSEL, *selection)
        api.send_message.call(@braille_hwnd, BrailleAPI::EM_SCROLLCARET, 0, 0)
      end
      # The packed return value truncates offsets above 65535.
      api.send_message.call(@braille_hwnd, api::EM_GETSEL, @braille_bounds.to_i, @braille_bounds.to_i + 4)
      @braille_bounds[0, 8].unpack("V2")
    rescue StandardError => error
      close_braille_view
      Log.warning("JAWS braille unavailable: #{error.message}") if defined?(Log)
      nil
    end

    private def open_braille_view(api)
      # The Windows EDIT text provider needs OLE on the window thread.
      raise IOError, "OleInitialize failed" if BrailleAPI.OleInitialize(nil).negative?
      @braille_ole = true
      rect = "\0" * 16
      raise IOError, "GetClientRect failed" if BrailleAPI.GetClientRect(@hwnd, rect).zero?

      width, height = rect.unpack("x8l<l<")
      style = api::WS_CHILD | api::WS_VISIBLE
      instance = api.get_module_handle.call(nil)
      @braille_label = api.create_window.call(0, api.wide("STATIC"), nil, style | BrailleAPI::SS_NOPREFIX,
        0, 0, width, 24, @hwnd, 0, instance, nil)
      @braille_hwnd = api.create_window.call(0, api.wide("EDIT"), nil,
        style | api::ES_MULTILINE | api::WS_VSCROLL | BrailleAPI::ES_READONLY,
        0, 24, width, [height - 24, 1].max, @hwnd, 1, instance, nil)
      raise IOError, "Could not create the braille view" if @braille_label.zero? || @braille_hwnd.zero?
      @braille_bounds = Fiddle::Pointer.malloc(8, Fiddle::RUBY_FREE)
    end

    def close_braille_view
      return unless @braille_ole
      return post_window_action(true) { close_braille_view } unless window_thread?

      api = EltenAPI::InvisibleInterface::NativeDialogs.api
      edit = @braille_hwnd
      @braille_hwnd = @braille_bounds = @braille_ole = nil
      if @hwnd.to_i != 0
        api.set_focus.call(@hwnd) if edit.to_i != 0 && BrailleAPI.GetFocus().to_i == edit
        api.destroy_window.call(edit) if edit.to_i != 0
        api.destroy_window.call(@braille_label) if @braille_label.to_i != 0
      end
      @braille_label = nil
      BrailleAPI.OleUninitialize()
    end
  end
end

if defined?(JAWS)
  class JAWS
    module BrailleOutput
      BrailleControl = Struct.new(:label, :text, :bounds, :field, :generation, :selection, keyword_init: true)
      private_constant :BrailleControl

      def deactivate
        super
        clear_braille
      end

      def braille_supported?
        Configuration.voice == "JAWS"
      end

      def braille_enabled?
        braille_supported? && Configuration.enablebraille && !FSAPI.session.nil?
      end

      def braille(text)
        return clear_braille if text.to_s.empty?
        return unless braille_enabled?

        lines = braille_lines(text)
        return if @control && !@control.field && !@braille_deadline && @control.text == lines

        @braille_deadline = nil
        @control = BrailleControl.new(label: "", text: lines, bounds: [0, 0])
        restore_braille
      end

      # Only explicit notifications have a timeout. A control stays on the
      # display even if speech is muted or the synthesizer session disappears.
      def braille_alert(text, timeout: nil, queued: false)
        return unless braille_enabled?

        set_braille_timeout(timeout || (text.length / 16.0).clamp(1, 5))
        EltenWindow.braille_view("", braille_lines(text), [0, 0])
        update_braille_timeout if timeout == 0
      end

      def update_braille_timeout
        return clear_braille if (@control || @braille_deadline) && !braille_enabled?

        super
      end

      def braille_edit?(field)
        @control&.field.equal?(field)
      end

      def braille_edit(field, generation)
        unless readable?(field) && braille_enabled?
          clear_braille
          return false
        end

        changed = !braille_edit?(field) || @control.generation != generation || @control.label != field.header.to_s
        if changed
          @control = BrailleControl.new(label: field.header.to_s.dup, text: braille_lines(field.text),
            field: field, generation: generation)
        end

        selection = [field.index, field.check]
        if selection != @control.selection
          changed = true if @braille_deadline
          @braille_deadline = nil
          @control.selection = selection
          # Elten indexes Unicode characters with LF. EDIT counts UTF-16 units with CRLF.
          @control.bounds = selection.map do |index|
            prefix = field.text_range_exclusive(0, index)
            prefix.encode("UTF-16LE").bytesize / 2 + prefix.count("\n")
          end
          move = @control.bounds
        end
        return true if @braille_deadline

        # Reading EM_GETSEL is enough on idle frames. Replacing the text or
        # moving the caret every frame would undo independent braille panning.
        bounds = EltenWindow.braille_view(@control.label, changed ? @control.text : nil, move)
        unless bounds
          clear_braille
          return false
        end
        if bounds != @control.bounds.sort
          wide = @control.text.encode("UTF-16LE")
          @control.selection = bounds.map do |offset|
            wide.byteslice(0, 2 * offset).encode("UTF-8", invalid: :replace).delete("\r").length
          end
          field.index, field.check = @control.selection
          @control.bounds = bounds
        end
        true
      end

      def clear_braille(field = nil)
        return if field && !braille_edit?(field)
        return unless @control || @braille_deadline

        @braille_deadline = @control = nil
        EltenWindow.close_braille_view
      end

      private def braille_lines(text)
        text.to_s.gsub(/\r?\n/, "\r\n").tr("\0", " ")
      end

      private def restore_braille
        if @control
          EltenWindow.braille_view(@control.label, @control.text, @control.bounds)
        else
          EltenWindow.close_braille_view
        end
      end
    end
    private_constant :BrailleOutput

    singleton_class.prepend(BrailleOutput)
  end
end
