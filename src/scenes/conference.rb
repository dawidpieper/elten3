# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 



class Scene_Conference
  @@lastdiceindex=5
  def self.channel_target(id)
    { "type" => "channel", "id" => id.to_i }
  end
  def initialize(timeout=nil, prefocus=0, target=nil, expected_peer: nil)
    @expected_peer=expected_peer
    @timeout=timeout
    @prefocus=prefocus
    @target=target
    if channel_target?(@target) && Conference.opened? && Conference.channel.id!=0 && (($scenes && $scenes[0].is_a?(Scene_Conference)) || $scene.is_a?(Scene_Conference))
      speak(p_("Conference", "You are already connected to another channel."))
    end
    end
  def channel_target?(target)
    target.is_a?(Hash) && target["type"].to_s == "channel" && target["id"].to_i.positive?
  end
  def main
    nick=nil
    unless Session.logged?
      nick=input_text(p_("Conference", "Type your nickname"), flags: 0, text: "", escapable: true)
      if nick==nil
      $scene=Scene_Main.new
      return
    end
    end
        Conference.open(false, nick) if !Conference.opened?
        if !Conference.opened?
        $scene=Scene_Main.new
        return
      end
      timeout=@timeout
      @timeout=nil
      @status=""
    @form = Form.new([
       lst_users = ListBox.new([], header: p_("Conference", "Channel users")),
   lst_chathistory = ListBox.new([], header: p_("Conference", "Chat history")),
   edt_chat = EditBox.new(p_("Conference", "Chat message"), type: 0, text: "", quiet: true),
   st_conference = Static.new(p_("Conference", "Channel space")),
   btn_options = Button.new(p_("Conference", "More options")),
    btn_close = Button.new(p_("Conference", "Close"))
    ], index: @prefocus||0, silent: false, quiet: true)
    start_timeout(timeout)
    @prefocus=nil
    st_conference.add_tip(p_("Conference", "Use the arrow keys to move around the channel space"))
    st_conference.add_tip(p_("Conference", "Use Shift+Left/Right Arrow to rotate"))
                        lst_users.bind_context{|menu|
    if lst_users.options.size>0
      user=Conference.channel.users.find { |entry| entry.id == Array(@lastusers)[lst_users.index] }
      if user!=nil
        if user.waiting==false
      menu.useroption(user.name)
      if Conference.channel.conference_mode==1
        if Conference.channel.administrators.include?(Session.name)
          if !Conference.channel.administrators.include?(user.name)
          if user.speech_allowed
            menu.option(p_("Conference", "Deny speech to this user"), nil, "-") {
            Conference.speech_deny(user.id)
            play_sound("conference_speechdeny")
            }
          else
                        menu.option(p_("Conference", "Allow speech to this user"), nil, "+") {
            Conference.speech_allow(user.id)
            play_sound("conference_speechallow")
            }
            menu.option(p_("Conference", "Allow speech to this user only"), nil, "=") {
            Conference.speech_allow(user.id, true)
            play_sound("conference_speechdeny")
            play_sound("conference_speechallow")
            }
            end
          menu.option(p_("Conference", "Deny speech to all users"), nil, "_") {
          for u in Conference.channel.users  
            if !Conference.channel.administrators.include?(u.name)
          Conference.speech_deny(u.id)
          end
          end
            play_sound("conference_speechdeny")
            }
            end
        end
        end
      volume_target = user.legacy_primary.nil? ? user.name : user.id
      vol=Conference.volume(volume_target)
      s=p_("Conference", "Mute user")
      s=p_("Conference", "Unmute user") if vol.muted==true
      menu.option(s, nil, "m") {
            Conference.setvolume(volume_target, vol.volume, !vol.muted, vol.chat_muted, vol.streams_muted)
            if !vol.muted
              speak(p_("Conference", "User muted"))
            else
              speak(p_("Conference", "User unmuted"))
              end
      }
      s=p_("Conference", "Mute user's chat messages and dice rolls")
      s=p_("Conference", "Unmute user's chat messages and dice rolls") if vol.chat_muted==true
      menu.option(s, nil, "e") {
            Conference.setvolume(volume_target, vol.volume, vol.muted, !vol.chat_muted, vol.streams_muted)
            if !vol.chat_muted
              speak(p_("Conference", "User's chat muted"))
            else
              speak(p_("Conference", "User's chat unmuted"))
              end
      }
      s=p_("Conference", "Mute user's streams")
      s=p_("Conference", "Unmute user's streams") if vol.streams_muted==true
      menu.option(s, nil, "w") {
            Conference.setvolume(volume_target, vol.volume, vol.muted, vol.chat_muted, !vol.streams_muted)
            if !vol.streams_muted
              speak(p_("Conference", "User's streams muted"))
            else
              speak(p_("Conference", "User's streams unmuted"))
              end
      }
      menu.option(p_("Conference", "Change user volume")) {
      lst_volume = ListBox.new((0..300).to_a.reverse.map{|v|v.to_s+"%"}, header: p_("Conference", "User volume"), index: 300-vol.volume, flags: 0, quiet: false)
      lst_volume.on(:move) {
      Conference.setvolume(volume_target, 300-lst_volume.index, vol.muted, vol.chat_muted, vol.streams_muted)
      }
      loop {
      loop_update
      lst_volume.update
      break if key_pressed?(:key_enter)
      if key_pressed?(:key_escape)
        Conference.setvolume(volume_target, vol.volume, vol.muted, vol.chat_muted, vol.streams_muted)
        break
        end
      }
      }
      menu.option(p_("Conference", "VST chain"), nil, "t") {
      if requires_premiumpackage("director", p_("Conference", "Apply VST effects to an individual conference participant."))
  insert_scene(Scene_Conference_VSTS.new(user.id))
end
}
      menu.option(p_("Conference", "Go to user"), nil, "g") {
      Conference.goto_user(user.id)
      }
      menu.option(p_("Conference", "Read current position"), nil, "q") {speak((Conference.get_coordinates(user.id)[0..1]).map{|c|c.to_s}[0..1].join(", "))}
      menu.option(p_("Conference", "Whisper"), nil, :space) {
      Conference.whisper(user.id)
      t=Time.now.to_f
      loop_update while key_held?(0x20)
      Conference.whisper(0)
      speak(p_("Conference", "Hold the Space bar to whisper to the user")) if Time.now.to_f-t<0.25
      } unless user.can_whisper == false
    else
            if Conference.channel.administrators.include?(Session.name)
        menu.option(p_("Conference", "Accept")) {
        Conference.accept(user.id)
        }
        end
      end
      if Conference.channel.administrators.include?(Session.name)
        menu.option(p_("Conference", "Kick")) {
        Conference.kick(user.id)
        }
      end
      if Conference.channel.administrators.include?(Session.name) && (Conference.channel.groupid==0 || Conference.channel.groupid==nil) && user.name != Session.name
        menu.option(p_("Conference", "Ban user"), nil, "b") {
          confirm(p_("Conference", "Are you sure you want to ban %{user}?") % { user: user.name }) do
            Conference.ban(user.name)
          end
          @form.focus
        }
        if !(Conference.channel.whitelist || []).include?(user.name)
          menu.option(p_("Conference", "Add to whitelist"), nil, "l") {
            Conference.whitelist(user.name)
            play_sound("listbox_select")
            @form.focus
          }
        end
      end
      if Conference.channel.administrators.include?(Session.name)
        if user.supervisor==nil || user.supervisor==0
                menu.option(p_("Conference", "Take over this user's stream")) {
                if requires_premiumpackage("director", p_("Conference", "Take control of another participant's audio stream.")) && user.id!=Conference.userid
      Conference.supervise(user.id)
    end
    }
else
  menu.option(p_("Conference", "Abandon this user's stream")) {
  Conference.unsupervise(user.id)
  }
end
end
    end
  end
    ch=Conference.channel
    core=Conference.core
    menu.option(p_("Conference", "Invite"), nil, "n") {
      current=Conference.channel
      next if ch.uuid!=current.uuid
      timeout_break
      prompt=p_("Conference", "User to invite")
      case current.invitation_policy
      when :all
        user=input_user(prompt)
      when :list
        next if current.invitation_users.empty?
        user=select_action(current.invitation_users, header: prompt)
      else
        next
      end
      current=Conference.channel
      if user!=nil && ch.id==current.id && ch.uuid==current.uuid && core==Conference.core
        invite(user)
      end
      @form.focus
    } if ch.id>0 && (ch.invitation_policy==:all || (ch.invitation_policy==:list && !ch.invitation_users.empty?))
  menu.submenu(p_("Conference", "Conference")) {|menu|context(menu)}
    }
    @close_hook = Conference.on(:close) {@form.resume}
    @status_hook = Conference.on(:status) {
        status=Conference.status
      txt=""
    txt+=p_("Conference", "Total time")+": "+(status['time']||0).round.to_s+"s\n"
    txt+=p_("Conference", "Current packet loss")+": "+(status['curpacketloss']||0).round.to_s+"%\n"
    txt+=p_("Conference", "Current latency")+": "+((status['latency']||0)*1000).round.to_s+"ms\n"
    txt+=p_("Conference", "Bytes sent")+": "+(status['sendbytes']||0).to_s+"\n"
    txt+=p_("Conference", "Bytes received")+": "+(status['receivedbytes']||0).to_s
    channel=Conference.channel
    if channel.p2p_enabled
      participants=channel.users.count { |user| !user.waiting }
      if channel.p2p_participants_limit>0 && participants>channel.p2p_participants_limit
        txt+="\n"+p_("Conference", "Channel P2P: disabled - participant limit exceeded")
      else
        txt+="\n"+p_("Conference", "Channel P2P: enabled")
        p2p=status['p2p']
        if p2p && p2p['channel_id']==channel.id
          if p2p['local_enabled']
            txt+="\n"+p_("Conference", "Local P2P: enabled, %{direct}/%{total} participants")%{direct: p2p['recipients'], total: p2p['total_recipients']}
          else
            txt+="\n"+p_("Conference", "Local P2P: disabled")
          end
        end
      end
    end
    @status=txt
      }
      @waitingchannel_hook = Conference.on(:waitingchannel) {
      if Conference.waiting_channel_id!=0
        @lastwaitingchannel = Conference.waiting_channel_id
        alert(p_("Conference", "Please wait, you will be accepted soon."))
      elsif @lastwaitingchannel != Conference.waiting_channel_id
        @lastwaitingchannel = Conference.waiting_channel_id
        play_sound("conference_userknock")
        end
      }
    @users_hook = Conference.on(:update) {
    lastuser=nil
    lastuser=@lastusers[lst_users.index] if @lastusers.is_a?(Array)
    timeout_break if call_peer_present?
            lst_users.clear_options
        ind=nil
            for u in Conference.channel.users
          duplicate = Conference.channel.users.count { |other| other.name.casecmp?(u.name) } > 1
          label = duplicate ? p_("Conference", "%{user}, session %{id}") % {user: u.name, id: u.id} : u.name
          parts=[label]
          if u.supervisor!=nil && u.supervisor!=""
          su=Conference.channel.users.find{|us|us.id==u.supervisor}
          supervisor=""
          supervisor=su.name if su!=nil
            parts << " ("+p_("Conference", "Stream taken over by %{supervisor}")%{:supervisor=>supervisor}+")"
          end
      parts << EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemnew", "", "[]", immediate: true) if u.waiting
      parts << EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemfuture", " "+p_("EAPI_Speech", "Future")+" ", "", immediate: true) if u.speech_requested
      s=parts.size==1 ? parts[0] : EltenAPI::SpeechSequence.new(parts)
      lst_users.options.push(s)
    ind=lst_users.options.size-1 if u.id==lastuser
      end
    lst_users.index=ind if ind!=nil
      @lastusers = Conference.channel.users.map(&:id)
    motd=Conference.channel.motd||""
    if motd!=""
      motdh=Digest::SHA1.hexdigest(motd.to_s)
      motds=LocalConfig[LocalConfig::CONFERENCE_MOTDS_KEY, type: :hash]
      if motds[Conference.channel.uuid]!=motdh
        motds[Conference.channel.uuid]=motdh
        LocalConfig[LocalConfig::CONFERENCE_MOTDS_KEY]=motds
        form=Form.new([
          edt_motd=EditBox.new(p_("Conference", "Message of the day"), type: EditBox::Flags::ReadOnly|EditBox::Flags::MultiLine, text: motd, quiet: true),
          btn_ok = Button.new(p_("Conference", "OK"))
        ], index: 0, silent: false, quiet: true)
        form.cancel_button=btn_ok
        btn_ok.on(:press) {form.resume}
        form.wait
      end
    end
      }
    @users_hook.block.call
    @text_hook = Conference.on(:text) {
options=[]
    for c in Conference.texts
if c[2].is_a?(String)
  ch=c[0]+": "+c[2]
  ch=ch[0...5000]
  options.push(ch)
  else
        params=c[3]
    case c[2]
    when :diceroll
      options.push(np_("Conference", "%{user} has rolled a %{value} on a %{count}-sided die", "%{user} has rolled a %{value} on a %{count}-sided die", params[0].to_i)%{:user=>c[0], :value=>params[0].to_s, :count=>params[1].to_s})
    else
      options.push("")
      end
    end
    end
    lst_chathistory.options=options
    }
    @text_hook.block.call
    st_conference.on(:key_left) {
    play_sound("listbox_focus")
    if !key_held?(0x10)
    Conference.move(-1, 0)
  else
    Conference.turn(-45)
    end
    }
    st_conference.on(:key_right) {
    play_sound("listbox_focus")
    if !key_held?(0x10)
    Conference.move(1, 0)
  else
    Conference.turn(45)
    end
    }
    st_conference.on(:key_up) {
play_sound("listbox_focus")
    Conference.move(0, -1)
    }
        st_conference.on(:key_down) {
play_sound("listbox_focus")
        Conference.move(0, 1)
        }
        lst_chathistory.bind_context{|menu|
        c=Conference.texts[lst_chathistory.index]
        if c!=nil
if c[2].is_a?(String)
          menu.option(p_("Conference", "Copy to clipboard"), nil, "c") {
          Clipboard.text=c[2]
          speak(_("Copied"))
          }
          end
          end
        }
    st_conference.bind_context{|menu|
    if Conference.channel.id != 0 && Conference.channel.spatialization != 2
      menu.option(p_("Conference", "Look around"), nil, :l) { look_around }
    end
    menu.option(p_("Conference", "Read current position"), nil, :q) {speak(Conference.get_coordinates.map{|c|c.to_s}.join(", "))}
    menu.option(p_("Conference", "Read channel size"), nil, :e) {speak([Conference.channel.width, Conference.channel.height].map{|c|c.to_s}.join(", "))}
    menu.submenu(p_("Conference", "Conference")) {|menu|context(menu)}
    }
    edt_chat.on(:select) {
        Conference.send_text(edt_chat.text)
    edt_chat.set_text("")
        }
    btn_close.on(:press) {
    @form.resume
    }
