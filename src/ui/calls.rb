# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

module EltenAPI
  module UI
    private
    class CallWindow
      attr_reader :id, :caller, :channel, :password, :started_at
      def initialize(id, caller, channel, password, ringtone=nil, started_at: nil, expires_at: nil, session: nil)
        @invitation = EltenLink::Calls::Invitation.new(EltenLink.client(self), id, session: session)
        @id, @caller, @channel, @password = id, caller, channel, password
        @started_at = started_at
        if expires_at.to_i.positive?
          reference = ServerClock.now&.to_i || started_at || Time.now.to_i
          @deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + expires_at.to_i - reference.to_i
        end
        @ringtone = ringtone || "ringing"
        @ringing = nil
        @visible = false
        @handled = false
        @form = nil
      end
      def update
        # Form construction pumps the UI before @form has been assigned.
        return false if @building_form || @handling || @dismissed || @stopped
        ringing = !EltenAPI::UI.calls_muted?
        if @ringing != ringing
          ringing ? call_sound_start(@ringtone) : EltenAPI::UI.call_sound_stop
          @ringing = ringing
        end
        unless ringing
          @visible = false
          return false
        end
        if @form == nil
          @building_form = true
          begin
            @form = Form.new([
              @st_caller = Static.new(prompt),
              @btn_answer = Button.new(p_("EAPI_UI", "Answer")),
              @btn_reject = Button.new(p_("EAPI_UI", "Reject"))
            ], quiet: true)
          ensure
            @building_form = false
          end
        end
        return false if @stopped
        $focus = true unless @visible
        @visible = true
        @form.update
        if @btn_reject.pressed?
          respond("decline")
        elsif @btn_answer.pressed?
          respond("accept")
        end
        true
      end

      def prompt
        p_("EAPI_UI", "%{user} is calling you") % { user: @caller }
      end

      def expired?
        @deadline && Process.clock_gettime(Process::CLOCK_MONOTONIC) >= @deadline
      end

      def current?
        @invitation.current?
      end

      def handled?
        @handled == true
      end

      def respond(action)
        return if @handling || @dismissed || @stopped || !@invitation.current?
        @handling = true
        begin
          data = @invitation.respond(action)
          @handled = !data.nil?
          @dismissed = true
          EltenAPI::UI.call_sound_stop unless @stopped
          return unless data && action == "accept"
          joined = join_answered_call(data)
          alert(p_("Conference", "You cannot join this channel")) if !joined && @invitation.current?
        rescue EltenLink::Error => e
          if e.code == "calls.already_handled"
            @dismissed = true
            EltenAPI::UI.call_sound_stop unless @stopped
          else
            Log.warning("Could not #{action} call: #{e.message}")
            alert(_("Error")) if @invitation.current?
          end
        ensure
          @handling = false
          report_missed if @missed_pending
        end
      end

      def join_answered_call(data)
        if @invitation.modern
          if @invitation.current? && data["channel"].to_i.positive?
            joined = voicecall(data["channel"].to_i, data["channel_password"], [], incoming_call: @invitation)
          end
          joined
        elsif @invitation.current?
          voicecall(@channel, @password)
        end
      ensure
        ConferenceCalls.finish(@invitation) if @invitation.modern && !joined
      end

      def stop(check_missed: true, replaced: false)
        @stopped = true
        EltenAPI::UI.call_sound_stop
        @replaced = replaced
        @missed_pending = check_missed
        report_missed if @missed_pending && !@handling
      end

      def report_missed
        @missed_pending = false
        if !handled? && @invitation.current?
          NotificationService.check_missed_call(@invitation, @caller, @started_at, replaced: @replaced)
        end
      end
    end

      class MissedCallsWindow
      def initialize(callers=[])
        @calls = callers.map { |caller| [caller, 0] }
        @form = Form.new([
        @lst_callers = ListBox.new(callers, header: p_("EAPI_UI", "Unanswered calls")),
        @btn_callback = Button.new(p_("EAPI_UI", "Call back")),
        @btn_close = Button.new(p_("EAPI_UI", "Close"))
        ])
@form.cancel_button = @btn_close
@btn_callback.on(:press) {
caller = @calls[@lst_callers.index]&.first
if caller!=nil
ui=userinfo(caller)
if ui!=-1
  callable=ui.callable
  if callable
    voicecall(nil, nil, [caller])
        close
      else
        alert(p_("EAPI_UI", "You cannot call this user"))
    end
  end
  end
}
@btn_close.on(:press) {close}
end
def close
  clear_callers
