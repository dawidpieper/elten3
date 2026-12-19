# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

module FeedNavigation
  def feed_responses_id(feed)
    return feed.id if feed.responses > 0
    feed.response if feed.response > 0
  end

  def open_feed_responses(feed)
    target = feed_responses_id(feed)
    return unless @feed_generation == Session.feed_generation && target && target != @open_feed_conversation_id
    $scene = Scene_FeedViewer.new(feed, feed_parent: self)
  end

  def feed_conversation_status(feed)
    parts = []
    representative = @feed_conversations ? @feed_conversations.representative?(feed) : feed.response.zero?
    if representative && @feed_conversations&.expandable?(feed)
      expanded = @feed_conversations.expanded?(feed)
      label = expanded ? p_("FeedViewer", "Mentions expanded") : p_("FeedViewer", "Mentions collapsed")
      parts << EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemcontaining", label + ". ", expanded ? "v" : "->", immediate: true)
    elsif feed.responses > 0
      parts << EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemcontaining", " " + p_("EAPI_Speech", "Containing") + ": ", "->", immediate: true)
    end
    if representative
      state = Session.feed_subscription(feed.conversation_id)&.state
      if state == "unfollowed"
        parts << p_("FeedViewer", "Unfollowed") + ". "
      elsif EltenAPI::FeedConversations.locally_muted?(feed.conversation_id)
        parts << p_("FeedViewer", "Muted on this device") + ". "
      elsif state == "following"
        parts << p_("FeedViewer", "Followed") + ". "
      end
    end
    EltenAPI::SpeechSequence.new(parts)
  end

  def feed_conversation_menu(menu, feed)
    target = feed_responses_id(feed)
    if target && target != @open_feed_conversation_id
      label = feed.responses > 0 ? p_("FeedViewer", "Show responses") : p_("FeedViewer", "Show conversation")
      menu.option(label, nil, "d") { open_feed_responses(feed) }
    end
    expandable = @feed_conversations&.expandable?(feed)
    if expandable
      expanded = @feed_conversations.expanded?(feed)
      menu.option(expanded ? p_("FeedViewer", "Collapse mentions") : p_("FeedViewer", "Expand mentions")) {
        set_feed_conversation_expanded(feed, !expanded)
      }
    end
    return unless Session.logged?
    id = feed.conversation_id
    generation = @feed_generation
    subscription = Session.feed_subscription(id)
    muted = EltenAPI::FeedConversations.locally_muted?(id)
    follow = muted || (!subscription.nil? && subscription.state != "following")
    label = if subscription.nil?
      muted ? p_("FeedViewer", "Unmute conversation on this device") : p_("FeedViewer", "Mute conversation on this device")
    elsif expandable
      follow ? p_("FeedViewer", "Follow conversation and expand mentions") : p_("FeedViewer", "Unfollow conversation and collapse mentions")
    else
      follow ? p_("FeedViewer", "Follow conversation") : p_("FeedViewer", "Unfollow conversation")
    end
    menu.option(label, nil, "l") {
      next unless generation == Session.feed_generation && subscription == Session.feed_subscription(id)
      next unless muted == EltenAPI::FeedConversations.locally_muted?(id)
      if subscription
        next unless change_conversation_follow(id, follow, generation)
        message = follow ? p_("FeedViewer", "Conversation followed") : p_("FeedViewer", "Conversation unfollowed")
      else
        EltenAPI::FeedConversations.set_muted(id, !muted)
        message = muted ? p_("FeedViewer", "Conversation unmuted on this device") : p_("FeedViewer", "Conversation muted on this device")
      end
      update_feed_mentions_on_follow(feed, follow)
      refresh_conversation_view(feed)
      alert(message)
    }
  end

  def change_conversation_follow(id, follow, generation)
    subscription = EltenAPI::Tasks.run(title: p_("FeedViewer", "Updating conversation notifications")) do |_progress, token|
      next unless generation == Session.feed_generation
      EltenLink::Feeds.set_conversation_followed(EltenLink::Client.new, id, follow: follow, cancellation_token: token)
    end
    return false unless subscription && generation == Session.feed_generation
    Session.apply_feed_subscriptions({ id => subscription }, generation: generation)
    unless Session.feed_subscription(id) == subscription
      alert(p_("FeedViewer", "The conversation settings have changed."))
      return false
    end
    EltenAPI::FeedConversations.set_muted(id, false) if follow
    true
  rescue EltenAPI::Tasks::Cancelled
    false
  rescue EltenLink::Error => error
    return false unless generation == Session.feed_generation
    Log.warning("Feed conversation subscription failed: #{error.code}")
    alert(p_("FeedViewer", "Could not confirm the change to conversation notifications."))
    false
  end

  def feed_sort_menu(menu, feed)
    menu.submenu(p_("FeedViewer", "Sort")) do |m|
      if @open_feed_conversation_id
        m.option(p_("FeedViewer", "Conversations (ascending)")) { set_feed_sort(feed, :conversation, "ascending") }
        m.option(p_("FeedViewer", "Conversations (descending)")) { set_feed_sort(feed, :conversation, "descending") }
      else
        m.option(p_("FeedViewer", "Feed (ascending)")) { set_feed_sort(feed, :feed, "ascending") }
        m.option(p_("FeedViewer", "Feed (descending)")) { set_feed_sort(feed, :feed, "descending") }
      end
      m.option(p_("FeedViewer", "Everywhere (ascending)")) { set_feed_sort(feed, :all, "ascending") }
      m.option(p_("FeedViewer", "Everywhere (descending)")) { set_feed_sort(feed, :all, "descending") }
    end
  end

  def set_feed_sort(feed, scope, order)
    return unless @feed_generation == Session.feed_generation
    EltenAPI::FeedConversations.set_sort(scope, order)
    refresh_conversation_view(feed)
  end

  def update_feed_mentions_on_follow(feed, following)
    return unless @feed_generation == Session.feed_generation
    if @feed_conversations
      following ? @feed_conversations.expand(feed) : @feed_conversations.collapse(feed)
    else
      @feed_parent&.update_feed_mentions_on_follow(feed, following)
    end
  end

  def set_feed_conversation_expanded(feed, expanded)
    return unless @feed_generation == Session.feed_generation && @feed_conversations&.expandable?(feed)
    return if @feed_conversations.expanded?(feed) == expanded
    expanded ? @feed_conversations.expand(feed) : @feed_conversations.collapse(feed)
    refresh_conversation_view(feed)
  end

  def return_from_feed
    @from_feed = true
    self
  end