@form.cancel_button = btn_close
btn_options.bind_context{|menu|context(menu)}
btn_options.on(:press) {$opencontextmenu=true}
btn_close.bind_context{|menu|context(menu)}
lst_chathistory.bind_context{|menu|context(menu)}
edt_chat.bind_context{|menu|context(menu)}
if Conference.channel.id==0
  if channel_target?(@target)
    join_target(@target)
    list_channels if Conference.channel.id==0
  else
    list_channels
  end
elsif channel_target?(@target)
  speak(p_("Conference", "You are already connected to another channel."))
    end
    st_conference.add_tip(p_("Conference", "Press L to look around and Ctrl to stop the announcements")) if Conference.channel.spatialization != 2
    @form.wait if Conference.channel.id!=0
    timeout_expired=conference_timeout_expired?
    timeout_break
            if Conference.opened?
      if timeout_expired || (Conference.channel.id==0 && Conference.waiting_channel_id==0) || confirm(p_("Conference", "Would you like to disconnect?"))
        Conference.close
        end
      end
  $scene=Scene_Main.new
ensure
  speech_stop if @look_around_sequence && current_speechsequence.equal?(@look_around_sequence)
  Conference.remove_hook(@waitingchannel_hook)
  Conference.remove_hook(@users_hook)
  Conference.remove_hook(@status_hook)
  Conference.remove_hook(@text_hook)
  Conference.remove_hook(@close_hook)
  timeout_break
end
def invite(user, direct: false)
  channel = Conference.channel
  core = Conference.core
  call = EltenLink::Calls::Invitation.new(elten_link).invite(channel, user)
  unless call.current? && Conference.core.equal?(core) && Conference.channel.id == channel.id
    EltenAPI::ConferenceCalls.finish(call)
    return false
  end
  EltenAPI::ConferenceCalls.track(call, channel.id, user, direct: direct, core: core)
  true
rescue EltenLink::Error => e
  Log.warning("Call invite failed: #{e.message}")
  alert(e.code == "calls.not_callable" ? p_("EAPI_UI", "You cannot call this user") : _("Error"))
  false
end
def channel_summary(ch)
  name_parts=[ch.name]
  name_parts << EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemclosed", " "+p_("EAPI_Speech", "Closed")+" ", "⣏⣹⠉⢹", immediate: true) if ch.passworded
  name_parts << EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemrestricted", " "+p_("EAPI_Speech", "Restricted")+" ", "(*)", immediate: true) if ch.waiting_type>0
  sname=name_parts.size==1 ? name_parts[0] : EltenAPI::SpeechSequence.new(name_parts)
  susers=ch.users.map{|u|u.name}.join(", ")
  return sname, susers
  end
def list_channels(user=nil)
  setuser=nil
  timeout_break
        @chans=get_channelslist
        channels=[]
                lst_channels = TableBox.new(["", ""], [], index: 0, header: p_("Conference", "Channels"))
      locha = Proc.new{|chans|
      selected_index=lst_channels.index
      selected_id=selected_index>=0 ? channels[selected_index]&.id : nil
      knownlanguages = Session.languages.split(",").map{|lg|lg.upcase}
      channels = chans.find_all{|c|
      if LocalConfig["ConferenceShowUnknownLanguages", type: :bool] || knownlanguages.size==0 || knownlanguages.include?(c.lang[0..1].upcase)
      if user==nil
        c.users.size>0 || (c.groupid!=nil && c.groupid!=0) || c.creator==Session.name
      else
        c.creator==user
      end
    else
      false
      end
      }
      selt = channels.map{|ch|channel_summary(ch)}
      lst_channels.rows=selt
      lst_channels.reload
      lst_channels.index=channels.find_index{|ch|ch.id==selected_id} || [[selected_index, channels.size-1].min, 0].max
      lst_channels.clear_row_states
      channels.each_with_index{|ch,i|lst_channels.set_row_status(i, "conference_someoneonchannel", "", "") if ch.users.size>0}
      }
      locha.call(@chans)
      lst_channels.add_tip(p_("Conference", "Use Shift+Up/Down Arrow to move between open, waiting room and password-protected channels"))
      lst_channels.focus
  lst_channels.bind_context{|menu|
  ch=lst_channels.index>=0 ? channels[lst_channels.index] : nil
  if ch!=nil
    if ch.id!=Conference.channel.id
    menu.option(p_("Conference", "Join"), nil, "j") {
        ps=nil
if ch.passworded
        ps=input_text(p_("Conference", "Channel password"), flags: EditBox::Flags::Password, text: "", escapable: true)
    loop_update
  end
  if ps!=nil || !ch.passworded
    if !ch.passworded || ps!=nil
          unless Conference.join(ch.id, ps)
            alert(p_("Conference", "You cannot join this channel"))
          end
                    @chans=get_channelslist
  locha.call(@chans)
end
end
  lst_channels.focus
    }
  end
    menu.option(p_("Conference", "Add channel to quick actions"), nil, "q") {
      if QuickActions.create(Scene_Conference, ch.name+" (#{p_("Conference", "Channel")})", [nil, 0, Scene_Conference.channel_target(ch.id)])
        alert(p_("Conference", "Channel added to quick actions"), false)
      end
      lst_channels.focus
    }
  if ch.passworded==false
    if ch.followed==false
      menu.option(p_("Conference", "Follow"), nil, "l") {
      Conference.follow(ch.id)
speak(p_("Conference", "You are now following this channel"))
      @chans=get_channelslist
  locha.call(@chans)
      }
    else
            menu.option(p_("Conference", "Unfollow"), nil, "l") {
            Conference.unfollow(ch.id)
speak(p_("Conference", "You are no longer following this channel"))
      @chans=get_channelslist
  locha.call(@chans)
  }
        end
      end
      menu.option(p_("Conference", "Channel details"), nil, "d") {
  txt=ch.name+"\n"
  txt+=p_("Conference", "Creator")+": "+ch.creator+"\n" if ch.creator.is_a?(String) and ch.creator!=""
  txt+=p_("Conference", "Administrators")+": "+ch.administrators.join(", ")+"\n" if ch.administrators.is_a?(Array) and ch.administrators.size>0
  txt+=p_("Conference", "Language")+": "+ch.lang+"\n" if ch.lang!=""
  txt+=p_("Conference", "Number of followers: ")+ch.followers_count.to_s+"\n"
    txt+=p_("Conference", "This channel is password-protected.")+"\n" if ch.passworded
    txt+=p_("Conference", "A waiting room is enabled on this channel.")+"\n" if ch.waiting_type>0
    if ch.room_id!=nil
    txt+=p_("Conference", "Room ID")+": #{ch.room_id}\n"
    txt+=p_("Conference", "URL for joining using Web Browser")+":\n#{ch.join_url}\n\n" if ch.join_url!=nil
    end
  txt+=p_("Conference", "Channel bitrate")+": "+ch.bitrate.to_s+"kbps\n"
  txt+=p_("Conference", "Channel frame size")+": "+ch.framesize.to_s+"ms\n"
  txt+=p_("Conference", "Channels")+": "+((ch.channels==2)?("Stereo"):("Mono"))+"\n"
  txt+=p_("Conference", "Spatial audio mode")+": "
  case ch.spatialization
  when 0
txt+="Panning"
when 1
  txt+="HRTF"
  when 2
    txt+=p_("Conference", "Round table")
    end
  input_text(p_("Conference", "Channel details"), flags: EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly, text: txt, escapable: true)
  }
  if ch.administrators.include?(Session.name)
    menu.option(p_("Conference", "Edit channel"), nil, "e") {
  edit_channel(ch, @chans)
  delay(1)
  @chans=get_channelslist
  locha.call(@chans)
        lst_channels.focus
  }
    if ch.permanent && (ch.groupid==0 || ch.groupid==nil)
      menu.option(p_("Conference", "Delete channel"), nil, :del) {
        confirm(p_("Conference", "Are you sure you want to delete channel %{channel}?")%{:channel=>ch.name}) do
          if Conference.delete_channel(ch.id)
            play_sound("editbox_delete")
          else
            alert(_("Error"))
          end
          @chans=get_channelslist
          locha.call(@chans)
          lst_channels.focus
        end
      }
    end
    end
  end
  if Conference.channel.id!=0
    menu.option(p_("Conference", "Leave"), nil, "J") {
    Conference.leave
    @chans=get_channelslist
  locha.call(@chans)
  lst_channels.focus
    }
  end
  menu.option(p_("Conference", "Create channel"), nil, "n") {
  edit_channel(nil, @chans)
  delay(1)
  @chans=get_channelslist
  locha.call(@chans)
  lst_channels.focus
  }
  if Session.languages.size>0
         s=p_("Conference", "Show channels in unknown languages")
      s=p_("Conference", "Hide channels in unknown languages") if LocalConfig['ConferenceShowUnknownLanguages', type: :bool]
      menu.option(s) {
      LocalConfig['ConferenceShowUnknownLanguages'] = !LocalConfig['ConferenceShowUnknownLanguages', type: :bool]
@chans=get_channelslist
  locha.call(@chans)
  lst_channels.focus
      }
    end
    menu.option(p_("Conference", "Show private channels"), nil, "p") {
    knownlanguages = Session.languages.split(",").map{|lg|lg.upcase}
    users = @chans.find_all{|ch|LocalConfig["ConferenceShowUnknownLanguages", type: :bool] || knownlanguages.size==0 || knownlanguages.include?(ch.lang[0..1].upcase)}.map{|c|c.creator}.find_all{|u|u!=nil}.uniq.polsort
    ind = selector(users, header: p_("Conference", "Select user"), start_index: 0, cancel_index: -1)
    if ind>=0
      user = users[ind]
      setuser = user
      end
    }
  menu.option(p_("Conference", "Refresh"), nil, "r") {
  @chans=get_channelslist
  locha.call(@chans)
  lst_channels.focus
  }
  }
  loop do
    loop_update
    lst_channels.update
    if key_held?(:key_shift) && !modifier_held?(:main_modifier) && !modifier_held?(:option)
      direction = -1 if key_pressed?(:key_up)
      direction = 1 if key_pressed?(:key_down)
      if direction
        index = channel_group_target(channels, lst_channels.index, direction)
        if index
          lst_channels.index = index
          lst_channels.say_option
        end
      end
    end
    ch=lst_channels.index>=0 ? channels[lst_channels.index] : nil
    if lst_channels.selected? && ch!=nil
      return if Conference.channel.id==ch.id
      ps=nil
    ps=input_text(p_("Conference", "Channel password"), flags: EditBox::Flags::Password, text: "", escapable: true) if ch.passworded
    loop_update if ch.passworded
    if !ch.passworded || ps!=nil
      unless Conference.join(ch.id, ps)
        alert(p_("Conference", "You cannot join this channel"))
      end
      delay(1)
      return if Conference.channel.id!=0
      end
    end
    if setuser!=nil
      return list_channels(user)
      end
    if key_pressed?(:key_escape)
      if user==nil
        break
      else
        return list_channels
        end
      end
    end
  end
  def edit_channel(channel=nil, chans=nil)
    timeout_break
    chans=get_channelslist if chans==nil
