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
    RUN_FUNCTION = 12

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

    # Called on the worker thread after COM is initialized. Returns nil when speech cannot be tracked.
    def self.meter(jaws_pid)
      AudioMeter.new(jaws_pid)
    rescue StandardError => error
      Log.warning("JAWS speech tracking unavailable: #{error.message}") if defined?(Log)
      nil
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
        @run_function = method_at(RUN_FUNCTION, [POINTER, POINTER], HRESULT)
      rescue StandardError
        close
        raise
      end

      def speak(text, interrupt)
        status, accepted = call_string(@say_string, text, interrupt ? -1 : 0)
        check_hresult(status, "SayString")
        raise IOError, "JAWS rejected speech" unless accepted
      end

      def stop
        # IJawsApi.StopSpeech can leave queued audio playing. The built-in
        # script function takes the same path as pressing Control in JAWS.
        status, accepted = call_string(@run_function, "StopSpeech()")
        return if status >= 0 && accepted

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

      def call_string(function, text, *args)
        wide = text.encode("UTF-16LE", invalid: :replace, undef: :replace)
        string = FSAPI.SysAllocStringLen(wide, wide.bytesize / 2)
        raise IOError, "Could not allocate JAWS speech text" if string.null?

        accepted = [0].pack("s<")
        status = function.call(@pointer, string, *args, accepted)
        [status, !accepted.unpack1("s<").zero?]
      ensure
        FSAPI.SysFreeString(string) if string && !string.null?
      end

      def method_at(slot, arguments, result)
        address = @pointer.ptr[slot * Fiddle::SIZEOF_VOIDP, Fiddle::SIZEOF_VOIDP].unpack1("J")
        Fiddle::Function.new(address, [POINTER, *arguments], result, ABI, need_gvl: false)
      end

      def check_hresult(status, operation)
        raise IOError, format("JAWS %s failed (0x%08X)", operation, status & 0xffff_ffff) if status.negative?
      end
    end
  end

  # JAWS can render in its own process (e.g. RHVoice) or in an fsSynth host.
  # SayString does not report playback progress. Use only these audio sessions.
  class AudioMeter
    module Win32
      extend Fiddle::Importer

      dlload "ole32.dll", "kernel32.dll"
      extern "long CoCreateInstance(void*, void*, unsigned long, void*, void*)", :stdcall
      extern "void* OpenProcess(unsigned long, int, unsigned long)", :stdcall
      extern "int QueryFullProcessImageNameW(void*, unsigned long, void*, void*)", :stdcall
      extern "int CloseHandle(void*)", :stdcall
    end

    def self.guid(text)
      hex = text.delete("-")
      [hex[0, 8].to_i(16), hex[8, 4].to_i(16), hex[12, 4].to_i(16)].pack("Vvv") + [hex[16, 16]].pack("H*")
    end

    CLSID_DEVICE_ENUMERATOR = guid("BCDE0395-E52F-467C-8E3D-C4579291692E").freeze
    IID_DEVICE_ENUMERATOR = guid("A95664D2-9614-4F35-A746-DE8DB63617E6").freeze
    IID_SESSION_MANAGER2 = guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F").freeze
    IID_SESSION_CONTROL2 = guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D").freeze
    IID_METER_INFORMATION = guid("C02216F6-8C67-4B5B-9D00-D008E73E0064").freeze
    ABI = FSAPI::ABI
    POINTER = Fiddle::TYPE_VOIDP
    INT = Fiddle::TYPE_INT
    CLSCTX_ALL = 23
    RENDER = 0
    DEVICE_STATE_ACTIVE = 1
    PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
    SYNTH_PROCESS = /\Afssynth/i
    # Peak level of silence is 0. Speech peaks are far above this.
    THRESHOLD = 0.003
    RESCAN_WHEN_STARTING = 0.5
    RESCAN = 10

    # A COM interface pointer called through its vtable.
    class Interface
      def initialize(address)
        raise IOError, "Empty COM interface" if address.zero?

        @pointer = Fiddle::Pointer.new(address)
        @functions = {}
      end

      def call(slot, types, *arguments)
        raise IOError, "Released COM interface" unless @pointer

        function = @functions[slot] ||= begin
          address = @pointer.ptr[slot * Fiddle::SIZEOF_VOIDP, Fiddle::SIZEOF_VOIDP].unpack1("J")
          Fiddle::Function.new(address, [POINTER, *types], Fiddle::TYPE_LONG, ABI)
        end
        function.call(@pointer, *arguments)
      end

      # Calls a method whose last parameter receives an interface pointer.
      def query(slot, types = [], *arguments)
        result = [0].pack("J")
        status = call(slot, types + [POINTER], *arguments, result)
        raise IOError, format("COM call failed (0x%08X)", status & 0xffff_ffff) if status.negative?

        Interface.new(result.unpack1("J"))
      end

      def release
        call(2, []) if @pointer
      ensure
        @pointer = nil
      end
    end

    def initialize(jaws_pid)
      @jaws_pid = jaws_pid
      result = [0].pack("J")
      status = Win32.CoCreateInstance(CLSID_DEVICE_ENUMERATOR, nil, CLSCTX_ALL, IID_DEVICE_ENUMERATOR, result)
      raise IOError, format("MMDeviceEnumerator failed (0x%08X)", status & 0xffff_ffff) if status.negative?

      @enumerator = Interface.new(result.unpack1("J"))
      @meters = []
      @scanned_at = nil
    end

    # true while JAWS's synthesizer plays sound, nil when no synthesizer session was found.
    def sound?(starting: false)
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      # An idle JAWS session can exist before a separate synthesizer opens.
      interval = starting || @meters.empty? ? RESCAN_WHEN_STARTING : RESCAN
      rescan if @scanned_at.nil? || now - @scanned_at >= interval
      return if @meters.empty?

      level = [0].pack("e")
      @meters.any? do |meter|
        if meter.call(3, [POINTER], level).negative?
          @scanned_at = nil
          false
        else
          level.unpack1("e") > THRESHOLD
        end
      end
    end

    def close
      release_meters
      @enumerator&.release
      @enumerator = nil
    end

    private

    def rescan
      @scanned_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      release_meters
      devices = @enumerator.query(3, [INT, INT], RENDER, DEVICE_STATE_ACTIVE)
      begin
        each_item(devices) { |device| scan_device(device) }
      ensure
        devices.release
      end
    end

    # IMMDeviceCollection and IAudioSessionEnumerator both have GetCount at 3 and the item getter at 4.
    def each_item(collection)
      count = [0].pack("l")
      return if collection.call(3, [POINTER], count).negative?

      count.unpack1("l").times do |position|
        item = (collection.query(4, [INT], position) rescue nil)
        next unless item

        begin
          yield item
        ensure
          item.release
        end
      end
    end

    def scan_device(device)
      manager = device.query(3, [POINTER, INT, POINTER], IID_SESSION_MANAGER2, CLSCTX_ALL, nil)
      sessions = manager.query(5)
      each_item(sessions) do |control|
        @meters << control.query(0, [POINTER], IID_METER_INFORMATION) if synth_session?(control)
      end
    rescue IOError
      nil
    ensure
      sessions&.release
      manager&.release
    end

    def synth_session?(control)
      control2 = control.query(0, [POINTER], IID_SESSION_CONTROL2)
      process = [0].pack("L")
      return false if control2.call(14, [POINTER], process).negative?

      pid = process.unpack1("L")
      pid == @jaws_pid || SYNTH_PROCESS.match?(process_name(pid))
    rescue IOError
      false
    ensure
      control2&.release
    end

    def process_name(process)
      return "" if process.zero?

      handle = Win32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, process)
      return "" if handle.null?

      begin
        buffer = "\0".b * 1040
        size = [520].pack("L")
        return "" if Win32.QueryFullProcessImageNameW(handle, 0, buffer, size).zero?

        path = buffer[0, size.unpack1("L") * 2].force_encoding("UTF-16LE").encode("UTF-8")
        path.split(/[\\\/]/).last.to_s
      ensure
        Win32.CloseHandle(handle)
      end
    end

    def release_meters
      @meters.each(&:release)
      @meters = []
    end
  end

  # This worker owns the COM apartment and all calls to its interfaces.
  class Dispatcher
    MAX_PENDING = 64
    IDLE_TIMEOUT = 5
    RETRY_DELAY = 5
    POLL_INTERVAL = 0.02
    # The synthesizer usually starts playing about 0.2 seconds after SayString.
    START_TIMEOUT = 1.5
    # A short silence may still be a pause within a sentence.
    QUIET_TIME = 0.12

    def initialize(backend)
      @backend = backend
      @mutex = Mutex.new
      @ready = ConditionVariable.new
      @pending = []
      @generation = 0
      @metered = false
      @speaking = false
      @index = [nil, nil]
    end

    def available?
      session = @backend.session
      return false unless session

      @mutex.synchronize { !in_backoff?(session) }
    end

    def indexed?
      @mutex.synchronize { @metered }
    end

    # true or false when speech is tracked, nil when it is not.
    def speaking
      @mutex.synchronize { @metered ? @speaking : nil }
    end

    def index
      @mutex.synchronize { @index.dup }
    end

    def submit(text, interrupt)
      enqueue([:speak, text, interrupt], interrupt)
    end

    def submit_sequence(texts, indexes, id)
      enqueue([:sequence, texts, indexes, id], true)
    end

    def stop
      enqueue([:stop], true)
    end

    # JAWS handles Shift itself. A break in its audio must not start another
    # fragment, even if a SayString call is still in flight.
    def interrupt
      @mutex.synchronize do
        return false unless @speaking

        invalidate_sequence
        @speaking = false
        @ready.signal
        true
      end
    end

    def deactivate
      @mutex.synchronize do
        invalidate_sequence
        if @worker
          @pending.replace([[nil, @generation, :shutdown]])
          @speaking = false
          @ready.signal
        end
      end
    end

    private

    def invalidate_sequence
      @generation += 1
      @index = [nil, nil]
      @pending.clear
    end

    def enqueue(command, interrupt)
      session = @backend.session
      return 1 unless session

      @mutex.synchronize do
        return 1 if in_backoff?(session)

        invalidate_sequence if interrupt
        return 1 if @pending.size >= MAX_PENDING

        @speaking = command.first != :stop
        @pending << [session, @generation, *command]
        @worker ||= Thread.new { dispatch }
        @ready.signal
      end
      0
    end

    def in_backoff?(session)
      session == @failed_session && Process.clock_gettime(Process::CLOCK_MONOTONIC) < @retry_at
    end

    # Non-interrupting messages must wait behind the entire sequence.
    def command_ready?(sequence)
      !@pending.empty? && (!sequence || sequence[:generation] != @generation)
    end

    # Returns :tick after a short wait while speech is tracked, nil when the worker should exit.
    def next_command(busy, sequence)
      @mutex.synchronize do
        unless command_ready?(sequence)
          @ready.wait(@mutex, busy ? POLL_INTERVAL : IDLE_TIMEOUT)
          unless command_ready?(sequence)
            return :tick if busy

            @worker = nil
            return
          end
        end
        @pending.shift
      end
    end

    def dispatch
      connected_session = connection = meter = nil
      utterance = sequence = nil
      while (command = next_command(!utterance.nil?, sequence))
        begin
          if sequence && !current?(sequence[:generation])
            utterance = sequence = nil
            next if command == :tick
          end
          if command == :tick
            if connected_session != @backend.session
              @mutex.synchronize do
                @metered = false
                @index = [nil, nil]
              end
              utterance = sequence = nil
            else
              case playback_status(meter, utterance)
              when :untracked
                # Do not run pending commands ahead of audio we cannot follow.
                if sequence && current?(sequence[:generation])
                  rest = sequence[:texts].drop(sequence[:position]).join
                  connection.speak(rest, false) unless rest.strip.empty?
                end
                utterance = sequence = nil
              when :finished
                utterance = sequence && next_chunk(connection, sequence, false)
                sequence = nil unless utterance
              end
            end
            speech_ended unless utterance
            next
          end

          session, generation, action, *arguments = command
          session = nil if session && @backend.session != session
          if connected_session != session
            meter&.close
            connection&.close
            connected_session = connection = meter = nil
            utterance = sequence = nil
          end
          unless session
            speech_ended
            next
          end

          unless connection
            connection = @backend.connect
            connected_session = session
            if @backend.session != session
              connection.close
              connected_session = connection = nil
              speech_ended
              next
            end
            meter = @backend.meter(session.last)
            @mutex.synchronize { @metered = !meter.nil? }
          end

          next unless current?(generation)
          case action
          when :stop
            utterance = sequence = nil
            connection.stop
          when :speak
            text, interrupt = arguments
            sequence = nil if interrupt
            connection.speak(text, interrupt)
            utterance = started if meter
          when :sequence
            texts, indexes, id = arguments
            if meter
              sequence = { texts: texts, indexes: indexes, id: id, position: 0, generation: generation }
              utterance = next_chunk(connection, sequence, true)
              sequence = nil unless utterance
            else
              connection.speak(texts.join, true)
            end
          end
          speech_ended unless utterance
        rescue StandardError => error
          failed = command == :tick ? connected_session : command.first
          @mutex.synchronize do
            @failed_session = failed
            @retry_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + RETRY_DELAY
            @pending.reject! { |item| item.first == failed }
            @metered = false
            @speaking = false
          end
          Log.warning("JAWS speech unavailable: #{error.message}") if defined?(Log)
          meter&.close
          connection&.close
          connected_session = connection = meter = nil
          utterance = sequence = nil
        end
      end
    ensure
      begin
        meter&.close
        connection&.close
      ensure
        @mutex.synchronize { @worker = nil if @worker.equal?(Thread.current) }
      end
    end

    def started
      { started: Process.clock_gettime(Process::CLOCK_MONOTONIC), heard: false, quiet_since: nil }
    end

    def current?(generation)
      @mutex.synchronize { generation == @generation }
    end

    def playback_status(meter, utterance)
      sound = meter.sound?(starting: !utterance[:heard])
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      # Some hosts open their audio session only after SayString returns.
      if sound.nil?
        return :playing if !utterance[:heard] && now - utterance[:started] < START_TIMEOUT

        @mutex.synchronize { @metered = false }
        return :untracked
      end

      @mutex.synchronize { @metered = true }
      if sound
        utterance[:heard] = true
        utterance[:quiet_since] = nil
      elsif utterance[:heard]
        utterance[:quiet_since] ||= now
        return :finished if now - utterance[:quiet_since] >= QUIET_TIME
      elsif now - utterance[:started] >= START_TIMEOUT
        return :finished
      end
      :playing
    end

    # Speaks the next text of the sequence. Like a SAPI bookmark, an index is reached when its text starts.
    def next_chunk(connection, sequence, interrupt)
      texts = sequence[:texts]
      indexes = sequence[:indexes]
      while sequence[:position] < texts.size
        position = sequence[:position]
        sequence[:position] += 1
        text = texts[position].to_s
        if text.strip.empty?
          return unless reach(indexes[position], sequence)
          next
        end

        return unless current?(sequence[:generation])
        connection.speak(text, interrupt)
        return unless reach(indexes[position], sequence)
        return started
      end
      connection.stop if interrupt
      reach(indexes[texts.size], sequence) if indexes.size > texts.size
      nil
    end

    def reach(index, sequence)
      @mutex.synchronize do
        return false unless sequence[:generation] == @generation

        @index = [index, sequence[:id]] if index
        true
      end
    end

    def speech_ended
      @mutex.synchronize { @speaking = false if @pending.empty? }
    end
  end

  private_constant :Dispatcher, :FSAPI, :AudioMeter
  @gestures = SizedQueue.new(1)
  @dispatcher = Dispatcher.new(FSAPI)

  class << self
    def available?
      @dispatcher.available?
    end

    # Keep JAWS opt-in even when the script is installed.
    def default?
      false
    end

    def voices
      available? ? [SpeechOutput::Voice.new(id: "JAWS", name: "JAWS", output: self)] : []
    end

    def matches_voice?(voice)
      voice == "JAWS" && available?
    end

    def indexed_supported?
      @dispatcher.indexed?
    end

    # The window thread only accepts the gesture. The input thread handles it
    # like the corresponding Insert+Arrow key if the same field still has focus.
    def reading_gesture(direction)
      return 0 unless defined?(EltenAPI::Controls::EditBox)

      field = $activecontrols&.last || $lastactivecontrols&.last
      return 0 unless readable?(field) && [0x26, 0x28].include?(direction)

      @gestures.push([field, direction], timeout: 0) ? 1 : 0
    end

    def take_reading_gesture
      return if @gestures.empty?

      gesture = @gestures.pop(timeout: 0)
      return unless gesture

      field, direction = gesture
      direction if field.equal?($activecontrols&.last) && readable?(field)
    end

    private def readable?(field)
      Configuration.voice == "JAWS" && field.is_a?(EltenAPI::Controls::EditBox) &&
        (field.flags & EltenAPI::Controls::EditBox::Flags::Password).zero?
    end

    def speak_text(text, method: 1, spelling: false, interrupt: true, pitch: 50)
      text = text.to_s.dup
      return 0 if text.empty?

      @dispatcher.submit(text, interrupt)
    end

    # Each text costs a pause of about 0.3 s, so texts are joined unless a command runs between them.
    def speak_sequence(seq)
      return speak_text(seq.text) unless indexed_supported?

      texts = []
      indexes = []
      source_indexes = seq.indexes
      seq.texts.each_with_index do |text, position|
        index = source_indexes[position]
        if texts.empty? || seq.commands_at?(index)
          texts << text.to_s.dup
          indexes << index
        else
          texts[-1] << text.to_s
        end
      end
      indexes << source_indexes.last if indexes.last != source_indexes.last
      @dispatcher.submit_sequence(texts, indexes, seq.id)
    end

    def speak_indexed(texts, indexes, id = nil)
      return speak_text(texts.join) unless indexed_supported?

      @dispatcher.submit_sequence(texts.map { |text| text.to_s.dup }, indexes.dup, id)
    end

    def index
      @dispatcher.index
    end

    def stop
      @dispatcher.stop
    end

    def interrupt
      @dispatcher.interrupt
    end

    def deactivate
      @gestures.clear
      @dispatcher.deactivate
      clear_braille if @control || @braille_deadline
    end

    def speaking?
      @dispatcher.speaking == true
    end

    # nil until the synthesizer can be heard, so callers keep their deferred wait.
    def speech_wait_status
      @dispatcher.speaking
    end
  end
end
