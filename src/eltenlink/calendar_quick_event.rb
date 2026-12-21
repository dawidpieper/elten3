# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

require "date"

module EltenLink
  class CalendarQuickEvent
    Result = Struct.new(:name, :start_date, :end_date, :start_hour, :start_minute, :end_hour, :end_minute, :frequency, keyword_init: true) do
      def timed?
        start_hour != nil
      end
    end

    B = "(?<![[:alnum:]])"
    A = "(?![[:alnum:]])"
    MONTH_NUMBER = "(\\d{1,2}|[ivx]{1,4})"
    ROMAN_MONTHS = %w[i ii iii iv v vi vii viii ix x xi xii].freeze
    PREFIX_KEYS = %i[time_prefix date_prefix day_prefix weekday_prefix in_prefix range_from range_between range_to range_and duration_prefix month_connector trailing_words].freeze

    def self.parse(text, default_date, vocabulary, today=Date.today)
      new(text, default_date, vocabulary, today).parse
    end

    def initialize(text, default_date, vocabulary, today)
      text = text.to_s.dup
      text.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
      text = text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace).scrub
      @text = " #{text.gsub(/\s+/, " ")} "
      @default_date = default_date
      @today = today
      @frequency = 0
      @months = Array(vocabulary[:months]).map { |entry| words(entry) }
      @weekdays = Array(vocabulary[:weekdays]).map { |entry| words(entry) }
      @words = vocabulary.reject { |key, _| key == :months || key == :weekdays }.transform_values { |entry| words(entry) }
      @trailing = list(*PREFIX_KEYS).flat_map(&:split).uniq
      @patterns = build_patterns
    end

    def parse
      parse_recurrence
      parse_dates
      parse_duration
      parse_times
      name = clean_name
      return nil if name.empty?

      start_date = @date || @default_date
      end_date = @end_date || start_date
      if @start
        start_minutes = @start[0] * 60 + @start[1]
        if @finish
          end_hour, end_minute = @finish
          end_date += 1 if @end_date == nil && end_hour * 60 + end_minute < start_minutes
        else
          total = start_minutes + (@duration || 60)
          total = [total, 24 * 60 - 1].min if @end_date != nil
          end_hour, end_minute = (total / 60) % 24, total % 60
          end_date += total / (24 * 60) if @end_date == nil
        end
      end
      Result.new(
        name: name, start_date: start_date, end_date: end_date,
        start_hour: @start&.first, start_minute: @start&.last,
        end_hour: end_hour, end_minute: end_minute, frequency: @frequency
      )
    end

    private

    def words(entry)
      entry.to_s.split(",").map { |word| normalize(word) }.reject(&:empty?).uniq
    end

    def normalize(word)
      word.to_s.downcase.split.join(" ")
    end

    def list(*keys)
      keys.flat_map { |key| @words.fetch(key, []) }.uniq
    end

    def includes?(key, word)
      word != nil && list(key).include?(normalize(word))
    end

    def group(words, capture: false)
      body = if words.empty?
               "(?!)"
             else
               words.sort_by { |word| -word.length }.map { |word| Regexp.escape(word).gsub("\\ ") { "\\s+" } }.join("|")
             end
      (capture ? "(" : "(?:") + body + ")"
    end

    def optional(key)
      "(?:#{group(list(key))}\\s+)?"
    end

    def build_patterns
      month = group(@months.flatten, capture: true)
      weekday = group(@weekdays.flatten, capture: true)
      suffix = group(list(:ordinal_suffixes))
      ordinal = "(?:\\.|#{suffix})?"
      period = group(list(:am, :pm), capture: true)
      meridiem = "(?:\\s*#{period}(?![[:alnum:]]))?"
      day_part = "(?:\\s+#{group(list(:morning, :evening), capture: true)})?"
      every = group(list(:every))
      units = group(list(:day_units, :week_units), capture: true)
      time_end = "(?![[:alnum:]]|[.:/]\\d)"
      flags = Regexp::IGNORECASE
      pattern = ->(source) { Regexp.new(source, flags) }
      {
        every_weekday: pattern["#{B}#{every}\\s+#{weekday}#{A}"],
        every_count: pattern["#{B}#{every}\\s+(\\d+)\\s+#{units}#{A}"],
        daily: pattern["#{B}#{group(list(:daily))}#{A}"],
        weekly: pattern["#{B}#{group(list(:weekly))}#{A}"],
        monthly: pattern["#{B}#{group(list(:monthly))}#{A}"],
        iso_date: pattern["#{B}#{optional(:date_prefix)}(\\d{4})-(\\d{1,2})-(\\d{1,2})#{A}"],
        day_month: pattern["#{B}#{optional(:date_prefix)}#{optional(:day_prefix)}(\\d{1,2})#{ordinal}(?:\\s*[-–]\\s*(\\d{1,2})#{ordinal})?\\s+#{optional(:month_connector)}#{month}\\.?(?:,?\\s+(\\d{4}))?#{A}"],
        month_day: pattern["#{B}#{optional(:date_prefix)}#{month}\\.?\\s+(\\d{1,2})#{ordinal}(?:\\s*[-–]\\s*(\\d{1,2})#{ordinal})?(?:,?\\s+(\\d{4}))?#{A}"],
        numeric_range: pattern["(?<![\\d.:/])#{optional(:date_prefix)}(\\d{1,2})\\s*[-–]\\s*(\\d{1,2})[./]#{MONTH_NUMBER}(?:[./](\\d{4}|\\d{2}))?(?![[:alnum:]:]|[./]\\d)"],
        day_only: pattern["#{B}(?:#{optional(:date_prefix)}#{group(list(:day_prefix))}\\s+(\\d{1,2})#{suffix}?|(\\d{1,2})#{suffix})#{A}"],
        day_after_tomorrow: pattern["#{B}#{group(list(:day_after_tomorrow))}#{A}"],
        today: pattern["#{B}#{group(list(:today))}#{A}"],
        tomorrow: pattern["#{B}#{group(list(:tomorrow))}#{A}"],
        in_count: pattern["#{B}#{group(list(:in_prefix))}\\s+(\\d+)\\s+#{units}#{A}"],
        next_week: pattern["#{B}#{group(list(:next_week))}#{A}"],
        weekday: pattern["#{B}#{optional(:weekday_prefix)}(?:#{group(list(:next), capture: true)}\\s+)?#{weekday}#{A}"],
        duration_number: pattern["#{B}#{optional(:duration_prefix)}(\\d+(?:[.,]\\d+)?)\\s*#{group(list(:hour_units, :minute_units), capture: true)}(?![[:alnum:]])"],
        duration_half_hour: pattern["#{B}#{optional(:duration_prefix)}#{group(list(:half_hour))}#{A}"],
        duration_hour: pattern["#{B}#{group(list(:duration_prefix))}\\s+#{group(list(:one_hour))}#{A}"],
        time_range: pattern["(?<![\\d.:/])(?:#{group(list(:range_from, :range_between), capture: true)}\\s+)?(\\d{1,2})(?::(\\d{2}))?#{meridiem}\\s*([-–—]|#{group(list(:range_to, :range_and))})\\s*(\\d{1,2})(?::(\\d{2}))?#{meridiem}#{day_part}#{time_end}"],
        bare_range: pattern["(?<![\\d.:/])(?<!\\d\\s)(\\d{1,2})(?::(\\d{2}))?\\s+(\\d{1,2})(?::(\\d{2}))?#{day_part}(?![[:alnum:]]|[.:/]\\d|\\s+\\d)"],
        noon: pattern["#{B}#{group(list(:noon))}#{A}"],
        prefixed_time: pattern["#{B}(?:#{group(list(:time_prefix))}|@)\\s*(\\d{1,2})(?:[:.](\\d{2}))?#{meridiem}#{day_part}#{time_end}"],
        numeric_date: pattern["(?<![\\d.:/])#{optional(:date_prefix)}(\\d{1,2})[./]#{MONTH_NUMBER}(?:[./](\\d{4}|\\d{2}))?(?![[:alnum:]:]|[./]\\d)"],
        plain_time: pattern["(?<![\\d.:/])(\\d{1,2})(?::(\\d{2})#{meridiem}|\\s*#{period}(?![[:alnum:]]))#{day_part}#{time_end}"],
        time_prefix_end: pattern["(?<![[:alnum:]])(?:#{group(list(:time_prefix))}|@)\\s*\\z"]
      }
    end

    def take(pattern)
      position = 0
      while (match = @patterns[pattern].match(@text, position))
        result = block_given? ? yield(match) : true
        if result
          @text = "#{match.pre_match} #{match.post_match}"
          return result
        end
        position = match.begin(0) + 1
      end
      nil
    end

    def parse_recurrence
      weekday = take(:every_weekday) { |match| weekday_index(match[1]) }
      if weekday
        @frequency = 7
        @date = upcoming_weekday(weekday)
      elsif (count = take(:every_count) { |match| match[1].to_i > 0 && match[1].to_i * unit_days(match[2]) })
        @frequency = count
      elsif take(:daily)
        @frequency = 1
      elsif take(:weekly)
        @frequency = 7
      elsif take(:monthly)
        @frequency = -1
      end
    end

    def parse_dates
      return if @date

      range = take(:iso_date) { |match| build_date(match[1].to_i, match[2].to_i, match[3].to_i) }
      range ||= take(:day_month) { |match| date_range(match[1], match[2], month_index(match[3]), match[4]) }
      range ||= take(:month_day) { |match| date_range(match[2], match[3], month_index(match[1]), match[4]) }
      range ||= take(:numeric_range) { |match| date_range(match[1], match[2], month_number(match[3]), match[4]) }
      range ||= take(:numeric_date) do |match|
        date_range(match[1], nil, month_number(match[2]), match[3]) unless match.pre_match.match?(@patterns[:time_prefix_end])
      end
      range ||= take(:day_only) { |match| day_of_month((match[1] || match[2]).to_i) }
      take(:weekday) if range
      range ||= take(:day_after_tomorrow) { @today + 2 }
      range ||= take(:today) { @today }
      range ||= take(:tomorrow) { @today + 1 }
      range ||= take(:in_count) { |match| @today + match[1].to_i * unit_days(match[2]) }
      range ||= take(:next_week) { @today + 7 }
      range ||= take(:weekday) do |match|
        date = upcoming_weekday(weekday_index(match[2]))
        match[1] ? date + 7 : date
      end
      @date, @end_date = range if range.is_a?(Array)
      @date = range if range.is_a?(Date)
    end

    def parse_duration
      @duration = take(:duration_half_hour) { 30 }
      @duration ||= take(:duration_hour) { 60 }
      @duration ||= take(:duration_number) do |match|
        value = match[1].tr(",", ".").to_f
        minutes = includes?(:minute_units, match[2]) ? value : value * 60
        minutes.round if minutes > 0 && minutes <= 7 * 24 * 60
      end
    end

    def parse_times
      range = take(:time_range) do |match|
        prefix, separator = match[1], match[5]
        explicit = prefix || separator.match?(/\A[-–—]\z/) || match[3] || match[7] || match[4] || match[8]
        next nil if !explicit || (includes?(:range_and, separator) && !includes?(:range_between, prefix))

        end_period = period(match[8]) || day_part_period(match[9])
        finish = clock(match[6], match[7], end_period)
        start_period = period(match[4])
        if start_period == nil && end_period != nil
          start_period = end_period
          pm_start = clock(match[2], match[3], end_period)
          start_period = nil if pm_start == nil || finish == nil || pm_start[0] * 60 + pm_start[1] > finish[0] * 60 + finish[1]
        end
        start = clock(match[2], match[3], start_period)
        finish = [23, 59] if finish == nil && match[6].to_i == 24 && match[7].to_i == 0 && end_period == nil
        [start, finish] if start && finish
      end
      range ||= take(:bare_range) do |match|
        day_period = day_part_period(match[5])
        start = clock(match[1], match[2], day_period)
        finish = clock(match[3], match[4], day_period)
        start = clock(match[1], match[2], nil) if day_period && start && finish && start[0] * 60 + start[1] > finish[0] * 60 + finish[1]
        finish = [23, 59] if finish == nil && match[3].to_i == 24 && match[4].to_i == 0 && day_period == nil
        [start, finish] if start && finish
      end
      if range
        @start, @finish = range
        return
      end
      @start = take(:noon) { [12, 0] }
      @start ||= take(:prefixed_time) { |match| clock(match[1], match[2], period(match[3]) || day_part_period(match[4])) }
      @start ||= take(:plain_time) { |match| clock(match[1], match[2], period(match[3] || match[4]) || day_part_period(match[5])) }
    end

    def clock(hour, minute, day_period)
      hour = hour.to_i
      minute = minute.to_i
      return nil if minute > 59
      if day_period != nil
        return nil if hour < 1 || hour > 12
        hour = hour % 12 + (day_period == :pm ? 12 : 0)
      end
      return nil if hour > 23
      [hour, minute]
    end

    def period(text)
      return nil if text == nil
      includes?(:pm, text) ? :pm : :am
    end

    def day_part_period(part)
      return nil if part == nil
      includes?(:morning, part) ? :am : :pm
    end

    def date_range(first_day, last_day, month, year)
      first = build_date(year, month, first_day.to_i)
      return nil if first == nil
      if year == nil && first < @today
        first = build_date(@today.year + 1, month, first_day.to_i)
        return nil if first == nil
      end
      return first if last_day == nil

      last = build_date(first.year, month, last_day.to_i)
      return nil if last == nil || last < first
      [first, last]
    end

    def day_of_month(day)
      date = build_date(@today.year, @today.month, day)
      return date if date && date >= @today
      following = @today.next_month
      build_date(following.year, following.month, day)
    end

    def month_number(value)
      return value.to_i if value.match?(/\A\d+\z/)
      index = ROMAN_MONTHS.index(value.downcase)
      index && index + 1
    end

    def build_date(year, month, day)
      year = year == nil ? @today.year : year.to_i
      year += 2000 if year < 100
      return nil if month == nil || !Date.valid_date?(year, month, day)
      Date.new(year, month, day)
    end

    def unit_days(unit)
      includes?(:week_units, unit) ? 7 : 1
    end

    def month_index(word)
      word = normalize(word)
      index = @months.index { |names| names.include?(word) }
      index && index + 1
    end

    def weekday_index(word)
      word = normalize(word)
      @weekdays.index { |names| names.include?(word) }
    end

    def upcoming_weekday(wday)
      @today + (wday - @today.wday) % 7
    end

    def clean_name
      words = @text.split
      words.pop while words.any? && trailing_word?(words.last)
      words.shift while words.any? && words.first.match?(/\A[[:punct:]]+\z/)
      words.join(" ").gsub(/\s+([,.;:!?])/, "\\1").sub(/[\s,;:–—-]+\z/, "").sub(/\A[\s,;:–—-]+/, "")
    end

    def trailing_word?(word)
      @trailing.include?(word.downcase) || word.match?(/\A[[:punct:]]+\z/)
    end
  end
end
