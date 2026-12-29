# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

class Scene_Messages
  MEDIA_FIELD = 3
  REPLY_FIELD = 4
  SEND_FIELD = 5
  COMPOSE_FIELD = 6

  module GroupCallList
    attr_reader :group_call

    def track_group_call(group_id, row_keys, focus_call:)
      @call_group = group_id if group_id.to_s.start_with?("[")
      @row_keys = row_keys
      refresh_group_call
      self.index = 0 if focus_call && @group_call
      self
    end

    def call_row?
      @group_call && index.zero?
    end

    def data_offset
      @group_call ? 1 : 0
    end

    def data_index
      index - data_offset
    end

    def selected_record(records)
      records[data_index] if data_index >= 0
    end

    def refresh_group_call
      return unless @call_group
      revision = EltenLink::GroupCalls.revision
      return if @call_revision == revision
      @call_revision = revision
      call = EltenLink::GroupCalls.active(@call_group)
      return if @group_call == call

      selected_call = @group_call["call_id"] if call_row?
      if call
        people = call["participants"].to_a.join(", ")
        label = if people.empty?
          p_("Messages", "Voice call in progress")
        else
          p_("Messages", "Voice call in progress. Participants: %{users}") % {users: people}
        end
        if @group_call
          replace_option(0, label)
        else
          update_options([label] + options, keys: [:group_call] + @row_keys)
        end
      else
        update_options(options.drop(1), keys: @row_keys)
      end
      @group_call = call
      selected_call && selected_call != call&.[]("call_id")
    end

    def prepend_messages(labels, ids)
      @row_keys = ids + @row_keys
      keys = @group_call ? [:group_call] + @row_keys : @row_keys
      update_options(options.dup.insert(data_offset, *labels), keys: keys)
    end
  end

  def add_group_call_action(menu, group_id)
    return unless group_id.to_s.start_with?("[")

    call_id = EltenLink::GroupCalls.active(group_id)&.[]("call_id")
    label = if !call_id
      p_("Messages", "Start a voice call")
    elsif message_group_call_connected?(group_id, call_id)
      p_("Messages", "Return to the voice call")
    else
      p_("Messages", "Join the voice call")
    end
    menu.option(label) { message_group_call(group_id, call_id) }
  end

  def self.draft_key(recipient, subject)
    parts = [recipient.to_s.downcase, subject == nil ? nil : subject.to_s.sub("RE: ", "")]
    Digest::SHA256.hexdigest(JSON.generate(parts))
  end

  def self.message_send_error(error, fallback: nil)
    if EltenLink::Messages::Submission.unconfirmed?(error)
      return p_("Messages", "Elten could not confirm delivery. Check the conversation.")
    end
    case error.code.to_s
    when "users.not_found", "messages.receiver_not_found"
      p_("Messages", "The recipient cannot be found.")
    when /forbidden|permission/
      _("You do not have permission to do this")
    else
      fallback || error.message
    end
  end

    def utf8(value)
      str=value.to_s.dup
      str.force_encoding(Encoding::UTF_8) if str.encoding!=Encoding::UTF_8
      str.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
    end

    def initialize(wn=2000, user: nil, subject: nil, close_to_main: false, search: nil, origin: nil)
      $notifications_callback = Proc.new {|notif|
if notif['cat']==1
  play_sound(notif['sound']) if notif['sound']!=nil
else
  speak(notif['alert'], stop: false, break_sequence: false) if notif['alert']!=nil
  play_sound(notif['sound']) if notif['sound']!=nil
  end
      }
      @search_filters = search
      @search_origin = origin
      @close_to_main = close_to_main
          if user != nil
      @wn = { user: user.to_s, subject: subject }
    elsif wn==true or wn==false or wn.is_a?(Integer) or wn.is_a?(String)
      @wn=wn
    elsif wn.is_a?(Array)
            import(wn)
      @resume_view=true
      end
    end
  def main()
    unless Session.logged?
      alert(_("This section is unavailable for guests"))
      $scene=Scene_Main.new
      return
      end
   EltenLink::GroupCalls.refresh(elten_link)
   if !@resume_view
    if @search_filters
      @cat = 2
      return $scene = @search_origin unless load_messages("", nil, "search")
    elsif @wn!=true && !@wn.is_a?(String) && !@wn.is_a?(Hash)
    @cat=0
    load_users
  elsif @wn==true
    @cat=1
    load_conversations("","new")
  elsif @wn.is_a?(String)
    if !@wn.include?(":")
    @cat=1
    load_conversations(@wn)
    else
    @cat=2
    a=@wn[0...@wn.index(":")]
b=@wn[@wn.index(":")+1..-1]    
b=nil if b==""
    load_messages(a, b)
    end
  elsif @wn.is_a?(Hash)
    @cat=2
    load_messages(@wn[:user] || @wn["user"], @wn.key?(:subject) ? @wn[:subject] : @wn["subject"])
  end
else
case @cat
when 0
  @sel_users.focus
  when 1
    @sel_conversations.focus
    when 2
      bind_message_draft unless @resume_view == :search
      @form_messages.focus
      load_messages(@messages_user, @messages_subject, @messages_sp, @messages_limit, true) unless @resume_view == :search
end
  @resume_view=false
  end
   loop do
     loop_update
     break if $scene!=self
     case @cat
     when 0
       update_users
       when 1
         update_conversations
         when 2
           update_messages
     end
        end
   loop_update
 end
def notifications_return_scene
  return Scene_Main.new if @close_to_main
  @wn == true ? Scene_Notifications.new : Scene_Main.new
end

  def open_composer(receiver, subject="", text="", draft_subjectless: false)
    @resume_view = true
    $scene = Scene_Messages_New.new(receiver, subject, text, self, draft_subjectless: draft_subjectless)
  end

def export
  return [@wn,@cat,@users,@sel_users,@conversations,@conversations_user,@conversations_sp,@sel_conversations,@messages,@messages_subject,@messages_user,@messages_sp,@messages_limit,@sel_messages,@form_messages,@users_limit,@conversations_limit,@lastsearch,@search_filters,@search_origin,@messages_more]
end
def import(arr)
    @wn,@cat,@users,@sel_users,@conversations,@conversations_user,@conversations_sp,@sel_conversations,@messages,@messages_subject,@messages_user,@messages_sp,@messages_limit,@sel_messages,@form_messages,@users_limit,@conversations_limit,@lastsearch,@search_filters,@search_origin,@messages_more=arr
    @search_filters ||= { "query" => @lastsearch.to_s } if @messages_sp == "search"
  end
  def unread_message_status
    ListBox.item_status("listbox_itemnew", p_("Messages", "New")+":", p_("Messages", "New"))
  end
  def attachment_message_command
    EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemattachment", " ("+p_("EAPI_Speech", "Attachment")+") ", "⣏⣹", immediate: true)
  end
  def audio_message?(message)
    message != nil && message.audio_url.to_s != ""
  end
  def audio_message_status
    ListBox.item_status("file_audio", p_("Messages", "Audio message")+":", p_("Messages", "Audio message"))
  end
  def message_list_content(message)
    return EltenLink.legacy_line_to_text(utf8(message.text)) unless audio_message?(message)
    transcription = message.transcription.to_s.strip
    return transcription if Configuration.autoplay == :without_transcription && transcription != ""
    ""
  end
  def message_list_audio_url(message)
    return "" unless audio_message?(message)
    message.audio_url.to_s
  end
  def message_list_audio_autoplay?(message)
    return false unless audio_message?(message)
    return true if Configuration.autoplay == :always
    Configuration.autoplay == :without_transcription && message.transcription.to_s.strip == ""
  end
  def forwarded_message_label(message)
    source=message.forwardedfrom.to_s
    return "" if source.empty?
    source=name_conversation(source) if source.start_with?("[")
    p_("Messages", "Forwarded from %{user}")%{:user=>source}
  end
  def message_display_text(message, date)
    [forwarded_message_label(message), message.text, message.transcription, date].map(&:to_s).reject { |part| part.strip == "" }.join("\r\n")
  end
  def unread_search_result?(message)
    message.mread == 0 && (message.receiver == Session.name || message.sender != Session.name)
  end

  def message_item_statuses(message)
    states=[]
    unread = @search_filters ? unread_search_result?(message) : message.mread == 0
    states << unread_message_status if unread
    states << audio_message_status if audio_message?(message)
    states
  end
  def name_conversation(conv)
    EltenLink::Messages.conversation_name(elten_link, conv)
  rescue EltenLink::Error
    conv
    end
  def forward_message(message)
    recipients=EltenLink::Messages.users(elten_link, limit: 100).users
    recipients+=EltenLink::Messages.groups(elten_link)
    recipients=recipients.select{|recipient|recipient.is_user || recipient.user.to_s.start_with?("[")}.uniq{|recipient|recipient.user.to_s.downcase}
    labels=recipients.map do |recipient|
      name=recipient.name.to_s
      name=recipient.user.to_s if name.empty?
      name
    end
    other_index=labels.size
    labels << p_("Messages", "Other user")
    index=selector(labels, header: p_("Messages", "Forward message to"), cancel_index: -1)
    return if index<0
    recipient=recipients[index]&.user.to_s
    if index==other_index
      recipient=input_text(p_("Messages", "Recipient"), flags: 0, text: "", escapable: true)
      return if recipient==nil || recipient.strip.empty?
      recipient=recipient.strip.sub(/@elten\.me\z/i, "")
    end
    EltenLink::Messages.forward(elten_link, message.id, to: recipient)
    alert(p_("Messages", "The message has been forwarded"))
  rescue EltenLink::Error => e
    Log.warning("Forward message failed: #{e.message}")
    alert(_("Error"))
  ensure
    @form_messages.focus if @form_messages!=nil
  end
  def restored_list_index(previous, list, items)
    return 0 if list.nil? || previous.nil? || previous.empty? || items.empty?

    row = list.respond_to?(:data_index) ? list.data_index : list.index
    old_index = row.clamp(0, previous.size - 1)
    selected = yield(previous[old_index])
    index = items.index { |item| yield(item) == selected } || old_index
    index += 1 if row == previous.size # The user selected "Show older".
    [index, items.size - 1].min
  end

  def load_users(limit=@users_limit||20, announce_header: true)
   previous = @users
   @users_limit=limit
    begin
      result=EltenLink::Messages.users(elten_link, limit: @users_limit)
    rescue EltenLink::Error => error
      report_message_load_error(error, :participants)
      return $scene=Scene_Main.new
      end
