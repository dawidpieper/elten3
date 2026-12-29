# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

require "fiddle/import"

class NVDA < SpeechOutput
  module RPC
    extend Fiddle::Importer
    dlload "rpcrt4.dll", "user32.dll", "kernel32.dll"
    extern "unsigned long RpcBindingFromStringBindingW(void*, void*)", :stdcall
    extern "unsigned long RpcBindingFree(void*)", :stdcall
    extern "unsigned long I_RpcGetBuffer(void*)", :stdcall
    extern "unsigned long I_RpcSendReceive(void*)", :stdcall
    extern "unsigned long I_RpcFreeBuffer(void*)", :stdcall
    extern "unsigned long UuidFromStringA(void*, void*)", :stdcall
    extern "int ProcessIdToSessionId(unsigned long, void*)", :stdcall
    extern "void* FindWindowA(const char*, const char*)", :stdcall
    extern "unsigned long GetWindowThreadProcessId(void*, void*)", :stdcall
    extern "unsigned long GetCurrentThreadId()", :stdcall
    extern "void* GetThreadDesktop(unsigned long)", :stdcall
    extern "int GetUserObjectInformationW(void*, int, void*, unsigned long, void*)", :stdcall

    ClientInterface = struct([
      "unsigned int length", "unsigned char uuid[16]", "unsigned short major", "unsigned short minor",
      "unsigned char syntax[16]", "unsigned short syntaxMajor", "unsigned short syntaxMinor",
      "void* dispatchTable", "unsigned int endpointCount", "void* endpoints", "void* reserved",
      "void* interpreterInfo", "unsigned int flags"
    ])
    Message = struct([
      "void* handle", "unsigned long dataRepresentation", "void* buffer", "unsigned int bufferLength",
      "unsigned int procedure", "void* transferSyntax", "void* interfaceInfo", "void* runtime",
      "void* manager", "void* importContext", "unsigned long flags"
    ])

    def self.interface(uuid)
      descriptor = ClientInterface.malloc(Fiddle::RUBY_FREE)
      descriptor.to_ptr[0, ClientInterface.size] = "\0" * ClientInterface.size
      descriptor.length = ClientInterface.size
      descriptor.major = 1
      descriptor.syntaxMajor = 2
      UuidFromStringA(uuid, descriptor.to_ptr + ClientInterface.offsetof("uuid"))
      UuidFromStringA("8a885d04-1ceb-11c9-9fe8-08002b104860", descriptor.to_ptr + ClientInterface.offsetof("syntax"))
      descriptor
    end

    CONTROLLER = interface("dff50b99-f7fd-4ca7-a82c-daeb3e025295")
    CONTROLLER2 = interface("3d168d45-cb58-4270-8257-4e0be515d557")
    CONTROLLER3 = interface("019e4216-a9a1-7540-a217-e1a2d2793025")
    CONTROLLER_INTERNAL = interface("b8934cdf-d229-40f0-a082-0f60d39f44d7")
    ERROR_INVALID_PARAMETER = 87
    RPC_S_INVALID_BINDING = 1702
    RPC_X_BAD_STUB_DATA = 1783
    NDR_LITTLE_ENDIAN = 0x10
    UTF16_NUL = "\0".encode("UTF-16LE").freeze

    DispatchTable = struct(["unsigned int entryCount", "void* functions", "void* reserved"])
    CALLBACK_ABI = defined?(Fiddle::Function::STDCALL) ? Fiddle::Function::STDCALL : Fiddle::Function::DEFAULT
    MARK_DISPATCH = Fiddle::Closure::BlockCaller.new(Fiddle::TYPE_VOID, [Fiddle::TYPE_VOIDP], CALLBACK_ABI) do |address|
      dispatch_mark(Message.new(address))
    end
    MARK_FUNCTIONS = Fiddle::Pointer[[MARK_DISPATCH.to_i].pack("J")]
    MARK_TABLE = DispatchTable.malloc(Fiddle::RUBY_FREE)
    MARK_TABLE.entryCount = 1
    MARK_TABLE.functions = MARK_FUNCTIONS
    MARK_TABLE.reserved = 0
    CONTROLLER2.dispatchTable = MARK_TABLE.to_ptr

    @mark_mutex = Mutex.new
    MARK_STOP_GRACE = 0.05
    ERROR_GEN_FAILURE = 31
    ERROR_CANCELLED = 1223
    @mark_queue = []
    @plain_queue = []
    @mark_ready = ConditionVariable.new
    @active_marks = {}
    @mark_generation = 0
    at_exit { finish_mark_calls($!) }

    class << self
      def running? = call(CONTROLLER, 0).zero?
      def speak(text) = speak_plain(CONTROLLER, wide_string(text))
      def install_addon(path) = call(CONTROLLER_INTERNAL, 10, wide_string(path))

      def message_window_pid
        window = FindWindowA("wxWindowClassNR", "NVDA")
        return if window.null?
        pid = [0].pack("V")
        pid.unpack1("V") unless GetWindowThreadProcessId(window, pid).zero?
      end

      def process_id
        pid = nil
        call(CONTROLLER2, 0, out_size: 4) { |buffer| pid = buffer[0, 4].unpack1("V") }
        pid
      end

      def speak_ssml(ssml, symbol_level: -1, on_done: nil, &on_mark)
        payload = ssml_payload(ssml, symbol_level, !on_mark)
        return speak_plain(CONTROLLER2, payload) unless on_mark
        stalled = @mark_mutex.synchronize do
          @mark_generation if @active_marks.size == 2 && !@active_marks.value?(@mark_generation)
        end
        if stalled
          call(CONTROLLER2, 1, ssml_payload('<speak><break time="0ms"/></speak>', -1, true), generation: stalled)
          call(CONTROLLER, 2, generation: stalled)
        end
        @mark_mutex.synchronize do
          return ERROR_CANCELLED if stalled && stalled != @mark_generation
          @awaiting_mark = true
          @mark_queue << [@mark_generation, payload, on_mark, on_done]
          @mark_worker ||= Thread.new { run_mark_queue }
          if !@active_marks.empty? && !@active_marks.value?(@mark_generation) && !@backup_worker
            @backup_worker = Thread.new do
              sleep(MARK_STOP_GRACE)
              run_mark_queue(backup: true)
            end
          end
          @mark_ready.broadcast
        end
        0
      end

      def invalidate_marks
        @mark_mutex.synchronize do
          @mark_generation += 1
          @mark_queue.clear
          @plain_queue.clear
          @awaiting_mark = false
          @mark_ready.broadcast
        end
      end

      def stop
        invalidate_marks
        call(CONTROLLER, 2)
      end

      def speaking?(pid)
        return unless pid && message_window_pid == pid
        speaking = nil
        call(CONTROLLER3, 0, out_size: 4) { |buffer| speaking = !buffer[0].zero? }
        speaking
      end

      private

      def ssml_payload(ssml, symbol_level, asynchronous)
        payload = wide_string(ssml)
        payload << "\0" * (-payload.bytesize % 4)
        payload << [symbol_level, 0, asynchronous ? 1 : 0].pack("l<l<C")
      end

      def speak_plain(interface, payload)
        generation = @mark_mutex.synchronize do
          break @mark_generation unless @awaiting_mark || @plain_worker
          @plain_queue << [@mark_generation, interface, payload]
          @plain_worker ||= Thread.new { run_plain_queue }
          return 0
        end
        call(interface, 1, payload, generation: generation)
      end

      def run_plain_queue
        loop do
          generation, interface, payload = @mark_mutex.synchronize do
            @mark_ready.wait(@mark_mutex) while @awaiting_mark && !@plain_queue.empty?
            if @plain_queue.empty?
              @plain_worker = nil
              return
            end
            @plain_queue.shift
          end
          begin
            call(interface, 1, payload, generation: generation)
          rescue StandardError => error
            Log.error("NVDA speech: #{error.message}")
          end
        end
      end

      def acknowledge_marks(generation)
        @mark_mutex.synchronize do
          if @awaiting_mark && generation == @mark_generation
            @awaiting_mark = false
            @mark_ready.broadcast
          end
        end
      end

      def run_mark_queue(backup: false)
        loop do
          generation, payload, on_mark, on_done = @mark_mutex.synchronize do
            while @mark_queue.empty? || @active_marks.value?(@mark_queue.first[0])
              if backup
                @backup_worker = nil
                return
              end
              @mark_ready.wait(@mark_mutex)
            end
            job = @mark_queue.shift
            @active_marks[Thread.current] = job[0]
            job
          end
          begin
            Thread.current[:nvda_ssml_mark] = lambda do |name|
              acknowledge_marks(generation) if @awaiting_mark
              on_mark.call(name) if generation == @mark_generation
            end
            status = call(CONTROLLER2, 1, payload, generation: generation)
          rescue StandardError => e
            Log.error("NVDA SSML: #{e.message}")
            status = ERROR_GEN_FAILURE
          ensure
            Thread.current[:nvda_ssml_mark] = nil
            acknowledge_marks(generation) if @awaiting_mark
            @mark_mutex.synchronize do
              @active_marks.delete(Thread.current)
              @mark_ready.broadcast
            end
          end
          begin
            on_done&.call(status) if generation == @mark_generation
          rescue StandardError => e
            Log.error("NVDA SSML completion: #{e.message}")
          end
        end
      end

      def dispatch_mark(message)
        status = RPC_X_BAD_STUB_DATA
        if message.bufferLength >= 14
          maximum, offset, units = message.buffer[0, 12].unpack("V3")
          if offset.zero? && units.between?(1, maximum) && units * 2 <= message.bufferLength - 12
            wide = message.buffer[12, units * 2].force_encoding("UTF-16LE")
            if wide.end_with?(UTF16_NUL)
              name = wide.delete_suffix(UTF16_NUL).encode("UTF-8")
              Thread.current[:nvda_ssml_mark]&.call(name)
              status = 0
            end
          end
        end
      rescue StandardError => e
        Log.error("NVDA SSML mark: #{e.message}")
      ensure
        message.bufferLength = 4
        message.buffer[0, 4] = [status].pack("V") if I_RpcGetBuffer(message).zero?
      end

      def finish_mark_calls(error)
        invalidate_marks
        return if @mark_mutex.synchronize { @active_marks.empty? }
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + MARK_STOP_GRACE
        stopper = Thread.new { call(CONTROLLER, 2) }
        stopper.join(MARK_STOP_GRACE)
        @mark_mutex.synchronize do
          until @active_marks.empty?
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            break if remaining <= 0
            @mark_ready.wait(@mark_mutex, remaining)
          end
        end
        return if !stopper.alive? && @active_marks.empty?

        # Ruby finishes all at_exit handlers before it stops Ruby threads. A
        # synchronous local RPC with callbacks cannot be cancelled by Windows.
        ready = Queue.new
        Thread.new do
          begin
            ready << true
            sleep
          ensure
            if stopper.alive? || !@active_marks.empty?
              status = case error
                       when SystemExit then error.status
                       when SignalException then 3
                       when nil then 0
                       else 1
                       end
              Process.exit!(status)
            end
          end
        end
        ready.pop
      end

      def wide_string(text)
        wide = text.to_s.encode("UTF-16LE", invalid: :replace, undef: :replace).partition(UTF16_NUL).first
        units = wide.bytesize / 2 + 1
        [units, 0, units].pack("V3") + wide.b + UTF16_NUL.b
      end

      def endpoint
        session = [0].pack("V")
        return if ProcessIdToSessionId(Process.pid, session).zero?
        desktop = GetThreadDesktop(GetCurrentThreadId())
        return if desktop.null?
        bytes = [0].pack("V")
        GetUserObjectInformationW(desktop, 2, nil, 0, bytes)
        size = bytes.unpack1("V")
        return if size < 2
        name = "\0".b * size
        return if GetUserObjectInformationW(desktop, 2, name, size, bytes).zero?
        name = name.byteslice(0, size - 2).force_encoding("UTF-16LE").encode("UTF-8")
        "ncalrpc:[NvdaCtlr.#{session.unpack1("V")}.#{name}]\0".encode("UTF-16LE")
      end

      def call(interface, procedure, payload = "", out_size: 0, generation: nil)
        return ERROR_INVALID_PARAMETER if payload.bytesize > 0xffff_ffff
        address = endpoint
        return RPC_S_INVALID_BINDING unless address
        handle = [0].pack("J")
        status = RpcBindingFromStringBindingW(address, handle)
        return status unless status.zero?
        begin
          message = Message.malloc(Fiddle::RUBY_FREE)
          message.to_ptr[0, Message.size] = "\0" * Message.size
          message.handle = handle.unpack1("J")
          message.interfaceInfo = interface.to_ptr
          message.dataRepresentation = NDR_LITTLE_ENDIAN
          message.procedure = procedure
          message.bufferLength = payload.bytesize
          status = I_RpcGetBuffer(message)
          return status unless status.zero?
          buffer_owned = true
          begin
            message.buffer[0, payload.bytesize] = payload unless payload.empty?
            message.bufferLength = payload.bytesize
            return ERROR_CANCELLED if generation && generation != @mark_generation
            buffer_owned = false
            status = I_RpcSendReceive(message)
            return status unless status.zero?
            buffer_owned = true
            return RPC_X_BAD_STUB_DATA if message.bufferLength < out_size + 4
            result = message.buffer[out_size, 4].unpack1("l<")
            yield message.buffer if result.zero? && block_given?
            result
          ensure
            I_RpcFreeBuffer(message) if buffer_owned
          end
        ensure
          RpcBindingFree(handle)
        end
      end
    end
  end
  private_constant :RPC

  FIDDLE_ABI = defined?(Fiddle::Function::STDCALL) ? Fiddle::Function::STDCALL : Fiddle::Function::DEFAULT
  F_INT = Fiddle::TYPE_INT
  F_HANDLE = Fiddle::SIZEOF_VOIDP == 8 ? Fiddle::TYPE_LONG_LONG : Fiddle::TYPE_INT
  F_PTR = Fiddle::TYPE_VOIDP
  KERNEL32 = Fiddle.dlopen("kernel32.dll")
  ADVAPI32 = Fiddle.dlopen("advapi32.dll")
  CreateNamedPipe=Fiddle::Function.new(KERNEL32["CreateNamedPipeA"], [F_PTR, F_INT, F_INT, F_INT, F_INT, F_INT, F_INT, F_PTR], F_HANDLE, FIDDLE_ABI)
  InitializeSecurityDescriptor = Fiddle::Function.new(ADVAPI32["InitializeSecurityDescriptor"], [F_PTR, F_INT], F_INT, FIDDLE_ABI)
  SetSecurityDescriptorDacl = Fiddle::Function.new(ADVAPI32["SetSecurityDescriptorDacl"], [F_PTR, F_INT, F_PTR, F_INT], F_INT, FIDDLE_ABI)
  SetSecurityInfo = Fiddle::Function.new(ADVAPI32["SetSecurityInfo"], [F_HANDLE, F_INT, F_INT, F_PTR, F_PTR, F_PTR, F_PTR], F_INT, FIDDLE_ABI)
  InitializeAcl = Fiddle::Function.new(ADVAPI32["InitializeAcl"], [F_PTR, F_INT, F_INT], F_INT, FIDDLE_ABI)
  AddAccessAllowedAce = Fiddle::Function.new(ADVAPI32["AddAccessAllowedAce"], [F_PTR, F_INT, F_INT, F_PTR], F_INT, FIDDLE_ABI)
  GetUserNameW = Fiddle::Function.new(ADVAPI32["GetUserNameW"], [F_PTR, F_PTR], F_INT, FIDDLE_ABI)
  LookupAccountNameW = Fiddle::Function.new(ADVAPI32["LookupAccountNameW"], [F_PTR, F_PTR, F_PTR, F_PTR, F_PTR, F_PTR, F_PTR], F_INT, FIDDLE_ABI)
  CloseHandle = Fiddle::Function.new(KERNEL32["CloseHandle"], [F_HANDLE], F_INT, FIDDLE_ABI)
  WriteFile = Fiddle::Function.new(KERNEL32["WriteFile"], [F_HANDLE, F_PTR, F_INT, F_PTR, F_PTR], F_INT, FIDDLE_ABI)
  CancelIoEx = Fiddle::Function.new(KERNEL32["CancelIoEx"], [F_HANDLE, F_PTR], F_INT, FIDDLE_ABI)
  # The NVDA bridge polls both input pipes every 25 ms. PeekNamedPipe returns
  # immediately, so releasing the GVL here only adds Ruby thread contention.
  PeekNamedPipe=Fiddle::Function.new(KERNEL32["PeekNamedPipe"], [F_HANDLE, F_PTR, F_INT, F_PTR, F_PTR, F_PTR], F_INT, FIDDLE_ABI, need_gvl: true)
  ReadFile = Fiddle::Function.new(KERNEL32["ReadFile"], [F_HANDLE, F_PTR, F_INT, F_PTR, F_PTR], F_INT, FIDDLE_ABI)
  GetCurrentProcessId = Fiddle::Function.new(KERNEL32["GetCurrentProcessId"], [], F_INT, FIDDLE_ABI)
  PIPE_POLL_INTERVAL = 0.025
  SPEECH_START_GRACE = 0.25
  MAX_UNACKNOWLEDGED = 10
  @controller_mutex = Mutex.new
  @capability_mutex = Mutex.new
  @write_mutex = Mutex.new
  @write_ready = ConditionVariable.new
  @reply_ready = ConditionVariable.new
  @lifecycle_mutex = Mutex.new
  @retry_ready = ConditionVariable.new
  @writes = []
  @addon_mode = :auto
  @addon_layers = %w[gestures typingecho]
  @queued_stops = 0
  @reads = {}

  class <<self
    @@lastid=0

    attr_reader :addon_mode

    def addon_enabled? = addon_mode != :disabled

    def load_settings
      mode = load_configuration_choice("Voice", "NVDAAddon", [:disabled, :auto, :always], :auto)
      @lifecycle_mutex.synchronize do
        was_enabled = addon_enabled?
        @addon_mode = mode
        if was_enabled && !addon_enabled?
          cancel_pipe_retry
          close_pipes
          @write_mutex.synchronize do
            @writes.clear
            @queued_stops = 0
          end
        elsif !was_enabled && addon_enabled? && @started
          start_pipes
          return method(:check_addon_installation)
        end
      end
      nil
    end

    def init
      @lifecycle_mutex.synchronize do
        @started = true
        start_pipes if addon_enabled?
      end
    end

    private def start_pipes
      @announce_reconnection = @initialized && (@announce_reconnection || !@layer_support.nil?) unless @retry_thread
      close_pipes if @initialized
      @in_flight = []
      @checked = nil
      @prepared = false
      @gestures = []
      @checktime = 0
      @cbckindexing = false
      @addon_reports_speech = false
      @layer_support = nil
      @index = nil
      @indid = nil
      @iswaiting = true
      @exiting = nil
      @initialized = true
      @pipename="elten"+rand(36**48).to_s(36)
      
     us = [0].pack("I")
      GetUserNameW.call(nil, us)
      usernamew="\0"*us.unpack("I").first*2
      GetUserNameW.call(usernamew, us)