if channel==nil
  channel=Conference::Channel.new
  channel.lang=Configuration.language.downcase[0..1]
  end
    bitrates = (6..510).to_a
    framesizes=[2.5, 5.0, 10.0, 20.0, 40.0, 60.0, 80.0, 100.0, 120.0]
    presets = [
[p_("Conference", "Audiophile"), 384, 20, 2, 1, 1, 0, 0],
[p_("Conference", "High quality"), 160, 40, 2, 1, 1, 0, 0],
[p_("Conference", "Standard quality"), 80, 40, 2, 1, 0, 0, 1],
[p_("Conference", "Standard quality with surround sound"), 96, 40, 1, 1, 0, 1, 1],
[p_("Conference", "Standard quality with round table"), 96, 40, 1, 1, 0, 2, 1],
[p_("Conference", "Quality for mobile or limited connections"), 56, 60, 2, 1, 0, 0, 1],
[p_("Conference", "Quality for mobile or limited connections with surround sound"), 64, 60, 1, 1, 0, 1, 1],
[p_("Conference", "Quality for mobile or limited connections with round table"), 64, 60, 1, 1, 0, 2, 1],
[p_("Conference", "Low quality"), 28, 60, 1, 2, 0, 0, 1],
]
prindex=presets.size
for preset in presets
  if channel.bitrate==preset[1] and channel.framesize==preset[2] and channel.channels==preset[3] and channel.vbr_type==preset[4] and channel.codec_application==preset[5] and channel.spatialization==preset[6] and ((channel.fec)?(1):(0))==preset[7] and channel.prediction_disabled==false
    prindex=presets.find_index(preset)
    end
  end
  prindex=2 if prindex==presets.size && channel.id==0
    langs = []
      langnames=[]
    lnindex = 0
    for lk in Lists.langs.keys
      l = Lists.langs[lk]
      if (channel.groupid==0 || channel.groupid==nil) || channel.lang.downcase[0..1]==lk.downcase[0..1]
      langnames.push(l["name"] + " (" + l["nativeName"] + ")")
      langs.push(lk)
      lnindex = langs.size - 1 if channel.lang.downcase[0..1] == lk.downcase[0..1]
      end
    end
    nameflags=0
    nameflags|=EditBox::Flags::ReadOnly if channel.groupid!=0 && channel.groupid!=nil
    kl=0
    case channel.key_len
    when 192
      kl=1
      when 128
        kl=2
        when 0
          kl=3
          end
    form = Form.new([
    edt_name = EditBox.new(p_("Conference", "Channel name"), type: nameflags, text: channel.name, quiet: true),
        lst_lang = ListBox.new(langnames, header: p_("Conference", "Language"), index: lnindex),
        edt_motd = EditBox.new(p_("Conference", "Message of the Day"), type: EditBox::Flags::MultiLine, text: channel.motd||"", quiet: true),
        lst_preset = ListBox.new(presets.map{|r|r[0]}+[p_("Conference", "Custom")], header: p_("Conference", "Quality preset"), index: prindex),
    lst_bitrate = ListBox.new(bitrates.map{|b|b.to_s+"kbps"}, header: p_("Conference", "Channel bitrate"), index: bitrates.find_index(channel.bitrate)||0),
    lst_framesize = ListBox.new(framesizes.map{|f|s=f.to_s;s=f.to_i.to_s if f.to_i==f;s+="ms"}, header: p_("Conference", "Channel frame size"), index: framesizes.find_index(channel.framesize)||0),
    lst_vbrtype = ListBox.new([p_("Conference", "Constant"), p_("Conference", "Variable"), p_("Conference", "Constrained variable")], header: p_("Conference", "Bitrate type"), index: channel.vbr_type),
    lst_application = ListBox.new(["VoIP", "Audio"], header: p_("Conference", "Codec application"), index: channel.codec_application),
    chk_fec = CheckBox.new(p_("Conference", "Enable forward error correction"), checked: channel.fec==true),
    chk_predictiondisabled = CheckBox.new(p_("Conference", "Disable encoding prediction"), checked: channel.prediction_disabled==true),    
    lst_channels = ListBox.new(["Mono", "Stereo"], header: p_("Conference", "Channels"), index: channel.channels-1),
    lst_spatialization = ListBox.new(["Panning", "HRTF", p_("Conference", "Round table")], header: p_("Conference", "Spatial audio mode"), index: channel.spatialization),
    chk_conference = CheckBox.new(p_("Conference", "Enable conference mode (only channel administrators and allowed users can speak)"), checked: channel.conference_mode>0),
    chk_p2p = CheckBox.new(p_("Conference", "Enable peer-to-peer connections"), checked: channel.p2p_enabled),
    edt_p2p_limit = EditBox.new(p_("Conference", "P2P participant limit (0 for unlimited)"), type: EditBox::Flags::Numbers, text: channel.p2p_participants_limit.to_s, quiet: true),
    chk_waiting = CheckBox.new(p_("Conference", "Enable waiting room"), checked: channel.waiting_type>0),
    chk_allowguests = CheckBox.new(p_("Conference", "Allow guests to join this channel"), checked: channel.allow_guests),
    lst_blacklist_policy = ListBox.new([
      p_("Conference", "Disabled"),
      p_("Conference", "Channel creator's blacklist"),
      p_("Conference", "Blacklists of all channel administrators")
    ], header: p_("Conference", "Block users from joining based on"), index: channel.blacklist_policy),
chk_hidden = CheckBox.new(p_("Conference", "Make this channel hidden"), checked: !channel.public),
    chk_permanent = CheckBox.new(p_("Conference", "Make this a permanent channel"), checked: channel.permanent),
    edt_width = EditBox.new(p_("Conference", "Channel width"), type: EditBox::Flags::Numbers, text: channel.width.to_s, quiet: true),
    edt_height = EditBox.new(p_("Conference", "Channel height"), type: EditBox::Flags::Numbers, text: channel.height.to_s, quiet: true),
    edt_password = EditBox.new(p_("Conference", "Channel password (leave this field blank to set a channel without a password)"), type: 0, text: channel.password||"", quiet: true),
    lst_encryption = ListBox.new(["AES 256 CTR", "AES 192 CTR", "AES 128 CTR", p_("Conference", "None")], header: p_("Conference", "Channel encryption"), index: kl),
    btn_create = Button.new(p_("Conference", "Create")),
    btn_cancel = Button.new(p_("Conference", "Cancel"))
    ], index: 0, silent: false, quiet: true)
    chk_p2p.on(:change) {
      if chk_p2p.checked
        form.show(edt_p2p_limit)
      else
        form.hide(edt_p2p_limit)
      end
    }
    chk_p2p.trigger(:change)
    chk_permanent.on(:change) {
    if !holds_premiumpackage("director") && !requires_premiumpackage("audiophile", p_("Conference", "Keep the channel available after the last participant leaves."))
    chk_permanent.checked = channel.permanent
      end
    }

    chk_conference.on(:change) {
    if !requires_premiumpackage("director", p_("Conference", "Restrict speaking to channel administrators and participants who have been given permission."))
    chk_conference.checked = channel.conference_mode>0
      end
    }
    edt_width.on(:change) {
    if !requires_premiumpackage("director", p_("Conference", "Set the width of the conference channel space."))
      edt_width.set_text(channel.width.to_s)
  end
  }
  edt_height.on(:change) {
    if !requires_premiumpackage("director", p_("Conference", "Set the height of the conference channel space."))
      edt_height.set_text(channel.height.to_s)
  end
  }
  chk_hidden.on(:change) {
    if !requires_premiumpackage("director", p_("Conference", "Keep the conference channel out of the public channel list."))
      chk_hidden.checked = !channel.public
  end
  }
  
    edt_width.select_all
    edt_height.select_all
    edt_name.select_all
    edt_motd.select_all
    if channel.id!=0
    btn_create.label=p_("Conference", "Edit")
    end
    if channel.conference_mode==0
      form.hide(chk_conference)
      end
  form.hide(chk_hidden) if (channel.groupid!=0 && channel.groupid!=nil)
  form.hide(lst_blacklist_policy) if channel.groupid!=0 && channel.groupid!=nil
  form.hide(chk_permanent) if (channel.groupid!=0 && channel.groupid!=nil) || (channel.permanent==false && (chans.find_all{|c|c.creator==Session.name && c.permanent==true}.size>=3))
  lst_preset.on(:move) {
  if presets.size>lst_preset.index
    preset=presets[lst_preset.index]
    lst_bitrate.index = bitrates.find_index(preset[1])
    lst_bitrate.trigger(:move)
    lst_framesize.index = framesizes.find_index(preset[2])
    lst_channels.index = preset[3]-1
    lst_spatialization.index = preset[6]
        lst_application.index = preset[5]
    lst_vbrtype.index = preset[4]
    chk_fec.checked=preset[7]
    chk_predictiondisabled.checked=false
    lst_bitrate.trigger(:move)
    lst_spatialization.trigger(:move)
    form.hide(lst_bitrate)
    form.hide(lst_framesize)
    form.hide(lst_vbrtype)
    form.hide(lst_application)
    form.hide(lst_channels)
   form.hide(lst_spatialization)
   form.hide(chk_fec)
   form.hide(chk_predictiondisabled)
  else
    form.show(lst_bitrate)
    form.show(lst_framesize)
  form.show(lst_vbrtype)
 form.show(lst_application)
  form.show(lst_channels)
    form.show(lst_spatialization)
    form.show(chk_fec)
    form.show(chk_predictiondisabled)
    end
  }
  lst_preset.trigger(:move)  
  lst_bitrate.on(:move) {
    bitrate=bitrates[lst_bitrate.index]
          for i in 0...framesizes.size
            c=framesizes[i]*bitrates[lst_bitrate.index]/8*1000/1024
        if c>1280 || c<=5
          lst_framesize.disable_item(i)
          else
            lst_framesize.enable_item(i)
            end
      end
          }
    lst_bitrate.trigger(:move)
    lst_spatialization.on(:move) {
          if lst_spatialization.index==0
            lst_channels.enable_item(1)
          else
            lst_channels.disable_item(1)
            end
    }
    btn_cancel.on(:press) {form.resume}
    form.accept_button=btn_create
    form.cancel_button=btn_cancel
    btn_create.on(:press) {
    suc=true
    suc=false if edt_name.text==""
    p2p_limit_valid=edt_p2p_limit.text.match?(/\A[0-9]+\z/) && edt_p2p_limit.text.to_i<=0x7fffffff
    p2p_limit=p2p_limit_valid ? edt_p2p_limit.text.to_i : channel.p2p_participants_limit
    if suc && chk_p2p.checked && !p2p_limit_valid
      alert(p_("Conference", "Enter a non-negative P2P participant limit"))
      suc=false
    end
    if suc && (edt_height.text.to_i<1 || edt_height.text.to_i<1)
      alert(p_("Conference", "Channel width and height must be at least 1"))
      suc=false
    end
    if suc && (edt_width.text.to_i>225 || edt_height.text.to_i>225)
      alert(p_("Conference", "%{value} is the maximum allowed channel width and height")%{:value=>"225"})
      suc=false
    end
    if suc
      name=edt_name.text
      motd=edt_motd.text
            bitrate=bitrates[lst_bitrate.index]
      framesize=framesizes[lst_framesize.index]
      vbr_type = lst_vbrtype.index
      codec_application = lst_application.index
      prediction_disabled=chk_predictiondisabled.checked
      fec=chk_fec.checked
      public=!chk_hidden.checked
      password=nil
      password=edt_password.text if edt_password.text!=""
      spatialization=lst_spatialization.index
      channels=lst_channels.index+1
      lang=''
      if langs.size>0
      lang=langs[lst_lang.index]
      end
      width=edt_width.text.to_i
      height=edt_height.text.to_i
            waiting_type=chk_waiting.checked ? 1 : 0
            conference_mode=chk_conference.checked ? 1 : 0
            allow_guests=chk_allowguests.checked
            blacklist_policy=lst_blacklist_policy.index
      permanent = chk_permanent.checked
key_len=256
case lst_encryption.index
when 1
  key_len=192
  when 2
    key_len=128
    when 3
      key_len=0
end
      if channel.id==0
      Conference.create(name, public, bitrate, framesize, vbr_type, codec_application, prediction_disabled, fec, password, spatialization, channels, lang, width, height, key_len, waiting_type, permanent, motd, allow_guests, conference_mode, blacklist_policy, chk_p2p.checked, p2p_limit)
    else
      Conference.edit(channel.id, name, public, bitrate, framesize, vbr_type, codec_application, prediction_disabled, fec, password, spatialization, channels, lang, width, height, key_len, waiting_type, permanent, motd, allow_guests, conference_mode, blacklist_policy, chk_p2p.checked, p2p_limit)
      end
      form.resume
      end
    }
    form.wait
  end
  private
  def join_target(target)
    id=target["id"].to_i
    @chans=get_channelslist
    ch=@chans.find{|c|c.id==id}
    if ch==nil
      alert(p_("Conference", "This channel no longer exists."))
      return
    end
    ps=nil
    if ch.passworded
      ps=input_text(p_("Conference", "Channel password"), flags: EditBox::Flags::Password, text: "", escapable: true)
      loop_update
      return if ps==nil
    end
    unless Conference.join(ch.id, ps)
      alert(p_("Conference", "You cannot join this channel"))
    end
    delay(1)
  end
  def look_around
    channel = Conference.channel
    x, y, direction = Conference.get_coordinates
    angle = direction * Math::PI / 180
    nearby = channel.users.filter_map do |user|
      next if user.waiting || user.id == Conference.userid
      tx, ty = Conference.get_coordinates(user.id)
      next unless x > 0 && y > 0 && tx > 0 && ty > 0
      dx, dy = tx - x, ty - y
      distance = Math.hypot(dx, dy)
      next if distance > 20
      lateral = dx * Math.cos(angle) + dy * Math.sin(angle)
      pan = 50 + 50 * (lateral / 8.0).clamp(-1, 1)
      [distance, user.name, pan]
    end
    if nearby.empty?
      alert(p_("Conference", "No participants nearby"))
      return
    end
    nearby.sort_by!{|distance, name, _pan| [distance, name]}
    indexed = Configuration.soundthemeactivation && speech_indexes_supported?
    parts = nearby.flat_map do |distance, name, pan|
      steps = distance.round
      label = np_("Conference", "%{name}, %{count} step", "%{name}, %{count} steps", steps) % {name: name, count: steps}
      if indexed
        cue = EltenAPI::SpeechCommands::CustomCommand.new do
          play_sound("listbox_focus", pan: pan, pitch: distance > 15 ? 75 : 100)
        end
        [cue, label + "\r\n"]
      else
        direction = if pan < 50
          p_("Conference", "left")
        elsif pan > 50
          p_("Conference", "right")
        else
          p_("Conference", "centre")
        end
        [p_("Conference", "%{participant}, %{direction}") % {participant: label, direction: direction} + "\r\n"]
      end
    end
    @look_around_sequence = EltenAPI::SpeechSequence.new(parts)
    speak(@look_around_sequence, limit: 0)
  end

  def get_channelslist
    Conference.update_channels