@users=result.users
@users_more=result.more
    selt=[]
    states=[]
    ind = restored_list_index(previous, @sel_users, @users, &:user)
    for u in @users
      user=utf8(u.name)
      user=u.user if u.name=="" || u.name==nil
                  selt.push(user+":\r\n"+p_("Messages", "Last message")+": "+utf8(u.lastuser)+": "+utf8(u.lastsubject)+".\r\n"+format_date(u.lastdate)+"\r\n")
      states[selt.size-1]=[unread_message_status] if u.read==0 and u.lastuser!=Session.name
    end
selt.push(p_("Messages", "Show older")) if @users_more
    @sel_users=ListBox.new(selt, header: p_("Messages", "Messages"), index: ind, quiet: true)
    states.each_with_index{|st,i|@sel_users.set_item_states(i, st) if st!=nil}
    @sel_users.bind_context{|menu|context_users(menu)}
    @sel_users.focus(announce_header: announce_header)
end
def update_users
    @sel_users.update
  if key_pressed?(:key_enter) or key_pressed?(:key_right)
    if @sel_users.index<@users.size
    if !LocalConfig['MessagesDefaultToAllMessages', type: :bool]
      load_conversations(@users[@sel_users.index].user, announce_header: false)
    @cat=1
  else
    load_messages(@users[@sel_users.index].user, nil, announce_header: false)
    @cat=2
    end
  elsif @users_more
    ad=20
                        ad=100 if key_held?(0x10)
    load_users((@users_limit || @users.size) + ad, announce_header: false)
    end
  end
  $scene=Scene_Main.new if key_pressed?(:key_escape)
end
def context_users(menu)
  if @users.size >0 and @sel_users.index<@users.size
message_user_option(menu, @users[@sel_users.index].user) if @users[@sel_users.index].is_user
menu.option(p_("Messages", "Reply"), nil, "o") {
  open_composer(@users[@sel_users.index].user, draft_subjectless: LocalConfig["MessagesDefaultToAllMessages", type: :bool])
}
if !LocalConfig['MessagesDefaultToAllMessages', type: :bool]
menu.option(p_("Messages", "Show all messages"), nil, :shift_enter) {
  load_messages(@users[@sel_users.index].user, nil, announce_header: false)
  @cat=2
}
else
 menu.option(p_("Messages", "Show subjects"), nil, :shift_enter) {
  load_conversations(@users[@sel_users.index].user, announce_header: false)
  @cat=1
} 
  end
  menu.option(p_("Messages", "Mark all messages in this conversation as read"), nil, "w") {
  begin
    EltenLink::Messages.mark_all_read(elten_link, user: @users[@sel_users.index].user)
  rescue EltenLink::Error
    @sel_users.focus
    alert(_("Error"))
  else
    alert(p_("Messages", "All messages in this conversation have been marked as read."))
speech_wait
if @wn == true
  $scene = notifications_return_scene
else
  main
end
  end
}
menu.submenu(p_("Messages", "Add conversation to quick actions")) {|m|
m.option(p_("Messages", "Add list of conversations to quick actions"), nil, "q") {
if QuickActions.create(Scene_Messages, p_("Messages", "Conversations with %{user}")%{:user=>@users[@sel_users.index].user}, [@users[@sel_users.index].user])
alert(p_("Messages", "Conversations added to quick actions"))
else
alert(_("Error"))
end
}
m.option(p_("Messages", "Add all messages in this conversation to quick actions"), nil, "Q") {
if QuickActions.create(Scene_Messages, p_("Messages", "Messages with %{user}")%{:user=>@users[@sel_users.index].user}, [@users[@sel_users.index].user+":"])
alert(p_("Messages", "Conversation added to quick actions"))
else
alert(_("Error"))
end
}
}
if @users[@sel_users.index].muted==false
  menu.submenu(p_("Messages", "Mute this conversation")) {|m|
  ms=[[p_("Messages", "Mute for a quarter"), 900], [p_("Messages", "Mute for an hour"), 3600], [p_("Messages", "Mute for a day"), 86400], [p_("Messages", "Mute for a week"), 86400*7], [p_("Messages", "Mute until manually unmuted"), 0]]
  for mt in ms
    m.option(mt[0], mt[1]) {|t|
    mute_conversation(@users[@sel_users.index], t)
    }
    end
  }
else
  menu.option(p_("Messages", "Unmute this conversation")) {
  mute_conversation(@users[@sel_users.index], false)
  }
  end
if @users[@sel_users.index].user[0..0]=="["
  add_group_call_action(menu, @users[@sel_users.index].user)
  menu.option(p_("Messages", "Edit conversation"), nil, "e") {
  edit_conversation(@users[@sel_users.index])
  }
