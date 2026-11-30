# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

module EltenAPI
  module UI
    private
def loop_update_time
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
rescue Exception
  Time.now.to_f
end

def loop_update_due?(key, interval, now=nil)
  now ||= loop_update_time
  $loop_update_periodic ||= {}
  last = $loop_update_periodic[key]
  return false if last != nil && now.to_f - last.to_f < interval.to_f
  $loop_update_periodic[key] = now.to_f
  true
end

def loop_update_window
  EltenWindow.update_messages
  true
end

def loop_update_tick_seconds
  foreground = true
  if defined?(EltenWindow)
    if EltenWindow.respond_to?(:active_or_child?)
      foreground = EltenWindow.active_or_child?
    elsif EltenWindow.respond_to?(:keyboard_active?)
      foreground = EltenWindow.keyboard_active?
    end
  end
  foreground ? TICK_SECONDS : TICK_BACKGROUND_SECONDS
rescue Exception
  TICK_SECONDS
end

def dispatch_notification(event, batch_sounds=nil)
  sound = event["sound"]
  if batch_sounds && sound != nil
    event = event.merge("sound" => nil) if batch_sounds[sound]
    batch_sounds[sound] = true
  end
  if $notifications_callback != nil
    $notifications_callback.call(event)
  else
    process_notification(event)
  end
end

def dispatch_local_notifications
  pending, changed = Programs::LocalNotifications.drain
  if changed
    $main_notifications_changed = true
    Session.notifications_update
  end
  return if EltenAPI::UI.notifications_muted?

  batch_sounds = {}
  pending.each do |notification|
    next unless notification.active?
    presentation = notification.presentation
    next if presentation.default_suppressed?

    dispatch_notification({
      "func" => "notif",
      "alert" => presentation.alert,
      "sound" => presentation.sound,
      "id" => notification.id,
      "local" => true,
      "type" => notification.type,
      "metadata" => notification.metadata,
      "presentation_metadata" => presentation.metadata
    }, batch_sounds)
  end
rescue Exception => error
  Log.error("Local notification dispatch failed: #{error.class}: #{error.message}")
end

def dispatch_program_catalogue(event)
  added = ProgramCatalogue.accept_snapshot(event["session"], event["programs"])
  return if added.empty? || EltenAPI::UI.notifications_muted?
  text = if added.size == 1
    p_("Notifications", "New program: %{name}") % { name: added.first["name"] }
  else
    p_("Notifications", "%{count} new programs are available in the program centre") % { count: added.size }
  end
  dispatch_notification({ "func" => "notif", "alert" => text, "sound" => "new" })
end

def dispatch_parallel_scene_events
  return unless Thread.current.equal?($currentthread) && !Thread.current.equal?($mainthread)
  scene = Thread.current.thread_variable_get(:elten_scene)
  return unless scene

  Programs.with_runtime(Programs.runtime_for(scene)) do
    EltenAPI::Communication.__send__(:dispatch_scene_events, scene) if defined?(EltenAPI::Communication)
    EltenAPI::LiveSessions.__send__(:dispatch_scene_events, scene) if defined?(EltenAPI::LiveSessions)
  end
