# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

# Run in a separate Ruby 4 process with the project's http-2 gem.
# No GUI, global hotkeys, audio output, credentials or external connections.
require "timeout"
require "socket"
# --probe [checkout] prints measurements on either revision using this same file.
probe = ARGV.first == "--probe"
abort "Usage: ruby #{$0} [--probe [checkout]]" unless ARGV.empty? || (probe && ARGV.size <= 2)
root = File.expand_path(ARGV[1] || File.join(__dir__, ".."))
%w[eapi/tasks eapi/http eltenlink/error eltenlink/client eltenlink/messages].each do |file|
  require File.join(root, "src", file)
end
# --probe also measures checkouts from before the Linux port.
service = File.join(root, "src/eapi/invisibleinterface/service.rb")
service = File.join(root, "src/platforms/windows/invisibleinterface/service.rb") if probe && !File.file?(service)
require service

II = EltenAPI::InvisibleInterface
HTTP = EltenAPI::HTTPClient
EVENTS = Queue.new
ERRORS = Queue.new
JOBS = II::HotkeyJobQueue.new

module EltenAPI::Configuration
  def self.iienabled = true
  def self.iireadmessagesubjects = false
  def self.soundthemeactivation = false
  def self.disablehttp2 = false
end

module Log
  def self.debug(msg); end
  def self.warning(msg); end
  def self.error(msg) = ERRORS << msg
end

def HTTP.readurl_sync(*) = raise("unexpected network")
def HTTP.encrypted_transport? = false
def II.logged_in? = true
def II.elten_link = EltenLink::Client.new
def II.session_name = "test"
def II.play_sound(key) = EVENTS << key
def II.speak(text) = EVENTS << [:speak, text]
def II.quick_audio_stop; end
def II.p_(domain, text) = text
def II._(text) = text

module EltenAPI::InvisibleInterface::NativeDialogs
  def self.open_message(**options)
    if options[:title].start_with?("Failed")
      EVENTS << :failed_dialog
      return
    end
    yield :submit, { recipient: "peer", subject: "test", text: "test" }
  end

  def self.close_all; end
end

II.send(:ensure_state)
II.instance_variable_set(:@jobs, JOBS)
II.instance_variable_set(:@cards, ["messages", "feed"])
II.instance_variable_set(:@category, "messages")

def apply(job) = II.send(:handle_job, job)
def key(vk) = apply([:hotkey, vk])
def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
def check(test, msg) = (raise "FAIL #{msg}" unless test)

def drain(queue)
  result = []
  result << queue.pop until queue.empty?
  result
end

def reset_scenario
  II.session_changed
  II.instance_variable_set(:@message_id, 1)
  II.instance_variable_set(:@message_lasttext, "cached")
  drain(EVENTS)
  drain(ERRORS)
end