menu.option(p_("Messages", "Leave")) {
    confirm(p_("Messages", "Are you sure you want to leave this group?")) {
    begin
      EltenLink::Messages.leave_group(elten_link, @users[@sel_users.index].user)
    rescue EltenLink::Error
      alert(_("Error"))
    end
    }
    load_users
}
else
  menu.option(p_("Messages", "Delete conversations"), nil, :del) {
  deleteuser(@users[@sel_users.index])
}
end
end
s=p_("Messages", "Set all messages as the default view")
s=p_("Messages", "Set subjects as the default view") if LocalConfig['MessagesDefaultToAllMessages', type: :bool]
menu.option(s) {
LocalConfig['MessagesDefaultToAllMessages'] = !LocalConfig['MessagesDefaultToAllMessages', type: :bool]
alert(_("Saved"))
}
menu.option(p_("Messages", "Create new conversation"), nil, "t") {
    edit_conversation
}
menu.option(p_("Messages", "Send a new message"), nil, "n") {
open_composer("", draft_subjectless: LocalConfig["MessagesDefaultToAllMessages", type: :bool])
}
menu.option(p_("Messages", "Mark all messages as read"), nil, "W") {
confirm(p_("messages", "Are you sure you want to mark all messages in all conversations as read?")) {
  begin
    EltenLink::Messages.mark_all_read(elten_link)
  rescue EltenLink::Error
    alert(_("Error"))
    @sel_users.focus
    next
    end
    alert(p_("Messages", "All messages have been marked as read."))
speech_wait
if @wn == true
  $scene = notifications_return_scene
else
  main
end
}
}
menu.option(p_("Messages", "Search"), nil, "f") {
  open_message_search(@sel_users, @users[@sel_users.index]&.user)
}
menu.option(p_("Messages", "Show flagged messages"), nil, "g") {
load_messages("","","flagged")
@cat=2
}
menu.option(_("Refresh"), nil, "r") {
load_users
}
end
  def edit_conversation(conversation=nil)
    return create_conversation unless conversation

    group_id = conversation.user
    selected = nil
    loop do
      begin
        details = EltenLink::Messages.group_details(elten_link, group_id)
      rescue EltenLink::Error => error
        group_error(error)
        break
      end
      action, selected = group_member_action(details, selected)
      break unless action

      begin
        case action
        when :invite
          invited = group_invitations(group_id, details["users"])
          next unless invited
          selected = invited.first
        when :rename
          current = name_conversation(group_id)
          name = input_text(p_("Messages", "Conversation name"), text: current, escapable: true)
          next if name.to_s.empty? || name == current
          EltenLink::Messages.save_group(elten_link, group_id: group_id, name: name)
        when :settings
          changes = group_settings(details["settings"])
          next if changes.empty?
          EltenLink::Messages.update_group_settings(elten_link, group_id, changes)
        when :grant, :revoke
          EltenLink::Messages.set_group_administrator(elten_link, group_id, selected, action == :grant)
        when :remove
          next unless confirm(p_("Messages", "Remove %{user} from this conversation?") % {user: selected})
          EltenLink::Messages.remove_group_member(elten_link, group_id, selected)
        end
        alert(_("Saved"))
      rescue EltenLink::Error => error
        group_error(error)
        break if error.code == "message_groups.not_member"
      end
    end
    load_users
  end

  def message_user_option(menu, user)
    menu.useroption(user) do |actions|
      actions << user_menu_action(p_("Messages", "Last activity"), close_all: false) do
        show_message_user_activity(user)
      end
    end
  end

  def show_message_user_activity(user)
    client = elten_link
    online, last_seen = Tasks.run(title: p_("Messages", "Loading last activity")) do
      online = EltenLink::Users.status_info(client, user).online
      last_seen = EltenLink::Users.info(client, user).last_seen unless online
      [online, last_seen]
    end
    alert(message_activity_label(online, last_seen) || p_("Messages", "Last activity is unavailable"))
  rescue Tasks::Cancelled
    nil
  rescue EltenLink::Error => error
    Log.warning("Message user activity lookup failed: #{error.message}")
    alert(_("Error"))
  end

  def message_activity_label(online, last_seen, now = Time.now)
    return p_("EAPI_Speech", "Online") if online
    return nil unless last_seen.is_a?(Time)
    last_seen = last_seen.getlocal
    age = now - last_seen
    if age >= 0 && age < 60
      p_("Messages", "Just now")
    elsif age >= 60 && age < 3600
      minutes = (age / 60).to_i
      np_("Messages", "%{count} minute ago", "%{count} minutes ago", minutes) % {count: minutes}
    elsif last_seen.to_date == now.to_date && age >= 3600
      hours = (age / 3600).to_i
      np_("Messages", "%{count} hour ago", "%{count} hours ago", hours) % {count: hours}
    elsif last_seen.to_date == now.to_date - 1
      p_("Messages", "Yesterday at %{time}") % {time: last_seen.strftime("%H:%M")}
    else
      format_date(last_seen, false, false)
    end
  end

  def group_member_action(details, selected)
    users = details["users"].polsort
    admins = details["admins"].to_h { |user| [user.downcase, true] }
    administrator = admins[Session.name.downcase]
    labels = users.map do |user|
      label = admins[user.downcase] ? p_("Messages", "%{user}, administrator") % {user: user} : user
      activity = details.fetch("activity", {})[user.downcase]
      status = activity && message_activity_label(activity["online"], activity["last_seen"])
      status ? p_("Messages", "%{user}, %{activity}") % {user: label, activity: status} : label
    end
    members = ListBox.new(labels, header: p_("Messages", "Conversation members"), index: users.index(selected) || 0, quiet: true)
    settings = Button.new(p_("Messages", "Group settings")) if administrator
    close = Button.new(_("Close"))
    form = Form.new([members, settings, close].compact, quiet: true)
    form.cancel_button = close
    action = nil
    choose = lambda do |value|
      action = value
      form.resume
    end
    close.on(:press) { form.resume }
    settings.on(:press) { choose.call(:settings) } if settings
    members.bind_context do |menu|
      member = users[members.index]
      message_user_option(menu, member) if member
      if administrator || details["settings"]["members_can_invite"]
        menu.option(p_("Messages", "Add user"), nil, "n") { choose.call(:invite) }
      end
      if administrator || details["settings"]["members_can_rename"]
        menu.option(p_("Messages", "Rename conversation")) { choose.call(:rename) }
      end
      next unless administrator && member && !member.casecmp?(Session.name)
      if admins[member.downcase]
        menu.option(p_("Messages", "Revoke administrator privileges")) { choose.call(:revoke) }
      else
        menu.option(p_("Messages", "Grant administrator privileges")) { choose.call(:grant) }
      end
      menu.option(p_("Messages", "Remove from conversation"), nil, :del) { choose.call(:remove) }
    end
    form.wait
    [action, users[members.index]]
  end

  def group_settings(settings)
    invite = CheckBox.new(p_("Messages", "Members can invite people"), checked: settings["members_can_invite"])
    rename = CheckBox.new(p_("Messages", "Members can change the conversation name"), checked: settings["members_can_rename"])
    save = Button.new(_("Save"))
    cancel = Button.new(_("Cancel"))
    form = Form.new([invite, rename, save, cancel], quiet: true)
    form.accept_button = save
    form.cancel_button = cancel
    changes = {}
    cancel.on(:press) { form.resume }
    save.on(:press) do
      changes["members_can_invite"] = invite.checked if invite.checked != settings["members_can_invite"]
      changes["members_can_rename"] = rename.checked if rename.checked != settings["members_can_rename"]
      form.resume
    end
    form.wait
    changes
  end

  def group_error(error)
    message = case error.code
              when "message_groups.cannot_add"
                p_("Messages", "One or more users cannot be added to this group conversation.")
              when "message_groups.admin_required", "message_groups.invite_forbidden", "message_groups.rename_forbidden"
                p_("Messages", "Your permissions in this conversation have changed.")
              when "message_groups.member_not_found"
                p_("Messages", "This user is no longer a member of this conversation.")
              when "message_groups.not_member"
                p_("Messages", "You are no longer a member of this conversation.")
              else
                _("Error")
              end
    alert(message)
  end

  def create_conversation
    return @sel_users.focus unless group_invitations
    alert(p_("Messages", "Conversation has been created"))
    speech_wait
    load_users
  end

  def group_invitations(group_id=nil, current_members=[Session.name])
    users = group_id ? [] : [Session.name]
    add_user = lambda do
      user = input_user(p_("Messages", "User to add"))
      users << user if user && (current_members + users).none? { |member| member.casecmp?(user) }
    end
    if group_id
      add_user.call
      return if users.empty?
    end
    name = EditBox.new(p_("Messages", "Conversation name"), quiet: true) unless group_id
    header = group_id ? p_("Messages", "People to invite") : p_("Messages", "Conversation members")
    members = ListBox.new(users, header: header, quiet: true)
    save = Button.new(group_id ? _("Save") : p_("Messages", "Create"))
    cancel = Button.new(_("Cancel"))
    form = Form.new([name, members, save, cancel].compact)
    members.bind_context do |menu|
      menu.option(p_("Messages", "Add user"), nil, "n") do
        add_user.call
        members.options = users
        form.focus
      end
      if users[members.index] && (group_id || members.index > 0)
        menu.option(p_("Messages", "Remove from invitation list"), nil, :del) do
          users.delete_at(members.index)
          members.options = users
          members.index = members.index.clamp(0, [users.size - 1, 0].max)
          members.say_option
        end
      end
    end
    loop do
      ready = group_id ? !users.empty? : users.size > 1 && !name.text.empty?
      ready ? form.show(save) : form.hide(save)
      loop_update
      form.update
      return if cancel.pressed? || key_pressed?(:key_escape)
      next unless save.pressed?
      begin
        if group_id
          EltenLink::Messages.save_group(elten_link, group_id: group_id, addusers: users)
        else
          EltenLink::Messages.save_group(elten_link, name: name.text, users: users)
        end
      rescue EltenLink::Error => error
        raise if group_id && error.code != "message_groups.cannot_add"
        form.index = members
        group_error(error)
        next
      end
      return users
    end
  end

  def mute_conversation(u, time=false)
    begin
      if time.is_a?(Integer)
        EltenLink::Messages.mute_group(elten_link, u.user, seconds: time)
      else
        EltenLink::Messages.unmute_group(elten_link, u.user)
      end
    rescue EltenLink::Error
      alert(_("Error"))
    else
      if !time.is_a?(Integer)
        u.muted=false
      else
        u.muted=true
        end
      alert(_("Saved"))
      end
    end
  def deleteuser(u)
                         return if u.user[0..0]=="["
  confirm(p_("Messages", "Are you sure you want to delete all messages exchanged with %{user}?")%{:user=>u.user}) do
    begin
      EltenLink::Messages.delete_user(elten_link, u.user)
    rescue EltenLink::Error
      alert(_("Error"))
            return
    end
    alert(p_("Messages", "All conversations with the user have been deleted."))
                        @sel_users.disable_item(@sel_users.index)
                        @sel_users.focus
      end
    end
  def load_conversations(user,sp=nil,limit=@conversations_limit||20, announce_header: true)
    participant = sp.nil? ? user : nil
    previous = @conversations if @conversations_user == participant && @conversations_sp == sp
    @conversations_user = participant
    @conversations_sp = sp
    @conversations_limit = limit
    begin
      result = if sp.nil?
        EltenLink::Messages.conversations(elten_link, user: user, limit: @conversations_limit)
      else
        EltenLink::Messages.special_conversations(elten_link, sp)
      end
    rescue EltenLink::Error => error
      report_message_load_error(error, :conversations)
      return $scene=notifications_return_scene
    end
