# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

# Run with Ruby 4 on Windows. The fake COM server exists only in this process.
require_relative "../src/eapi/speechoutput"
require_relative "../src/eapi/speech"
require_relative "../src/eapi/keyboard"
require_relative "../src/eltenlink/__eltenlink"
require_relative "../src/ui/input"
require_relative "../src/ui/form"
require_relative "../src/ui/controls/form_field"
require_relative "../src/ui/controls/edit_box"

module Configuration
  def self.keyboardscheme = :default

  class << self
    attr_accessor :enablebraille, :voice
  end
end

class Sapi < SpeechOutput
  def self.voices
    [Voice.new(id: "SAPI test", name: "SAPI test", output: self)]
  end
end

require_relative "../src/platforms/windows/eapi/jaws"
require_relative "../src/platforms/windows/eapi/jawsbraille"

module Programs
  def self.emit_event(*) = nil
end

module EltenWindow
  class << self
    attr_accessor :bounds, :events
    attr_reader :document

    def keyboard_active? = true
    def activation_input_blocked? = false
    def keyboard_flags_driven? = false
    def keyboard_event_driven? = true
    def keyboard_pressed_implies_held? = false
    def consume_keyboard_snapshot = ["\0" * 256, @events]

    def braille_view(label, text, selection)
      @document = [label, text] if text
      @bounds = selection.sort if selection
      @bounds
    end

    def close_braille_view
      @document = @bounds = nil
    end
  end
end

def assert_equal(expected, actual)
  raise "Expected #{expected.inspect}, got #{actual.inspect}" unless expected == actual
end

class FakeMeter
  attr_accessor :sound

  def sound?(starting: false)
    @sound
  end

  def close
  end
end

class FakeJaws
  attr_accessor :session, :meter, :reject_script
  attr_reader :events, :resume

  def initialize(api)
    @events = Queue.new
    @resume = Queue.new
    @api = api
    pointer = Fiddle::TYPE_VOIDP
    hresult = Fiddle::TYPE_LONG
    @methods = Array.new(13)
    @methods[2] = callback(hresult, [pointer]) do
      record(:release)
      0
    end
    @methods[8] = callback(hresult, [pointer, pointer, Fiddle::TYPE_SHORT, pointer]) do |_self, bstr, flush, result|
      text = read_bstr(bstr)
      record(:speak, text, flush)
      @resume.pop if text == "Slow"
      Fiddle::Pointer.new(result.to_i)[0, 2] = [-1].pack("s<")
      text == "Fail" ? -2_147_467_259 : 0
    end
    @methods[9] = callback(hresult, [pointer]) do
      record(:stop)
      0
    end
    @methods[12] = callback(hresult, [pointer, pointer, pointer]) do |_self, bstr, result|
      record(:function, read_bstr(bstr))
      Fiddle::Pointer.new(result.to_i)[0, 2] = [@reject_script ? 0 : -1].pack("s<")
      0
    end
    @vtable_bytes = @methods.map { |method| method ? method.to_i : 0 }.pack("J*")
    @vtable = Fiddle::Pointer[@vtable_bytes]
    @object_bytes = [@vtable.to_i].pack("J")
    @object = Fiddle::Pointer[@object_bytes]
  end

  def install
    fake = self
    @api.define_singleton_method(:session) { fake.session }
    @api.define_singleton_method(:CoInitializeEx) do |reserved, mode|
      assert_equal([nil, 2], [reserved, mode])
      fake.record(:initialize)
      0
    end
    @api.define_singleton_method(:CoCreateInstance) do |clsid, outer, context, iid, result|
      assert_equal(["e5b1e5ccedb2d545b09f8ec54b75abf4", nil, 1, "b4ed3d12f62c9c42a2abcc809e5516ce"],
        [clsid.unpack1("H*"), outer, context, iid.unpack1("H*")])
      fake.record(:connect)
      result.replace([fake.address].pack("J"))
      0
    end
    @api.define_singleton_method(:CoUninitialize) { fake.record(:uninitialize) }
    @api.define_singleton_method(:meter) do |jaws_pid|
      assert_equal(fake.session.last, jaws_pid)
      fake.meter
    end
  end

  def address
    @object.to_i
  end

  def read_bstr(bstr)
    bytes = Fiddle::Pointer.new(bstr.to_i - 4)[0, 4].unpack1("V")
    Fiddle::Pointer.new(bstr.to_i)[0, bytes].force_encoding("UTF-16LE").encode("UTF-8")
  end

  def callback(result, arguments, &block)
    Fiddle::Closure::BlockCaller.new(result, arguments, @api::ABI, &block)
  end

  def record(*event)
    @events << [Thread.current, *event]
  end