if Conference.channels==[]
    Conference.update_channels
  end
  Conference.channels.sort_by{|ch| [channel_access_group(ch), -ch.users.size, ch.id]}
end

def channel_access_group(channel)
  return 2 if channel.passworded
  channel.waiting_type > 0 ? 1 : 0
end

def channel_group_target(channels, index, direction)
  return if index < 0 || !channels[index]
  starts = channels.each_index.select{|i| i == 0 || channel_access_group(channels[i]) != channel_access_group(channels[i - 1])}
  return if starts.size < 2
  group = starts.rindex{|i| i <= index}
  starts[(group + direction) % starts.size]
end
def chanobjects
  objs=Conference.channel.objects.deep_dup
  selt=objs.map{|o|
  if o.x==0||o.y==0
    p_("Conference", "%{name}, everywhere")%{:name=>o.name}
  else
    p_("Conference", "%{name}, located at %{x}, %{y}")%{:name=>o.name, :x=>o.x.to_s, :y=>o.y.to_s}
    end
  }
  sel=ListBox.new(selt, header: p_("Conference", "Channel scenery"), index: 0, flags: 0, quiet: false)
  sel.bind_context{|menu|
  menu.option(p_("Conference", "Add object"), nil, "n") {
  o=getobject
  if o!=nil
    Conference.object_add(o[0], o[1], o[2])
    delay(2)
     objs=Conference.channel.objects.deep_dup
  selt=objs.map{|o|
  if o.x==0||o.y==0
    p_("Conference", "%{name}, everywhere")%{:name=>o.name}
  else
    p_("Conference", "%{name}, located at %{x}, %{y}")%{:name=>o.name, :x=>o.x.to_s, :y=>o.y.to_s}
    end
  } 
  sel.options=selt
end
sel.focus
  }
  if objs.size>0
    if objs[sel.index].x!=0 && objs[sel.index].y!=0
      menu.option(p_("Conference", "Go to object"), nil, "g") {
      Conference.goto(objs[sel.index].x, objs[sel.index].y)
      }
      end
    menu.option(p_("Conference", "Remove object"), nil, :del) {
      Conference.object_remove(objs[sel.index].id)
      objs.delete_at(sel.index)
      sel.options.delete_at(sel.index)
  }
    end
  }
  loop do
    loop_update
    sel.update
    break if key_pressed?(:key_escape)
  end
  loop_update
  end
  def getobject
    objs = []
    lst_objects = ListBox.new([], header: p_("Conference", "Available objects"), keys: [])
    btn_upload = Button.new(p_("Conference", "Upload new sound"))
    lst_position = ListBox.new([p_("Conference", "Here"), p_("Conference", "Everywhere")], header: p_("Conference", "Object position"))
    btn_ok = Button.new(p_("Conference", "Place object"))
    btn_cancel = Button.new(_("Cancel"))
    form = Form.new([lst_objects, btn_upload, lst_position, btn_ok, btn_cancel], index: 0, silent: false, quiet: true)
    can_upload = false
    form.hide(btn_upload)
    update_list = lambda do |uploaded_name = nil, resources: nil|
      begin
        resources ||= EltenLink::ConferenceResources.list(elten_link)
      rescue EltenLink::Error => e
        Log.warning("Conference resources list failed: #{e.message}")
        alert(_("Error"))
        next
      end
      previous_ids = objs.map{|o| o['resid']}
      objs = resources
      lst_objects.update_options(objs.map{|o| o['name']}, keys: objs.map{|o| o['resid']})
      if uploaded_name
        matches = objs.each_index.select do |i|
          obj = objs[i]
          obj['owner'] == Session.name && obj['name'] == uploaded_name && !previous_ids.include?(obj['resid'])
        end
        lst_objects.index = matches.first if matches.one?
      end
      can_upload = objs.count{|o| o['owner'] == Session.name} < 10
      if can_upload
        form.show(btn_upload)
      else
        form.hide(btn_upload)
      end
    end
    update_list.call
    upload = proc do
      name = upload_conference_object
      if name
        update_list.call(name)
        form.index = lst_objects
      end
      form.focus
    end
    btn_upload.on(:press, &upload)
    lst_objects.bind_context do |menu|
      menu.option(p_("Conference", "Upload new sound"), &upload) if can_upload
      obj = objs[lst_objects.index]
      if obj && obj['owner'] == Session.name && Conference.channel.objects.none?{|o| o.resid == obj['resid']}
        menu.option(p_("Conference", "Delete")) do
          begin
            EltenLink::ConferenceResources.delete(elten_link, obj['resid'])
            update_list.call(resources: objs.reject { |resource| resource['resid'] == obj['resid'] })
            alert(p_("Conference", "Object deleted"))
          rescue EltenLink::Error => e
            Log.warning("Conference resource delete failed: #{e.message}")
            alert(_("Error"))
          end
          form.focus
        end
      end
    end
    form.cancel_button = btn_cancel
    btn_cancel.on(:press) { form.resume }
    btn_ok.on(:press) do
      obj = objs[lst_objects.index]
      return ["$" + obj['resid'], obj['name'], lst_position.index] if obj
      form.resume
    end
    form.wait
    nil
  end

  def upload_conference_object
    return unless requires_premiumpackage("director", p_("Conference", "Upload an audio file to place it as a sound object in a channel."))
    file = get_file(p_("Conference", "Select audio file"), path: EltenPath.with_separator(Dirs.documents), save: false, extensions: [".mp3", ".wav", ".ogg", ".mod", ".m4a", ".flac", ".wma", ".opus", ".aac", ".aiff", ".w64"])
    return unless file
    if File.size(file) > 16777216
      alert(p_("Conference", "This file is too large"))
      return
    end
    name = File.basename(file, File.extname(file))
    client = elten_link
    Tasks.run(title: p_("Conference", "Uploading sound. Press Escape to cancel."), show_after: 0) do |_progress, token|
      File.open(file, "rb") { |input| EltenLink::ConferenceResources.add(client, name, input, cancellation_token: token) }
    end
    name
  rescue Tasks::Cancelled
    nil
  rescue SystemCallError
    alert(p_("Conference", "Could not read the selected sound file."))
    nil
  rescue EltenLink::Error => error
    status = Integer(error.status, exception: false)
    reason = %w[network_error timeout invalid_json].include?(error.code) ? error.code : "api_error"
    Log.warning("Conference resource upload failed: #{reason}, status=#{status || "unknown"}")
    alert(conference_upload_error(error.code, status))
    nil
  end

  def conference_upload_error(code, status)
    case status
    when 401, 403 then return p_("Conference", "The server denied permission to upload this sound.")
    when 413 then return p_("Conference", "This file is too large")
    when 415 then return p_("Conference", "The server does not accept this sound format.")
    when 400..599 then return p_("Conference", "The server rejected the sound upload.")
    end

    case code
    when "timeout" then p_("Conference", "The sound upload timed out.")
    when "network_error" then p_("Conference", "A network error interrupted the sound upload.")
    else p_("Conference", "The server could not confirm the sound upload.")
    end
  end
  def save
    return start_conference_recording(separate: false) unless Conference.saving?

    Conference.end_save
    delay(2)
    alert(p_("Conference", "Save completed"))
  end

  def fullsave
    return save if Conference.saving?

    start_conference_recording(separate: true)
  end

  def start_conference_recording(separate:)
    dialog_open
    default_directory = EltenPath.join(Dirs.user, "Music")
    default_directory = Dirs.user unless File.directory?(default_directory)
    destination = FilesTree.new(p_("Conference", "Destination"), path: default_directory,
      hide_files: true, remember_directory_as: "ConferenceRecording")
    name = Time.now.strftime("Conference_%Y%m%d%H%M")
    name += ".ogg" unless separate
    name_label = separate ? p_("Conference", "Directory name") : p_("Conference", "File name")
    filename = EditBox.new(name_label, type: 0, text: name, quiet: true)
    save_button = Button.new(_("Save"))
    cancel = Button.new(_("Cancel"))
    form = Form.new([destination, filename, save_button, cancel], index: 0, silent: false, quiet: true)
    form.cancel_button = cancel
    cancel.on(:press) { form.resume }
    save_button.on(:press) do
      folder = destination.selected
      unless File.directory?(folder.to_s)
        alert(p_("Conference", "The recording destination is unavailable. Choose another folder."))
        next
      end

      path = EltenPath.join(folder, filename.text)
      path += ".ogg" if !separate && File.extname(path).downcase != ".ogg"
      started = separate ? Conference.begin_fullsave(path) : Conference.begin_save(path)
      if started
        destination.remember_directory(folder)
        alert(p_("Conference", "Saving started"))
        form.resume
      else
        alert(p_("Conference", "Could not start saving the conference. Check the destination folder and file name."))
      end
    end
    form.wait
  ensure
    dialog_close
  end

