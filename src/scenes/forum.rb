# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 
 
module ForumSceneClient
  def forum_fetch(default = nil, error_message = _("Error"))
    yield
  rescue EltenLink::Error => error
    return default if error.code.to_s == "cancelled"
    alert(error_message)
    default
  end

  def forum_attempt(success_message = nil, error_message = _("Error"), on_already_seen: nil)
    yield
    alert(success_message) if success_message != nil
    true
  rescue EltenLink::Error => e
    log_forum_error(e)
    if e.code == EltenLink::Client::ALREADY_SEEN && on_already_seen
      on_already_seen.call
    else
      alert(error_message)
    end
    false
  end

  def thread_tag_choices(forum)
    tags = forum_fetch(nil) { EltenLink::Forum.list_forum_tags(elten_link, forumid: forum.id) }
    return nil if tags == nil
    groups = {}
    tags.each { |tag| (groups[tag.label] ||= []).concat(tag.taglist.split(",")) }
    if forum.has_templates
      templates = forum_fetch(nil) { EltenLink::Forum.list_forum_templates(elten_link, forumid: forum.id) }
      return nil if templates == nil
      templates.each do |template|
        (groups[p_("Forum", "Automatic tags")] ||= []).concat(template.fetch("automatic_tags", []))
      end
      templates.each do |template|
        template.fetch("fields", []).each do |field|
          next unless field["mode"] == "tag"
          values = case field["type"]
          when "select", "multiselect"
            field.fetch("options", []).map { |option| option["output"] }
          when "checkbox"
            [field["checked"], field["unchecked"]]
          else
            []
          end
          (groups[field["label"]] ||= []).concat(values)
        end
      end
    end
    groups.flat_map { |label, values|
      values.filter_map do |value|
        value = value.to_s.strip
        [label, value] unless value.empty? || value.match?(/[\[\]\r\n]/)
      end
    }.uniq { |label, value| value.downcase }
  end

  def thread_title_tag_prefix(title)
    title[/\A(?:\[[^\]\r\n]+\][ \t]*)*/]
  end

  def sort_thread_title_tags(title, values)
    keys = values.map(&:downcase)
    prefix = thread_title_tag_prefix(title)
    tags = prefix.scan(/\[([^\]]+)\]/).flatten
    ordered = tags.each_with_index.select { |tag, index| keys.include?(tag.downcase) }
      .sort_by { |tag, index| [keys.index(tag.downcase), index] }.map(&:first)
    prefix.gsub(/\[([^\]]+)\]/) do |token|
      keys.include?(Regexp.last_match(1).downcase) ? "[#{ordered.shift}]" : token
    end + title[prefix.length..-1]
  end

  def update_thread_title_tags(title, values, selected)
    keys = values.map(&:downcase)
    prefix = thread_title_tag_prefix(title)
    body = title[prefix.length..-1]
    prefix = prefix.gsub(/\[([^\]]+)\][ \t]*/) do |token|
      index = keys.index(Regexp.last_match(1).downcase)
      index && !selected[index] ? "" : token
    end
    present = prefix.scan(/\[([^\]]+)\]/).flatten.map(&:downcase)
    values.each_with_index do |value, index|
      next unless selected[index] && !present.include?(keys[index])
      position = nil
      prefix.to_enum(:scan, /\[([^\]]+)\]/).each do
        match = Regexp.last_match
        other = keys.index(match[1].downcase)
        if other && other > index
          position = match.begin(0)
          break
        end
      end
      if position
        prefix.insert(position, "[#{value}] ")
      else
        prefix += " " unless prefix.empty? || prefix.end_with?(" ", "\t")
        prefix += "[#{value}] "
      end
    end
    sort_thread_title_tags(prefix + body, values)
  end

  def edit_forum_thread_name(forum, title)
    choices = thread_tag_choices(forum)
    return nil if choices == nil
    name_field = EditBox.new(p_("Forum", "Thread name"), text: title, max_length: 512)
    values = choices.map(&:last)
    options = choices.each_with_index.map do |(label, value), index|
      if index == 0 || choices[index - 1].first != label
        p_("Forum", "%{category}: %{tag}") % { category: label, tag: value }
      else
        value
      end
    end
    tags_field = ListBox.new(options,
      header: p_("Forum", "Thread tags"), flags: ListBox::Flags::MultiSelection)
    sync_tags = proc do
      current = thread_title_tag_prefix(name_field.text).scan(/\[([^\]]+)\]/).flatten.map(&:downcase)
      values.each_with_index { |value, index| tags_field.selected[index] = current.include?(value.downcase) }
    end
    sync_tags.call
    sort_title = proc do
      sorted = sort_thread_title_tags(name_field.text, values)
      name_field.set_text(sorted, false) if sorted != name_field.text
    end
    name_field.on(:blur) do
      sort_title.call
      sync_tags.call
    end
    tags_field.on(:multiselection_changed) do
      name_field.set_text(update_thread_title_tags(name_field.text, values, tags_field.selected), false)
    end
    save = Button.new(_("Save"))
    cancel = Button.new(_("Cancel"))
    fields = [name_field]
    fields << tags_field unless choices.empty?
    form = Form.new(fields + [save, cancel])
    form.accept_button = save
    form.cancel_button = cancel
    result = nil
    cancel.on(:press) { form.resume }
    save.on(:press) do
      sort_title.call
      name = name_field.text
      if name.strip.empty?
        alert(p_("Forum", "Thread name cannot be empty."))
        form.index = name_field
        form.focus
        next
      end
      next if block_given? && !yield(name)
      result = name
      form.resume
    end
    form.wait
    result
  end

  def forum_group_moderator?(group)
    group.role == 2 || (Session.moderator == 1 && group.recommended)
  end

  def forum_report_suggestion_name(code)
    return nil if code.to_s.empty?
    {
      "thread_delete" => p_("Forum", "Delete thread"),
      "thread_move" => p_("Forum", "Move thread"),
      "thread_rename" => p_("Forum", "Change thread title or tags"),
      "thread_close" => p_("Forum", "Close thread"),
      "thread_open" => p_("Forum", "Open thread"),
      "thread_move_and_close" => p_("Forum", "Move thread and close it"),
      "thread_move_and_open" => p_("Forum", "Move thread and open it"),
      "thread_offer" => p_("Forum", "Offer this thread to another group"),
      "post_delete" => p_("Forum", "Delete post"),
      "post_move" => p_("Forum", "Move post"),
      "post_edit" => p_("Forum", "Edit post")
    }.fetch(code.to_s, code.to_s)
  end

  def forum_report_status_name(status)
    case status.to_i
    when 1
      p_("Forum", "Accepted")
    when 2
      p_("Forum", "Rejected")
    else
      p_("Forum", "Solved")
    end
  end

  def forum_report_resolution_options
    [[2, p_("Forum", "Rejected")], [1, p_("Forum", "Accepted")]]
  end

  def post_question_button(questions)
    button = Button.new
    label = proc { button.label = questions.empty? ? p_("Forum", "Attach a question") : p_("Forum", "Edit attached question") }
    label.call
    button.on(:press) do
      question = edit_question_definition(questions.first)
      questions.replace([question]) if question
      label.call
      button.focus
    end
    button.bind_context do |menu|
      unless questions.empty?
        menu.option(p_("Forum", "Remove attached question")) do
          questions.clear if confirm(p_("Forum", "Are you sure you want to remove the attached question?"))
          label.call
        end
      end
    end
    button
  end

  def edit_question_definition(definition = nil)
    definition ||= { "text" => "", "answers" => [] }
    title = EditBox.new(p_("Forum", "Question"), text: definition["text"])
    title.max_length = 512
    answers = definition["answers"].map { |answer| answer.slice("id", "text") }
    list = ListBox.new(answers.map { |answer| answer["text"] }, header: p_("Forum", "Answers"))
    save = Button.new(_("Save"))
    cancel = Button.new(_("Cancel"))
    form = Form.new([title, list, save, cancel])
    snapshot = proc { { "text" => title.text, "answers" => answers } }
    original = JSON.parse(JSON.generate(snapshot.call))
    refresh = proc do |index = list.index|
      list.options = answers.map { |answer| answer["text"] }
      list.index = [[index, answers.size - 1].min, 0].max
      form.focus
    end
    edit = proc do |index|
      text = input_text(p_("Forum", "Answer"), text: answers[index]&.fetch("text").to_s,
        escapable: true, max_length: 256)
      if text != nil
        text = text.strip
        if text.empty?
          alert(p_("Forum", "Enter an answer."))
        else
          answers[index] = (answers[index] || {}).merge("text" => text)
        end
      end
      loop_update
      refresh.call(index)
    end
    list.bind_context do |menu|
      menu.option(p_("Forum", "Add an answer"), nil, "n") do
        if answers.size >= 20
          alert(p_("Forum", "A question can have at most 20 answers."))
        else
          edit.call(answers.size)
        end
      end
      unless answers.empty?
        menu.option(p_("Forum", "Edit answer"), nil, "e") { edit.call(list.index) }
        menu.option(p_("Forum", "Remove answer"), nil, :del) do
          if confirm(p_("Forum", "Are you sure you want to remove this answer?"))
            answers.delete_at(list.index)
          end
          refresh.call
        end
      end
    end
    loop do
      loop_update
      form.update
      if key_pressed?(:key_escape) || cancel.pressed?
        return nil if snapshot.call == original || confirm(p_("Forum", "Discard changes to the question?"))
        form.focus
      elsif save.pressed? || (key_held?(0x11) && key_pressed?(:key_enter))
        value = snapshot.call.merge("text" => title.text.strip)
        texts = answers.map { |answer| answer["text"] }
        if value["text"].empty? || answers.empty?
          alert(p_("Forum", "Enter a question and at least one answer."))
          form.focus
        elsif texts.map(&:downcase).uniq.size != texts.size
          alert(p_("Forum", "Answers must be different."))
          form.focus
        else
          return value
        end
      elsif form.fields[form.index] == list && key_pressed?(:key_enter) && !answers.empty?
        edit.call(list.index)
      end
    end
  ensure
    loop_update
  end

  def log_forum_error(error)

    details = [
      "#{error.class}: #{error.message}",
      ("code=#{error.code}" if error.respond_to?(:code) && error.code.to_s != ""),
      ("module=#{error.module_name}" if error.respond_to?(:module_name) && error.module_name.to_s != "")
    ].compact.join(", ")
    response = error.respond_to?(:response) ? error.response : nil
    if response != nil
      response_text = response.inspect
      response_text = response_text[0, 2000] + "..." if response_text.size > 2000
      details += ", response=#{response_text}"
    end
    Log.warning("Forum request failed: #{details}")
  rescue Exception => log_error
    Log.warning("Forum error logging failed: #{log_error.class}: #{log_error.message}")
  end
end

module ForumFeaturedThreads
  def featured_thread_definitions
    [
      [:thread_introductions, p_("Forum", "Introductions")],
      [:thread_hydepark, p_("Forum", "Off-topic discussion")],
      [:thread_moderation, p_("Forum", "Moderation announcements")],
      [:thread_welcome, p_("Forum", "Information for new members")]
    ]
  end

  def featured_threads_for(group, threads)
    featured_thread_definitions.filter_map do |field, label|
      thread_id = group.public_send(field).to_i
      thread = threads.to_a.find { |candidate| candidate.id == thread_id }
      next if thread == nil || thread.forum&.group&.id != group.id

      [field, label, thread]
    end
  end
end

class Scene_Forum
  include ForumSceneClient
  include ForumTemplatesScene

  def select_group_ban_expiry
    duration = select_action(
      [
        [:indefinite, p_("Ban", "Indefinitely")],
        [24 * 60 * 60, p_("Ban", "A day")],
        [3 * 24 * 60 * 60, p_("Ban", "Three days")],
        [7 * 24 * 60 * 60, p_("Ban", "A week")],
        [2 * 7 * 24 * 60 * 60, p_("Ban", "2 weeks")],
        [30 * 24 * 60 * 60, p_("Ban", "30 days")],
        [3 * 30 * 24 * 60 * 60, p_("Ban", "90 days")],
        [6 * 30 * 24 * 60 * 60, p_("Ban", "180 days")],
        [365 * 24 * 60 * 60, p_("Ban", "A year")],
        [5 * 365 * 24 * 60 * 60, p_("Ban", "5 years")]
      ],
      header: p_("Forum", "Ban duration"),
      start: :indefinite,
      cancel: nil
    )
    return nil if duration.nil?

    duration == :indefinite ? 0 : Time.now.to_i + duration
  end
  include ForumFeaturedThreads
  SORT_DEFAULT = "default"
  SORT_NAME_ASCENDING = "name_ascending"
  SORT_NAME_DESCENDING = "name_descending"
  SORT_UNREAD_ASCENDING = "unread_ascending"
  SORT_UNREAD_DESCENDING = "unread_descending"

  module StructureCache
    SessionEntry = Struct.new(:server, :auth, :structure, :request, :force_full)
    ReturnRefresh = Struct.new(:previous, :task)
    @mutex = Mutex.new

    def self.with_session
      @mutex.synchronize do
        server = EltenLink::Client.api_base_url
        auth = EltenLink::Client.session_auth_params
        if !@entry || @entry.server != server || @entry.auth != auth
          @entry = SessionEntry.new(server.dup.freeze, auth.transform_values { |value| value.dup.freeze }.freeze)
        end
        yield @entry
      end
    end

    # Preview only the exact, still reusable list from which this thread was opened.
    # The worker never publishes a result or interacts with a control.
    def self.refresh_on_return(thread, forum_id)
      entry, previous = with_session do |current|
        next if current.request || current.force_full || !current.structure&.reusable?
        next unless thread.forum&.id == forum_id && current.structure.threads.include?(thread)

        [current, current.structure]
      end
      return unless previous

      task = EltenAPI::Tasks.start do |token|
        EltenLink::Forum.structure(EltenLink::Client.new, session_auth: entry.auth,
          last_ident: previous.ident, last_cache: previous.raw_cache, previous: previous, cancellation_token: token)
      end
      ReturnRefresh.new(previous, task)
    rescue EltenAPI::Tasks::Busy
      nil
    end

    def self.accept_refresh(previous, outcome)
      with_session do |current|
        next if current.request || current.force_full || !current.structure.equal?(previous)
        next unless previous.reusable?
        next :error if outcome.error
        next unless outcome.value.reusable?

        current.structure = outcome.value
      end
    end

    def self.temporary_failure?(error)
      error.is_a?(EltenLink::Error) && %w[network_error timeout invalid_json invalid_response].include?(error.code.to_s)
    end

    def self.fetch(client, force_full: false, cached_forum_id: nil)
      request = Object.new
      entry, previous = with_session do |current|
        current.request = request
        current.force_full = true if force_full
        [current, current.force_full ? nil : current.structure]
      end
      loop do
        fresh = EltenLink::Forum.structure(client, session_auth: entry.auth,
          last_ident: previous&.ident, last_cache: previous&.raw_cache, previous: previous)

        with_session do |current|
          # HTTP may run another scene, log in a different user or start a newer refresh.
          return [nil, false] unless current.equal?(entry)
          return [current.structure, current.request.nil?] unless current.request.equal?(request)

          # An overlapping edit can invalidate a shared graph even after the GET returned.
          if fresh.reusable?
            current.structure = fresh
            current.force_full = false
            current.request = nil
            return [fresh, true]
          end
        end
      end
    rescue StandardError => error
      error_code = error.code.to_s if error.is_a?(EltenLink::Error)
      active, fallback = with_session do |current|
        owns_request = current.equal?(entry) && current.request.equal?(request)
        if owns_request && cached_forum_id && temporary_failure?(error)
          cached = current.structure if current.structure&.forums&.any? { |forum| forum.id == cached_forum_id }
        end
        [owns_request, cached]
      end
      if active && error_code != "cancelled"
        Log.error("Failed to load forum data: " + error.message)
        alert(p_("Forum", "Could not load forum data.")) unless fallback
      end
      with_session do |current|
        next [nil, false] unless current.equal?(entry)
        next [fallback, :cached] if fallback && current.request.equal?(request)

        [current.structure, current.request.nil?]
      end
    end

    def self.export(structure)
      # Callers may keep and edit these arrays or any nested value after this call.
      structure&.invalidate!
      structure ? structure.to_h : { "groups" => [], "forums" => [], "threads" => [], "url_templates" => {} }
    end
  end
  private_constant :StructureCache

  def self.forum_target(id)
    { "type" => "forum", "id" => id.to_i }
  end

  def self.mentions_target
    { "type" => "mentions" }
  end

  def self.group_reports_target(group_id, report_id=nil)
    { "type" => "group_reports", "groupid" => group_id.to_i, "reportid" => report_id.to_i }
  end

  def initialize(pre = nil, preparam = nil, cat = 0, query = "", tc=nil, tag=nil, return_scene: nil, preview_return: false)
    @pre = pre
    @preparam = preparam
    @lastlist = @cat = cat
    @query = query
    @grpindex ||= []
    @close=false
    @tc=tc
    @preview_return = preview_return
  @tag=tag
    @return_scene=return_scene
    end

  def forum_target?(target)
    target.is_a?(Hash) && target["type"].to_s == "forum" && target["id"].to_i.positive?
  end

  def mentions_target?(target)
    target.is_a?(Hash) && target["type"].to_s == "mentions"
  end

  def group_reports_target?(target)
    target.is_a?(Hash) && target["type"].to_s == "group_reports" && target["groupid"].to_i.positive?
  end

  def forum_target_id(target)
    target["id"].to_i
  end

  def forum_id?(value)
    value.is_a?(Integer) && value.positive?
  end

  def copy_forum_url_option(menu, type, id)
    template = StructureCache.with_session { |current| current.structure&.url_templates&.[](type) }
    url = EltenLink::Forum.url_from_template(template, id)
    return if url == nil
    menu.option(p_("Forum", "Copy URL"), nil, "c") do
      Clipboard.text = url
      alert(p_("Forum", "URL copied to clipboard"))
    end
  end

  def forum_new_status
    ListBox.item_status("listbox_itemnew", p_("Forum", "New")+":", p_("Forum", "New"))
  end

  def forum_solved_status
    ListBox.item_status("listbox_itemclosed", p_("Forum", "Solved"), p_("Forum", "Solved"))
  end

  def apply_forum_row_states(index, forum)
    @frmsel.clear_row_state(index)
    @frmsel.set_row_state(index, forum_new_status) if forum.posts - forum.readposts > 0
  end

  def apply_thread_row_states(index, thread, list_id=@forum)
    @thrsel.clear_row_state(index)
    @thrsel.set_row_state(index, forum_new_status) if thread.readposts < thread.posts and (list_id != -2 and list_id != -4 and list_id != -6 and list_id != -7)
  end

  def latest_activity_by
    activity = Hash.new(0)
    @threads.each do |thread|
      next unless thread.forum
      id = yield(thread.forum)
      activity[id] = thread.lastupdate if thread.lastupdate > activity[id]
    end
    activity
  end

  def activity_date(timestamp, translation_cache = {})
    format_localized_date(Time.at(timestamp), include_weekday: false, translation_cache: translation_cache) if timestamp.positive?
  end

  def forum_row_title(forum, group=@group)
    name_parts = [forum.fullname]
    if group == -5
      for g in @groups
        name_parts << " (#{g.name}) " if g.id == forum.group.id
      end
    end
    name_parts << forum_closed_command if forum.closed
    name_parts.size==1 ? name_parts[0] : EltenAPI::SpeechSequence.new(name_parts)
  end

  def thread_row_title(thread, list_id=@forum)
    name_parts = [thread.name+""]
    name_parts << forum_closed_command if thread.closed
    name_parts << forum_pinned_command if thread.pinned
    if list_id == -7 or list_id==-11
      mention = thread.mention
      name_parts << " . #{p_("Forum", "Mentioned by")}: #{mention.author} (#{mention.message})" if mention!=nil
    end
    if list_id == -1 or list_id == -3 or list_id == -6 or list_id == -7 or list_id == -10 or list_id == -12
      name_parts << " (#{thread.forum.fullname}, #{thread.forum.group.name})"
    end
    name_parts.size==1 ? name_parts[0] : EltenAPI::SpeechSequence.new(name_parts)
  end

  def refresh_forum_row(index=nil)
    index = @frmsel.index if index==nil && @frmsel!=nil
    return if @frmsel==nil || @sforums==nil || @sforums[index]==nil || @frmsel.rows[index]==nil
    @frmsel.rows[index][0] = forum_row_title(@sforums[index])
    apply_forum_row_states(index, @sforums[index])
    @frmsel.reload_row(index)
  end

  def refresh_thread_row(index=nil, list_id=@forum)
    index = @thrsel.index if index==nil && @thrsel!=nil
    return if @thrsel==nil || @sthreads==nil || @sthreads[index]==nil || @thrsel.rows[index]==nil
    @thrsel.rows[index][0] = thread_row_title(@sthreads[index], list_id)
    apply_thread_row_states(index, @sthreads[index], list_id)
    @thrsel.reload_row(index)
  end

  def mark_thread_read_locally(thread_id)
    thread_id = thread_id.to_i
    thread = @threads.find { |candidate| candidate.id == thread_id }
    return if thread == nil

    Scene_Forum.invalidate_structure!
    forum = thread.forum
    @threads.each { |candidate| candidate.readposts = candidate.posts if candidate.id == thread_id }
    @sthreads.each { |candidate| candidate.readposts = candidate.posts if candidate.id == thread_id }

    forum.readposts = @threads.select { |candidate| candidate.forum.id == forum.id }.map(&:readposts).sum
    forum.group.readposts = @forums.select { |candidate| candidate.group.id == forum.group.id }.map(&:readposts).sum

    @sthreads.each_with_index do |candidate, index|
      next if candidate.id != thread_id || @thrsel.rows[index] == nil

      @thrsel.rows[index][3] = "0"
      refresh_thread_row(index)
    end
  end

  def forum_closed_command
    EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemclosed", " "+p_("EAPI_Speech", "Closed")+" ", "⣏⣹⠉⢹", immediate: true)
  end

  def forum_pinned_command
    EltenAPI::SpeechCommands::SoundCommand.new("listbox_itempinned", " "+p_("EAPI_Speech", "Pinned")+" ", "⡠⠊⠑⢄", immediate: true)
  end
  
  def main
    unless Session.logged?
      @noteditable = true
    else
      @noteditable = false
    end
    cached_forum_id = @preparam if @tc && @pre == @tc.id && forum_id?(@preparam)
    if cached_forum_id && @preview_return
      @return_refresh = StructureCache.refresh_on_return(@tc, cached_forum_id)
    end
    if @return_refresh
      use_forum_structure(@return_refresh.previous)
      load_result = :preview
    else
      load_result = getcache(cached_forum_id: cached_forum_id)
    end
    return if $scene != self
    return $scene = (@return_scene || Scene_Main.new) unless load_result
    if @pre == nil
      if mentions_target?(@preparam)
        return threadsmain(-11)
      elsif forum_target?(@preparam)
        return threadsmain(forum_target_id(@preparam))
      elsif group_reports_target?(@preparam)
        return open_group_reports_target(@preparam)
      elsif @preparam.is_a?(Integer)
        if @preparam.positive? && LocalConfig["ForumDefaultToAllThreads", type: :bool] && (@query = @groups.find { |group| group.id == @preparam })
          usequery
          return threadsmain(-3)
        end
        return forumsmain(@preparam)
      else
      groupsmain(@cat)
      end
    else
      if forum_target?(@preparam) || forum_id?(@preparam) || @preparam == nil || @preparam == -5
        foll = false
        foll = true if @preparam == -5
        @frmindex = 0
        forum = if load_result == :cached
          cached_forum_id
        else
          @threads.find { |thread| thread.id == @pre }&.forum&.id
        end
        group = nil
        for tforum in @forums
          group = tforum.group.id if tforum.id == forum
        end
        group = -5 if @preparam == -5
        group = 0 if group == nil
        @grpsetindex = group if group > 0
        @grpindex[0] = 1 if @preparam == -5
        @frmsetid = forum
        @group = group
        threadsmain(forum, refresh_failed: load_result == :cached)
      else
        if @preparam == -3
          @grpindex[0] = @groups.size + 2
          @grpsetindex = @query.id if @query.is_a?(Struct_Forum_Group)
          usequery
        end
        threadsmain(@preparam)
      end
    end
  ensure
    cancel_return_refresh
  end
  
  def makesort(type,cat, sort)
LocalConfig["ForumSort"]=sort
if type==0
command=@grpsel.options[@grpsel.index]
@grpindex[type] = @grpsel.index
      return unless groupsload(cat)
@grpsel.index=@grpsel.options.find_index(command)||0
@grpsel.focus
else
command=@frmsel.options[@frmsel.index]
forumsload(cat)
@frmsel.index=@frmsel.options.find_index(command)||0
@frmsel.focus if type==1
@grpsetindex=@group
end
end

def forum_sort
LocalConfig["ForumSort", SORT_DEFAULT, type: :string]
end