if result.conversations.empty? and sp=='new'
  alert(p_("Messages", "There are no new messages"))
  return $scene=notifications_return_scene
  end
      @conversations_more=result.more
@conversation_name=utf8(result.name)
@conversations=result.conversations
        selt=[]
        states=[]
    ind = restored_list_index(previous, @sel_conversations, @conversations) do |conversation|
      sp == "new" ? [conversation.lastuser, conversation.subject] : conversation.subject
    end
    for c in @conversations
      lu=utf8(c.lastuser)
      lu=@conversation_name if @conversation_name!="" && @conversation_name!=nil && lu[0..0]=="["
      lu=name_conversation(lu) if lu[0..0]=="["
      subject=utf8(c.subject)
      selt.push(((subject!="")?(subject):p_("Messages", "No subject"))+":\r\n"+((sp==nil)?p_("Messages", "Last message"):p_("Messages", "From"))+": "+utf8(lu)+".\r\n"+format_date(c.lastdate)+"\r\n")
      states[selt.size-1]=[unread_message_status] if c.read==0 and c.lastuser!=Session.name
    end
    selt.push(p_("Messages", "Show older")) if @conversations_more
    name = @conversation_name.empty? ? user : @conversation_name
    header = sp.nil? ? p_("Messages", "Conversations with %{user}") % {user: name} : ""
    keys = (0...selt.size).to_a
    focus_call = previous.nil? || @sel_conversations&.call_row?
    @sel_conversations = ListBox.new(selt, header: header, index: ind, keys: keys)
    @sel_conversations.extend(GroupCallList).track_group_call(participant, keys, focus_call: focus_call)
    states.each_with_index{|st,i|@sel_conversations.set_item_states(i + @sel_conversations.data_offset, st) if st!=nil}
    @sel_conversations.bind_context{|menu|context_conversations(menu)}
    @sel_conversations.focus(announce_header: announce_header)
  end
  def update_conversations
    selected_call_ended = @sel_conversations.refresh_group_call
    @sel_conversations.update
    if !selected_call_ended && (key_pressed?(:key_enter) || key_pressed?(:key_right))
      if @sel_conversations.call_row?
        message_group_call(@conversations_user, @sel_conversations.group_call["call_id"])
      elsif (conversation = @sel_conversations.selected_record(@conversations))
        load_messages(@conversations_user || conversation.lastuser, conversation.subject, @conversations_sp, announce_header: false)
        @cat = 2
      elsif @conversations_more
        load_conversations(@conversations_user, @conversations_sp, (@conversations_limit || @conversations.size) + 20, announce_header: false)
      end
    end
    if key_pressed?(:key_escape) or key_pressed?(:key_left)
      return $scene=Scene_Main.new if @wn.is_a?(String) || @wn.is_a?(Hash) || @close_to_main
      if @conversations_sp!="new"
      load_users(announce_header: false)
      loop_update
      @cat=0
      @sel_conversations=nil
    else
      return $scene=notifications_return_scene
    end
    end
    end
def context_conversations(menu)
  conversation = @sel_conversations.selected_record(@conversations)
  if conversation
menu.option(p_("Messages", "Reply in thread"), nil, "o") {
  open_composer(@conversations_user || conversation.lastuser, "RE: " + conversation.subject)
}
menu.option(p_("Messages", "Delete conversation"), nil, :del) {
  deleteconversation(conversation)
}
end
if @conversations_sp!="new"
menu.option(p_("Messages", "Send a new message in this conversation"), nil, "n") {
open_composer(@conversations_user)
}
end
  participant = @users&.find { |user| user.user == @conversations_user && user.is_user }
  message_user_option(menu, participant.user) if participant
  add_group_call_action(menu, @conversations_user)
  menu.option(p_("Messages", "Search"), nil, "f") {
    open_message_search(@sel_conversations, @conversations_user || conversation&.lastuser, conversation&.subject,
      initial: @conversations_user ? :participant : :all)
  }
