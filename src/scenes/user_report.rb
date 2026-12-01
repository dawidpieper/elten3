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
    @forum_id = configured_id(:user_reports_forum_id)
    @group_id = configured_id(:beta_testing_group_id)
    @forum = destination
    return unless @forum
    return unless accept_group_rules

    kind = selector([p_("UserReport", "Something is not working"), p_("UserReport", "Change an existing feature"),
      p_("UserReport", "Suggest a new feature")], header: p_("UserReport", "What would you like to report?"), cancel_index: -1)
    return if kind < 0
    @report = UserReport.new([:bug, :change, :feature][kind])
    @title, @answers, @logs = "", {}, ""
    @sources = kind == 0 ? [:current] : []
    @loaded_sources = nil
    @submission = EltenLink::Forum::Submission.new
    @environment = @report.environment
    stage = :details
    loop do
      break unless same_session?
      stage = case stage
      when :details then details
      when :logs then choose_logs
      when :preview then preview
      when :send then send_report
      else break
      end
    end
  ensure
    $scene = Scene_Main.new if $scene == self
  end

  private

  def configured_id(key)
    value = ServerData[key]
    value if value.is_a?(Integer) && value > 0
  end

  def destination
    if !@forum_id || !@group_id || configured_id(:user_reports_forum_id) != @forum_id ||
        configured_id(:beta_testing_group_id) != @group_id
      alert(p_("UserReport", "Reporting from the Help menu is not available yet."))
      return nil
    end
    structure = Scene_Forum.getstruct(require_fresh: true)
    return nil unless structure
    forum = structure["forums"].find { |item| item.id == @forum_id && item.group.id == @group_id }
    unless forum && [0, 2].include?(forum.type) && !forum.closed && forum.group.role != 3 &&
        ([1, 2].include?(forum.group.role) || (forum.group.open && forum.group.public))
      alert(p_("UserReport", "The reporting forum is currently unavailable to your account."))
      return nil
    end
    forum
  end

  def accept_group_rules
    return true if [1, 2].include?(@forum.group.role) || !@forum.group.hasregulations
    rules = EltenLink::Forum.group_regulations(elten_link, group_id: @group_id)
    field = text_box(p_("Forum", "Rules of group %{groupname}") % { groupname: @forum.group.name }, rules, readonly: true)
    wait_for_action([field], [[:accept, p_("UserReport", "Accept the rules and continue")]]) == :accept
  rescue EltenLink::Error
    alert(p_("UserReport", "The group rules could not be loaded. Please try again later."))
    false
  end

  def details
    title = EditBox.new(p_("UserReport", "Title: briefly name the problem or idea"), text: @title)
    controls = @report.template.fields.map { |field| thread_template_control(field, @answers[field["id"]]) }
    actions = [[:logs, _("Continue")]]
    result = wait_for_action([title] + controls, actions) do |action, form|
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
    result
  end

  def choose_logs
    information = text_box(p_("UserReport", "About logs"), p_("UserReport",
      "Logs record what Elten was doing and can help explain a problem. You may include the current log, the log from the previous start, or neither. You will be able to read and edit them before sending. Logs may contain private information. Only recognised credentials are removed automatically."), readonly: true)
    current = CheckBox.new(p_("UserReport", "Include the log from this start"), checked: @sources.include?(:current))
    previous = CheckBox.new(p_("UserReport", "Include the log from the previous start"), checked: @sources.include?(:previous))
    result = wait_for_action([information, current, previous], [[:preview, _("Continue")], [:details, _("Back")]]) do |action, form|
      @sources = []
      @sources << :current if current.checked
      @sources << :previous if previous.checked
      next true unless action == :preview
      begin
        unless @loaded_sources == @sources
          snapshots = Tasks.run(title: p_("UserReport", "Reading logs")) do |progress, token|
            @sources.map do |source|
              token.raise_if_cancelled!
              label = source == :current ? "Current log" : "Previous log"
              label + "\r\n" + ReportLogs.read(source)
            end
          end
          @logs = snapshots.join("\r\n\r\n")
          @loaded_sources = @sources.dup
        end
        true
      rescue Tasks::Cancelled
        form.focus
        false
      rescue SystemCallError, IOError, EncodingError
        alert(p_("UserReport", "A selected log could not be read. You can try again or clear its checkbox to continue without it."))
        form.focus
        false
      end
    end
    result
  end

  def preview
    values = @report.render(@title, @answers, localised: true)
    introduction = text_box(p_("UserReport", "Before translating"), p_("UserReport",
      "Reports are published in English. Translate sends your title and description to Google Translate. Logs, the optional technical details and system information are not translated. You can correct the English version before sending. If you have already written in English, continue without translating."), readonly: true)
    content = text_box(p_("UserReport", "Your report"), values["title"] + "\r\n\r\n" + values["text"] +
      "\r\n\r\n" + @report.environment(localised: true), readonly: true)
    logs = text_box(p_("UserReport", "Logs to include: review and remove any private information"), @logs)
    actions = [[:translate, p_("UserReport", "Translate into English")],
      [:english, p_("UserReport", "I have written in English")], [:details, p_("UserReport", "Edit the report")],
      [:logs, p_("UserReport", "Change the included logs")]]
    actions.unshift([:send, p_("UserReport", "Return to the English preview")]) if @english
    wait_for_action([introduction, content, logs], actions) do |action, form|
      @logs = logs.text
      input = JSON.generate([@title, @answers, @logs])
      if action == :send && input != @translated_input
        alert(p_("UserReport", "The original report has changed. Translate it again, or continue with an English original."))
        next false
      end
      next true unless [:translate, :english].include?(action)
      next false if @english && !confirm(p_("UserReport", "Replace the previous English preview, including any corrections you made there?"))
      translated = action == :translate ? translate_report : @report.render(@title, @answers)
      unless translated
        form.focus
        next false
      end
      @translated_input = input
      @english = { "title" => translated["title"],
        "text" => [translated["text"], @environment, @logs].reject(&:empty?).join("\r\n\r\n") }
      true
    end.then { |action| [:translate, :english].include?(action) ? :send : action }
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

  def send_report
    title = EditBox.new(p_("UserReport", "English title"), text: @english["title"])
    text = text_box(p_("UserReport", "English report: review before sending"), @english["text"])
    information = text_box(p_("UserReport", "Publication"), p_("UserReport",
      "This report will be posted from your account in %{forum}, in %{group}. Its readers will also see any included logs. Remove credentials, private messages and other information you do not want to share before sending.") %
      { forum: @forum.fullname, group: @forum.group.name }, readonly: true)
    consent = CheckBox.new(p_("UserReport", "I have reviewed the report and agree to publish this content"))
    [title, text].each { |field| field.on(:change) { consent.checked = false } }
    actions = [[:sent, p_("UserReport", "Send the report")], [:preview, _("Back")]]
    wait_for_action([title, text, information, consent], actions) do |action, form|
      @english = { "title" => title.text, "text" => text.text }
      next true if action == :cancel
      if @pending && action == :preview
        alert(p_("UserReport", "Publication has not been confirmed. Retry sending the unchanged report, or cancel and check the forum before creating another report."))
        next false
      end
      next true if action == :preview
      if title.text.strip.empty? || text.text.strip.empty? || !consent.checked
        alert(p_("UserReport", "Complete the title and report, then confirm that you have reviewed the content."))
        form.index = title.text.strip.empty? ? title : (text.text.strip.empty? ? text : consent)
        form.focus
        next false
      end
      next true unless same_session?
      next false unless destination
      next true unless same_session?
      begin
        id = EltenLink::Forum.create_thread(elten_link, forumid: @forum_id, name: title.text, text: text.text,
          follow: true, submission: @submission)
        raise EltenLink::Error.new(code: "invalid_response") if id <= 0
        @pending = false
        Scene_Forum.invalidate_structure!
        alert(p_("UserReport", "Your report has been sent. You are following the thread and will be notified of replies."))
        true
      rescue EltenLink::Error => error
        @pending = @submission.state != nil || !((400..499).cover?(error.status.to_i) && error.status.to_i != 408)
        if @pending
          title.flags |= EditBox::Flags::ReadOnly
          text.flags |= EditBox::Flags::ReadOnly
          if @submission.state == nil
            form.hide(form.fields.index(form.accept_button))
            form.accept_button = nil
          end
          alert(p_("UserReport", "Publication has not been confirmed. The report may already be on the forum. If sending is still available, retry the unchanged report to check the result. Otherwise, cancel and check the forum before creating another report."))
        else
          title.flags &= ~EditBox::Flags::ReadOnly
          text.flags &= ~EditBox::Flags::ReadOnly
          alert(p_("UserReport", "The report could not be sent. Your text is still here; you can correct it or try again later."))
        end
        form.focus
        false
      end
    end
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
      message = @pending ? p_("UserReport", "The report may already have been published. Close this form and check the reporting forum?") :
        p_("UserReport", "Discard this report?")
      next if @report && !confirm(message)
      next if block_given? && !yield(:cancel, form)
      form.resume
    end
    form.wait
    result
  end
end