end

class Scene_FeedViewer
  include FeedNavigation

  def initialize(n, scene=nil, first=true, feed_parent: nil)
    @n = n
    @open_feed_conversation_id = feed_responses_id(n) if n.is_a?(FeedMessage)
    @scene = scene
    @first = first && feed_parent.nil?
    @feed_parent = feed_parent
    @from_feed = !feed_parent.nil?
  end

  def main
    @feed_generation = Session.feed_generation
    @conversation_revision = Session.take_feed_changes(nil).first
    previous_index = @sel&.index
    previous_id = @feeds[previous_index]&.id if previous_index
    begin
      @feeds = []
      subscriptions = proc { |rows| Session.apply_feed_subscriptions(rows, generation: @feed_generation) }
      if @n.is_a?(String)
        @feeds = EltenLink::Feeds.show(elten_link, @n, &subscriptions)
      elsif @open_feed_conversation_id
        @feeds = EltenLink::Feeds.responses(elten_link, @open_feed_conversation_id, &subscriptions)
      end
    rescue EltenLink::Error => e
      Log.warning("Feed viewer load failed: #{e.message}")
      alert(_("Error"))
      $scene = @feed_parent&.return_from_feed || @scene || Scene_Main.new
      return
    end
    if @feed_generation != Session.feed_generation
      $scene = @feed_parent&.return_from_feed || @scene || Scene_Main.new
      return
    end
    @feeds.reject! { |feed| feed.message.empty? && feed.audio_url.empty? }
    @feed_ascending = feed_ascending?
    @feeds.reverse! if @feed_ascending
    selt = @feeds.map { |feed| conversation_option(feed) }
    if previous_index
      index = @feeds.index { |feed| feed.id == previous_id } || previous_index.clamp(0, [@feeds.size - 1, 0].max)
    else
      index = @open_feed_conversation_id && !@feed_ascending && !@feeds.empty? ? @feeds.size - 1 : 0
    end
    @sel = ListBox.new(selt, header: p_("FeedViewer", "Feed"), keys: @feeds.map(&:id), index: index, quiet: true)
    @sel.add_tip(p_("FeedViewer", "Press Right Arrow to show replies. Press Control+D to open the conversation from a post or a reply.")) unless @open_feed_conversation_id
    @sel.add_tip(p_("FeedViewer", "Use Control+L to change conversation notifications."))
    configure_feed_list_audio(@sel, @feeds)
    @sel.focus(announce_header: !@from_feed)
    @from_feed = false
    @sel.bind_context { |menu| context(menu) }
    loop do
      loop_update
      break if $scene != self
      refresh_live_conversation
      @sel.update
      break if $scene != self
      feed = @feeds[@sel.index]
      if key_pressed?(:key_escape) || key_pressed?(:key_tab) || (!@first && keyboard_binding_pressed?([:left]))
        $scene = @feed_parent&.return_from_feed || @scene || Scene_Main.new
        break
      end
      if feed && keyboard_binding_pressed?([:right]) && feed.responses > 0
        break if open_feed_responses(feed)
      elsif feed && @sel.selected?
        feedshow(feed)
        @sel.focus if $scene == self
        loop_update
      end
    end
  end

  def conversation_option(f)
parts=[feed_conversation_status(f), f.user]
parts << EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemliked", " "+p_("EAPI_Speech", "Liked")+": ", "(like)", immediate: true) if f.liked
parts << ": "+f.message+" "
parts << "("+np_("FeedViewer", "%{count} user likes it", "%{count} users like it", f.likes)%{:count=>f.likes}+") " if f.likes>0
begin
parts << format_date(Time.at(f.time))
rescue Exception
  end
