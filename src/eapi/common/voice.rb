# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

module EltenAPI
  module Common
    private
    def voicecall(channel=nil, channel_password=nil, invite=[], incoming_call: nil)
      invite = Array(invite)
      return false unless Session.logged?
      session = [Session.name, Session.token]
      current_session = proc { session == [Session.name, Session.token] }
      Conference.open unless Conference.opened?
      return false unless Conference.opened? && current_session.call
      core = Conference.core
      return false if incoming_call && !incoming_call.current?

      outgoing = channel.nil?
      if outgoing
        channel_password = rand(36**32).to_s(36)
        channel = Conference.create("VoiceCall_" + Session.name, false, 56, 40, 1, 0, false, true, channel_password, 0, 2, nil, voice_call_grace: true).to_i
        return false unless channel.positive?
      elsif !Conference.join(channel, channel_password)
        return false
      end
      attached = proc { Conference.channel.id == channel || Conference.waiting_channel_id == channel }
      current_channel = proc { current_session.call && Conference.core.equal?(core) && attached.call }
      delay(3) { attached.call || !Conference.core.equal?(core) || !current_session.call } unless attached.call
      return false unless current_channel.call
      if incoming_call
        return false unless incoming_call.current?
        peer = incoming_call.caller
        room = Conference.channel
        direct = room.id == channel && !room.public && room.name == "VoiceCall_#{peer}" && room.creator.to_s.casecmp?(peer)
        ConferenceCalls.track(incoming_call, channel, peer, direct: direct, answered: true)
      end
      scene = Scene_Conference.new(nil, 1)
      direct = outgoing && invite.size == 1
      invited = invite.count do |user|
        current_channel.call && scene.invite(user, direct: direct)
      end
      if outgoing && !invite.empty? && invited.zero?
        Conference.close if current_channel.call
        return false
      end
      return false unless current_channel.call
      Conference.calling_play(invite.first) if direct
      insert_scene(scene)
      true
    end
  end
end