def sortermenu(type, cat, menu)
sort = forum_sort
menu.submenu(p_("Forum", "Sort")) {|m|
m.option(p_("Forum", "Default")) {makesort(type,cat,SORT_DEFAULT)} if sort!=SORT_DEFAULT
m.option(p_("Forum", "By name (ascending)")) {makesort(type,cat,SORT_NAME_ASCENDING)} if sort!=SORT_NAME_ASCENDING
m.option(p_("Forum", "By name (descending)")) {makesort(type,cat,SORT_NAME_DESCENDING)} if sort!=SORT_NAME_DESCENDING
m.option(p_("Forum", "By unread posts (ascending)")) {makesort(type,cat,SORT_UNREAD_ASCENDING)} if sort!=SORT_UNREAD_ASCENDING
m.option(p_("Forum", "By unread posts (descending)")) {makesort(type,cat,SORT_UNREAD_DESCENDING)} if sort!=SORT_UNREAD_DESCENDING
}
end

  def groupsmain(type = -1, announce_header: true)
    type = (@lastlist || 0) if type == -1
    ll = @lastlist
    @lastlist = type
    index = 0
    @cat = type
    return unless groupsload(type, ll, announce_header: announce_header)
    if [4, 5].include?(type) && @sgroups.empty?
      alert(p_("Forum", "There are no moderated groups.")) if type == 5
      return groupsmain(0, announce_header: announce_header)
    end
    @grpsel.focus(announce_header: announce_header)
    loop do
      loop_update
      @grpsel.update
     LocalConfig["ForumColumnGroup"] = @grpsel.column if LocalConfig["ForumColumnGroup", type: :numeric] != @grpsel.column
      return $scene=Scene_Main.new if key_pressed?(:key_escape) and type==0
      return groupsmain(0, announce_header: false) if (key_pressed?(:key_escape) or (key_pressed?(:key_left) and !key_held?(0x10))) and type!=0
      break if $scene!=self
      if !@grpsel.options.empty? && (key_pressed?(:key_enter) || (key_pressed?(:key_right) && !key_held?(0x10)))
        list = @grpsel
        groupopen(list.index, type, announce_header: false)
        break if $scene != self
        list.focus if @grpsel.equal?(list)
      end
      break if $scene!=self
    end
  end
  
  def group_list_header(type)
    case type
    when 1 then p_("Forum", "Recently active groups")
    when 2 then p_("Forum", "Recommended groups")
    when 3 then p_("Forum", "Open groups")
    when 4 then p_("Forum", "Group invitations")
    when 5 then p_("Forum", "Moderated groups")
    when 6 then p_("Forum", "All groups")
    when 7 then p_("Forum", "Recently created groups")
    when 8 then p_("Forum", "Groups popular with my friends")
    when 9 then p_("Forum", "Threads offered to my groups")
    else p_("Forum", "Forum")
    end
  end

  def groupsload(type, ll=nil, announce_header: true)
    if ll==nil
      ll=@lastll
    else
      @lastll=ll
    end
    knownlanguages = (Session.languages||"").split(",").map{|lg|lg.upcase}
    pinned=[]
        pinned=LocalConfig["ForumGroupsPinned", [], type: :array_of_numerics] if holds_premiumpackage("courier")
    if @groups == nil || @forums == nil || @threads == nil
      $scene = Scene_Main.new
      return
    end
    @group_last_update = latest_activity_by { |forum| forum.group.id }
    case type
    when 0
      @grpindex.delete_at(-1) while @grpindex.size > 1
      @sgroups = []
      spgroups = []
      sgloc = false
      klangs=[]
      knownlanguages = Session.languages.split(",").map{|lg|lg.upcase}
      testing_group_id = EltenAPI::ServerData[:beta_testing_group_id]
      testing_group_id = nil unless testing_group_id.is_a?(Integer) && testing_group_id.positive?
      testing_group_id = nil unless [Elten.branch, get_updatesbranch].any? { |branch| %w[beta rc].include?(branch.to_s.downcase) }
      for g in @groups
        if g.role == 1 || g.role == 2 || g.id == testing_group_id
          @sgroups.push(g)
        end
        if !klangs.include?(g.lang[0..1].upcase) and knownlanguages.include?(g.lang[0..1].upcase) and g.recommended
          spgroups.push(g) if !@sgroups.include?(g)
          sgloc = true
          klangs.push(g.lang[0..1].upcase)
        end
      end
            @sgroups += spgroups
      @sgroups.sort! { |a, b|
      if forum_sort==SORT_DEFAULT
        x,y=@group_last_update[a.id],@group_last_update[b.id]
        x=1.0/0.0 if pinned.include?(a.id)
        y=1.0/0.0 if pinned.include?(b.id)
        y <=> x
      else
        groupsorter(a,b)
        end
      }
      @grpheadindex = 3
      grpselt = []
      for i in 0...@sgroups.size
        group = @sgroups[i]
        grpselt.push([group.name, group.forums.to_s, group.threads.to_s, group.posts.to_s, (group.posts - group.readposts).to_s])
      end
      forfol = @forums.find_all{|forum|forum.followed}.map{|forum|forum.id}
            flt = flr = flp = 0
      ft = fp = fr = 0
      fmt=fmp=fmr=0
      for thread in @threads
        if thread.followed
          ft += 1
          fp += thread.posts
          fr += thread.readposts
        end
        if thread.marked
          fmt += 1
          fmp += thread.posts
          fmr += thread.readposts
        end
        if forfol.include?(thread.forum.id)
          flt += 1
          flp += thread.posts
          flr += thread.readposts
        end
      end
      groupsrecommendedcnt = 0
      groupsopencnt = 0
      groupsinvitedcnt = 0
      groupsallcnt = 0
      groupsmoderatedcnt = 0
      @groups.each { |g|
        groupsrecommendedcnt += 1 if g.recommended
        groupsopencnt += 1 if g.open && g.public && !g.recommended && g.posts > 0
        groupsinvitedcnt += 1 if g.role == 5
        groupsallcnt += 1 if g.forums>0
        groupsmoderatedcnt += 1 if g.role == 2
      }
      ofs=0
      mygroups=@groups.find_all{|g|g.role==2}.map{|g|g.id}
      @threads.each{|t|ofs+=1 if t.offered!=0 && mygroups.include?(t.offered)}
      grpselt = [[np_("Forum", "Followed thread", "Followed threads", ft), nil, ft.to_s, fp.to_s, (fp - fr).to_s], [np_("Forum", "Followed forum", "Followed forums", forfol.size), forfol.size.to_s, flt.to_s, flp.to_s, (flp - flr).to_s],[np_("Forum", "Marked thread", "Marked threads", fmt), nil, fmt.to_s, fmp.to_s, (fmp - fmr).to_s]] + grpselt + [[p_("Forum", "Recently active groups")], [p_("Forum", "Recommended groups (%{count})")%{:count=>groupsrecommendedcnt.to_s}], [p_("Forum", "Open groups (%{count})")%{:count=>groupsopencnt.to_s}], [np_("Forum", "Awaiting group invitation", "Awaiting group invitations (%{count})", groupsinvitedcnt)%{:count=>groupsinvitedcnt.to_s}], [np_("Forum", "Moderated group", "Moderated groups (%{count})", groupsmoderatedcnt)%{:count=>groupsmoderatedcnt.to_s}], [p_("Forum", "All groups (%{count})")%{:count=>groupsallcnt.to_s}], [p_("Forum", "Recently created groups")], [p_("Forum", "Groups popular with my friends")], [p_("Forum", "Threads popular with my friends")], [p_("Forum", "Received mentions")], [np_("Forum", "Thread offered to my group", "Threads offered to my groups (%{count})", ofs)%{:count=>ofs.to_s}], [p_("Forum", "My threads")], [p_("Forum", "Search")]]
      grpselt[0] = [nil] if ft==0
      grpselt[1] = [nil] if forfol.size==0
      grpselt[2] = [nil] if fmt==0
      grpselt[@grpheadindex + @sgroups.size + 3] = [nil] if groupsinvitedcnt == 0
      grpselt[@grpheadindex + @sgroups.size + 4] = [nil] if groupsmoderatedcnt == 0
      grpselt[@grpheadindex + @sgroups.size + 10] = [nil] if ofs==0
      grpselh = [nil, p_("Forum", "Forums"), p_("Forum", "Threads"), p_("Forum", "posts"), p_("Forum", "Unread")]
      @grpindex[0] = @grpheadindex + @sgroups.size + (ll == 9 ? 10 : ll - 1) if ll > 0
      when       1 #Recently active
              @sgroups = []
      for g in @groups
        next if !LocalConfig['ForumShowUnknownLanguages', type: :bool] && knownlanguages.size>0 && !knownlanguages.include?(g.lang[0..1].upcase)
        next if g.hidden
        if (g.public || g.open) && g.posts > 0
          @sgroups.push(g)
        end
      end
      @sgroups.sort! { |a, b|
      x,y=@group_last_update[a.id],@group_last_update[b.id]
              y<=>x
      }
      @grpheadindex = 0
      grpselt = []
      for group in @sgroups
        grpselt.push([group.name, group.founder, group.description, group.forums.to_s, group.threads.to_s, group.posts.to_s, (group.posts - group.readposts).to_s])
      end
      grpselh = [nil, p_("Forum", "Administrator"), nil, p_("Forum", "Forums"), p_("Forum", "Threads"), p_("Forum", "posts"), p_("Forum", "Unread")]
    when 2 #Recommended
      @sgroups = []
      spgroups = []
      for g in @groups
        next if !LocalConfig['ForumShowUnknownLanguages', type: :bool] && knownlanguages.size>0 && !knownlanguages.include?(g.lang[0..1].upcase)
        if g.recommended
          if Configuration.language[0..1].downcase == g.lang.downcase
            @sgroups.push(g)
          else
            spgroups.push(g)
          end
        end
      end
      @sgroups += spgroups
      @sgroups.sort {|a,b| groupsorter(a,b)} if forum_sort!=SORT_DEFAULT
      @grpheadindex = 0
      grpselt = []
      for group in @sgroups
        grpselt.push([group.name + ": " + group.description, group.forums.to_s, group.threads.to_s, group.posts.to_s, (group.posts - group.readposts).to_s])
      end
      grpselh = [nil, p_("Forum", "Forums"), p_("Forum", "Threads"), p_("Forum", "posts"), p_("Forum", "Unread")]
    when 3 #Open
      @sgroups = []
      for g in @groups
        next if !LocalConfig['ForumShowUnknownLanguages', type: :bool] && knownlanguages.size>0 && !knownlanguages.include?(g.lang[0..1].upcase)
        next if g.hidden
        if g.open && g.public && !g.recommended && g.posts > 0
          @sgroups.push(g)
        end
      end
      @sgroups.sort! { |a, b|
      if @sort==0
        (b.posts * b.acmembers ** 2) <=> (a.posts * a.acmembers ** 2)
      else
        groupsorter(a,b)
      end
      }
      @grpheadindex = 0
      grpselt = []
      for group in @sgroups
        grpselt.push([group.name, group.founder, group.description, group.forums.to_s, group.threads.to_s, group.posts.to_s, (group.posts - group.readposts).to_s])
      end
      grpselh = [nil, p_("Forum", "Administrator"), nil, p_("Forum", "Forums"), p_("Forum", "Threads"), p_("Forum", "posts"), p_("Forum", "Unread")]
    when 4 #Invited
      @sgroups = []
      for g in @groups
        if g.role == 5
          @sgroups.push(g)
        end
      end
      @sgroups.sort! {|a,b|
      if forum_sort==SORT_DEFAULT
      (b.posts * b.acmembers ** 2) <=> (a.posts * a.acmembers ** 2)
    else
      groupsorter(a,b)
      end
      }
      @grpheadindex = 0
      grpselt = []
      for group in @sgroups
        grpselt.push([group.name, group.founder, group.description, group.forums.to_s, group.threads.to_s, group.posts.to_s, (group.posts - group.readposts).to_s])
      end
      grpselh = [nil, p_("Forum", "Administrator"), nil, p_("Forum", "Forums"), p_("Forum", "Threads"), p_("Forum", "posts"), p_("Forum", "Unread")]
    when 5 #Moderated
      @sgroups = []
      for g in @groups
        if g.role == 2
          @sgroups.push(g)
        end
      end
      @sgroups.sort! { |a, b|
      if forum_sort==SORT_DEFAULT
        (b.posts * b.acmembers ** 2) <=> (a.posts * a.acmembers ** 2)
      else
        groupsorter(a,b)
        end
        }
      @grpheadindex = 0
      grpselt = []
      for group in @sgroups
        grpselt.push([group.name, group.founder, group.forums.to_s, group.threads.to_s, group.posts.to_s, (group.posts - group.readposts).to_s])
      end
      grpselh = [nil, p_("Forum", "Administrator"), p_("Forum", "Forums"), p_("Forum", "Threads"), p_("Forum", "posts"), p_("Forum", "Unread")]
    when 6 #All
      @sgroups = []
      for g in @groups
        next if !LocalConfig['ForumShowUnknownLanguages', type: :bool] && knownlanguages.size>0 && !knownlanguages.include?(g.lang[0..1].upcase)
        if g.forums > 0
          @sgroups.push(g)
        end
      end
      @sgroups.sort! { |a, b|
      if forum_sort==SORT_DEFAULT
      (b.posts * b.acmembers ** 2) <=> (a.posts * a.acmembers ** 2)
    else
      groupsorter(a,b)
      end
      }
      @grpheadindex = 0
      grpselt = []
      for group in @sgroups
        grpselt.push([group.name, group.founder, group.description, group.forums.to_s, group.threads.to_s, group.posts.to_s, (group.posts - group.readposts).to_s])
      end
      grpselh = [nil, p_("Forum", "Administrator"), nil, p_("Forum", "Forums"), p_("Forum", "Threads"), p_("Forum", "posts"), p_("Forum", "Unread")]
    when 7 #Recently created
      @sgroups = []
      for g in @groups
        next if !LocalConfig['ForumShowUnknownLanguages', type: :bool] && knownlanguages.size>0 && !knownlanguages.include?(g.lang[0..1].upcase)
        next if g.hidden
        if g.forums > 0
          @sgroups.push(g)
        end
      end
      @sgroups.sort! { |a, b| b.created<=> a.created}
      @grpheadindex = 0
      grpselt = []
      for group in @sgroups
        grpselt.push([group.name, group.founder, group.description, group.forums.to_s, group.threads.to_s, group.posts.to_s, (group.posts - group.readposts).to_s])
      end
      grpselh = [nil, p_("Forum", "Administrator"), nil, p_("Forum", "Forums"), p_("Forum", "Threads"), p_("Forum", "posts"), p_("Forum", "Unread")]
    when 8 #Popular
      grp = forum_fetch([], nil) { EltenLink::Forum.popular_groups(elten_link, threads: @threads) }
      @sgroups = []
        for l in grp
          g = nil
          @groups.each { |r| g = r if r.id == l.to_i }
          if g!=nil
            next if !LocalConfig['ForumShowUnknownLanguages', type: :bool] && knownlanguages.size>0 && !knownlanguages.include?(g.lang[0..1].upcase)
            next if g.hidden
          @sgroups.push(g) if g.forums>0
          end
        end
      if @sgroups.empty?
        alert(p_("Forum", "No groups popular with your friends"))
        groupsmain(0, announce_header: announce_header)
        return
      end
      @grpheadindex = 0
      grpselt = []
      for group in @sgroups
        grpselt.push([group.name, group.founder, group.description, group.forums.to_s, group.threads.to_s, group.posts.to_s, (group.posts - group.readposts).to_s])
      end
      grpselh = [nil, p_("Forum", "Administrator"), nil, p_("Forum", "Forums"), p_("Forum", "Threads"), p_("Forum", "posts"), p_("Forum", "Unread")]
    when 9 # Thread offers by destination group
      offers = @threads.select { |thread| thread.offered > 0 }.group_by(&:offered)
      @sgroups = @groups.select { |group| group.role == 2 && offers.key?(group.id) }
      @sgroups.sort! { |a, b| polsorter(a.name, b.name) }
      @grpheadindex = 0
      grpselt = @sgroups.map { |group| [group.name, offers[group.id].size.to_s] }
      grpselh = [nil, p_("Forum", "Threads")]
      @group_last_update = offers.transform_values { |threads| threads.map(&:lastupdate).max }
    end
    if @grpsetindex != nil
      for i in 0...@sgroups.size
        @grpindex[type] = i + @grpheadindex if @sgroups[i].id == @grpsetindex
      end
    end
        @grpsetindex = nil
    grpselh << p_("Forum", "Last activity")
    @sgroups.each_with_index do |group, i|
      grpselt[@grpheadindex + i] << activity_date(@group_last_update[group.id])
    end
    column = LocalConfig["ForumColumnGroup", type: :numeric] || 0
    @grpsel = TableBox.new(grpselh, grpselt, index: @grpindex[type], header: group_list_header(type), column: column)
    @grpsel.trigger(:move)
    @grpsel.bind_context(p_("Forum", "Forum")) do |menu|
      if type == 9
        menu.option(p_("Forum", "Open")) { groupopen(@grpsel.index, type) } unless @sgroups.empty?
        menu.option(_("Refresh"), nil, "r") do
          group_id = @sgroups[@grpsel.index]&.id
          next unless getcache
          @grpsetindex = group_id
          groupsload(type)
          @grpsel.focus
        end
      else
        context_groups(menu, type)
      end
    end
    return [@sgroups, @grpheadindex]
  end
  
  def groupsorter(a,b)
    result=0
    sort = forum_sort
    case sort
    when SORT_NAME_ASCENDING, SORT_NAME_DESCENDING
      result=polsorter(a.name,b.name)
      when SORT_UNREAD_ASCENDING, SORT_UNREAD_DESCENDING
        result=(a.posts-a.readposts)<=>(b.posts-b.readposts)
  else
    result=1
  end
result*=-1 if sort.end_with?("_descending")
return result
    end

  def groupopen(index, type, allThreads=nil, announce_header: true)
    @grpindex[type] = index
    @group=nil
    if type == 9
      @query = @sgroups[index]
      return threadsmain(-12, announce_header: announce_header) if @query
      return
    end
    category_offset = index - (@grpheadindex + @sgroups.size)
    if index == @grpheadindex - 3
      return threadsmain(-1, announce_header: announce_header)
    elsif index == @grpheadindex - 2
      return forumsmain(-5, announce_header: announce_header)
    elsif index == @grpheadindex - 1
      return threadsmain(-10, announce_header: announce_header)
    elsif (0...8).cover?(category_offset)
      return groupsmain(category_offset + 1, announce_header: announce_header)
    elsif category_offset == 8
      return threadsmain(-8, announce_header: announce_header)
    elsif category_offset == 9
      return threadsmain(-11, announce_header: announce_header)
    elsif category_offset == 10
      return groupsmain(9, announce_header: announce_header)
    elsif category_offset == 11
      return threadsmain(-9, announce_header: announce_header)
    elsif category_offset == 12
      @query = searcher_getquery
      if @query != nil
        usequery
        return threadsmain(-3)
      end
    else
      allThreads = LocalConfig["ForumDefaultToAllThreads", type: :bool] if allThreads.nil?
      g = @sgroups[index - @grpheadindex]
      group_table = @grpsel
      group_row = group_table.rows[index]
      if g.role == 5 && !allThreads
        announce_header = true
        choice = selector(
          [p_("Forum", "Browse"), p_("Forum", "Accept invitation"), p_("Forum", "Decline invitation"), _("Cancel")],
          header: p_("Forum", "Invitation to %{groupname}") % { groupname: g.name },
          cancel_index: 3, flags: ListBox::Flags::AnyDir
        )
        case choice
        when 0
          return alert(p_("Forum", "Accept the invitation to browse this private group.")) unless g.public
        when 1, 2
          return respond_to_group_invitation(g, type, accept: choice == 1)
        else
          return
        end
      end
      if g.hasnewmotd && (g.role == 1 || g.role == 2)
        groupmotddlg(g, false)
        announce_header = true
      end
      if g.role == 1 or g.role == 2 or g.public
        if allThreads
          @query = g
          usequery
          threadsmain(-3, announce_header: announce_header)
        else
          forumsmain(g.id, announce_header: announce_header)
        end
        # Returning through groupsmain can replace the table while this call is still active.
        if @grpsel.equal?(group_table) && group_table.rows[index].equal?(group_row) && group_row && group_row.size >= 2
          unread = (g.posts - g.readposts).to_s
          if group_row[-2] != unread
            group_row[-2] = unread
            group_table.reload_row(index)
          end
        end
      else
        alert(p_("Forum", "You cannot access this group."))
      end
    end
  end

  def respond_to_group_invitation(group, type, accept:)
    return unless group.role == 5

    if accept
      return unless canjoin(group)
      return unless forum_attempt { group.role = EltenLink::Forum.join_group(elten_link, group_id: group.id) }
      Scene_Forum.invalidate_structure!
      alert(group.role == 4 ? p_("Forum", "Request sent") : p_("Forum", "You've just joined the group"))
    else
      return unless forum_attempt { EltenLink::Forum.leave_group(elten_link, group_id: group.id) }
      Scene_Forum.invalidate_structure!
      group.role = 0
      alert(p_("Forum", "Invitation declined"))
    end

    @grpindex[type] = @grpsel.index
    @grpsetindex = group.id
    getcache
    @grpsel.focus if groupsload(type)
  end

  def context_groups(menu, type)
    menu.option(p_("Forum", "Open")) {
      groupopen(@grpsel.index, type)
    }
    if type == 0
      thread_scope = case @grpsel.index
      when @grpheadindex - 3
        @threads.select(&:followed)
      when @grpheadindex - 2
        followed_forum_ids = @forums.select(&:followed).map(&:id)
        @threads.select { |thread| followed_forum_ids.include?(thread.forum.id) }
      when @grpheadindex - 1
        @threads.select(&:marked)
      end
      if thread_scope != nil
        menu.option(p_("Forum", "Search"), nil, "f") {
          open_forum_search(thread_scope, @grpsel)
        }
      end
    end
    if @grpsel.index == @grpheadindex + @sgroups.size + 9
      menu.option(p_("Forum", "Add received mentions to quick actions"), nil, "q") {
        if QuickActions.create(Scene_Forum, p_("Forum", "Received mentions"), [nil, Scene_Forum.mentions_target])
          alert(p_("Forum", "Received mentions added to quick actions"), false)
        else
          alert(_("Error"))
        end
      }
    end
    if @grpsel.index >= @grpheadindex and @grpsel.index < @grpheadindex + @sgroups.size
      g = @sgroups[@grpsel.index - @grpheadindex]
      copy_forum_url_option(menu, "group", g.id)
      label = LocalConfig["ForumDefaultToAllThreads", type: :bool] ? p_("Forum", "Show forums") : p_("Forum", "Show all threads")
      menu.option(label, nil, :shift_enter) {
        groupopen(@grpsel.index, type, !LocalConfig["ForumDefaultToAllThreads", type: :bool], announce_header: false)
      }
      default_label = LocalConfig["ForumDefaultToAllThreads", type: :bool] ? p_("Forum", "Set forums as the default view") : p_("Forum", "Set all threads as the default view")
      menu.option(default_label) {
        LocalConfig["ForumDefaultToAllThreads"] = !LocalConfig["ForumDefaultToAllThreads", type: :bool]
        alert(_("Saved"))
      }
      featured_threads = featured_threads_for(g, @threads)
      if featured_threads.any?
        menu.submenu(p_("Forum", "Featured threads")) do |submenu|
          featured_threads.each do |_field, label, thread|
            submenu.option("#{label}: #{thread.name} (#{thread.forum.fullname})") do
              $scene = Scene_Forum_Thread.new(thread)
            end
          end
        end
      end
      if Session.logged?
        pinned=LocalConfig["ForumGroupsPinned", [], type: :array_of_numerics]
          s=p_("Forum", "Pin this group")
          s=p_("Forum", "Unpin this group") if pinned.include?(g.id)
          menu.option(s, nil, "p") {
          next unless pinned.include?(g.id) || requires_premiumpackage("courier")
          if pinned.include?(g.id)
            pinned.delete(g.id)
          else
            pinned.push(g.id)
          end
          LocalConfig['ForumGroupsPinned']=pinned
          if pinned.include?(g.id)
            alert(p_("Forum", "Group has been pinned"))
          else
            alert(p_("Forum", "Group has been unpinned"))
            end
          }
        end
        menu.option(p_("Forum", "Search"), nil, "f") {
        @query=searcher_getquery(@sgroups[@grpsel.index - @grpheadindex])
        if @query != nil
        usequery
        threadsmain(-3)
      else
        @grpsel.focus
      end
        }
        if @sgroups[@grpsel.index - @grpheadindex].blog!=nil && @sgroups[@grpsel.index - @grpheadindex].blog!=""
          menu.option(p_("Forum", "Group blog"), nil, "b") {
          insert_scene(Scene_Blog_Main.new(@sgroups[@grpsel.index - @grpheadindex].blog, 0, Scene_Main.new))
          }
          end
      menu.option(p_("Forum", "Group summary"), nil, "d") {
        g = @sgroups[@grpsel.index - @grpheadindex]
        s = g.name + "\r\n\n"
        s += p_("Forum", "Language") + ": " + g.lang + "\n"
        type=p_("Forum", "Hidden")
        type=p_("Forum", "Public") if g.public
        jointype=""
        if !g.public
          if !g.open
            jointype=p_("Forum", "closed (only invited users can join)")
          else
            jointype=p_("Forum", "Moderated (everyone can request)")
          end
        else
          if !g.open
            jointype=p_("Forum", "Moderated (everyone can request)")
          else
            jointype=p_("Forum", "open (everyone can join)")
            end
          end
          if g.recommended
            type=p_("Forum", "Recommended")
            end
        s+=p_("Forum", "Group type")+": "+type+"\n"
        s+=p_("Forum", "Group join type")+": "+jointype+"\n"
        s += p_("Forum", "Members") + ": " + g.acmembers.to_s + "\n"
        s += p_("Forum", "Founder") + ": " + g.founder + "\n"
        if g.created > 0
          t = Time.at(g.created)
          s += p_("Forum", "Founded on") + ": " + format_date(t, true) + "\n"
        end
        last_activity = activity_date(@group_last_update[g.id])
        s += p_("Forum", "Last activity") + ": " + last_activity + "\n" if last_activity
        acs = forum_fetch([], nil) { EltenLink::Forum.group_most_active_members(elten_link, group_id: g.id) }
        s += p_("Forum", "The most active members") + ": " + acs.map { |x| x.to_s.delete("\r\n") }.join(", ") + "\n" if acs.size > 0
        s += "\r\n\n"
        group_size = forum_fetch(nil, nil) { EltenLink::Forum.group_size(elten_link, group_id: g.id) }
        if group_size != nil
          s += p_("Forum", "Group size") + "\n"
          {
            p_("Forum", "Audio posts") => group_size.audio,
            p_("Forum", "Attachments") => group_size.attachments,
            p_("Forum", "Text") => group_size.text,
            p_("Forum", "Overall size") => group_size.total
          }.each do |label, size|
            a = size.to_i
            if a > 0
              s += label + ": "
              if a >= 1048576
                s += ((a / 1048576.0 * 10.0).round / 10.0).to_s + "MB"
              elsif a < 1048576 and a >= 1024
                s += ((a / 1024.0 * 10.0).round / 10.0).to_s + "kB"
              else
                s += a.to_s + "B"
              end
              s += "\n"
            end
          end
        end
        s += "\n\n" + g.description if g.description != nil && g.description != ""
        input_text(p_("Forum", "Group summary"), flags: EditBox::Flags::ReadOnly, text: s, escapable: true)
        loop_update
      }
      if @sgroups[@grpsel.index - @grpheadindex].hasregulations or @sgroups[@grpsel.index - @grpheadindex].role==2
                s=p_("Forum", "Group rules")
        s=p_("Forum", "Edit group rules") if @sgroups[@grpsel.index - @grpheadindex].role==2
              menu.option(s) {
              groupregulationsdlg(@sgroups[@grpsel.index - @grpheadindex])
              }
            end
if (((@sgroups[@grpsel.index - @grpheadindex].role==1 || (@sgroups[@grpsel.index - @grpheadindex].public && @sgroups[@grpsel.index - @grpheadindex].open)) && @sgroups[@grpsel.index - @grpheadindex].showpostreports>0) || @sgroups[@grpsel.index - @grpheadindex].role==2) && @sgroups[@grpsel.index - @grpheadindex].allowpostreporting            
            menu.option(p_("Forum", "Show reported posts")) {
            groupreports(@sgroups[@grpsel.index - @grpheadindex])
            }
            end
      if forum_group_moderator?(g)
        menu.option(p_("Forum", "Trash")) {
          $scene = Scene_Forum_Trash.new(g, self)
        }
      end
            if @sgroups[@grpsel.index - @grpheadindex].hasmotd or @sgroups[@grpsel.index - @grpheadindex].role==2
                s=p_("Forum", "Message of the day")
        s=p_("Forum", "Edit message of the day") if @sgroups[@grpsel.index - @grpheadindex].role==2
              menu.option(s, nil, "g") {
              groupmotddlg(@sgroups[@grpsel.index - @grpheadindex])
              }
              end
      menu.option(p_("Forum", "Group members"), nil, "m") {
        groupmembers(@sgroups[@grpsel.index - @grpheadindex])
      }
      if g.role == 5
        menu.option(p_("Forum", "Accept invitation"), nil, "j") do
          confirm(p_("Forum", "Accept the invitation to %{groupname}?") % { groupname: g.name }) do
            respond_to_group_invitation(g, type, accept: true)
          end
        end
        menu.option(p_("Forum", "Decline invitation"), nil, "l") do
          confirm(p_("Forum", "Decline the invitation to %{groupname}?") % { groupname: g.name }) do
            respond_to_group_invitation(g, type, accept: false)
          end
        end
      end
      s = ""
      s = p_("Forum", "Join") if @sgroups[@grpsel.index - @grpheadindex].role == 0 and @sgroups[@grpsel.index - @grpheadindex].open and @sgroups[@grpsel.index - @grpheadindex].public
      s = p_("Forum", "Request to join this group") if @sgroups[@grpsel.index - @grpheadindex].role == 0 && ((@sgroups[@grpsel.index - @grpheadindex].public && !@sgroups[@grpsel.index - @grpheadindex].open) || (@sgroups[@grpsel.index - @grpheadindex].open && !@sgroups[@grpsel.index - @grpheadindex].public))
      if s != ""
        menu.option(s, nil, "j") {
        if canjoin(@sgroups[@grpsel.index - @grpheadindex])
          if @sgroups[@grpsel.index - @grpheadindex].role == 0 && ((@sgroups[@grpsel.index - @grpheadindex].public && !@sgroups[@grpsel.index - @grpheadindex].open) || (@sgroups[@grpsel.index - @grpheadindex].open && !@sgroups[@grpsel.index - @grpheadindex].public))
            s = p_("Forum", "Do you want to request to join %{groupname}?")
          else
            s = p_("Forum", "Are you sure you want to join %{groupname}?")
          end
          confirm(s%{ :groupname => @sgroups[@grpsel.index - @grpheadindex].name }) {
            if forum_attempt(nil) {
              EltenLink::Forum.join_group(elten_link, group_id: @sgroups[@grpsel.index - @grpheadindex].id)
            }
              if @sgroups[@grpsel.index - @grpheadindex].role == 0 && ((@sgroups[@grpsel.index - @grpheadindex].public && !@sgroups[@grpsel.index - @grpheadindex].open) || (@sgroups[@grpsel.index - @grpheadindex].open && !@sgroups[@grpsel.index - @grpheadindex].public))
                @sgroups[@grpsel.index - @grpheadindex].role = 4
                Scene_Forum.invalidate_structure!
                alert(p_("Forum", "Request sent"))
              else
                @sgroups[@grpsel.index - @grpheadindex].role = 1
                Scene_Forum.invalidate_structure!
                alert(p_("Forum", "You've just joined the group"))
              end
            end
          }
          end
          @grpsel.focus
        }
      end
      if @sgroups[@grpsel.index - @grpheadindex].role == 1 or @sgroups[@grpsel.index - @grpheadindex].role == 2 or @sgroups[@grpsel.index-@grpheadindex].public or @sgroups[@grpsel.index-@grpheadindex].open
        menu.option(p_("Forum", "Add this group to quick actions"), nil, "q") {
        if QuickActions.create(Scene_Forum, @sgroups[@grpsel.index-@grpheadindex].name+" (#{p_("Forum", "Group")})", [nil, @sgroups[@grpsel.index-@grpheadindex].id])
          alert(p_("Forum", "Group added to quick actions"), false)
        else
          alert(_("Error"))
        end
        }
        end
      s = ""
      s = p_("Forum", "Leave") if (@sgroups[@grpsel.index - @grpheadindex].role == 1 or @sgroups[@grpsel.index - @grpheadindex].role == 2 or @sgroups[@grpsel.index - @grpheadindex].role == 4) and @sgroups[@grpsel.index - @grpheadindex].founder != Session.name
      if s != ""
        menu.option(s, nil, "l") {
          confirm(p_("Forum", "Are you sure you want to leave %{groupname}?")%{ :groupname => @sgroups[@grpsel.index - @grpheadindex].name }) {
            if forum_attempt(nil) {
              EltenLink::Forum.leave_group(elten_link, group_id: @sgroups[@grpsel.index - @grpheadindex].id)
            }
              alert(p_("Forum", "You've just left the group"))
              Scene_Forum.invalidate_structure!
              @sgroups[@grpsel.index - @grpheadindex].role = 0
            end
          }
          @grpsel.focus
        }
      end
            menu.option(p_("Forum", "Mark this group as read"), nil, "w") {
                    if @sgroups[@grpsel.index-@grpheadindex].posts - @sgroups[@grpsel.index-@grpheadindex].readposts < 100 or confirm(p_("Forum", "All posts in this group will be marked as read. Are you sure you want to continue?"))
          if forum_attempt(nil) {
            EltenLink::Forum.mark_group_as_read(elten_link, group_id: @sgroups[@grpsel.index-@grpheadindex].id)
          }
            Scene_Forum.invalidate_structure!
            for t in @threads
              t.readposts = t.posts if t.forum.group.id == @sgroups[@grpsel.index-@grpheadindex].id
            end
            for f in @forums
              f.readposts=f.posts if f.group.id==@sgroups[@grpsel.index-@grpheadindex].id
              end
            @sgroups[@grpsel.index-@grpheadindex].readposts = @sgroups[@grpsel.index-@grpheadindex].posts
            @grpsel.rows[@grpsel.index][-2]="0"
            @grpsel.reload_row(@grpsel.index)
            alert(p_("Forum", "The group has been marked as read."))
          end
        end
      }
      if @sgroups[@grpsel.index - @grpheadindex].founder == Session.name
        menu.option(p_("Forum", "Edit group"), nil, "e") {
          g = @sgroups[@grpsel.index - @grpheadindex]
                    $scene = Scene_Forum_GroupSettings.new(g, $scene)
        }
      menu.option(p_("Forum", "Administrative log")) {
      g = @sgroups[@grpsel.index - @grpheadindex]
      grouplog(g)
      @grpsel.focus
      }
        end
      if @sgroups[@grpsel.index - @grpheadindex].forums == 0 and @sgroups[@grpsel.index - @grpheadindex].founder == Session.name
        menu.option(p_("Forum", "Delete group")) {
          confirm(p_("Forum", "Are you sure you want to delete %{groupname}?")%{ :groupname => @sgroups[@grpsel.index - @grpheadindex].name }) {
          if forum_attempt(nil) {
            EltenLink::Forum.delete_group(elten_link, group_id: @sgroups[@grpsel.index - @grpheadindex].id)
          }
              alert(p_("Forum", "Group has been deleted"))
            end
            getcache
            groupsmain(type)
          }
        }
      end
    end
    if Session.languages!=nil && Session.languages.size>0
      s=p_("Forum", "Show groups in unknown languages")
      s=p_("Forum", "Hide groups in unknown languages") if LocalConfig['ForumShowUnknownLanguages', type: :bool]
      menu.option(s) {
      LocalConfig['ForumShowUnknownLanguages'] = !LocalConfig['ForumShowUnknownLanguages', type: :bool]
      getcache
      groupsmain
      }
      end
    sortermenu(0, type, menu)
    if Session.logged?
    menu.option(p_("Forum", "New group"), nil, "n") {
      newgroup
    }
    end
    menu.option(_("Refresh"), nil, "r") {
      @grpindex[type] = @grpsel.index
      next unless getcache
      groupsmain
    }
  end
  
  def groupmotd(group)
    text = forum_fetch("", nil) { EltenLink::Forum.group_motd(elten_link, group_id: group.id) }
    update_group_motd_state_locally(group, has_motd: true, has_new_motd: false) if text != ""
    return text
    end

  def update_group_motd_state_locally(group, has_motd:, has_new_motd:)
    group_id = group.id.to_i
    groups = [group]
    groups.concat(@groups.to_a)
    groups.concat(@sgroups.to_a)
    groups.concat(@forums.to_a.map { |forum| forum.group })
    groups.concat(@threads.to_a.map { |thread| thread.forum.group })
    groups.concat(@sthreads.to_a.map { |thread| thread.forum.group })
    changed = false
    groups.compact.each do |candidate|
      next if candidate.id.to_i != group_id
      next if candidate.hasmotd == has_motd && candidate.hasnewmotd == has_new_motd

      Scene_Forum.invalidate_structure! unless changed
      changed = true
      candidate.hasmotd = has_motd
      candidate.hasnewmotd = has_new_motd
    end
  end

def groupmotddlg(group, editable=true)
motd = groupmotd(group)
      fields=[
            EditBox.new((p_("Forum", "Message of the day of group %{groupname}")%{:groupname=>group.name}), type: ((group.role==2)?(EditBox::Flags::MultiLine):(EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly)), text: motd),
            Button.new(_("Save")),
            Button.new((group.role==2 && editable!=false)?_("Cancel"):_("OK"))
            ]
            fields[1]=nil if group.role!=2 or editable==false
            form=Form.new(fields)
            loop do
              loop_update
              form.update
              break if key_pressed?(:key_escape) or form.fields[2].pressed?
              if form.fields[1]!=nil && form.fields[1].pressed?
                text = form.fields[0].text
                if forum_attempt(nil) {
                  EltenLink::Forum.update_group_motd(elten_link, group_id: group.id, text: text)
                }
                  has_motd = text != ""
                  update_group_motd_state_locally(group, has_motd: has_motd, has_new_motd: has_motd)
                  alert(p_("Forum", "Message of the day updated"))
                                  break
                end
                end
              end
