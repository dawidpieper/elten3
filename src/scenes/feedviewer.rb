# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

module FeedNavigation
  def handle_feed_expansion(list, feed)
    return false unless feed
    expanded = @feed_conversations.expanded?(feed)
    if (list.collapsed? && expanded) ||
        (list.expanded? && !expanded && @feed_conversations.has_replies?(feed))
      toggle_feed_conversation(feed)
      return true
    end
    false
  end

  def feed_conversation_status(feed)
    return "" unless @feed_conversations.representative?(feed)
    states = []
    if @feed_conversations.has_replies?(feed)
      states << (@feed_conversations.expanded?(feed) ? p_("FeedViewer", "Expanded conversation") : p_("FeedViewer", "Collapsed conversation"))
    end
    states << p_("FeedViewer", "Unfollowed") if EltenAPI::FeedConversations.muted?(feed.conversation_id)
    states.empty? ? "" : states.join(", ") + ". "
  end

  def feed_conversation_menu(menu, feed)
    expanded = @feed_conversations.expanded?(feed)
    has_replies = @feed_conversations.has_replies?(feed)
    if has_replies
      menu.option(expanded ? p_("FeedViewer", "Collapse conversation") : p_("FeedViewer", "Expand conversation"), nil, "d") {
        toggle_feed_conversation(feed)
      }
    end
    if Session.logged?
      muted = EltenAPI::FeedConversations.muted?(feed.conversation_id)
      label = if has_replies
        muted ? p_("FeedViewer", "Follow and expand conversation") : p_("FeedViewer", "Unfollow and collapse conversation")
      else
        muted ? p_("FeedViewer", "Follow conversation") : p_("FeedViewer", "Unfollow conversation")
      end
      menu.option(label, nil, "l") {
        next unless @feed_generation == Session.feed_generation
        next if muted && has_replies && !expand_feed_conversation(feed)
        EltenAPI::FeedConversations.set_muted(feed.conversation_id, !muted)
        @feed_conversations.collapse(feed) unless muted
        refresh_conversation_view(feed)
        if has_replies
          alert(muted ? p_("FeedViewer", "Conversation followed and expanded") : p_("FeedViewer", "Conversation unfollowed and collapsed"))
        else
          alert(muted ? p_("FeedViewer", "Conversation followed") : p_("FeedViewer", "Conversation unfollowed"))
        end
      }
    end
  end

  def toggle_feed_conversation(feed)
    return unless @feed_generation == Session.feed_generation
    if @feed_conversations.expanded?(feed)
      @feed_conversations.collapse(feed)
    else
      return unless expand_feed_conversation(feed)
    end
    refresh_conversation_view(feed)
  end

  def expand_feed_conversation(feed)
    return false unless @feed_generation == Session.feed_generation
    return true if @feed_conversations.expanded?(feed)
    generation = Session.feed_generation
    begin
      messages = EltenLink::Feeds.responses(elten_link, feed.conversation_id)
    rescue EltenLink::Error => error
      Log.warning("Feed conversation load failed: #{error.message}")
      alert(_("Error"))
      return false
    end
    return false unless generation == Session.feed_generation
    @feed_conversations.expand(feed, messages)
    true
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
    @scene = scene
    @first = first && feed_parent.nil?
    @feed_parent = feed_parent
    @from_feed = !feed_parent.nil?
  end

  def main
    @feed_conversations = EltenAPI::FeedConversations::View.new if @feed_generation != Session.feed_generation || !@feed_conversations
    @feed_generation = Session.feed_generation
    previous_index = @sel&.index
    previous_id = @feeds[previous_index]&.id if previous_index
    begin
      @feeds = []
      if @n.is_a?(String)
        @feeds = EltenLink::Feeds.show(elten_link, @n)
      elsif @n.is_a?(FeedMessage)
        if @n.responses>0
          @feeds = EltenLink::Feeds.responses(elten_link, @n.id)
        elsif @n.response>0
          @feeds = EltenLink::Feeds.responses(elten_link, @n.response)
        end
      end
    rescue EltenLink::Error => e
      Log.warning("Feed viewer load failed: #{e.message}")
      alert(_("Error"))
      $scene = @feed_parent || @scene || Scene_Main.new
      return
    end
    @conversation_source = @feeds
    if @n.is_a?(FeedMessage)
      @feed_conversations.expand(@n, @feeds)
    end
    @feeds = @feed_conversations.rebuild(@conversation_source)
    selt = @feeds.map { |feed| conversation_option(feed) }
    if previous_index
      index = @feeds.index { |feed| feed.id == previous_id } || previous_index.clamp(0, [@feeds.size - 1, 0].max)
    else
      index = @n.is_a?(FeedMessage) && !@feeds.empty? ? @feeds.size - 1 : 0
    end
    @sel = ListBox.new(selt, header: p_("FeedViewer", "Feed"), keys: @feeds.map(&:id), index: index, quiet: true)
    @sel.add_tip(p_("FeedViewer", "Use Control+D to expand or collapse a conversation. Use Control+L to follow or unfollow it on this device. Following also expands the conversation; unfollowing collapses it."))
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
      if key_pressed?(:key_escape) || key_pressed?(:key_tab) ||
          (!@first && @sel.collapsed? && (!feed || !@feed_conversations.expanded?(feed)))
        $scene = @feed_parent&.return_from_feed || @scene || Scene_Main.new
        break
      end
      if handle_feed_expansion(@sel, feed)
        next
      elsif feed && @sel.selected?
        feedshow(feed)
        @sel.focus if $scene == self
        loop_update
      end
    end
  end

  def open_feed_responses(feed)
    toggle_feed_conversation(feed)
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
parts << EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemcontaining", " "+p_("EAPI_Speech", "Containing")+": ", "->", immediate: true) if f.responses>0
EltenAPI::SpeechSequence.new(parts)
  end

  def refresh_live_conversation
    batch = Session.take_feed_changes(@conversation_revision)
    return unless batch && @feed_generation == Session.feed_generation
    @conversation_revision = batch.first
    ids = @conversation_source.map(&:conversation_id).uniq
    records = @conversation_source.to_h { |feed| [feed.id, feed] }
    Session.feeds.each_value { |feed| records[feed.id] = feed if ids.include?(feed.conversation_id) }
    return if records.values == @conversation_source
    selected = @feeds[@sel.index]
    @conversation_source = records.values
    refresh_conversation_view(selected, focus: false)
  end

  def refresh_conversation_view(selected, focus: true)
    @feeds = @feed_conversations.rebuild(@conversation_source)
    options = @feeds.map { |feed| conversation_option(feed) }
    @sel.update_options(options, keys: @feeds.map(&:id))
    @sel.index = @feed_conversations.index_for(selected) || 0
    configure_feed_list_audio(@sel, @feeds)
    @sel.focus(announce_header: false) if focus
  end

def responses_shown?(feed)
  return false if !@n.is_a?(FeedMessage)
  feed.id==@n.id || (@n.response>0 && feed.id==@n.response)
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
end
def feed_new(users=[], response=0)
  compose_feed(users, response)
  end
  end
