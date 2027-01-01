# A part of Elten. Licensed under GPL-3.0-or-later.
require "fiddle/import"

module EltenAPI
  # Windows.Media.SystemMediaTransportControls for Elten's desktop window.
  # All WinRT calls and the non-agile event delegate belong to the window STA.
  module SystemMediaControls
    extend Fiddle::Importer
    PTR = Fiddle::TYPE_VOIDP
    INT = Fiddle::TYPE_INT
    SIZE = Fiddle::SIZEOF_VOIDP
    ABI = defined?(Fiddle::Function::STDCALL) ? Fiddle::Function::STDCALL : Fiddle::Function::DEFAULT

    def self.guid(text)
      [text.delete("-")].pack("H*").unpack("Nnna8").pack("Vvva8").freeze
    end

    INTEROP = guid("ddb0472d-c911-4a1f-86d9-dc3d71a95f5a")
    CONTROLS = guid("99fa3ff4-1742-42a6-902e-087d41f965ec")
    BUTTON_HANDLER = guid("0557e996-7b23-5bae-aa81-ea0d671143a4")
    IUNKNOWN = guid("00000000-0000-0000-c000-000000000046")
    # vtable slots from windows.media.h, including IInspectable.
    STATUS, DISPLAY, ENABLED, PLAY, STOP, PAUSE, SUBSCRIBE, UNSUBSCRIBE = 7, 8, 11, 13, 15, 17, 32, 33
    PLAYBACK_STATUS = [nil, 3, 4, 2].freeze # playing, paused, stopped

    # Load WinRT only on first playback. A missing API must not prevent startup.
    def self.bind
      dlload "combase.dll"
      extern "int RoInitialize(int)", :stdcall
      extern "void RoUninitialize()", :stdcall
      extern "int WindowsCreateString(void*, int, void*)", :stdcall
      extern "int WindowsDeleteString(void*)", :stdcall
      extern "int RoGetActivationFactory(void*, void*, void*)", :stdcall
    end

    def self.check(hr)
      raise "SMTC HRESULT 0x%08X" % (hr & 0xffffffff) if hr < 0
    end

    def self.invoke(object, slot, types = [], *args)
      table = Fiddle::Pointer.new(object)[0, SIZE].unpack1("J")
      address = Fiddle::Pointer.new(table)[slot * SIZE, SIZE].unpack1("J")
      Fiddle::Function.new(address, [PTR] + types, INT, ABI).call(object, *args)
    end

    def self.string(text)
      value = text.encode("UTF-16LE")
      handle = [0].pack("J")
      check WindowsCreateString(value, value.bytesize / 2, handle)
      begin
        yield handle.unpack1("J")
      ensure
        WindowsDeleteString(handle.unpack1("J"))
      end
    end

    # A WinRT typed event handler inherits IUnknown. Do not expose IAgileObject.
    # COM must marshal the event to the Ruby window thread via its message loop.
    class Buttons
      # Keep the closures alive until COM releases its last reference, including
      # any calls still in transit after remove_ButtonPressed.
      LIVE = {}

      def initialize(hwnd, message, generation)
        @hwnd, @message, @generation = hwnd, message, generation
        @refs = 1
        @methods = [callback(:query, PTR, PTR), callback(:retain), callback(:release), callback(:pressed, PTR, PTR)]
        @object = Fiddle::Pointer.malloc(5 * SIZE, Fiddle::RUBY_FREE)
        @object[0, 5 * SIZE] = [@object.to_i + SIZE, *@methods.map(&:to_i)].pack("J*")
        LIVE[@object.to_i] = self
      end

      attr_reader :object

      def callback(name, *types)
        Fiddle::Closure::BlockCaller.new(INT, [PTR] + types, ABI, &method(name))
      end

      def query(_, iid, out)
        if [IUNKNOWN, BUTTON_HANDLER].include?(iid[0, 16])
          out[0, SIZE] = [@object.to_i].pack("J")
          retain
          0
        else
          out[0, SIZE] = [0].pack("J")
          -2147467262 # E_NOINTERFACE
        end
      end

      def retain(_ = nil)
        @refs += 1
      end

      def release(_ = nil)
        @refs -= 1
        LIVE.delete(@object.to_i) if @refs.zero?
        @refs
      end

      def pressed(_, _sender, args)
        button = [0].pack("l")
        # ISystemMediaTransportControlsButtonPressedEventArgs::get_Button
        if !args.null? && SystemMediaControls.invoke(args.to_i, 6, [PTR], button) >= 0
          EltenWindow::POST_MESSAGE.call(@hwnd, @message, @generation, button.unpack1("l"))
        end
        0
      rescue StandardError
        -2147467259 # E_FAIL. No Ruby exception may escape the delegate.
      end
    end

    class << self
      # State 0 releases the session. A new generation gets a new subscription
      # so that already queued commands cannot target the new selection.
      def sync(window, message, generation, state)
        raise "SMTC requires the window thread" unless EltenWindow.window_thread?
        return close if state.zero?

        unless @generation == generation
          close
          start(window, message, generation)
        end
        check invoke(@controls, PAUSE, [INT], state == 3 ? 0 : 1)
        check invoke(@controls, STOP, [INT], state == 3 ? 0 : 1)
        check invoke(@controls, STATUS, [INT], PLAYBACK_STATUS.fetch(state))
        check invoke(@controls, ENABLED, [INT], 1)
      rescue StandardError
        close if EltenWindow.window_thread?
        raise
      end

      private

      def start(window, message, generation)
        bind unless respond_to?(:RoInitialize)
        # On an MTA thread this fails cleanly. A Ruby callback cannot run on a
        # foreign Windows worker, so do not fall back to a multithreaded apartment.
        check RoInitialize(0) # RO_INIT_SINGLETHREADED
        @initialized = true
        out = [0].pack("J")
        string("Windows.Media.SystemMediaTransportControls") do |name|
          check RoGetActivationFactory(name, INTEROP, out)
        end
        factory = out.unpack1("J")
        begin
          check invoke(factory, 6, [PTR, PTR, PTR], window, CONTROLS, out) # GetForWindow
          @controls = out.unpack1("J")
        ensure
          invoke(factory, 2)
        end
        check invoke(@controls, ENABLED, [INT], 0)
        check invoke(@controls, PLAY, [INT], 1)
        update_title
        handler = Buttons.new(window, message, generation)
        token = [0].pack("q")
        check invoke(@controls, SUBSCRIBE, [PTR, PTR], handler.object, token)
        @token = token.unpack1("q")
        @generation = generation
      ensure
        handler&.release
      end

      # Publish only the application name, never a message or its URL.
      def update_title
        out = [0].pack("J")
        return if invoke(@controls, DISPLAY, [PTR], out) < 0
        display = out.unpack1("J")
        return if display.zero? || invoke(display, 7, [INT], 1) < 0 # put_Type(Music)
        return if invoke(display, 12, [PTR], out) < 0 # get_MusicProperties
        music = out.unpack1("J")
        return if music.zero?
        string("Elten") do |title|
          invoke(display, 17) if invoke(music, 7, [PTR], title) >= 0 # put_Title, Update
        end
      ensure
        invoke(music, 2) if music && !music.zero?
        invoke(display, 2) if display && !display.zero?
      end

      def close
        return unless @initialized
        if @controls
          invoke(@controls, UNSUBSCRIBE, [Fiddle::TYPE_LONG_LONG], @token) if @token
          invoke(@controls, ENABLED, [INT], 0)
          invoke(@controls, 2)
        end
        @controls = @token = @generation = @initialized = nil
        RoUninitialize()
      end
    end
  end
end