# In-memory HTTP/2 peer. No requests leave the process.
class Peer
  attr_reader :counts

  def initialize
    @counts = Hash.new(0)
    @outbound = Queue.new
    @inbound = Queue.new
    @requests = Queue.new
    @client = HTTP.const_get(:Connection).new
    @server = HTTP2::Server.new
    @client.on(:frame) { |bytes| @outbound << bytes.dup }
    @server.on(:frame) { |bytes| @inbound << bytes.dup }
    @server.on(:stream) do |stream|
      stream.on(:headers) do |headers|
        h = headers.to_h
        @counts[h[":method"]] += 1
        @requests << [stream, h]
      end
    end
    socket = Object.new
    def socket.closed? = false
    HTTP.instance_variable_set(:@http, @client)
    HTTP.instance_variable_set(:@ssl, socket)
    HTTP.instance_variable_set(:@connection_generation, 1)
    HTTP.instance_variable_set(:@reader_thread, Thread.current)
    HTTP.instance_variable_set(:@last_activity, now)
  end

  def respond(stream, data, deliver: true)
    stream.headers({":status" => "200", "content-type" => "application/json"}, end_stream: false)
    stream.data(JSON.generate({"success" => true, "data" => data}), end_stream: true)
    receive if deliver
  end

  def receive
    HTTP.send(:http_mutex).synchronize do
      @client << @inbound.pop until @inbound.empty?
    end
  end

  def next_request(method, path)
    while @requests.empty?
      @server << @outbound.pop
      receive
    end
    stream, h = @requests.pop
    check(h[":method"] == method && h[":path"] == path, "expected #{method} #{path} got #{h[":method"]} #{h[":path"]}")
    stream
  end

  def read(id = 1, direction = "next")
    next_request("GET", "/api/v1/messages/quick-read/#{id}/#{direction}")
  end

  def sent
    next_request("POST", "/api/v1/messages")
  end

  # Process actual replies and worker jobs until the user gets a spoken result.
  # Neither revision's internal pending flags are used to decide the outcome.
  def finish_navigation(await_submit: false)
    events = []
    until !await_submit && events.any? { |event| event.is_a?(Array) && event.first == :speak }
      @server << @outbound.pop until @outbound.empty?
      receive
      yield(*@requests.pop) until @requests.empty?
      job = begin
        JOBS.pop(true)
      rescue ThreadError
        nil
      end
      if job
        apply(job)
        await_submit = false if job.first == :message_submit_result
      else
        Thread.pass
      end
      events.concat(drain(EVENTS))
    end
    events
  end

  def outstanding
    @server << @outbound.pop until @outbound.empty?
    @requests.size
  end

  def idle?
    @server << @outbound.pop until @outbound.empty?
    receive
    @requests.empty? && HTTP.instance_variable_get(:@pending_requests).empty? && II.instance_variable_get(:@message_request).nil?
  end
end

def row(id)
  {"found" => true, "id" => id, "sender" => "peer", "receiver" => "test", "message" => "item-#{id}", "subject" => "subject", "read" => true}
end

def item(id)
  II.instance_variable_get(:@message_id) == id
end

def process_result(type = :message_result)
  job = JOBS.pop
  check(job[0] == type, "expected #{type}, got #{job[0]}")
  apply(job)
end

# Hold a fake connect open for the send. An expired read must not open another
# connection when the send releases the connection mutex.
ATTEMPTS = Queue.new
CONNECT_GATE = Queue.new
REQUEST_THREADS = Queue.new
class << HTTP
  alias original_request ejrequest
  def ejrequest(*args, **kwargs, &block)
    thread = original_request(*args, **kwargs, &block)
    REQUEST_THREADS << [Thread.current, thread]
    thread
  end

  def connect_socket(*)
    ATTEMPTS << Thread.current
    CONNECT_GATE.pop unless @attempted
    @attempted = true
    raise IOError, "simulated outage"
  end
end

reset_scenario
expired_connects = send_connects = elapsed = nil
Timeout.timeout(14) do
  key(82)
  apply(JOBS.pop)
  _, sender = REQUEST_THREADS.pop
  check(ATTEMPTS.pop == sender, "send first")
  started = now
  key(0x26)
  owner, reader = REQUEST_THREADS.pop
  process = JOBS.pop
  elapsed = now - started
  check(process[0] == :message_result && process[3].code == "timeout", "read deadline")
  apply(process)
  owner.join
  CONNECT_GATE << true
  [sender, reader].each(&:join)
  attempts = drain(ATTEMPTS)
  expired_connects = attempts.count(reader)
  send_connects = 1 + attempts.count(sender)
  process_result(:message_submit_result)
end