end

                    # Updates a window, speech api and keyboard state
                    @@call=nil
                    @@missedcalls_window=nil
     def loop_update(checkControls=true, responseCalls=true)
       return loop_update_window if scene_restart_unwinding?
       interrupt_scene_for_restart
                     exit if $exitproc==true
              if $currentthread != nil && Thread::current != $currentthread
     l="main"
     l=($subthreads||[]).size if Thread::current!=$mainthread
          Log.info("Pausing thread #{l}")
          sc=$scene
    if Thread::current==$mainthread
      while $currentthread!=Thread::current && $exitproc!=true
        EltenAPI::LiveSessions.tick(dispatch: false) if defined?(EltenAPI::LiveSessions)
        EltenAPI::Communication.tick(dispatch: false) if defined?(EltenAPI::Communication)
        EltenWindow.service_window_update
        sleep(0.005)
      end
    else
      sleep(0.1) while $currentthread!=Thread::current && $exitproc!=true
    end
           exit if $exitproc==true
       interrupt_scene_for_restart
    Log.info("Thread resumed #{l}")
    $scene=sc
       end
       EltenAPI::LiveSessions.tick(dispatch: false) if defined?(EltenAPI::LiveSessions) && Thread::current == $mainthread
       EltenAPI::Communication.tick(dispatch: false) if defined?(EltenAPI::Communication) && Thread::current == $mainthread
       Programs::Extensions.tick if defined?(Programs::Extensions) && Thread::current == $mainthread
       EltenAPI::Scheduler.tick if defined?(EltenAPI::Scheduler) && Thread::current == $mainthread
       EltenAPI::Communication.tick if defined?(EltenAPI::Communication) && Thread::current == $mainthread
       EltenAPI::LiveSessions.tick if defined?(EltenAPI::LiveSessions) && Thread::current == $mainthread
       dispatch_parallel_scene_events
       $input_frame_serial=($input_frame_serial||0)+1
       EltenAPI::Controls::ListBox.tick_audio_players if defined?(EltenAPI::Controls::ListBox)
       Sound.update_slide_events if defined?(Sound) && Thread.current == $mainthread
       Programs::NotificationLifecycles.tick if defined?(Programs::NotificationLifecycles) && Thread.current == $mainthread
       dispatch_local_notifications if defined?(Programs::LocalNotifications) && Thread.current == $mainthread
       $getkeychar_cache_serial=nil
       $getkeychar_cache=nil
       EltenWindow.begin_input_frame
        if $exitupdate==true
       $scene=nil
       speech_stop
       end
       tr = false
       if $trayreturn==true
         source = ($trayreturn_source != nil && $trayreturn_source != "") ? $trayreturn_source : "unknown source"
         Log.info("Restored from tray: #{source}")
         tr=true
       end
       begin
         NotificationService.start
         events = NotificationService.drain_events
         # A notification callback can re-enter the loop and drain a newer batch.
         # Apply the data from this batch before running those callbacks.
         events.delete_if do |event|
           next false unless event["func"] == "feeds"
           Session.apply_feed_event(event)
           true
         end
         events.each do |d|
           next if d.key?("feed_generation") && d["feed_generation"] != Session.feed_generation
           next if d.key?("feed_conversation") && EltenAPI::FeedConversations.muted?(d["feed_conversation"])
           next if d.key?("feed_conversations") && d["feed_conversations"].all? { |id| EltenAPI::FeedConversations.muted?(id) }
           batch_sounds = d.delete("batch_sounds")
           if d['func']=="app_notification"
             program, notification, presentation = Programs.receive_app_notification(d["notification"])
             next if program == nil || presentation == nil

             $main_notifications_changed = true
             Session.notifications_update
             next if presentation.default_suppressed? || EltenAPI::UI.notifications_muted?

             event = {
               "func" => "notif",
               "alert" => presentation.alert,
               "sound" => presentation.sound,
               "id" => notification.id,
               "app_uuid" => notification.app_uuid,
               "type" => notification.type,
               "metadata" => notification.metadata,
               "presentation_metadata" => presentation.metadata
             }
             dispatch_notification(event, batch_sounds)
           elsif d['func']=="notif"
             if d['invisible'] != true
               $main_notifications_changed = true
               Session.notifications_update
             end
             next if EltenAPI::UI.notifications_muted?
             dispatch_notification(d, batch_sounds)
           elsif d['func']=='msg'
             $notification_msg_count=d['msgs'].to_i
            elsif d['func']=='sig'
              if $scene.class.ancestors.include?(Program) and d['appid'].to_s == $scene.class.app_uuid.to_s
                begin
                  $scene.signaled(d['sender'], JSON.parse(d['packet'].to_s))
                rescue JSON::ParserError
                  Log.warning("Invalid app signal packet for #{d['appid']} from #{d['sender']}")
                end
              end
            elsif d['func']=='call_start'
              if @@call == nil || @@call.id != d['call_id']
                @@call = CallWindow.new(d['call_id'], d['caller'], d['channel'], d['password'], d['ringtone'], started_at: d['time'])
              end
           elsif d['func']=='call_stop'
              call_sound_stop
              missed_call = @@call if @@call != nil && @@call.id == d['call_id'] && !@@call.handled?
              @@call=nil
              if missed_call != nil && missed_call.caller != nil
                show_missed_call(missed_call.caller, missed_call.started_at)
              end
              $focus=true unless EltenAPI::UI.calls_muted?
           elsif d['func']=='missed_call'
             show_missed_call(d['caller'], d['time'])
           elsif d['func']=='premiumpackages'
             update_premiumpackages(d['premiumpackages'].to_s.split(","))
           elsif d['func']=="program_updates"
             Scene_Programs.request_automatic_update_check(d["session_key"])
           elsif d['func']=="program_catalogue"
             dispatch_program_catalogue(d)
           elsif d['func']=="notifications"
             $main_notifications_changed = true
             Session.notifications_update
           elsif d['func']=='auctions'
             if d['auctions']==true and Configuration.language=="pl-PL"
               Scene_Main.register_specialaction("auctions", "Uwaga! Trwa licytacja charytatywna na rzecz projektu EltenLink") {insert_scene(Scene_Auctions.new)}
             else
               Scene_Main.unregister_specialaction("auctions")
             end
           else
             Log.warning("Notification service unknown data: #{d.inspect}")
           end
         end
         rescue Exception
           Log.error("Notification service UI drain: #{$!.class}: #{$!.message}")
         end
       loop_now = loop_update_time
       Bass.cleanup_memory_streams if defined?(Bass) && loop_update_due?(:bass_memory_streams, PERIODIC_SLOW_SECONDS, loop_now)
       if loop_update_due?(:alarms, PERIODIC_SLOW_SECONDS, loop_now)
         Alarms.update
       end
       if loop_update_due?(:clock, PERIODIC_SLOW_SECONDS, loop_now)
         if (clock_event = Clock.update) != nil
           play_sound("clock") if clock_event[0]
           speak(clock_event[1], stop: false, break_sequence: false) if clock_event[1] != nil
         end
         EltenAPI::TaskTimerPrompt.update
       end
       EltenAPI::Conference.tick
       EltenAPI::InvisibleInterface.tick
       if $scene != nil && loop_update_due?(:activity_reports, PERIODIC_SLOW_SECONDS, loop_now)
         $loop_update_activity_last ||= loop_now
         activity_delta = loop_now.to_f - $loop_update_activity_last.to_f
         $loop_update_activity_last = loop_now
         ActivityReports.track($scene.class.name, activity_delta) if activity_delta > 0
       end
        loop_update_window
        sleep(loop_update_tick_seconds)
      update_window_tray_visibility if loop_update_due?(:window_tray_visibility, PERIODIC_FAST_SECONDS, loop_now)
      raise SystemExit if EltenWindow.consume_close_request
      key_update
      EltenTray.restore_hotkey_pressed? if tray_supported? && defined?(EltenTray) && loop_update_due?(:tray_restore_hotkey, PERIODIC_FAST_SECONDS, loop_now)
      if raw_key_held?(:key_shift) && modifier_held?(:control)
        $errcou||=0
        $errcou+=1 if key_released?(0x2E)
      if $errcou==3
                  c=4
                  while c==4
          errors=[
            [p_("EAPI_UI", "Error #123"), p_("EAPI_UI", "Failed to show error #123.")],
            [p_("EAPI_UI", "This computer is hungry!"), p_("EAPI_UI", "Please place the hamburger in the hard-drive slot.")],
            [p_("EAPI_UI", "Error #404"), p_("EAPI_UI", "The error you are looking for was not found.")],
            [p_("EAPI_UI", "Matrix Breach Detected"), p_("EAPI_UI", "Neo is currently unavailable, please try again later.")],
            [p_("EAPI_UI", "Unstable Quantum State"), p_("EAPI_UI", "Elten is now both crashed and not crashed.")],
            [p_("EAPI_UI", "Unexpected Success"), p_("EAPI_UI", "The operation completed successfully.\nThis is highly suspicious.")],
            [p_("EAPI_UI", "Existential Error"), p_("EAPI_UI", "Your computer is questioning its purpose.\nPlease reassure it.")],
            [p_("EAPI_UI", "RAM Daydreaming"), p_("EAPI_UI", "Memory is temporarily imagining things. Try again later.")],
            [p_("EAPI_UI", "Parallel Universe Mismatch"), p_("EAPI_UI", "Elten ran successfully in a different universe.")],
            [p_("EAPI_UI", "Critical Tea Shortage"), p_("EAPI_UI", "Operation aborted until tea levels are restored.")],
            [p_("EAPI_UI", "Suspicious Silence"), p_("EAPI_UI", "No errors found.\nThis can't be right.")],
            [p_("EAPI_UI", "Window Open Error"), p_("EAPI_UI", "Attempt to open a window resulted in actual glass breaking.")],
            [p_("EAPI_UI", "Error #π"), p_("EAPI_UI", "System froze at digit 3.\nIt refuses to continue irrational numbers.")],
            [p_("EAPI_UI", "Paradox Detected"), p_("EAPI_UI", "This error message has not been written yet.\nPlease read it when it exists.")],
            [p_("EAPI_UI", "Recursive Complaint"), p_("EAPI_UI", "This message is complaining about this message complaining about this message...")],
            [p_("EAPI_UI", "Forbidden Knowledge Access"), p_("EAPI_UI", "You are not allowed to know what went wrong.\nStop asking.")],
            [p_("EAPI_UI", "Error #undefined"), p_("EAPI_UI", "Even the system has no idea what this is.")],
            [p_("EAPI_UI", "404: Code Not Found"), p_("EAPI_UI", "This function went out for coffee and never came back.")],
            [p_("EAPI_UI", "The Force Was Not With You"), p_("EAPI_UI", "Check midichlorian drivers.")],
            [p_("EAPI_UI", "Jedi Mind Trick Failed"), p_("EAPI_UI", "These are, unfortunately, the bugs you are looking for.")],
            [p_("EAPI_UI", "Entish Processing"), p_("EAPI_UI", "This operation may take a looooong time.")],
            [p_("EAPI_UI", "Silver Sword Required"), p_("EAPI_UI", "Process terminated due to monster interference.")],
            [p_("EAPI_UI", "RubberDuckNotFound"), p_("EAPI_UI", "Debugging halted.\nPlease attach a certified rubber duck.")],
            [p_("EAPI_UI", "KeyboardBufferOverflow"), p_("EAPI_UI", "User typed faster than humanly possible.\nSuspect: cat.")],
            [p_("EAPI_UI", "Thread Scheduler Panic"), p_("EAPI_UI", "Ruby threads running.\nProbably. Maybe. Hard to tell.")],
            [p_("EAPI_UI", "Implicit Return Confusion"), p_("EAPI_UI", "Code returned the last value.\nElten didn't mean THAT last value.")],
            [p_("EAPI_UI", "Bitwise Romance Error"), p_("EAPI_UI", "Elten tried to OR a bit that wanted to AND.")],
            [p_("EAPI_UI", "Compiler Sadness"), p_("EAPI_UI", "It compiled.\nIt ran.\nIt failed anyway.")],
            [p_("EAPI_UI", "Existential Error"), p_("EAPI_UI", "Program paused to ask why it should continue at all.")],
            [p_("EAPI_UI", "Elten PTSD"), p_("EAPI_UI", "It has seen things.\nTerrible things.")],
            [p_("EAPI_UI", "Coffee Overflow"), p_("EAPI_UI", "System jitter levels critical. Reduce caffeine immediately.")],
            [p_("EAPI_UI", "Universal Constant Modified"), p_("EAPI_UI", "Pi now equals 3. Please update mathematics.")],
            [p_("EAPI_UI", "Error #YOLO"), p_("EAPI_UI", "System attempted operation without considering consequences.")],
            [p_("EAPI_UI", "Emotional Support Required"), p_("EAPI_UI", "System is sad and needs a compliment.")],
            [p_("EAPI_UI", "error"), p_("EAPI_UI", "Artificial Stupidity Enabled")],
            [p_("EAPI_UI", "Broken Fourth Wall"), p_("EAPI_UI", "This error knows you are reading it.")],
            [p_("EAPI_UI", "Philosophical Segmentation Fault"), p_("EAPI_UI", "Cogito ergo crash.")],
            [p_("EAPI_UI", "Boredom Overflow"), p_("EAPI_UI", "The CPU refuses to continue until something interesting happens.")],
            [p_("EAPI_UI", "Error #NaN"), p_("EAPI_UI", "System tried to divide by a sandwich.")],
            [p_("EAPI_UI", "Duck Typing Failure"), p_("EAPI_UI", "Object does not quack like a duck.")],
            [p_("EAPI_UI", "Procrastination Mode Enabled"), p_("EAPI_UI", "The task will start.\nEventually.")],
            [p_("EAPI_UI", "Error #2.71828"), p_("EAPI_UI", "The system encountered an irrational sense of growth.")],
            [p_("EAPI_UI", "+++ Divide By Cucumber Error +++"), p_("EAPI_UI", "Reinstall Universe And Reboot.")],
          ]
          while errors.size>0
            r=rand(errors.size)
            error=errors[r]
            errors.delete_at(r)
            begin
            c=EltenWindow.message_box(error[1], error[0], 5|0x10, $wnd)
          loop_update_window
          rescue Exception
          end
          break if c!=4
          end
        end
        key_update
        key_update
      end
    elsif $errcou!=nil
      $errcou=nil
          end
      update_speech_sequence
      update_notification_speech
      SpeechOutput.outputs.each(&:update_braille_timeout)
      if $totray==true
        $totray=false
  if tray_supported?
  clear_keyboard_input_state
  run_window_action(true) {
      EltenWindow.hide_to_tray
  }
  $window_hidden_to_tray = true
  clear_keyboard_input_state
  end
        end