def generate_pushtotalkkeyslabel
  kb=[]
  ks=Conference.pushtotalk_keys
  for k in ks.sort
  case k
  when 0x10
    kb.push("SHIFT")
    when 0x11
      kb.push("CTRL")
      when 0x12
        kb.push("ALT")
        when 0x13
          kb.push(p_("Conference", "Pause key"))
        when 0xA0
    kb.push("SHIFT ("+p_("Conference", "Left")+")")
    when 0xA2
      kb.push("CTRL ("+p_("Conference", "Left")+")")
      when 0xA4
        kb.push("ALT ("+p_("Conference", "Left")+")")
                when 0xA1
    kb.push("SHIFT ("+p_("Conference", "Right")+")")
    when 0xA3
      kb.push("CTRL ("+p_("Conference", "Right")+")")
      when 0xA5
        kb.push("ALT ("+p_("Conference", "Right")+")")
      else
        ar=[false]*256
        ar[k]=true
        if (c=getkeychar(ar))!=""
          kb.push(get_character_name(c,true))
        else
          kb=[]
          break
          end
  end
end
if kb.size==0
  return p_("Conference", "Set push-to-talk shortcut")
else
  return p_("Conference", "Push-to-talk shortcut")+": "+kb.join("+")
  end
end
def pushtotalk_setkeys
timeout_break
  ks=Conference.pushtotalk_keys
  keys=(65..90).to_a+(0x30..0x39).to_a+[0x20, 0xbc, 0xbd, 0xbe, 0xbf]
keymapping=keys.map{|k|kbs=[false]*256;kbs[k]=true;get_character_name(getkeychar(kbs), true)}
adds={
0x13=>p_("Conference", "Pause key"),
}
adds.each{|k|keys.push(k[0]);keymapping.push(k[1])}
keys.insert(0, 0)
keymapping.insert(0, p_("Conference", "No key"))
mds=["SHIFT", "CTRL", "ALT"]
form=Form.new([
  lst_modifiers = ListBox.new(mds.map{|m|m+" ("+p_("Conference", "Any")+")"}+mds.map{|m|m+" ("+p_("Conference", "Left")+")"}+mds.map{|m|m+" ("+p_("Conference", "Right")+")"}, header: p_("Conference", "Modifiers"), index: 0, flags: ListBox::Flags::MultiSelection),
  lst_key = ListBox.new(keymapping, header: p_("Conference", "Key")),
  btn_ok = Button.new(_("Save")),
  btn_cancel = Button.new(_("Cancel"))
  ], index: 0, silent: false, quiet: true)
  form.cancel_button=btn_cancel
  form.accept_button=btn_ok
  lst_modifiers.selected[0]=ks.include?(0x10)
  lst_modifiers.selected[1]=ks.include?(0x11)
  lst_modifiers.selected[2]=ks.include?(0x12)
  lst_modifiers.selected[3] = ks.include?(0xA0)
  lst_modifiers.selected[4]=ks.include?(0xA2)
  lst_modifiers.selected[5]=ks.include?(0xA4)
    lst_modifiers.selected[6] = ks.include?(0xA1)
  lst_modifiers.selected[7]=ks.include?(0xA3)
  lst_modifiers.selected[8]=ks.include?(0xA5)
  for k in ks
    if keys.include?(k)
      lst_key.index=keys.find_index(k)
      break
      end
    end
    btn_cancel.on(:press) {form.resume}
    btn_ok.on(:press) {
    ks=[]
    ks.push(0x10) if lst_modifiers.selected[0]
    ks.push(0x11) if lst_modifiers.selected[1]
    ks.push(0x12) if lst_modifiers.selected[2]
    ks.push(0xA0) if lst_modifiers.selected[3]
    ks.push(0xA2) if lst_modifiers.selected[4]
    ks.push(0xA4) if lst_modifiers.selected[5]
    ks.push(0xA1) if lst_modifiers.selected[6]
    ks.push(0xA3) if lst_modifiers.selected[7]
    ks.push(0xA5) if lst_modifiers.selected[8]
    ks.push(keys[lst_key.index]) if lst_key.index>0
    if ks.size>0
    LocalConfig["ConferencePushToTalkKeys"]=ks
    Conference.pushtotalk_keys=ks
    form.resume
  else
    speak(p_("Conference", "No keys selected"))
    end
    }
  form.wait
end
def setvolumes
timeout_break
  self.class.setvolumes
  end
def self.setvolumes
  dialog_open
  form=Form.new([
  lst_inputvolume = ListBox.new((0..300).to_a.reverse.map{|v|v.to_s+"%"}, header: p_("Conference", "Input volume"), index: 300-Conference.input_volume),
          lst_outputvolume = ListBox.new((0..100).to_a.reverse.map{|v|v.to_s+"%"}, header: p_("Conference", "Master volume"), index: 100-Conference.output_volume),
        lst_streamvolume = ListBox.new((0..100).to_a.reverse.map{|v|v.to_s+"%"}, header: p_("Conference", "Stream volume"), index: 100-Conference.stream_volume),
        btn_close = Button.new(p_("Conference", "Close"))
  ], index: 0, silent: false, quiet: true)
      lst_inputvolume.on(:move) {
    Conference.input_volume=300-lst_inputvolume.index
    }
    lst_outputvolume.on(:move) {
    Conference.output_volume=100-lst_outputvolume.index
    }
    lst_streamvolume.on(:move) {
    Conference.stream_volume=100-lst_streamvolume.index
    }
    btn_close.on(:press) {form.resume}
    form.cancel_button=btn_close
    form.accept_button=btn_close
    form.wait
    dialog_close
  end
  
  def showstatus
timeout_break
    st=@status
    edt = EditBox.new(p_("Conference", "Status"), type: EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly, text: st)
    edt.focus
    loop do
      loop_update
      edt.update
      break if key_pressed?(:key_escape)
      if @status!=st
        st=@status
        edt.set_text(st, false)
        end
    end
    @form.focus
    end
  
  def self.select_stream_card(action, monitor: true, location: false)
    devices = Audio.input_devices
    names = devices.map do |device|
      device.loopback? ? "#{device.name} (#{p_("Conference", "Loopback device")})" : device.name
    end
    cards = ListBox.new(names, header: p_("Conference", "Select sound card to stream"))
    devices.each_with_index { |device, i| cards.disable_item(i) if device.disabled? }
    listen = CheckBox.new(p_("Conference", "Monitor this input"), checked: true) if monitor
    if location
      options = [p_("Conference", "Right next to me"), p_("Conference", "Here"), p_("Conference", "Everywhere")]
      place = ListBox.new(options, header: p_("Conference", "Location"))
    end
    accept = Button.new(action)
    cancel = Button.new(_("Cancel"))
    form = Form.new([cards, listen, place, accept, cancel].compact, index: 0, silent: false, quiet: true)
    form.accept_button = accept
    form.cancel_button = cancel
    selected = nil
    accept.on(:press) do
      selected = devices[cards.index] if cards.index >= 0
      form.resume
    end
    cancel.on(:press) { form.resume }
    form.wait
    yield selected, names[cards.index], listen&.checked, place&.index if selected&.enabled?
  end

  def context_streaming(menu)
    menu.option(p_("Conference", "Channel scenery"), nil, "o") {chanobjects}
    cardset = false
   cardset = true if Conference.mystreams.sources.find{|s|!s.scrollable}!=nil
for s in Conference.mystreams.streams
  cardset = true if s.sources.find{|s|!s.scrollable}!=nil
  end
    if cardset
menu.option(p_("Conference", "Remove sound card stream")) {
td=[]
for i in 0...Conference.mystreams.sources.size
  td.push(i) if !Conference.mystreams.sources[i].scrollable
end
td.reverse.each{|q|Conference.removesource(-1, q)}
td=[]
for i in 0...Conference.mystreams.streams.size
  td.push(i) if Conference.mystreams.streams[i].sources.find{|s|!s.scrollable}!=nil
end
td.reverse.each{|q|Conference.stream_remove(q)}
}
else
menu.option(p_("Conference", "Stream from sound card")) {
  self.class.select_stream_card(p_("Conference", "Stream")) do |device, _, listen|
    Conference.stream_add_card(device.id, device.name, 0, 0, !listen)
  end
  @form.focus
}
end
streaming = false
streaming = true if Conference.mystreams.sources.find{|s|s.scrollable}!=nil
for s in Conference.mystreams.streams
  streaming = true if s.sources.find{|s|s.scrollable}!=nil
  end
if streaming
menu.option(p_("Conference", "Remove audio stream"), nil, "i") {
td=[]
for i in 0...Conference.mystreams.sources.size
  td.push(i) if Conference.mystreams.sources[i].scrollable
end
td.reverse.each{|q|Conference.removesource(-1, q)}
td=[]
for i in 0...Conference.mystreams.streams.size
  td.push(i) if Conference.mystreams.streams[i].sources.find{|s|s.scrollable}!=nil
end
td.reverse.each{|q|Conference.stream_remove(q)}
}
    menu.option(p_("Conference", "Scroll backward"), nil, "[") {Conference.scrollstream(-5)}
    menu.option(p_("Conference", "Scroll forward"), nil, "]") {Conference.scrollstream(5)}
    menu.option(p_("Conference", "Toggle pause"), nil, "p") {Conference.togglestream}
else
menu.option(p_("Conference", "Stream audio file"), nil, "i") {
formats=[".mp3",".wav",".ogg",".mod",".m4a",".flac",".wma",".opus",".aac",".aiff",".w64"]
video_formats=[".avi", ".mp4", ".mov", ".mkv"]
formats+=video_formats
      file=get_file(p_("Conference", "Select audio file"), path: EltenPath.with_separator(Dirs.documents), save: false, extensions: formats)
      if file!=nil && (!video_formats.include?(File.extname(file).downcase) || requires_premiumpackage("audiophile"))
        Conference.stream_add_file(file, File.basename(file, File.extname(file)), 0, 0)
      end
      @form.focus
}
end
  if Conference.shoutcast?
    menu.option(p_("Conference", "Remove shoutcast stream")) {
    if requires_premiumpackage("director", p_("Conference", "Remove the outgoing stream to the Shoutcast server."))
    Conference.remove_shoutcast
    end
    }
  else
    menu.option(p_("Conference", "Stream this conference to a shoutcast server")) {
    if requires_premiumpackage("director", p_("Conference", "Broadcast the channel to a Shoutcast or Icecast server."))
    bitrates=[96, 128, 192, 256, 320]
    form = Form.new([
    lst_type = ListBox.new(["Shoutcast V2", "Shoutcast V1", "Icecast"], header: p_("Conference", "Server type")),
    edt_host = EditBox.new(p_("Conference", "Server"), type: 0, text: "", quiet: true),
    edt_port = EditBox.new(p_("Conference", "Port"), type: EditBox::Flags::Numbers, text: "8000", quiet: true),
    edt_streamid = EditBox.new(p_("Conference", "Stream ID"), type: EditBox::Flags::Numbers, text: "1", quiet: true),
    edt_username = EditBox.new(p_("Conference", "Username (empty for no user)"), type: 0, text: "", quiet: true),
    edt_password = EditBox.new(p_("Conference", "Password"), type: EditBox::Flags::Password, text: "", quiet: true),
    edt_name = EditBox.new(p_("Conference", "Stream name"), type: 0, text: "", quiet: true),
    lst_bitrate = ListBox.new(bitrates.map{|b|b.to_s+"kbps"}, header: p_("Conference", "Stream bitrate"), index: 1),
    chk_pub = CheckBox.new(p_("Conference", "Make this stream public")),
    btn_start = Button.new(p_("Conference", "Start")),
    btn_cancel = Button.new(_("Cancel"))
    ], index: 0, silent: false, quiet: true)
    btn_cancel.on(:press) {form.resume}
    form.cancel_button=btn_cancel
    lst_type.on(:move) {
    case lst_type.index
    when 0
      form.show(edt_username)
      form.show(edt_password)
      form.show(edt_streamid)
      when 1
        form.hide(edt_username)
      form.show(edt_password)
      form.hide(edt_streamid)
        when 2
          form.show(edt_username)
      form.show(edt_password)
      form.show(edt_streamid)
    end
    }
    btn_start.on(:press) {
    server=edt_host.text+":"+edt_port.text
    case lst_type.index
  when 0
    server+=","+edt_streamid.text
    when 2
      server+="/"+edt_streamid.text
    end
  pass=""
  if (lst_type.index==0 || lst_type.index==2) && edt_username.text!=""
    pass=edt_username.text+":"
  end
  pass+=edt_password.text
  name=edt_name.text
  name=nil if name==""
  bitrate=bitrates[lst_bitrate.index]
  pub=chk_pub.checked
  Conference.set_shoutcast(server, pass, name, pub, bitrate)
  form.resume
    }
    form.wait
    @form.focus
end
    }