if probe
  puts JSON.generate(ruby: RUBY_VERSION, http2: HTTP2::VERSION, scenario: "reply_offline",
                     expired_connects: expired_connects, send_connects: send_connects,
                     elapsed_s: elapsed.round(3))
  reset_scenario
  Timeout.timeout(16) do
    peer = Peer.new
    II.instance_variable_set(:@message_id, 0)
    started = now
    key(0x26)
    peer.next_request("GET", "/api/v1/messages/quick-read/last-id")
    process_result
    elapsed = now - started
    REQUEST_THREADS.pop.first.join
    puts JSON.generate(scenario: "initial_outage", reads: 1 + peer.outstanding,
                       elapsed_s: elapsed.round(3))
    HTTP.send(:fail_pending_requests_for_generation, 1)
  end

  Timeout.timeout(15) do
    # Only the first stream is stalled. Other streams can still answer.
    # Do not let the first read finish before the one-second observation ends.
    reset_scenario
    peer = Peer.new
    II.instance_variable_set(:@message_id, 20)
    key(0x26)
    stalled = peer.read(20)
    started = now
    key(0x28)
    begin
      events = Timeout.timeout(1) do
        peer.finish_navigation do |stream, headers|
          check(headers[":path"] == "/api/v1/messages/quick-read/20/previous", "unexpected reversal")
          peer.respond(stream, row(19))
        end
      end
      elapsed_ms = ((now - started) * 1000).round(1)
      moved = item(19) && events.include?([:speak, "peer: item-19"])
    rescue Timeout::Error
      moved = false
      elapsed_ms = nil
      peer.respond(stalled, row(21))
      process_result
    end
    puts JSON.generate(scenario: "reverse_stalled", within_1s: moved, elapsed_ms: elapsed_ms)

    2.times do |index|
      correct = 0
      sends = 0
      reads = 0
      stale = 0
      20.times do
        reset_scenario
        peer = Peer.new
        key(82)
        apply(JOBS.pop)
        post = peer.sent
        key(0x26)
        up = peer.read
        # The first GET is evaluated before the POST has committed in the race case.
        peer.respond(up, index.zero? ? row(2) : {"found" => false})
        peer.respond(post, {})
        events = peer.finish_navigation(await_submit: true) do |stream, headers|
          check(headers[":method"] == "GET" && headers[":path"] == "/api/v1/messages/quick-read/1/next", "unexpected extra request")
          peer.respond(stream, row(2))
        end
        check(peer.outstanding.zero?, "unexpected extra request after speech")
        sends += peer.counts["POST"]
        reads += peer.counts["GET"]
        stale += 1 if events.include?([:speak, "cached"])
        correct += 1 if events.include?([:speak, "peer: item-2"]) && item(2)
      end
      puts JSON.generate(scenario: index.zero? ? "reply_normal" : "reply_empty_first",
                         runs: 20, sends: sends, reads: reads, current: correct, stale: stale)
    end

    old = 0
    correct = 0
    50.times do
      reset_scenario
      peer = Peer.new
      II.instance_variable_set(:@message_id, 20)
      key(0x26)
      first = peer.read(20)
      peer.respond(first, row(21), deliver: false)
      key(0x28)
      peer.receive
      events = peer.finish_navigation do |stream, headers|
        check(headers[":path"] == "/api/v1/messages/quick-read/20/previous", "unexpected reversal")
        peer.respond(stream, row(19))
      end
      old += 1 if events.include?([:speak, "peer: item-21"])
      correct += 1 if item(19) && events.include?([:speak, "peer: item-19"])
    end
    puts JSON.generate(scenario: "reverse_while_waiting", runs: 50, current: correct, stale: old)

    reset_scenario
    peer = Peer.new
    key(0x26)
    up = peer.read
    10000.times { key(0x26) }
    events = drain(EVENTS)
    peer.respond(up, row(2))
    process_result
    puts JSON.generate(scenario: "repeated_actions", repeats: 10000, border: events.count("border"),
                       current: item(2), extra_reads: peer.outstanding)
  end
  exit
end

check(expired_connects == 0 && send_connects == 2, "only send can retry after read deadline")
puts "Expired Next does not reconnect behind a stalled send or cancel its retry"
class << HTTP
  alias ejrequest original_request
  remove_method :original_request
end

reset_scenario
Timeout.timeout(14) do
  peer = Peer.new
  II.instance_variable_set(:@message_id, 0)
  t = now
  key(0x26)
  peer.next_request("GET", "/api/v1/messages/quick-read/last-id")
  process_result
  duration = now - t
  check(duration < 8 && item(0) && drain(EVENTS) == ["border"], "failed last-id led to extra read")
  Thread.pass until HTTP.instance_variable_get(:@pending_requests).empty?
  check(peer.idle?, "unnecessary follow-up after last-id timeout")
  puts "Initial navigation expires once in #{duration.round(2)} s"
  key(0x26)
  last = peer.next_request("GET", "/api/v1/messages/quick-read/last-id")
  peer.respond(last, {"id" => 9})
  up = peer.read(9)
  peer.respond(up, row(10))
  process_result
  check(item(10) && peer.idle?, "recovery after timeout")
  puts "Next works on the same connection after a timed-out stream"