us=[0].pack("I")
      ud=[0].pack("I")
      use = [0].pack("I")
            LookupAccountNameW.call(nil, usernamew, nil, us, nil, ud, use)
            did="\0"*ud.unpack("I").first*2            
            sid="\0"*us.unpack("I").first*2
            LookupAccountNameW.call(nil, usernamew, sid, us, did, ud, use)

                        
      sd = "\0"*20
      InitializeSecurityDescriptor.call(sd, 1)
    acl = "\0"*1024
InitializeAcl.call(acl, 1024, 2)
AddAccessAllowedAce.call(acl, 2, 0x10000000, sid)
SetSecurityDescriptorDacl.call(sd, 1, acl, 0)
      
      sa = EltenWin32.security_attributes(false, sd)
      
      @pipein = open_pipe("in", 1, sa)
      @pipest = open_pipe("st", 1, sa)
      @pipeout = open_pipe("out", 2, sa)
      pipefile = EltenPath.join(Dirs.temp, "nvda.pipe")
      sleep(0.25) if remove_pipe_file(pipefile)
      @pipefile = pipefile
      File.binwrite(pipefile, @pipename)
      Log.debug("NVDA pipes registered: #{@pipein}, #{@pipeout}")
      @starttime = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @pipethread = Thread.new { run_pipes(pipefile) }
      cancel_pipe_retry
      @pipethread
    rescue StandardError => error
      close_pipes
      Log.warning("Cannot start the NVDA bridge: #{error.message}")
      schedule_pipe_retry
      false
    end

    # One timer per outage. Waiting releases the lifecycle lock so settings and
    # shutdown can cancel the retry even before its thread begins to wait.
    private def schedule_pipe_retry
      return if @retry_thread || !@started || !addon_enabled?

      @retry_thread = Thread.new do
        @lifecycle_mutex.synchronize do
          delay = 1
          while @retry_thread == Thread.current
            @retry_ready.wait(@lifecycle_mutex, delay)
            break unless @retry_thread == Thread.current

            start_pipes
            delay = [delay * 2, 30].min
          end
        end
      end
    end

    private def cancel_pipe_retry
      @retry_thread = nil
      @retry_ready.broadcast
    end

    private def open_pipe(suffix, mode, attributes)
      handle = CreateNamedPipe.call("\\\\.\\pipe\\#{@pipename}#{suffix}", mode, 8, 255, 16 * 1024**2, 16 * 1024**2, 1, attributes)
      return handle if handle && handle != -1 && handle != 0

      raise IOError, "CreateNamedPipe (#{suffix}) failed with Windows error #{Fiddle.win32_last_error}"
    end

    private def run_pipes(pipefile)
      pid = GetCurrentProcessId.call
      written = [0].pack("i")
      replies = +""
      statuses = +""
      next_poll = 0
      write_failed = false
      sent_since_poll = false
      frame_command = nil
      frame = nil
      partially_written = false
      loop do
        break if @exiting == :close
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        if now >= next_poll
          unless File.exist?(pipefile)
            restart_pipe_worker unless @exiting
            break
          end

          @write_mutex.synchronize { sync_output_layers } unless @layer_support.nil?
          @iswaiting = false if @iswaiting && now - @starttime > 1
          if (size = avail) > 0
            each_pipe_message(replies, read(size)) { |reply| receive_reply(reply) }
          end
          if (size = availst) > 0
            each_pipe_message(statuses, readst(size)) { |status| receive_status(status, pid) }
          end
          next_poll = Process.clock_gettime(Process::CLOCK_MONOTONIC) + PIPE_POLL_INTERVAL
          write_failed = false
          sent_since_poll = false
        end

        while !@layer_support.nil? && !write_failed && @in_flight.size < MAX_UNACKNOWLEDGED && @exiting != :close
          command = partially_written ? frame_command : next_pipe_write
          break unless command
          unless frame_command.equal?(command)
            frame = JSON.generate(command) + "\n"
            frame_command = command
          end
          ok = WriteFile.call(@pipeout, frame, frame.bytesize, written, 0)
          count = written.unpack1("I")
          if ok == 0 || count == 0
            # The add-on may not have opened its end of the pipe yet.
            write_failed = true
          elsif count < frame.bytesize
            partially_written = true
            frame = frame.byteslice(count..)
          else
            partially_written = false
            frame_command = frame = nil
            @write_mutex.synchronize { shift_pipe_write }
            @in_flight << command["id"]
            sent_since_poll = true
          end
        end
        break if @exiting

        @write_mutex.synchronize do
          if !@writes.empty? && @in_flight.size == MAX_UNACKNOWLEDGED && sent_since_poll
            # Check for ACKs once on filling the window. An unanswered poll waits normally.
            next_poll = 0
          elsif !@exiting && (@layer_support.nil? || @writes.empty? || write_failed || @in_flight.size == MAX_UNACKNOWLEDGED)
            remaining = next_poll - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            @write_ready.wait(@write_mutex, remaining) if remaining > 0
          end
        end
      end
    rescue StandardError => e
      Log.error("NVDA: #{e.class}: #{e.message}, #{e.backtrace}")
      restart_pipe_worker(delayed: true) unless @exiting
    end

    # Closing the pipes joins their worker, so the worker must hand off the restart.
    private def restart_pipe_worker(delayed: false)
      worker = Thread.current
      Thread.new do
        @lifecycle_mutex.synchronize do
          next unless @pipethread == worker && !@exiting

          if delayed
            @announce_reconnection = true unless @layer_support.nil?
            close_pipes
            schedule_pipe_retry
          else
            start_pipes
          end
        end
      end
    end

    private def next_pipe_write
      @write_mutex.synchronize do
        while (command = @writes.first)
          action = command["ac"]
          if (@layer_native || (@layer_support && !@addon_layers.include?("speech"))) && %w[speak speakspelling speakindexed stop].include?(action)
            shift_pipe_write
            next
          end
          break command unless action == "speak" || action == "speakspelling" || action == "stop"
          # Only a later stop followed by another command supersedes this one.
          later_stops = @queued_stops - (action == "stop" ? 1 : 0)
          break command if later_stops == 0 || (later_stops == 1 && @writes.last["ac"] == "stop")
          shift_pipe_write
        end
      end
    end

    # Called with @write_mutex held.
    private def shift_pipe_write
      @queued_stops -= 1 if @writes.shift["ac"] == "stop"
    end

    private def acknowledge(id)
      index = @in_flight.index(id)
      @in_flight.delete_at(index) if index
    end

    private def receive_reply(reply)
      id = reply["id"]
      return unless acknowledge(id)

      @write_mutex.synchronize do
        if @reads.key?(id)
          @reads[id] = reply
          @reply_ready.broadcast
        end
      end
    end

    private def each_pipe_message(buffer, chunk)
      # Keep a split JSON line for the next poll so it cannot block outbound speech.
      buffer << chunk
      last_newline = buffer.rindex("\n")
      return unless last_newline
      @checktime = Time.now.to_f
      buffer.slice!(0..last_newline).each_line { |line| yield JSON.parse(line) }
    end

    private def receive_status(status, pid)
      @prepared = true
      case status["msgtype"]
      when 1
        acknowledge(status["id"])
      when 2
        @gestures.concat(status["gestures"]) if !@layer_support || @addon_layers.include?("gestures")
      when 3
        return if @layer_support && !@addon_layers.include?("speech")
        last = status["indexes"].last
        @index = last["index"]
        @indid = last["indid"]
      when 4
        if status["statuses"].include?("connected")
          @addon_reports_speech = status["statuses"].include?("isspeaking")
          @write_mutex.synchronize do
            @layer_support = nil
            sync_output_layers
            @layer_support = status["statuses"].include?("layers")
            init = { "ac" => "init", "pid" => pid }
            init["layers"] = @addon_layers if @layer_support
            enqueue_write(init, true)
          end
          if @announce_reconnection
            @announce_reconnection = false
            play_sound("right")
          end
        end
        @cbckindexing = true if status["statuses"].include?("cbckindexing")
      end
    end

    def addon_layers=(layers)
      @write_mutex.synchronize do
        @layer_voice = Configuration.voice.to_s
        @layer_braille = !!Configuration.enablebraille
        @layer_native = native_speech_preferred?
        update_layers(@layer_native ? layers - ["speech"] : layers)
      end
    end

    private def sync_output_layers
      voice = Configuration.voice.to_s
      braille = !!Configuration.enablebraille
      native = native_speech_preferred?
      return if @layer_voice == voice && @layer_braille == braille && @layer_native == native
      layers = @addon_layers.dup
      if @layer_voice != voice || @layer_native != native
        layers.delete("speech")
        default_voice = voice.empty? || voice == "?"
        layers << "speech" if !native && (voice == "NVDA" || (default_voice && SpeechOutput.default_output == self))
        @layer_voice = voice
        @layer_native = native
      end
      if @layer_braille != braille
        layers.delete("braille")
        layers << "braille" if braille
        @layer_braille = braille
      end
      update_layers(layers)
    end

    private def update_layers(layers)
      return if @addon_layers.sort == layers.sort
      @addon_layers = layers.dup.freeze
      @index = @indid = nil unless layers.include?("speech")
      @gestures&.clear unless layers.include?("gestures")
      @oldbraille = @oldrawpos = @oldrawcursor = @braille_deadline = nil unless layers.include?("braille")
      enqueue_write({ "ac" => "layers", "layers" => @addon_layers }, true) if @layer_support
    end

    def initialized?
              @initialized==true
            end
    def braille(text, pos=nil, push=false, type=0, index=nil, cursor=nil)
      return if Configuration.enablebraille == false
      previous = @oldbraille || ""
      case type
      when -1
        return if index >= previous.length
        current = previous.dup
        current.slice!(index)
      when 1
        return if index > previous.length
        current = previous.dup.insert(index, text)
      else
        return if !push && text == @oldbraille && pos == @oldrawpos && cursor == @oldrawcursor
        current = text.dup
      end

      @oldrawpos, @oldrawcursor = pos, cursor
      pos = pos.nil? || current.empty? ? 0 : (current[0...pos].length + 1).clamp(0, current.length - 1)
      cursor = current[0...cursor].length unless cursor.nil?
      changed = current != previous || push
      return unless changed || pos != @oldpos || cursor != @oldcursor

      @oldbraille, @oldpos, @oldcursor = current, pos, cursor
      if @braille_deadline
        return unless @braille_dismissible
        @braille_deadline = nil
        return restore_braille
      end
      return restore_braille if current.empty?

      if changed
        message = { "ac" => "braille", "text" => text, "type" => type, "pos" => pos }
        message["index"] = index unless index.nil?
      else
        message = { "ac" => "braillepos", "pos" => pos }
      end
      message["cursor"] = cursor unless cursor.nil?
      write(message, nil, true)
    end

    def braille_alert(text, timeout: nil, queued: false)
      return if Configuration.enablebraille == false
      @braille_dismissible = !timeout.nil?
      set_braille_timeout(timeout || (text.length / 16.0).clamp(1, 5))
      write({ "ac" => "braille", "text" => text }, nil, true)
      update_braille_timeout if timeout == 0
    end

    private def restore_braille
      message = { "ac" => "braille", "text" => @oldbraille || "", "pos" => @oldpos || 0 }
      message["cursor"] = @oldcursor unless @oldcursor.nil?
      write(message, nil, true) if Configuration.enablebraille
    end

    def speak(text)
      speak_text(text, interrupt: false).zero?
    end

    def speakspelling(text)
      speak_text(text, spelling: true, interrupt: false).zero?
    end

    def speakindexed(texts, indexes, indid=nil)
      speak_indexed(texts, indexes, indid)
    end

    private def addon_speak(text, spelling)
      @stopped = false
      @index = @indid = nil
      write({ "ac" => spelling ? "speakspelling" : "speak", "text" => text[0, 16384] }, nil, true)
    end

    private def addon_speakindexed(texts, indexes, indid=nil)
      if indexes.size>texts.size
        texts=texts.dup
        texts.push("") while texts.size<indexes.size
        end
      s=0