end
menu.option(p_("Conference", "My streams"), nil, "I") {mystreams}
menu.option(p_("Conference", "Channel streams"), nil, "N") {streams}
end

def context(menu)
  if Conference.channel.conference_mode==1
    allowed=false
requested=false
    for u in Conference.channel.users
  if u.id==Conference.userid
    allowed=true if u.speech_allowed
    requested=true if u.speech_requested
    end
end
  if !Conference.channel.administrators.include?(Session.name)
    if !allowed
      if !requested
  menu.option(p_("Conference", "Request speech"), nil, "=") {
  Conference.speech_request
  play_sound("conference_speechrequest")
  }
else
  menu.option(p_("Conference", "Refrain speech"), nil, "-") {
  Conference.speech_refrain
  play_sound("conference_speechdeny")
  }
  end
end
end
    end
      menu.submenu(p_("Conference", "Streaming")) {|m|context_streaming(m)}
  s=p_("Conference", "Mute microphone")
  s=p_("Conference", "Unmute microphone") if Conference.muted
  menu.option(s, nil, "M") {
  Conference.muted=!Conference.muted
  if Conference.muted
      speak(p_("Conference", "Microphone muted"))
    else
      speak(p_("Conference", "Microphone unmuted"))
      end
  }
  menu.option(p_("Conference", "Adjust volumes"), nil, "u") {
  setvolumes
  }
  if Conference.saving?
    menu.option(p_("Conference", "Finish saving"), nil, "s") {
    save
    }
    else
    menu.submenu(p_("Conference", "Save this conference to a file")) {|m|
    m.option(p_("Conference", "Save mixed stream to a file"), nil, "s") {
    save
    }
    m.option(p_("Conference", "Save separate streams (experimental)"), nil, "S") {
    if requires_premiumpackage("audiophile", p_("Conference", "Record the conference as separate audio streams."))
    fullsave
    end
    }
    }
    end
  menu.submenu(p_("Conference", "Push-to-talk")) {|m|
  if Conference.pushtotalk_keys!=[]
  s=p_("Conference", "Enable push-to-talk")
  s=p_("Conference", "Disable push-to-talk") if Conference.pushtotalk
  m.option(s, nil, "k") {
  Conference.pushtotalk=!Conference.pushtotalk
  if Conference.pushtotalk==false
  alert(p_("Conference", "Push-to-talk disabled"))
else
  alert(p_("Conference", "Push-to-talk enabled"))
    end
  LocalConfig["ConferencePushToTalk"] = Conference.pushtotalk
  }
  end
s=generate_pushtotalkkeyslabel
m.option(s) {
pushtotalk_setkeys
@form.focus
}
  }
  menu.option(p_("Conference", "VST chain"), nil, "T") {
  if requires_premiumpackage("audiophile", p_("Conference", "Apply VST effects to your conference audio."))
  insert_scene(Scene_Conference_VSTS.new)
  end
  }
  menu.submenu(p_("Conference", "Miscellaneous")) {|m|
  m.option(p_("Conference", "Roll a 6-sided die"), nil, "d") {Conference.diceroll}
  m.option(p_("Conference", "Roll a custom die"), nil, "D") {
self.class.custom_diceroll
  }
    }
  menu.option(p_("Conference", "Show status")) {showstatus}
menu.option(p_("Conference", "Change output sound card")) {
if requires_premiumpackage("director", p_("Conference", "Play conference audio through a separate output device."))
      cards = [p_("Conference", "Use Elten sound card")] + Audio.output_devices.reject(&:default_alias?).map(&:name)
      cardid=-1
form=Form.new([
lst_card = ListBox.new(cards, header: p_("Conference", "Select sound card")),
btn_cardok = Button.new(p_("Conference", "Select")),
btn_cardcancel = Button.new(_("Cancel"))
], index: 0, silent: false, quiet: true)
btn_cardcancel.on(:press) {form.resume}
btn_cardok.on(:press) {
cardid=lst_card.index
form.resume
}
form.cancel_button=btn_cardcancel
form.accept_button = btn_cardok
form.wait
if cardid>-1
card=nil
card=cards[cardid] if cardid>0
        Conference.set_device(card)
      end
      @form.focus
      end
}
if Conference.channel.id!=0
  menu.submenu(p_("Conference", "Channel")) {|m|
  if Conference.channel.groupid==0 || Conference.channel.groupid==nil
  m.option(p_("Conference", "Show banned users"), nil, "B") {
  showbanned
  @form.focus
  }
  end
    m.option(p_("Conference", "Show channel administrators")) {
  showadministrators
  @form.focus
  }
  if Conference.channel.administrators.include?(Session.name)
    if Conference.channel.groupid==0 || Conference.channel.groupid==nil
  m.option(p_("Conference", "Show channel whitelist"), nil, "L") {
  showwhitelist
  @form.focus
  }
  end
    m.option(p_("Conference", "Edit channel"), nil, "e") {
  edit_channel(Conference.channel, nil)
  }
end
}
  end
  menu.option(p_("Conference", "Show channels"), nil, "h") {
  list_channels
loop_update
@form.focus
  }
end
def showbanned
  banned=[]
  lst_banned = ListBox.new([], header: p_("Conference", "Banned users"))
  refr=Proc.new {
  banned=Conference.channel.banned
  lst_banned.options=banned
  }
  refr.call
  lst_banned.bind_context{|menu|
  if banned.size>0
    menu.useroption(banned[lst_banned.index])
    if Conference.channel.administrators.include?(Session.name) && (Conference.channel.groupid==0 || Conference.channel.groupid==nil)
      menu.option(p_("Conference", "Unban"), nil, :del) {
        user = banned[lst_banned.index]
        if user != nil
          confirm(p_("Conference", "Are you sure you want to unban %{user}?") % { user: user }) do
            Conference.unban(user)
            refr.call
          end
          lst_banned.focus
        end
      }
    end
  end
  if Conference.channel.administrators.include?(Session.name) && (Conference.channel.groupid==0 || Conference.channel.groupid==nil)
  menu.option(p_("Conference", "Ban user"), nil, "n") {
  user=input_user(p_("Conference", "User to ban"))
if user!=nil
  if user_exists(user)
    Conference.ban(user)
    refr.call
        lst_banned.focus
  end
end
  }
  end
menu.option(_("Refresh"), nil, "r") {
refr.call
lst_banned.focus
}
  }
  dialog_open
      lst_banned.focus
  loop do
    loop_update
    lst_banned.update
    break if key_pressed?(:key_escape)
  end
  dialog_close
end
def showadministrators
  administrators=[]
  lst_administrators = ListBox.new([], header: p_("Conference", "administrators"))
  refr=Proc.new {
  administrators=Conference.channel.administrators
  lst_administrators.options=administrators
  }
  refr.call
  lst_administrators.bind_context{|menu|
  if administrators.size>0
menu.useroption(administrators[lst_administrators.index])
  end
if Conference.channel.administrators.include?(Session.name)
  if Conference.channel.groupid==0 || Conference.channel.groupid==nil
  menu.option(p_("Conference", "Add administrator"), nil, "n") {
  user=input_user(p_("Conference", "User to grant administration privileges to"))
if user!=nil
  if user_exists(user)
    Conference.admin(user)
    refr.call
        lst_administrators.focus
  end
  end
  }
if administrators.size>0 && Conference.channel.creator==Session.name && administrators[lst_administrators.index]!=Session.name
  menu.option(p_("Conference", "Delete"), nil, :del) {
Conference.unadmin(administrators[lst_administrators.index])
    refr.call
        lst_administrators.focus
play_sound("editbox_delete")
}
  end
  
  end
  end
menu.option(_("Refresh"), nil, "r") {
refr.call
lst_administrators.focus
}
  }
  dialog_open
      lst_administrators.focus
  loop do
    loop_update
    lst_administrators.update
    break if key_pressed?(:key_escape)
  end
  dialog_close
end
def showwhitelist
  whitelist=[]
  lst_whitelist = ListBox.new([], header: p_("Conference", "Channel whitelist"))
  refr=Proc.new {
  whitelist=Conference.channel.whitelist
  lst_whitelist.options=whitelist
  }
  refr.call
  lst_whitelist.bind_context{|menu|
  if whitelist.size>0
menu.useroption(whitelist[lst_whitelist.index])
  end
if Conference.channel.administrators.include?(Session.name)
  if Conference.channel.groupid==0 || Conference.channel.groupid==nil
  menu.option(p_("Conference", "Add to whitelist"), nil, "n") {
  user=input_user(p_("Conference", "User to add to channel whitelist"))
if user!=nil
  if user_exists(user)
    Conference.whitelist(user)
    refr.call
        lst_whitelist.focus
  end
  end
  }
  if whitelist.size>0
  menu.option(p_("Conference", "Delete"), nil, :del) {
Conference.whiteunlist(whitelist[lst_whitelist.index])
    refr.call
        lst_whitelist.focus
play_sound("editbox_delete")
}
  end
  end
  end
menu.option(_("Refresh"), nil, "r") {
refr.call
lst_whitelist.focus
}
  }
  dialog_open
      lst_whitelist.focus
  loop do
    loop_update
    lst_whitelist.update
    break if key_pressed?(:key_escape)
  end
  dialog_close
end
def call_peer_present?
  Conference.channel.users.any? do |u|
    next false if u.waiting || u.id == Conference.userid
    @expected_peer ? u.name.casecmp?(@expected_peer) : !u.name.casecmp?(Session.name.to_s)
  end
end
def start_timeout(seconds)
  return if seconds==nil
  @timeout_mutex=Mutex.new
  @timeout_condition=ConditionVariable.new
  @timeout_cancelled=false
  @timeout_expired=false
  @timeoutthr=Thread.new(seconds.to_f) do |duration|
    Thread.current.report_on_exception=false
    deadline=Process.clock_gettime(Process::CLOCK_MONOTONIC)+duration+3.0
    elapsed=@timeout_mutex.synchronize do
      while !@timeout_cancelled
        remaining=deadline-Process.clock_gettime(Process::CLOCK_MONOTONIC)
        break if remaining<=0
        @timeout_condition.wait(@timeout_mutex, remaining)
      end
      !@timeout_cancelled && Process.clock_gettime(Process::CLOCK_MONOTONIC)>=deadline
    end
    if elapsed && Conference.opened? && !call_peer_present?
      resume_form=@timeout_mutex.synchronize do
        if !@timeout_cancelled
          @timeout_expired=true
          true
        else
          false
        end
      end
      @form.resume_for_refresh if resume_form
    end
  rescue Exception
    Log.error("Conference timeout: #{$!.class}: #{$!.message}")
  end
end
def conference_timeout_expired?
  return false if @timeout_mutex==nil
  @timeout_mutex.synchronize {@timeout_expired==true}