menu.option(_("Refresh"), nil, "r") {
load_conversations(@conversations_user, @conversations_sp)
}
end
def deleteconversation(c)
  return if @conversations_user==nil
                         return if @conversations_user[0..0]=="["
  confirm(p_("Messages", "Are you sure you want to delete the conversation %{conversationname} with %{user}?")%{:conversationname=>c.subject, :user=>@conversations_user}) do
    begin
      EltenLink::Messages.delete_conversation(elten_link, user: @conversations_user, subject: c.subject)
    rescue EltenLink::Error
      alert(_("Error"))
            return
    end
    alert(p_("Messages", "The conversation has been deleted."))
                        @sel_conversations.disable_item(@sel_conversations.index)
                        @sel_conversations.focus
      end
    end
  def open_message_search(control, participant=nil, subject=nil, initial: :all)
    scopes = { all: p_("Messages", "All messages") }
    if participant && !participant.empty?
      name = participant.start_with?("[") ? name_conversation(participant) : participant
      scopes[:participant] = p_("Messages", "Conversation with %{user}") % {user: name}
      unless subject.nil?
        title = subject.empty? ? p_("Messages", "No subject") : subject
        scopes[:topic] = p_("Messages", "Subject: %{subject}") % {subject: title}
      end
    end
    scopes[:other] = p_("Messages", "Other user")
    query = EditBox.new(p_("Forum", "Search query"), text: @lastsearch.to_s, max_length: 512)
    scope = ListBox.new(scopes.values, header: p_("Messages", "Search scope"), index: scopes.keys.index(initial) || 0)
    other = EditBox.new(p_("Messages", "Username or email address"), max_length: 64)
    fields = ListBox.new([p_("Messages", "Subject"), p_("Forum", "Content")], header: p_("Forum", "Search in"), flags: ListBox::Flags::MultiSelection)
    fields.selected[0] = scopes.keys[scope.index] != :topic
    fields.selected[1] = true
    direction = ListBox.new([_("All"), p_("Messages", "Sent"), p_("Messages", "Received")], header: p_("Messages", "Direction"))
    kind = ListBox.new([_("All"), p_("Messages", "Text messages"), p_("Messages", "Audio messages")], header: p_("Messages", "Message type"))
    channel = ListBox.new([_("All"), p_("Messages", "Internal messages"), p_("Messages", "Email messages")], header: p_("Messages", "Channel"))
    search = Button.new(p_("Messages", "Search"))
    cancel = Button.new(_("Cancel"))
    form = Form.new([query, scope, other, fields, direction, kind, channel, search, cancel], index: 0, quiet: true)
    form.accept_button = search
    form.cancel_button = cancel
    update_scope = proc {
      selected = scopes.keys[scope.index]
      selected == :other ? form.show(other) : form.hide(other)
      group = [:participant, :topic].include?(selected) && participant.start_with?("[")
      group ? form.hide(channel) : form.show(channel)
    }
    update_scope.call
    scope.on(:move, &update_scope)
    cancel.on(:press) { form.resume }
    filters = nil
    search.on(:press) {
      selected = scopes.keys[scope.index]
      user = case selected
             when :other then other.text.strip
             when :participant, :topic then participant
             end
      if selected == :other && user.empty?
        form.index = other
        alert(p_("Messages", "Enter a username or email address"))
        next
      end
      places = fields.multiselections
      if places.empty?
        form.index = fields
        alert(p_("Forum", "Select at least one place to search"))
        next
      end
      phrase = query.text.strip
      source = user.to_s.start_with?("[") ? "all" : %w[all internal email][channel.index]
      if phrase.empty? && user.nil? && direction.index.zero? && kind.index.zero? && source == "all"
        form.index = 0
        alert(p_("Messages", "Enter a phrase or select a filter"))
        next
      end
      filters = {
        "query" => phrase, "fields" => places.size == 2 ? "both" : %w[subject body][places.first],
        "direction" => %w[all sent received][direction.index], "kind" => %w[all text audio][kind.index], "channel" => source
      }
      filters["participant"] = user if user
      filters["subject"] = subject if selected == :topic
      form.resume
    }
    form.wait
    return control.focus unless filters
    @lastsearch = filters["query"]
    @resume_view = :search
    $scene = Scene_Messages.new(search: filters, origin: self)
  end

  def search_message_parties(message)
    if message.receiver.start_with?("[")
      group = message.group_name.to_s.empty? ? message.receiver : message.group_name
      p_("Messages", "From %{sender} to %{recipient}") % {sender: message.sender, recipient: group}
    elsif message.sender == Session.name
      p_("Messages", "To %{recipient}") % {recipient: message.receiver}
    else
      p_("Messages", "From %{sender}") % {sender: message.sender}
    end
  end

  def message_list_header(user, subject, sp)
    return p_("Messages", "Flagged messages") if sp == "flagged"
    return p_("Messages", "Found items") if sp == "search"

    p_("Messages", "Messages in conversation %{subject} with %{user}") % {subject: utf8(subject), user: user}
  end

  private def load_search_results(limit, older)
    before = @messages.last.id if older
    EltenLink::Messages.filtered_search(elten_link, @search_filters, before: before, limit: limit) do
      speak(_("Please wait..."))
    end
  rescue EltenLink::Error => error
    return if error.code == "cancelled"
    raise unless error.code == "invalid_json"

    alert(p_("Messages", "Could not search messages. The server returned an invalid response. Please try again later."))
    nil
  end

  def load_messages(user,subject,sp=nil,limit=@messages_limit||50,complete=false, announce_header: true, older: false)
    return true if complete && @search_filters
    if @cat == 2 && @form_messages && user == @messages_user && subject == @messages_subject && sp == @messages_sp
      previous = @messages
      previous_reply = @form_messages.fields[REPLY_FIELD]
    end
    messages_wn = $notification_msg_count || 0
    begin
      result = case sp
               when "flagged"
                 EltenLink::Messages.flagged_messages(elten_link)
               when "search"
                 load_search_results(limit, older) or return false
               else
                 EltenLink::Messages.messages(elten_link, user: user, subject: subject, limit: limit)
               end
    rescue EltenLink::Error => error
      report_message_load_error(error, :messages)
      $scene = Scene_Main.new unless sp == "search"
      return false
    end
    @messages_user, @messages_subject, @messages_sp = user, subject, sp
    @messages_limit = limit unless complete || older
    @messages_wn = messages_wn
    @messages_more = result.more unless complete
    @messages = [] unless complete || older
    known_ids = @messages.to_h { |message| [message.id, true] }
    new_messages = result.messages.uniq(&:id).reject { |message| known_ids[message.id] }
    @messages = older ? @messages + new_messages : new_messages + @messages
         selt=[]
         states=[]
         audio_urls=[]
         audio_autoplay=[]
         audio_completion_labels=[]
    (older ? @messages : new_messages).each do |m|
        m.date=Time.now if m.date==0
            sender=EltenAPI::SpeechSequence.new(@search_filters ? search_message_parties(m) : utf8(m.sender))
            sender << attachment_message_command if m.attachments.size>0
            selt.push(sender)
            states[selt.size-1]=message_item_statuses(m)
            audio_url=message_list_audio_url(m)
            audio_urls[selt.size-1]=audio_url
            autoplay_audio=message_list_audio_autoplay?(m)
            audio_autoplay[selt.size-1]=autoplay_audio
            audio_completion_labels[selt.size-1]=format_date(m.date) if autoplay_audio
            forwarded=forwarded_message_label(m)
            if autoplay_audio
              selt[-1]+=":\r\n"+utf8(m.subject) if @search_filters && !m.subject.to_s.empty?
              selt[-1]+=":\r\n"+forwarded if !forwarded.empty?
            else
              text=message_list_content(m)
              text=[forwarded, text].reject{|part|part.empty?}.join("\r\n")
              preview = text[0, 5000]
              preview << "... #{p_("Messages", "Open this message to read more")}" if preview.bytesize < text.bytesize
              subject_prefix = sp != nil && sp != "new" ? "#{utf8(m.subject)}:\r\n" : ""
              selt[-1] += ":\r\n#{subject_prefix}#{preview}\r\n#{format_date(m.date)}\r\n"
            end
    end
    selt.push(p_("Messages", "Show older")) if @messages_more and !complete
    if !complete
      name = utf8(result.name)
      head = message_list_header(name.empty? ? user : name, subject, sp)
      index = restored_list_index(previous, @sel_messages, @messages, &:id)
      keys = @messages.map(&:id)
      keys << :older if @messages_more
      focus_call = previous.nil? || @sel_messages&.call_row?
      @sel_messages = ListBox.new(selt, header: head, index: index, keys: keys)
      @sel_messages.extend(GroupCallList).track_group_call(user, keys, focus_call: focus_call)
    elsif new_messages.empty?
      return true
    else
      @sel_messages.prepend_messages(selt, new_messages.map(&:id))
    end
    offset = @sel_messages.data_offset
    states.each_with_index { |st, i| @sel_messages.set_item_states(i + offset, st) if st }
    audio_urls.each_with_index do |url, i|
      @sel_messages.set_item_audio(i + offset, url, autoplay: audio_autoplay[i] != false, completion_label: audio_completion_labels[i]) unless url.to_s.empty?
    end
    if complete
      play_sound("messages_update")
    else
      @sel_messages.bind_context { |menu| context_messages(menu) }
      if result.can_reply && !%w[flagged search].include?(sp)
        reply = previous_reply || EditBox.new(p_("Messages", "Your reply"), type: EditBox::Flags::MultiLine, quiet: true)
        compose = Button.new(p_("Messages", "Compose"))
      end
      @form_messages = Form.new([@sel_messages, nil, nil, nil, reply, nil, compose], index: 0, silent: true, quiet: true)
      update_message_media(@sel_messages.selected_record(@messages))
      bind_message_draft
      @form_messages.focus(announce_header: announce_header)
    end
    true
  end
  def bind_message_draft
    field = @form_messages.fields[REPLY_FIELD]
    return unless field.is_a?(EditBox)
    subjectless = @messages_subject == nil
    key = proc { |data| self.class.draft_key(data["recipient"], subjectless ? nil : data["subject"]) }
    draft = field.params[:draft] ||= Draft.new(key, config_key: "MessagesDrafts", collection: "message_drafts")
    data = draft.restore({ "text" => field.text, "recipient" => @messages_user, "subject" => @messages_subject })
    field.set_text(data["text"]) if field.text != data["text"]
    draft.bind(@form_messages, field, context: proc { @form_messages.fields[@form_messages.index] != @sel_messages }) { { "text" => field.text, "recipient" => @messages_user, "subject" => @messages_subject } }
  end

  def message_draft
    @form_messages.fields[REPLY_FIELD]&.params&.fetch(:draft, nil)
  end

  def update_message_media(message)
    form = @form_messages
    return if form.params[:media_message].equal?(message)

    form.params[:media_message] = message
    form.fields[MEDIA_FIELD] = message && MediaFinders.button(message.text) { form }
    if form.index == MEDIA_FIELD
      form.index = 0 unless form.fields[MEDIA_FIELD]
      form.focus
    end
  end

  def update_messages
    selected_call_ended = @sel_messages.refresh_group_call
    if !@search_filters && $notification_msg_count && @form_messages && ![REPLY_FIELD, SEND_FIELD].include?(@form_messages.index)
      if $notification_msg_count > @messages_wn
        load_messages(@messages_user, @messages_subject, @messages_sp, @messages_limit, true)
      else
        @messages_wn = $notification_msg_count
      end
    end
    @form_messages.update
    on_list = @form_messages.index == 0 && @form_messages.fields[0] == @sel_messages
    if key_pressed?(:key_escape) || (on_list && key_pressed?(:key_left))
      return hide_message if @form_messages.fields[0] != @sel_messages
      draft = message_draft
      return if draft && !draft.close
      return $scene = @search_origin if @search_origin
      return $scene=Scene_Main.new if @wn.is_a?(String) || @wn.is_a?(Hash) || @close_to_main

      if @messages_subject && !["flagged", "search"].include?(@messages_sp)
        load_conversations(@messages_user, @messages_sp, announce_header: !on_list)
        @cat = 1
        @sel_messages = nil
      else
        load_users(announce_header: !on_list)
        @cat = 0
      end
      loop_update
      return
    end
    message = @sel_messages.selected_record(@messages)
    update_message_media(message)
    if message && key_pressed?(:key_enter) && @form_messages.index == 1 && @form_messages.fields[1]
      process_attachment(message.attachments[@form_messages.fields[1].index])
    end
    if message && key_pressed?(:key_enter) && @form_messages.index == 2 && @form_messages.fields[2]
      pl = message.polls[@form_messages.fields[2].index]
        voted = false
        begin
          voted = EltenLink::Polls.voted?(elten_link, pl)
        rescue EltenLink::Error
          voted = false
        end
        selt = [p_("Polls", "Vote"), p_("Polls", "Show results"), p_("Polls", "Show report")]
        selt[0] = nil if voted || isbanned(Session.name)
        case menuselector(selt)
        when 0
          insert_scene(Scene_Polls_Answer.new(pl.to_i, Scene_Main.new))
        when 1
          insert_scene(Scene_Polls_Results.new(pl.to_i, Scene_Main.new))
          when 2
            insert_scene(Scene_Polls_Report.new(pl.to_i, Scene_Main.new))
        end
        loop_update
        @form_messages.focus
                        end
    open_item = on_list && !selected_call_ended && (key_pressed?(:key_enter) || key_pressed?(:key_right))
    if open_item && @sel_messages.call_row?
      message_group_call(@messages_user, @sel_messages.group_call["call_id"])
      return
    end
    if open_item && @sel_messages.data_index == @messages.size && @messages_more
      additional = key_held?(0x10) ? 500 : 50
      if @search_filters
        load_messages(@messages_user, @messages_subject, @messages_sp, additional, announce_header: false, older: true)
      else
        load_messages(@messages_user, @messages_subject, @messages_sp, @messages_limit + additional, announce_header: false)
      end
      return
    end
    if message
      if @message_display.nil? || @message_display[0] != message.id
        @message_display = [message.id, Time.now]
      elsif !@search_filters && Time.now - @message_display[1] > 3 && message.receiver == Session.name && message.mread == 0
        message.mread = 1
        @sel_messages.clear_item_state(@sel_messages.index, unread_message_status)
      end
    end

    if message && !message.attachments.empty?
      names = message_attachment_names(message)
      if @form_messages.fields[1].nil? || @form_messages.fields[1].options != names
        @form_messages.fields[1] = ListBox.new(names, header: p_("Messages", "Attachments"))
      end
    elsif @form_messages.fields[1]
      @form_messages.fields[1] = nil
      @form_messages.index = 0 if @form_messages.index == 1
    end
    if message && !message.polls.empty?
      if @form_messages.fields[2].nil? || @form_messages.fields[2].options != message.polls_names
        @form_messages.fields[2] = ListBox.new(message.polls_names, header: p_("Messages", "Polls"))
      end
    elsif @form_messages.fields[2]
      @form_messages.fields[2] = nil
      @form_messages.index = 0 if @form_messages.index == 2
    end

    deletemessage(message) if message && on_list && key_pressed?(0x2e)
    if message && open_item
      show_message(message)
      loop_update
      return if $scene != self
      @sel_messages.clear_item_state(@sel_messages.index, unread_message_status) if !@search_filters && message.receiver == Session.name
    end
    reply_field = @form_messages.fields[REPLY_FIELD]
    return unless reply_field

    has_reply = reply_field.text_len.positive?
    if has_reply && @form_messages.fields[SEND_FIELD].nil?
      @form_messages.fields[SEND_FIELD] = Button.new(p_("Messages", "Send"))
    elsif !has_reply && @form_messages.fields[SEND_FIELD]
      @form_messages.fields[SEND_FIELD] = nil
    end

    if has_reply && ((@form_messages.index == SEND_FIELD && (key_pressed?(:key_enter) || key_pressed?(:key_space))) ||
                     (@form_messages.index == REPLY_FIELD && key_pressed?(:key_enter) && key_held?(0x11)))
      text = reply_field.text
      submission = reply_field.params[:message_submission] ||= EltenLink::Messages::Submission.new
      begin
        EltenLink::Messages.send_text(elten_link, to: @messages_user, subject: ("RE: "+(@messages_subject||"")),
          text: text, submission: submission)
      rescue EltenLink::Error => error
        alert(self.class.message_send_error(error, fallback: p_("Messages", "Failed to send message")))
      else
        @form_messages.index = REPLY_FIELD
        reply_field.set_text("")
        message_draft.sent
        alert(p_("Messages", "The message has been sent"))
        load_messages(@messages_user, @messages_subject, @messages_sp, @messages_limit, true)
      end
    end
    if (key_pressed?(:key_enter) || key_pressed?(:key_space)) && @form_messages.index == COMPOSE_FIELD
      open_composer(@messages_user, "RE: " + (@messages_subject||"").sub("RE: ",""), reply_field)
    end
  end

  def context_messages(menu)
    return if @sel_messages==nil
    selected = @sel_messages.selected_record(@messages)
    message_user_option(menu, selected.sender) if selected && selected.sender_is_user
    unread_index=@messages.find_index{|message| @search_filters ? unread_search_result?(message) : (message.receiver==Session.name && message.mread==0) }
    if unread_index!=nil
      menu.option(p_("Messages", "Go to first unread message"), nil, "u") {
        @sel_messages.index=unread_index + @sel_messages.data_offset
        @form_messages.index=0
        @form_messages.focus
      }
    end
    group_message = selected && (@messages_user.start_with?("[") || selected.receiver.start_with?("["))
    if group_message
      menu.option(p_("Messages", "Show who has read this message"), nil, "i") { show_read_receipts(selected.id) }
    end
    if @search_filters && selected
      recipient = selected.receiver == Session.name ? selected.sender : selected.receiver
      menu.option(p_("Messages", "Reply"), nil, "o") {
        open_composer(recipient, "RE: " + selected.subject.sub("RE: ", ""))
      }
    elsif !@search_filters
      menu.option(p_("Messages", "Reply"), nil, "o") {
        open_composer(@messages_user,"RE: " + (@messages_subject||"").sub("RE: ",""),@form_messages.fields[REPLY_FIELD])
      }
    end
    if selected
