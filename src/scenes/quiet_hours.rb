class Scene_Settings
  def quiet_hours
    weekdays = [
      p_("EAPI_Date_Weekday", "Monday"), p_("EAPI_Date_Weekday", "Tuesday"),
      p_("EAPI_Date_Weekday", "Wednesday"), p_("EAPI_Date_Weekday", "Thursday"),
      p_("EAPI_Date_Weekday", "Friday"), p_("EAPI_Date_Weekday", "Saturday"),
      p_("EAPI_Date_Weekday", "Sunday")
    ]
    modes = [p_("Settings", "Notifications"), p_("Settings", "Calls"), p_("Settings", "Notifications and calls")]
    index = 0
    loop do
      periods = EltenAPI::QuietHours.periods.dup
      items = periods.each_with_index.map do |period, i|
        days = period["days"].map { |day| weekdays[day] }.join(", ")
        times = %w[start end].map { |key| format("%02d:%02d", *period[key].divmod(60)) }
        [i, "#{days}, #{times.join(" – ")}, #{modes[period["mode"] - 1]}"]
      end
      items << [periods.size, p_("Settings", "Add period")]
      index = select_action(items, header: p_("Settings", "Do not disturb schedule"), start: index)
      break unless index

      if periods[index]
        action = select_action([[:edit, _("Edit")], [:delete, _("Delete")]], header: items[index].last)
        next unless action
        if action == :delete
          next unless confirm(p_("Settings", "Delete this Do Not Disturb period?"))
          periods.delete_at(index)
          EltenAPI::QuietHours.replace(periods)
          next
        end
      end
      period = edit_quiet_hours(periods[index], weekdays, modes)
      next unless period
      periods[index] = period
      EltenAPI::QuietHours.replace(periods)
      alert(_("Saved"))
    end
  end

  def edit_quiet_hours(period, weekdays, modes)
    period ||= { "days" => (0..6).to_a, "start" => 1320, "end" => 420, "mode" => 3 }
    days = ListBox.new(weekdays, header: p_("Settings", "Start days"), flags: ListBox::Flags::MultiSelection)
    period["days"].each { |day| days.selected[day] = true }
    hours = (0..23).map { |hour| format("%02d", hour) }
    minutes = (0..59).map { |minute| format("%02d", minute) }
    start_hour = ListBox.new(hours, header: p_("Settings", "Start hour"), index: period["start"] / 60)
    start_minute = ListBox.new(minutes, header: p_("Settings", "Start minute"), index: period["start"] % 60)
    end_hour = ListBox.new(hours, header: p_("Settings", "End hour"), index: period["end"] / 60)
    end_minute = ListBox.new(minutes, header: p_("Settings", "End minute"), index: period["end"] % 60)
    scope = ListBox.new(modes, header: p_("Settings", "Mute"), index: period["mode"] - 1)
    save = Button.new(_("Save"))
    cancel = Button.new(_("Cancel"))
    form = Form.new([days, start_hour, start_minute, end_hour, end_minute, scope, save, cancel])
    result = nil
    save.on(:press) do
      first = start_hour.index * 60 + start_minute.index
      last = end_hour.index * 60 + end_minute.index
      if days.multiselections.empty? || first == last
        form.index = days.multiselections.empty? ? 0 : 3
        form.focus
        alert(days.multiselections.empty? ? p_("Settings", "Select at least one start day") : p_("Settings", "Start and end times must be different"))
        next
      end
      result = { "days" => days.multiselections, "start" => first, "end" => last, "mode" => scope.index + 1 }
      form.resume
    end
    cancel.on(:press) { form.resume }
    form.cancel_button = cancel
    form.wait
    result
  end
end
