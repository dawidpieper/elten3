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
      def initialize(id, caller, channel, password, ringtone=nil, started_at: nil)
        @id, @caller, @channel, @password = id, caller, channel, password
        @started_at = started_at
        @ringtone = ringtone || "ringing"
        @ringing = nil
        @visible = false
        @handled = false
        @form = nil
      end
      def update
        # Form construction pumps the UI before @form has been assigned.
        return false if @building_form
        ringing = !EltenAPI::UI.calls_muted?
        if !handled? && @ringing != ringing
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
              @st_caller = Static.new(p_("EAPI_UI", "%{user} is calling you")%{:user=>@caller}),
              @btn_answer = Button.new(p_("EAPI_UI", "Answer")),
              @btn_reject = Button.new(p_("EAPI_UI", "Reject"))
            ], quiet: true)
          ensure
            @building_form = false
          end
        end
        $focus = true unless @visible
        @visible = true
        @form.update
          if @btn_reject.pressed?
            @handled = true
            cancel
          end
          if @btn_answer.pressed?
            @handled = true
            cancel
            voicecall(@channel, @password)
            end
          true
        end
        def handled?
          @handled == true
        end
        def cancel
          EltenAPI::UI.call_sound_stop
          EltenAPI::EltenSRV.cancel_call(@id, self)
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