menu.option(p_("Messages", "Reply to message sender"), nil, "O") {
  rec=selected.sender
  rec=selected.receiver if rec==Session.name
  open_composer(rec,"RE: " + selected.subject.sub("RE: ",""),"", draft_subjectless: @messages_subject == nil)
}
end
if selected && selected.receiver == Session.name
  s=p_("Messages", "Flag")
s=p_("Messages", "Remove flag") if selected.marked==1
menu.option(s, nil, "g") {
  if selected.marked==0
    begin
      EltenLink::Messages.set_marked(elten_link, selected.id, true)
    rescue EltenLink::Error
      alert(_("Error"))
    else
      alert(p_("Messages", "This message has been flagged."))
      selected.marked=1
      end
    else
begin
  EltenLink::Messages.set_marked(elten_link, selected.id, false)
rescue EltenLink::Error
      alert(_("Error"))
    else
      alert(p_("Messages", "This message is no longer flagged."))
      selected.marked=0
      end
      end
  @form_messages.focus
}
end
if selected && !selected.receiver.start_with?("[")
  s=p_("Messages", "Protect")
s=p_("Messages", "Unprotect") if selected.protected==1
menu.option(s, nil, "c") {
if selected.protected==1   || requires_premiumpackage("courier")
  if selected.protected==0
    begin
      EltenLink::Messages.set_protected(elten_link, selected.id, true)
    rescue EltenLink::Error
      alert(_("Error"))
    else
      alert(p_("Messages", "This message has been protected."))
      selected.protected=1
      end
    else
begin
  EltenLink::Messages.set_protected(elten_link, selected.id, false)
rescue EltenLink::Error
      alert(_("Error"))
    else
      alert(p_("Messages", "This message is no longer protected."))
      selected.protected=0
      end
      end
        @form_messages.focus
end
        }
end
if selected && !group_message
menu.option(_("Delete")) {
  deletemessage(selected)
}
end
message_draft&.context(menu)
if @messages_sp!="new" && !@search_filters
menu.option(p_("Messages", "Send a new message in this conversation"), nil, "n") {
open_composer(@messages_user, draft_subjectless: @messages_subject == nil)
}
end
if selected
menu.option(p_("Messages", "Forward"), nil, "d") {
  forward_message(selected)
}
end
    add_group_call_action(menu, @messages_user)
    unless @search_filters
      menu.option(p_("Messages", "Search"), nil, "f") {
        open_message_search(@form_messages, @messages_user, @messages_subject, initial: @messages_subject.nil? ? :participant : :topic)
      }
    end