end

  def groupregulationsdlg(group)
    regs = groupregulations(group)
    return if regs.nil?
      fields=[
            EditBox.new((p_("Forum", "Rules of group %{groupname}")%{:groupname=>group.name}), type: ((group.role==2)?(EditBox::Flags::MultiLine):(EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly)), text: regs),
            Button.new(_("Save")),
            Button.new(_("Cancel"))
            ]
            fields[1]=nil if group.role!=2
            form=Form.new(fields)
            loop do
              loop_update
              form.update
              break if key_pressed?(:key_escape) or form.fields[2].pressed?
              if form.fields[1]!=nil && form.fields[1].pressed?
                if forum_attempt(nil) {
                  EltenLink::Forum.update_group_regulations(elten_link, group_id: group.id, text: form.fields[0].text)
                }
                  alert(p_("Forum", "Rules updated"))
                                  break
                end
                end
              end
            end
            
            def forum_report_suggestion_details(report)
              flags=report.suggestion_flags.to_h
              details=[]
              case report.suggestion
              when "thread_move", "thread_move_and_close", "thread_move_and_open"
                forum=@forums.to_a.find { |candidate| candidate.id==flags["forum"].to_i }
                destination=forum==nil ? flags["forum"].to_s : forum.fullname
                details.push(p_("Forum", "Destination forum: %{forum}")%{ forum: destination })
              when "thread_offer"
                group=@groups.to_a.find { |candidate| candidate.id==flags["group"].to_i }
                destination=group==nil ? flags["group"].to_s : group.name
                details.push(p_("Forum", "Destination group: %{group}")%{ group: destination })
              when "post_move"
                thread=@threads.to_a.find { |candidate| candidate.id==flags["destination_thread"].to_i }
                destination=thread==nil ? flags["destination_thread"].to_s : "#{thread.name} (#{thread.forum.fullname})"
                details.push(p_("Forum", "Destination thread: %{thread}")%{ thread: destination })
              when "thread_rename"
                details.push(p_("Forum", "New thread name: %{name}")%{ name: flags["name"].to_s })
              when "post_edit"
                details.push(p_("Forum", "New post content:\n%{content}")%{ content: flags["text"].to_s })
              end
              if report.suggestion.to_s.start_with?("post_") && report.suggestion_range.to_s!=""
                details.push(p_("Forum", "Posts: %{posts}")%{ posts: report.suggestion_range })
              end
              details.join("\n")
            end

            def forum_report_details(report)
              details=[]
              report_reason=report.content.to_s.empty? ? p_("Forum", "Not provided") : report.content.to_s
              original_post=report.postvalue.to_s.empty? ? p_("Forum", "Not available") : report.postvalue.to_s
              details.push(p_("Forum", "Reported by: %{user}")%{ user: report.user })
              details.push(p_("Forum", "Reported at: %{date}")%{ date: format_date(report.creationtime) })
              details.push(p_("Forum", "Report reason:\n%{reason}")%{ reason: report_reason })
              details.push(p_("Forum", "Original post:\n%{post}")%{ post: original_post })
              details.push(p_("Forum", "Status: %{status}")%{ status: report.solved ? p_("Forum", "Resolved") : p_("Forum", "Unresolved") })
              if report.solved
                details.push(p_("Forum", "Resolution: %{resolution}")%{ resolution: forum_report_status_name(report.status) })
                details.push(p_("Forum", "Resolved by: %{moderator}")%{ moderator: report.moderator }) if !report.moderator.to_s.empty?
                details.push(p_("Forum", "Resolved at: %{date}")%{ date: format_date(report.solutiontime) }) if report.solutiontime!=nil
                details.push(p_("Forum", "Moderator response:\n%{response}")%{ response: report.reason }) if !report.reason.to_s.empty?
              end
              action=forum_report_suggestion_name(report.suggestion)
              if action==nil
                details.push(p_("Forum", "Suggested action: None"))
              else
                details.push(p_("Forum", "Suggested action: %{action}")%{ action: action })
                action_details=forum_report_suggestion_details(report)
                details.push(p_("Forum", "Suggested action details:\n%{details}")%{ details: action_details }) if !action_details.empty?
                if report.solved
                  performed=report.suggestion_used ? _("Yes") : _("No")
                  details.push(p_("Forum", "Suggested action performed: %{performed}")%{ performed: performed })
                end
              end
              details.join("\n\n")
            end

            def show_group_report_details(report)
              input_text(p_("Forum", "Report details"), flags: EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly, text: forum_report_details(report), escapable: true)
            end

            def activate_group_report(group, report)
              return false if report==nil
              if group.role==2 && !report.solved
                groupreportresolver(group, report)
                true
              else
                show_group_report_details(report)
                false
              end
            end

            def open_group_reports_target(target)
              group=@groups.to_a.find{|candidate|candidate.id==target["groupid"].to_i}
              if group==nil
                alert(p_("Forum", "The group is no longer available."))
              else
                groupreports(group, target["reportid"].to_i)
              end
              $scene=Scene_Main.new if $scene==self
            end

            def groupreports(group, initial_report_id=nil)
              all=false
              reports=[]
              all_reports=[]
              selh=[nil, p_("Forum", "Reported by"), p_("Forum", "Thread"), p_("Forum", "Reported at"), p_("Forum", "Status"), p_("Forum", "Comment"), p_("Forum", "Suggested action")]
              sel = TableBox.new(selh, [], index: 0, header: p_("Forum", "Reported posts"))
              rfr=Proc.new {
              all_reports=forum_fetch([], nil) { EltenLink::Forum.group_reports(elten_link, group_id: group.id) }
                            reports=all_reports.dup
                            reports=all_reports.select{|r|!r.solved} if all==false
                            selt = reports.map{|r|
                            st=r.solved ? forum_report_status_name(r.status) : p_("Forum", "Unsolved")
                            thrname=nil
                            thr=@threads.find{|t|t.id==r.thread}
                            thrname=thr.name if thr!=nil
                            [r.content, r.user, thrname, format_date(r.creationtime), st, (r.reason.delete("\r\n")!="")?(r.reason):(nil), forum_report_suggestion_name(r.suggestion)]
                            }
                            sel.rows=selt
                            sel.reload
                            sel.clear_row_states
                            reports.each_with_index{|report,i|sel.set_row_state(i, forum_solved_status) if report.solved}
}
                          rfr.call
                          if initial_report_id.to_i>0
                            if reports.none?{|report|report.id==initial_report_id.to_i} && all_reports.any?{|report|report.id==initial_report_id.to_i}
                              all=true
                              rfr.call
                            end
                            report_index=reports.find_index{|report|report.id==initial_report_id.to_i}
                            sel.index=report_index if report_index!=nil
                          end
                          sel.bind_context{|menu|
                          report=reports[sel.index]
                          if report!=nil
                            menu.useroption(report.user)
                            menu.option(p_("Forum", "Details")) {
                            show_group_report_details(report)
                            loop_update
                            }
                            menu.option(p_("Forum", "Go to reported post"), nil, "o") {
                            thread = @threads.find{|t|t.id==report.thread}
                            if thread==nil
                              alert(p_("Forum", "The thread you searched for has already been deleted."))
                              else
insert_scene(Scene_Forum_Thread.new(thread, -13, 0, report.post, nil, Scene_Main.new))
                            loop_update
                            end
                            }
                            if group.role==2 && !report.solved
                              menu.option(p_("Forum", "Resolve")) {
                              rfr.call if activate_group_report(group, report)
                              sel.update
                              }
                              end
                          end
                          if all==true
                            menu.option(p_("Forum", "Show only unresolved reports")) {
                            all=false
rfr.call
                            }
                          else
                                                        menu.option(p_("Forum", "Show all reports")) {
                            all=true                            
                            rfr.call
                            }
                            end
                          menu.option(p_("Forum", "Refresh"), nil, "r") {
                          rfr.call
                          sel.focus
                          }
                          }
                          sel.focus
                                        dialog_open
              loop {
              loop_update
              sel.update
              if key_pressed?(:key_enter)
                report=reports[sel.index]
                rfr.call if activate_group_report(group, report)
                loop_update
                end
              break if key_pressed?(:key_escape)
              }
             dialog_close
           end
           
  def groupreportresolver(group, report)
    return if group == nil || report == nil || group.role != 2
    statuses = forum_report_resolution_options
    fields = [
      lst_status = ListBox.new(statuses.map { |status| status[1] }, header: p_("Forum", "Status")),
      edt_reason = EditBox.new(p_("Forum", "Optional comment"), type: EditBox::Flags::MultiLine, text: "", quiet: true)
    ]
    if report.suggestion_range.to_s.split(",").uniq.size > 1
      fields.push(EditBox.new(p_("Forum", "Note"), type: EditBox::Flags::MultiLine | EditBox::Flags::ReadOnly, text: p_("Forum", "This report concerns multiple posts."), quiet: true))
    end
    chk_suggestion = nil
    edt_suggestion = nil
    details = ""
    action = forum_report_suggestion_name(report.suggestion)
    if action != nil
      chk_suggestion = CheckBox.new(p_("Forum", "Apply suggested action: %{action}") % { action: action })
      details = forum_report_suggestion_details(report)
      edt_suggestion = EditBox.new(p_("Forum", "Suggested action details"), type: EditBox::Flags::MultiLine | EditBox::Flags::ReadOnly, text: details, quiet: true)
      fields.push(chk_suggestion, edt_suggestion)
    end
    btn_thread_actions = Button.new(p_("Forum", "Thread actions"))
    btn_post_actions = Button.new(p_("Forum", "Post actions"))
    btn_resolve = Button.new(p_("Forum", "Resolve"))
    btn_cancel = Button.new(_("Cancel"))
    fields.push(btn_thread_actions, btn_post_actions, btn_resolve, btn_cancel)
    form = Form.new(fields)
    form.cancel_button = btn_cancel
    form.accept_button = btn_resolve

    thread_deleted = false
    post_deleted = false

    update_suggestion = proc do
      accepted = statuses[lst_status.index][0] == 1
      suggestion_applicable = if chk_suggestion == nil
        false
      elsif %w[thread_delete thread_move thread_rename thread_close thread_open thread_move_and_close thread_move_and_open thread_offer].include?(report.suggestion.to_s)
        !thread_deleted
      elsif %w[post_delete post_move post_edit].include?(report.suggestion.to_s)
        !thread_deleted && !post_deleted
      else
        true
      end

      use_suggestion = accepted && suggestion_applicable && chk_suggestion != nil && chk_suggestion.checked

      if chk_suggestion != nil
        accepted && suggestion_applicable ? form.show(chk_suggestion) : form.hide(chk_suggestion)
        chk_suggestion.checked = false if !accepted || !suggestion_applicable
        use_suggestion && details != "" ? form.show(edt_suggestion) : form.hide(edt_suggestion)
      end

      accepted && !use_suggestion && !thread_deleted ? form.show(btn_thread_actions) : form.hide(btn_thread_actions)
      accepted && !use_suggestion && !thread_deleted && !post_deleted && report.post.to_i > 0 ? form.show(btn_post_actions) : form.hide(btn_post_actions)
    end

    lst_status.on(:move) { update_suggestion.call }
    chk_suggestion.on(:change) { update_suggestion.call } if chk_suggestion != nil
    update_suggestion.call

    btn_thread_actions.on(:press) do
      thread = @threads.to_a.find { |t| t.id == report.thread }
      if thread == nil
        alert(p_("Forum", "The thread you searched for has already been deleted."))
        thread_deleted = true
        post_deleted = true
        update_suggestion.call
        form.index = btn_resolve
        next
      end

      actions = [
        [:move, p_("Forum", "Move thread")],
        [:rename, p_("Forum", "Rename")],
        [:toggle_closed, thread.closed ? p_("Forum", "Open thread") : p_("Forum", "Close thread")],
        [:toggle_pinned, thread.pinned ? p_("Forum", "Unpin thread") : p_("Forum", "Pin thread")],
        [:delete, p_("Forum", "Delete thread")]
      ]
      chosen = select_action(actions, header: p_("Forum", "Thread actions"))
      case chosen
      when :move
        mforums = thread_move_forums(thread.forum)
        index = mforums.find_index { |f| f.id == thread.forum.id } || 0
        labels = mforums.map { |f| "#{f.fullname} (#{f.group.name})" }
        destination = selector(labels, header: p_("Forum", "Thread destination"), start_index: index, cancel_index: -1)
        if destination >= 0
          if forum_attempt(nil) { EltenLink::Forum.move_thread(elten_link, thread_id: thread.id, forum_id: mforums[destination].id) }
            Scene_Forum.invalidate_structure!
            thread.forum = mforums[destination]
            alert(p_("Forum", "The thread has been moved."))
          end
        end
      when :rename
        name = input_text(p_("Forum", "Type a new thread name"), flags: 0, text: thread.name, escapable: true)
        if name != nil && name.strip != ""
          if forum_attempt(nil) { EltenLink::Forum.rename_thread(elten_link, thread_id: thread.id, name: name) }
            Scene_Forum.invalidate_structure!
            thread.name = name
            alert(p_("Forum", "The thread name has been changed."))
          end
        end
      when :toggle_closed
        clo = thread.closed ? 0 : 1
        if forum_attempt(nil) { EltenLink::Forum.set_thread_closed(elten_link, thread_id: thread.id, closed: clo) }
          Scene_Forum.invalidate_structure!
          thread.closed = !thread.closed
          alert(thread.closed ? p_("Forum", "The thread has been closed") : p_("Forum", "The thread has been opened"))
        end
      when :toggle_pinned
        pin = thread.pinned ? 0 : 1
        if forum_attempt(nil) { EltenLink::Forum.set_thread_pinned(elten_link, thread_id: thread.id, pinned: pin) }
          Scene_Forum.invalidate_structure!
          thread.pinned = !thread.pinned
          alert(thread.pinned ? p_("Forum", "Thread has been pinned") : p_("Forum", "Thread has been unpinned"))
        end
      when :delete
        confirm(p_("Forum", "Do you really want to delete thread %{thrname}?") % { thrname: thread.name }) do
          if forum_attempt(nil) { EltenLink::Forum.delete_thread(elten_link, thread_id: thread.id) }
            alert(p_("Forum", "This thread has been deleted."))
            thread_deleted = true
            post_deleted = true
            update_suggestion.call
            form.index = btn_resolve
          end
        end
      end
    end

    btn_post_actions.on(:press) do
      thread = @threads.to_a.find { |t| t.id == report.thread }
      if thread == nil
        alert(p_("Forum", "The thread you searched for has already been deleted."))
        thread_deleted = true
        post_deleted = true
        update_suggestion.call
        form.index = btn_resolve
        next
      end

      page = forum_fetch(nil) { EltenLink::Forum.thread(elten_link, thread_id: thread.id) }
      posts = page.posts if page.respond_to?(:posts)
      post = posts.find { |p| p.id == report.post.to_i } if posts
      if post == nil
        alert(p_("Forum", "The post you searched for has already been deleted."))
        post_deleted = true
        update_suggestion.call
        form.index = btn_resolve
        next
      end

      actions = []
      actions.push([:edit, p_("Forum", "Edit post")]) if post.audio_url.to_s.empty? && !post.locked
      actions.push([:move, p_("Forum", "Move post")])
      actions.push([:toggle_locked, post.locked ? p_("Forum", "Unlock post") : p_("Forum", "Lock post")])
      actions.push([:delete, p_("Forum", "Delete post")])

      chosen = select_action(actions, header: p_("Forum", "Post actions"))
      case chosen
      when :edit
        new_text = input_text(p_("Forum", "edit your post here"), flags: EditBox::Flags::MultiLine, text: post.post, escapable: true)
        if new_text != nil && new_text.strip != "" && new_text != post.post
          attachments = post.attachments.to_a.join(",")
          if forum_attempt(nil) { EltenLink::Forum.edit_post(elten_link, post_id: post.id, text: new_text, attachments: attachments, format: post.format) }
            post.post = new_text
            alert(p_("Forum", "The post has been modified"))
          end
        end
      when :move
        moderated_threads = @threads.to_a.select { |t| forum_group_moderator?(t.forum.group) }
        local_threads, other_threads = moderated_threads.partition { |t| t.forum.group.id == group.id }
        dest_threads = local_threads + other_threads
        curr_index = dest_threads.find_index { |t| t.id == thread.id } || 0
        labels = dest_threads.map { |t| "#{t.name} (#{t.forum.fullname} (#{t.forum.group.name}))" }
        destination = selector(labels, header: p_("Forum", "Post destination"), start_index: curr_index, cancel_index: -1)
        if destination >= 0
          if forum_attempt(nil) { EltenLink::Forum.move_post(elten_link, post_id: post.id, thread_id: dest_threads[destination].id) }
            alert(p_("Forum", "The post has been moved."))
          end
        end
      when :toggle_locked
        locked = post.locked ? 0 : 1
        if forum_attempt(nil) { EltenLink::Forum.set_post_locked(elten_link, post_id: post.id, locked: locked) }
          post.locked = !post.locked
          alert(post.locked ? p_("Forum", "Post locked") : p_("Forum", "Post unlocked"))
        end
      when :delete
        content = post.transcription.to_s.strip != "" ? post.transcription : post.post
        preview = content.to_s.lines.first.to_s.strip
        confirm(p_("Forum", "Are you sure you want to delete this post?") + "\r\n" + post.authorname.to_s + ":\r\n" + preview) do
          action_type = posts.size == 1 ? :delete_thread : :delete_post
          deleted = if action_type == :delete_thread
            forum_attempt(nil) { EltenLink::Forum.delete_thread(elten_link, thread_id: thread.id) }
          else
            forum_attempt(nil) { EltenLink::Forum.delete_post(elten_link, post_id: post.id) }
          end
          if deleted
            if action_type == :delete_thread
              alert(p_("Forum", "This thread has been deleted."))
              thread_deleted = true
              post_deleted = true
            else
              alert(p_("Forum", "This post has been deleted."))
              post_deleted = true
            end
            update_suggestion.call
            form.index = btn_resolve
          end
        end
      end
    end

    btn_cancel.on(:press) { form.resume }
    btn_resolve.on(:press) {
      status = statuses[lst_status.index][0]
      suggestion_applicable = if chk_suggestion == nil
        false
      elsif %w[thread_delete thread_move thread_rename thread_close thread_open thread_move_and_close thread_move_and_open thread_offer].include?(report.suggestion.to_s)
        !thread_deleted
      elsif %w[post_delete post_move post_edit].include?(report.suggestion.to_s)
        !thread_deleted && !post_deleted
      else
        true
      end
      use_suggestion = status == 1 && suggestion_applicable && chk_suggestion != nil && chk_suggestion.checked
      resolved = false
      begin
        EltenLink::Forum.resolve_report(elten_link, group_id: group.id, report_id: report.id, status: status, reason: edt_reason.text, use_suggestion: use_suggestion)
        resolved = true
      rescue EltenLink::Error => e
        log_forum_error(e)
        if e.code.to_s == "forum.report_already_resolved"
          alert(p_("Forum", "This report has already been resolved."))
          form.resume
        else
          alert(_("Error"))
        end
      end
      if resolved
        getcache if use_suggestion || thread_deleted || post_deleted
        alert(p_("Forum", "Report resolved"))
        form.resume
      end
    }
    form.wait
  end
            
             def grouplog(group)
sel = TableBox.new([nil, p_("Forum", "Action"), p_("Forum", "Group"), p_("Forum", "Forum"), p_("Forum", "Thread"), p_("Forum", "New group"), p_("Forum", "New forum"), p_("Forum", "New thread"), p_("Forum", "Old status"), p_("Forum", "New status"), p_("Forum", "Time")], [], index: 0, header: p_("Forum", "Log"))
log=[]
               rfr = Proc.new {
log = forum_fetch([], nil) { EltenLink::Forum.group_log(elten_link, group_id: group.id) }
  selt = log.map{|e|
user=e.user
action=e.action
case action
when "forum_threaddelete"
  action=p_("Forum", "Thread deletion")
  when "forum_postdelete"
  action=p_("Forum", "Post deletion")
  when "forum_postedit"
  action=p_("Forum", "Post edit")
  when "forum_postmerge"
  action=p_("Forum", "Post merge")
  when "forum_threadmove"
  action=p_("Forum", "Thread move")
  when "forum_postmove"
  action=p_("Forum", "Post move")
  when "forum_threadrename"
  action=p_("Forum", "Thread rename")
when "forum_threadoffer"
  action=p_("Forum", "Thread offer")
  end
  group1=nil
forum1=nil
thread1=nil
group2=nil
forum2=nil
thread2=nil
oldcontent=nil
newcontent=nil
if (e.group1!=group.id || e.group2!=group.id)
  g1=@groups.find{|g|g.id==e.group1}
  g2=@groups.find{|g|g.id==e.group2}
  group1=g1.name if g1!=nil
  group2=g2.name if g2!=nil
end
if e.forum1!=nil
f=@forums.find{|f|f.id==e.forum1}
forum1=f.fullname if f!=nil
  end
if e.forum2!=nil
f=@forums.find{|f|f.id==e.forum2}
forum2=f.fullname if f!=nil
  end
  if e.thread1!=nil
t=@threads.find{|t|t.id==e.thread1}
thread1=t.name if t!=nil
  end
if e.thread2!=nil
t=@threads.find{|t|t.id==e.thread2}
thread2=t.name if t!=nil
  end
  oldcontent=e.oldcontent if e.oldcontent!=""
  newcontent=e.newcontent if e.newcontent!=""
t=Time.now
begin
  t=Time.at(e.time)
  rescue Exception
  end
  time=format_date(t)
[user, action, group1, forum1, thread1, group2, forum2, thread2, oldcontent, newcontent, time]
  }
  sel.rows = selt
  sel.bind_context{|menu|
  menu.option(_("Refresh"), nil, "r") {
  rfr.call
  sel.focus
  }
  }
  sel.reload
}
rfr.call
sel.focus
loop do
  loop_update
  sel.update
  break if key_pressed?(:key_escape)
  end
               end
             
            def groupmembers(group)
      chrfr=false
              sel = ListBox.new([], header: p_("Forum", "Members"))
      users=[]
      roles=[]
      inherits=[]
      bantimes=[]
rfr=Proc.new {
      members = forum_fetch([], nil) { EltenLink::Forum.group_members(elten_link, group_id: group.id) }
      selt = []
      users = []
      roles = []
      inherits=[]
      bantimes=[]
      for member in members
        users.push(member.user)
        roles.push(member.role)
        inherits.push(member.inherit)
        bantimes.push(member.totime)
        t = users.last
        if group.founder == users.last
          t += " (#{p_("Forum", "Administrator")})"
        elsif roles.last == 2
          t += " (#{p_("Forum", "Moderator")})"
        elsif roles.last == 3
          if bantimes.last.to_i.positive?
            t += " (#{p_("Forum", "Banned until %{date}") % { date: format_date(Time.at(bantimes.last.to_i)) }})"
          else
            t += " (#{p_("Forum", "Banned indefinitely")})"
          end
        elsif roles.last == 5
          t += " (#{p_("Forum", "Invited")})"
        elsif roles.last == 4
          t += " (#{p_("Forum", "Waiting for review")})"
        end
        selt.push(user_with_status(users.last, true, true, " ", t))
      end
      sel.options=selt
      apply_user_status_states(sel, users)
}
rfr.call
sel.focus
chpr=Proc.new{|cat|
              user = users[sel.index]
              if forum_attempt(nil) {
                EltenLink::Forum.update_member(elten_link, group_id: group.id, user: user, action: cat)
              }
                if cat == "passadmin"
                  Scene_Forum.invalidate_structure!
                  group.founder = user
                end
                alert(p_("Forum", "Privileges of this user have been changed."))
              end
rfr.call
sel.focus
}
chus=Proc.new{|cat, totime = nil|
              if forum_attempt(nil) {
                EltenLink::Forum.update_member(elten_link, group_id: group.id, user: users[sel.index], action: cat, totime: totime)
              }
                alert(p_("Forum", "Privileges of this user have been changed."))
              end
rfr.call
sel.focus
}
      usermenu(users[sel.index]) if key_pressed?(:key_enter)
      sel.bind_context { |menu|
      if users.size>0
        menu.useroption(users[sel.index])
  if users[sel.index]==Session.name && roles[sel.index]==2 && group.founder!=Session.name
    menu.option(p_("Forum", "Give up moderator privileges")) {
      confirm(p_("Forum", "Are you sure you want to give up your moderator privileges in %{groupname}?")%{ :groupname => group.name }) {
        if forum_attempt(nil) {
          EltenLink::Forum.update_member(elten_link, group_id: group.id, user: Session.name, action: "moderationresign")
        }
          roles[sel.index]=1
          Scene_Forum.invalidate_structure!
          group.role=1
          chrfr=true
          alert(p_("Forum", "You have given up your moderator privileges."))
          rfr.call
        end
      }
      sel.focus
    }
  end
  if group.founder==Session.name
    if users[sel.index]!=Session.name
    if roles[sel.index]==1
      menu.option(p_("Forum", "Grant moderation privileges")) {
      if !isbanned(users[sel.index]) || confirm(p_("Forum", "You want to give the role of moderator to a user who is banned globally. Groups with banned moderators are not displayed in most lists. Are you sure you want to continue?"))
      chpr.call("moderationgrant")
      end
      }
    elsif roles[sel.index]==2
      menu.option(p_("Forum", "Deny moderation privileges")) {chpr.call("moderationdeny")}
      menu.option(p_("Forum", "Transfer administrator privileges")) {
                    confirm(p_("Forum", "Are you sure you want to give up your administrator privileges in %{groupname} and transfer them to %{user}?")%{ :user => users[sel.index], :groupname => group.name }) {
                    chpr.call("passadmin")
                    }
      }
    end
    end
      if roles[sel.index]==2 || roles[sel.index]==3
        s=p_("Forum", "Enable inheritance of this user's role")
        s=p_("Forum", "Disable inheritance of this user's role") if inherits[sel.index]
menu.option(s) {
inherit = inherits[sel.index] ? 0 : 1
if forum_attempt(nil) {
  EltenLink::Forum.update_member(elten_link, group_id: group.id, user: users[sel.index], action: "inherit", inherit: inherit)
}
  alert(_("Saved"))
  inherits[sel.index]=!inherits[sel.index]
  if users[sel.index]==Session.name
    chrfr=true
    end
  end
}
end
end
if users[sel.index]!=Session.name
    if group.role==2
      case roles[sel.index]
      when 1
                    if group.open && group.public
                      menu.option(p_("Forum", "Ban from this group")) {
                        totime = select_group_ban_expiry
                        unless totime.nil?
                          confirm(p_("Forum", "Are you sure you want to ban %{user} from %{groupname}?")%{:user=>users[sel.index], :groupname=>group.name}) {chus.call("ban", totime)}
                        end
                      }
                    else
                      menu.option(p_("Forum", "Kick")) {
                      confirm(p_("Forum", "Are you sure you want to kick %{user} out of %{groupname}?")%{:user=>users[sel.index], :groupname=>group.name}) {chus.call("kick")}
                      }
                      end
                      when 3
                        menu.option(p_("Forum", "Unban")) {
                        confirm(p_("Forum", "Are you sure you want to unban %{user} from %{groupname}?")%{:user=>users[sel.index], :groupname=>group.name}) {chus.call("unban")}
                        }
                        when 4
                          menu.option(p_("Forum", "Accept")) {
                          confirm(p_("Forum", "Do you want to accept the request from %{user}?")%{:user=>users[sel.index]}) {chus.call("accept")}
                          }
                          menu.option(p_("Forum", "Refuse")) {
                          confirm(p_("Forum", "Do you want to reject the request from %{user}?")%{:user=>users[sel.index]}) {chus.call("refuse")}
                          }
                          when 5
                            menu.option(p_("Forum", "Cancel invitation")) {
                      confirm(p_("Forum", "Are you sure you want to cancel %{user}'s invitation to %{groupname}?")%{:user=>users[sel.index], :groupname=>group.name}) {chus.call("cancel")}
                      }
      end
      end
    end
      end
      if group.role == 2 || (group.role == 1 && group.members_can_invite)
        label = group.role == 2 && group.recommended ? p_("Forum", "Add user") : p_("Forum", "Invite")
        menu.option(label, nil, "i") do
          user = input_user(p_("Forum", "User to invite"))
          next unless user

          begin
            EltenLink::Forum.invite_user(elten_link, group_id: group.id, user: user)
            alert(p_("Forum", "The user has been invited"))
            rfr.call
          rescue EltenLink::Error => e
            log_forum_error(e)
            case e.code.to_s
            when "forum.member_exists" then alert(p_("Forum", "This user already belongs to this group"))
            when "forum.invitation_unavailable" then alert(p_("Forum", "This user cannot be invited to the group."))
            else alert(_("Error"))
            end
          end
        end
      end
      }
      loop do
        loop_update
        sel.update
        if key_pressed?(:key_escape)
          loop_update
          @grpsel.focus unless chrfr
          break
        end
                if key_pressed?(:key_enter) and users.size>0
          usermenu(users[sel.index])
          loop_update
          end
        end
        if chrfr
          @grpindex[@lastlist||0] = @grpsel.index
      getcache
      groupsmain
      end
  end

  def groupregulations(group)
    forum_fetch { EltenLink::Forum.group_regulations(elten_link, group_id: group.id) }
    end

    def canjoin(group)
      return true if !group.hasregulations
      regs = groupregulations(group)
      return false if regs.nil?
fields = [
EditBox.new(p_("Forum", "Rules of group %{groupname}")%{:groupname=>group.name}, type: EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly, text: regs),
Button.new(p_("Forum", "I accept the rules of the group %{groupname}")%{:groupname=>group.name}),
Button.new(p_("Forum", "I do not accept the rules of the group %{groupname}")%{:groupname=>group.name})
]
form=Form.new(fields)
loop do
  loop_update
  form.update
  if key_pressed?(:key_escape) or form.fields[2].pressed?
    loop_update
    return false
    end
  if form.fields[1].pressed?
    loop_update
    return true
    end
  end
      end
    
  def newgroup
    ln = []
    lnindex = 0
    for lk in Lists.langs.keys
      l = Lists.langs[lk]
      ln.push(l["name"] + " (" + l["nativeName"] + ")")
      lnindex = ln.size - 1 if Configuration.language.downcase[0..1] == lk.downcase[0..1]
    end
    fields = [EditBox.new(p_("Forum", "Group name"), type: 0, text: "", quiet: true), EditBox.new(p_("Forum", "Group description"), type: EditBox::Flags::MultiLine, text: "", quiet: true), ListBox.new(ln, header: p_("Forum", "Language"), index: lnindex), ListBox.new([p_("Forum", "Hidden"), p_("Forum", "Public")], header: p_("Forum", "Group type")), ListBox.new([p_("Forum", "open (everyone can join)"), p_("Forum", "Moderated (everyone can request)")], header: p_("Forum", "Group join type")), nil, Button.new(_("Cancel"))]
    form = Form.new(fields)
    loop do
      loop_update
      form.update
      if form.fields[5] == nil and form.fields[0].text != "" and form.fields[1].text != ""
        form.fields[5] = Button.new(p_("Forum", "Create group"))
      elsif form.fields[5] != nil and (form.fields[0].text == "" or form.fields[1].text == "")
        form.fields[5] = nil
      end
      case form.fields[3].index
      when 0
        form.fields[4].options = [p_("Forum", "closed (only invited users can join)"), p_("Forum", "Moderated (everyone can request)")]
      when 1
        form.fields[4].options = [p_("Forum", "Moderated (everyone can request)"), p_("Forum", "open (everyone can join)")]
      end
      if form.fields[5] != nil and form.fields[5].pressed?
        if forum_attempt(nil) {
          EltenLink::Forum.create_group(elten_link, name: form.fields[0].text, description: form.fields[1].text, lang: Lists.langs.keys[form.fields[2].index].to_s, public: form.fields[3].index, open: form.fields[4].index)
        }
          alert(p_("Forum", "Group has been created"))
        end
        getcache
        return groupsmain(@lastlist)
      end
      break if key_pressed?(:key_escape) or form.fields[6].pressed?
    end
    loop_update
    @grpsel.focus
  end
  
  def searcher_getquery(obj=nil)
    form=Form.new([
    edt_query = EditBox.new(p_("Forum", "Search query"), type: 0, text: "", quiet: true),
    lst_phrasein = ListBox.new([p_("Forum", "Titles"), p_("Forum", "Content"), p_("Forum", "Authors")], header: p_("Forum", "Search in"), index: 0, flags: ListBox::Flags::MultiSelection),
    lst_threadin = ListBox.new([p_("Forum", "Joined groups"), p_("Forum", "Recommended groups"), p_("Forum", "Groups you have not joined")], header: p_("Forum", "of threads in"), index: 0, flags: ListBox::Flags::MultiSelection),
    chk_transcriptions = CheckBox.new(p_("Forum", "Include transcriptions of audio posts")),
    btn_search = Button.new(p_("Forum", "Search")),
    btn_cancel = Button.new(_("Cancel"))
    ], index: 0, silent: false, quiet: true)
    form.hide(lst_threadin) if obj!=nil
        lst_phrasein.selected[0]=true
    lst_threadin.selected[0]=true
    lst_threadin.selected[1]=true
chk_transcriptions.on(:change) {
chk_transcriptions.checked=false if !requires_premiumpackage("courier")
}
    form.accept_button = btn_search
    form.cancel_button = btn_cancel
    result=nil
    btn_cancel.on(:press) {form.resume}
    btn_search.on(:press) {
    if lst_phrasein.multiselections.empty?
      alert(p_("Forum", "Select at least one place to search"))
      lst_phrasein.focus
      next
    end
    if obj==nil && lst_threadin.multiselections.empty?
      alert(p_("Forum", "Select at least one group category to search"))
      lst_threadin.focus
      next
    end
    result = Struct_Forum_SearchQuery.new(edt_query.text)
    result.phrase_in.clear
    result.thread_in.clear
            result.phrase_in.push(:name) if lst_phrasein.selected[0]
                  result.phrase_in.push(:content) if lst_phrasein.selected[1]
        result.phrase_in.push(:author) if lst_phrasein.selected[2]
                  if obj==nil
                  result.thread_in.push(:joined)  if lst_threadin.selected[0]
          result.thread_in.push(:recommended) if lst_threadin.selected[1]
            result.thread_in.push(:notjoined) if lst_threadin.selected[2]
          elsif obj.is_a?(Struct_Forum_Group)
            result.groupid=obj.id
            elsif obj.is_a?(Struct_Forum_Forum)
            result.forumid=obj.id
            elsif obj.is_a?(Array)
            result.threadids=obj.map { |thread| thread.id }.uniq
            end
        result.transcriptions=true if chk_transcriptions.checked
            form.resume
    }
    form.wait
    return result
    end

  def open_forum_search(scope=nil, fallback_control=nil)
    @query=searcher_getquery(scope)
    if @query != nil
      usequery
      threadsmain(-3)
    elsif fallback_control != nil
      fallback_control.focus
    end
  end

  def forumsmain(group = -1, announce_header: true)
    group = @group if group == -1
    group = 0 if group == -1
    if group.nil?
      forum = @forums.find { |f| f.id == @frmsetid } if @frmsetid != nil && @forums != nil
      return groupsmain(announce_header: announce_header) if forum.nil?
      group = forum.group.id
    end
    @group = group
    forumsload(group)
    @frmsel.focus(announce_header: announce_header)
    loop do
      loop_update
      @frmsel.update
      LocalConfig["ForumColumnForum"] = @frmsel.column if LocalConfig["ForumColumnForum", type: :numeric] != @frmsel.column
      if (key_pressed?(:key_left) and !key_held?(0x10)) or key_pressed?(:key_escape)
        return $scene=Scene_Main.new if @pre==nil && @preparam.is_a?(Integer)
        @frmindex = nil
        @forum=nil
        return groupsmain(announce_header: false)
      end
      break if $scene!=self
      if (key_pressed?(:key_enter) or (key_pressed?(:key_right) and !key_held?(0x10))) and @sforums.size > 0
        @frmindex = @frmsel.index
        return threadsmain(@sforums[@frmsel.index].id, announce_header: false)
      end
      break if $scene!=self
    end
  end
  
  def forumsload(group)
        @sforums = []
    if group >= 0
      for f in @forums
        @sforums.push(f) if f.group.id == group
      end
    elsif group == -5
      for f in @forums
        @sforums.push(f) if f.followed
      end
    end
    forum_last_update = latest_activity_by { |forum| forum.id }
    if forum_sort == SORT_DEFAULT
      forum_order = {}
      @sforums.each_with_index { |forum, i| forum_order[forum.id] = i }
      @sforums.sort! { |a, b|
        result = forum_last_update[b.id] <=> forum_last_update[a.id]
        result = forum_order[a.id] <=> forum_order[b.id] if result == 0
        result
      }
    else
      @sforums.sort! {|a,b| forumsorter(a,b)}
    end
    if @frmsetid != nil
      index = @sforums.find_index { |forum| forum.id == @frmsetid }
      @frmindex = index if index != nil
      @frmsetid = nil
    end
    frmselt = []
    for forum in @sforums
      ftm = [forum_row_title(forum, group)]
      ftm += [forum.threads.to_s, forum.posts.to_s, (forum.posts - forum.readposts).to_s, forum.description]
      ftm << activity_date(forum_last_update[forum.id])
      frmselt.push(ftm)
    end
    @frmindex = 0 if @frmindex == nil
    frmselh = [nil, p_("Forum", "Threads"), p_("Forum", "posts"), p_("Forum", "Unread"), nil, p_("Forum", "Last activity")]
    header = if group == -5
      np_("Forum", "Followed forum", "Followed forums", @sforums.size)
    else
      @groups.find { |candidate| candidate.id == group }&.name || p_("Forum", "Forums")
    end
    column = LocalConfig["ForumColumnForum", type: :numeric] || 0
    @frmsel = TableBox.new(frmselh, frmselt, index: @frmindex, header: header, column: column)
    @sforums.each_with_index do |forum, i|
      apply_forum_row_states(i, forum)
    end
    @frmsel.trigger(:move)
    @frmsel.bind_context(p_("Forum", "Forum")) { |menu| context_forums(menu) }
  end
  
    def forumsorter(a,b)
    result=0
    sort = forum_sort
    case sort
    when SORT_NAME_ASCENDING, SORT_NAME_DESCENDING
      result=polsorter(a.fullname,b.fullname)
      when SORT_UNREAD_ASCENDING, SORT_UNREAD_DESCENDING
        result=(a.posts-a.readposts)<=>(b.posts-b.readposts)
  else
    result=1
  end
