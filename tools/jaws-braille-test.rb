# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

# Run with Ruby 4 on Windows. The native edit control is simulated.
require "fiddle/import"
require_relative "../src/eapi/speechoutput"
require_relative "../src/eapi/speech"
require_relative "../src/eltenlink/__eltenlink"
require_relative "../src/ui/form"
require_relative "../src/ui/controls/form_field"
require_relative "../src/ui/controls/edit_box"

module Configuration
  class << self
    attr_accessor :enablebraille, :voice
  end
end

driver = File.join(__dir__, "../src/platforms/windows/eapi/jaws.rb")
unless File.file?(driver)
  require_relative "../src/platforms/windows/eapi/jawsbraille"
  raise "Braille unexpectedly defined JAWS" if defined?(JAWS)

  puts "JAWS braille adapter stays inactive without the speech driver."
  exit
end

require_relative "../src/platforms/windows/eapi/jaws"
JAWS.const_get(:FSAPI, false).define_singleton_method(:session) { [100, 1] }
require_relative "../src/platforms/windows/eapi/jawsbraille"

module EltenWindow
  class << self
    attr_accessor :bounds
    attr_reader :document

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

speech = Object.new.extend(EltenAPI::Speech)
password = EltenAPI::Controls::EditBox.new(type: EltenAPI::Controls::EditBox::Flags::Password)
Configuration.voice = "JAWS"

begin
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
  JAWS.braille("Clear on voice change")
  assert_equal(["", "Clear on voice change"], EltenWindow.document)
  JAWS.deactivate
  assert_equal(nil, EltenWindow.document)
  puts "JAWS braille mock passed (routing, long text, Unicode, passwords, alerts and cleanup)."
ensure
  JAWS.deactivate
end