i=0
cur=0
while i<texts.size
  texts[i]=EltenLink.legacy_line_to_text(texts[i])
  if texts[i].length>10000 && texts[i].chrsize>10000
    spl=texts[i].split("")
    texts.insert(i, spl[0...10000].join)
    indexes.insert(i, indexes[i])
    texts[i+1]=spl[10000..-1].join
    end
  cur+=texts[i].length
  if cur>100000
      texts[i..-1]=[]
      indexes[i..-1]=[]
    break
  end
  if texts[i].include?("\n")
texts.insert(i, "\n")
indexes.insert(i, indexes[i])
i+=1
    end
  i+=1
end
      @stopped=false
      @index=nil
            @indid=nil
              #sleep(0.01)
      write({'ac'=>'speakindexed', 'texts'=>texts, 'indexes'=>indexes, 'indid'=>indid}, nil, true)
      end
    def getindex(id=true)
      result = index
      id ? result : result.first
    end

    private def addon_index
      return [@index, @indid] if @cbckindexing
      reply = write({ "ac" => "getindex" })
      reply ? [reply["index"], reply["indid"]] : [nil, nil]
    end
              def getversion
            a=write({'ac'=>'getversion'})
            version=nil
            version=a['version'] if a!=nil
            return version
          end
          def getnvdaversion
            a=write({'ac'=>'getnvdaversion'})
            version=nil
            version=a['version'] if a!=nil
            return version
          end
          def getgestures
            return [] if !@initialized || @checked == false || @gestures.empty?
            g=@gestures.deep_dup
            @gestures.clear
            return g
            end
          def prepared?
            @prepared==true
            end
    def check
      @checked = addon_enabled? && Time.now.to_f - (@checktime || 0) <= 3
    end
          def sleepmode
            a=write({'ac'=>'sleepmode'})
            if a==nil
              return nil
            else
              return a['st']
              end
            end
          def sleepmode=(st)
                        write({'ac'=>'sleepmode', 'st'=>st})
            end
    def stop
      @speech_probe = nil
      if addon_speech?
        stop_addon_speech
      else
        @controller_mutex.synchronize do
          @controller_index = @controller_speech_deadline = nil
          status = RPC.stop
          @controller_stop_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) if status.zero?
          status
        end
      end
    end

    private def stop_addon_speech
      return if @stopped
      @index = @indid = nil
      @stopped = true
      write({ "ac" => "stop" }, nil, true)
      true
    end
        def avail
          dtotal = [0].pack("I")
          PeekNamedPipe.call(@pipein, nil, 0, nil, dtotal, nil)
          dtotal.unpack1("I")
        end
        def read(size=nil)
            size=avail if size==nil
            return "" if size==0
        dread = [0].pack("i")
      buf="\0"*size
        ReadFile.call(@pipein, buf, size, dread, nil)        
        buf.byteslice(0, dread.unpack1("I"))
      end
    def write(ac, timelimit=nil, async=false)
      unless async
        return unless @initialized && ac.is_a?(Hash) && check
        if timelimit.nil?
          size = ac.each_value.sum { |value| value.to_s.size }
          timelimit = size < 1000 ? 1 : 8
        end
      end

      reply = @write_mutex.synchronize do
        return unless addon_enabled? && (async || @initialized)
        sync_output_layers unless @layer_support.nil?
        enqueue_write(ac, async)
        return if async

        id = ac["id"]
        @reads[id] = nil
        begin
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timelimit
          while @reads.key?(id) && @reads[id].nil?
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            break if remaining <= 0

            @reply_ready.wait(@write_mutex, remaining)
          end
          @reads[id]
        ensure
          @reads.delete(id)
        end
      end
      Log.warning("NVDA is not responding...") unless reply
      reply
    end

    private def enqueue_write(ac, async)
      ac["tp"] = 1
      ac["id"] ||= @@lastid + 1
      @@lastid = ac["id"]
      ac["async"] = true if async
      wake_sender = @writes.empty?
      ac["ac"] == "init" ? @writes.unshift(ac) : @writes.push(ac)
      @queued_stops += 1 if ac["ac"] == "stop"
      @write_ready.signal if wake_sender
    end

            def availst
              dtotal = [0].pack("I")
              PeekNamedPipe.call(@pipest, nil, 0, nil, dtotal, nil)
              dtotal.unpack1("I")
        end
        def readst(size=nil)
            size=availst if size==nil
            return "" if size==0
        dread = [0].pack("i")
      buf="\0"*size
        ReadFile.call(@pipest, buf, size, dread, nil)        
        buf.byteslice(0, dread.unpack1("I"))
      end
    def waiting?
      return (@iswaiting==true)
    end
    def destroy
      @lifecycle_mutex.synchronize do
        @started = false
        cancel_pipe_retry
        close_pipes
      end
    end

    private def request_pipe_stop(mode)
      @write_mutex.synchronize do
        @exiting = mode
        @write_ready.signal
      end
    end

    # Called with the lifecycle mutex held so these handles belong to this worker.
    private def stop_pipe_worker
      request_pipe_stop(:close)
      while @pipethread&.alive?
        # A synchronous write may start just after an earlier cancellation attempt.
        CancelIoEx.call(@pipeout, nil) if @pipeout
        @pipethread.join(PIPE_POLL_INTERVAL)
      end
    end

    private def remove_pipe_file(path)
      File.delete(path)
    rescue Errno::ENOENT
      nil
    end

    private def close_pipes
      return unless @initialized
      stop_pipe_worker
      @write_mutex.synchronize do
        @initialized = false
        @iswaiting = false
        @layer_support = nil
        @writes.delete_if { |command| %w[init layers].include?(command["ac"]) }
        @reads.clear
        @reply_ready.broadcast
      end
      @pipethread = nil
      @checktime = nil
      pipefile, @pipefile = @pipefile, nil
      begin
        remove_pipe_file(pipefile) if pipefile
      rescue IOError, SystemCallError => error
        Log.warning("Cannot remove the NVDA pipe file: #{error.message}")
      ensure
        [@pipein, @pipeout, @pipest].compact.each { |handle| CloseHandle.call(handle) }
        @pipein = @pipeout = @pipest = nil
      end
    end

    def join
      worker = @lifecycle_mutex.synchronize do
        cancel_pipe_retry
        request_pipe_stop(:drain) if @pipethread && @exiting != :close
        @pipethread
      end
      return unless worker

      # Give the last queued commands time to reach a responsive add-on.
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 0.25
      while worker.alive? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
        loop_update
      end
      @lifecycle_mutex.synchronize do
        if @pipethread == worker
          stop_pipe_worker if worker.alive?
          if Dirs.temp
            pipefile = EltenPath.join(Dirs.temp, "nvda.pipe")
            remove_pipe_file(pipefile)
          end
        end
      end
      delay(0.1)
    end

    def available?
      true
    end

    def usable?
      check || controller_running?
    end

    def controller_running?
      RPC.running?
    end

    private def controller_v3?
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      return @controller_v3 if now < (@controller_check_at || 0)
      @capability_mutex.synchronize do
        return @controller_v3 if now < (@controller_check_at || 0)
        pid = RPC.message_window_pid
        pid = nil if pid && RPC.process_id != pid
        changed = pid != @controller_pid
        if changed && @controller_pid
          RPC.invalidate_marks
          @controller_index = @controller_speech_deadline = @controller_stop_at = nil
        end
        if changed || (!@controller_v3 && now >= (@controller_probe_at || 0))
          @controller_pid = pid
          @controller_v3 = !pid.nil? && !RPC.speaking?(pid).nil?
          @controller_probe_at = now + 10
        end
        @controller_check_at = now + 1
        @controller_v3
      end
    end

    private def native_speech_preferred?
      mode = addon_mode
      mode == :disabled || (mode == :auto && controller_v3?)
    end

    private def addon_speech?
      addon = check && !native_speech_preferred?
      if @speech_uses_addon != addon
        RPC.invalidate_marks if @controller_index
        @controller_index = @controller_speech_deadline = @controller_stop_at = nil
        @index = @indid = nil
        @stopped = false
        @speech_uses_addon = addon
      end
      addon
    end

    def speaking?
      return addon_speaking? == true if addon_speech?
      controller_v3? && RPC.speaking?(@controller_pid) == true
    end

    # The controller or add-on can take a round trip to answer. Keep it off the input thread.
    def poll_speech_wait_status
      probe = @speech_probe ||= Thread.new do
        loop do
          active = speech_wait_status
          break active unless active
          sleep(0.05)
          break unless @speech_probe.equal?(Thread.current)
        end
      rescue StandardError => e
        Log.warning("NVDA speech status unavailable: #{e.message}") if defined?(Log)
        nil
      end
      probe.alive? || probe.value
    end

    def speech_wait_status
      return addon_speaking? if addon_speech?
      return unless controller_v3?
      @controller_mutex.synchronize do
        speaking = RPC.speaking?(@controller_pid)
        state = @controller_index
        if speaking == false
          now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          if state && state[:pending]
            return true unless state[:value].first.nil?
            state[:deadline] ||= now + SPEECH_START_GRACE
          elsif state && state[:followed]
            state[:between_utterances] = true
          end
          return true if state && state[:deadline] && now < state[:deadline]
          return true if @controller_speech_deadline && now < @controller_speech_deadline
        elsif speaking && state && (state[:pending] || state[:between_utterances])
          state[:deadline] = nil
        end
        @controller_speech_deadline = nil
        speaking
      end
    end

    private def addon_speaking?
      write({ "ac" => "isspeaking" })&.fetch("speaking", nil) if @addon_reports_speech
    end

    def check_addon_installation
      return unless @initialized && addon_enabled? && controller_running?
      unless check
        delay(1) { check || !addon_enabled? || !@initialized }
        return unless @initialized && addon_enabled? && controller_running?
      end

      installed = check
      return if installed && getversion == 46

      modern = controller_v3?
      path = EltenPath.join(File.dirname($path), "data", "elten.nvda-addon")
      available = File.file?(path)
      question = if !available
        p_("Loading", "The Elten add-on for NVDA is not available in this build. Install or update it manually to enable full NVDA integration.")
      elsif installed && !modern
        p_("Loading", "A new version of the Elten add-on for NVDA is available. The version you are using is no longer supported by this Elten release and may cause errors. Do you want to update it now?")
      elsif installed
        p_("Loading", "Your version of the Elten add-on for NVDA is no longer supported. Do you want to update it now?")
      elsif modern
        p_("Loading", "Do you want to install the Elten add-on for NVDA now?")
      else
        p_("Loading", "Elten has detected that you are using NVDA. To support some features of this screen reader, the Elten add-on for NVDA must be installed. Do you want to install it now?")
      end
      choices = available ? { no: _("No"), yes: _("Yes") } : { no: _("OK") }
      if modern
        details = p_("Loading", "Elten has detected that you are using NVDA. You need the add-on to read Elten on a braille display. It also keeps NVDA from repeating what Elten says as you type. To avoid this echo without the add-on, turn on NVDA's sleep mode in the Elten window or turn off NVDA's typing echo for characters and words.")
        question = "#{details}\n#{question}"
        choices[:disable] = p_("Loading", "Disable the add-on in Elten and do not ask again")
      end
      choice = select_action(choices, header: question, cancel: :no, flags: ListBox::Flags::AnyDir)
      return disable_addon if choice == :disable
      return unless choice == :yes && install_addon(path)

      destroy
      waiting do
        deadline = loop_update_time + 30
        delay(30) { !controller_running? }
        delay(1)
        delay(deadline - loop_update_time) { controller_running? }
        pipefile = EltenPath.join(Dirs.temp, "nvda.pipe")
        delay(deadline - loop_update_time) { !File.exist?(pipefile) }
        init
        delay(1)
      end
    end

    private def disable_addon
      writeconfig("Voice", "NVDAAddon", "disabled")
      load_settings
    rescue SystemCallError, IOError => error
      alert(p_("Settings", "Cannot save settings: %{error}") % {error: error.message})
    end

    def install_addon(path)
      !path.to_s.empty? && RPC.install_addon(path).zero?
    rescue StandardError
      false
    end

    def default?
      usable?
    end

    def voice_settings
      return [] unless controller_running?
      [[p_("Settings", "NVDA add-on"),
        [p_("Settings", "Disabled"), p_("Settings", "Automatic"), p_("Settings", "Always use")],
        "Voice", "NVDAAddon", %w[disabled auto always]]]
    end

    def voices
      [SpeechOutput::Voice.new(id: "NVDA", name: "NVDA", output: self)]
    end

    def braille_supported?
      true
    end

    def indexed_supported?
      addon_speech? || controller_v3?
    end

    def spelling_supported?
      indexed_supported?
    end

    def speak_text(text, method: 1, spelling: false, interrupt: true, pitch: 50)
      @speech_probe = nil
      if addon_speech?
        stop_addon_speech if interrupt
        addon_speak(text.to_s, spelling)
        return 0
      end

      modern = controller_v3?
      @controller_mutex.synchronize do
        prepare_controller_speech(interrupt && modern)
        state = @controller_index
        state[:followed] = true if state && state[:pending]
        status = if spelling && modern
          level = text.to_s.match?(/\A\p{L}\p{M}*\z/) ? 300 : 1000
          RPC.speak_ssml(spelling_ssml(text), symbol_level: level)
        else
          RPC.speak(text)
        end
        if modern && status.zero?
          @controller_speech_deadline = speech_start_deadline
        end
        status
      end
    rescue StandardError => error
      Log.warning("NVDA speech failed: #{error.message}")
      1
    end

    private def speech_start_deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + SPEECH_START_GRACE

    private def prepare_controller_speech(interrupt)
      @stopped = false
      @controller_index = @controller_speech_deadline = nil if interrupt
      if interrupt && (!@controller_stop_at || Process.clock_gettime(Process::CLOCK_MONOTONIC) - @controller_stop_at > SPEECH_START_GRACE)
        RPC.stop
      end
      @controller_stop_at = nil
    end

    def speak_sequence(seq)
      return speak_text(seq.text) unless indexed_supported?
      speak_indexed(seq.texts, seq.indexes, seq.id)
    end

    def speak_indexed(texts, indexes, id=nil)
      @speech_probe = nil
      if addon_speech?
        addon_speakindexed(texts, indexes, id)
        return 0
      end
      return 1 unless controller_v3?

      marks = indexes.dup
      ssml = +""
      [texts.size, marks.size].max.times do |i|
        unless marks[i].nil?
          ssml << " " if ssml.end_with?("/>")
          ssml << %(<mark name="#{i}"/>)
        end
        ssml << ssml_text(EltenLink.legacy_line_to_text(texts[i])) if i < texts.size
      end
      if ssml.end_with?("/>")
        terminal = marks.rindex { |mark| !mark.nil? }.to_s
      elsif !ssml.empty?
        terminal = "end"
        ssml << '<mark name="end"/>'
      end

      @controller_mutex.synchronize do
        prepare_controller_speech(true)
        return 0 if ssml.empty?

        state = { value: [nil, nil], pending: true, deadline: speech_start_deadline }
        @controller_index = state
        done = lambda do |_status|
          next unless state[:pending]
          state[:deadline] = state[:followed] ? speech_start_deadline : nil
          state[:pending] = false
        end
        status = RPC.speak_ssml("<speak>#{ssml}</speak>", on_done: done) do |name|
          position = Integer(name, 10, exception: false)
          if position&.between?(0, marks.size - 1) && !marks[position].nil?
            state[:value] = [marks[position], id]
          end
          done.call(0) if name == terminal
        end
        done.call(status) unless status.zero?
        status
      end
    rescue StandardError => error
      Log.warning("NVDA indexed speech failed: #{error.message}")
      1
    end

    private def spelling_ssml(text)
      ssml = +"<speak>"
      previous_symbol = false
      text.to_s.encode("UTF-8", invalid: :replace, undef: :replace).each_grapheme_cluster do |character|
        symbol = !character.match?(/\A[\p{L}\p{N}]/)
        escaped = ssml_text(character)
        if symbol
          ssml << '<break time="0ms"/>' if previous_symbol
          ssml << escaped
        else
          ssml << %(<say-as interpret-as="characters">#{escaped}</say-as>)
        end
        previous_symbol = symbol
      end
      ssml << "</speak>"
    end

    private def ssml_text(text)
      text.to_s.encode("UTF-8", invalid: :replace, undef: :replace)
        .gsub(/[\x00-\x08\x0b\x0c\x0e-\x1f\uFFFE\uFFFF]/, "\uFFFD")
        .gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
    end

    def index
      return addon_index if addon_speech?
      return [nil, nil] unless controller_v3?
      @controller_index&.fetch(:value) || [nil, nil]
    end
  end
end