result*=-1 if sort.end_with?("_descending")
return result
end

def forumtagsedit(forum)
  return if forum.group.role!=2
  tags = forumtags(forum)
  selt=[]
  for t in tags
    selt.push(t[1]+": "+t[2..-1].join(", "))
  end
  sel=ListBox.new(selt, header: p_("Forum", "Forum tags"), index: 0, flags: 0, quiet: false)
  sel.bind_context{|menu|
  menu.option(p_("Forum", "New tag"), nil, "n") {
  t = forumtageditor
  if t!=nil
    tagid = forum_fetch(nil, nil) { EltenLink::Forum.create_forum_tag(elten_link, forumid: forum.id, label: t[1], taglist: t[2..-1].join(",")) }
    return if tagid == nil
    t[0] = tagid
    tags.push(t)
    sel.options.push(t[1]+": "+t[2..-1].join(", "))
  end
      sel.focus
  }
  if tags.size>0
    menu.option(p_("Forum", "Delete tag"), nil, :del) {
    confirm(p_("Forum", "Are you sure you want to delete tag %{tag}?")%{ :tag => tags[sel.index][1]}) {
    if forum_attempt(nil) {
      EltenLink::Forum.delete_forum_tag(elten_link, forumid: forum.id, tag_id: tags[sel.index][0])
    }
    tags.delete_at(sel.index)
    sel.options.delete_at(sel.index)
    play_sound('edit_delete')
    sel.say_option
      end
    }
  }
    end
  }
  loop do
    loop_update
    sel.update
    break if key_pressed?(:key_escape)
    end
  end

  def forumtageditor(tag=[])
    if tag[0]==nil
      tag[0]=-1
      tag[1]=""
      end
    fields = [
    EditBox.new(p_("Forum", "Tag name"), type: 0, text: tag[1], quiet: true),
    ListBox.new((tag[2..-1])||[], header: p_("Forum", "Possible tag values")),
    Button.new(_("Save")),
    Button.new(_("Cancel"))
    ]
    form=Form.new(fields)
    fields[1].bind_context{|menu|
    menu.option(p_("Forum", "Add tag value"), nil, "n") {
    t=input_text(p_("Forum", "Tag value"), flags: 0, text: "", escapable: true)
if (/[\,\.\/\;\'\"\\\|\[\]\-\_\=\+]/=~t)!=nil
alert(p_("Forum", "Tag values cannot contain punctuation characters"))
t=nil
end
if t!=nil
tag.push(t)
form.fields[1].options.push(t)
end
form.focus
    }
    if tag.size>2
      menu.option(p_("Forum", "Edit tag value"), nil, "e") {
      t=input_text(p_("Forum", "Tag value"), flags: 0, text: tag[form.fields[1].index+2], escapable: true)
if (/[\,\.\/\;\'\"\\\|\[\]\-\_\=\+]/=~t)!=nil
alert(p_("Forum", "Tag values cannot contain punctuation characters"))
t=nil
end
if t!=nil
tag[form.fields[1].index+2] = t
form.fields[1].options[form.fields[1].index]=t
end
form.focus
      }
      menu.option(p_("Forum", "Delete tag value"), nil, :del) {
      play_sound("editbox_delete")
      tag.delete_at(form.fields[1].index+2)
      form.fields[1].options.delete_at(form.fields[1].index)
      form.fields[1].say_option
      }
      end
    }
    loop do
      loop_update
      form.update
      return nil if key_pressed?(:key_escape) or form.fields[3].pressed?
      if (key_pressed?(:key_enter) and key_held?(0x11)) || form.fields[2].pressed?
        if tag.size>2
          tag[1]=form.fields[0].text
          return tag
        else
          alert(p_("Forum", "Tag must have at least one value"))
          end
        end
      end
    end
  
  def forumtags(forum)
    forum_fetch([], nil) { EltenLink::Forum.list_forum_tags(elten_link, forumid: forum.id) }.map { |tag|
      [tag.id, tag.label] + tag.taglist.split(",")
    }
    end
  
  def edit_thread_title_and_tags(thread)
    saved = false
    edit_forum_thread_name(thread.forum, thread.name) do |name|
      next true if name == thread.name
      saved = forum_attempt(_("Saved")) { EltenLink::Forum.rename_thread(elten_link, thread_id: thread.id, name: name) }
    end
    saved
  end

  def context_forums(menu)
    if @frmsel.options.size > 0
      menu.option(p_("Forum", "Open")) {
        @frmindex = @frmsel.index
        threadsmain(@sforums[@frmsel.index].id)
      }
      copy_forum_url_option(menu, "forum", @sforums[@frmsel.index].id)
            s = p_("Forum", "Follow this forum")
      s = p_("Forum", "Unfollow this forum") if @sforums.size > 0 and @sforums[@frmsel.index].followed == true
      menu.option(s, nil, "l") {
      if @sforums[@frmsel.index].followed || @sforums[@frmsel.index].group.role==2 || requires_premiumpackage("courier")
        if @sforums[@frmsel.index].followed == false
          if forum_attempt(nil) {
            EltenLink::Forum.follow_forum(elten_link, forumid: @sforums[@frmsel.index].id)
          }
            alert(p_("Forum", "You are now following this forum."))
            Scene_Forum.invalidate_structure!
            @sforums[@frmsel.index].followed = true
          end
        else
          if forum_attempt(nil) {
            EltenLink::Forum.unfollow_forum(elten_link, forumid: @sforums[@frmsel.index].id)
          }
            alert(p_("Forum", "You are no longer following this forum."))
            Scene_Forum.invalidate_structure!
            @sforums[@frmsel.index].followed = false
          end
        end
        if @group == -5
          forumsmain(@group)
        end
        end
      }
      if @group != -5
        menu.option(p_("Forum", "Search"), nil, "f") {
          open_forum_search(@sforums[@frmsel.index], @frmsel)
        }
      end
      menu.option(p_("Forum", "Mark this forum as read"), nil, "w") {
        if @sforums[@frmsel.index].posts - @sforums[@frmsel.index].readposts < 100 or confirm(p_("Forum", "All posts on this forum will be marked as read. Are you sure you want to continue?"))
          if forum_attempt(nil) {
            EltenLink::Forum.mark_forum_as_read(elten_link, forumid: @sforums[@frmsel.index].id)
          }
            Scene_Forum.invalidate_structure!
            for t in @threads
              t.readposts = t.posts if t.forum.id == @sforums[@frmsel.index].id
            end
            @sforums[@frmsel.index].readposts = @sforums[@frmsel.index].posts
            @sforums[@frmsel.index].group.readposts = @forums.find_all{|f|f.group==@sforums[@frmsel.index].group}.map{|f|f.readposts}.sum
            apply_forum_row_states(@frmsel.index, @sforums[@frmsel.index])
            @frmsel.rows[@frmsel.index][3]="0"
            @frmsel.reload_row(@frmsel.index)
            alert(p_("Forum", "The forum has been marked as read."))
          end
        end
      }
      menu.option(p_("Forum", "Add this forum to quick actions"), nil, "q") {
        if QuickActions.create(Scene_Forum, @sforums[@frmsel.index].fullname+" (#{p_("Forum", "Forum")})", [nil, Scene_Forum.forum_target(@sforums[@frmsel.index].id)])
          alert(p_("Forum", "Forum added to quick actions"), false)
        else
          alert(_("Error"))
        end
        }
    end
    groupclass = Struct_Forum_Group.new
    @groups.each { |g| groupclass = g if g.id == @group }
    can_manage_forums = groupclass.founder == Session.name || groupclass.role == 2
    can_edit_templates = @sforums.size > 0 && forum_group_moderator?(@sforums[@frmsel.index].group)
    if can_manage_forums || can_edit_templates
      menu.submenu(p_("Forum", "Moderation")) {|m|
      m.option(p_("Forum", "New forum"), nil, "n") {
        newforum
        getcache
        forumsmain(@group)
      } if can_manage_forums
      if @sforums.size > 0
        m.option(p_("Forum", "Edit forum"), nil, "e") {
          form = Form.new([EditBox.new(p_("Forum", "Forum name"), type: 0, text: @sforums[@frmsel.index].fullname, quiet: true), EditBox.new(p_("Forum", "Forum description"), type: EditBox::Flags::MultiLine, text: @sforums[@frmsel.index].description, quiet: true), ListBox.new([p_("Forum", "Text forum"), p_("Forum", "Voice forum"), p_("Forum", "Mixed forum")], header: p_("Forum", "Forum type"), index: @sforums[@frmsel.index].type), ListBox.new([p_("Forum", "Public (visible according to the group settings)"), p_("Forum", "Private (visible only to group members)")], header: p_("Forum", "Forum visibility"), index: @sforums[@frmsel.index].private ? 1 : 0), nil, Button.new(_("Cancel"))])
          loop do
            loop_update
            form.update
            if form.fields[4] == nil and form.fields[0].text != ""
              form.fields[4] = Button.new(_("Save"))
            elsif form.fields[4] != nil and form.fields[0].text == ""
              form.fields[4] = nil
            end
            if form.fields[4] != nil and form.fields[4].pressed?
              description = nil
              if form.fields[1].text != ""
                description = form.fields[1].text
              end
              if forum_attempt(nil) {
                EltenLink::Forum.update_forum(elten_link, forumid: @sforums[@frmsel.index].id, name: form.fields[0].text, type: form.fields[2].index, description: description, private: form.fields[3].index == 1)
              }
                alert(_("Saved"))
              end
              command=@frmsel.options[@frmsel.index]
              getcache
              forumsload(@group)
@frmsel.index=@frmsel.options.find_index(command)||0
@grpsetindex=@group
break
            end
            break if key_pressed?(:key_escape) or form.fields[5].pressed?
          end
          loop_update
          @frmsel.focus
        } if can_manage_forums
        s = p_("Forum", "Close forum")
        s = p_("Forum", "Open forum") if @sforums[@frmsel.index].closed
        m.option(s, nil, "k") {
          clo = ((@sforums[@frmsel.index].closed) ? 0 : 1)
          if forum_attempt(nil) {
            EltenLink::Forum.set_forum_closed(elten_link, forumid: @sforums[@frmsel.index].id, closed: clo)
          }
            Scene_Forum.invalidate_structure!
            if @sforums[@frmsel.index].closed
              @sforums[@frmsel.index].closed = false
              refresh_forum_row
              alert(p_("Forum", "The forum has been opened"))
            else
              @sforums[@frmsel.index].closed = true
              refresh_forum_row
              alert(p_("Forum", "The forum has been closed"))
            end
          end
        } if can_manage_forums
        m.option(p_("Forum", "Edit forum tags"), nil, "t") {
        forumtagsedit(@sforums[@frmsel.index])
        @frmsel.focus
        } if can_manage_forums
        if can_edit_templates
          m.option(p_("Forum", "Thread templates")) {
            edit_forum_templates(@sforums[@frmsel.index])
            @frmsel.focus
          }
        end
#        m.option(p_("Forum", "Change forum position")) {
#          selt = []
#          @sforums.each { |f| selt.push(f.fullname) }
#          ind = selector(selt + [p_("Forum", "Move to end")], header: p_("Forum", "Move forum"), start_index: 0, cancel_index: -1)
#          if ind != -1
#            if forum_attempt(nil) {
#              EltenLink::Forum.move_forum(elten_link, forumid: @sforums[@frmsel.index].id, position: ind)
#            }
#              alert(_("Saved"))
#            end
#            getcache
#            forumsmain(@group)
#          else
#            @frmsel.focus
#          end
#        }
        if can_manage_forums && @sforums[@frmsel.index].posts == 0
          m.option(p_("Forum", "Delete forum")) {
            confirm(p_("Forum", "Are you sure you want to delete forum %{forum}?")%{ :forum => @sforums[@frmsel.index].fullname}) {
              if forum_attempt(nil) {
                EltenLink::Forum.delete_forum(elten_link, forumid: @sforums[@frmsel.index].id)
              }
                alert(p_("Forum", "The forum has been deleted."))
              end
              getcache
              forumsmain(@group)
            }
          }
        end
      end
      }
    end
    sortermenu(1, @group, menu)
    menu.option(_("Refresh"), nil, "r") {
      @frmsetid=@sforums[@frmsel.index].id if @sforums.size>0
      next unless getcache(force_full: true)
      forumsload(@group)
      @frmsel.focus
    }
  end

  def newforum
    fields = [EditBox.new(p_("Forum", "Forum name"), type: 0, text: "", quiet: true), EditBox.new(p_("Forum", "Forum description"), type: EditBox::Flags::MultiLine, text: "", quiet: true), ListBox.new([p_("Forum", "Text forum"), p_("Forum", "Voice forum"), p_("Forum", "Mixed forum")], header: p_("Forum", "Forum type")), nil, Button.new(_("Cancel"))]
    form = Form.new(fields)
    loop do
      loop_update
      form.update
      if form.fields[3] == nil and form.fields[0].text != ""
        form.fields[3] = Button.new(p_("Forum", "Create forum"))
      elsif form.fields[3] != nil and form.fields[0].text == ""
        form.fields[3] = nil
      end
      if form.fields[3] != nil and form.fields[3].pressed?
        groupclass = Struct_Forum_Group.new
        @groups.each { |g| groupclass = g if g.id == @group }
        description = nil
        if form.fields[1].text != ""
          description = form.fields[1].text
        end
        if forum_attempt(nil) {
          EltenLink::Forum.create_forum(elten_link, group_id: groupclass.id, name: fields[0].text, type: form.fields[2].index, description: description)
        }
          alert(p_("Forum", "The forum has been created"))
        end
        break
      end
      break if key_pressed?(:key_escape) or form.fields[4].pressed?
    end
  end

  def thread_list_header(id, forum)
    return forum.fullname if forum
    if id == -12 && @cat == 9 && @query.is_a?(Struct_Forum_Group)
      return p_("Forum", "Threads offered to %{groupname}") % { groupname: @query.name }
    end

    case id
    when -1 then np_("Forum", "Followed thread", "Followed threads", @sthreads.size)
    when -2 then p_("Forum", "New posts in followed threads")
    when -3 then @query.is_a?(Struct_Forum_Group) ? @query.name : p_("Forum", "Search results")
    when -4 then p_("Forum", "New threads on followed forums")
    when -6 then p_("Forum", "New posts on followed forums")
    when -7 then p_("Forum", "New mentions")
    when -8 then p_("Forum", "Threads popular with my friends")
    when -9 then p_("Forum", "My threads")
    when -10 then np_("Forum", "Marked thread", "Marked threads", @sthreads.size)
    when -11 then p_("Forum", "Received mentions")
    when -12 then np_("Forum", "Thread offered to my group", "Threads offered to my groups (%{count})", @sthreads.size) % { count: @sthreads.size }
    else p_("Forum", "Threads")
    end
  end

  private def thread_rows(id)
    dates = {}
    @sthreads.map do |thread|
      row = [thread_row_title(thread, id), thread.author, thread.posts.to_s, (thread.posts - thread.readposts).to_s]
      row << "(#{thread.forum.fullname}, #{thread.forum.group.name})" if id == -11
      row << activity_date(thread.lastupdate, dates)
      row
    end
  end

  private def forum_threads(id)
    pinned, others = @threads.select { |thread| thread.forum&.id == id }.partition(&:pinned)
    pinned + others
  end

  private def cancel_return_refresh
    @return_refresh&.task&.cancel
    @return_refresh = nil
  end

  private def finish_return_refresh(id, result)
    previous = @return_refresh.previous
    @return_refresh = nil
    fresh = StructureCache.accept_refresh(previous, result)
    return unless fresh
    if fresh == :error
      Log.error("Failed to load forum data: " + result.error.message)
      if StructureCache.temporary_failure?(result.error)
        header = p_("Forum", "Could not refresh the forum. Showing the last loaded list. %{forum}") % { forum: @thrsel.header }
        @thrsel.header = @thrsel.sel.header = header
        speak(header, stop: false, break_sequence: false)
        return
      end
      alert(p_("Forum", "Could not load forum data."))
      return $scene = (@return_scene || Scene_Main.new)
    end
    return if fresh.threads.equal?(@threads)

    use_forum_structure(fresh)
    forum = @forums.find { |candidate| candidate.id == id }
    unless forum
      alert(p_("Forum", "Could not load forum data."))
      return $scene = (@return_scene || Scene_Main.new)
    end

    # The user may already be navigating. Keep their current thread, column and tag.
    index = @thrsel.index
    selected_id = @sthreads[index]&.id
    @group = @grpsetindex = forum.group.id
    @forumtype = forum.type
    @sthreads = forum_threads(id)
    position = @sthreads.index { |thread| thread.id == selected_id }
    @thrsel.header = @thrsel.sel.header = thread_list_header(id, forum)
    @thrsel.rows = thread_rows(id)
    @thrsel.reload
    @sthreads.each_with_index { |thread, i| apply_thread_row_states(i, thread, id) }
    @thrsel.index = position || index.clamp(0, [@sthreads.size - 1, 0].max)
    @thrsel.focus(announce_header: false) if !position || @thrsel.sel.hidden?(position)
  end

  def threadsmain(id, announce_header: true, refresh_failed: false)
    cancel_return_refresh if @thrsel
    if id == -11 && !requires_premiumpackage("courier")
      $scene = @return_scene || Scene_Main.new if @thrsel == nil && @grpsel == nil && @frmsel == nil
      return
    end
    # Fetch remote lists before changing the current list or its selection.
    if [-7, -11].include?(id)
      mentions = forum_fetch(nil) { EltenLink::Forum.list_mentions(elten_link, all: id == -11) }
      if mentions == nil
        $scene = @return_scene || Scene_Main.new if @thrsel == nil && @grpsel == nil && @frmsel == nil
        return
      end
      @mentions = mentions
    elsif id == -8
      popular = forum_fetch(nil) { EltenLink::Forum.popular_threads(elten_link) }
      if popular == nil
        $scene = @return_scene || Scene_Main.new if @thrsel == nil && @grpsel == nil && @frmsel == nil
        return
      end
      @popular = popular
    end
    @forum = id
    index = @lastthreadindex
    @lastthreadindex = nil
    target_forum = @forums.find { |candidate| candidate.id == id }
    @forumtype = target_forum&.type || 0
    if forum_id?(id)
      @sthreads = forum_threads(id)
    else
      @sthreads=@threads.map{|t|
      case id
      when -13
        []
      when -12
        if @groups.any? { |group| group.role == 2 && group.id == t.offered } &&
          (@cat != 9 || (@query.is_a?(Struct_Forum_Group) && t.offered == @query.id))
          t
        else
          nil
          end
      when -11
              r=[]
        for mention in @mentions
          if t.id == mention.thread
            th=t.clone
            th.mention = mention
            r.push(th)
          end
        end
        r
              when -10
        if t.marked == true
          t
        else
          nil
          end
      when -9
        if t.author == Session.name
          t
        else
          nil
          end
              when -8
        if @popular.include?(t.id) and t.readposts <= t.posts / 1.1
          t
        else
          nil
          end
      when -7
        r=[]
        for mention in @mentions
          if t.id == mention.thread
            th=t.clone
            th.mention = mention
            r.push(th)
          end
        end
        r
      when -6
        folfor = []
        for forum in @forums
          folfor.push(forum.id) if forum.followed == true
        end
        if folfor.include?(t.forum.id) and t.readposts < t.posts
          t
        else
          nil
          end
      when -4
        folfor = []
        for forum in @forums
          folfor.push(forum.id) if forum.followed == true
        end
        if folfor.include?(t.forum.id) and t.readposts == 0
          t
        else
          nil
          end
      when -3
        t if @results.key?(t.id)
      when -2
        if t.followed == true and t.readposts < t.posts
          t
        else
          nil
          end
      when -1
        if t.followed == true
          t
        else
          nil
          end
      when 0
        t
      else
        if t.forum.id == id
          t
        else
          nil
          end
      end
      }.compact.flatten
    end
    if id == -3 && @results.each_value.any?
      @sthreads.sort_by! { |thread| [-(@results[thread.id] || thread.lastupdate), -thread.id] }
    elsif id == -8
      @sthreads.sort! { |a, b| @popular.index(a.id) <=> @popular.index(b.id) }
    end
    if id == -7 or id==-11
      @sthreads.sort! { |a, b| b.mention.time<=>a.mention.time }
    end
    if id == -2 and @sthreads.size == 0
      alert(p_("Forum", "No new posts in followed threads"))
      return $scene = Scene_Main.new
    end
    if id == -4 and @sthreads.size == 0
      alert(p_("Forum", "No new threads on the followed forums"))
      return $scene = Scene_Main.new
    end
    if id == -6 and @sthreads.size == 0
      alert(p_("Forum", "No new posts on the followed forums"))
      return $scene = Scene_Main.new
    end
    if id == -7 and @sthreads.size == 0
      alert(p_("Forum", "No new mentions"))
      return $scene = Scene_Main.new
    end
    index = @sthreads.size - 1 if index!=nil && index >= @sthreads.size
    index ||= @sthreads.index do |thread|
      id == -11 ? thread.mention && @tc&.mention && thread.mention.id == @tc.mention.id : thread.id == @pre
    end
    index ||= 0
    if !(@pre==nil&&@preparam!=nil)
    @pre = nil
    @preparam = nil
    end
    thrselh = [nil, p_("Forum", "Author"), p_("Forum", "posts"), p_("Forum", "Unread")]
    thrselh[4]=nil if id==-11
    thrselh << p_("Forum", "Last activity")
    column = LocalConfig["ForumColumnThread", type: :numeric] || 0
    header = thread_list_header(id, target_forum)
    if refresh_failed
      header = p_("Forum", "Could not refresh the forum. Showing the last loaded list. %{forum}") % { forum: header }
    end
    @thrsel = TableBox.new(thrselh, thread_rows(id), index: index, header: header,
      quiet: true, flags: ListBox::Flags::Tagged, column: column)
    @sthreads.each_with_index do |thread, i|
      apply_thread_row_states(i, thread, id)
    end
    @thrsel.trigger(:move)
    @thrsel.bind_context(p_("Forum", "Forum")) { |menu| context_threads(menu) }
    if @tag != nil
      @thrsel.tag = @tag
      @tag = nil
    end
    @thrsel.focus(announce_header: announce_header)
    loop do
      loop_update
      @thrsel.update
      LocalConfig["ForumColumnThread"] = @thrsel.column if LocalConfig["ForumColumnThread", type: :numeric] != @thrsel.column
      if (key_pressed?(:key_left) and !key_held?(0x10)) or key_pressed?(:key_escape)
        cancel_return_refresh
        return $scene=@return_scene if @return_scene!=nil
        return $scene=Scene_Main.new if @pre==nil && (forum_target?(@preparam) || @preparam.is_a?(Integer))
        if id == -12 && @cat == 9
          @grpsetindex = @query.id if @query.is_a?(Struct_Forum_Group)
          return groupsmain(9, announce_header: false)
        elsif forum_id?(id)
          @frmsetid = id
          return forumsmain(announce_header: false)
        elsif id == -2 or id == -4 or id == -6 or id == -7
          return $scene = Scene_Main.new
        else
          @grpsetindex = @query.groupid if id == -3 && @query.is_a?(Struct_Forum_SearchQuery)
          return groupsmain(announce_header: false)
        end
      end
      if (key_pressed?(:key_enter) || (key_pressed?(:key_right) && !key_held?(0x10))) && !@sthreads.empty?
        threadopen(@thrsel.index)
      end
      break if $scene!=self
      if @return_refresh && (result = @return_refresh.task.take)
        finish_return_refresh(id, result)
        break if $scene != self
      end
    end
  end

  def threadopen(index)
    g=@sthreads[index].forum.group
    groupmotddlg(g, false) if g.hasnewmotd && (g.role == 1 || g.role == 2)
            return_scene = nil
            if @return_scene!=nil
              return_scene = Scene_Forum.new(
                @sthreads[index].id,
                Scene_Forum.forum_target(@sthreads[index].forum.id),
                return_scene: @return_scene
              )
            end
            if @group == -5 && @forum != -3
          $scene = Scene_Forum_Thread.new(@sthreads[index], -5, @cat, @query, nil, return_scene, @thrsel.tag)
        else
          if @forum == -7 or @forum==-11
            $scene = Scene_Forum_Thread.new(@sthreads[index], @forum, @cat, @query, @sthreads[@thrsel.index].mention, return_scene, @thrsel.tag)
          else
                        $scene = Scene_Forum_Thread.new(@sthreads[index], @forum, @cat, @query, nil, return_scene, @thrsel.tag)
          end
        end
    end
  
  def thread_move_forums(source_forum)
    group_order = {}
    @groups.each_with_index { |group, index| group_order[group.id] = index }
    forum_order = {}
    @forums.each_with_index { |forum, index| forum_order[forum.id] = index }
    current_group_id = source_forum.group.id

    @forums.select { |forum|
      forum_group_moderator?(forum.group)
    }.sort_by { |forum|
      priority = if forum.id == source_forum.id
        0
      elsif forum.group.id == current_group_id
        1
      else
        2
      end
      group_index = priority == 2 ? group_order.fetch(forum.group.id, @groups.size) : 0
      [priority, group_index, forum_order.fetch(forum.id, @forums.size)]
    }
  end

  def context_threads(menu)
    if @forum == -3 && @query.is_a?(Struct_Forum_Group)
      menu.option(p_("Forum", "Show forums")) { forumsmain(@query.id) }
    end
    group = Struct_Forum_Group.new
    for f in @forums
      group = f.group if f.id == @forum
    end
    if @sthreads.size > 0
      menu.option(p_("Forum", "Open")) {
        threadopen(@thrsel.index)
      }
      thread = @sthreads[@thrsel.index]
      copy_forum_url_option(menu, "thread", thread.id)
      if thread.readposts < thread.posts
        menu.option(p_("Forum", "Mark this thread as read"), nil, "w") {
          unread = thread.posts - thread.readposts
          if unread < 100 or confirm(p_("Forum", "All posts in this thread will be marked as read. Are you sure you want to continue?"))
            if forum_attempt(nil) {
              EltenLink::Forum.mark_thread_as_read(elten_link, thread_id: thread.id)
            }
              mark_thread_read_locally(thread.id)
              alert(p_("Forum", "The thread has been marked as read."))
            end
          end
        }
      end
            s = p_("Forum", "Mark this thread")
      s = p_("Forum", "Unmark this thread") if @sthreads[@thrsel.index].marked== true
      menu.option(s, nil, "h") {
      if requires_premiumpackage("courier")
      m=0
      m=1 if @sthreads[@thrsel.index].marked== false
          if forum_attempt(nil) {
            EltenLink::Forum.set_thread_marked(elten_link, thread_id: @sthreads[@thrsel.index].id, marked: m)
          }
            if m==0
            alert(p_("Forum", "Thread unmarked"))
          else
            alert(p_("Forum", "Thread marked"))
            end
            Scene_Forum.invalidate_structure!
            @sthreads[@thrsel.index].marked = !@sthreads[@thrsel.index].marked
            if @forum == -10
              threadsmain(@forum)
            end
          end
          end
      }
            s = p_("Forum", "Follow this thread")
      s = p_("Forum", "Unfollow this thread") if @sthreads[@thrsel.index].followed == true
      menu.option(s, nil, "l") {
        if @sthreads[@thrsel.index].followed == false
          if forum_attempt(nil) {
            EltenLink::Forum.follow_thread(elten_link, thread_id: @sthreads[@thrsel.index].id)
          }
            alert(p_("Forum", "You are now following this thread."))
            Scene_Forum.invalidate_structure!
            @sthreads[@thrsel.index].followed = true
          end
        else
          if forum_attempt(nil) {
            EltenLink::Forum.unfollow_thread(elten_link, thread_id: @sthreads[@thrsel.index].id)
          }
            alert(p_("Forum", "You are no longer following this thread."))
            Scene_Forum.invalidate_structure!
            @sthreads[@thrsel.index].followed = false
            if @forum == -1
              @lastthreadindex = @thrsel.index
              threadsmain(@forum)
            end
          end
        end
      }
      menu.option(p_("Forum", "Thread statistics"), nil, "d") {
      t=forum_fetch(nil, nil) { EltenLink::Forum.thread_stats(elten_link, thread_id: @sthreads[@thrsel.index].id) }
      s=""
      if t != nil
        s+=p_("Forum", "Followers: %{count_followers}")%{:count_followers=>t.followers}+"\n"
        s+=p_("Forum", "All mentions: %{count_mentions}")%{:count_mentions=>t.mentions}+"\n"
        s+=p_("Forum", "Unique authors: %{count_authors}")%{:count_authors=>t.authors}+"\n"
        s+=p_("Forum", "Readers: %{count_readers}")%{:count_readers=>t.readers}+"\n"
        s+=p_("Forum", "Users that have read less than 50 percent of posts: %{count_readers}")%{:count_readers=>t.readers_below_half}+"\n"
        s+=p_("Forum", "Users that have read over 90 percent of posts: %{count_readers}")%{:count_readers=>t.readers_above_90}+"\n"
        s+=p_("Forum", "Users that have read all posts: %{count_readers}")%{:count_readers=>t.readers_all}+"\n"
      end
      input_text(p_("Forum", "Thread statistics summary"), flags: EditBox::Flags::ReadOnly, text: s, escapable: true)
      }
    end
    forum=@forum
    @forums.each {|f| forum=f if f.id==@forum}
    if forum.is_a?(Struct_Forum_Forum) and @noteditable!=true and ((group.public==true and group.open==true) or [1,2].include?(group.role)) and group.role!=3 and (!forum.closed || forum_group_moderator?(group))
      menu.option(p_("Forum", "New thread"), nil, "n") {
        newthread
        getcache
        threadsmain(@forum)
      }
    end
    if @sthreads.size > 0
      if (Session.moderator == 1 && @sthreads[@thrsel.index].forum.group.recommended) || @sthreads[@thrsel.index].forum.group.role == 2
        menu.submenu(p_("Forum", "Moderation")) {|m|
        m.option(p_("Forum", "Move thread"), nil, "O") {
          selt = []
          ind = 0
          mforums = thread_move_forums(@sthreads[@thrsel.index].forum)
          for f in mforums
            selt.push(f.fullname + " (" + f.group.name + ")")
            ind = selt.size-1 if f.id == @sthreads[@thrsel.index].forum.id
          end
          destination = selector(selt, header: p_("Forum", "Thread destination"), start_index: ind, cancel_index: -1)
          if destination != -1
            if forum_attempt(nil) {
              EltenLink::Forum.move_thread(elten_link, thread_id: @sthreads[@thrsel.index].id, forum_id: mforums[destination].id)
            }
              alert(p_("Forum", "The thread has been moved."))
              getcache
              @lastthreadindex = @thrsel.index
              threadsmain(@forum)
            end
          end
        }
        m.option(p_("Forum", "Edit title and tags"), nil, "e") {
          if edit_thread_title_and_tags(@sthreads[@thrsel.index])
            getcache
            @lastthreadindex = @thrsel.index
            threadsmain(@forum)
          end
        }
        m.option(p_("Forum", "Delete thread"), nil, "-") {
          confirm(p_("Forum", "Do you really want to delete thread %{thrname}?")%{ :thrname => @sthreads[@thrsel.index].name }) do
            if forum_attempt(nil) {
              EltenLink::Forum.delete_thread(elten_link, thread_id: @sthreads[@thrsel.index].id)
            }
              alert(p_("Forum", "This thread has been deleted."))
              getcache
              @lastthreadindex = @thrsel.index
              threadsmain(@forum)
            end
          end
        }
        s = p_("Forum", "Close thread")
        s = p_("Forum", "Open thread") if @sthreads[@thrsel.index].closed and (Session.moderator == 1 && @sthreads[@thrsel.index].forum.group.recommended) || @sthreads[@thrsel.index].forum.group.role == 2
        m.option(s, nil, "k") {
          clo = ((@sthreads[@thrsel.index].closed) ? 0 : 1)
          if forum_attempt(nil) {
            EltenLink::Forum.set_thread_closed(elten_link, thread_id: @sthreads[@thrsel.index].id, closed: clo)
          }
            Scene_Forum.invalidate_structure!
            if @sthreads[@thrsel.index].closed
              @sthreads[@thrsel.index].closed = false
              refresh_thread_row
              alert(p_("Forum", "The thread has been opened"))
            else
              @sthreads[@thrsel.index].closed = true
              refresh_thread_row
              alert(p_("Forum", "The thread has been closed"))
            end
          end
        }
        s = p_("Forum", "Pin thread")
        s = p_("Forum", "Unpin thread") if @sthreads[@thrsel.index].pinned and (Session.moderator == 1 && @sthreads[@thrsel.index].forum.group.recommended) || @sthreads[@thrsel.index].forum.group.role == 2
        m.option(s, nil, "p") {
          pin = ((@sthreads[@thrsel.index].pinned) ? 0 : 1)
          if forum_attempt(nil) {
            EltenLink::Forum.set_thread_pinned(elten_link, thread_id: @sthreads[@thrsel.index].id, pinned: pin)
          }
            Scene_Forum.invalidate_structure!
            if @sthreads[@thrsel.index].pinned
              @sthreads[@thrsel.index].pinned = false
              refresh_thread_row
              alert(p_("Forum", "Thread has been unpinned"))
            else
              @sthreads[@thrsel.index].pinned = true
              refresh_thread_row
              alert(p_("Forum", "Thread has been pinned"))
            end
          end
        }
        if @sthreads[@thrsel.index].offered==0
        m.option(p_("Forum", "Offer this thread to another group"), nil, "o") {
        dest = select_thread_offer_group([@sthreads[@thrsel.index]])
        if dest
        if forum_attempt(nil) {
          EltenLink::Forum.offer_thread(elten_link, thread_id: @sthreads[@thrsel.index].id, group_id: dest.id)
        }
          alert(p_("Forum", "The offer has been created"))
          Scene_Forum.invalidate_structure!
          @sthreads[@thrsel.index].offered=dest.id
          end
        end
        @thrsel.focus
        }
      else
        m.option(p_("Forum", "Withdraw the offer of this thread"), nil, "o") {
        if forum_attempt(nil) {
          EltenLink::Forum.offer_thread(elten_link, thread_id: @sthreads[@thrsel.index].id, group_id: 0)
        }
          alert(p_("Forum", "The offer has been withdrawn."))
          Scene_Forum.invalidate_structure!
          @sthreads[@thrsel.index].offered=0
          end
        @thrsel.focus
        }
        end
        m.option(p_("Forum", "Mass Actions"), nil, "\\") {
        moderation_mass_threads
        }
        }
      end
      if @sthreads[@thrsel.index].offered>0
        gr=nil
        suc=false
        for g in @groups
          if g.id==@sthreads[@thrsel.index].offered and g.role==2
          suc=true
          gr=g
          end
        end
        if suc
          menu.submenu(p_("Forum", "Thread transfer offer to group %{groupname}")%{:groupname=>gr.name}) {|m|
          m.option(p_("Forum", "Accept this offer"), nil, "A") {
            forums=[]
            for f in @forums
              forums.push(f) if f.group.id==gr.id
            end
            if forums.size>0
              ind=selector(forums.map{|f|f.fullname}, header: p_("Forum", "Select destination forum"), start_index: 0, cancel_index: -1)
              if ind>=0
                dest=forums[ind]
if forum_attempt(nil) {
  EltenLink::Forum.accept_thread_offer(elten_link, thread_id: @sthreads[@thrsel.index].id, forum_id: dest.id)
}
  Scene_Forum.invalidate_structure!
  @sthreads[@thrsel.index].offered=0
  @sthreads[@thrsel.index].forum=dest
  alert(p_("Forum", "Offer accepted"))
  end
                end
              end
              @sthreads.delete_at(@thrsel.index)
              @thrsel.rows.delete_at(@thrsel.index)
              @thrsel.reload
              @thrsel.focus
          }
          m.option(p_("Forum", "Refuse this offer"), nil, "R") {
          if forum_attempt(nil) {
            EltenLink::Forum.refuse_thread_offer(elten_link, thread_id: @sthreads[@thrsel.index].id)
          }
            alert(p_("Forum", "Offer refused"))
            Scene_Forum.invalidate_structure!
            @sthreads[@thrsel.index].offered=0
            if @forum==-12
              @sthreads.delete_at(@thrsel.index)
              @thrsel.rows.delete_at(@thrsel.index)
              @thrsel.reload
            end
          end
          @thrsel.focus
          }
          }
          end
        end
    end
    menu.option(_("Refresh"), nil, "r") {
      next unless getcache
      @pre = @sthreads[@thrsel.index].id if @sthreads[@thrsel.index] != nil
      usequery if @forum == -3
      threadsmain(@forum)
    }
  end

  def select_thread_offer_group(threads)
    source_ids = threads.map { |thread| thread.forum.group.id }.uniq
    groups = @groups.select do |group|
      !source_ids.include?(group.id)
    end.sort { |a, b| polsorter(a.name, b.name) }
    categories = [
      [p_("Forum", "Groups I moderate"), groups.select { |group| group.role == 2 }],
      [p_("Forum", "Groups I belong to"), groups.select { |group| group.role > 0 }],
      [p_("Forum", "All groups"), groups]
    ]
    if groups.empty?
      alert(p_("Forum", "No eligible destination groups."))
      return nil
    end
    category_list = TableBox.new([nil, p_("Forum", "Groups")],
      categories.map { |label, entries| [label, entries.size.to_s] },
      header: p_("Forum", "Offer threads to a group"))
    lists = categories.map do |label, entries|
      TableBox.new([nil, p_("Forum", "Administrator")],
        entries.map { |group| [group.name, group.founder] }, header: label)
    end
    loop do
      return nil unless category_list.wait_for_item
      index = category_list.index
      list = lists[index]
      return categories[index][1][list.index] if list.wait_for_item
    end
  end

  def moderation_mass_threads
    mthreads = @sthreads.select{|m|(Session.moderator == 1 && m.forum.group.recommended) || m.forum.group.role == 2}
    index = mthreads.find_index(@sthreads[@thrsel.index]) || 0
    form = Form.new([
      lst_threads = ListBox.new(mthreads.map { |thread| thread_row_title(thread) }, header: p_("Forum", "Threads"), index: index, flags: ListBox::Flags::MultiSelection),
      btn_move = Button.new(p_("Forum", "Move")),
      btn_offer = Button.new(p_("Forum", "Offer")),
      btn_open = Button.new(p_("Forum", "Open threads")),
      btn_close = Button.new(p_("Forum", "Close threads")),
      btn_delete = Button.new(p_("Forum", "Delete")),
      btn_cancel = Button.new(_("Cancel"))
    ])
    form.cancel_button = btn_cancel
    btn_cancel.on(:press) {
      form.resume
      @thrsel.focus
    }
    proceed = Proc.new { |action|
      selected = lst_threads.multiselections.map { |i| mthreads[i] }
      if moderation_mass_threads_proceed(selected, action)
        form.resume
        getcache
        @lastthreadindex = @thrsel.index
        threadsmain(@forum)
      else
        form.focus
      end
    }
    btn_move.on(:press) { proceed.call(:move) }
    btn_offer.on(:press) { proceed.call(:offer) }
    btn_open.on(:press) { proceed.call(:open) }
    btn_close.on(:press) { proceed.call(:close) }
    btn_delete.on(:press) { proceed.call(:delete) }
    form.wait
  end

def moderation_mass_threads_proceed(threads, action)
  if threads.size==0
    alert(p_("Forum", "No threads selected"))
    return false
  end
  header = ""
  label = ""
  case action
  when :move
    header = np_("Forum", "%{count} thread to move", "%{count} threads to move", threads.size)%{:count=>threads.size}
    label=p_("Forum", "Move")
    when :delete
      header = np_("Forum", "%{count} thread to delete", "%{count} threads to delete", threads.size)%{:count=>threads.size}
      label=p_("Forum", "Delete")
      when :offer
        header = np_("Forum", "%{count} thread to move", "%{count} threads to offer", threads.size)%{:count=>threads.size}
label=p_("Forum", "Offer")
      when :open
        header = np_("Forum", "%{count} thread to open", "%{count} threads to open", threads.size)%{:count=>threads.size}
        label=p_("Forum", "Open threads")
      when :close
        header = np_("Forum", "%{count} thread to close", "%{count} threads to close", threads.size)%{:count=>threads.size}
        label=p_("Forum", "Close threads")
        end
form = Form.new([
lst_threads = ListBox.new(threads.map { |thread| thread_row_title(thread) }, header: header),
btn_proceed = Button.new(label),
btn_cancel = Button.new(_("Cancel"))
])
ret=false
form.cancel_button = btn_cancel
btn_cancel.on(:press) {form.resume}
btn_proceed.on(:press) {
case action
when :move
          selt = []
          ind = 0
          mforums = thread_move_forums(threads[0].forum)
          for f in mforums
            selt.push(f.fullname + " (" + f.group.name + ")")
            ind = selt.size-1 if f.id == threads[0].forum.id
          end
          destination = selector(selt, header: p_("Forum", "Threads destination"), start_index: ind, cancel_index: -1)
          if destination != -1
            if forum_attempt(nil) {
              EltenLink::Forum.move_threads(elten_link, thread_ids: threads.map(&:id), forum_id: mforums[destination].id)
            }
              alert(p_("Forum", "Selected threads have been moved."))
              ret=true
              form.resume
              end
            else
              form.focus
              end
            when :delete
              if forum_attempt(nil) {
                EltenLink::Forum.delete_threads(elten_link, thread_ids: threads.map(&:id))
              }
              alert(p_("Forum", "Selected threads have been deleted."))
              ret=true
              form.resume
              end
when :offer
          dest = select_thread_offer_group(threads)
        if dest
        if forum_attempt(nil) {
          thread_ids = threads.select { |thread| thread.offered == 0 }.map(&:id)
          EltenLink::Forum.offer_threads(elten_link, thread_ids: thread_ids, group_id: dest.id) unless thread_ids.empty?
        }
                alert(p_("Forum", "The offer has been created"))
                ret=true
                form.resume
                end
        end
      when :open, :close
        closed = action == :close
        if forum_attempt(nil) {
          EltenLink::Forum.set_threads_closed(elten_link, thread_ids: threads.map(&:id), closed: closed)
        }
        alert(closed ? p_("Forum", "Selected threads have been closed.") : p_("Forum", "Selected threads have been opened."))
        ret=true
        form.resume
              else
                @thrsel.focus
                end
        end
        }
form.wait
        return ret
    end  

    def newthread
    type=@forumtype
    if type==2
      type=selector([p_("Forum", "Text post"), p_("Forum", "Audio post")], header: p_("Forum", "Select first post type"), start_index: 0, cancel_index: -1)
      return if type==-1
      end
    fields = []
    thread = text = ""
    rectitlest = recpostst = 0
    forums = []
    forumclasses = []
    forumindex = 0
    for g in @groups
      for f in @forums
        if f.type == @forumtype && (!f.closed || forum_group_moderator?(f.group))
          if f.group.id == g.id
            forums.push(f.fullname + " (#{g.name})")
            forumclasses.push(f)
            forumindex = forums.size - 1 if f.id == @forum
          end
        end
      end
    end
    draft_data = { "title" => "", "text" => "", "markdown" => false, "forum_id" => @forum }
    if type == 0
      template = select_thread_template(forumclasses[forumindex])
      return if template == false
      template_id = template && template["id"]
      draft_key = template_id ? "editor:#{@forum}:template:#{template_id}" : "editor:#{@forum}:manual"
      draft = Draft.new(draft_key, config_key: "ForumDrafts", collection: "forum_drafts",
        empty: proc { |data|
          data["text"].to_s == "" && data["title"].to_s == "" && data.fetch("template_tags", []).empty? &&
            data.fetch("template_answers", {}).values.all? { |value| value == nil || value == false || value == "" || value == [] }
        })
      draft_data = draft.restore(draft_data, editor: true, fallback_key: "editor:#{@forum}") { |stored|
        (stored["template_id"] || stored.dig("template", "id")) == template_id
      }
      draft_data["template_id"] = template_id
      forumindex = forumclasses.index { |forum| forum.id == draft_data["forum_id"] } || forumindex
      if template && draft_data["from_template"] != true
        draft_data = fill_thread_template(draft_data["template"] || template, draft, draft_data)
        return if draft_data == nil
      end
    end
    submission = EltenLink::Forum::Submission.new(draft_data["submission"])
    fields = [EditBox.new(p_("Forum", "Thread name"), type: 0, text: draft_data["title"].to_s, quiet: true)]
    if type == 0
      fields[1..6] = [EditBox.new(p_("Forum", "Post content"), type: EditBox::Flags::MultiLine, text: draft_data["text"], quiet: true), CheckBox.new(p_("Forum", "Use Markdown in this post"), checked: draft_data["markdown"] == true && holds_premiumpackage("courier")), nil, Button.new(p_("Forum", "Attach a poll")), nil, Button.new(p_("Forum", "Attach a file"))]
    fields[2].on(:change) {
    fields[2].checked=false if !requires_premiumpackage("courier")
    }
      else
      fields[1..6] = [OpusRecordButton.new(p_("Forum", "Audio post"), EltenPath.join(Dirs.temp, "audiopost.opus"), max_bitrate: 96, bitrate: 48), nil, nil, nil, nil, nil]
    end
    questions = []
    fields << post_question_button(questions)
    fields += [CheckBox.new(p_("Forum", "Follow this thread")), ListBox.new(forums, header: p_("Forum", "Forum"), index: forumindex), nil, Button.new(_("Cancel"))]
    form = Form.new(fields, quiet: type == 0)
    selected_tags = { draft_data["forum_id"] => draft_data.fetch("tags", {}) }
    pending_template_tags = draft_data["template_tags"]
    current_tag_forum_id = nil
    current_tags = []
    current_tag_fields = []
    fields[-4].checked = draft_data["follow"] == true
    if draft
      draft.bind(form, fields[1]) {
        { "title" => fields[0].text, "text" => fields[1].text, "markdown" => fields[2].checked, "submission" => submission.state,
          "forum_id" => forumclasses[form.fields[-3].index].id, "follow" => form.fields[-4].checked,
          "template_id" => draft_data["template_id"], "from_template" => draft_data["from_template"] == true,
          "tags" => current_tags.each_with_index.to_h { |tag, index|
            field = current_tag_fields[index]
            [tag[0].to_s, field.index > 0 ? field.options[field.index] : nil]
          } }
      }
    end
    form.fields[-3].on(:move) {
    if current_tag_forum_id!=nil
      selections=selected_tags[current_tag_forum_id]||={}
      current_tags.each_with_index do |tag, index|
        field=current_tag_fields[index]
        next if field==nil
        selections[tag[0].to_s]=field.index>0 ? field.options[field.index] : nil
      end
    end
    tin=false
    tin=true if form.index==form.fields.size-3
    forum=forumclasses[form.fields[-3].index]
    tags=forumtags(forum)
    if pending_template_tags
      selections = selected_tags[forum.id] ||= {}
      remaining = assign_thread_template_tags!(pending_template_tags, tags, selections)
      fields[0].set_text((remaining.map { |tag| "[#{tag}]" } + [fields[0].text]).reject(&:empty?).join(" "))
      pending_template_tags = nil
    end
    f=[]
    for t in tags
      options=[p_("Forum", "No tag value")]+t[2..-1]
      selected_value=selected_tags.dig(forum.id, t[0].to_s)
      selected_index=selected_value==nil ? nil : t[2..-1].find_index(selected_value)
      f.push(ListBox.new(options, header: t[1], index: selected_index==nil ? 0 : selected_index+1))
    end
    if type==1
      fields[1].timelimit=forum.group.audiolimit
      end
    if forum.group.preventpolls
      form.hide(4)
      form.hide(3)
    else
      form.show(4)
      form.show(3)
    end
    if forum.group.preventattachments
      form.hide(6)
      form.hide(5)
    else
      form.show(6)
      form.show(5)
    end
    fields[8...-4]=f
    current_tag_forum_id=forum.id
    current_tags=tags
    current_tag_fields=f
    form.index=form.fields.size-3 if tin
    }
    form.fields[-3].trigger(:move)
    form.focus if draft
    polls = []
    files = []
    send_confirmed = false
    confirm_missing_tag = lambda {
      return true if draft_data["from_template"] == true
      missing_tag_field = current_tag_fields.find { |field| field.index == 0 }
      return true if missing_tag_field == nil
      if confirm(p_("Forum", "You haven't selected all tags. Do you want to send the thread anyway?"))
        send_confirmed = true
        true
      else
        form.index = form.fields.index(missing_tag_field)
        form.focus
        false
      end
    }
    confirm_closed_forum = lambda {
      selected_forum = forumclasses[form.fields[-3].index]
      next true unless selected_forum.closed
      confirmed = confirm(p_("Forum", "The selected forum is closed. Are you sure you want to create a thread there?"))
      send_confirmed = true if confirmed
      confirmed
    }
    loop do
        loop do
      send_confirmed = false
      loop_update
      if type==0
      if form.fields[0].text_len.positive? && form.fields[1].text_len.positive?
        form.fields[-2] = Button.new(p_("Forum", "Send")) if form.fields[-2]==nil
      else
        form.fields[-2] = nil
      end
    elsif type==1
      if form.fields[1].empty?
                form.fields[-2] = nil
      else
        form.fields[-2] = Button.new(p_("Forum", "Send")) if form.fields[-2]==nil
        end
      end
      form.update
      if (key_pressed?(:key_enter) or key_pressed?(:key_space)) and form.index == 4 and polls.size < 3
        begin
          available_polls = EltenLink::Polls.by_me(elten_link)
        rescue EltenLink::Error
          alert(_("Error"))
        else
          if available_polls.size > 0
            ids = available_polls.map { |poll| poll.id }
            names = available_polls.map { |poll| poll.name }
            ind = selector(names, header: p_("Forum", "Poll to attach"), start_index: 0, cancel_index: -1)
            if ind == -1
              form.focus
            else
              if polls.include?(ids[ind])
                alert(p_("Forum", "This poll has already been added"))
              else
                polls.push(ids[ind])
                form.fields[3] ||= ListBox.new([], header: p_("Forum", "Polls"))
                form.fields[3].options.push(names[ind])
                alert(p_("Forum", "Poll has been added"))
              end
            end
          else
            alert(p_("Forum", "You haven't created any polls yet."))
          end
        end
        loop_update
      end
      if form.index == 3 and key_pressed?(0x2e)
        play_sound("editbox_delete")
        polls.delete_at(form.fields[3].index)
        form.fields[3].options.delete_at(form.fields[3].index)
        form.fields[3].index -= 1 if form.fields[3].index > 0
        if polls.size == 0
          form.fields[3] = nil
          form.index = 4
          form.focus
        else
          form.fields[3].say_option
        end
      end
      if (key_pressed?(:key_enter) or key_pressed?(:key_space)) and form.index == 6 and files.size < 3
        l = get_file(p_("Forum", "Select file to attach"), path: EltenPath.with_separator(Dirs.documents))
        if l != "" and l != nil
          if files.include?(l)
            alert(p_("Forum", "This file has already been attached"))
          else
            if File.size(l) > 16777216
              alert(p_("Forum", "This file is too large"))
            else
              files.push(l)
              form.fields[5] ||= ListBox.new([], header: p_("Forum", "Attachments"))
              form.fields[5].options.push(File.basename(l))
              alert(p_("Forum", "The file has been attached"))
            end
          end
        else
          form.focus
        end
        loop_update
      end
      if form.index == 5 and key_pressed?(0x2e)
        play_sound("editbox_delete")
        files.delete_at(form.fields[5].index)
        form.fields[5].options.delete_at(form.fields[5].index)
        form.fields[5].index -= 1 if form.fields[5].index > 0
        if files.size == 0
          form.fields[5] = nil
          form.index = 6
          form.focus
        else
          form.fields[5].say_option
        end
      end
      if type == 0
        if (key_held?(0x11) and key_pressed?(:key_enter)) or (form.fields[-2]!=nil && form.fields[-2].pressed?)
          next if !confirm_missing_tag.call
          next if !confirm_closed_forum.call
          play_sound("listbox_select") unless send_confirmed
          text = form.fields[1].text
          break
        end
      else
        if form.fields[-2]!=nil && form.fields[-2].pressed?
          next if !confirm_missing_tag.call
          next if !confirm_closed_forum.call
          break
        end
      end
      if key_pressed?(:key_escape) or form.fields[-1].pressed?
        if (!form.fields[1].is_a?(EditBox) && (form.fields[0].text=="" || confirm(p_("Forum", "Are you sure you want to cancel creating this thread?"))) && form.fields[1].delete_audio) or (form.fields[1].is_a?(EditBox) && draft.close)
        loop_update
        return
        break
      end
      end
    end
    next if ![1,2].include?(forumclasses[form.fields[-3].index].group.role) and !canjoin(forumclasses[form.fields[-3].index].group)
    name=""
    for f in form.fields[8...-4]
      if f.index>0
        name+="["+f.options[f.index]+"] " unless form.fields[0].text.include?("[#{f.options[f.index]}]")
        end
      end
      name+=form.fields[0].text
    if type == 0
      format=0
      format=form.fields[2].checked if form.fields[2]!=nil
      ft = forum_attempt(nil, p_("Forum", "Error creating thread!")) {
        attachments = submission.attachment_ids(elten_link, files)
        EltenLink::Forum.create_thread(elten_link, forumid: forumclasses[form.fields[-3].index].id, name: name, text: text, format: format, follow: form.fields[-4].checked, polls: polls, attachments: attachments, questions: questions, submission: submission)
      }
    else
      fl = form.fields[1].get_recording_file(true)
      flp = File.binread(fl)
if flp[0..3] != "OggS"
        alert(_("Error"))
        return $scene = Scene_Main.new
      end
      ft = forum_attempt(nil, p_("Forum", "Error creating thread!")) {
        EltenLink::Forum.create_audio_thread(elten_link, forumid: forumclasses[form.fields[-3].index].id, name: name, audio: flp, follow: form.fields[-4].checked, questions: questions, submission: submission)
      }
      form.fields[1].delete_audio(true) if ft
    end
    if ft
      if draft
        fields[1].set_text("")
        draft.sent
      end
      alert(p_("Forum", "Thread has been created."))
    end
    break if ft
    end
  ensure
    draft&.detach
  end
  
  def getcache(force_full: false, cached_forum_id: nil)
    structure, loaded = StructureCache.fetch(elten_link, force_full: force_full, cached_forum_id: cached_forum_id)
    use_forum_structure(structure)
    loaded
  end

  def self.getcache(client = nil, force_full: false)
    StructureCache.fetch(client || EltenLink.client(self), force_full: force_full).last
  end

  def self.invalidate_structure!
    StructureCache.with_session { |current| current.structure&.invalidate! }
  end

  def getstruct
    structure, = StructureCache.fetch(elten_link)
    use_forum_structure(structure)
    StructureCache.export(structure)
  end

  def self.getstruct(require_fresh: false)
    structure, loaded = StructureCache.fetch(EltenLink.client(self))
    return nil if require_fresh && !loaded
    StructureCache.export(structure)
  end

  private def use_forum_structure(structure)
    @groups = structure&.groups || []
    @forums = structure&.forums || []
    @threads = structure&.threads || []
  end

  def usequery
    if @query.is_a?(String) && !@query.empty?
      @results = matching_post_dates(@query)
      return
    end

    @results = {}
    unless @query.is_a?(Struct_Forum_SearchQuery)
      @threads.each do |thread|
        next if @query.is_a?(Struct_Forum_Group) && thread.forum.group.id != @query.id
        @results[thread.id] = nil
      end
      return
    end

    fields = @query.phrase_in
    post_dates = fields.include?(:content) ? matching_post_dates(@query.phrase, transcriptions: @query.transcriptions) : {}
    if fields.include?(:author)
      post_dates.merge!(matching_post_dates(@query.phrase, type: "author")) { |_, content, author| [content, author].compact.max }
    end
    phrase = @query.phrase.downcase
    search_titles = fields.include?(:name) || fields.include?(:title)
    scoped_threads = @query.threadids&.to_h { |id| [id.to_i, true] }

    @threads.each do |thread|
      title_match = search_titles && thread.name.downcase.include?(phrase)
      next unless title_match || post_dates.key?(thread.id)

      group = thread.forum.group
      in_scope = if scoped_threads
        scoped_threads.key?(thread.id)
      else
        joined = group.role == 1 || group.role == 2
        @query.groupid == group.id || @query.forumid == thread.forum.id ||
          @query.thread_in.include?(joined ? :joined : :notjoined) ||
          (group.recommended && @query.thread_in.include?(:recommended))
      end
      @results[thread.id] = title_match ? nil : post_dates[thread.id] if in_scope
    end
  end

  private def matching_post_dates(phrase, type: nil, transcriptions: false)
    results = forum_fetch([], nil) { EltenLink::Forum.search(elten_link, query: phrase, type: type, transcriptions: transcriptions) }
    results.to_h { |result| [result.thread, result.last_match_date] }
  end
end

class Scene_Forum_Thread
  include ForumSceneClient

  POST_FIELDS = 5

  FORUM_SIGNATURE_MODE_KEY = "ForumSignatureMode"
  FORUM_LIKE_COUNT_SOUND_KEY = "ForumLikeCountSound"
  REPORT_SUGGESTION_RANGE_LIMIT = 4_096
  SIGNATURE_MODE_NONE = "none"
  SIGNATURE_MODE_SOUND = "sound"
  SIGNATURE_MODE_TEXT = "text"
  SIGNATURE_MODE_HIDDEN = "hidden"
  SIGNATURE_MODES = [
    SIGNATURE_MODE_NONE,
    SIGNATURE_MODE_SOUND,
    SIGNATURE_MODE_TEXT,
    SIGNATURE_MODE_HIDDEN
  ].freeze

  def initialize(thread, param = nil, cat = 0, query = "", mention = nil, scene=nil, tag=nil, show_mention_on_open: false)
    @threadclass=thread
    @param = param
    @cat = cat
    @query = query
    @mention = mention
    @show_mention_on_open = show_mention_on_open && mention_has_content?(mention)
    @scene=scene
    @tag=tag
    forum_fetch(nil, nil) { EltenLink::Forum.notice_mention(elten_link, mention_id: mention.id) } if mention != nil
  end

  def can_post_to_closed_thread?
    Session.logged? && @threadclass.closed && @threadclass.forum.group.role != 3 && forum_group_moderator?(@threadclass.forum.group)
  end

  def main
    if @threadclass.is_a?(Integer)
      thread_id = @threadclass
      structure = Scene_Forum.getstruct(require_fresh: true)
      return $scene = (@scene || Scene_Main.new) if structure == nil
      @threadclass = structure['threads'].to_a.find { |thread| thread.id == thread_id }
    end
    if @threadclass == nil
      alert(p_("Forum", "The thread is unavailable. It may have been deleted or you may not have access to it."))
      $scene = @scene || Scene_Main.new
      return
    end
    @thread=@threadclass.id
    if !Session.logged?
      @noteditable = true
    elsif @threadclass.closed
      @noteditable = true
    else
      @noteditable = false
      @noteditable = true if (![1, 2].include?(@threadclass.forum.group.role) and @threadclass.forum.group.open == false) or @threadclass.forum.group.role == 3
    end
refresh
return $scene=(@scene || Scene_Forum.new(@thread, @param, @cat, @query, @threadclass, @tag)) if @form==nil
    loop do
      loop_update
      if @thread_playback_id && @form.index < @posts.size * POST_FIELDS &&
          keyboard_binding_pressed?([:space, :shift], first: true) &&
          current_speechsequence&.id == @thread_playback_id &&
          speech_output.pause_supported? && (speech_actived || speech_output.paused?)
        speech_togglepause
        next
      end
      @form.update
      if @closed_thread_reply_button != nil && @closed_thread_reply_button.pressed?
        @noteditable = false
        @form.index = @postscount * POST_FIELDS + ((@type == 2) ? 0 : 1)
        refresh
        next
      end
      if @noteditable == false
        case @posttype
        when 0
          textsendupdate
        when 1
          audiosendupdate
        end
      end
      if key_pressed?(:key_escape) or @form.fields[-1].pressed?
        if @reply_draft == nil || @reply_draft.close
          r=true
          f=@form.fields[@form.fields.size-8]
          r=f.delete_audio if @posttype==1 && f!=nil
          if r==true
        speech_stop
        if @scene==nil
        $scene = Scene_Forum.new(@thread, @param, @cat, @query, @threadclass, @tag,
          preview_return: @preview_return && @followed == @threadclass.followed)
      else
        $scene=@scene
        end
        @reply_draft&.detach
        return
      else
        bind_reply_draft
      end
      end
      end
      if key_pressed?(:key_enter) and @form.index < @postscount * POST_FIELDS and @form.index % POST_FIELDS == 1
        pl = @posts[@form.index / POST_FIELDS].polls[@form.fields[@form.index].index]
        voted = false
        begin
          voted = EltenLink::Polls.voted?(elten_link, pl)
        rescue EltenLink::Error
          voted = false
        end
        selt = [p_("Polls", "Vote"), p_("Polls", "Show results"), p_("Polls", "Show report")]
        selt[0] = nil if voted || !Session.logged? || isbanned(Session.name)
        case menuselector(selt)
        when 0
          insert_scene(Scene_Polls_Answer.new(pl.to_i, Scene_Main.new))
        when 1
          insert_scene(Scene_Polls_Results.new(pl.to_i, Scene_Main.new))
          when 2
            insert_scene(Scene_Polls_Report.new(pl.to_i, Scene_Main.new))
        end
        loop_update
        @form.focus
      end
      if key_pressed?(:key_enter) and @form.index < @postscount * POST_FIELDS and @form.index % POST_FIELDS == 2
        fl = @posts[@form.index / POST_FIELDS].attachments[@form.fields[@form.index].index]
        process_attachment(fl)
@form.focus
        loop_update
      end
      if ((key_pressed?(:key_space) or key_pressed?(:key_enter)) and @form.index == @fields.size - 2) and @attachments.size < 3
        l = get_file(p_("Forum", "Select file to attach"), path: EltenPath.with_separator(Dirs.documents))
        if l != "" and l != nil
          if @attachments.include?(l)
            alert(p_("Forum", "This file has already been attached"))
          else
            if File.size(l) > 16777216
              alert(p_("Forum", "This file is too large"))
            else
              @attachments.push(l)
              @form.fields[@form.fields.size - 3] ||= ListBox.new([], header: p_("Forum", "Attachments"))
              @form.fields[@form.fields.size - 3].options.push(File.basename(l))
              alert(p_("Forum", "The file has been attached"))
            end
          end
        else
          @form.focus
        end
        loop_update
      end
      if @form.index == @form.fields.size - 3 and key_pressed?(0x2e)
        play_sound("editbox_delete")
        @attachments.delete_at(@form.fields[@form.fields.size - 3].index)
        @form.fields[@form.fields.size - 3].options.delete_at(@form.fields[@form.fields.size - 3].index)
        @form.fields[@form.fields.size - 3].index -= 1 if @form.fields[@form.fields.size - 3].index > 0
        if @attachments.size == 0
          @form.fields[@form.fields.size - 3] = nil
          @form.index = @form.fields.size - 2
          @form.focus
        else
          @form.fields[@form.fields.size - 3].say_option
        end
      end
      break if $scene != self
    end
  end
  
  def question_display_button(post)
    return nil unless post.questions_count > 0
    label = post.questions_count == 1 ? p_("Forum", "Show attached question") : p_("Forum", "Show attached questions")
    button = Button.new(label)
    button.on(:press) { open_post_questions(post) }
    button
  end

  def update_question_display(post)
    index = @posts.index(post) * POST_FIELDS
    @form.fields[index + 3] = question_display_button(post)
    @form.index = index if @form.fields[@form.index] == nil
    @form.focus
  end

  def open_post_questions(post)
    show_post_questions(post)
    update_question_display(post)
  end

  def show_post_questions(post)
    data = forum_fetch(nil) { EltenLink::Forum.post_questions(elten_link, post_id: post.id) }
    return if data == nil
    focused_question = nil
    selected_answers = {}
    loop do
      questions = data.fetch("questions")
      post.questions_count = questions.size
      fields = []
      tables = []
      withdrawals = []
      questions.each do |question|
        rows = question["answers"].map do |answer|
          [answer["text"], answer["users"].join(", "), answer["id"] == question["selected_answer"] ? p_("Forum", "Your answer") : nil]
        end
        selected = selected_answers[question["id"]] || question["selected_answer"]
        index = question["answers"].index { |answer| answer["id"] == selected } || 0
        table = TableBox.new([p_("Forum", "Answer"), p_("Forum", "Respondents"), p_("Forum", "Status")],
          rows, header: question["text"], index: index)
        withdraw = question["selected_answer"] ? Button.new(p_("Forum", "Withdraw my answer")) : nil
        fields.concat([table, withdraw])
        tables << table
        withdrawals << withdraw
      end
      close = Button.new(_("Close"))
      fields << close
      index = questions.index { |question| question["id"] == focused_question }
      form = Form.new(fields, index: index ? index * 2 : 0)
      refreshed = nil
      form.bind_context do |menu|
        question = form.index < questions.size * 2 ? questions[form.index / 2] : nil
        menu.option(_("Refresh"), nil, "r") do
          refreshed = forum_fetch(nil) { EltenLink::Forum.post_questions(elten_link, post_id: post.id) }
        end
        if data["can_add"]
          menu.option(p_("Forum", "Attach a question")) do
            definition = edit_question_definition
            if definition
              refreshed = forum_fetch(nil) { EltenLink::Forum.create_post_question(elten_link, post_id: post.id, question: definition) }
            end
          end
        end
        if question && question["can_edit"]
          menu.option(p_("Forum", "Edit question")) do
            definition = edit_question_definition(question)
            if definition
              refreshed = forum_fetch(nil) { EltenLink::Forum.edit_post_question(elten_link, post_id: post.id, question_id: question["id"], question: definition) }
            end
          end
        end
        if question && question["can_delete"]
          menu.option(p_("Forum", "Delete question")) do
            if confirm(p_("Forum", "Delete this question and all its answers?"))
              refreshed = forum_fetch(nil) { EltenLink::Forum.delete_post_question(elten_link, post_id: post.id, question_id: question["id"]) }
            end
          end
        end
      end
      loop do
        loop_update
        form.update
        return if key_pressed?(:key_escape) || close.pressed?
        question = form.index < questions.size * 2 ? questions[form.index / 2] : nil
        if question
          number = form.index / 2
          answer = form.index.even? && key_pressed?(:key_enter) ? question["answers"][tables[number].index] : nil
          if (withdrawals[number] && withdrawals[number].pressed?) || (answer && answer["id"] == question["selected_answer"])
            if confirm(p_("Forum", "Are you sure you want to withdraw your answer?"))
              refreshed = update_post_question_answer do
                EltenLink::Forum.withdraw_post_question_answer(elten_link, post_id: post.id, question_id: question["id"])
              end
            end
            loop_update
            form.focus unless refreshed
          elsif answer && data["can_answer"]
            refreshed = update_post_question_answer do
              EltenLink::Forum.answer_post_question(elten_link, post_id: post.id, question_id: question["id"], answer_id: answer["id"])
            end
          end
        end
        next unless refreshed
        focused_question = question && question["id"]
        questions.each_with_index do |item, i|
          selected_answers[item["id"]] = item["answers"][tables[i].index]&.fetch("id")
        end
        data = refreshed
        break
      end
    end
  ensure
    loop_update
  end

  def update_post_question_answer
    yield
  rescue EltenLink::Error => error
    code = error.code.to_s
    return if code == "cancelled"

    log_forum_error(error)
    if code == "timeout"
      alert(p_("Forum", "The server did not respond in time. Use Refresh in the context menu to check whether your answer was updated before trying again."))
    elsif ["network_error", "invalid_json", EltenLink::Client::ALREADY_SEEN].include?(code) || (code == "api_error" && error.response.nil?)
      alert(p_("Forum", "Elten could not confirm whether your answer was updated. Use Refresh in the context menu to check before trying again."))
    else
      alert(p_("Forum", "Could not update your answer: %{error}") % {error: error.message})
    end
    nil
  end

  def post_questions_context(menu, post)
    if post.questions_count > 0
      label = post.questions_count == 1 ? p_("Forum", "Show attached question") : p_("Forum", "Show attached questions")
      menu.option(label) { open_post_questions(post) }
    elsif Session.logged? && !post.locked && (post.author == Session.name || forum_group_moderator?(@threadclass.forum.group))
      menu.option(p_("Forum", "Attach a question")) do
        definition = edit_question_definition
        if definition
          data = forum_fetch(nil) { EltenLink::Forum.create_post_question(elten_link, post_id: post.id, question: definition) }
          post.questions_count = data["questions"].size if data
          update_question_display(post)
        end
      end
    end
  end

  def groupregulations
    forum_fetch("", nil) { EltenLink::Forum.group_regulations(elten_link, group_id: @threadclass.forum.group.id) }
    end

    def canjoin
      return true if !@threadclass.forum.group.hasregulations
regs=groupregulations
fields = [
EditBox.new(p_("Forum", "Rules of group %{groupname}")%{:groupname=>@threadclass.forum.group.name}, type: EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly, text: regs),
Button.new(p_("Forum", "I accept the rules of the group %{groupname}")%{:groupname=>@threadclass.forum.group.name}),
Button.new(p_("Forum", "I do not accept the rules of the group %{groupname}")%{:groupname=>@threadclass.forum.group.name})
]
form=Form.new(fields)
loop do
  loop_update
  form.update
  if key_pressed?(:key_escape) or form.fields[2].pressed?
    loop_update
    return false
    end
  if form.fields[1].pressed?
    loop_update
    return true
    end
  end
      end
  
  def refresh(after_unconfirmed_reply: false, focus_post_id: nil)
    keep_reply = after_unconfirmed_reply || focus_post_id
    reply_fields = @form.fields.drop(@postscount * POST_FIELDS) if keep_reply
    pretext=""
    pretext=@textfields[0].text if @textfields!=nil
    lastindex=nil
    lastindex=@form.index if @form!=nil
    index=-1
    unless getcache
      if after_unconfirmed_reply
        @form.index = first_unread_or_last_index
        @form.focus
      end
      return
    end
    begin
      sponsors = EltenLink::Admins.users(elten_link, "sponsors").to_h { |name| [name, true] }
    rescue EltenLink::Error
      sponsors = {}
    end
    @fields = []
    @closed_thread_reply_button = nil
    return if @posts == nil
    signature_mode = effective_forum_signature_mode
    like_count_sound = forum_like_count_sound
    pause_tip = p_("Forum", "Press Shift+Space to pause or resume thread playback.") if @threadclass.forum.type != 2 && speech_output.pause_supported?
    for i in 0...@posts.size
      post = @posts[i]
      index = i * POST_FIELDS if index == -1 and @param == -3 and @query.is_a?(Struct_Forum_SearchQuery) and post.post.downcase.include?(@query.phrase.downcase) && @query.phrase_in.include?(:content)
      index = i * POST_FIELDS if index == -1 and @param == -3 and @query.is_a?(Struct_Forum_SearchQuery) and post.transcription.downcase.include?(@query.phrase.downcase) && @query.phrase_in.include?(:content) && @query.transcriptions
      index = i * POST_FIELDS if index == -1 and @param == -3 and @query.is_a?(Struct_Forum_SearchQuery) and post.author.downcase==@query.phrase.downcase && @query.phrase_in.include?(:author)
      index = i * POST_FIELDS if @mention != nil and (@param == -7 or @param == -11) and post.id == @mention.post
      index = i * POST_FIELDS if index == -1 and @param == -13 and @query.is_a?(Numeric) and @query==post.id
      flags=EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly
      flags|=EditBox::Flags::MarkDown if post.format==1
      flags|=EditBox::Flags::Transcripted if post.transcription.strip!=""
      label=post.authorname
      label+=" (#{p_("Forum", "Banned")})" if post.banned
      label+=" (#{p_("Forum", "Account archived")})" if post.archived
      post_field = EditBox.new(label, type: flags, text: "", quiet: true)
      post_field.add_tip(pause_tip) if pause_tip
      update_post_field(post_field, post, signature_mode, post_index: i, like_count_sound: like_count_sound)
      post_field.audio_url = post.audio_url if post.respond_to?(:audio_url) && post.audio_url.to_s != ""
      @fields.push(post_field, nil, nil, question_display_button(post))
      post_field.add_sound("user_sponsor") if sponsors.key?(post.author)
      @fields[-2] = ListBox.new(name_attachments(post.attachments), header: p_("Forum", "Attachments")) if post.attachments.size > 0
      if post.polls.size > 0
        names = []
        for o in post.polls
          begin
            poll = EltenLink::Polls.get(elten_link, o)
            names.push(poll.name)
          rescue EltenLink::Error
          end
        end
        @fields[-3] = ListBox.new(names, header: p_("Forum", "Polls")) if names.size == post.polls.size
      end
      @fields << MediaFinders.button(post.post, fallback: i * POST_FIELDS) { @form }
    end

    if keep_reply
      # Keep the existing reply controls, including any recording and uploaded attachments.
      @fields.concat(reply_fields)
      position = @posts.index { |post| post.id == focus_post_id } if focus_post_id
      return focus_thread_form(position ? position * POST_FIELDS : first_unread_or_last_index)
    end

    index = @readposts * POST_FIELDS if index == -1 && @query == :first_unread && @readposts < @postscount
    index = 0 if index == -1
    index = @lastpostindex if @lastpostindex != nil
    index = 0 if index > @fields.size
    @type = @threadclass.forum.type
    @posttype=0
    @posttype=1 if @type==1
    if @type==2 && @noteditable==false
    sel=ListBox.new([p_("Forum", "Text post"), p_("Forum", "Audio post")], header: p_("Forum", "Post type"))
    sel.on(:move) {|i|
    if @noteditable==false
    @posttype=sel.index
    @fields[(-1-@audiofields.size)..-2]=((@posttype==0)?@textfields:@audiofields)
    end
    }
    @fields.push(sel)
  else
    @fields.push(nil)
    end
    @reply_questions ||= []
    question_button = post_question_button(@reply_questions)
    markdown = @textfields && @textfields[3] && @textfields[3].checked
    @textfields = [EditBox.new(p_("Forum", "Your reply"), type: EditBox::Flags::MultiLine, text: pretext, quiet: true), nil, nil, nil, nil, nil, Button.new(p_("Forum", "Attach a file"))]
      @textfields[3] = CheckBox.new(p_("Forum", "Use Markdown in this post"), checked: markdown)
      if @noteditable == false && @type != 1
        @reply_draft ||= Draft.new("thread:#{@thread}", config_key: "ForumDrafts", collection: "forum_drafts")
        data = @reply_draft.restore({ "text" => pretext, "markdown" => markdown })
        @reply_submission ||= EltenLink::Forum::Submission.new(data["submission"])
        @textfields[0].set_text(data["text"]) if @textfields[0].text != data["text"]
        @textfields[3].checked = data["markdown"] == true && holds_premiumpackage("courier")
      end
      @textfields[4] = question_button
      @textfields[3].on(:change) {
      @textfields[3].checked=false if !requires_premiumpackage("courier")
      }
        @audiofields = [OpusRecordButton.new(p_("Forum", "Audio post"), EltenPath.join(Dirs.temp, "audiopost.opus"), max_bitrate: 96, bitrate: 48, time_limit: @threadclass.forum.group.audiolimit), nil, nil, nil, nil, nil, nil]
    @audiofields[4] = question_button
    if @noteditable == false
      case @posttype
      when 0
        @fields += @textfields
      else
        @fields += @audiofields
      end
    elsif can_post_to_closed_thread?
      @closed_thread_reply_button = Button.new(p_("Forum", "Write a post despite the thread being closed"))
      @fields += [@closed_thread_reply_button, nil, nil, nil, nil, nil, nil]
    else
      @fields += [nil, nil, nil, nil, nil, nil, nil]
    end
        @fields.push(Button.new(p_("Forum", "Return")))
    index=lastindex if lastindex!=nil && index<@form.fields.size
    @attachments = []
    focus_thread_form(index)
  end

  def first_unread_or_last_index
    return @type == 2 ? 0 : 1 if @posts.empty?
    last = @posts.length - 1
    (@readposts.between?(0, last) ? @readposts : last) * POST_FIELDS
  end

  def focus_thread_form(index)
    index -= index % POST_FIELDS if index < @posts.size * POST_FIELDS && @fields[index].nil?
    @form = Form.new(@fields, index: index, quiet: true)
    @form.hide(@fields.size-2) if @threadclass.forum.group.preventattachments
    @form.bind_context(p_("Forum", "Forum")) {|menu|context(menu)}
    bind_reply_draft
    if @show_mention_on_open
      @show_mention_on_open = false
      show_mention(@mention)
    end
    @form.focus
  end

  def bind_reply_draft
    return if @reply_draft == nil
    @reply_draft.bind(@form, @textfields[0]) {
      { "text" => @textfields[0].text, "markdown" => @textfields[3].checked, "submission" => @reply_submission.state }
    }
  end
  
  def forum_signature_mode
    mode = LocalConfig[FORUM_SIGNATURE_MODE_KEY, "", type: :string]
    return mode if SIGNATURE_MODES.include?(mode)

    mode = if LocalConfig["ForumHideSignatures", type: :bool]
      SIGNATURE_MODE_HIDDEN
    elsif speech_indexes_supported?
      SIGNATURE_MODE_SOUND
    else
      SIGNATURE_MODE_TEXT
    end
    LocalConfig[FORUM_SIGNATURE_MODE_KEY] = mode
    mode
  end

  def effective_forum_signature_mode
    mode = forum_signature_mode
    return SIGNATURE_MODE_NONE if mode == SIGNATURE_MODE_HIDDEN && !holds_premiumpackage("courier")
    return SIGNATURE_MODE_TEXT if mode == SIGNATURE_MODE_SOUND && !speech_indexes_supported?
    mode
  end

  def forum_signature_mode_labels
    [
      p_("Forum", "None"),
      p_("Forum", "Sound"),
      p_("Forum", "Text information"),
      p_("Forum", "Hide signatures")
    ]
  end

  def forum_post_parts(post, signature_mode, post_index: nil)
    post_index ||= @posts.index(post) || 0
    add = ""
    if post.edited
      add = p_("Forum", "This post has been edited")
    end
    ppost = post.post.to_s
    if post.transcription.strip!=""
      ppost += "\n" + post.transcription + "\n"
    end
    segments = [ppost]
    if post.likes > 0
      segments.push(np_("Forum", "%{count} user likes this post", "%{count} users like this post", post.likes)%{:count=>post.likes.to_s})
    end
    signature = forum_post_segment(post.signature)
    if signature != "" && signature_mode != SIGNATURE_MODE_HIDDEN
      if signature_mode == SIGNATURE_MODE_TEXT
        signature = p_("Forum", "Signature: %{signature}") % { :signature => signature }
      end
      segments.push(signature)
    end
    footer = [post.date, add, "#{post_index + 1}/#{@posts.size}"]
    [segments, footer]
  end

  def join_forum_post_segments(segments)
    segments.map { |segment| forum_post_segment(segment) }.reject(&:empty?).join("\r\n")
  end

  def generate_posttext(post, signature_mode=effective_forum_signature_mode, post_index: nil)
    segments, footer = forum_post_parts(post, signature_mode, post_index: post_index)
    join_forum_post_segments(segments + footer)
  end

  def forum_like_count_sound
    mode = LocalConfig[FORUM_LIKE_COUNT_SOUND_KEY, "all", type: :string]
    return mode if ["all", "liked", "off"].include?(mode)

    "all"
  end

  def update_post_like_count_sound(field, post, mode)
    field.remove_sound("signal")
    if post.likes > 0 && (mode == "all" || (mode == "liked" && post.liked))
      pitch = 70 + 130.0 * post.likes / (post.likes + 8)
      field.add_sound("signal", volume: 35, pitch: pitch)
    end
  end

  def update_post_field(field, post, signature_mode=effective_forum_signature_mode, post_index: nil,
                        like_count_sound: forum_like_count_sound)
    field.remove_sound("listbox_itemliked")
    field.add_sound("listbox_itemliked") if post.liked
    update_post_like_count_sound(field, post, like_count_sound)
    segments, footer = forum_post_parts(post, signature_mode, post_index: post_index)
    field.set_text(join_forum_post_segments(segments + footer))
    return field if signature_mode != SIGNATURE_MODE_SOUND

    signature = forum_post_segment(post.signature).gsub("\r\n", "\n")
    return field if signature == ""

    footer = join_forum_post_segments(footer).gsub("\r\n", "\n")
    text = field.text_range_exclusive(0, field.text_len)
    index = text.rindex(signature + "\n" + footer)
    if index == nil
      field.set_text(generate_posttext(post, SIGNATURE_MODE_TEXT, post_index: post_index))
      return field
    end
    field.add_speak_callback(index) { play_sound("editbox_signature") }
    field
  end

  def forum_post_segment(text)
    text.to_s.gsub(/\r\n?/, "\n").rstrip.gsub("\n", "\r\n")
  end

  def choose_reply_append_target(markdown)
    post = @posts.last
    return unless post && post.append_until.to_i.positive? && post.author == Session.name
    return if post.locked || !post.audio_url.to_s.empty?
    return unless post.format == (markdown ? 1 : 0) && post.attachments.size + @attachments.size <= 3
    return if post.questions_count + @reply_questions.size > 1
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - @thread_loaded_at
    return unless post.append_until.to_i >= @cache.time + elapsed.to_i

    choice = selector([p_("Forum", "Append to my previous post"), p_("Forum", "Publish as a separate post"), _("Cancel")],
      header: p_("Forum", "Your post is the last in this thread. How would you like to publish your reply?"),
      cancel_index: 2, flags: ListBox::Flags::AnyDir)
    return :cancel if choice == 2
    post.id if choice == 0
  end

  def textsendupdate
    reply_index = @postscount * POST_FIELDS + 1
    send_index = @postscount * POST_FIELDS + 3
    if @form.fields[reply_index].text_len.zero?
      @form.fields[send_index] = nil if @form.fields[send_index]
    else
      @form.fields[send_index] ||= Button.new(p_("Forum", "Send"))
    end
    if @form.fields[send_index]&.pressed? || (key_pressed?(:key_enter) && key_held?(0x11) && @form.index == reply_index)
      return if ![1,2].include?(@threadclass.forum.group.role) and !canjoin
      text=@form.fields[@postscount * POST_FIELDS + 1].text
      markdown = @form.fields[@postscount * POST_FIELDS + 4]&.checked
      result = nil
      if forum_attempt(nil, on_already_seen: -> { refresh(after_unconfirmed_reply: true) }) {
        attachments = @reply_submission.attachment_ids(elten_link, @attachments)
        result = EltenLink::Forum.submit_reply(elten_link, thread_id: @thread, text: text, attachments: attachments,
          format: markdown, questions: @reply_questions, submission: @reply_submission) { choose_reply_append_target(markdown) }
      } && result
        @form.fields[@postscount * POST_FIELDS + 1].set_text("")
        @reply_questions.clear
        @reply_draft&.sent
        if result["appended"]
          alert(p_("Forum", "Your reply was appended to your previous post."))
        elsif result.key?("appended")
          alert(p_("Forum", "Your reply was published as a separate post."))
        else
          alert(p_("Forum", "The post was created."))
        end
        return main
      end
    end
  end

    def audiosendupdate
    if @form.fields[@form.fields.size-8].empty? && @form.fields[@form.fields.size - 6]!=nil
        @form.fields[@form.fields.size - 6] = nil
      elsif !@form.fields[@form.fields.size-8].empty? && @form.fields[@form.fields.size - 6]==nil
        @form.fields[@form.fields.size - 6] = Button.new(p_("Forum", "Send"))
      end
    if @form.fields[@form.fields.size-6]!=nil && @form.fields[@form.fields.size-6].pressed?
      return if ![1,2].include?(@threadclass.forum.group.role) and !canjoin
      f = @form.fields[@form.fields.size-8]
      file = f.get_recording_file(true)
      fl = File.binread(file)
      if fl[0..3] != "OggS"
        alert(_("Error"))
        return $scene = Scene_Main.new
      end
      @reply_submission ||= EltenLink::Forum::Submission.new
      if forum_attempt(nil, p_("Forum", "Post creation failure."), on_already_seen: -> { refresh(after_unconfirmed_reply: true) }) {
        EltenLink::Forum.create_audio_post(elten_link, thread_id: @thread, audio: fl, questions: @reply_questions, submission: @reply_submission)
      }
        @reply_questions.clear
              f.delete_audio(true)
        alert(p_("Forum", "The post was created."))
              return main
      end
    end
  end

  def context(menu)
    if @form.index < @postscount * POST_FIELDS && @posts[@form.index / POST_FIELDS]!=nil
      menu.useroption(@posts[@form.index / POST_FIELDS].authorname)
      post_questions_context(menu, @posts[@form.index / POST_FIELDS])
    end
    mention = @threadclass.mention || @mention
    if mention!=nil
      menu.submenu(p_("Forum", "Received mention")) {|m|
      if mention_has_content?(mention)
        m.option(p_("Forum", "Show mention"), nil, "/") { show_mention(mention) }
      end
      m.option(p_("Forum", "Reply to the user who mentioned you"), nil, "?") {
      reply_to_mention(mention)
      }
      if ["mention", "message"].include?(LocalConfig["MentionReplyType", "", type: :string])
      m.option(p_("Forum", "Reply to mention as...")) {
      reply_to_mention(mention, true)
      }
      end
      }
      end
    if @form.index < @postscount * POST_FIELDS and !@noteditable
      menu.submenu(p_("Forum", "Reply")) { |m|
        m.option(p_("Forum", "Reply"), nil, "n") {
          @form.index = @postscount * POST_FIELDS + ((@type==2)?0:1)
          @form.focus
        }
        if (@type==0 || @type==2) and @form.fields[@postscount * POST_FIELDS + 1].is_a?(EditBox) and @posts[@form.index / POST_FIELDS].audio_url.to_s==""
        m.option(p_("Forum", "Reply with quote"), nil, "d") {
          @form.fields[@postscount * POST_FIELDS + 1].set_text("\r\n-- (#{@posts[@form.index / POST_FIELDS].authorname}):\r\n#{@posts[@form.index / POST_FIELDS].post}\r\n--\r\n#{@form.fields[@postscount * POST_FIELDS + 1].text}")
          @form.fields[@postscount * POST_FIELDS + 1].index = 0
          @form.index = @postscount * POST_FIELDS + 1
          @form.focus
        }
        end
      }
    end
    if @form.index < @postscount * POST_FIELDS
      post_index = @form.index / POST_FIELDS
      post = @posts[post_index]
      if @threadclass != nil && @threadclass.forum.group.role!=3
      s=p_("Forum", "Like this post")
s=p_("Forum", "Dislike this post") if post.liked==true
menu.option(s, nil, "k") {
if forum_attempt(nil) {
  if post.liked
    EltenLink::Forum.unlike_post(elten_link, post_id: post.id)
  else
    EltenLink::Forum.like_post(elten_link, post_id: post.id)
  end
}
  post.liked=!post.liked
  if post.liked
    speak(p_("Forum", "This post is now liked"))
    post.likes+=1
  else
    post.likes-=1
    speak(p_("forum", "This post is no longer liked"))
  end
  current_index = post_index
  current_index = @posts.index { |listed| listed.equal?(post) } unless @posts[post_index].equal?(post)
  update_post_field(@form.fields[current_index * POST_FIELDS], post, post_index: current_index) if current_index
end
}
end
menu.option(p_("Forum", "Show post likes"), nil, "K") {
users=forum_fetch([], nil) { EltenLink::Forum.post_likes(elten_link, post_id: post.id) }
lst=ListBox.new(users, header: p_("Forum", "Users who like this post"), index: 0, flags: 0, quiet: false)
loop do
 loop_update
 lst.update
 break if key_pressed?(:key_escape)
 if (key_pressed?(:key_alt) or key_pressed?(:key_enter)) and users.size>0
   usermenu(users[lst.index])
   end
end
@form.focus
}
if post.edited && !post.locked
  menu.option(p_("Forum", "Show original post")) {
  ps=forum_fetch(nil, nil) { EltenLink::Forum.original_post(elten_link, post_id: post.id) }
  if ps != nil
    input_text(p_("Forum", "Original post"), flags: EditBox::Flags::ReadOnly|EditBox::Flags::MultiLine, text: ps)
    end
  }
  end
  if @threadclass.forum.group.allowpostreporting && @threadclass.forum.group.role != 3
        menu.option(p_("Forum", "Report this post")) {
    postreport(post)
    @form.focus
    }
    end
  end
    menu.submenu(p_("Forum", "Navigation")) { |m|
      m.option(p_("Forum", "Show this thread in its forum"), nil, "P") {
        $scene = Scene_Forum.new(
          @thread,
          Scene_Forum.forum_target(@threadclass.forum.id),
          return_scene: @scene
        )
      }
    m.option(p_("Forum", "Bookmarks"), nil, "b") {
    if requires_premiumpackage("courier")
    showbookmarks
    end
    }
      m.option(p_("Forum", "Go to post"), nil, "j") {
        selt = []
        for i in 0..@posts.size - 1
          selt.push((i + 1).to_s + " / " + @postscount.to_s + ": " + @posts[i].author)
        end
                @form.index = selector(selt, header: p_("Forum", "Select post"), start_index: @form.index / POST_FIELDS, cancel_index: @form.index / POST_FIELDS) * POST_FIELDS
        @form.focus
      }
      m.option(p_("Forum", "Go to post number"), nil, "J") {
      pst = input_text(p_("Forum", "Type post number"), flags: EditBox::Flags::Numbers, text: (@form.index / POST_FIELDS + 1).to_s, escapable: true)
      if pst!=nil and pst.to_i<=@posts.size and pst.to_i>0
        @form.index=(pst.to_i-1) * POST_FIELDS
        @form.focus
        end
      }
      m.option(p_("Forum", "Search in thread"), nil, "F") { search_in_thread }
      m.option(p_("Forum", "Go to first post"), nil, ",") {
        @form.index = 0
        @form.focus
      }
      m.option(p_("Forum", "Go to last post"), nil, ".") {
        @form.index = (@postscount - 1) * POST_FIELDS
        @form.focus
      }
      if @readposts < @postscount && @readposts>=0
        m.option(p_("Forum", "Go to first new post"), nil, "u") {
          @form.index = @readposts * POST_FIELDS
          @form.focus
        }
      end
    }
    if @form.index < @postscount * POST_FIELDS && Session.logged?
      menu.option(p_("Forum", "Mention post"), nil, "w") {
      mention(@thread, @posts[@form.index / POST_FIELDS].id)
      }
    end
    if @form.index < @posts.size * POST_FIELDS
      if @type!=2
      menu.option(p_("Forum", "Listen to the thread"), nil, ";") {
        separator = LocalConfig["ForumThreadPostSeparator", @type != 0, type: :bool]
        if @type == 0 && speech_indexes_supported?
          parts = []
          @posts.drop(@form.index / POST_FIELDS).each do |post|
            if separator && !parts.empty?
              parts << EltenAPI::SpeechCommands::SoundCommand.new("signal", immediate: false)
            end
            parts << "#{post.author}\r\n#{post.post}\r\n#{post.date}\r\n\r\n"
          end
          @thread_playback_id = speak(EltenAPI::SpeechSequence.new(parts), limit: 0)&.id
        else
          cur = @form.index / POST_FIELDS - 1
          started = false
          while cur < @posts.size
            loop_update
            if speech_actived == false and !(speech_output.pause_supported? && speech_output.paused?)
              cur += 1
              break if cur >= @posts.size
              parts = []
              parts << EltenAPI::SpeechCommands::SoundCommand.new("signal") if separator && started
              started = true
              pst = @posts[cur]
              parts << "#{(cur + 1).to_s}: " + pst.author + ":\r\n" + pst.post
              speak(EltenAPI::SpeechSequence.new(parts), limit: 0)
            end
            if (key_pressed?(:key_right) and !key_held?(0x10))
              speech_stop
              cur = @posts.size - 2 if cur > @posts.size - 2
            end
            if (key_pressed?(:key_left) and !key_held?(0x10))
              speech_stop
              cur -= 2
              cur = -1 if cur < -1
            end
            if key_pressed?(:key_space)
              speech_togglepause
            end
            if key_pressed?(:key_escape)
              speech_stop
              break
            end
          end
          loop_update
          @form.focus
        end
      }
    end
  end
        s = p_("Forum", "Mark this thread")
      s = p_("Forum", "Unmark this thread") if @threadclass.marked== true
            menu.option(s, nil, "h") {
            if requires_premiumpackage("courier")
                  m=0
      m=1 if @threadclass.marked== false
                if forum_attempt(nil) {
                  EltenLink::Forum.set_thread_marked(elten_link, thread_id: @thread, marked: m)
                }
            if m==0
            alert(p_("Forum", "Thread unmarked"))
          else
            alert(p_("Forum", "Thread marked"))
            end
            Scene_Forum.invalidate_structure!
            @threadclass.marked = !@threadclass.marked
          end
          end
            }
    s = p_("Forum", "Follow this thread")
    s = p_("Forum", "Unfollow this thread") if @followed == true
    menu.option(s, nil, "l") {
      if @followed == false
        if forum_attempt(nil) {
          EltenLink::Forum.follow_thread(elten_link, thread_id: @thread)
        }
          alert(p_("Forum", "You are now following this thread."))
          @followed = true
        end
      else
        if forum_attempt(nil) {
          EltenLink::Forum.unfollow_thread(elten_link, thread_id: @thread)
        }
          alert(p_("Forum", "You are no longer following this thread."))
          @followed = false
        end
      end
    }
    menu.submenu(p_("Forum", "Like count sound")) do |m|
      current_mode = forum_like_count_sound
      {
        "all" => p_("Forum", "All posts"),
        "liked" => p_("Forum", "Posts I have liked"),
        "off" => p_("Forum", "Off")
      }.each do |mode, label|
        label = p_("Forum", "%{option} (selected)") % {option: label} if mode == current_mode
        m.option(label) do
          LocalConfig[FORUM_LIKE_COUNT_SOUND_KEY] = mode
          @posts.each_with_index do |post, index|
            update_post_like_count_sound(@form.fields[index * POST_FIELDS], post, mode)
          end
        end
      end
    end
    if @type != 2
      menu.option(p_("Forum", "Sound between posts during thread playback")) do
        enabled = LocalConfig["ForumThreadPostSeparator", @type != 0, type: :bool]
        choice = selector([_("No"), _("Yes")], header: p_("Forum", "Sound between posts during thread playback"),
          start_index: enabled ? 1 : 0, cancel_index: -1)
        LocalConfig["ForumThreadPostSeparator"] = choice == 1 if choice >= 0
      end
    end
    menu.option(p_("Forum", "Signature notifications")) {
      current_mode = forum_signature_mode
      selected = selector(
        forum_signature_mode_labels,
        header: p_("Forum", "Signature notifications"),
        start_index: SIGNATURE_MODES.index(current_mode) || 0,
        cancel_index: -1
      )
      if selected != nil && selected >= 0
        mode = SIGNATURE_MODES[selected]
        if mode != SIGNATURE_MODE_HIDDEN || requires_premiumpackage("courier")
          LocalConfig[FORUM_SIGNATURE_MODE_KEY] = mode
          refresh
        end
      end
    }
    if @form.index < @postscount * POST_FIELDS && (((Session.moderator == 1 && @threadclass.forum.group.recommended) || (@threadclass != nil && @threadclass.forum.group.role == 2)) || (@posts[@form.index / POST_FIELDS].author == Session.name && @threadclass.forum.group.role==1))
      post=@posts[@form.index / POST_FIELDS]
      menu.submenu(p_("Forum", "Moderation")) { |m|
        if post.audio_url.to_s==""
                    if !post.locked
          m.option(p_("Forum", "Edit post"), nil, "e") {
            edit_post(@posts[@form.index / POST_FIELDS])
          }
        end
        end
        if forum_group_moderator?(@threadclass.forum.group)
          index = @form.index / POST_FIELDS
          pair = @posts[index - 1, 2] if index.positive?
          if pair && post_merge_problem(pair).nil?
            m.option(p_("Forum", "Merge with previous post")) { merge_forum_posts(pair, adjacent: true) }
          end
        end
        if Session.moderator == 1 or @threadclass.forum.group.role == 2
          m.option(p_("Forum", "Move post"), nil, "O") {
            @struct = Scene_Forum.new.getstruct
            @groups = @struct["groups"]
            @forums = @struct["forums"]
            @threads = @struct["threads"]
            groups = []
            for group in @groups
              groups[group.id] = group.name
            end
            forums = {}
            selt = []
            fthreads = []
            hthreads=[]
            curr = 0
            for t in @threads
              if t.forum.group.role == 2 or (Session.moderator == 1 and t.forum.group.recommended)
                if t.forum.group.id==@threadclass.forum.group.id
              hthreads.push(t)
            else
              fthreads.push(t)
              end
              end
            end
            mthreads=hthreads+fthreads
            for t in mthreads
              selt.push(t.name + " (" + t.forum.fullname + " (" + t.forum.group.name + ")" + ")")
              curr = selt.size - 1 if t.id == @thread
            end
            destination = selector(selt, header: p_("Forum", "Post destination"), start_index: curr, cancel_index: -1)
            if destination != -1
              if forum_attempt(nil) {
                EltenLink::Forum.move_post(elten_link, post_id: @posts[@form.index / POST_FIELDS].id, thread_id: mthreads[destination].id)
              }
                alert(p_("Forum", "The post has been moved."))
                @lastpostindex = @form.index
                main
              end
            end
          }
          s=p_("Forum", "Lock post")
          s=p_("Forum", "Unlock post") if post.locked
          m.option(s) {
          locked = post.locked ? 0 : 1
          if forum_attempt(nil) {
            EltenLink::Forum.set_post_locked(elten_link, post_id: @posts[@form.index / POST_FIELDS].id, locked: locked)
          }
            post.locked=!post.locked
            if post.locked
              alert(p_("Forum", "Post locked"))
            else
              alert(p_("Forum", "Post unlocked"))
              end
            end
          }
          m.option(p_("Forum", "Delete post"), nil, "-") {
            content = post.transcription.strip!="" ? post.transcription : post.post
            preview = content.lines.first.to_s.strip
            confirm(p_("Forum", "Are you sure you want to delete this post?")+"\r\n"+post.authorname+":\r\n"+preview) do
              if forum_attempt(nil) {
                if @posts.size == 1
                  EltenLink::Forum.delete_thread(elten_link, thread_id: @thread)
                else
                  EltenLink::Forum.delete_post(elten_link, post_id: @posts[@form.index / POST_FIELDS].id)
                end
              }
                alert(p_("Forum", "Are you sure you want to delete this post?"))
                if @posts.size == 1
                  if @scene==nil
                  $scene = Scene_Forum.new(@thread, @param, @cat, @query)
                else
                  $scene=@scene
                  end
                else
                  @lastpostindex = @form.index
                  main
                end
              end
            end
          }
          m.option(p_("Forum", "Change post position"), nil, "o") {
            sels = []
            for post in @posts
              sels.push((sels.size + 1).to_s + ": " + post.author + ": " + (post.transcription.strip!="" ? post.transcription[0...5000] : post.post[0...5000]) + ": " + post.date)
            end
            sels.push(p_("Forum", "Move to end"))
            dest = selector(sels, header: p_("Forum", "Place post above"), start_index: @form.index, cancel_index: -1)
            if dest != -1
              if forum_attempt(nil) {
                EltenLink::Forum.reorder_post(elten_link, post_id: @posts[@form.index / POST_FIELDS].id, before_post_id: ((dest<@posts.size)?(@posts[dest].id):(0)))
              }
                alert(p_("Forum", "The post has been repositioned."))
              end
              main
            end
          }
            m.option(p_("Forum", "Mass Actions"), nil, "\\") {
            moderation_mass_posts
            }
        end
        }
    end
        menu.option(_("Refresh"), nil, "r") {
      refresh
    }
  end

  def thread_search_criteria
    dialog_open
    phrase = EditBox.new(p_("Forum", "Enter a phrase to look for")) unless @type == 1
    authors = @posts.map(&:author).uniq(&:downcase).sort_by(&:downcase)
    author_list = ListBox.new([p_("Forum", "All authors")] + authors, header: p_("Forum", "Author"))
    search = Button.new(p_("Forum", "Search"))
    cancel = Button.new(_("Cancel"))
    form = Form.new([phrase, author_list, search, cancel].compact, quiet: true)
    form.accept_button = search
    form.cancel_button = cancel
    criteria = nil
    search.on(:press) do
      author = authors[author_list.index - 1].downcase if author_list.index.positive?
      criteria = [phrase&.text.to_s.downcase, author]
      form.resume
    end
    cancel.on(:press) { form.resume }
    form.wait
    criteria
  ensure
    dialog_close
  end

  def search_in_thread
    criteria = thread_search_criteria
    return unless criteria

    phrase, author = criteria
    matches = @posts.each_index.select do |index|
      post = @posts[index]
      (!author || post.author.downcase == author) && (phrase.empty? || post.post.downcase.include?(phrase))
    end
    return alert(p_("EAPI_Form", "No match found.")) if matches.empty?

    labels = matches.map do |index|
      post = @posts[index]
      preview = post.post.strip
      preview = post.transcription.strip if preview.empty?
      preview = preview.empty? ? post.date : preview[0, 100].gsub(/\s+/, " ").rstrip
      "#{index + 1}: #{post.author}: #{preview}"
    end
    current = @form.index / POST_FIELDS
    start = matches.index { |index| index >= current } || 0
    selected = selector(labels, header: p_("Forum", "Select post"), start_index: start, cancel_index: -1)
    @form.index = matches[selected] * POST_FIELDS if selected >= 0
  ensure
    @form.focus
  end

  def mention_has_content?(mention)
    mention&.message.to_s.match?(/[^[:space:]]/)
  end

  def show_mention(mention)
    return unless mention_has_content?(mention)

    input_text(p_("Forum", "Mention from %{user}") % {user: mention.author},
      flags: EditBox::Flags::ReadOnly, text: mention.message, escapable: true)
  end

  def reply_to_mention(mention, select_type=false)
    return if !requires_premiumpackage("courier")
    to=mention.author
    subj="RE: "+@threadclass.name
    text="\r\n-- (#{to}):\r\n#{mention.message}\r\n--\r\n"
    begin
      users=EltenLink::Contacts.added_me(elten_link)
    rescue EltenLink::Error
      alert(_("Error"))
      return
    end
    if !users.include?(to)
      insert_scene(Scene_Messages_New.new(to, subj, text, Scene_Main.new, cursor_at_start: true))
      return
    end
    reply_type=LocalConfig["MentionReplyType", "", type: :string]
    if select_type || !["mention", "message"].include?(reply_type)
      selection=selector([p_("Forum", "Mention"), p_("Forum", "Private message")], header: p_("Forum", "Reply to mention as..."), start_index: reply_type=="message" ? 1 : 0, cancel_index: -1)
      return if selection==-1
      reply_type=["mention", "message"][selection]
      LocalConfig["MentionReplyType"]=reply_type
    end
    if reply_type=="message"
      insert_scene(Scene_Messages_New.new(to, subj, text, Scene_Main.new, cursor_at_start: true))
      return
    end
    message=input_text(p_("Forum", "Message: "), flags: 0, text: "", escapable: true)
    if message!=nil && message!=""
      begin
        EltenLink::Forum.create_mention(elten_link, user: to, message: message, thread_id: mention.thread, post_id: mention.post)
      rescue EltenLink::Error => e
        log_forum_error(e)
        if e.code.to_s=="forum.mention_not_allowed"
          insert_scene(Scene_Messages_New.new(to, subj, message+text, Scene_Main.new))
        else
          alert(_("Error"))
        end
      else
        alert(p_("Forum", "The mention has been sent."))
      end
    end
  end

  def merge_forum_posts(posts, adjacent: false)
    problem = post_merge_problem(posts)
    if problem
      alert(problem)
      return false
    end
    options = { thread_id: @thread, post_ids: posts.map(&:id), adjacent: adjacent }
    preview = EltenLink::Forum.merge_posts(elten_link, **options)
    return false unless confirm_post_merge(preview)

    result = EltenLink::Forum.merge_posts(elten_link, **options, revision: preview.fetch("revision"))
    yield if block_given?
    refresh(focus_post_id: result.fetch("id"))
    alert(p_("Forum", "The posts have been merged."))
    true
  rescue EltenLink::Error => error
    log_forum_error(error)
    message = case error.code
              when "forum.merge_changed", "forum.thread_changed", "forum.thread_not_found"
                p_("Forum", "The selected posts have changed. Refresh the thread and review the selection again.")
              when "forum.merge_ownership"
                p_("Forum", "These posts have different application owners.")
              when "forum.merge_limits"
                p_("Forum", "The merged post would exceed the limits for attachments, polls or questions.")
              when "forum.moderator_required"
                p_("Forum", "Moderator permission is required to merge posts.")
              else
                _("Error")
              end
    alert(message)
    false
  end

  def post_merge_problem(posts)
    return p_("Forum", "Select at least two posts to merge.") if posts.size < 2
    return p_("Forum", "Select posts by the same author.") if posts.first.raw_author.to_s.empty? || posts.map(&:raw_author).uniq.size > 1
    return p_("Forum", "Locked posts cannot be merged.") if posts.any?(&:locked)
    return p_("Forum", "Only text posts can be merged.") if posts.any? { |post| post.audio_post || !post.audio_url.to_s.empty? }
    return p_("Forum", "Select posts with the same text format.") if posts.map(&:format).uniq.size > 1
    return p_("Forum", "The merged post can contain at most three attachments.") if posts.flat_map(&:attachments).uniq.size > 3
    return p_("Forum", "The merged post can contain at most three polls.") if posts.flat_map(&:polls).uniq.size > 3
    return p_("Forum", "The merged post can contain at most one question.") if posts.sum(&:questions_count) > 1
  end

  def confirm_post_merge(preview)
    flags = EditBox::Flags::MultiLine | EditBox::Flags::ReadOnly
    flags |= EditBox::Flags::MarkDown if preview["format"] == 1
    fields = [EditBox.new(p_("Forum", "Merged content of posts %{posts}") % { posts: preview.fetch("positions").join(", ") },
      type: flags, text: preview.fetch("text"))]
    files = preview.fetch("attachments").map { |id| name_attachments([id]).first || id }
    fields << ListBox.new(files, header: p_("Forum", "Attachments")) unless files.empty?
    polls = preview.fetch("polls").map do |id|
      begin
        EltenLink::Polls.get(elten_link, id.to_i).name
      rescue EltenLink::Error
        id.to_s
      end
    end
    fields << ListBox.new(polls, header: p_("Forum", "Polls")) unless polls.empty?
    if (question = preview["question"])
      fields << ListBox.new(question.fetch("answers").map { |answer| answer.fetch("text") }, header: question.fetch("text"))
    end
    merge = Button.new(p_("Forum", "Merge"))
    cancel = Button.new(_("Cancel"))
    form = Form.new(fields + [merge, cancel])
    accepted = false
    merge.on(:press) do
      accepted = true
      form.resume
    end
    cancel.on(:press) { form.resume }
    form.cancel_button = cancel
    form.wait
    accepted
  end

  def moderation_mass_posts
    form = Form.new([
    lst_posts = ListBox.new(@posts.each_with_index.map{|ps,index|(index+1).to_s+": "+ps.author+": "+(ps.transcription.strip!="" ? ps.transcription[0...5000] : ps.post[0...5000])}, header: p_("Forum", "Posts"), index: @form.index / POST_FIELDS, flags: ListBox::Flags::MultiSelection),
    edt_post = EditBox.new(p_("Forum", "Post content"), type: EditBox::Flags::ReadOnly, text: ""),
    btn_move = Button.new(p_("Forum", "Move to another forum")),
    btn_reorder = Button.new(p_("Forum", "Move within this thread")),
    btn_merge = Button.new(p_("Forum", "Merge selected posts")),
    btn_lock = Button.new(p_("Forum", "Lock post editing")),
    btn_unlock = Button.new(p_("Forum", "Unlock post editing")),
    btn_delete = Button.new(p_("Forum", "Delete")),
btn_cancel = Button.new(_("Cancel"))
    ])
    lst_posts.on(:move) {
post = @posts[lst_posts.index]
if post.respond_to?(:audio_url) && post.audio_url.to_s != ""
edt_post.set_text(post.transcription||"")
edt_post.audio_url = post.audio_url
else
edt_post.set_text(@posts[lst_posts.index].post)
edt_post.audio_url = nil
end
}
    lst_posts.trigger(:move)
    form.cancel_button = btn_cancel
    btn_cancel.on(:press) {
    form.resume
    @form.focus
    }
proceed = Proc.new { |action|
  selected=lst_posts.multiselections.map{|i|@posts[i]}
  if moderation_mass_posts_proceed(selected, action)
  form.resume
                    @lastpostindex = @form.index
                  main
                  else
              form.focus
  end
}
btn_move.on(:press) {proceed.call(:move)}
btn_reorder.on(:press) {proceed.call(:reorder)}
btn_merge.on(:press) do
  selected = lst_posts.multiselections.map { |i| @posts[i] }
  form.focus unless merge_forum_posts(selected) { form.resume }
end
btn_lock.on(:press) {proceed.call(:lock)}
btn_unlock.on(:press) {proceed.call(:unlock)}
btn_delete.on(:press) {proceed.call(:delete)}
    form.wait
    end

def moderation_mass_posts_proceed(posts, action)    
    if posts.size==0
    alert(p_("Forum", "No posts selected"))
    return false
  end
    header = ""
  label = ""
  case action
  when :move
    header = np_("Forum", "%{count} post to move to another forum", "%{count} posts to move to another forum", posts.size)%{:count=>posts.size}
    label=p_("Forum", "Move to another forum")
    when :reorder
      header = np_("Forum", "%{count} post to move within this thread", "%{count} posts to move within this thread", posts.size)%{:count=>posts.size}
      label=p_("Forum", "Move within this thread")
    when :lock
      header = np_("Forum", "%{count} post to lock editing", "%{count} posts to lock editing", posts.size)%{:count=>posts.size}
      label=p_("Forum", "Lock post editing")
    when :unlock
      header = np_("Forum", "%{count} post to unlock editing", "%{count} posts to unlock editing", posts.size)%{:count=>posts.size}
      label=p_("Forum", "Unlock post editing")
    when :delete
      header = np_("Forum", "%{count} post to delete", "%{count} posts to delete", posts.size)%{:count=>posts.size}
      label=p_("Forum", "Delete")
        end
  form = Form.new([
lst_posts = ListBox.new(posts.map{|ps|ps.author+": "+ps.post[0...5000]}, header: header),
edt_post = EditBox.new(p_("Forum", "Post content"), type: EditBox::Flags::ReadOnly, text: ""),
btn_proceed = Button.new(label),
btn_cancel = Button.new(_("Cancel"))
])
        posts.each_with_index{|ps,i|lst_posts.set_item_audio(i, ps.audio_url) if ps.respond_to?(:audio_url) && ps.audio_url.to_s!=""}
        lst_posts.on(:move) {edt_post.set_text(posts[lst_posts.index].post)}
    lst_posts.trigger(:move)
    ret=false
    form.cancel_button = btn_cancel
    btn_cancel.on(:press) {form.resume}
  btn_proceed.on(:press) {
  case action
when :move
              @struct = Scene_Forum.new.getstruct
            @groups = @struct["groups"]
            @forums = @struct["forums"]
            @threads = @struct["threads"]
            groups = []
            for group in @groups
              groups[group.id] = group.name
            end
            forums = {}
            selt = []
            fthreads = []
            hthreads=[]
            curr = 0
            for t in @threads
              if t.forum.group.role == 2 or (Session.moderator == 1 and t.forum.group.recommended)
                if t.forum.group.id==@threadclass.forum.group.id
              hthreads.push(t)
            else
              fthreads.push(t)
              end
              end
            end
            mthreads=hthreads+fthreads
            for t in mthreads
              selt.push(t.name + " (" + t.forum.fullname + " (" + t.forum.group.name + ")" + ")")
              curr = selt.size - 1 if t.id == @thread
            end
            destination = selector(selt, header: p_("Forum", "Post destination"), start_index: curr, cancel_index: -1)
            if destination != -1
              if forum_attempt(nil) {
                EltenLink::Forum.move_posts(elten_link, post_ids: posts.map(&:id), thread_id: mthreads[destination].id)
              }
                alert(p_("Forum", "The posts have been moved."))
                ret=true
                form.resume
              end
            end
  when :reorder
    selected_ids = posts.map(&:id)
    selected_lookup = selected_ids.to_h { |id| [id, true] }
    positions = @posts.each_with_index.to_h { |post, index| [post.id, index] }
    destinations = @posts.reject { |post| selected_lookup.key?(post.id) }
    options = destinations.map do |post|
      content = post.transcription.strip!="" ? post.transcription : post.post
      (positions[post.id] + 1).to_s + ": " + post.author + ": " + content[0...5000] + ": " + post.date
    end
    options.push(p_("Forum", "Move to end"))
    first_selected_index = selected_ids.filter_map { |id| positions[id] }.min || 0
    start_index = destinations.index { |post| positions[post.id] >= first_selected_index } || destinations.size
    destination = selector(options, header: p_("Forum", "Place posts above"), start_index: start_index, cancel_index: -1)
    if destination != -1
      before_post_id = destination < destinations.size ? destinations[destination].id : 0
      if forum_attempt(nil) {
        EltenLink::Forum.move_posts(elten_link, post_ids: selected_ids, before_post_id: before_post_id)
      }
        alert(p_("Forum", "The posts have been repositioned."))
        ret=true
        form.resume
      end
    end
  when :lock, :unlock
    locked = action == :lock
    if forum_attempt(nil) {
      EltenLink::Forum.set_posts_locked(elten_link, post_ids: posts.map(&:id), locked: locked)
    }
      alert(locked ? p_("Forum", "Editing of the selected posts has been locked.") : p_("Forum", "Editing of the selected posts has been unlocked."))
      ret=true
      form.resume
    end
  when :delete
    if forum_attempt(nil) {
      EltenLink::Forum.delete_posts(elten_link, post_ids: posts.map(&:id))
    }
      alert(p_("Forum", "The posts have been deleted."))
      ret=true
      form.resume
    end
      end
  }
  form.wait
  return ret
    end
    
  def mention(thread, post)
users = []
        begin
          users = EltenLink::Contacts.added_me(elten_link)
        rescue EltenLink::Error
          alert(_("Error"))
          return
        end
        if users.size == 0
          alert(p_("Forum", "Nobody added you to their contact list."))
          return
        end
		fields = [
		lst_users = ListBox.new(users, header: p_("Forum", "Users to mention: "), index: 0, flags: ListBox::Flags::MultiSelection),
		edt_message = EditBox.new(p_("Forum", "Message: "), type: 0, text: "", quiet: true),
		btn_mentionOK = Button.new(p_("Forum", "Mention")),
		btn_mentionCancel = Button.new(p_("Forum", "Cancel"))
		]
		
		form = Form.new(fields)
form.hide(btn_mentionOK)
lst_users.on(:multiselection_changed) {
 if lst_users.multiselections.size <= 0
form.hide(btn_mentionOK)
else
form.show(btn_mentionOK)
end
}
btn_mentionOK.on(:press) {
if lst_users.multiselections.size > 0
selections = lst_users.multiselections()
sent = begin
  selected_users = selections.map { |index| users[index] }
  EltenLink::Forum.create_mentions(elten_link, users: selected_users, message: edt_message.text, thread_id: thread, post_id: post)
  true
rescue EltenLink::Error => error
  log_forum_error(error)
  unless error.code.to_s == "cancelled"
    message = case error.code.to_s
    when "forum.mention_not_allowed"
      p_("Forum", "A selected user cannot receive this mention. All selected users must have access to the thread and have added you to their contacts.")
    when "network_error", "timeout"
      p_("Forum", "The server could not confirm whether the mentions were sent. Check your connection before trying again.")
    else
      p_("Forum", "Could not send the mentions: %{error}") % { error: error.message }
    end
    alert(message)
  end
  false
end
if sent
alert(np_("Forum", "The mention has been sent.", "The mentions have been sent.", selections.size))
form.resume
end
end
}
btn_mentionCancel.on(:press) {form.resume}
form.accept_button=btn_mentionOK
form.cancel_button=btn_mentionCancel
form.wait
		  end
  
  def post_report_comment(reasons, index, details)
    return details.to_s if reasons.empty? || index.to_i>=reasons.size
    details.to_s.empty? ? reasons[index.to_i] : "#{reasons[index.to_i]}: #{details}"
  end

  def post_report_suggestion_definitions
    [
      { code: "thread_delete", label: forum_report_suggestion_name("thread_delete") },
      { code: "thread_move", label: forum_report_suggestion_name("thread_move"), input: :destination_forum },
      { code: "thread_rename", label: forum_report_suggestion_name("thread_rename"), input: :thread_name },
      { code: "thread_close", label: forum_report_suggestion_name("thread_close") },
      { code: "thread_open", label: forum_report_suggestion_name("thread_open") },
      { code: "thread_move_and_close", label: forum_report_suggestion_name("thread_move_and_close"), input: :destination_forum },
      { code: "thread_move_and_open", label: forum_report_suggestion_name("thread_move_and_open"), input: :destination_forum },
      { code: "thread_offer", label: forum_report_suggestion_name("thread_offer"), input: :destination_group },
      { code: "post_delete", label: forum_report_suggestion_name("post_delete"), multiple: true },
      { code: "post_move", label: forum_report_suggestion_name("post_move"), input: :destination_thread, multiple: true },
      { code: "post_edit", label: forum_report_suggestion_name("post_edit"), input: :post_text }
    ]
  end

  def update_post_report_suggestion_fields(form, enabled, definition, action_list, input_fields, multiple_posts, posts_list)
    [action_list, multiple_posts, posts_list, *input_fields.values].each { |field| form.hide(field) }
    return unless enabled

    form.show(action_list)
    field=input_fields[definition[:input]]
    form.show(field) if field!=nil
    form.show(input_fields[:thread_tags]) if definition[:input] == :thread_name
    if definition[:multiple]
      form.show(multiple_posts)
      if multiple_posts.checked
        form.show(posts_list)
      end
    else
      multiple_posts.checked=false
    end
  end

  def post_report_suggestion_params(definition, input_fields, choices, multiple_posts, posts_list, posts, reported_index)
    flags=case definition[:input]
    when :destination_forum
      destination=choices[:destination_forum][input_fields[:destination_forum].index]
      if destination==nil
        alert(p_("Forum", "No destination forums are available."))
        return nil
      end
      { "forum" => destination.id }
    when :destination_thread
      destination=choices[:destination_thread][input_fields[:destination_thread].index]
      if destination==nil
        alert(p_("Forum", "No destination threads are available."))
        return nil
      end
      { "destination_thread" => destination.id }
    when :destination_group
      destination=choices[:destination_group][input_fields[:destination_group].index]
      if destination==nil
        alert(p_("Forum", "No destination groups are available."))
        return nil
      end
      { "group" => destination.id }
    when :thread_name
      name=input_fields[:thread_name].text.to_s
      if name.empty?
        alert(p_("Forum", "The thread name cannot be empty."))
        return nil
      end
      { "name" => name }
    when :post_text
      text=input_fields[:post_text].text.to_s
      if text.empty?
        alert(p_("Forum", "The post content cannot be empty."))
        return nil
      end
      { "text" => text }
    end
    range=nil
    if definition[:multiple] && multiple_posts.checked
      indices=(posts_list.multiselections+[reported_index]).uniq.sort
      range=indices.map { |index| posts[index].id }.join(",")
      if range.length>REPORT_SUGGESTION_RANGE_LIMIT
        alert(p_("Forum", "Too many posts selected."))
        return nil
      end
    end
    { suggestion: definition[:code], suggestion_flags: flags, suggestion_range: range }
  end

  def postreport(post)
    reasons=@threadclass.forum.group.reportreasons.to_a
    group=@threadclass.forum.group
    structure=Scene_Forum.getstruct
    choices={
      destination_forum: structure["forums"].to_a.select { |forum| forum.group.id==group.id },
      destination_thread: structure["threads"].to_a.select { |thread| thread.forum!=nil && thread.forum.group.id==group.id },
      destination_group: structure["groups"].to_a.reject { |candidate| candidate.id==group.id }
    }
    report_posts=@posts.to_a
    reported_index=report_posts.find_index { |candidate| candidate.id==post.id }
    if reported_index==nil
      report_posts=[post]+report_posts
      reported_index=0
    end
    suggestions=post_report_suggestion_definitions
    fields=[]
    lst_reason=nil
    if reasons.size>0
      lst_reason=ListBox.new(reasons+[p_("Forum", "Other")], header: p_("Forum", "Report reason"))
      fields.push(lst_reason)
    end
    edt_comment=EditBox.new(reasons.size>0 ? p_("Forum", "Additional notes") : p_("Forum", "Report details"), type: EditBox::Flags::MultiLine, text: "", quiet: true)
    chk_suggestion=CheckBox.new(p_("Forum", "Suggest a moderation action"))
    lst_suggestion=ListBox.new(suggestions.map { |suggestion| suggestion[:label] }, header: p_("Forum", "Suggested action"))
    input_fields={
      destination_forum: ListBox.new(choices[:destination_forum].map(&:fullname), header: p_("Forum", "Thread destination"), index: choices[:destination_forum].find_index { |forum| forum.id==@threadclass.forum.id } || 0),
      destination_thread: ListBox.new(choices[:destination_thread].map { |thread| "#{thread.name} (#{thread.forum.fullname})" }, header: p_("Forum", "Post destination"), index: choices[:destination_thread].find_index { |thread| thread.id==@threadclass.id } || 0),
      destination_group: ListBox.new(choices[:destination_group].map { |candidate| candidate.name+" - "+p_("Forum", "Group founded by %{founder}")%{ founder: candidate.founder } }, header: p_("Forum", "Which group do you want to offer this thread to?"), index: choices[:destination_group].find_index { |candidate| candidate.id==@threadclass.offered } || 0),
      thread_name: EditBox.new(p_("Forum", "Thread name"), text: @threadclass.name, quiet: true, max_length: 512),
      post_text: EditBox.new(p_("Forum", "Post content"), type: EditBox::Flags::MultiLine, text: post.post, quiet: true)
    }
    input_fields[:thread_tags] = Button.new(p_("Forum", "Edit title and tags"))
    input_fields[:thread_tags].on(:press) do
      name = edit_forum_thread_name(@threadclass.forum, input_fields[:thread_name].text)
      input_fields[:thread_name].set_text(name) if name
    end
    chk_multiple_posts=CheckBox.new(p_("Forum", "Select multiple posts"))
    lst_posts=ListBox.new(report_posts.each_with_index.map { |candidate, index| "#{index+1}: #{candidate.author}: #{(candidate.transcription.to_s.strip!="" ? candidate.transcription : candidate.post)[0...5000]}" }, header: p_("Forum", "Posts"), index: reported_index, flags: ListBox::Flags::MultiSelection)
    lst_posts.require_multiselection_indices([reported_index])
    edt_post=EditBox.new(p_("Forum", "Reported post"), type: EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly, text: post.author+":\n"+post.post, quiet: true)
    btn_send=Button.new(p_("Forum", "Send post report"))
    btn_cancel=Button.new(_("Cancel"))
    fields.push(edt_comment, chk_suggestion, lst_suggestion, *input_fields.values, chk_multiple_posts, lst_posts, edt_post, btn_send, btn_cancel)
    form=Form.new(fields, index: 0, silent: false, quiet: true)
    form.cancel_button=btn_cancel
    form.accept_button=btn_send
    if lst_reason!=nil
      lst_reason.on(:move) {
        edt_comment.header=lst_reason.index==reasons.size ? p_("Forum", "Report details") : p_("Forum", "Additional notes")
      }
      lst_reason.trigger(:move)
    end
    update_suggestion_fields=Proc.new {
      definition=suggestions[lst_suggestion.index] || suggestions.first
      update_post_report_suggestion_fields(form, chk_suggestion.checked, definition, lst_suggestion, input_fields, chk_multiple_posts, lst_posts)
    }
    chk_suggestion.on(:change) { update_suggestion_fields.call }
    lst_suggestion.on(:move) { update_suggestion_fields.call }
    chk_multiple_posts.on(:change) { update_suggestion_fields.call }
    update_suggestion_fields.call
    btn_cancel.on(:press) {form.resume}
    btn_send.on(:press) {
      comment=post_report_comment(reasons, lst_reason&.index, edt_comment.text)
      suggestion_params={}
      if chk_suggestion.checked
        definition=suggestions[lst_suggestion.index] || suggestions.first
        suggestion_params=post_report_suggestion_params(definition, input_fields, choices, chk_multiple_posts, lst_posts, report_posts, reported_index)
      end
      if suggestion_params!=nil
        if forum_attempt(nil) {
          EltenLink::Forum.report_post(elten_link, post_id: post.id, comment: comment, **suggestion_params)
        }
          alert(p_("Forum", "Post report has been sent."))
          form.resume
        end
      end
    }
    form.wait
  end
  
  def edit_post(post)
    dialog_open
    attnames = name_attachments(post.attachments)
    atts=[]
    for i in 0...post.attachments.size
      a=post.attachments[i]
      atts.push([a, nil, attnames[i]])
      end
      form = Form.new([EditBox.new(p_("Forum", "edit your post here"), type: EditBox::Flags::MultiLine, text: post.post), ListBox.new(atts.map{|a|a[2]}, header: p_("Forum", "Attachments")), CheckBox.new(p_("Forum", "Use Markdown in this post")), Button.new(_("Save")), Button.new(_("Cancel"))])
      form.fields[2].checked=post.format
      form.fields[2].on(:change) {
      form.fields[2].checked=post.format if !requires_premiumpackage("courier")
      }
      form.hide(1) if @threadclass.forum.group.preventattachments
      form.fields[1].bind_context{|menu|
      if atts.size<3
          menu.option(p_("Forum", "Add attachment"), nil, "n") {
      l = get_file(p_("Forum", "Select file to attach"), path: EltenPath.with_separator(Dirs.documents))
      if l!="" && l!=nil && !atts.map{|a|a[1]}.include?(l)
        if File.size(l)<=16777216
        atts.push([nil, l, File.basename(l)])
        form.fields[1].options=atts.map{|a|a[2]}
      else
        alert(p_("Forum", "This file is too large"))
        end
      end
              form.fields[1].focus
      }
      end
            if atts.size>0
      menu.option(p_("Forum", "Delete attachment"), nil, :del) {
      atts.delete_at(form.fields[1].index)
      play_sound("editbox_delete")
      form.fields[1].options=atts.map{|a|a[2]}
      form.fields[1].say_option
      }
    end
      }
            loop do
              loop_update
              form.update
              if form.fields[0].text.size > 0 and (((key_pressed?(:key_enter) or key_pressed?(:key_space)) and form.index == 3) or (key_pressed?(:key_enter) and key_held?(0x11) and form.index < 3))
                attachments=""
        for a in atts
          if a[0]==nil
          attachments += send_attachment(a[1]) + ","
        else
          attachments += a[0]+","
          end
        end
        attachments.chop! if attachments[-1..-1] == ","
        if forum_attempt(nil) {
          EltenLink::Forum.edit_post(elten_link, post_id: post.id, text: form.fields[0].text, attachments: attachments, format: form.fields[2].checked)
        }
                  alert(p_("Forum", "The post has been modified"))
                  @lastpostindex = @form.index
                  refresh
                  break
                end
              end
              break if key_pressed?(:key_escape) or ((key_pressed?(:key_enter) or key_pressed?(:key_space)) and form.index == 4)
            end
            dialog_close
    end
  
  def showbookmarks
    loop_update
    bookmarks=forum_fetch([], nil) { EltenLink::Forum.list_bookmarks(elten_link, thread_id: @thread) }
    for b in bookmarks
      for i in 0...@posts.size
        b.postnum=i if @posts[i].id==b.post
      end
    end
    refr=false
    sel=ListBox.new(bookmarks.map{|b| b.description+" ("+p_("Forum", "Post %{postnumber} by %{author}")%{:postnumber=>b.postnum+1, :author=>@posts[b.postnum].author}+"): "+@posts[b.postnum].post[0...100]}, header: p_("Forum", "Bookmarks"), index: 0, flags: 0, quiet: false)
    bookmarks.each_with_index do |b,i|
      post=@posts[b.postnum]
      sel.set_item_audio(i, post.audio_url) if post!=nil && post.respond_to?(:audio_url) && post.audio_url.to_s!=""
    end
    sel.bind_context{|menu|
    if bookmarks.size>0
    menu.option(p_("Forum", "Delete bookmark")) {
    deletebookmark(bookmarks[sel.index])
    refr=true
    }
    end
    if @form.index / POST_FIELDS < @posts.size
    menu.option(p_("Forum", "New bookmark"), nil, "n") {
    newbookmark
    refr=true
    }
    end
    }
    loop do
      loop_update
      sel.update
      if sel.selected?
        @form.index=bookmarks[sel.index].postnum * POST_FIELDS
        @form.focus
        break
        end
      if key_pressed?(0x2E) and bookmarks.size>0
        deletebookmark(bookmarks[sel.index])
    refr=true
  end
  if key_pressed?(:key_escape)
    loop_update
    @form.focus
    break
  end
  if refr
    refr=false
    loop_update
    return showbookmarks
    end
      end
    end
    
    def deletebookmark(b)
      if forum_attempt(nil) {
        EltenLink::Forum.delete_bookmark(elten_link, bookmark_id: b.id)
      }
        alert(p_("Forum", "Bookmark deleted"))
      end
      loop_update
      end
      
      def newbookmark
        return if @form.index / POST_FIELDS >= @posts.size
        description=input_text(p_("Forum", "Bookmark description"), flags: 0,text: "",escapable: true)
        return if description==nil or description==""
        if forum_attempt(nil) {
          EltenLink::Forum.create_bookmark(elten_link, description: description, thread_id: @thread, post_id: @posts[@form.index / POST_FIELDS].id)
        }
          alert(p_("Forum", "Bookmark created"))
        end
        loop_update
        end

  def getcache
    page = forum_fetch(nil, nil) { EltenLink::Forum.thread(elten_link, thread_id: @thread) }
    return false if page == nil
    # A new read marker or an edit/reload needs authoritative counters before focus.
    @preview_return = @cache.nil? && page.count == @threadclass.posts &&
      @threadclass.readposts == page.count && page.read_posts == page.count
    @cache = page
    @thread_loaded_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    @postscount = page.count
    @readposts = page.read_posts
    @followed = page.followed
    @posts = page.posts
    true
  end
end

class Scene_Forum_UserPosts
  include ForumSceneClient

  PAGE_SIZE = 50

  def initialize(user, return_scene = nil)
    @user = user.to_s
    @return_scene = return_scene
    @posts = []
    @more = false
    @next_before = nil
    @loaded = false
    @threads_by_id = {}
  end

  def main
    unless @loaded
      load_structure
      unless load_page
        $scene = return_scene
        return
      end
      @loaded = true
      rebuild_list
    end

    @list.focus
    loop do
      loop_update
      @list.update

      if key_pressed?(:key_enter)
        if @list.index < @posts.length
          open_post
          return
        elsif @more
          limit = PAGE_SIZE
          limit = 500 if key_held?(0x10)
          load_older(limit)
        end
      end

      if key_pressed?(:key_escape)
        $scene = return_scene
        return
      end

      return if $scene != self
    end
  end

  private

  def load_structure
    structure = Scene_Forum.getstruct
    @threads_by_id = structure["threads"].to_a.each_with_object({}) do |thread, threads|
      threads[thread.id] = thread
    end
  end

  def load_page(before = nil, limit = PAGE_SIZE)
    page = forum_fetch(nil) do
      EltenLink::Forum.user_posts(elten_link, user: @user, before: before, limit: limit)
    end
    return false if page.nil?

    @posts.concat(page.posts.select { |post| @threads_by_id.key?(post.thread_id) })
    @more = page.more && page.next_before.to_i.positive?
    @next_before = @more ? page.next_before.to_i : nil
    true
  end

  def load_older(limit = PAGE_SIZE)
    first_new_index = @posts.length
    return unless load_page(@next_before, limit)

    rebuild_list(first_new_index)
    @list.say_option
  end

  def rebuild_list(index = nil)
    options = @posts.map { |post| post_label(post) }
    options << p_("Forum", "Show older (Press Shift+Enter to load more posts at once)") if @more
    options << p_("Forum", "No forum posts") if options.empty?
    index = @list.index if index.nil? && @list != nil
    index = 0 if index.nil?
    index = [[index, 0].max, options.length - 1].min

    if @list == nil
      @list = ListBox.new(options, header: p_("Forum", "Forum posts by %{user}") % { user: @user }, index: index, flags: 0, quiet: true)
    else
      @list.options = options
      @list.index = index
    end
    @posts.each_with_index do |post, post_index|
      @list.set_item_audio(post_index, post.audio_url) unless post.audio_url.to_s.empty?
    end
  end

  def post_label(post)
    thread = @threads_by_id[post.thread_id]
    text = post.transcription.to_s.strip
    text = post.text.to_s if text.empty?
    text = p_("Forum", "Audio post") if text.strip.empty? && !post.audio_url.to_s.empty?
    label = "#{thread.name} (#{thread.forum.fullname}): #{text[0...5000]}"
    label += "\r\n#{post.date}" unless post.date.to_s.empty?
    label
  end

  def open_post
    post = @posts[@list.index]
    thread = @threads_by_id[post.thread_id]
    return if thread.nil?

    $scene = Scene_Forum_Thread.new(thread, -13, 0, post.post_id, nil, self)
  end

  def return_scene
    @return_scene ||= Scene_Main.new
  end
end

class Scene_Forum_Trash
  include ForumSceneClient

  def initialize(group, return_scene = nil)
    @group = group
    @return_scene = return_scene
    @thread_index = 0
    @post_index = 0
  end

  def main
    unless load_threads
      $scene = return_scene
      return
    end
    rebuild_thread_list
    threads_main
  end

  private

  def threads_main
    @thread_list.focus
    loop do
      loop_update
      @thread_list.update
      return if $scene != self

      if key_pressed?(:key_escape) || (key_pressed?(:key_left) && !key_held?(0x10))
        $scene = return_scene
        return
      end

      thread = current_thread
      if thread != nil && (key_pressed?(:key_enter) || (key_pressed?(:key_right) && !key_held?(0x10)))
        open_thread(thread)
        return if $scene != self
      end
    end
  end

  def posts_main(thread)
    @current_thread = thread
    return unless load_posts
    return if @posts.empty?

    @leave_posts = false
    rebuild_post_list
    @post_list.focus
    loop do
      loop_update
      @post_list.update
      break if @leave_posts
      return if $scene != self

      if key_pressed?(:key_escape) || (key_pressed?(:key_left) && !key_held?(0x10))
        break
      end
      show_post if key_pressed?(:key_enter) && current_post != nil
    end
    @post_index = @post_list.index if @post_list != nil
    @current_thread = nil
  end

  def load_threads
    threads = forum_fetch(nil, p_("Forum", "Could not load the trash.")) {
      EltenLink::Forum.trash_threads(elten_link, group_id: @group.id)
    }
    return false if threads == nil

    @threads = threads
    true
  end

  def load_posts
    page = forum_fetch(nil, p_("Forum", "Could not load deleted posts.")) {
      EltenLink::Forum.trash_thread(elten_link, thread_id: @current_thread.id)
    }
    return false if page == nil

    @page = page
    @posts = page.posts
    true
  end

  def rebuild_thread_list(index = nil)
    rows = @threads.map do |thread|
      [
        thread.name,
        thread.forum_fullname,
        thread.last_update.positive? ? format_date(Time.at(thread.last_update), false, false) : nil,
        thread_state(thread)
      ]
    end
    rows = [[p_("Forum", "The trash is empty."), nil, nil, nil]] if rows.empty?
    index = @thread_list.index if index == nil && @thread_list != nil
    index = @thread_index if index == nil
    index = [[index.to_i, 0].max, rows.length - 1].min
    @thread_list = TableBox.new(
      [nil, p_("Forum", "Forum"), p_("Forum", "Last update"), p_("Forum", "State")],
      rows,
      index: index,
      header: p_("Forum", "Trash: %{group}") % { group: @group.name },
      quiet: true
    )
    @thread_list.bind_context(p_("Forum", "Trash")) { |menu| context_threads(menu) }
  end

  def rebuild_post_list(index = nil)
    options = @posts.map { |post| post_label(post) }
    index = @post_list.index if index == nil && @post_list != nil
    index = @post_index if index == nil
    index = [[index.to_i, 0].max, options.length - 1].min
    @post_list = ListBox.new(
      options,
      header: p_("Forum", "Deleted posts in %{thread}") % { thread: @current_thread.name },
      index: index,
      flags: 0,
      quiet: true
    )
    @posts.each_with_index do |post, post_index|
      @post_list.set_item_audio(post_index, post.audio_url) unless post.audio_url.to_s.empty?
    end
    @post_list.bind_context(p_("Forum", "Trash")) { |menu| context_posts(menu) }
  end

  def thread_state(thread)
    return p_("Forum", "Forum deleted") if thread.forum_trashed
    return p_("Forum", "Thread deleted") if thread.thread_trashed

    p_("Forum", "Contains deleted posts")
  end

  def post_text(post)
    text = post.transcription.to_s.strip
    text = post.post.to_s if text.empty?
    text = p_("Forum", "Audio post") if text.strip.empty? && !post.audio_url.to_s.empty?
    text = p_("Forum", "Empty post") if text.strip.empty?
    text
  end

  def post_label(post)
    label = "#{post.author}: #{post_text(post)[0...5000]}"
    label += "\r\n#{post.date}" unless post.date.to_s.empty?
    label
  end

  def show_post
    post = current_post
    return if post == nil

    text = "#{post.author}\r\n#{post_text(post)}"
    text += "\r\n\r\n#{post.date}" unless post.date.to_s.empty?
    input_text(
      p_("Forum", "Post by %{user}") % { user: post.author },
      flags: EditBox::Flags::ReadOnly | EditBox::Flags::MultiLine,
      text: text,
      escapable: true
    )
    @post_list.focus
  end

  def context_threads(menu)
    thread = current_thread
    return if thread == nil

    menu.option(p_("Forum", "Open")) { open_thread(thread) }
    menu.option(p_("Forum", "Mass Actions"), nil, "\\") { mass_threads }
    if !thread.trashed && thread.contains_trashed_posts
      menu.option(p_("Forum", "Delete all trashed posts permanently"), nil, "-") {
        mutate(
          p_("Forum", "Permanently delete all posts from thread %{thread} that are currently in the trash? This cannot be undone.") % {
            thread: thread.name
          },
          p_("Forum", "All trashed posts from this thread have been permanently deleted."),
          :refresh_threads
        ) {
          EltenLink::Forum.delete_trashed_posts(elten_link, thread_id: thread.id)
        }
      }
    end
    return unless thread.trashed

    unless thread.forum_trashed
      menu.option(p_("Forum", "Restore")) {
        mutate(
          p_("Forum", "Restore thread %{thread} together with all its posts?") % { thread: thread.name },
          p_("Forum", "The thread has been restored."),
          :refresh_threads
        ) {
          EltenLink::Forum.restore_thread(elten_link, thread_id: thread.id)
        }
      }
    end
    menu.option(p_("Forum", "Restore to...")) {
      destination = select_destination_forum(thread)
      if destination != nil
        mutate(
          p_("Forum", "Restore thread %{thread} together with all its posts to forum %{forum}?") % {
            thread: thread.name,
            forum: destination.fullname
          },
          p_("Forum", "The thread has been restored."),
          :refresh_threads
        ) {
          EltenLink::Forum.restore_thread(elten_link, thread_id: thread.id, forum_id: destination.id)
        }
      end
    }
    menu.option(p_("Forum", "Delete permanently"), nil, "-") {
      mutate(
        p_("Forum", "Permanently delete thread %{thread} together with all its posts? This cannot be undone.") % {
          thread: thread.name
        },
        p_("Forum", "The thread has been permanently deleted."),
        :refresh_threads
      ) {
        EltenLink::Forum.delete_thread(elten_link, thread_id: thread.id, permanent: true)
      }
    }
  end

  def context_posts(menu)
    post = current_post
    return if post == nil

    menu.option(p_("Forum", "Show post")) { show_post }
    menu.option(p_("Forum", "Mass Actions"), nil, "\\") { mass_posts }
    unless @page.trashed
      menu.option(p_("Forum", "Restore")) {
        mutate(
          p_("Forum", "Restore this post by %{user}?") % { user: post.author },
          p_("Forum", "The post has been restored."),
          :refresh_posts
        ) {
          EltenLink::Forum.restore_post(elten_link, post_id: post.id)
        }
      }
    end
    menu.option(p_("Forum", "Restore to...")) {
      destination = select_destination_thread
      if destination != nil
        mutate(
          p_("Forum", "Restore this post by %{user} to thread %{thread}?") % {
            user: post.author,
            thread: destination.name
          },
          p_("Forum", "The post has been restored."),
          :refresh_posts
        ) {
          EltenLink::Forum.restore_post(elten_link, post_id: post.id, thread_id: destination.id)
        }
      end
    }
    menu.option(p_("Forum", "Delete permanently"), nil, "-") {
      mutate(
        p_("Forum", "Permanently delete this post by %{user}? This cannot be undone.") % { user: post.author },
        p_("Forum", "The post has been permanently deleted."),
        :refresh_posts
      ) {
        EltenLink::Forum.delete_post(elten_link, post_id: post.id, permanent: true)
      }
    }
  end

  def mass_threads
    trashed = @threads.select(&:trashed)
    if trashed.empty?
      alert(p_("Forum", "No deleted threads to manage."))
      return
    end
    form = Form.new([
      lst_threads = ListBox.new(
        trashed.map { |thread| thread.name },
        header: p_("Forum", "Trash: %{group}") % { group: @group.name },
        flags: ListBox::Flags::MultiSelection
      ),
      btn_restore = Button.new(p_("Forum", "Restore")),
      btn_delete = Button.new(p_("Forum", "Delete permanently")),
      btn_cancel = Button.new(_("Cancel"))
    ])
    form.cancel_button = btn_cancel
    btn_cancel.on(:press) {
      form.resume
      @thread_list.focus
    }
    proceed = Proc.new { |action|
      selected = lst_threads.multiselections.map { |i| trashed[i] }
      if mass_threads_proceed(selected, action)
        form.resume
        refresh_threads
      else
        form.focus
      end
    }
    btn_restore.on(:press) { proceed.call(:restore) }
    btn_delete.on(:press) { proceed.call(:delete) }
    form.wait
  end

  def mass_threads_proceed(threads, action)
    if threads.empty?
      alert(p_("Forum", "No threads selected"))
      return false
    end
    case action
    when :restore
      question = np_("Forum", "Restore %{count} thread together with all its posts?", "Restore %{count} threads together with all their posts?", threads.size) % { count: threads.size }
      success = p_("Forum", "The threads have been restored.")
      operation = ->(thread) { EltenLink::Forum.restore_thread(elten_link, thread_id: thread.id) }
    when :delete
      question = np_("Forum", "Permanently delete %{count} thread together with all its posts? This cannot be undone.", "Permanently delete %{count} threads together with all their posts? This cannot be undone.", threads.size) % { count: threads.size }
      success = p_("Forum", "The threads have been permanently deleted.")
      operation = ->(thread) { EltenLink::Forum.delete_thread(elten_link, thread_id: thread.id, permanent: true) }
    else
      return false
    end
    ret = false
    confirm(question) do
      ret = forum_attempt(success) { threads.each { |thread| operation.call(thread) } }
    end
    ret
  end

  def mass_posts
    return if @posts.empty?
    fields = [
      lst_posts = ListBox.new(
        @posts.map { |post| post_label(post) },
        header: p_("Forum", "Deleted posts in %{thread}") % { thread: @current_thread.name },
        index: @post_list.index,
        flags: ListBox::Flags::MultiSelection
      )
    ]
    @posts.each_with_index do |post, post_index|
      lst_posts.set_item_audio(post_index, post.audio_url) unless post.audio_url.to_s.empty?
    end
    btn_restore = nil
    unless @page.trashed
      btn_restore = Button.new(p_("Forum", "Restore"))
      fields.push(btn_restore)
    end
    fields.push(btn_delete = Button.new(p_("Forum", "Delete permanently")))
    fields.push(btn_cancel = Button.new(_("Cancel")))
    form = Form.new(fields)
    form.cancel_button = btn_cancel
    btn_cancel.on(:press) {
      form.resume
      @post_list.focus
    }
    proceed = Proc.new { |action|
      selected = lst_posts.multiselections.map { |i| @posts[i] }
      if mass_posts_proceed(selected, action)
        form.resume
        refresh_posts
      else
        form.focus
      end
    }
    btn_restore.on(:press) { proceed.call(:restore) } if btn_restore != nil
    btn_delete.on(:press) { proceed.call(:delete) }
    form.wait
  end

  def mass_posts_proceed(posts, action)
    if posts.empty?
      alert(p_("Forum", "No posts selected"))
      return false
    end
    case action
    when :restore
      question = np_("Forum", "Restore %{count} post?", "Restore %{count} posts?", posts.size) % { count: posts.size }
      success = p_("Forum", "The posts have been restored.")
      operation = ->(post) { EltenLink::Forum.restore_post(elten_link, post_id: post.id) }
    when :delete
      question = np_("Forum", "Permanently delete %{count} post? This cannot be undone.", "Permanently delete %{count} posts? This cannot be undone.", posts.size) % { count: posts.size }
      success = p_("Forum", "The posts have been permanently deleted.")
      operation = ->(post) { EltenLink::Forum.delete_post(elten_link, post_id: post.id, permanent: true) }
    else
      return false
    end
    ret = false
    confirm(question) do
      ret = forum_attempt(success) { posts.each { |post| operation.call(post) } }
    end
    ret
  end

  def mutate(question, success_message, refresh_method)
    confirm(question) do
      if forum_attempt(success_message) { yield }
        send(refresh_method)
      end
    end
  end

  def open_thread(thread)
    @thread_index = @thread_list.index
    posts_main(thread)
    refresh_threads if $scene == self
  end

  def refresh_threads
    index = @thread_list.index
    if load_threads
      rebuild_thread_list(index)
      @thread_list.focus
    end
  end

  def refresh_posts
    index = @post_list.index
    return unless load_posts
    if @posts.empty?
      @leave_posts = true
    else
      rebuild_post_list(index)
      @post_list.focus
    end
  end

  def select_destination_forum(source)
    forums = moderation_structure["forums"].to_a.select { |forum| forum_group_moderator?(forum.group) }
    if forums.empty?
      alert(p_("Forum", "No destination forums are available."))
      return nil
    end

    selection = selector(
      forums.map { |forum| "#{forum.fullname} (#{forum.group.name})" },
      header: p_("Forum", "Select destination forum"),
      start_index: forums.find_index { |forum| forum.id == source.forum_id } || 0,
      cancel_index: -1
    )
    selection != nil && selection >= 0 ? forums[selection] : nil
  end

  def select_destination_thread
    threads = moderation_structure["threads"].to_a.select do |thread|
      thread.forum != nil && forum_group_moderator?(thread.forum.group)
    end
    if threads.empty?
      alert(p_("Forum", "No destination threads are available."))
      return nil
    end

    selection = selector(
      threads.map { |thread| "#{thread.name} (#{thread.forum.fullname}, #{thread.forum.group.name})" },
      header: p_("Forum", "Select destination thread"),
      start_index: threads.find_index { |thread| thread.id == @current_thread.id } || 0,
      cancel_index: -1
    )
    selection != nil && selection >= 0 ? threads[selection] : nil
  end

  def moderation_structure
    Scene_Forum.getstruct
  end

  def current_thread
    return nil if @threads.empty?

    @threads[@thread_list.index]
  end

  def current_post
    return nil if @posts.empty?

    @posts[@post_list.index]
  end

  def return_scene
    @return_scene ||= Scene_Forum.new
  end
end

class Struct_Forum_Group
  attr_accessor :id
  attr_accessor :name
  attr_accessor :forums
  attr_accessor :threads
  attr_accessor :posts
  attr_accessor :readposts
  attr_accessor :lang
  attr_accessor :role
  attr_accessor :open
  attr_accessor :public
  attr_accessor :recommended
  attr_accessor :members_can_invite
  attr_accessor :description
  attr_accessor :founder
  attr_accessor :acmembers
  attr_accessor :created
  attr_accessor :hasregulations
  attr_accessor :hasmotd
  attr_accessor :hasnewmotd
  attr_accessor :preventpolls
  attr_accessor :preventattachments
attr_accessor :allowpostreporting
attr_accessor :reportreasons
attr_accessor :audiolimit
attr_accessor :blog
attr_accessor :showpostreports
attr_accessor :parent
attr_accessor :applyglobalbans
  attr_accessor :hidden
  attr_accessor :thread_introductions
  attr_accessor :thread_welcome
  attr_accessor :thread_moderation
  attr_accessor :thread_hydepark

  def initialize(id = 0)
    @id = id
    @name = ""
    @forums = 0
    @threads = 0
    @posts = 0
    @readposts = 0
    @role = 0
    @open = false
    @public = false
    @recommended = false
    @members_can_invite = false
    @description = ""
    @founder = ""
    @acmembers = 0
    @created = 0
    @hasregulations=0
    @hasmotd=false
    @hasnewmotd=false
    @preventpolls=false
    @preventattachments=false
    @allowpostreporting=false
    @reportreasons=[]
    @audiolimit=0
    @blog=nil
    @showpostreports=0
    @parent=0
  @applyglobalbans=false
  @hidden=false
  @thread_introductions=0
  @thread_welcome=0
  @thread_moderation=0
  @thread_hydepark=0
    end
end

class Struct_Forum_Forum
  attr_accessor :has_templates
  attr_accessor :id
  attr_accessor :meta
  attr_accessor :group
  attr_accessor :fullname
  attr_accessor :threads
  attr_accessor :posts
  attr_accessor :type
  attr_accessor :readposts
  attr_accessor :followed
  attr_accessor :description
  attr_accessor :closed
  attr_accessor :private

  def initialize(id = 0)
    @id = id.to_i
    @meta = ""
    @has_templates = false
    @group = Struct_Forum_Group.new(0)
    @fullname = ""
    @posts = 0
    @threads = 0
    @type = 0
    @readposts = 0
    @followed = false
    @description = ""
    @closed=false
    @private=false
  end

end

class Struct_Forum_Thread
  attr_accessor :id
  attr_accessor :meta
  attr_accessor :name
  attr_accessor :posts
  attr_accessor :readposts
  attr_accessor :author
  attr_accessor :followed
  attr_accessor :lastupdate
  attr_accessor :forum
  attr_accessor :mention
  attr_accessor :pinned
  attr_accessor :closed
attr_accessor :marked
attr_accessor :offered

  def initialize(id = 0, name = "")
    @id = id
    @meta = ""
    @name = name
    @posts = 0
    @readposts = 0
    @author = ""
    @followed = false
    @lastupdate = 0
    @forum = ""
    @pinned = false
    @closed = false
    @marked=false
    @offered=0
  end
end

class Struct_Forum_Post
  attr_accessor :id
  attr_accessor :meta
  attr_accessor :author
  attr_accessor :post
  attr_accessor :authorname
  attr_accessor :signature
  attr_accessor :date
  attr_accessor :attachments
  attr_accessor :polls
  attr_accessor :questions_count, :append_until, :raw_author, :audio_post
  attr_accessor :liked
attr_accessor :edited
attr_accessor :locked
attr_accessor :likes
  attr_accessor :format
attr_accessor:transcription
  attr_accessor :audio_url
attr_accessor :banned
attr_accessor :archived
attr_accessor :trashed

  def initialize(id = 0)
    @id = id
    @meta = ""
    @author = ""
    @post = ""
    @authorname = ""
    @signature = ""
    @date = ""
    @attachments = []
    @polls = []
    @questions_count = 0
    @liked=false
    @edited=false
    @locked=false
    @likes=0
    @format=0
    @transcription=""
    @audio_url=""
    @banned=false
    @archived=false
    @trashed=false
  end
end

class Struct_Forum_Mention
  attr_accessor :id
  attr_accessor :author
  attr_accessor :thread
  attr_accessor :post
  attr_accessor :message
  attr_accessor :time

  def initialize(id = 0)
    @id = id
    @thread = 0
    @post = 0
    @message = 0
    @author = ""
    @time=Time.at(0)
  end
end

class Struct_Forum_Bookmark
  attr_accessor :id
  attr_accessor :description
  attr_accessor :thread
  attr_accessor :post
  attr_accessor :postnum
  def initialize(id=0)
    @id=id
    @description=""
    @thread=0
    @post=0
    @postnum=0
    end
  end
  
  class Struct_Forum_SearchQuery
    attr_accessor :phrase, :phrase_in, :thread_in, :groupid, :forumid, :threadids, :transcriptions
    def initialize(phrase)
      @phrase=phrase
      @thread_in=[:recommended, :joined]
      @phrase_in=[:title, :content]
      @groupid=nil
      @forumid=nil
      @threadids=nil
      @transcriptions=false
      end
    end
    
    class Scene_Forum_GroupSettings
  include ForumSceneClient
  include ForumFeaturedThreads
  REPORT_REASONS_LIMIT = 16
  REPORT_REASON_LENGTH_LIMIT = 64

  def initialize(group, scene=nil)
    @group=group
    @settings=[]
    @scene=scene
  end
  def getconfig
    @values=forum_fetch({}, nil) { EltenLink::Forum.get_group_settings(elten_link, group_id: @group.id) }
    end
  def currentconfig(key)
    getconfig if @values==nil
    return @values[key]
  end
  def setcurrentconfig(key,val)
@values[key]=val.to_s
end
  def setting_category(cat)
    @settings.push([cat, nil])
    @form.fields[0].options.push(cat)
  end
  def on_load(&func)
    return if @settings.size==0
    @settings.last[1]=func
    end
def make_setting(label, type, key, mapping=nil)
  return if @settings.size==0
  mapping=mapping.map{|x|x.to_s} if mapping!=nil
  @settings.last.push([label, type, key, mapping])
end
def save_category
  for i in 2...@settings[@category].size
    setting=@settings[@category][i]
    next if setting==nil || [:custom, :featured_thread].include?(setting[1])
    index=i-1
    field=@form.fields[index]
    next if field==nil
    if setting[1]==:report_reasons
      @values[setting[2]]=field.options.dup
      next
    end
    val=field.value
    val=val.to_i if setting[1]==:number
    val=val ? 1 : 0 if setting[1]==:bool
    val=setting[3][val] if setting[3]!=nil
    setcurrentconfig(setting[2], val)
    end
  end
def show_category(id)
  return if @form==nil or @settings[id]==nil
  save_category if @category!=nil
  @category=id
  @form.show_all
  @form.fields[1...-3]=[]
  f=[]
for s in @settings[id][2..-1]
  label, type, key, mapping = s
  field=nil
  case type
  when :text
    field=EditBox.new(label, text: currentconfig(key).to_s, quiet: true)
    when :longtext
      field=EditBox.new(label, type: EditBox::Flags::MultiLine, text: currentconfig(key).to_s, quiet: true)
    when :number
    field=EditBox.new(label, type: EditBox::Flags::Numbers, text: currentconfig(key).to_i.to_s, quiet: true)
    when :bool
      field=CheckBox.new(label, checked: currentconfig(key).to_i!=0)
      when :custom
        field=Button.new(label)
        proc=key
        field.on(:press, 0, true, &proc)
      when :featured_thread
        field=Button.new(featured_thread_button_label(label, key))
        field.on(:press) { select_featured_thread(label, key, field) }
      when :report_reasons
        field=ListBox.new(currentconfig(key).to_a.map(&:to_s), header: label)
        bind_report_reasons_context(field)
    else
      index=currentconfig(key)
      index=mapping.find_index(index)||0 if mapping!=nil
      field=ListBox.new(type, header: label, index: index.to_i)
    end
@form.fields.insert(@form.fields.size-3, field)
end
@settings[id][1].call if @settings[id][1]!=nil
end
def bind_report_reasons_context(list)
  list.bind_context { |menu|
    if list.options.size<REPORT_REASONS_LIMIT
      menu.option(p_("Forum", "Add"), nil, "n") {
        reason=input_text(p_("Forum", "Report reason"), flags: 0, text: "", escapable: true, max_length: REPORT_REASON_LENGTH_LIMIT, character_counter: true)
        if reason!=nil && reason!=""
          list.options.push(reason)
          list.index=list.options.size-1
        end
        list.focus
      }
    end
    if list.options.size>0
      menu.option(_("Delete"), nil, :del) {
        list.options.delete_at(list.index)
        list.index=[list.index, list.options.size-1].min
        list.index=0 if list.index<0
        play_sound("editbox_delete")
        list.say_option
      }
    end
  }
end
def apply_settings
  save_category
  j={}
  for k in @values.keys
    v=@values[k]
    j[k]=v
  end
  saved = forum_attempt(nil) { EltenLink::Forum.update_group_settings(elten_link, group_id: @group.id, settings: j) }
  if saved
    reasons = currentconfig("report_reasons").to_a
    featured = featured_thread_definitions.to_h { |field, _label| [field, currentconfig(field.to_s).to_i] }
    members_can_invite = currentconfig("members_can_invite").to_i == 1
    if @group.members_can_invite != members_can_invite || @group.reportreasons != reasons || featured.any? { |field, id| @group.public_send(field) != id }
      Scene_Forum.invalidate_structure!
      @group.members_can_invite = members_can_invite
      @group.reportreasons = reasons.dup
      featured.each { |field, id| @group.public_send("#{field}=", id) }
    end
  end
  saved
  end
def make_window
  @form=Form.new
  @form.fields[0] = ListBox.new([], header: p_("Forum", "Category"))
  @form.fields[1]=Button.new(_("Apply"))
  @form.fields[2]=Button.new(_("Save"))
  @form.fields[3]=Button.new(_("Cancel"))
end
def load_general
  setting_category(p_("Forum", "General"))
  make_setting(p_("Forum", "Group name"), :text, "name")
  make_setting(p_("Forum", "Group description"), :longtext, "description")
  langs=[]
  langsmapping=[]
  getconfig if @languages==nil
  for lang in Lists.langs.keys
    l=Lists.langs[lang]
    langsmapping.push(lang)
    langs.push(l['name']+"("+l['nativeName']+")")
  end
  make_setting(p_("Forum", "Language"), langs, 'lang', langsmapping)
if currentconfig("recommended").to_i==0
  make_setting(p_("Forum", "Group type"), [p_("Forum", "Hidden"), p_("Forum", "Public")], "public")
  make_setting(p_("Forum", "Group join type"), ["", ""], "open")
make_setting(p_("Forum", "Change parent group"), :custom, Proc.new{
groups=Scene_Forum.getstruct['groups'].find_all{|g|(g.role==2 || g.public || g.open) && g.id!=@group.id}
ind=(groups.find_index(groups.find{|g|g.id==currentconfig("parent").to_i})||-1)+1
dialog_open
b = selector([p_("Forum", "None")]+groups.map{|g|g.name}, header: p_("Forum", "Select parent group"), start_index: ind, cancel_index: -1)
if b!=-1
  id=0
  id=groups[b-1].id if b>0
    setcurrentconfig("parent", id.to_s)
end
dialog_close
})
make_setting(p_("Forum", "Prevent globally banned users from posting in this group"), :bool, "applyglobalbans")
  end
  if @values.key?("members_can_invite") && @group.founder == Session.name
    make_setting(p_("Forum", "Allow members to invite other users to the group"), :bool, "members_can_invite")
  end
  make_setting(p_("Forum", "Change group blog"), :custom, Proc.new{
next unless requires_premiumpackage("scribe")
blogids=[]
blognames=[]
b=EltenLink::Blog.managed(elten_link)
for blog in b
blogids.push(blog.id.to_s)
blognames.push(blog.name.to_s)
end
ls=selector([p_("Forum","None")]+blognames,header: p_("Forum", "Select blog"),start_index: 0,cancel_index: -1)
if ls>=0
if ls==0
setcurrentconfig("blog", "")
else
setcurrentconfig("blog", blogids[ls-1])
end
end
  })
if holds_premiumpackage("audiophile")
  make_setting(p_("Forum", "Create group channel in conferences"), :bool, "conference_channel")
else
  make_setting(p_("Forum", "Create group channel in conferences"), :custom, Proc.new{requires_premiumpackage("audiophile")})
  end
  on_load {
if currentconfig("recommended").to_i==0
@form.fields[4].on(:move) {
if @form.fields[4].index==0
@form.fields[5].options = [p_("Forum", "closed (only invited users can join)"), p_("Forum", "Moderated (everyone can request)")]
else
@form.fields[5].options = [p_("Forum", "Moderated (everyone can request)"), p_("Forum", "open (everyone can join)")]
end
}
@form.fields[4].trigger(:move)
end
}
end
def load_regulations
  setting_category(p_("Forum", "Rules"))
  make_setting(p_("Forum", "Group rules"), :longtext, "regulations")
end
def load_featured_threads
  setting_category(p_("Forum", "Featured threads"))
  featured_thread_definitions.each do |field, label|
    key = field.to_s
    setcurrentconfig(key, 0) if currentconfig(key).to_i != 0 && selected_featured_thread(key) == nil
    make_setting(label, :featured_thread, key)
  end
end
def group_featured_thread_options
  @group_featured_thread_options ||= Scene_Forum.getstruct["threads"].to_a.select do |thread|
    thread.forum&.group&.id == @group.id
  end.sort_by { |thread| [thread.forum.fullname.to_s.downcase, thread.name.to_s.downcase] }
end
def selected_featured_thread(key)
  thread_id = currentconfig(key).to_i
  group_featured_thread_options.find { |thread| thread.id == thread_id }
end
def featured_thread_button_label(label, key)
  thread = selected_featured_thread(key)
  "#{label}: #{thread == nil ? p_("Forum", "Not selected") : thread.name}"
end
def select_featured_thread(label, key, button)
  threads = group_featured_thread_options
  selected = selected_featured_thread(key)
  start_index = selected == nil ? 0 : threads.index(selected).to_i + 1
  options = [p_("Forum", "Not selected")] + threads.map do |thread|
    "#{thread.name} (#{thread.forum.fullname})"
  end
  index = selector(options, header: label, start_index: start_index, cancel_index: -1)
  return if index < 0

  setcurrentconfig(key, index == 0 ? 0 : threads[index - 1].id)
  button.label = featured_thread_button_label(label, key)
  button.focus
end
def load_permissions
  setting_category(p_("Forum", "Permissions"))
make_setting(p_("Forum", "Prevent users from editing their posts"), :bool, "prevent_editing")
make_setting(p_("Forum", "Prevent users from attaching polls"), :bool, "prevent_polls")
make_setting(p_("Forum", "Prevent users from attaching files"), :bool, "prevent_attachments")
  make_setting(p_("Forum", "Hide information about edited posts"), :bool, "hide_editinfo")
make_setting(p_("Forum", "Hide edit history"), :bool, "hide_edithistory")
make_setting(p_("Forum", "Allow members to report posts"), :bool, "allow_postreporting")
make_setting(p_("Forum", "Report reasons"), :report_reasons, "report_reasons")
make_setting(p_("Forum", "Reports visibility"), [p_("Forum", "Disabled"), p_("Forum", "Show only to report author"), p_("Forum", "Show all accepted reports"), p_("Forum", "Show all reports")], "show_postreports")
make_setting(p_("Forum", "Maximum duration of audio posts in seconds; 0 means no limit"), :number, "audiolimit")
end
      def main
        make_window
        load_general
        load_featured_threads
        load_regulations
                load_permissions
                @form.focus
        loop do
          loop_update
          @form.update
          show_category(@form.fields[0].index) if @category!=@form.fields[0].index
          if @form.fields[-3].pressed?
            apply_settings
            speak(_("Saved"))
          end
                    if @form.fields[-2].pressed? or (key_pressed?(:key_enter) and !@form.fields[@form.index].is_a?(Button) and !(@form.fields[@form.index].is_a?(EditBox) && (@form.fields[@form.index].flags&EditBox::Flags::MultiLine)>0))
            apply_settings
            alert(_("Saved"))
            if @scene==nil
            $scene=Scene_Main.new
          else
            $scene=@scene
            end
          end
          if key_pressed?(:key_escape) or @form.fields[-1].pressed?
            if @scene==nil
            $scene=Scene_Main.new
          else
            $scene=@scene
            end
          end
          break if $scene!=self
        end
      end
    end
    
    class Struct_Forum_Report
      attr_accessor :id, :user, :thread, :post, :postvalue, :content, :creationtime, :solved, :status, :reason, :solutiontime, :moderator, :suggestion, :suggestion_flags, :suggestion_range, :suggestion_used
      def initialize
        @id, @user, @thread, @post, @postvalue, @content, @creationtime, @solved, @status, @reason, @solutiontime, @moderator = 0, "", 0, 0, "", "", Time.now, false, 0, "", nil, ""
        @suggestion, @suggestion_flags, @suggestion_range, @suggestion_used = nil, {}, nil, false
      end
      end
      
      class Struct_Forum_LogEntry
        attr_accessor :id, :user, :action, :time, :group1, :forum1, :thread1, :post1, :group2, :forum2, :thread2, :post2, :oldcontent, :newcontent
        def initialize
          @id=0
          @user=""
          @action=""
          @time=0
          @group1=0
          @forum1=""
          @thread1=0
          @post1=0
          @group2=0
          @forum2=""
          @thread2=0
          @post2=0
          @oldcontent=""
          @newcontent=""
          end
        end