end
def timeout_break
  thread=nil
  if @timeout_mutex!=nil
    @timeout_mutex.synchronize do
      @timeout_cancelled=true
      @timeout_condition.broadcast
      thread=@timeoutthr
      @timeoutthr=nil
    end
  end
  thread.join if thread!=nil && thread!=Thread.current
  end
  def self.custom_diceroll
      d=selector((1..100).to_a.map{|d|p_("Conference", "%{count}-sided")%{:count=>d.to_s}}, header: p_("Conference", "Which dice do you want to roll?"), start_index: @@lastdiceindex, cancel_index: -1, flags: 1)
  @@lastdiceindex=d if d>=0
    Conference.diceroll(d+1) if d>=0
  end
  def streams
    self.class.streams
    @form.focus
    end
  def streams
    strs=[]
    sel = TableBox.new([nil, p_("Conference", "User"), p_("Conference", "Location")], [], index: 0, header: p_("Conference", "Channel streams"))
    rfr = Proc.new {
    strs=Conference.streams
    selt = strs.map{|s|
    loc="x: #{s['x']}, y: #{s['y']}"
if s['x']==-1
  loc=p_("Conference", "Everywhere")
elsif s['x']==0
  loc=p_("Conference", "Right next to me")
  end
  [s['name'], s['username'], loc]  
  }
  sel.rows=selt
  sel.reload
    }
    rfr.call
    sel.bind_context{|menu|
    if sel.options.size>0
    muted=false
    muted=true if Conference.streamid_mutes[strs[sel.index]['id']]==true
    s=p_("Conference", "Mute stream")
    s=p_("Conference", "Unmute stream") if muted
    menu.option(s, nil, "m") {
    Conference.streamid_setvolume(strs[sel.index]['id'], strs[sel.index]['volume'], !muted)
    if muted
    alert(p_("Conference", "Stream unmuted"))
      else
      alert(p_("Conference", "Stream muted"))
        end
    }
              menu.option(p_("Conference", "Change volume"), nil, "u") {
  muted=false
    muted=true if Conference.streamid_mutes[strs[sel.index]['id']]==true
        dialog_open
  lst_volume = ListBox.new((0..100).to_a.map{|s|s.to_s}, header: p_("Conference", "Stream volume"), index: strs[sel.index]['volume'], flags: 0, quiet: false)
  lst_volume.on(:move) {Conference.streamid_setvolume(strs[sel.index]['id'], lst_volume.index, muted)}
  loop do
    loop_update
    lst_volume.update
    if lst_volume.selected?
      strs[sel.index]['volume']=lst_volume.index
      break
    end
    if key_pressed?(:key_escape)
      Conference.streamid_setvolume(strs[sel.index]['id'], strs[sel.index]['volume'], muted)
      break
      end
    end
  dialog_close
    }
    if strs[sel.index]['x']>0
      menu.option(p_("Conference", "Go to stream"), nil, "g") {
      Conference.goto(strs[sel.index]['x'], strs[sel.index]['y'])
      }
      end
    end
      menu.option(_("Refresh"), nil, "r") {
    rfr.call
    sel.focus
    }
    }
    sel.focus
    loop {
    loop_update
    sel.update
    break if key_pressed?(:key_escape)
    }
    end
    def mystreams
    self.class.mystreams
    @form.focus
  end
  def self.mystreams
    sel = TableBox.new([nil, p_("Conference", "Location")], [], index: 0, header: p_("Conference", "My streams"))
rfr=Proc.new {
    selt=[[p_("Conference", "Master mix"),nil]]+Conference.mystreams.streams.map{|s|
loc="x: #{s.x}, y: #{s.y}"
if s.x==-1
  loc=p_("Conference", "Everywhere")
elsif s.x==0
  loc=p_("Conference", "Right next to me")
  end
[s.name, loc]
}
sel.rows=selt
sel.reload
}
sel.bind_context{|menu|
stream=nil
sources=[]
sid=-1
if sel.index==0
  sources=Conference.mystreams.sources
else
  stream=Conference.mystreams.streams[sel.index-1]
  sources=stream.sources if stream!=nil
  sid=sel.index-1
  end
menu.option(p_("Conference", "Show sources"), nil, :enter) {
sources(sid)
rfr.call
sel.focus
}
  if sid>=0
  s=p_("Conference", "Mute locally")
  s=p_("Conference", "Locally unmute") if stream.locally_muted
    menu.option(s, nil, "m") {
    Conference.locallymutestream(sid, !stream.locally_muted)
    stream.locally_muted = !stream.locally_muted
    if !stream.locally_muted
      alert(p_("Conference", "Unmuted locally"))
    else
      alert(p_("Conference", "Muted locally"))
    end
        }
    menu.option(p_("Conference", "Change volume"), nil, "u") {
  dialog_open
  lst_volume = ListBox.new((0..100).to_a.map{|s|s.to_s}, header: p_("Conference", "Stream volume"), index: stream.volume, flags: 0, quiet: false)
  lst_volume.on(:move) {Conference.volumestream(lst_volume.index, sid, nil)}
  loop do
    loop_update
    lst_volume.update
    if lst_volume.selected?
      stream.volume=lst_volume.index
      break
    end
    if key_pressed?(:key_escape)
      Conference.volumestream(stream.volume, sid)
      break
      end
    end
  dialog_close
    }
  end
  if sources.find{|s|s.toggleable}!=nil
  menu.option(p_("Conference", "Toggle stream"), nil, "p") {
  for i in 0...sources.size
    Conference.togglestream(sid, i) if sources[i].toggleable
    end
  }
  end
  if sources.find{|s|s.scrollable}!=nil
    menu.option(p_("Conference", "Scroll backward"), nil, "[") {
  for i in 0...sources.size
    Conference.scrollstream(-5, sid, i) if sources[i].toggleable
    end
  }
  menu.option(p_("Conference", "Scroll forward"), nil, "]") {
  for i in 0...sources.size
    Conference.scrollstream(5, sid, i) if sources[i].toggleable
    end
  }
  end
  if sid>=0
  menu.option(p_("Conference", "Remove stream"), nil, :del) {
Conference.stream_remove(sid)
play_sound("editbox_delete")
delay(0.5)
rfr.call
sel.focus
}
end
  menu.option(p_("Conference", "New file stream"), nil, "f") {
form = Form.new([
tr_file = FilesTree.new(p_("Conference", "File"), path: EltenPath.with_separator(Dirs.documents), hide_files: false, quiet: true, extensions: [".mp3",".wav",".ogg",".mod",".m4a",".flac",".wma",".opus",".aac",".aiff",".w64"]),
lst_location = ListBox.new([p_("Conference", "Right next to me"), p_("Conference", "Here"), p_("Conference", "Everywhere")], header: p_("Conference", "Location")),
btn_place = Button.new(p_("Conference", "Place")),
btn_cancel = Button.new(_("Cancel"))
], index: 0, silent: false, quiet: true)
btn_place.on(:press) {
if File.file?(tr_file.selected(true))
file=tr_file.selected(true)
name=File.basename(file, File.extname(file))
x,y=0,0
case lst_location.index
when 0
  x,y=0,0
  when 1
    x,y = Conference.get_coordinates[0..1]
when 2
    x,y=-1,-1
end
Conference.stream_add_file(file, name, x, y)
delay(1)
form.resume
end
}
btn_cancel.on(:press) {form.resume}
form.cancel_button=btn_cancel
form.accept_button=btn_place
form.wait
rfr.call
sel.focus
}
menu.option(p_("Conference", "New Internet stream"), nil, "u") {
form = Form.new([
edt_url = EditBox.new(p_("Conference", "Stream URL"), type: 0, text: "", quiet: true),
lst_location = ListBox.new([p_("Conference", "Right next to me"), p_("Conference", "Here"), p_("Conference", "Everywhere")], header: p_("Conference", "Location")),
btn_place = Button.new(p_("Conference", "Place")),
btn_cancel = Button.new(_("Cancel"))
], index: 0, silent: false, quiet: true)
btn_place.on(:press) {
if edt_url.text!=""
url=edt_url.text
url="http://"+url if !url.include?(":")
name=url
x,y=0,0
case lst_location.index
when 0
  x,y=0,0
  when 1
    x,y = Conference.get_coordinates[0..1]
when 2
    x,y=-1,-1
end
Conference.stream_add_url(url, name, x, y)
delay(1)
form.resume
end
}
btn_cancel.on(:press) {form.resume}
form.cancel_button=btn_cancel
form.accept_button=btn_place
form.wait
rfr.call
sel.focus
}
menu.option(p_("Conference", "New sound card stream"), nil, "c") {
  select_stream_card(p_("Conference", "Place"), location: true) do |device, name, listen, location|
    x, y = case location
    when 0 then [-1, -1]
    when 1 then Conference.get_coordinates[0..1]
    else [0, 0]
    end
    Conference.stream_add_card(device.id, name, x, y, !listen)
  end
delay(1)
rfr.call
      sel.focus
}
}
rfr.call
sel.focus
loop {
loop_update
sel.update
break if key_pressed?(:key_escape)
}
end
def self.sources(sid)
stream=nil
  stream=Conference.mystreams.streams[sid] if sid>=0
sname=p_("Conference", "Master mix")
sname=stream.name if stream!=nil
    sel = ListBox.new([], header: p_("Conference", "Sources of %{name}")%{:name=>sname})
rfr=Proc.new {
stream=nil
stream=Conference.mystreams.streams[sid] if sid>=0
sources=Conference.mystreams.sources
sources=stream.sources if stream!=nil
sel.options=sources.map{|s|s.name}
}
sel.bind_context{|menu|
stream=nil
stream=Conference.mystreams.streams[sid] if sid>=0
sources=Conference.mystreams.sources
sources=stream.sources if stream!=nil
if sel.options.size>0
source=sources[sel.index]
oid=sel.index
  menu.option(p_("Conference", "Change volume"), nil, "u") {
  dialog_open
  lst_volume = ListBox.new((0..100).to_a.map{|s|s.to_s}, header: p_("Conference", "Source volume"), index: source.volume, flags: 0, quiet: false)
  lst_volume.on(:move) {Conference.volumestream(lst_volume.index, sid, oid)}
  loop do
    loop_update
    lst_volume.update
    if lst_volume.selected?
      source.volume=lst_volume.index
      break
    end
    if key_pressed?(:key_escape)
      Conference.volumestream(source.volume, sid, oid)
      break
      end
    end
  dialog_close
    }
if source.toggleable
  menu.option(p_("Conference", "Toggle stream"), nil, "p") {
    Conference.togglestream(sid, oid)
  }
  end
if source.scrollable
    menu.option(p_("Conference", "Scroll backward"), nil, "[") {
    Conference.scrollstream(-5, sid, oid)
  }
  menu.option(p_("Conference", "Scroll forward"), nil, "]") {
    Conference.scrollstream(5, sid, oid)
  }
  end
  menu.option(p_("Conference", "Remove source"), nil, :del) {
Conference.removesource(sid, oid)
play_sound("editbox_delete")
delay(0.5)
rfr.call
sel.focus
}
end
  menu.option(p_("Conference", "Add file"), nil, "f") {
form = Form.new([
tr_file = FilesTree.new(p_("Conference", "File"), path: EltenPath.with_separator(Dirs.documents), hide_files: false, quiet: true, extensions: [".mp3",".wav",".ogg",".mod",".m4a",".flac",".wma",".opus",".aac",".aiff",".w64"]),
btn_place = Button.new(p_("Conference", "Place")),
btn_cancel = Button.new(_("Cancel"))
], index: 0, silent: false, quiet: true)
btn_place.on(:press) {
if File.file?(tr_file.selected(true))
file=tr_file.selected(true)
Conference.source_add_file(sid, file)
delay(1)
form.resume
end
}
btn_cancel.on(:press) {form.resume}
form.cancel_button=btn_cancel
form.accept_button=btn_place
form.wait
rfr.call
sel.focus
}
menu.option(p_("Conference", "Add Internet stream"), nil, "f") {
form = Form.new([
edt_url = EditBox.new(p_("Conference", "Stream URL"), type: 0, text: "", quiet: true),
btn_place = Button.new(p_("Conference", "Place")),
btn_cancel = Button.new(_("Cancel"))
], index: 0, silent: false, quiet: true)
btn_place.on(:press) {
if edt_url.text!=""
url=edt_url.text
url="http://"+url if !url.include?(":")
Conference.source_add_url(sid, url)
delay(1)
form.resume
end
}
btn_cancel.on(:press) {form.resume}
form.cancel_button=btn_cancel
form.accept_button=btn_place
form.wait
rfr.call
sel.focus
}
menu.option(p_("Conference", "Add sound card"), nil, "c") {
  select_stream_card(p_("Conference", "Place"), monitor: false) do |device|
    Conference.source_add_card(sid, device.id)
  end
delay(1)
rfr.call
      sel.focus
}
}
rfr.call
sel.focus
loop {
loop_update
sel.update
break if key_pressed?(:key_escape)
}
end
end