if tr == true
  $trayreturn=false
  $trayreturn_source=nil
  $window_hidden_to_tray = false
  $tray_restore_ignore_until = Time.now.to_f + 1.0
      clear_keyboard_input_state
        delay(0.5)
        run_window_action(true) {
            EltenWindow.restore_from_tray
        }
        $tray_restore_ignore_until = Time.now.to_f + 1.0
        clear_keyboard_input_state(preserve_activation_guard: true)
        play_sound("login")
  speak("ELTEN")
  end
if $agalarm==true and $alarmproc!=true
  $alarmproc=true
  alarm_sound_start
  play_sound("dialog_open")
  al=p_("EAPI_UI", "Alarm")
  al=$agalarmdescription if $agalarmdescription!=nil
  alert(al)
  t=Time.now.to_f
    until key_pressed?(:key_escape) or key_pressed?(:key_enter) or key_pressed?(:key_space)
      loop_update
      if Time.now.to_f-t>5
        speak(al)
        t=Time.now.to_f
        end
    end
          $agalarm=false
          $agalarmdescription=nil
      alarm_sound_stop
    play_sound("dialog_close")
    loop_update
    $alarmproc=false
  end
  if $alarmproc!=true && @@call==nil && EltenAPI::TaskTimerPrompt.pending?
    EltenAPI::TaskTimerPrompt.show
  end
  if call_window_active?
    process_quick_action_hotkeys(only: :donotdisturb)
  end
  if @@call!=nil
    # Hidden calls must not consume the underlying control's input frame.
    if @@call.update
      EltenAPI::KeyboardState.clear_current_frame if defined?(EltenAPI::KeyboardState)
      $focus=false
    end
    elsif @@missedcalls_window!=nil && @@missedcalls_window.active==true
@@missedcalls_window.update
  EltenAPI::KeyboardState.clear_current_frame if defined?(EltenAPI::KeyboardState)
      $focus=(@@missedcalls_window.active==false)
    end
          keyprocs
  interrupt_scene_for_restart
  Scene_Programs.finish_automatic_update_check if defined?(Scene_Programs)
  if checkControls
  $activecontrols||=[]
  $lastactivecontrols||=[]
  for c in $lastactivecontrols
    c.blur if !$activecontrols.include?(c)
  end
  $lastactivecontrols=$activecontrols.dup
  $activecontrols.clear
  end
rescue Hangup
  rescue Interrupt
  end

  def get_tips
    tips=[]
if $activecontrols!=nil
    $activecontrols.each{|ac|
    t=ac.get_tips
    tips+=t if t.is_a?(Array)
    }
    end
    return tips
    end

  end
end
