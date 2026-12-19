# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

class Scene_UserReport
  include ForumTemplatesScene

  def main
    unless Session.logged?
      alert(p_("UserReport", "Log in to report a problem or suggest an improvement."))
      return
    end
    @auth = EltenLink::Client.session_auth_params.dup
    kind = selector([p_("UserReport", "Something is not working"), p_("UserReport", "Change an existing feature"),
      p_("UserReport", "Suggest a new feature")], header: p_("UserReport", "What would you like to report?"), cancel_index: -1)
    return if kind < 0
    @report = UserReport.new([:bug, :change, :feature][kind])
    @title, @answers, @logs = "", {}, {}
    @sources = @report.logs_required? ? [:current] : []
    @environment = @report.environment
    stage = :details
    loop do
      break unless same_session?
      stage = case stage
      when :details then details
      when :logs then choose_logs
      when :preview then preview
      when :review then review_report
      else break
      end
    end
  ensure
    $scene = Scene_Main.new if $scene == self
  end

  private

  def details
    title = EditBox.new(p_("UserReport", "Title: briefly name the problem or idea"), text: @title)
    controls = @report.template.fields.map { |field| thread_template_control(field, @answers[field["id"]]) }
    wait_for_action([title] + controls, [[:logs, _("Continue")]]) do |action, form|
      @title = title.text
      @answers = thread_template_answers(@report.template.fields, controls)
      next true if action == :cancel
      missing = @report.template.missing_field(@answers)
      if @title.strip.empty? || missing
        alert(p_("UserReport", "Please complete this field before continuing."))
        form.index = missing && !@title.strip.empty? ? controls[@report.template.fields.index(missing)] : title
        form.focus
        false
      else
        true
      end
    end
  end

  def choose_logs
    explanation = if @report.logs_required?
      p_("UserReport", "Bug reports must include at least one non-empty log from the current or previous start. Logs help explain what happened. You can read and edit them before publication. Logs may contain private information; only recognised credentials are removed automatically. Without a log, this bug report cannot be submitted.")
    else
      p_("UserReport", "Logs record what Elten was doing and may help explain your proposal. Including them is optional. You can read and edit them before publication. Logs may contain private information; only recognised credentials are removed automatically.")
    end
    information = text_box(p_("UserReport", "About logs"), explanation, readonly: true)
    current = CheckBox.new(p_("UserReport", "Include the log from this start"), checked: @sources.include?(:current))
    previous = CheckBox.new(p_("UserReport", "Include the log from the previous start"), checked: @sources.include?(:previous))
    wait_for_action([information, current, previous], [[:preview, _("Continue")], [:details, _("Back")]]) do |action, form|
      @sources = []
      @sources << :current if current.checked
      @sources << :previous if previous.checked
      next true unless action == :preview
      if @report.logs_required? && @sources.empty?
        alert(p_("UserReport", "Select at least one log. A bug report cannot be submitted without it."))
        form.index = current
        form.focus
        next false
      end
      begin
        missing = @sources.reject { |source| @logs.key?(source) }
        unless missing.empty?
          snapshots = Tasks.run(title: p_("UserReport", "Reading logs")) do |progress, token|
            missing.to_h do |source|
              token.raise_if_cancelled!
              [source, ReportLogs.read(source)]
            end
          end
          @logs.merge!(snapshots.reject { |source, text| text.strip.empty? })
        end
        validate_logs(form, current)
      rescue Tasks::Cancelled
        form.focus
        false
      rescue SystemCallError, IOError, EncodingError
        alert(p_("UserReport", "A selected log could not be read. Try again or select another log. Bug reports require at least one readable, non-empty log."))
        form.focus
        false
      end
    end
  end

  def preview
    values = @report.render(@title, @answers, localised: true)
    introduction = text_box(p_("UserReport", "Before translating"), p_("UserReport",
      "Reports are published in English. Translate sends your title and description to Google Translate. Your username, logs, the optional technical details and system information are not translated. You can correct the English version before publication. If you have already written in English, continue without translating."), readonly: true)
    content = text_box(p_("UserReport", "Your report"), values["title"] + "\r\n\r\n" + values["text"] +
      "\r\n\r\n" + @report.environment(localised: true), readonly: true)
    logs = log_controls
    actions = [[:translate, p_("UserReport", "Translate into English")],
      [:english, p_("UserReport", "I have written in English")], [:details, p_("UserReport", "Edit the report")],
      [:logs, p_("UserReport", "Change the included logs")]]
    actions.unshift([:review, p_("UserReport", "Return to the English preview")]) if @english
    wait_for_action([introduction, reporter_field, content] + logs.values, actions) do |action, form|
      read_log_controls(logs)
      next true unless [:translate, :english, :review].include?(action)
      next false unless validate_logs(form, logs.values.first)
      input = JSON.generate([@title, @answers])
      if action == :review
        if input != @translated_input
          alert(p_("UserReport", "The original report has changed. Translate it again, or continue with an English original."))
          next false
        end
        next true
      end
      next false if @english && !confirm(p_("UserReport", "Replace the previous English preview, including any corrections you made there?"))
      translated = action == :translate ? translate_report : @report.render(@title, @answers)
      unless translated
        form.focus
        next false
      end
      @translated_input = input
      @english = translated
      true
    end.then { |action| [:translate, :english].include?(action) ? :review : action }
  end

  def translate_report
    translated_title = translatetext(0, "en", @title)
    raise ArgumentError if translated_title.to_s.strip.empty?
    translated = @answers.dup
    @report.translatable_fields.each do |field|
      original = @answers[field["id"]].to_s
      next if original.strip.empty?
      value = translatetext(0, "en", original)
      raise ArgumentError if value.to_s.strip.empty?
      translated[field["id"]] = value
    end
    @report.render(translated_title, translated)
  rescue JSON::ParserError, ArgumentError
    alert(p_("UserReport", "The translation could not be completed. Your original text is unchanged. Try again, or provide an English version yourself."))
    nil
  end

  def review_report
    title = EditBox.new(p_("UserReport", "English title"), text: @english["title"])
    text = text_box(p_("UserReport", "English report: review before publication"), @english["text"])
    logs = log_controls
    information = text_box(p_("UserReport", "Publication"), p_("UserReport",
      "Reports from this form are intended for publication by the Elten account and will include your username. Sending is not available yet. You can review the complete report here. Its readers will also see any included logs. Remove credentials, private messages and other information you do not want to share."), readonly: true)
    consent = CheckBox.new(p_("UserReport", "I have reviewed the report and agree to publish this content"))
    [title, text, *logs.values].each { |field| field.on(:change) { consent.checked = false } }
    fields = [title, text, reporter_field, text_box(p_("UserReport", "System information"), @environment, readonly: true)] +
      logs.values + [information, consent]
    wait_for_action(fields, [[:complete, p_("UserReport", "Preview the complete report")], [:preview, _("Back")]]) do |action, form|
      @english = { "title" => title.text, "text" => text.text }
      read_log_controls(logs)
      next true unless action == :complete
      next false unless validate_logs(form, logs.values.first)
      if title.text.strip.empty? || text.text.strip.empty? || !consent.checked
        alert(p_("UserReport", "Complete the title and report, then confirm that you have reviewed the content."))
        form.index = title.text.strip.empty? ? title : (text.text.strip.empty? ? text : consent)
        form.focus
        next false
      end
      next true unless same_session?
      show_complete_report
      form.focus
      false
    end
  end

  def show_complete_report
    content = text_box(p_("UserReport", "Complete report"), complete_report, readonly: true)
    close = Button.new(_("Close"))
    form = Form.new([content, close], quiet: true)
    form.accept_button = form.cancel_button = close
    close.on(:press) { form.resume }
    form.wait
  end

  def complete_report
    parts = [@english["title"], "Reported by: #{@auth["name"]}", @english["text"], @environment]
    @sources.each do |source|
      text = @logs.fetch(source, "")
      next if text.strip.empty?
      label = source == :current ? "Current log" : "Previous log"
      parts << label + "\r\n" + text
    end
    parts.join("\r\n\r\n")
  end

  def reporter_field
    text_box(p_("UserReport", "Reported by"), @auth["name"], readonly: true)
  end

  def log_controls
    @sources.to_h do |source|
      label = source == :current ? p_("UserReport", "Current log: review and remove any private information") :
        p_("UserReport", "Previous log: review and remove any private information")
      [source, text_box(label, @logs.fetch(source, ""))]
    end
  end

  def read_log_controls(controls)
    controls.each { |source, control| @logs[source] = control.text }
  end

  def validate_logs(form, field)
    return true unless @report.logs_required?
    return true if @sources.any? { |source| !@logs.fetch(source, "").strip.empty? }
    alert(p_("UserReport", "A bug report must include at least one non-empty log. Keep the relevant log information, or go back and choose another log."))
    form.index = field if field
    form.focus
    false
  end

  def same_session?
    return true if Session.logged? && EltenLink::Client.session_auth_params == @auth
    alert(p_("UserReport", "Your login session has changed. Close this form and start the report again."))
    false
  end

  def text_box(label, text, readonly: false)
    type = EditBox::Flags::MultiLine
    type |= EditBox::Flags::ReadOnly if readonly
    control = thread_template_text(label, text, multiline: true)
    control.flags = type
    control.index = control.check = 0
    control
  end

  def wait_for_action(fields, actions)
    cancel = Button.new(_("Cancel"))
    buttons = actions.map { |action, label| Button.new(label) }
    form = Form.new(fields + buttons + [cancel], quiet: true)
    form.accept_button = buttons.first
    form.cancel_button = cancel
    result = :cancel
    actions.each_with_index do |(action, label), index|
      buttons[index].on(:press) do
        next if block_given? && !yield(action, form)
        result = action
        form.resume
      end
    end
    cancel.on(:press) do
      next if @report && !confirm(p_("UserReport", "Discard this report?"))
      next if block_given? && !yield(:cancel, form)
      form.resume
    end
    form.wait
    result
  end
end
