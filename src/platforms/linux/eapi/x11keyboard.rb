# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper, Arkadiusz Koziol
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

module X11Keyboard
  # xcb instead of Xlib, which exits the whole process when the X server goes away.
  F_INT = Fiddle::TYPE_INT
  F_UINT = Fiddle::TYPE_UINT
  F_PTR = Fiddle::TYPE_VOIDP
  F_VOID = Fiddle::TYPE_VOID

  KEYMAP_OFFSET = 8
  KEYMAP_SIZE = 32

  # On i386 the request cookie, a struct, is returned through a hidden first argument.
  COOKIE_BY_POINTER = Fiddle::SIZEOF_VOIDP == 4

  SCANCODE_TO_KEYCODE = {
    4 => 38, 5 => 56, 6 => 54, 7 => 40, 8 => 26, 9 => 41, 10 => 42, 11 => 43,
    12 => 31, 13 => 44, 14 => 45, 15 => 46, 16 => 58, 17 => 57, 18 => 32, 19 => 33,
    20 => 24, 21 => 27, 22 => 39, 23 => 28, 24 => 30, 25 => 55, 26 => 25, 27 => 53,
    28 => 29, 29 => 52,
    30 => 10, 31 => 11, 32 => 12, 33 => 13, 34 => 14, 35 => 15, 36 => 16, 37 => 17,
    38 => 18, 39 => 19,
    44 => 65, 45 => 20, 54 => 59, 55 => 60, 56 => 61, 72 => 127,
    224 => 37, 225 => 50, 226 => 64, 228 => 105, 229 => 62, 230 => 108
  }.freeze

  LOCK = Mutex.new

  class << self
    def handle
      return @handle if defined?(@handle)
      @handle = EltenRuntimePaths.dlopen("xcb")
    rescue Exception => e
      Log.warning("xcb dlopen failed: #{e.class}: #{e.message}") if defined?(Log)
      @handle = nil
    end

    def func(name, args, ret)
      Fiddle::Function.new(handle[name], args, ret)
    end

    def any_scancode_down?(scancodes)
      keycodes = scancodes.filter_map { |scancode| SCANCODE_TO_KEYCODE[scancode] }
      return false if keycodes.empty?
      keymap = LOCK.synchronize { query_keymap }
      return false if keymap == nil
      keycodes.any? { |keycode| keymap.getbyte(keycode / 8)[keycode % 8] == 1 }
    rescue Exception => e
      Log.warning("X11 keyboard query failed: #{e.class}: #{e.message}") if defined?(Log) && @query_error != e.message
      @query_error = e.message
      false
    end

    private

    def query_keymap
      return nil if connection == nil
      reply = XCB_QUERY_KEYMAP_REPLY.call(connection, request_keymap, nil)
      if reply.null?
        Log.warning("X11 keyboard: connection lost") if defined?(Log)
        XCB_DISCONNECT.call(connection)
        @connection = nil
        return nil
      end
      begin
        reply[KEYMAP_OFFSET, KEYMAP_SIZE]
      ensure
        Fiddle.free(reply.to_i)
      end
    end

    def request_keymap
      return XCB_QUERY_KEYMAP.call(connection) unless COOKIE_BY_POINTER
      cookie = Fiddle::Pointer.malloc(Fiddle::SIZEOF_INT, Fiddle::RUBY_FREE)
      XCB_QUERY_KEYMAP.call(cookie, connection)
      cookie[0, Fiddle::SIZEOF_INT].unpack1("L")
    end

    def connection
      return @connection if defined?(@connection)
      return @connection = nil if handle == nil
      opened = XCB_CONNECT.call(nil, nil)
      if XCB_CONNECTION_HAS_ERROR.call(opened) == 0
        @connection = opened
      else
        Log.info("X11 keyboard: no X server available") if defined?(Log)
        XCB_DISCONNECT.call(opened)
        @connection = nil
      end
    end
  end

  if handle != nil
    XCB_CONNECT = func("xcb_connect", [F_PTR, F_PTR], F_PTR)
    XCB_CONNECTION_HAS_ERROR = func("xcb_connection_has_error", [F_PTR], F_INT)
    XCB_DISCONNECT = func("xcb_disconnect", [F_PTR], F_VOID)
    XCB_QUERY_KEYMAP = COOKIE_BY_POINTER ? func("xcb_query_keymap", [F_PTR, F_PTR], F_VOID) : func("xcb_query_keymap", [F_PTR], F_UINT)
    XCB_QUERY_KEYMAP_REPLY = func("xcb_query_keymap_reply", [F_PTR, F_UINT, F_PTR], F_PTR)
  end
end