end
def active
  !@calls.empty?
  end
def update
  if EltenAPI::UI.calls_muted?
    @calls.each { |caller, _| NotificationGroups.add_missed_call(caller) }
    clear_callers
    return
  end
  @form.update
end
def add_caller(caller, started_at=nil)
  @calls << [caller, started_at.to_i]
  update_list
  focus if @calls.size == 1
end
def clear_callers
  @calls.clear
  update_list
end
def update_list
  @lst_callers.options = @calls.map do |caller, time|
    time.positive? ? "#{caller}, #{format_date(Time.at(time), false, false)}" : caller
  end
end
def focus
  @form.focus
  end
      end

    class GroupCallWindow < CallWindow
      attr_reader :notification

      def initialize(call, notification)
        @group_id, @generation, @caller = call.values_at("groupid", "call_id", "caller")
        @session, @ringtone, @deadline = call.values_at("session", "ringtone", "deadline")
        @id = [@group_id, @generation]
        @notification = notification
      end

      def prompt
        @notification["alert"]
      end

      def current?
        return false if @dismissed || @stopped || !Session.logged? || @session != [Session.name, Session.token]
        return false unless @group_id.to_s.start_with?("[") && @generation.is_a?(String) && !@generation.empty?
        return false if @caller.to_s.casecmp?(Session.name) || message_group_call_connected?(@group_id, @generation)

        active = EltenLink::GroupCalls.active(@group_id)
        active.is_a?(Hash) && active["call_id"] == @generation &&
          Array(active["participants"]).none? { |user| user.to_s.casecmp?(Session.name) }
      end

      def respond(action)
        return unless current? && !expired?

        @dismissed = true
        EltenAPI::UI.call_sound_stop
        message_group_call(@group_id, @generation) if action == "accept"
      end

      def stop(**)
        super(check_missed: false)
      end
    end

def dismiss_inactive_call(events)
  current = @@call.current?
  return if current && !@@call.expired?

  events << @@call.notification if current && @@call.is_a?(GroupCallWindow)
  @@call.stop(check_missed: current)
  @@call = nil
end

def show_group_call_prompt(call, notification)
  return false unless Configuration.incominggroupcalls == :ring
  return false if @@call || EltenAPI::UI.calls_muted?

  window = GroupCallWindow.new(call, notification)
  return false if window.expired? || !window.current?

  @@call = window
  restore_incoming_call_window
  true
end

def restore_incoming_call_window
  if Configuration.showwindowonincomingcall && !EltenAPI::UI.calls_muted?
    $window_hidden_to_tray = false
    EltenWindow.restore_from_tray
  end
end

def update_call_prompt(event)
  id = event["call_id"]
  if event["func"] == "call_start"
    return if @@call && @@call.id == id
    @@call&.stop(replaced: true)
    @@call = CallWindow.new(id, event["caller"], event["channel"], event["password"], event["ringtone"],
      started_at: event["time"], expires_at: event["expires_at"], session: event["call_session"])
    restore_incoming_call_window
  elsif @@call && @@call.id == id
    @@call.stop
    @@call = nil
    $focus = true unless EltenAPI::UI.calls_muted?
  end
end

def call_window_active?
  @@call != nil || (@@missedcalls_window != nil && @@missedcalls_window.active)
end

def show_missed_call(caller, started_at=nil)
  return if caller == nil
  if EltenAPI::UI.calls_muted?
    NotificationGroups.add_missed_call(caller)
  else
    @@missedcalls_window ||= MissedCallsWindow.new
    @@missedcalls_window.add_caller(caller, started_at)
  end
end

def update_window_tray_visibility
  return if !tray_supported?
  if $tray_restore_ignore_until != nil
    if Time.now.to_f < $tray_restore_ignore_until.to_f
      EltenWindow.consume_minimize_request
      return
    end
    $tray_restore_ignore_until = nil
  end
  minimize_requested = EltenWindow.consume_minimize_request
  return if Configuration.hidewindow != true
  return if $trayreturn == true || $window_hidden_to_tray == true
  return if minimize_requested != true && !EltenWindow.minimized?
  Log.info("Elten window minimized")
  play_sound("minimize") rescue nil
  $totray = true
rescue Exception => e
  Log.error("Elten window auto-hide failed: #{e.class}: #{e.message}")end


  end
end
