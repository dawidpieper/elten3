# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

module ForumThreadPlayback
  SHORTCUT = ";"
  SENTENCE_BREAK = /(?:\R|[\p{STerm}…][\p{Pe}\p{Pf}"'”]*[[:space:]])[[:space:]]*\K/
  ABBREVIATION = /\b(?:\p{L}|dr|prof|mr|mrs|ms|np|m\.in)\.[[:blank:]]+\z/i
  Playback = Struct.new(:id, :field, :output, :voice, :remaining, :control)

  private

  def thread_playback_tip
    return if @threadclass.forum.type == 2
    shortcut = "#{main_modifier_name}+#{get_character_name(SHORTCUT)}"
    if speech_output.pause_supported? || speech_output.indexed_resume_supported?
      p_("Forum", "Press %{shortcut} to start, pause or resume thread playback.") % {shortcut: shortcut}
    else
      p_("Forum", "Press %{shortcut} to listen to the thread.") % {shortcut: shortcut}
    end
  end

  def listen_to_thread(first_post)
    @thread_playback = nil
    separator = LocalConfig["ForumThreadPostSeparator", @type != 0, type: :bool]
    if @type == 0 && speech_indexes_supported?
      parts = []
      @posts.drop(first_post).each do |post|
        if separator && !parts.empty?
          parts << EltenAPI::SpeechCommands::SoundCommand.new("signal", immediate: false)
        end
        parts << "#{post.author}\r\n#{post.post}\r\n#{post.date}\r\n\r\n"
      end
      start_thread_sequence(parts)
    else
      listen_to_posts(first_post, separator)
    end
  end

  def listen_to_posts(first_post, separator)
    @reading_thread_posts = true
    cur = first_post - 1
    started = false
    while cur < @posts.size
      loop_update
      break if @reading_thread_posts == :stopped
      if key_pressed?(:key_escape)
        speech_stop
        break
      end
      if main_shortcut_pressed?(SHORTCUT, first: true) || keyboard_binding_pressed?([:space], first: true)
        next if toggle_thread_playback
      end
      break if finish_thread_control == :stopped
      if key_pressed?(:key_right) && !key_held?(0x10)
        @thread_playback = nil
        speech_stop
        cur = @posts.size - 2 if cur > @posts.size - 2
      elsif key_pressed?(:key_left) && !key_held?(0x10)
        @thread_playback = nil
        speech_stop
        cur = [cur - 2, -1].max
      elsif !@thread_playback&.remaining && !speech_output.paused? && !speech_output.poll_speech_wait_status
        cur += 1
        break if cur >= @posts.size
        parts = []
        parts << EltenAPI::SpeechCommands::SoundCommand.new("signal") if separator && started
        started = true
        post = @posts[cur]
        parts << "#{cur + 1}: #{post.author}:\r\n#{post.post}"
        start_thread_sequence(parts)
      end
    end
    loop_update
    @form.focus
  ensure
    @reading_thread_posts = false
    @thread_playback = nil
  end

  def start_thread_sequence(parts)
    if speech_output.indexed_resume_supported?
      parts = parts.flat_map { |part| part.is_a?(String) ? thread_sentences(part) : part }
      parts << EltenAPI::SpeechCommands::CustomCommand.new { @thread_playback = nil }
    end
    play_thread(parts)
  end

  def thread_sentences(text)
    after_abbreviation = false
    text.split(SENTENCE_BREAK).each_with_object([]) do |part, sentences|
      if after_abbreviation
        sentences.last << part
      else
        sentences << part
      end
      after_abbreviation = part.match?(ABBREVIATION)
    end
  end

  def play_thread(parts)
    sequence = speak(EltenAPI::SpeechSequence.new(parts), limit: 0)
    @thread_playback = sequence && Playback.new(sequence.id, @form.index, speech_output, SpeechOutput.configured_voice)
  end

  def current_thread_playback?
    playback = @thread_playback
    playback && playback.field == @form.index && playback.id == $speechid &&
      playback.voice == SpeechOutput.configured_voice &&
      (playback.remaining || current_speechsequence&.id == playback.id)
  end

  def interrupt_speech_on_control
    if EltenAPI::KeyboardScheme.main_modifier == :control && current_thread_playback? && @thread_playback.output == speech_output
      return if delayed_control_side?
      if @thread_playback.remaining || speech_output.paused?
        @thread_playback.control = :resume
        return
      elsif pause_thread_playback
        @thread_playback.control = :pause
        return
      end
    end
    @reading_thread_posts = :stopped if @reading_thread_posts
    @thread_playback = nil
    super
  end

  # Windows can report left/right Control one frame after the generic key
  # event, even after the semicolon has already toggled playback.
  def delayed_control_side?
    return false unless current_platform_os == "windows"
    keys = EltenAPI::KeyboardState
    control = EltenAPI::KeyboardScheme.key_code(:control)
    return false if keys.first_pressed?(control) || keys.state_when_pressed(control)
    keys.held?(control) || keys.released?(control)
  end

  def thread_control_held?
    if current_platform_os == "windows" && raw_key_released?(:control)
      return EltenAPI::KeyboardState.held?(EltenAPI::KeyboardScheme.key_code(:control))
    end
    physical_control_held?
  end

  def finish_thread_control
    return unless @thread_playback
    unless current_thread_playback?
      @thread_playback = nil
      return
    end
    return unless @thread_playback.control
    return if thread_control_held? && (!key_any_pressed? || keyboard_modifier_state?(:control, :first_pressed))
    speech_stop(false) unless @thread_playback.remaining
    @thread_playback = nil
    :stopped
  end

  def pause_thread_playback
    output = speech_output
    if output.pause_supported?
      return false unless speech_actived
      speech_togglepause
      return output.paused?
    end
    return false unless output.indexed_resume_supported?
    sequence = current_speechsequence
    index = output.resume_index(sequence.id)
    return false unless index&.positive?
    start = sequence.commands.index { |part| part.is_a?(String) && (index -= 1).zero? }
    return false unless start
    @thread_playback.remaining = sequence.commands.drop(start)
    speech_stop
    true
  end

  def toggle_thread_playback
    return false unless current_thread_playback? && @thread_playback.output == speech_output
    action = @thread_playback.control
    @thread_playback.control = nil
    return true if action == :pause
    if @thread_playback.remaining
      return false unless speech_output.indexed_resume_supported?
      play_thread(@thread_playback.remaining)
    elsif speech_output.paused?
      speech_togglepause
    else
      return pause_thread_playback
    end
    true
  end
end
