# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

module EltenAPI
  module KeyboardScheme
    Action = Struct.new(:name, keyword_init: true)

    KEY_CODES = {
      shift: 0x10,
      control: 0x11,
      option: 0x12,
      command_left: 0x5B,
      command_right: 0x5C,
      context_menu: 0x5D,
      control_left: 0xA2,
      control_right: 0xA3,
      caps_lock: 0x14,
      backspace: 0x08,
      delete: 0x2E,
      enter: 0x0D,
      left: 0x25,
      up: 0x26,
      right: 0x27,
      down: 0x28,
      home: 0x24,
      end: 0x23,
      page_up: 0x21,
      page_down: 0x22,
      a: 0x41,
      t: 0x54,
      y: 0x59,
      z: 0x5A
    }.freeze

    PROFILES = {
      windows: {
        main_modifier: :control,
        word_modifier: :control,
        word_navigation: {
          previous: :beginning,
          next: :beginning
        }.freeze,
        actions: {
          list_position: [:up, :control],
          list_count: [:down, :control],
          list_start: [:home],
          list_end: [:end],
          list_select_start: [:home, :shift],
          list_select_end: [:end, :shift],
          list_select_previous: [:up, :shift],
          list_select_next: [:down, :shift],
          list_select_page_up: [:page_up, :shift],
          list_select_page_down: [:page_down, :shift],
          text_start: [:home, :control, :shift_optional],
          text_end: [:end, :control, :shift_optional],
          text_line_start: [:home, :shift_optional],
          text_line_end: [:end, :shift_optional],
          text_previous_word: [:left, :control, :shift_optional],
          text_next_word: [:right, :control, :shift_optional],
          text_previous_paragraph: [:up, :control, :shift_optional],
          text_next_paragraph: [:down, :control, :shift_optional],
          delete_previous_word: [:backspace, :control],
          delete_next_word: [:delete, :control],
          select_all: [:a, :control],
          deselect_all: [:a, :control, :shift],
          undo: [:z, :control],
          redo: [:y, :control],
          submit: [:enter, :control],
          player_start: [:home],
          player_end: [:end],
          calendar_today: [:home]
        }.freeze
      }.freeze,
      macos: {
        main_modifier: :command,
        word_modifier: :option,
        word_navigation: {
          previous: :beginning,
          next: :end
        }.freeze,
        actions: {
          list_position: [:up, :command],
          list_count: [:down, :command],
          list_start: [:up, :option],
          list_end: [:down, :option],
          list_select_start: [:up, :option, :shift],
          list_select_end: [:down, :option, :shift],
          list_select_previous: [:up, :shift],
          list_select_next: [:down, :shift],
          list_select_page_up: [:page_up, :shift],
          list_select_page_down: [:page_down, :shift],
          text_start: [:up, :command, :shift_optional],
          text_end: [:down, :command, :shift_optional],
          text_line_start: [:left, :command, :shift_optional],
          text_line_end: [:right, :command, :shift_optional],
          text_previous_word: [:left, :option, :shift_optional],
          text_next_word: [:right, :option, :shift_optional],
          text_previous_paragraph: [:up, :option, :shift_optional],
          text_next_paragraph: [:down, :option, :shift_optional],
          delete_previous_word: [:backspace, :option],
          delete_next_word: [:delete, :option],
          delete_line_start: [:backspace, :command],
          delete_line_end: [:delete, :command],
          select_all: [:a, :command],
          deselect_all: [:a, :command, :shift],
          undo: [:z, :command],
          redo: [:z, :command, :shift],
          submit: [:enter, :command],
          player_start: [:left, :command],
          player_end: [:right, :command],
          calendar_today: [:t, :command]
        }.freeze
      }.freeze
    }.freeze

    class << self
      def current
        configured = defined?(Configuration) ? Configuration.keyboardscheme : :default
        return configured if PROFILES.key?(configured)

        default_profile
      rescue Exception
        default_profile
      end

      def binding(action)
        PROFILES.fetch(current).fetch(:actions).fetch(action.to_sym, nil)
      end

      def action(name)
        Action.new(name: name.to_sym).freeze
      end

      def main_modifier
        PROFILES.fetch(current).fetch(:main_modifier)
      end

      def word_modifier
        PROFILES.fetch(current).fetch(:word_modifier)
      end

      def word_navigation_target(direction)
        PROFILES.fetch(current).fetch(:word_navigation).fetch(direction.to_sym)
      end

      def modifier_name(modifier = :main_modifier)
        modifier = main_modifier if modifier.to_sym == :main_modifier
        {
          control: "CTRL",
          command: "COMMAND",
          option: "OPTION",
          shift: "SHIFT"
        }.fetch(modifier.to_sym, modifier.to_s.upcase)
      end

      def macos_character_navigation?
        configured = defined?(Configuration) ? Configuration.macoscharacternavigation : :default
        return true if configured == :enabled
        return false if configured == :disabled

        current == :macos
      rescue Exception
        current == :macos
      end

      def key_code(key)
        return key.to_i & 0xff if key.is_a?(Integer)

        KEY_CODES[key.to_sym]
      end

      private

      def default_profile
        os = defined?(EltenSystemHelpers) ? EltenSystemHelpers.platform_os.to_s : ""
        os == "osx" ? :macos : :windows
      rescue Exception
        :windows
      end
    end
  end

  module Keyboard
    class << self
      def global_chord_held?(keys)
        codes = Array(keys).map { |key| KeyboardScheme.key_code(key) }
        return false if codes.empty? || codes.any?(&:nil?)

        if defined?(EltenKeyboard) && EltenKeyboard.respond_to?(:global_key_down?)
          codes.all? { |code| EltenKeyboard.global_key_down?(code) == true }
        elsif defined?(EltenKeyboard) && EltenKeyboard.respond_to?(:active_pressed_keys)
          state = EltenKeyboard.active_pressed_keys
          codes.all? { |code| state[code] == true }
        else
          false
        end
      rescue Exception
        false
      end
    end
  end

  module KeyboardState
    Result = Struct.new(:pressed, :repeat_pressed, :held, :released, :first_pressed, :repeated, :state, :press_states, keyword_init: true)

    MODIFIER_KEYS = [:shift, :control, :option, :caps_lock, :command_left, :command_right, :context_menu, :control_left, :control_right].map { |key| KeyboardScheme.key_code(key) }.freeze
    DEFAULT_REPEAT_DELAY = 0.45
    DEFAULT_REPEAT_INTERVAL = 1.0 / 30.0
    CONTINUOUS_REPEAT_DELAY = 0.2
    CONTINUOUS_REPEAT_INTERVAL = 1.0 / 75.0

    class << self
      def update(raw_state:, events: [], synthetic_keys: [], active: true, now: nil, pressed_implies_held: true, synthesize_repeats: true)
        initialize_state
        return reset_result if active != true

        @tick_serial += 1
        current_tick = @tick_serial
        now ||= monotonic_time
        raw_down = normalize_state(raw_state)
        down = raw_down.dup
        event_pressed = Array.new(256, false)
        event_released = Array.new(256, false)
        event_repeated = Array.new(256, false)
        press_states = Array.new(256)

        if @suppressed_until_release_any == true
          for key in 0..255
            down[key] = false if @suppressed_until_release[key] == true
          end
        end

        Array(events).each do |event|
          key, state, press_state = event
          key = key.to_i
          next if key < 0 || key > 255
          if @suppressed_until_release[key] == true
            if state == false
              @suppressed_until_release[key] = false
              down[key] = false
            end
            next
          end
          case state
          when true
            down[key] = true
            event_pressed[key] = true
            press_states[key] = normalize_state(press_state) if press_state != nil
          when :repeat
            down[key] = true
            event_repeated[key] = true
            press_states[key] = normalize_state(press_state) if press_state != nil
          when :held
            down[key] = true
          else
            down[key] = false
            event_released[key] = true
          end
        end

        if @suppressed_until_release_any == true
          @suppressed_until_release_any = false
          for key in 0..255
            @suppressed_until_release[key] = false if @suppressed_until_release[key] == true && raw_down[key] != true
            if @suppressed_until_release[key] == true
              down[key] = false
              @suppressed_until_release_any = true
            end
          end
        end

        Array(synthetic_keys).each do |key|
          key = key.to_i
          next if key < 0 || key > 255
          next if @suppressed_until_release[key] == true
          down[key] = true
          event_pressed[key] = true
        end

        pressed = Array.new(256, false)
        held = Array.new(256, false)
        released = Array.new(256, false)
        first_pressed = Array.new(256, false)
        repeated = Array.new(256, false)
        repeat_pressed = Array.new(256, false)
        frame_active = false

        for key in 0..255
          was_down = @held[key] == true
          is_down = down[key] == true
          held[key] = is_down

          if event_released[key] || (was_down && !is_down)
            released[key] = true
            @next_repeat[key] = 0.0
            @continuous_repeat_at[key] = 0.0
          end

          if event_pressed[key] && !was_down
            pressed[key] = true
            first_pressed[key] = true
            @next_repeat[key] = is_down ? now + @repeat_delay : 0.0
            repeat_pressed[key] = true
            @continuous_repeat_at[key] = is_down ? now + @continuous_repeat_delay : 0.0
          elsif is_down && !was_down
            pressed[key] = true
            first_pressed[key] = true
            @next_repeat[key] = now + @repeat_delay
            repeat_pressed[key] = true
            @continuous_repeat_at[key] = now + @continuous_repeat_delay
          elsif is_down && repeatable_key?(key)
            if event_repeated[key] || (synthesize_repeats && now >= @next_repeat[key].to_f)
              repeated[key] = true
              @next_repeat[key] = next_repeat_time(now, @next_repeat[key].to_f)
            end
            if now >= @continuous_repeat_at[key].to_f
              repeat_pressed[key] = true
              @continuous_repeat_at[key] = next_repeat_time(now, @continuous_repeat_at[key].to_f, @continuous_repeat_interval)
            end
          elsif !is_down
            @next_repeat[key] = 0.0
            @continuous_repeat_at[key] = 0.0
          end
        end

        action_pressed = Array.new(256, false)
        for key in 0..255
          action_pressed[key] = pressed[key] == true || repeated[key] == true
          if action_pressed[key] == true
            # Ticks advance only on frames with input, so a release in between
            # is what separates a new press from a duplicate of the previous one.
            if @last_pressed_tick[key].to_i == current_tick - 1 && @released_since_press[key] != true
              action_pressed[key] = false
              pressed[key] = false
              first_pressed[key] = false
              repeated[key] = false
            else
              @last_pressed_tick[key] = current_tick
              @released_since_press[key] = false
            end
          end
          @released_since_press[key] = true if released[key] == true
          held[key] = true if pressed_implies_held == true && action_pressed[key] == true
          frame_active = true if action_pressed[key] == true || repeat_pressed[key] == true || released[key] == true || first_pressed[key] == true || repeated[key] == true
        end

        @held = held.dup
        @held_any = held.include?(true)
        @current_active = frame_active
        @current = Result.new(
          pressed: action_pressed,
          repeat_pressed: repeat_pressed,
          held: held,
          released: released,
          first_pressed: first_pressed,
          repeated: repeated,
          state: state_string(held),
          press_states: press_states
        )
      rescue Exception => e
        Log.error("Keyboard state update failed: #{e.class}: #{e.message}")
        reset_result
      end

      def current
        initialize_state
        @current ||= reset_result
      end

      def pressed?(key, repeat: false)
        code = key.to_i & 0xff
        state = current
        repeat == true ? state.repeat_pressed[code] == true : state.pressed[code] == true
      rescue Exception
        false
      end

      def held?(key)
        current.held[key.to_i & 0xff] == true
      rescue Exception
        false
      end

      def released?(key)
        current.released[key.to_i & 0xff] == true
      rescue Exception
        false
      end

      def first_pressed?(key)
        current.first_pressed[key.to_i & 0xff] == true
      rescue Exception
        false
      end

      def repeated?(key)
        current.repeated[key.to_i & 0xff] == true
      rescue Exception
        false
      end

      def state_when_pressed(key)
        current.press_states[key.to_i & 0xff]
      rescue Exception
        nil
      end

      def any_pressed?
        current.pressed.include?(true)
      rescue Exception
        false
      end

      def any_held?
        initialize_state
        @held_any == true
      rescue Exception
        false
      end

      def idle?
        initialize_state
        return true if window_background?
        state = current
        state.held.include?(true) != true &&
          state.pressed.include?(true) != true &&
          state.released.include?(true) != true &&
          state.first_pressed.include?(true) != true &&
          state.repeated.include?(true) != true
      rescue Exception
        false
      end

      def clear_current_frame
        initialize_state
        empty = Array.new(256, false)
        held = @held.dup
        @held_any = held.include?(true)
        @current_active = false
        @current = Result.new(
          pressed: empty.dup,
          repeat_pressed: empty.dup,
          held: held,
          released: empty.dup,
          first_pressed: empty.dup,
          repeated: empty.dup,
          state: state_string(held),
          press_states: Array.new(256)
        )
        true
      end

      def suppress_held_until_release
        initialize_state
        for key in 0..255
          next if @held[key] != true
          @suppressed_until_release[key] = true
          @suppressed_until_release_any = true
          @held[key] = false
          @next_repeat[key] = 0.0
          @continuous_repeat_at[key] = 0.0
          @last_pressed_tick[key] = -1000
        end
        @held_any = @held.include?(true)
        true
      end

      def reset
        initialize_state
        @held = Array.new(256, false)
        @next_repeat = Array.new(256, 0.0)
        @continuous_repeat_at = Array.new(256, 0.0)
        @last_pressed_tick = Array.new(256, -1000)
        @released_since_press = Array.new(256, false)
        @suppressed_until_release = Array.new(256, false)
        @suppressed_until_release_any = false
        @tick_serial = 0
        @held_any = false
        @current_active = false
        @current = nil
        true
      end

      private

      def initialize_state
        @held ||= Array.new(256, false)
        @next_repeat ||= Array.new(256, 0.0)
        @continuous_repeat_at ||= Array.new(256, 0.0)
        @last_pressed_tick ||= Array.new(256, -1000)
        @released_since_press ||= Array.new(256, false)
        @suppressed_until_release ||= Array.new(256, false)
        @suppressed_until_release_any = false if @suppressed_until_release_any == nil
        @tick_serial ||= 0
        @held_any = @held.include?(true) if @held_any == nil
        @current_active = false if @current_active == nil
        @repeat_delay ||= DEFAULT_REPEAT_DELAY
        @repeat_interval ||= DEFAULT_REPEAT_INTERVAL
        @continuous_repeat_delay ||= CONTINUOUS_REPEAT_DELAY
        @continuous_repeat_interval ||= CONTINUOUS_REPEAT_INTERVAL
      end

      def reset_result
        reset
        empty = Array.new(256, false)
        @held_any = false
        @current_active = false
        Result.new(
          pressed: empty.dup,
          repeat_pressed: empty.dup,
          held: empty.dup,
          released: empty.dup,
          first_pressed: empty.dup,
          repeated: empty.dup,
          state: "\0" * 256,
          press_states: Array.new(256)
        )
      end

      def normalize_state(raw_state)
        bytes = raw_state.to_s.byteslice(0, 256).to_s.ljust(256, "\0")
        state = Array.new(256, false)
        for key in 0..255
          state[key] = (bytes.getbyte(key).to_i & 0x80) != 0
        end
        state
      end

      def state_string(held)
        bytes = "\0" * 256
        for key in 0..255
          bytes.setbyte(key, held[key] ? 0x80 : 0)
        end
        bytes
      end

      def repeatable_key?(key)
        !MODIFIER_KEYS.include?(key.to_i)
      end

      def next_repeat_time(now, previous, interval = @repeat_interval)
        target = previous.to_f
        target = now if target <= 0.0 || target < now - 1.0
        target += interval while target <= now
        target
      end

      def window_background?
        return false if !defined?(EltenWindow)
        if EltenWindow.respond_to?(:active_or_child?)
          return EltenWindow.active_or_child? != true
        elsif EltenWindow.respond_to?(:keyboard_active?)
          return EltenWindow.keyboard_active? != true
        end
        false
      rescue Exception
        false
      end

      def monotonic_time
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      rescue Exception
        Time.now.to_f
      end
    end
  end
end