menu.option(_("Refresh"), nil, "r") {
load_messages(@messages_user, @messages_subject, @messages_sp)
}
end
  def show_read_receipts(id)
    rows = EltenLink::Messages.read_receipts(elten_link, id).map do |user, time|
      [user, time ? format_date(time) : p_("Messages", "Unknown time")]
    end
    display_table([p_("Messages", "User"), p_("Messages", "Read at")], rows,
      header: p_("Messages", "Read receipts"), empty_label: p_("Messages", "No read receipts yet."))
  rescue EltenLink::Error
    alert(p_("Messages", "Could not load read receipts."))
  ensure
    @form_messages.focus(announce_header: false)
  end

  def show_message(message)
    if @search_filters && unread_search_result?(message)
      begin
        EltenLink::Messages.mark_read(elten_link, message.id)
      rescue EltenLink::Error
        alert(_("Error"))
        return
      end
      message.mread = 1
      @sel_messages.clear_item_state(@sel_messages.index, unread_message_status)
    end
    dialog_open
    message.mread = 1 if message.receiver == Session.name
    @sel_messages.close_item_audio(@sel_messages.index) if @sel_messages.respond_to?(:close_item_audio)
    type = EditBox::Flags::MultiLine | EditBox::Flags::ReadOnly
    type |= EditBox::Flags::Transcripted unless message.transcription.to_s.strip.empty?
    parties = if @search_filters
      search_message_parties(message)
    elsif message.receiver != Session.name
      "#{p_("Messages", "From")}: #{message.sender}"
    else
      "#{p_("Messages", "To")}: #{message.receiver}"
    end
    field = EditBox.new("#{message.subject} #{parties}", type: type, text: message_display_text(message, format_date(message.date)))
    field.audio_url = message.audio_url if message.respond_to?(:audio_url) && !message.audio_url.to_s.empty?
    @form_messages.fields[0] = field
    field.focus
  end
  def hide_message
    @form_messages.index = 0
    @form_messages.fields[0] = @sel_messages
    dialog_close
    @form_messages.focus
  end
  def deletemessage(message)
    return if @messages_user.start_with?("[") || message.receiver.start_with?("[")
  confirm(p_("Messages", "Are you sure you want to delete this message?")) do
    begin
      EltenLink::Messages.delete_message(elten_link, message.id)
    rescue EltenLink::Error
      alert(_("Error"))
            return
    end
    alert(p_("Messages", "The message has been deleted."))
                        @sel_messages.disable_item(@sel_messages.index)
                        @form_messages.focus
      end
    end
  private

  def report_message_load_error(error, scope)
    return if error.code == "cancelled"

    Log.warning("Message load failed: scope=#{scope}, code=#{error.code}, status=#{error.status || 'unknown'}")
    message = case error.code
              when "network_error"
                p_("Messages", "Could not load messages. Check your internet connection and try again.")
              when "timeout"
                p_("Messages", "The server took too long to respond. Try loading messages again.")
              when "invalid_json"
                p_("Messages", "Could not load messages. The server returned an invalid response.")
              when "auth.unauthorized"
                p_("Messages", "Please sign in again to load messages.")
              else
                p_("Messages", "Could not load messages. Please try again later.")
              end
    alert(message)
  end

def message_attachment_names(message)
  EltenLink::Attachments.names(elten_link, message.attachments, names: message.attachments_names)
rescue EltenLink::Error
  message.attachments_names
end
def audiolimit
  if holds_premiumpackage("audiophile")
    return 0
  else
    return 120
    end
  end
               
  end

  class Struct_Messages_User < EltenLink::MessageUser
    end
  
    class Struct_Messages_Conversation < EltenLink::MessageConversation
    end
     
     class Scene_Messages_New
       def initialize(receiver="",subject="",text="",scene=false,cursor_at_start: false, draft_subjectless: false)
         @receiver = receiver
         @subject = subject
         @text = text
         @scene = scene
         @cursor_at_start = cursor_at_start
         @draft_subjectless = draft_subjectless
         end
       def main
         receiver=@receiver
         subject=@subject
         text=@text
         text=@text.text if @text.is_a?(EditBox)
         @draft = @text.params[:draft] if @text.is_a?(EditBox)
         @draft ||= Draft.new("editor:#{Scene_Messages.draft_key(receiver, @draft_subjectless ? nil : subject)}",
           config_key: "MessagesDrafts", collection: "message_drafts")
         data = @draft.restore({ "recipient" => receiver, "subject" => subject, "text" => text }, editor: true)
         receiver, subject, text = data["recipient"].to_s, data["subject"].to_s, data["text"]
         @fields = []
           @fields[0] = EditBox.new(p_("Messages", "Recipient"),type: 0,text: receiver,quiet: true)
           @fields[0]=nil if receiver[0..0]=="["
           @fields[0]&.add_tip(p_("Messages", "Separate Elten usernames with commas or semicolons to send a private copy to each recipient."))
@fields[1] = EditBox.new(p_("Messages", "Subject:"),type: 0,text: subject,quiet: true)
           @fields[2] = ((@text.is_a?(EditBox))?@text:EditBox.new(p_("Messages", "Message:"),type: EditBox::Flags::MultiLine,text: (@cursor_at_start ? "" : text),quiet: true))
           @fields[3] = OpusRecordButton.new(p_("Messages", "Audio message"), EltenPath.join(Dirs.temp, "audiomessage.opus"), max_bitrate: bitratelimit, bitrate: 48, time_limit: audiolimit)
           @fields[4]=nil
           @fields[5]=ListBox.new([],header: p_("Messages", "Attachments"))
           @fields[6]=ListBox.new([],header: p_("Messages", "Polls"))
           @fields[7] = Button.new(_("Cancel"))
           @fields[8]=nil
           @fields[5].bind_context{|menu|
           if @attachments.size<3
             menu.option(p_("Messages", "Attach a file"), nil, "n") {
                              loc=get_file(p_("Messages", "Select a file to attach"), path: EltenPath.with_separator(Dirs.documents), save: false)
                 if loc!=nil
                   size=File.size(loc)
                   atsize=4*1024**2
                   atsize=32*1024**2 if holds_premiumpackage("courier")
                                      if size>atsize
                     alert(p_("Messages", "The file is too large."))
                     else
                   @attachments.push(loc)
                   @fields[5].options.push(File.basename(loc))
                   alert(p_("Messages", "File attached."))
                 end
               else
                 loop_update
                   end
             }
           end
           if @attachments.size>0
             menu.option(p_("Messages", "Delete attachment"), nil, :del) {
                                play_sound("editbox_delete")
                   @attachments.delete_at(@form.fields[5].index)
                   @form.fields[5].options.delete_at(@form.fields[5].index)
                     @form.fields[5].index-=1 if @attachments.size>0 && @form.fields[5].index>=@attachments.size
                     @form.fields[5].say_option
             }
             end
           }
           @fields[6].bind_context{|menu|
           if @polls.size<3
             menu.option(p_("Messages", "Attach a poll"), nil, "n") {
             if requires_premiumpackage("courier")
        begin
          polls = EltenLink::Polls.by_me(elten_link)
        rescue EltenLink::Error
          alert(_("Error"))
        else
          if polls.size > 0
            ids = polls.map { |poll| poll.id }
            names = polls.map { |poll| poll.name }
            ind = selector(names, header: p_("Messages", "Poll to attach"), start_index: 0, cancel_index: -1)
            if ind == -1
              @form.focus
            else
              if @polls.include?(ids[ind])
                alert(p_("Messages", "This poll has already been added"))
              else
                @polls.push(ids[ind])
                @fields[6].options.push(names[ind])
                alert(p_("Messages", "Poll has been added"))
              end
            end
          else
            alert(p_("Messages", "You haven't created any polls yet."))
          end
        end
        end
             }
           end
           if @polls.size>0
             menu.option(p_("Messages", "Delete poll"), nil, :del) {
                                play_sound("editbox_delete")
                   @polls.delete_at(@form.fields[6].index)
                   @form.fields[6].options.delete_at	(@form.fields[6].index)
                     @form.fields[6].index-=1 if @polls.size>0 && @form.fields[6].index>=@polls.size
                     @form.fields[6].say_option
             }
             end
           }
                      ind=0
           ind=1 if receiver!=""
           ind=2 if receiver!="" and subject!=""
           @form = Form.new(@fields,index: ind,quiet: true)
           @fields[2].set_text(text) if @cursor_at_start || @fields[2].text != text
           @message_submission = @fields[2].params[:message_submission] ||= EltenLink::Messages::Submission.new
           @draft.bind(@form, @fields[2]) {
             { "recipient" => @fields[0] ? @fields[0].text : receiver,
               "subject" => @fields[1].text, "text" => @fields[2].text }
           }
           @form.focus
