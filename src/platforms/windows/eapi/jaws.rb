# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

require "fiddle/import"

class JAWS < SpeechOutput
  module FSAPI
    extend Fiddle::Importer

    dlload "user32.dll", "ole32.dll", "oleaut32.dll"
    extern "void* FindWindowW(void*, void*)", :stdcall
    extern "unsigned long GetWindowThreadProcessId(void*, void*)", :stdcall
    extern "long CoInitializeEx(void*, unsigned long)", :stdcall
    extern "void CoUninitialize()", :stdcall
    extern "long CoCreateInstance(void*, void*, unsigned long, void*, void*)", :stdcall
    extern "void* SysAllocStringLen(void*, unsigned int)", :stdcall
    extern "void SysFreeString(void*)", :stdcall

    WINDOW_CLASS = "JFWUI2\0".encode("UTF-16LE").b.freeze
    # Freedom Scientific's JawsApi class and IJawsApi interface from FSAPI.
    CLSID = [0xcce5b1e5, 0xb2ed, 0x45d5, 0xb0, 0x9f, 0x8e, 0xc5, 0x4b, 0x75, 0xab, 0xf4].pack("VvvC8").freeze
    IID = [0x123dedb4, 0x2cf6, 0x429c, 0xa2, 0xab, 0xcc, 0x80, 0x9e, 0x55, 0x16, 0xce].pack("VvvC8").freeze
    CLSCTX_INPROC_SERVER = 1
    COINIT_APARTMENTTHREADED = 2
    ABI = defined?(Fiddle::Function::STDCALL) ? Fiddle::Function::STDCALL : Fiddle::Function::DEFAULT
    POINTER = Fiddle::TYPE_VOIDP
    HRESULT = Fiddle::TYPE_LONG
    RELEASE = 2
    SAY_STRING = 8
    STOP_SPEECH = 9

    def self.session
      window = FindWindowW(WINDOW_CLASS, nil)
      return if window.null?

      process = [0].pack("V")
      return if GetWindowThreadProcessId(window, process).zero?

      [window.to_i, process.unpack1("V")]
    end

    def self.connect
      Connection.new
    end

    class Connection
      def initialize
        check_hresult(FSAPI.CoInitializeEx(nil, COINIT_APARTMENTTHREADED), "CoInitializeEx")
        @initialized = true
        result = [0].pack("J")
        check_hresult(FSAPI.CoCreateInstance(CLSID, nil, CLSCTX_INPROC_SERVER, IID, result), "CoCreateInstance")
        @pointer = Fiddle::Pointer.new(result.unpack1("J"))
        raise IOError, "JAWS returned an empty COM interface" if @pointer.null?

        @release = method_at(RELEASE, [], Fiddle::TYPE_LONG)
        @say_string = method_at(SAY_STRING, [POINTER, Fiddle::TYPE_SHORT, POINTER], HRESULT)
        @stop_speech = method_at(STOP_SPEECH, [], HRESULT)
      rescue StandardError
        close
        raise
      end

      def speak(text, interrupt)
        wide = text.encode("UTF-16LE", invalid: :replace, undef: :replace)
        string = FSAPI.SysAllocStringLen(wide, wide.bytesize / 2)
        raise IOError, "Could not allocate JAWS speech text" if string.null?

        accepted = [0].pack("s<")
        check_hresult(@say_string.call(@pointer, string, interrupt ? -1 : 0, accepted), "SayString")
        !accepted.unpack1("s<").zero?
      ensure
        FSAPI.SysFreeString(string) if string && !string.null?
      end

      def stop
        check_hresult(@stop_speech.call(@pointer), "StopSpeech")
      end

      def close
        @release&.call(@pointer)
      ensure
        @release = @pointer = nil
        if @initialized
          @initialized = false
          FSAPI.CoUninitialize()
        end
      end

      private

      def method_at(slot, arguments, result)
        address = @pointer.ptr[slot * Fiddle::SIZEOF_VOIDP, Fiddle::SIZEOF_VOIDP].unpack1("J")
        Fiddle::Function.new(address, [POINTER, *arguments], result, ABI, need_gvl: false)
      end

      def check_hresult(status, operation)
        raise IOError, format("JAWS %s failed (0x%08X)", operation, status & 0xffff_ffff) if status.negative?
      end
    end
  end

  # This worker owns the COM apartment and all calls to its interface.
  class Dispatcher
    MAX_PENDING = 64
    IDLE_TIMEOUT = 5
    RETRY_DELAY = 5

    def initialize(backend)
      @backend = backend
      @mutex = Mutex.new
      @ready = ConditionVariable.new
      @pending = []
    end

    def available?
      session = @backend.session
      return false unless session

      @mutex.synchronize { !in_backoff?(session) }
    end

    def submit(text, interrupt)
      session = @backend.session
      return 1 unless session

      @mutex.synchronize do
        return 1 if in_backoff?(session)

        @pending.clear if interrupt
        return 1 if @pending.size >= MAX_PENDING

        @pending << [session, text, interrupt]
        @worker ||= Thread.new { dispatch }
        @ready.signal
      end
      0
    end

    def deactivate
      @mutex.synchronize do
        if @worker
          @pending.replace([[nil, nil, false]])
          @ready.signal
        end
      end
    end

    private

    def in_backoff?(session)
      session == @failed_session && Process.clock_gettime(Process::CLOCK_MONOTONIC) < @retry_at
    end

    def next_command
      @mutex.synchronize do
        @ready.wait(@mutex, IDLE_TIMEOUT) if @pending.empty?
        @worker = nil if @pending.empty?
        @pending.shift
      end
    end

    def dispatch
      connected_session = connection = nil
      while (command = next_command)
        session, text, interrupt = command
        session = nil if session && @backend.session != session
        if connected_session != session
          connection&.close
          connected_session = connection = nil
        end
        next unless session

        begin
          unless connection
            connection = @backend.connect
            connected_session = session
            if @backend.session != session
              connection.close
              connected_session = connection = nil
              next
            end
          end
          text.nil? ? connection.stop : connection.speak(text, interrupt)
        rescue StandardError => error
          @mutex.synchronize do
            @failed_session = session
            @retry_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + RETRY_DELAY
            @pending.reject! { |item| item.first == session }
          end
          Log.warning("JAWS speech unavailable: #{error.message}") if defined?(Log)
          connection&.close
          connected_session = connection = nil
        end
      end
    ensure
      begin
        connection&.close
      ensure
        @mutex.synchronize { @worker = nil if @worker.equal?(Thread.current) }
      end
    end
  end

  private_constant :Dispatcher, :FSAPI
  @dispatcher = Dispatcher.new(FSAPI)

  class << self
    def available?
      @dispatcher.available?
    end

    # Keep indexed outputs as the default while JAWS only supports plain speech.
    def default?
      false
    end

    def voices
      available? ? [SpeechOutput::Voice.new(id: "JAWS", name: "JAWS", output: self)] : []
    end

    def matches_voice?(voice)
      voice == "JAWS" && available?
    end

    def speak_text(text, method: 1, spelling: false, interrupt: true, pitch: 50)
      text = text.to_s.dup
      return 0 if text.empty?

      @dispatcher.submit(text, interrupt)
    end

    def stop
      @dispatcher.submit(nil, true)
    end

    def deactivate
      @dispatcher.deactivate
    end

    # FSAPI reports whether it accepted the command, not when speech has ended.
    def speech_wait_status
      nil
    end
  end
end