end

fake = FakeJaws.new(JAWS.const_get(:FSAPI, false))
fake.install
expect = lambda do |*expected|
  item = fake.events.pop(timeout: 3)
  raise "Timed out waiting for #{expected.inspect}" unless item

  thread, *event = item
  raise "COM was called on the main thread" if thread == Thread.main
  assert_equal(expected, event)
  thread
end

begin
  assert_equal([], JAWS.voices)
  assert_equal(1, JAWS.speak_text("Unavailable"))
  assert_equal(true, fake.events.empty?)

  fake.session = [100, 1]
  assert_equal("JAWS", JAWS.voices.first.voiceid)
  assert_equal(Sapi, SpeechOutput.current_output)
  field = EltenAPI::Controls::EditBox.new
  password = EltenAPI::Controls::EditBox.new(type: EltenAPI::Controls::EditBox::Flags::Password)
  $activecontrols = [field]
  assert_equal(0, JAWS.reading_gesture(0x28))
  Configuration.voice = "JAWS"
  assert_equal(JAWS, SpeechOutput.current_output)
  assert_equal(false, JAWS.indexed_supported?)
  assert_equal(nil, JAWS.speech_wait_status)

  assert_equal(0, JAWS.reading_gesture(0x25))
  assert_equal(1, JAWS.reading_gesture(0x28))
  $activecontrols = [password]
  assert_equal(nil, JAWS.take_reading_gesture)
  [0x26, 0x28].each { |key| assert_equal(0, JAWS.reading_gesture(key)) }
  $activecontrols = [field]
  [0x26, 0x28].each do |key|
    assert_equal(1, JAWS.reading_gesture(key))
    assert_equal(key, JAWS.take_reading_gesture)
    assert_equal(nil, JAWS.take_reading_gesture)
  end
  assert_equal(1, JAWS.reading_gesture(0x26))
  $activecontrols = [EltenAPI::Controls::EditBox.new]
  assert_equal(nil, JAWS.take_reading_gesture)

  assert_equal(0, JAWS.speak_text("Slow"))
  worker = expect.call(:initialize)
  assert_equal(worker, expect.call(:connect))
  assert_equal(worker, expect.call(:speak, "Slow", -1))
  unicode = "Zażółć gęślą jaźń 🎯"
  assert_equal(0, JAWS.speak_text(unicode, interrupt: false))
  unicode.replace("Changed after submission")
  assert_equal(0, JAWS.speak_text("Following", interrupt: false))
  fake.resume << true
  assert_equal(worker, expect.call(:speak, "Zażółć gęślą jaźń 🎯", 0))
  expect.call(:speak, "Following", 0)

  events = []
  speech = Object.new.extend(EltenAPI::Speech).extend(EltenAPI::UI)
  tail = EltenAPI::Speech::SpeechCommands::CustomCommand.new { events << :tail }
  sequence = EltenAPI::Speech::SpeechSequence.new("Plain sequence", tail)
  assert_equal(true, sequence.indexed?)
  speech.send(:speak, sequence)
  expect.call(:speak, "Plain sequence", -1)
  speech.send(:update_speech_sequence)
  assert_equal([], events)

  JAWS.speak_text("Slow")
  expect.call(:speak, "Slow", -1)
  JAWS.speak_text("Discard before interrupt", interrupt: false)
  JAWS.speak_text("Interrupt")
  JAWS.speak_text("After interrupt", interrupt: false)
  fake.resume << true
  expect.call(:speak, "Interrupt", -1)
  expect.call(:speak, "After interrupt", 0)

  JAWS.speak_text("Slow")
  expect.call(:speak, "Slow", -1)
  JAWS.speak_text("Discard before stop", interrupt: false)
  JAWS.stop
  fake.reject_script = true
  JAWS.speak_text("After stop", interrupt: false)
  fake.resume << true
  expect.call(:function, "StopSpeech()")
  expect.call(:stop)
  fake.reject_script = false
  expect.call(:speak, "After stop", 0)

  JAWS.speak_text("Fail")
  expect.call(:speak, "Fail", -1)
  assert_equal(worker, expect.call(:release))
  assert_equal(worker, expect.call(:uninitialize))
  assert_equal(false, JAWS.available?)
  assert_equal(Sapi, SpeechOutput.current_output)
  assert_equal(1, JAWS.speak_text("Backoff"))

  fake.session = [101, 2]
  assert_equal(JAWS, SpeechOutput.current_output)
  JAWS.speak_text("Reconnected")
  expect.call(:initialize)
  expect.call(:connect)
  expect.call(:speak, "Reconnected", -1)

  meter = fake.meter = FakeMeter.new
  fake.session = [102, 3]
  JAWS.speak_text("Tracked")
  expect.call(:release)
  expect.call(:uninitialize)
  expect.call(:initialize)
  expect.call(:connect)
  expect.call(:speak, "Tracked", -1)
  wait_for = lambda do |what, &condition|
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
    until condition.call
      raise "Timed out waiting for #{what}" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      speech.send(:update_speech_sequence)
      sleep(0.01)
    end
  end
  assert_equal(true, JAWS.indexed_supported?)
  assert_equal(true, JAWS.speech_wait_status)
  meter.sound = true
  sleep(0.1)
  assert_equal(true, JAWS.speech_wait_status)
  meter.sound = false
  wait_for.call("tracked speech to end") { JAWS.speech_wait_status == false }

  events.clear
  middle = EltenAPI::Speech::SpeechCommands::CustomCommand.new { events << :middle }
  tail = EltenAPI::Speech::SpeechCommands::CustomCommand.new { events << :tail }
  meter.sound = true
  speech.send(:speak, EltenAPI::Speech::SpeechSequence.new("Shift", middle, "Never", tail))
  expect.call(:speak, "Shift", -1)
  JAWS.speak_text("Also discarded", interrupt: false)
  sleep(0.1)
  EltenWindow.events = [[0x10, true], [0x10, false]]
  speech.send(:key_update)
  meter.sound = false
  sleep(0.3)
  speech.send(:update_speech_sequence)
  assert_equal(true, EltenAPI::KeyboardState.first_pressed?(0x10))
  assert_equal(nil, speech.send(:current_speechsequence))
  assert_equal([nil, nil], JAWS.index)
  assert_equal(false, JAWS.speaking?)
  assert_equal(true, fake.events.empty?)
  assert_equal([], events)

  speech.send(:speak, EltenAPI::Speech::SpeechSequence.new("Slow", middle, "Never"))
  expect.call(:speak, "Slow", -1)
  assert_equal(true, JAWS.interrupt)
  fake.resume << true
  sleep(0.1)
  assert_equal([nil, nil], JAWS.index)
  assert_equal(true, fake.events.empty?)

  sequence = EltenAPI::Speech::SpeechSequence.new("One", middle, "Two", tail)
  meter.sound = true
  speech.send(:speak, sequence)
  expect.call(:speak, "One", -1)
  speech.send(:update_speech_sequence)
  sleep(0.5)
  assert_equal(true, fake.events.empty?)
  assert_equal([], events)
  meter.sound = false
  expect.call(:speak, "Two", 0)
  wait_for.call("the middle command") { events == [:middle] }
  meter.sound = true
  sleep(0.1)
  meter.sound = false
  wait_for.call("the tail command") { events == [:middle, :tail] }
  assert_equal(false, JAWS.speech_wait_status)

  events.clear
  meter.sound = false
  speech.send(:speak, EltenAPI::Speech::SpeechSequence.new("Joined ", "without pause", tail))
  expect.call(:speak, "Joined without pause", -1)
  wait_for.call("the joined tail") { events == [:tail] }

  events.clear
  meter.sound = true
  joined = EltenAPI::Speech::SpeechSequence.new("Read ", "this ", "together")
  speech.send(:speak, joined)
  expect.call(:speak, "Read this together", -1)
  wait_for.call("the first joined index") { JAWS.index == [1, joined.id] }
  sleep(0.1)
  meter.sound = false
  wait_for.call("the final joined index") { joined.finished? }
  assert_equal([3, joined.id], JAWS.index)

  meter.sound = true
  speech.send(:speak, EltenAPI::Speech::SpeechSequence.new("First", middle, "Second", tail))
  expect.call(:speak, "First", -1)
  JAWS.speak_text("Queued", interrupt: false)
  sleep(0.1)
  assert_equal(true, fake.events.empty?)
  meter.sound = false
  expect.call(:speak, "Second", 0)
  meter.sound = true
  sleep(0.1)
  meter.sound = false
  expect.call(:speak, "Queued", 0)
  wait_for.call("queued speech after the sequence") { events == [:middle, :tail] }

  meter.sound = true
  speech.send(:speak, EltenAPI::Speech::SpeechSequence.new("Stopped", middle, "Never"))
  expect.call(:speak, "Stopped", -1)
  JAWS.stop
  expect.call(:function, "StopSpeech()")
  meter.sound = false
  sleep(0.6)
  assert_equal(true, fake.events.empty?)
  assert_equal([nil, nil], JAWS.index)
  assert_equal(false, JAWS.speech_wait_status)

  events.clear
  speech.send(:speak, EltenAPI::Speech::SpeechSequence.new("Slow", middle, "Never"))
  expect.call(:speak, "Slow", -1)
  JAWS.stop
  fake.resume << true
  expect.call(:function, "StopSpeech()")
  speech.send(:update_speech_sequence)
  assert_equal([nil, nil], JAWS.index)
  assert_equal([], events)

  meter.sound = true
  speech.send(:speak, EltenAPI::Speech::SpeechSequence.new("Start", middle, "Continue ", tail, "reading"))
  expect.call(:speak, "Start", -1)
  sleep(0.1)
  meter.sound = nil
  expect.call(:speak, "Continue reading", 0)
  speech.send(:update_speech_sequence)
  assert_equal([], events)
  assert_equal(false, JAWS.indexed_supported?)
  assert_equal(nil, JAWS.speech_wait_status)
  Configuration.enablebraille = true
  assert_equal(JAWS, speech.send(:braille_output))
  document = EltenAPI::Controls::EditBox.new("Reading", type: 3, text: "Zażółć 🙂\nDrugi wiersz\n" + "x" * 70_000)
  document.index = document.check = document.text_len
  assert_equal(true, document.update_braille(true))
  assert_equal(["Reading", document.text], EltenWindow.document)
  assert_equal([document.text_len + 3] * 2, EltenWindow.bounds)
  EltenWindow.bounds = [11, 16]
  assert_equal(true, document.update_braille)
  assert_equal([9, 14], [document.index, document.check])
  assert_equal(true, fake.events.empty?)
  JAWS.braille_alert("Notice", timeout: 0)
  assert_equal(["Reading", document.text], EltenWindow.document)
  assert_equal([11, 16], EltenWindow.bounds)

  lf_document = EltenAPI::Controls::EditBox.new("Reading", type: 3, text: "a\nbc")
  def lf_document.text = text_range_exclusive(0, text_len)
  assert_equal(true, lf_document.update_braille(true))
  EltenWindow.bounds = [3, 3]
  assert_equal(true, lf_document.update_braille)
  assert_equal([2, 2], [lf_document.index, lf_document.check])
  assert_equal(["Reading", "a\r\nbc"], EltenWindow.document)

  password.set_text("Masked")
  assert_equal(false, password.update_braille(true))
  password.read_text
  assert_equal(nil, EltenWindow.document)
  JAWS.braille("Item")
  document.blur
  assert_equal(["", "Item"], EltenWindow.document)
  Configuration.enablebraille = false
  JAWS.update_braille_timeout
  assert_equal(nil, EltenWindow.document)
  Configuration.voice = "SAPI test"
  Configuration.enablebraille = true
  assert_equal(nil, speech.send(:braille_output))
  assert_equal(false, document.update_braille(true))
  Configuration.voice = "JAWS"
  Configuration.enablebraille = false
  assert_equal(true, fake.events.empty?)

  JAWS.speak_text("Recover")
  expect.call(:speak, "Recover", -1)
  meter.sound = true
  wait_for.call("the audio session to return") { JAWS.indexed_supported? }
  meter.sound = false
  wait_for.call("the recovered speech to end") { JAWS.speech_wait_status == false }

  JAWS.deactivate
  expect.call(:release)
  expect.call(:uninitialize)
  assert_equal(worker, worker.join(7))
  assert_equal(true, fake.events.empty?)
  puts "JAWS mock passed (reading gestures, braille, Shift, Ctrl, queue, fallback, cleanup, untracked and tracked indexes)."
ensure
  fake.resume << true
  JAWS.deactivate
end