EltenAPI::SpeechSequence.new(parts)
  end

  def feed_ascending?
    EltenAPI::FeedConversations.ascending?(@open_feed_conversation_id ? :conversation : :feed)
  end

  def refresh_live_conversation
    return unless @feed_generation == Session.feed_generation
    if $focus && @feed_ascending != feed_ascending?
      refresh_conversation_view(@feeds[@sel.index], focus: false)
    end
    batch = Session.take_feed_changes(@conversation_revision)
    return unless batch
    @conversation_revision, changes = batch
    records = @feeds.to_h { |feed| [feed.id, feed] }
    updates = changes == :reset ? Session.feeds.values : Session.feeds.values_at(*changes).compact
    updates.each do |feed|
      if feed.message.empty? && feed.audio_url.empty?
        records.delete(feed.id)
        next
      end
      if @open_feed_conversation_id
        next unless feed.id == @open_feed_conversation_id || feed.response == @open_feed_conversation_id
      else
        next unless @n.is_a?(String) && feed.user.casecmp?(@n)
      end
      records[feed.id] = feed.dup unless EltenLink::Feeds.same_message?(records[feed.id], feed)
    end
    if records.values == @feeds
      refresh_conversation_view(@feeds[@sel.index], focus: false) if changes == :reset
      return
    end
    selected = @feeds[@sel.index]
    @feeds = records.values.sort_by!(&:id)
    @feeds.reverse! unless @feed_ascending
    refresh_conversation_view(selected, focus: false)
  end

  def refresh_conversation_view(selected, focus: true)
    ascending = feed_ascending?
    @feeds.reverse! if ascending != @feed_ascending
    @feed_ascending = ascending
    previous_index = @sel.index
    options = @feeds.map { |feed| conversation_option(feed) }
    @sel.update_options(options, keys: @feeds.map(&:id))
    @sel.index = @feeds.index { |feed| feed.id == selected&.id } || previous_index.clamp(0, [@feeds.size - 1, 0].max)
    configure_feed_list_audio(@sel, @feeds)
    @sel.focus(announce_header: false) if focus
  end

def context(menu)
  if @feeds.size>0
    feed=@feeds[@sel.index]
    menu.useroption(feed.user)
    feed_conversation_menu(menu, feed)
    if feed.likes>0
      menu.option(p_("FeedViewer", "Show likes"), nil, "K") {
  likes=[]
  begin
    likes=EltenLink::Feeds.likes(elten_link, feed.id)
  rescue EltenLink::Error => e
    Log.warning("Feed likes failed: #{e.message}")
  end
users=likes
dialog_open
lst=ListBox.new(users, header: p_("FeedViewer", "Users who like this post"), index: 0, flags: 0, quiet: false)
loop do
 loop_update
 lst.update
 break if key_pressed?(:key_escape)
 if (key_pressed?(:key_alt) or key_pressed?(:key_enter)) and users.size>0
   usermenu(users[lst.index])
   end
end
dialog_close
      }
      end
    if Session.logged?
    menu.option(p_("FeedViewer", "Reply"), nil, "r") {
    users=[feed.user]
    users+=feed.message.scan(/\@([a-zA-Z0-9\.\-\_]+)/).map{|r|r[0]}
    todel=[]
    for u in users
      todel.push(u) if u.downcase==Session.name.downcase
    end
    for i in 1...users.size
      todel.push(users[i]) if users[0...i].map{|u|u.downcase}.include?(users[i].downcase)
      end
    todel.each{|u|users.delete(u)}
    response=feed.id
    response=feed.response if feed.response>0
    feed_new(users.uniq, response)
    }
    generation = @feed_generation
    liked = !feed.liked
    label = liked ? p_("FeedViewer", "Like this message") : p_("FeedViewer", "Dislike this message")
    menu.option(label, nil, "k") {
      next unless generation == Session.feed_generation
      begin
        EltenLink::Feeds.set_liked(elten_link, feed.id, liked)
      rescue EltenLink::Error => e
        Log.warning("Feed like toggle failed: #{e.message}")
        alert(_("Error"))
      else
        Session.confirm_feed_like(feed, liked, generation: generation)
        EltenLink::Feeds.apply_liked(feed, liked)
        refresh_conversation_view(feed, focus: false)
        alert(liked ? p_("FeedViewer", "Message liked") : p_("FeedViewer", "Message disliked"))
      end
    }
  if feed.user==Session.name
    menu.option(_("Delete"), nil, :del) {
    if confirm(p_("FeedViewer", "Are you sure you want to delete this post?"))
      begin
        delete_feed(feed.id)
      rescue EltenLink::Error => e
        Log.warning("Feed deletion failed: #{e.message}")
        alert(_("Error"))
      else
        play_sound("editbox_delete")
        @sel.disable_item(@sel.index)
      end
    end
    }
  end
  end
    menu.option(p_("FeedViewer", "Publish to a feed"), nil, "n") {feed_new}
    end
  feed_sort_menu(menu, feed)
end
def feed_new(users=[], response=0)
  compose_feed(users, response)
  end
  end