class Scene_Conference_VSTS
  def initialize(userid=0)
    @userid=userid
    end
  def main
    @sel = TableBox.new([p_("Conference", "Name"), p_("Conference", "State"), p_("Conference", "File")], [], index: 0, header: p_("Conference", "VST plug-ins"))
    @sel.bind_context{|menu|context(menu)}
    refresh
    @sel.focus
    loop do
      loop_update
      @sel.update
      break if key_pressed?(:key_escape)
    end
    $scene=Scene_Main.new
  end
  def params(vst)
    return if vst==nil
    index=vst['index']
        sel = TableBox.new([p_("Conference", "Name"), p_("Conference", "Unit"), p_("Conference", "Display"), p_("Conference", "Value")], [], index: 0, header: p_("Conference", "VST parameters"))
        sel.add_tip(p_("Conference", "Use left/right arrows to adjust values"))
        rld=Proc.new {
        refresh
        vst=@vsts[index]
        }
    rfr=Proc.new {
    selt=[]
    if vst!=nil
    for param in vst['parameters']
      selt.push([param['name'], param['unit'], param['display'], param['value'].to_s])
    end
    end
    sel.rows=selt
    sel.reload
      }
    rfr.call
      sel.focus
      sel.bind_context{|menu|
      if vst['parameters'].size>0
        parameter=vst['parameters'][sel.index]
      menu.option(p_("Conference", "Edit parameter"), nil, "e") {
      prm = input_text(p_("Conference", "Parameter value"), flags: 0, text: parameter['value'].to_s, escapable: true)
      if prm!=nil
        pr=prm.to_f
        Conference.vst_setparam(index, sel.index, pr, @userid)
      rld.call
      rfr.call
    end
    }
    menu.option(p_("Conference", "Set to default"), nil, "d") {
    Conference.vst_setparam(index, sel.index, parameter['default'].to_f, @userid)
      rld.call
      rfr.call
    }
      end
      }
    loop do
      loop_update
      sel.update
      if !key_held?(0x10) && ((key_pressed?(:key_left) or key_pressed?(:key_right)) and vst!=nil)
      if vst['parameters'].size>0
        parameter=vst['parameters'][sel.index]
        pr=pro=parameter['value']
        ds=parameter['display']
        ch=0
        if key_pressed?(:key_left)
          ch=-0.01
        else
          ch=0.01
        end
        pr+=ch
        pr=0 if pr<0 and pro>0
        pr=1 if pr>1 and pro<1
        Conference.vst_setparam(index, sel.index, pr, @userid)
        ppr=pr
        prm=parameter
        rld.call
                    prm=vst['parameters'][sel.index] if vst!=nil
        i=0
        while (pr>=0 && pr<=1) && prm['display']==ds
          i+=1
          pr+=ch
          if i>3
            if ch<0
              pr=(pr*10).floor/10.0
            else
              pr=(pr*10).ceil/10.0
              end
            end
          Conference.vst_setparam(index, sel.index, pr, @userid)
        rld.call
        break if vst==nil
                    prm=vst['parameters'][sel.index]
                    break if prm==nil
        end
        Conference.vst_setparam(index, sel.index, ppr, @userid) if prm==nil || prm['display']==ds
      rld.call
      rfr.call
      if sel.rows[sel.index].is_a?(Array)
      speak(sel.rows[sel.index][2])
      end
      end
      end
      break if key_pressed?(:key_escape)
      end
      end
  def refresh
    @vsts=Conference.vsts(@userid) || []
    selt=[]
    if @vsts!=nil
      for v in @vsts
        selt.push([v['name'], v['bypass']?(p_("Conference", "Disabled")):p_("Conference", "Enabled"), v['file']])
        end
    end
    @sel.rows=selt
    @sel.reload
  end
  def context(menu)
    return if @vsts==nil
        if @vsts.size>0
      vst = @vsts[@sel.index]
      menu.option(p_("Conference", "Show parameters"), nil, "e") {
      params(vst)
      @sel.focus
      }
s=p_("Conference", "Enable")
s=p_("Conference", "Disable") if vst['bypass']==false
menu.option(s, nil, :space) {
Conference.vst_setbypass(@sel.index, !vst['bypass'], @userid)
if !vst['bypass']
  play_sound("recording_stop")
else
  play_sound("recording_start")
  end
refresh
}
if vst['haseditor']==true
  s=p_("Conference", "Show editor")
s=p_("Conference", "Hide editor") if vst['showneditor']==true
menu.option(s) {
if vst['showneditor']==true
  Conference.vst_hideeditor(@sel.index, @userid)
else
  Conference.vst_showeditor(@sel.index, @userid)
  delay(0.5)
  end
refresh
}
end
if vst['programs'].size>1
menu.option(p_("Conference", "Change program"), nil, "g") {
g = selector(vst['programs'], header: p_("Conference", "Select program"), start_index: vst['program'], cancel_index: -1)
if g!=-1
  Conference.vst_setprogram(@sel.index, g, @userid)
  refresh
end
@sel.focus
}
end  
if @sel.index>0
menu.option(p_("Conference", "Move up")) {
Conference.vst_move(@sel.index, @sel.index-1, @userid)
refresh
@sel.say_option
}
end
if @sel.index<@sel.options.size-1
menu.option(p_("Conference", "Move down")) {
Conference.vst_move(@sel.index, @sel.index+1, @userid)
refresh
@sel.say_option
}
end
menu.option(p_("Conference", "Remove VST"), nil, :del) {
Conference.vst_remove(@sel.index, @userid)
refresh
play_sound("editbox_delete")
}
menu.option(p_("Conference", "Export"), nil, "s") {
export
@sel.focus
}
menu.option(p_("Conference", "Import"), nil, "o") {
import
refresh
@sel.focus
}
menu.option(p_("Conference", "Save current chain"), nil, "S") {
name = input_text(p_("Conference", "Name for this chain"), flags: 0, text: "", escapable: true)
if name!=nil
vstchains_file=EltenPath.join(Dirs.eltendata, "vstchains.dat")
t=File.file?(vstchains_file) ? File.binread(vstchains_file) : "".b
t+=[name.bytesize].pack("I")
t+=name
t+=[@vsts.size].pack("I")
for i in 0...@vsts.size
  v=@vsts[i]
  t+=[v['file'].bytesize].pack("I")
t+=v['file']
 bank = Conference.vst_export_bank(i, @userid)
 t+=[bank.bytesize].pack("I")
t+=bank 
 end
File.binwrite(vstchains_file, t)
alert(_("Saved")) 
end
}
end
menu.option(p_("Conference", "Add VST"), nil, "n") {
      file = get_file(p_("Conference", "Select a VST2 plug-in file to load"), path: "", save: false, extensions: EltenSystemHelpers.vst2_extensions)
    if file!=nil
      Conference.vst_add(file, @userid)
      refresh
      end
    }
    menu.option(p_("Conference", "Saved VST chains"), nil, "O") {
    savedchains
    refresh
    @sel.focus
        }
    menu.option(_("Refresh"), nil, "r") {refresh}
  end
  def export
    form = Form.new([
    tr_path = FilesTree.new(p_("Conference", "Destination"), path: EltenPath.join(Dirs.user, "Documents"), hide_files: true, quiet: true),
    edt_filename = EditBox.new(p_("Conference", "File name"), type: 0, text: "#{File.basename(@vsts[@sel.index]['file'], File.extname(@vsts[@sel.index]['file']))}.fxp", quiet: true),
    lst_exporttype = ListBox.new([p_("Conference", "Export current preset"), p_("Conference", "Export full bank")], header: p_("Conference", "Export type")),
    btn_export = Button.new(p_("Conference", "Export")),
    btn_cancel = Button.new(_("Cancel"))
    ], index: 0, silent: false, quiet: true)
    lst_exporttype.on(:move) {
    format=".fxp"
    format=".fxb" if lst_exporttype.index==1
    if edt_filename.value.downcase[-4..-1]!=format
      f=File.basename(edt_filename.text, File.extname(edt_filename.text))+format
      edt_filename.set_text(f)
      end
    }
    form.cancel_button=btn_cancel
    btn_cancel.on(:press) {form.resume}
    btn_export.on(:press) {
    content=nil
    case lst_exporttype.index
    when 0
      hd=["CcnK", 0, "FPCh", 1, @vsts[@sel.index]['uniqueid'], @vsts[@sel.index]['version'], @vsts[@sel.index]['parameters'].size, @vsts[@sel.index]['programs'][@vsts[@sel.index]['program']][0...28], 0]
            f = Conference.vst_export_preset(@sel.index, @userid)
            hd[8]=f.bytesize
            hd[1] = f.bytesize+52
            h=hd.pack("a4Na4NNNNa28N")
            content=h+f
                when 1
        hd=["CcnK", 0, "FBCh", 1, @vsts[@sel.index]['uniqueid'], @vsts[@sel.index]['version'], @vsts[@sel.index]['programs'].size, 0, "\0"*124, 0]
            f = Conference.vst_export_preset(@sel.index, @userid)
            hd[9]=f.bytesize
            hd[1] = f.bytesize+152
            h=hd.pack("a4Na4NNNNNa124N")
                  f = Conference.vst_export_bank(@sel.index, @userid)
                  content=h+f
      end
      if content!=nil
        file=EltenPath.join(tr_path.selected, edt_filename.text)
        File.binwrite(file, content)
        alert(_("Saved"))
        form.resume
        end
    }
    form.wait
  end
  def import
    file=get_file(p_("Conference", "Select preset or bank file"), path: EltenPath.with_separator(Dirs.documents), save: false, extensions: [".fxp",".fxb"])
    if file!=nil
     content=File.binread(file)
     if content!="" && content!=nil
       format=File.extname(file).downcase
       return if content.bytesize<12
       magic, size, chunk = content.unpack("a4Na4")
       return if magic!="CcnK"
         return if size!=content.bytesize-8 && size!=0
       case chunk
       when "FPCh"
         return if content.bytesize<60
         h=content.byteslice(0,60)
         f=content.byteslice(60..-1)
         hd=h.unpack("a4Na4NNNNa28N")
         return if hd[3]!=1
         return if hd[4]!=@vsts[@sel.index]['uniqueid']
         Conference.vst_import_preset(@sel.index, f, @userid)
       when "FBCh"
                  return if content.bytesize<160
         h=content.byteslice(0,160)
         f=content.byteslice(160..-1)
         hd=h.unpack("a4Na4NNNNNa124N")
         return if hd[3]!=1
         return if hd[4]!=@vsts[@sel.index]['uniqueid']
         Conference.vst_import_bank(@sel.index, f, @userid)
                when "FxCk"
         return if content.bytesize<56
         h=content.byteslice(0,56)
         f=content.byteslice(56..-1)
         hd=h.unpack("a4Na4NNNNa28N")
         return if hd[3]!=1
         return if hd[4]!=@vsts[@sel.index]['uniqueid']
       params=f.unpack("g*")
       for i in 0...params.size
         break if i>=@vsts[@sel.index]['parameters'].size
         Conference.vst_setparam(@sel.index, i, params[i], @userid)
         end
         else
         return
       end
       alert(_("Saved"))
       end
     end
   end
   def savedchains
     chains=[]
     if FileTest.exists?(EltenPath.join(Dirs.eltendata, "vstchains.dat"))
       io=StringIO.new(File.binread(EltenPath.join(Dirs.eltendata, "vstchains.dat")))
       until io.eof?
         sz=io.read(4).unpack("I").first
         name=io.read(sz)
                  vsz=io.read(4).unpack("I").first
                  vsts=[]
                  for i in 0...vsz
        sz=io.read(4).unpack("I").first
                    file=io.read(sz)
                    sz=io.read(4).unpack("I").first
                    bank=nil
                    bank=io.read(sz) if sz>0
                    vsts.push([file,bank])
                  end
     chains.push([name, vsts])             
   end
 end
 save = Proc.new {
 wr=""
 for c in chains
   wr+=[c[0].bytesize].pack("I")
   wr+=c[0]
   wr+=[c[1].size].pack("I")
   for v in c[1]
wr+=[v[0].bytesize].pack("I")
   wr+=v[0]
     wr+=[v[1].to_s.bytesize].pack("I")
   wr+=v[1] if v[1]!=nil
     end
   end
 }
 sel = ListBox.new([], header: p_("Conference", "Saved chains"))
 rfr = Proc.new {
 sel.options = chains.map{|c|c[0]}
 }
 sel.bind_context{|menu|
 if chains.size>0
 menu.option(_("Delete"), nil, :del) {
 confirm(p_("Conference", "Are you sure you want to delete the saved chain named %{name}?")%{:name=>chains[sel.index][0]})
 chains.delete_at(sel.index)
 save.call
 rfr.call
 play_sound("editbox_delete")
 }
 menu.option(p_("Conference", "Rename chain"), nil, "e") {
 name = input_text(p_("Conference", "Chain name"), flags: 0, text: chains[sel.index][0], escapable: true)
 if name!=nil
 chains[sel.index][0]=name
 save.call
   end
 sel.focus
 }
 end
 }
  rfr.call
 sel.focus
 loop do
   loop_update
   sel.update
   if sel.selected? && chains.size>0
     chain=chains[sel.index]
     confirm(p_("Conference", "Are you sure you want to apply the chain named %{name}?")%{:name=>chain[0]}) {
     while @vsts.size>0
       Conference.vst_remove(0, @userid)
refresh
       end
     chain[1].each do |file, bank|
       index = @vsts.size
       Conference.vst_add(file, @userid)
       refresh
       if bank != nil && @vsts.size > index
         Conference.vst_import_bank(index, bank, @userid)
         refresh
       end
     end
alert(p_("Conference", "Chain imported"))
     }
     end
   break if key_pressed?(:key_escape)
   end
     end
  end
