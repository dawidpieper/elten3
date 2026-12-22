# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper, Arkadiusz Koziol
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

module EltenAPI
  module InvisibleInterface
    module NativeDialogs
      INT = Fiddle::TYPE_INT
      PTR = Fiddle::TYPE_VOIDP
      VOID = Fiddle::TYPE_VOID
      RESPONSE_ACCEPT = -3
      RESPONSE_OK = -5
      RESPONSE_CANCEL = -6
      ENTER_KEYS = [0xff0d, 0xff8d].freeze
      SHIFT = 1
      WRAP_WORD = 2
      PR_SET_PDEATHSIG = 1
      SELECTION_CLIPBOARD = Fiddle::Pointer.new(69)
      CHECK_TIMEOUT = 5

      @pids = []

      class << self
        # GTK stays out of the Elten process, so even this check runs in a child.
        def available?
          pid = fork_without_gc do
            library
            exit!(true)
          rescue Exception
            exit!(false)
          end
          Timeout.timeout(CHECK_TIMEOUT) { Process.wait(pid) }
          $?.exitstatus == 0
        rescue Timeout::Error
          Log.error("InvisibleInterface dialogs: the GTK check timed out")
          Process.kill(:KILL, pid)
          Process.wait(pid)
          false
        rescue SystemCallError => e
          Log.error("InvisibleInterface dialogs: #{e.class}: #{e.message}")
          false
        end

        def open_message(title:, recipient_label:, subject_label:, text_label:, send_label:, cancel_label:, recipient: nil, subject: nil, text: nil, &block)
          open_text(title, send_label, cancel_label, [
            { id: :recipient, label: recipient_label, value: recipient, required: true, max_length: 255 },
            { id: :subject, label: subject_label, value: subject, max_length: 1023 },
            { id: :text, label: text_label, value: text, required: true, multiline: true, max_length: 65_535 }
          ], &block)
        end

        def open_writer(title:, text_label:, send_label:, cancel_label:, text: nil, max_length: 500, character_counter: false, &block)
          open_text(title, send_label, cancel_label, [
            { id: :text, label: text_label, value: text, required: true, multiline: true, max_length: max_length, character_counter: character_counter }
          ], &block)
        end

        def open_file(title:, filters:, &block)
          in_child(block) { choose_file(title, filters) }
        end

        def close_all
          @pids.dup.each { |pid| Process.kill(:KILL, pid) rescue nil }
        end

        private

        def open_text(title, send_label, cancel_label, fields, &block)
          in_child(->(values) { block.call(values == nil ? :cancel : :submit, values) }) { show_text(title, send_label, cancel_label, fields) }
        end

        def in_child(callback)
          reader, writer = IO.pipe
          pid = fork_without_gc do
            # GTK would take an old time from it and the window would open without the focus.
            ENV.delete("DESKTOP_STARTUP_ID")
            # Without this the window would outlive an Elten that crashed or was killed.
            Fiddle::Function.new(Fiddle.dlopen(nil)["prctl"], [INT, Fiddle::TYPE_LONG], INT).call(PR_SET_PDEATHSIG, Signal.list["KILL"])
            raise "Cannot open the display" if gtk("gtk_init_check", nil, nil, returns: INT) == 0
            result = yield
            gtk("gtk_clipboard_store", gtk("gtk_clipboard_get", SELECTION_CLIPBOARD))
            Marshal.dump(result, writer)
          rescue Exception => e
            Marshal.dump(e, writer)
          ensure
            exit!
          end
          @pids << pid
          writer.close
          Thread.new do
            result = Marshal.load(reader) rescue nil
            reader.close
            @pids.delete(pid)
            Process.wait(pid)
            if result.is_a?(Exception)
              Log.error("InvisibleInterface dialog: #{result.class}: #{result.message}")
              result = nil
            end
            callback.call(result)
          end
        end

        # Ruby would finish a started collection in the child, where finalizers of Elten sounds can hang in BASS.
        def fork_without_gc(&block)
          disabled = GC.disable
          fork(&block)
        ensure
          GC.enable unless disabled
        end

        def show_text(title, send_label, cancel_label, fields)
          dialog = gtk("gtk_dialog_new")
          gtk("gtk_window_set_title", dialog, title)
          gtk("gtk_window_set_default_size", dialog, 640, 480)
          gtk("gtk_dialog_add_button", dialog, send_label, RESPONSE_OK)
          gtk("gtk_dialog_add_button", dialog, cancel_label, RESPONSE_CANCEL)
          gtk("gtk_dialog_set_default_response", dialog, RESPONSE_OK)
          widgets = fields.map { |field| add_field(dialog, title, field) }
          gtk("gtk_widget_grab_focus", fields.any? { |field| field[:value].to_s != "" } ? widgets.last : widgets.first)
          gtk("gtk_widget_show_all", dialog)
          while gtk("gtk_dialog_run", dialog, returns: INT) == RESPONSE_OK
            values = fields.zip(widgets).to_h { |field, widget| [field[:id], text_of(widget, field)] }
            return values unless fields.any? { |field| field[:required] && values[field[:id]].strip == "" }
          end
        end

        def add_field(dialog, title, field)
          box = gtk("gtk_dialog_get_content_area", dialog)
          label = gtk("gtk_label_new", field[:label])
          gtk("gtk_box_pack_start", box, label, 0, 0, 0)
          widget = field[:multiline] ? add_text_view(dialog, box, title, field) : add_entry(box, field)
          gtk("gtk_label_set_mnemonic_widget", label, widget)
          widget
        end

        def add_entry(box, field)
          entry = gtk("gtk_entry_new")
          gtk("gtk_entry_set_max_length", entry, field[:max_length])
          gtk("gtk_entry_set_text", entry, field[:value].to_s)
          gtk("gtk_entry_set_activates_default", entry, 1)
          gtk("gtk_box_pack_start", box, entry, 0, 0, 0)
          entry
        end

        def add_text_view(dialog, box, title, field)
          view = gtk("gtk_text_view_new")
          gtk("gtk_text_view_set_accepts_tab", view, 0)
          gtk("gtk_text_view_set_wrap_mode", view, WRAP_WORD)
          scroll = gtk("gtk_scrolled_window_new", nil, nil)
          gtk("gtk_container_add", scroll, view)
          gtk("gtk_box_pack_start", box, scroll, 1, 1, 0)
          buffer = gtk("gtk_text_view_get_buffer", view)
          gtk("gtk_text_buffer_set_text", buffer, field[:value].to_s.delete("\r"), -1)
          connect(view, "key-press-event", INT, [PTR, PTR, PTR]) do |_view, event, _data|
            state, key = event[2 * Fiddle::SIZEOF_VOIDP + 8, 8].unpack("LL")
            next 0 if !ENTER_KEYS.include?(key) || state & SHIFT != 0
            next 1 if gtk("gtk_text_view_im_context_filter_keypress", view, event, returns: INT) != 0
            gtk("gtk_dialog_response", dialog, RESPONSE_OK)
            1
          end
          connect(buffer, "insert-text", VOID, [PTR, PTR, PTR, INT, PTR]) do |_buffer, _position, text, length, _data|
            room = field[:max_length] - text_length(buffer)
            original = text[0, length].force_encoding(Encoding::UTF_8)
            inserted = original.gsub(/\r\n?|\n/, "\r\n")
            next if inserted.size <= room && !original.include?("\r")
            gtk("g_signal_stop_emission_by_name", buffer, "insert-text")
            gtk("gtk_text_buffer_insert_at_cursor", buffer, inserted[0, room].delete("\r"), -1) if room > 0
          end
          if field[:character_counter]
            update_title = lambda do
              counter = p_("EAPI_Form", "%{count} of %{maximum} characters") % { count: text_length(buffer), maximum: field[:max_length] }
              gtk("gtk_window_set_title", dialog, "#{title} - #{counter}")
            end
            connect(buffer, "changed", VOID, [PTR, PTR]) { update_title.call }
            update_title.call
          end
          view
        end

        # Line breaks are sent as CRLF, so each of them takes two characters.
        def text_length(buffer)
          gtk("gtk_text_buffer_get_char_count", buffer, returns: INT) + gtk("gtk_text_buffer_get_line_count", buffer, returns: INT) - 1
        end

        def text_of(widget, field)
          return gtk("gtk_entry_get_text", widget).to_s.force_encoding(Encoding::UTF_8).delete("\r\n") unless field[:multiline]
          buffer = gtk("gtk_text_view_get_buffer", widget)
          first, last = Array.new(2) { Fiddle::Pointer.malloc(128, Fiddle::RUBY_FREE) }
          gtk("gtk_text_buffer_get_bounds", buffer, first, last)
          gtk("gtk_text_buffer_get_text", buffer, first, last, 0).to_s.force_encoding(Encoding::UTF_8).gsub("\n", "\r\n")
        end

        def choose_file(title, filters)
          dialog = gtk("gtk_file_chooser_native_new", title, nil, 0, nil, nil)
          (filters + [["All files", "*"]]).each do |name, *patterns|
            filter = gtk("gtk_file_filter_new")
            gtk("gtk_file_filter_set_name", filter, name)
            patterns.each do |pattern|
              gtk("gtk_file_filter_add_pattern", filter, pattern.gsub(/[a-z]/) { |letter| "[#{letter}#{letter.upcase}]" })
            end
            gtk("gtk_file_chooser_add_filter", dialog, filter)
          end
          return if gtk("gtk_native_dialog_run", dialog, returns: INT) != RESPONSE_ACCEPT
          gtk("gtk_file_chooser_get_filename", dialog).to_s.force_encoding(Encoding::UTF_8)
        end

        def connect(object, signal, returns, types, &block)
          @closures ||= []
          @closures << Fiddle::Closure::BlockCaller.new(returns, types, &block)
          gtk("g_signal_connect_data", object, signal, @closures.last, nil, nil, 0)
        end

        def gtk(name, *args, returns: PTR)
          types = args.map { |arg| arg.is_a?(Integer) ? INT : PTR }
          Fiddle::Function.new(library[name], types, returns).call(*args)
        end

        def library
          @library ||= EltenRuntimePaths.dlopen("gtk3")
        end
      end
    end
  end
end
