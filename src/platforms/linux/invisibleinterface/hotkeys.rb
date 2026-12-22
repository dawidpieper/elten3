# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper, Arkadiusz Koziol
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

module EltenAPI
  module InvisibleInterface
    module Hotkeys
      MOD_ALT = 0x0001
      MOD_CONTROL = 0x0002
      MOD_SHIFT = 0x0004
      MOD_WIN = 0x0008
      AUTO_MODIFIERS = [
        MOD_ALT | MOD_CONTROL | MOD_WIN,
        MOD_ALT | MOD_SHIFT | MOD_WIN,
        MOD_ALT | MOD_CONTROL | MOD_SHIFT,
        MOD_ALT | MOD_CONTROL,
        MOD_ALT | MOD_SHIFT
      ].freeze
      X11_MODIFIERS = { MOD_ALT => 0x08, MOD_CONTROL => 0x04, MOD_SHIFT => 0x01, MOD_WIN => 0x40 }.freeze
      MODIFIER_MASK = X11_MODIFIERS.values.sum
      # X11 treats CapsLock and NumLock as modifiers, so every combination needs its own grab.
      LOCK_MASKS = [0, 0x02, 0x10, 0x12].freeze
      ANY_MODIFIER = 0x8000
      GRAB_MODE_ASYNC = 1
      KEY_PRESS = 2
      KEY_RELEASE = 3
      FOCUS_OUT = 10
      FOCUS_CHANGE_MASK = 0x200000
      CW_EVENT_MASK = 0x800
      KEYCODE_TO_VK = {
        113 => 0x25, 111 => 0x26, 114 => 0x27, 116 => 0x28, 65 => 0x20,
        112 => 0x21, 117 => 0x22, 110 => 0x24, 115 => 0x23, 36 => 0x0d, 22 => 0x08,
        41 => 70, 45 => 75, 58 => 77, 27 => 82
      }.freeze
      UNUSED_KEYCODE = 8
      BACKSPACE_KEYCODE = 22
      TERMINATE_SERVER_KEYSYM = 0xfed5
      SINGLE_PRESS_KEYS = [0x0d, 70, 75, 77, 82].freeze

      class << self
        def available?
          return @available unless @available.nil?
          @available = ENV["DISPLAY"].to_s != "" && !EltenKeyboard.wayland_session? && X11Keyboard.handle != nil && NativeDialogs.available?
        end

        def configure(modifiers, queue)
          return true if running? && @modifiers == modifiers && @queue.equal?(queue)
          stop
          return false unless available?
          @modifiers = modifiers
          @queue = queue
          @thread = Thread.new { run(modifiers, queue) }
          @thread.report_on_exception = false
          true
        end

        def running?
          @thread != nil && @thread.alive?
        end

        def stop
          @thread&.kill&.join(0.5)
          @thread = nil
        end

        private

        def run(modifiers, queue)
          connection = X11Keyboard::XCB_CONNECT.call(nil, nil)
          raise "Cannot connect to the X server" if X11Keyboard::XCB_CONNECTION_HAS_ERROR.call(connection) != 0
          root = root_window(connection)
          modifiers = register(connection, root, modifiers, queue)
          # Window managers grab some hotkeys without Super on window frames, which come before the focused window.
          window = follow_focus(connection, root, nil, modifiers) if modifiers & MOD_WIN != 0
          mask = x11_mask(modifiers)
          released = nil
          socket = IO.for_fd(xcb("xcb_get_file_descriptor", connection, returns: Fiddle::TYPE_INT), autoclose: false)
          loop do
            until (event = xcb("xcb_poll_for_event", connection)).null?
              type, keycode, time, state = event[0, 32].unpack("CCx2Lx20S")
              Fiddle.free(event.to_i)
              case type & 0x7f
              when KEY_PRESS
                # While a hotkey is held, X11 sends all other keys here too.
                next if state & MODIFIER_MASK != mask
                key = KEYCODE_TO_VK[keycode]
                # X11 repeats a held key as a release and a press with the same time.
                queue << [:hotkey, key] unless SINGLE_PRESS_KEYS.include?(key) && released == [keycode, time]
              when KEY_RELEASE
                released = [keycode, time]
              when FOCUS_OUT
                window = follow_focus(connection, root, window, modifiers)
              end
            end
            raise "X connection lost" if X11Keyboard::XCB_CONNECTION_HAS_ERROR.call(connection) != 0
            socket.wait_readable
          end
        rescue Exception => e
          @available = false
          queue << [:hotkey_error, e]
        ensure
          X11Keyboard::XCB_DISCONNECT.call(connection) if connection
        end

        def register(connection, root, modifiers, queue)
          keycodes = KEYCODE_TO_VK.keys + [UNUSED_KEYCODE]
          failed = keycodes
          selected = 0
          candidates(connection, modifiers).each do |candidate|
            selected = candidate
            failed = grab_all(connection, root, candidate, keycodes)
            break if failed.empty?
          end
          queue << [:hotkey_errors, failed.size] unless failed.empty?
          queue << [:hotkey_modifiers_selected, selected] if modifiers == 0
          return selected unless failed.include?(UNUSED_KEYCODE)
          request("xcb_ungrab_key", connection, 0, root, ANY_MODIFIER)
          xcb("xcb_flush", connection, returns: Fiddle::TYPE_INT)
          0
        end

        def candidates(connection, modifiers)
          candidates = modifiers == 0 ? AUTO_MODIFIERS : [modifiers]
          backspace_terminates_server?(connection) ? candidates - [MOD_ALT | MOD_CONTROL | MOD_WIN, MOD_ALT | MOD_CONTROL] : candidates
        end

        # With the terminate:ctrl_alt_bksp option X11 ends the whole session on this key, even when it is grabbed.
        def backspace_terminates_server?(connection)
          reply = xcb("xcb_get_keyboard_mapping_reply", connection, request("xcb_get_keyboard_mapping", connection, BACKSPACE_KEYCODE, 1), nil)
          raise "X connection lost" if reply.null?
          keysyms = reply[32, reply[4, 4].unpack1("L") * 4].unpack("L*")
          Fiddle.free(reply.to_i)
          keysyms.include?(TERMINATE_SERVER_KEYSYM)
        end

        # A grab on the root window would take the focus from the active window, and screen readers would read it again after every hotkey.
        def follow_focus(connection, root, window, modifiers)
          until (focused = focused_window(connection, root)) == window
            request("xcb_ungrab_key", connection, 0, window || root, ANY_MODIFIER)
            # Lets another running Elten find out that this combination is taken.
            grab_all(connection, root, modifiers, [UNUSED_KEYCODE])
            window = focused
            request("xcb_change_window_attributes", connection, window, CW_EVENT_MASK, [FOCUS_CHANGE_MASK].pack("L"))
            grab_all(connection, window, modifiers)
          end
          window
        end

        def focused_window(connection, root)
          reply = xcb("xcb_get_input_focus_reply", connection, request("xcb_get_input_focus", connection), nil)
          raise "X connection lost" if reply.null?
          window = reply[8, 4].unpack1("L")
          Fiddle.free(reply.to_i)
          window > 1 ? window : root
        end

        def x11_mask(modifiers)
          X11_MODIFIERS.sum { |modifier, bit| modifiers & modifier == 0 ? 0 : bit }
        end

        def grab_all(connection, window, modifiers, keycodes = KEYCODE_TO_VK.keys)
          request("xcb_ungrab_key", connection, 0, window, ANY_MODIFIER)
          mask = x11_mask(modifiers)
          cookies = keycodes.product(LOCK_MASKS).map do |keycode, locks|
            request("xcb_grab_key_checked", connection, 0, window, mask | locks, keycode, GRAB_MODE_ASYNC, GRAB_MODE_ASYNC)
          end
          failed = cookies.map do |cookie|
            error = xcb("xcb_request_check", connection, cookie)
            Fiddle.free(error.to_i) unless error.null?
            !error.null?
          end
          keycodes.zip(failed.each_slice(LOCK_MASKS.size)).filter_map { |keycode, results| keycode if results.any? }
        end

        def root_window(connection)
          setup = xcb("xcb_get_setup", connection)
          vendor_length, formats = setup[24, 2].unpack1("S"), setup[29, 1].ord
          setup[40 + (vendor_length + 3) / 4 * 4 + formats * 8, 4].unpack1("L")
        end

        def request(name, *args)
          return xcb(name, *args, returns: Fiddle::TYPE_INT) unless X11Keyboard::COOKIE_BY_POINTER
          cookie = Fiddle::Pointer.malloc(Fiddle::SIZEOF_INT, Fiddle::RUBY_FREE)
          xcb(name, cookie, *args, returns: Fiddle::TYPE_VOID)
          cookie[0, Fiddle::SIZEOF_INT].unpack1("l")
        end

        def xcb(name, *args, returns: Fiddle::TYPE_VOIDP)
          @functions ||= {}
          function = @functions[name] ||= X11Keyboard.func(name, args.map { |arg| arg.is_a?(Integer) ? Fiddle::TYPE_INT : Fiddle::TYPE_VOIDP }, returns)
          function.call(*args)
        end
      end
    end
  end
end