end

reset_scenario
Timeout.timeout(8) do
  peer = Peer.new
  key(82)
  apply(JOBS.pop)
  post = peer.sent
  key(0x26)
  up = peer.read
  10000.times { key(0x26) }
  key(0x20)
  check(drain(EVENTS) == ["signal", "messages_update", [:speak, "cached"]], "busy shortcut responses")
  peer.respond(post, {})
  process_result(:message_submit_result)
  peer.respond(up, row(2))
  process_result
  check(item(2) && peer.idle?, "single move after repeats")
  puts "Concurrent send + 10,000 repeated Up inputs: one POST, one read and one move"
  check(drain(EVENTS) == ["listbox_focus", [:speak, "peer: item-2"]], "single response")
end

reset_scenario
Timeout.timeout(8) do
  peer = Peer.new
  key(0x26)
  up = peer.read
  peer.respond(up, row(7), deliver:false)
  key(0x27)
  process_result
  peer.receive
  check(item(1) && drain(EVENTS) == [[:speak, "Feed"]] && peer.idle?, "switch category before response")
  key(0x25)
  drain(EVENTS)
  key(0x26)
  up = peer.read
  peer.respond(up, row(8), deliver:false)
  key(0x08)
  process_result
  peer.receive
  check(item(1) && EVENTS.empty? && peer.idle?, "stop with pending read")
  key(0x26)
  up = peer.read
  peer.respond(up, row(9), deliver:false)
  II.session_changed
  process_result
  peer.receive
  check(item(0) && EVENTS.empty? && peer.idle?, "old session data")
  puts "No late results after category switch, stop or session change"
  key(0x28)
  last = peer.next_request("GET", "/api/v1/messages/quick-read/last-id")
  peer.respond(last, {"id" => 5})
  prev = peer.read(5, "previous")
  peer.respond(prev, row(4))
  process_result
  check(item(4) && peer.idle?, "first navigation")
  drain(EVENTS)
  key(0x21)
  page = peer.next_request("GET", "/api/v1/messages/quick-read/4/next?skip_subject=subject&skip_user=peer")
  peer.respond(page, {"found" => false})
  process_result
  check(drain(EVENTS) == ["border", [:speak, "peer: item-4"]] && peer.idle?, "legitimate end of list")
  puts "Initial last-id navigation, skip subject and normal end of list preserved"
end

reset_scenario
Timeout.timeout(6) do
  peer = Peer.new
  key(0x26)
  up = peer.read
  200.times { key(0x26) }
  HTTP.send(:fail_pending_requests_for_generation, 1)
  process_result
  up2 = peer.read
  peer.respond(up2, row(3))
  process_result
  check(item(3) && peer.idle? && drain(EVENTS) == ["listbox_focus", [:speak, "peer: item-3"]], "retry after network error")
  key(0x26)
  peer.read(3)
  HTTP.send(:fail_pending_requests_for_generation, 1)
  process_result
  check(item(3) && peer.idle? && drain(EVENTS) == ["border"], "no retry without repeat")
  puts "One retry after 200 repeated inputs and a transient failure, none without input"
end

reset_scenario
Timeout.timeout(8) do
  peer = Peer.new
  II.instance_variable_set(:@message_id, 20)
  times = []
  50.times do |i|
    id = 20 + i % 2
    from = i.even? ? 0x28 : 0x26
    to = i.even? ? 0x26 : 0x28
    key(from)
    first = peer.read(id, i.even? ? "previous" : "next")
    peer.respond(first, row(99), deliver:false)
    t = now
    key(to)
    10.times { key(from); key(to) }
    process_result
    second = peer.read(id, i.even? ? "next" : "previous")
    times << (now - t) * 1000
    check(item(id) && EVENTS.empty?, "late frames changed cursor or speech")
    target = 41 - id
    peer.respond(second, row(target))
    process_result
    check(item(target) && peer.idle?, "direction reversal #{i}")
    check(drain(EVENTS) == ["listbox_focus", [:speak, "peer: item-#{target}"]], "current result only")
  end
  puts "50 reversals with delayed frames. Replacement request median #{times.sort[25].round(1)} ms, max #{times.max.round(1)} ms"