@attachments=[]
@polls=[]
           separate_recipients = nil
           remaining_recipient_text = nil
           wait_for_send_release = false
                                 loop do                     
             loop_update
             if wait_for_send_release && !key_held?(:key_enter) && !key_held?(:key_space)
               wait_for_send_release = false
             end
             @form.fields[3].start_recording if main_shortcut_pressed?("r", shift: true)
             notempt = (@form.fields[2].is_a?(EditBox) && @form.fields[2].text_len.positive?) || (@form.fields[3].is_a?(OpusRecordButton) && !@form.fields[3].empty?)
             notempt=true if @form.fields[2]==nil and @form.fields[3]==nil
                          if @form.fields[4]==nil && notempt
                 @form.fields[4] = Button.new(p_("Messages", "Send"))
                      @form.fields[8] = Button.new(p_("Messages", "Send as admin")) if Session.moderator > 0
         elsif @form.fields[4]!=nil && !notempt
                 @form.fields[4]=nil
                      @form.fields[8]=nil if Session.moderator > 0
               end
             if (key_pressed?(:key_up) or key_pressed?(:key_down)) and @form.index == 0
               s = selectcontact
               if s != nil && !s.empty?
                 @form.fields[0].set_text(append_message_recipient(@form.fields[0].text, s))
                 end
               end
               if @form.fields[3].is_a?(OpusRecordButton)
                 if @form.fields[3].empty?
                   @form.show(2)
                 else
                   @form.hide(2)
                   end
                 end
           @form.update
                 if (key_pressed?(:key_enter) or key_pressed?(:key_space)) and ((@form.index == 4 or @form.index == 8) or (key_held?(0x11) == true and key_pressed?(:key_enter)))
                       next if wait_for_send_release
                       receiver = @form.fields[0].text if @form.fields[0]!=nil
                       receiver=@receiver if @form.fields[0]==nil
                       if @form.fields[0] && (receiver == remaining_recipient_text || receiver.match?(/[,;]/))
                         if @form.index == 8
                           alert(p_("Messages", "Use Send to send separate private messages."))
                           next
                         end
                         recipients = resolve_separate_recipients(receiver)
                         next if recipients.nil?

                         subject = @form.fields[1].text
                         text = @form.fields[2].text
                         play_sound("listbox_select")
                         remaining = send_separate_messages(recipients, subject, text)
                         if remaining.empty?
                           separate_recipients = recipients
                           break
                         end

                         remaining_recipient_text = remaining.join(", ")
                         @fields[0].set_text(remaining_recipient_text)
                         wait_for_send_release = true
                         next
                       end
                       receiver = receiver.sub("@elten.me", "")
                       unless receiver.include?("@")
                         canonical = finduser(receiver)
                         receiver = canonical if canonical&.casecmp?(receiver)
                       end
                       email = receiver.match?(/^[a-zA-Z0-9.\-_\+]+@[a-zA-Z0-9\-.]+\.[a-zA-Z]{2,4}$/)
                       admin = @form.index == 8
                       if @form.fields[0] && (user_exists(receiver) == false || (admin && !email))
                         alert(p_("Messages", "The recipient cannot be found."))
                         next
                       end
                       next if email && !confirm(p_("Messages", "Do you want to send this message as e-mail?"))

                       subject = @form.fields[1].text
                       text = @form.fields[2] ? @form.fields[2].text : @text
                       play_sound("listbox_select")
                       break if send_composed_message(receiver, subject, text, admin: admin)

                       wait_for_send_release = true
                       next
                     end
                     if key_pressed?(:key_escape) or ((key_pressed?(:key_enter) or key_pressed?(:key_space)) and @form.index == 7)
                       if @draft.close(detach: false) && (@form.fields[3]==nil || @form.fields[3].delete_audio)
                         if @scene != false and @scene != true and @scene.is_a?(Integer)==false and @scene.is_a?(Array)==false
                           $scene = @scene
                         else
                           $scene = Scene_Messages.new(@scene)
                         end
                         loop_update
                         return
                       end
         end
         end
           @fields[2].set_text("")
           @draft.sent
           @draft.detach
           @fields[3]&.delete_audio(true)
           if separate_recipients && separate_recipients.size > 1
             count = separate_recipients.size
             alert(p_("Messages", "Sent separate messages to %{count} recipients.") % {count: count})
           else
             alert(p_("Messages", "The message has been sent"))
           end
           if @scene != false and @scene != true and @scene.is_a?(Integer) == false and @scene.is_a?(Array)==false
           $scene = @scene
         else
           @text.set_text("") if @text.is_a?(EditBox)
           $scene = Scene_Messages.new(@scene)
           return
           end
       ensure
         @draft&.detach
       end
             private
  def send_composed_message(recipient, subject, text, admin:)
    recording = @form.fields[3]
    if recording && !recording.empty?
      audio = read_message_recording(recording)
      return false unless audio

      EltenLink::Messages.send_audio(elten_link, to: recipient, subject: subject, data: audio,
        attachments: @attachments, polls: @polls, submission: @message_submission)
    else
      EltenLink::Messages.send_text(elten_link, to: recipient, subject: subject, text: text,
        attachments: @attachments, polls: @polls, admin: admin, submission: @message_submission)
    end
    true
  rescue EltenLink::Error => error
    alert(Scene_Messages.message_send_error(error))
    false
  rescue SystemCallError => error
    Log.warning("Could not read a message attachment: #{error.message}")
    alert(p_("Messages", "Could not read a message attachment."))
    false
  end

  def read_message_recording(recording)
    file = recording.get_recording_file(true)
    audio = File.binread(file) if file.is_a?(String)
    return audio if audio&.start_with?("OggS")

    alert(p_("Messages", "The audio recording could not be read."))
    nil
  rescue SystemCallError => error
    Log.warning("Could not read the message recording: #{error.message}")
    alert(p_("Messages", "The audio recording could not be read."))
    nil
  end

def audiolimit
  if holds_premiumpackage("audiophile")
    return 0
  else
    return 120
    end
  end
  def bitratelimit
  if holds_premiumpackage("audiophile")
    return 128
  else
    return 32
    end
  end

  def resolve_separate_recipients(input)
    recipients = input.split(/[,;]/).map { |part| part.strip.sub(/@elten\.me\z/i, "") }.reject(&:empty?).uniq(&:downcase)
    if recipients.empty? || recipients.any? { |name| name.start_with?("[") || name.include?("@") }
      alert(p_("Messages", "Enter Elten usernames to send separate private messages."))
      return
    end

    missing = recipients.reject { |name| EltenLink::Users.exists?(elten_link, name) }
    return recipients if missing.empty?

    alert(p_("Messages", "Check these recipients before sending. Elten could not find %{recipients}.") % {recipients: missing.join(", ")})
    nil
  rescue EltenLink::Error => error
    Log.warning("Could not verify separate message recipients: #{error.message}")
    alert(p_("Messages", "Elten could not verify the recipients. %{error}") % {error: error.message})
    nil
  end

  def append_message_recipient(input, user)
    recipients = input.split(/[,;]/).map { |part| part.strip.sub(/@elten\.me\z/i, "") }.reject(&:empty?).uniq(&:downcase)
    recipients << user unless recipients.any? { |recipient| recipient.casecmp?(user) }
    recipients.join(", ")
  end

  def send_separate_messages(recipients, subject, text)
    recording = @form.fields[3]
    if recording && !recording.empty?
      audio = read_message_recording(recording)
      return recipients unless audio
    end

    recipients.each_with_index do |recipient, index|
      begin
        if audio
          EltenLink::Messages.send_audio(elten_link, to: recipient, subject: subject, data: audio,
            attachments: @attachments, polls: @polls, submission: @message_submission)
        else
          EltenLink::Messages.send_text(elten_link, to: recipient, subject: subject, text: text,
            attachments: @attachments, polls: @polls, submission: @message_submission)
        end
      rescue EltenLink::Error, SystemCallError => error
        Log.warning("Could not confirm a separate message: #{error.message}")
        details = if error.is_a?(SystemCallError)
          p_("Messages", "Could not read an attachment for %{recipient}.") % {recipient: recipient}
        elsif EltenLink::Messages::Submission.unconfirmed?(error)
          p_("Messages", "Elten could not confirm delivery to %{recipient}. Check that conversation.") % {recipient: recipient}
        else
          p_("Messages", "Could not send to %{recipient}. %{error}") % {recipient: recipient, error: error.message}
        end
        alert(p_("Messages", "Confirmed %{sent} of %{total} separate messages. %{details}") %
          {sent: index, total: recipients.size, details: details})
        return recipients.drop(index)
      end
    end
    []
  end

       end
       
class Struct_Messages_Message < EltenLink::Message
end