end

reset_scenario
Timeout.timeout(8) do
  peer = Peer.new
  10.times do |i|
    key(82)
    apply(JOBS.pop)
    post = peer.sent
    key(0x26)
    up = peer.read(i + 1)
    peer.respond(up, {"found" => false}) if i.even?
    peer.respond(post, {})
    process_result(:message_submit_result)
    peer.respond(up, {"found" => false}) if i.odd?
    retry_read = peer.read(i + 1)
    peer.respond(retry_read, row(i + 2))
    process_result
    check(item(i + 2) && peer.idle?, "expected single recheck")
    check(drain(EVENTS) == ["signal", "messages_update", "listbox_focus", [:speak, "peer: item-#{i + 2}"]], "stale announcement #{i}")
  end
  puts "10 simultaneous sends/empty reads in both response orders: one POST each, one recheck without stale speech"
  key(82)
  apply(JOBS.pop)
  post = peer.sent
  key(0x26)
  up = peer.read(11)
  peer.respond(up, {"found" => false})
  key(0x28)
  process_result
  down = peer.read(11, "previous")
  peer.respond(down, row(10))
  process_result
  check(item(10), "change direction during POST")
  peer.respond(post, {})
  process_result(:message_submit_result)
  check(peer.idle? && item(10), "post completion moved cursor on its own")
  puts "Down replaces empty Next while POST is in flight. Late send completion does not move cursor"
  drain(EVENTS)
  key(82)
  apply(JOBS.pop)
  post = peer.sent
  key(0x26)
  up = peer.read(10)
  peer.respond(up, {"found" => false})
  # A lost confirmation now triggers a single retry of the same submission.
  HTTP.send(:fail_pending_requests_for_generation, 1)
  peer.sent
  HTTP.send(:fail_pending_requests_for_generation, 1)
  process_result(:message_submit_result)
  process_result
  check(peer.idle? && item(10) && drain(EVENTS) == ["signal", "messages_update", :failed_dialog, "signal"], "failed send recovery")
  puts "Failed submission opens original retry dialog once without a new read"
end

reset_scenario
Timeout.timeout(8) do
  peer = Peer.new
  key(0x26)
  up = peer.read
  HTTP.send(:http_mutex).synchronize do
    key(0x28)
    process_result
    key(0x20)
    check(drain(EVENTS) == [[:speak, "cached"]], "blocked HTTP cancelled on worker")
  end
  down = peer.read(1, "previous")
  peer.respond(down, row(5))
  process_result
  check(peer.idle? && item(5), "replacement after stalled HTTP writer")
  puts "Cancellation while HTTP writer holds its lock leaves Space responsive"
end

reset_scenario
Timeout.timeout(10) do
  peer = Peer.new
  worker = Thread.new { II.send(:worker_loop, JOBS) }
  begin
    40.times do |i|
      JOBS << [:hotkey, 82]
      post = peer.sent
      JOBS << [:hotkey, 0x26]
      up = peer.read(i + 1)
      if i.even?
        peer.respond(up, {"found" => false})
        peer.respond(post, {})
        up = peer.read(i + 1)
      else
        peer.respond(post, {})
      end
      peer.respond(up, row(i + 2))
      check(4.times.map { EVENTS.pop }==["signal", "messages_update", "listbox_focus", [:speak, "peer: item-#{i + 2}"]], "worker output #{i}")
    end
    check(peer.idle? && item(41) && ERRORS.empty?, "worker did not return to idle")
    puts "40 cycles of Reply, Enter and Up through the real worker and hotkey queue"
  ensure
    JOBS.close
    worker.join(1)
  end
end
