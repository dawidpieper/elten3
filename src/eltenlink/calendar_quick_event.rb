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

    MONTHS = [
      %w[january jan stycznia styczeń styczen],
      %w[february feb lutego luty],
      %w[march mar marca marzec],
      %w[april apr kwietnia kwiecień kwiecien],
      %w[may maja maj],
      %w[june jun czerwca czerwiec],
      %w[july jul lipca lipiec],
      %w[august aug sierpnia sierpień sierpien],
      %w[september sept sep września wrzesnia wrzesień wrzesien],
      %w[october oct października pazdziernika październik pazdziernik],
      %w[november nov listopada listopad],
      %w[december dec grudnia grudzień grudzien]
    ].freeze

    WEEKDAYS = [
      %w[sunday niedziela niedzielę niedziele],
      %w[monday poniedziałek poniedzialek],
      %w[tuesday wtorek],
      %w[wednesday środa środę sroda srode],
      %w[thursday czwartek],
      %w[friday piątek piatek],
      %w[saturday sobota sobotę sobote]
    ].freeze

    TRAILING_WORDS = %w[o at on in w we od from do to until till za na for przez dnia the of and i @ - – —].freeze

    B = "(?<![[:alnum:]])"
    A = "(?![[:alnum:]])"
    MONTH = "(" + MONTHS.flatten.sort_by { |word| -word.length }.join("|") + ")"
    WEEKDAY = "(" + WEEKDAYS.flatten.sort_by { |word| -word.length }.join("|") + ")"
    ORDINAL = "(?:\\.|st|nd|rd|th|-?go|-?ego)?"
    MONTH_NUMBER = "(\\d{1,2}|[ivx]{1,4})"
    DAY_PART = "(?:\\s+(rano|wieczorem|po\\s+południu|po\\s+poludniu|in\\s+the\\s+morning|in\\s+the\\s+afternoon|in\\s+the\\s+evening))?"
    MERIDIEM = "(?:\\s*(a\\.?m\\.?|p\\.?m\\.?)(?![[:alnum:]]))?"
    EVERY = "(?:every|each|co|w\\s+każd[yąa]|w\\s+kazd[yaą]|każd[yąa]|kazd[yaą])"
    NEXT = "(next|przyszł[yąa]|przyszl[yaą]|następn[yąa]|nastepn[yaą])"
    DAYS_UNIT = "(days?|dni|dzień|dzien|weeks?|tygodnie|tygodni|tydzień|tydzien)"
    DURATION_UNIT = "(h|hrs?|hours?|godz\\.?|godzin[ęeya]?|min\\.?|mins?|minutes?|minut[ęeya]?)"

    def self.flags
      Regexp::IGNORECASE
    end

    PATTERNS = {
      every_weekday: Regexp.new("#{B}#{EVERY}\\s+#{WEEKDAY}#{A}", flags),
      every_count: Regexp.new("#{B}(?:every|co)\\s+(\\d+)\\s+#{DAYS_UNIT}#{A}", flags),
      daily: Regexp.new("#{B}(?:every\\s+day|daily|codziennie|każdego\\s+dnia|kazdego\\s+dnia|co\\s+dzień|co\\s+dzien)#{A}", flags),
      weekly: Regexp.new("#{B}(?:every\\s+week|weekly|co\\s+tydzień|co\\s+tydzien|każdego\\s+tygodnia|kazdego\\s+tygodnia)#{A}", flags),
      monthly: Regexp.new("#{B}(?:every\\s+month|monthly|co\\s+miesiąc|co\\s+miesiac|każdego\\s+miesiąca|kazdego\\s+miesiaca)#{A}", flags),
      iso_date: Regexp.new("#{B}(?:(?:on|dnia)\\s+)?(\\d{4})-(\\d{1,2})-(\\d{1,2})#{A}", flags),
      day_month: Regexp.new("#{B}(?:(?:on|dnia)\\s+)?(?:the\\s+)?(\\d{1,2})#{ORDINAL}(?:\\s*[-–]\\s*(\\d{1,2})#{ORDINAL})?\\s+(?:of\\s+)?#{MONTH}\\.?(?:,?\\s+(\\d{4}))?#{A}", flags),
      month_day: Regexp.new("#{B}(?:on\\s+)?#{MONTH}\\.?\\s+(\\d{1,2})#{ORDINAL}(?:\\s*[-–]\\s*(\\d{1,2})#{ORDINAL})?(?:,?\\s+(\\d{4}))?#{A}", flags),
      numeric_range: Regexp.new("(?<![\\d.:/])(?:(?:on|dnia)\\s+)?(\\d{1,2})\\s*[-–]\\s*(\\d{1,2})[./]#{MONTH_NUMBER}(?:[./](\\d{4}|\\d{2}))?(?![[:alnum:]:]|[./]\\d)", flags),
      day_only: Regexp.new("#{B}(?:(?:on\\s+)?the\\s+(\\d{1,2})(?:st|nd|rd|th)?|dnia\\s+(\\d{1,2})(?:-?go|-?ego)?|(\\d{1,2})(?:st|nd|rd|th|-go|-ego))#{A}", flags),
      day_after_tomorrow: Regexp.new("#{B}(?:the\\s+)?(?:day\\s+after\\s+tomorrow|pojutrze)#{A}", flags),
      today: Regexp.new("#{B}(?:today|tonight|dziś|dzis|dzisiaj)#{A}", flags),
      tomorrow: Regexp.new("#{B}(?:tomorrow|jutro)#{A}", flags),
      in_count: Regexp.new("#{B}(?:in|za)\\s+(\\d+)\\s+#{DAYS_UNIT}#{A}", flags),
      next_week: Regexp.new("#{B}(?:in\\s+a\\s+week|next\\s+week|za\\s+tydzień|za\\s+tydzien|w\\s+przyszłym\\s+tygodniu|w\\s+przyszlym\\s+tygodniu)#{A}", flags),
      weekday: Regexp.new("#{B}(?:(?:on|this|w|we)\\s+)?(?:#{NEXT}\\s+)?#{WEEKDAY}#{A}", flags),
      duration_number: Regexp.new("#{B}(?:(?:for|przez|na)\\s+)?(\\d+(?:[.,]\\d+)?)\\s*#{DURATION_UNIT}(?![[:alnum:]])", flags),
      duration_half_hour: Regexp.new("#{B}(?:for\\s+half\\s+an\\s+hour|half\\s+an\\s+hour|(?:przez|na)\\s+pół\\s+godziny|(?:przez|na)\\s+pol\\s+godziny)#{A}", flags),
      duration_hour: Regexp.new("#{B}(?:for\\s+(?:an|one)\\s+hour|(?:przez|na)\\s+(?:jedną\\s+|jedna\\s+)?(?:godzinę|godzine))#{A}", flags),
      time_range: Regexp.new("(?<![\\d.:/])(?:(od|from|between|między|miedzy|w\\s+godzinach|w\\s+godz\\.?|godz\\.?)\\s+)?(\\d{1,2})(?::(\\d{2}))?#{MERIDIEM}\\s*(-|–|—|to|do|until|till|and|a)\\s*(\\d{1,2})(?::(\\d{2}))?#{MERIDIEM}#{DAY_PART}(?![[:alnum:]]|[.:/]\\d)", flags),
      bare_range: Regexp.new("(?<![\\d.:/])(?<!\\d\\s)(\\d{1,2})(?::(\\d{2}))?\\s+(\\d{1,2})(?::(\\d{2}))?#{DAY_PART}(?![[:alnum:]]|[.:/]\\d|\\s+\\d)", flags),
      noon: Regexp.new("#{B}(?:at\\s+noon|noon|w\\s+południe|w\\s+poludnie)#{A}", flags),
      prefixed_time: Regexp.new("#{B}(?:o\\s+godz(?:inie)?\\.?|o|at|godz\\.?|@)\\s*(\\d{1,2})(?:[:.](\\d{2}))?#{MERIDIEM}#{DAY_PART}(?![[:alnum:]]|[.:/]\\d)", flags),
      numeric_date: Regexp.new("(?<![\\d.:/])(?:(?:on|dnia)\\s+)?(\\d{1,2})[./]#{MONTH_NUMBER}(?:[./](\\d{4}|\\d{2}))?(?![[:alnum:]:]|[./]\\d)", flags),
      plain_time: Regexp.new("(?<![\\d.:/])(\\d{1,2})(?::(\\d{2})#{MERIDIEM}|\\s*(a\\.?m\\.?|p\\.?m\\.?)(?![[:alnum:]]))#{DAY_PART}(?![[:alnum:]]|[.:/]\\d)", flags)
    }.freeze

    def self.parse(text, default_date, today=Date.today)
      new(text, default_date, today).parse
    end

    def initialize(text, default_date, today)
      text = text.to_s.dup
      text.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
      text = text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace).scrub
      @text = " #{text.gsub(/\s+/, " ")} "
      @default_date = default_date
      @today = today
      @frequency = 0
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

    def take(pattern)
      position = 0
      while (match = pattern.match(@text, position))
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
      weekday = take(PATTERNS[:every_weekday]) { |match| weekday_index(match[1]) }
      if weekday
        @frequency = 7
        @date = upcoming_weekday(weekday)
      elsif (count = take(PATTERNS[:every_count]) { |match| match[1].to_i > 0 && match[1].to_i * unit_days(match[2]) })
        @frequency = count
      elsif take(PATTERNS[:daily])
        @frequency = 1
      elsif take(PATTERNS[:weekly])
        @frequency = 7
      elsif take(PATTERNS[:monthly])
        @frequency = -1
      end
    end

    def parse_dates
      return if @date

      range = take(PATTERNS[:iso_date]) { |match| build_date(match[1].to_i, match[2].to_i, match[3].to_i) }
      range ||= take(PATTERNS[:day_month]) { |match| date_range(match[1], match[2], month_index(match[3]), match[4]) }
      range ||= take(PATTERNS[:month_day]) { |match| date_range(match[2], match[3], month_index(match[1]), match[4]) }
      range ||= take(PATTERNS[:numeric_range]) { |match| date_range(match[1], match[2], month_number(match[3]), match[4]) }
      range ||= take(PATTERNS[:numeric_date]) do |match|
        date_range(match[1], nil, month_number(match[2]), match[3]) unless match.pre_match.match?(/(?<![[:alnum:]])(?:o|at|godz\.?|@)\s*\z/i)
      end
      range ||= take(PATTERNS[:day_only]) { |match| day_of_month((match[1] || match[2] || match[3]).to_i) }
      take(PATTERNS[:weekday]) if range
      range ||= take(PATTERNS[:day_after_tomorrow]) { @today + 2 }
      range ||= take(PATTERNS[:today]) { @today }
      range ||= take(PATTERNS[:tomorrow]) { @today + 1 }
      range ||= take(PATTERNS[:in_count]) { |match| @today + match[1].to_i * unit_days(match[2]) }
      range ||= take(PATTERNS[:next_week]) { @today + 7 }
      range ||= take(PATTERNS[:weekday]) do |match|
        date = upcoming_weekday(weekday_index(match[2]))
        match[1] ? date + 7 : date
      end
      @date, @end_date = range if range.is_a?(Array)
      @date = range if range.is_a?(Date)
    end

    def parse_duration
      @duration = take(PATTERNS[:duration_half_hour]) { 30 }
      @duration ||= take(PATTERNS[:duration_hour]) { 60 }
      @duration ||= take(PATTERNS[:duration_number]) do |match|
        value = match[1].tr(",", ".").to_f
        minutes = match[2].downcase.start_with?("m") ? value : value * 60
        minutes.round if minutes > 0 && minutes <= 7 * 24 * 60
      end
    end

    def parse_times
      range = take(PATTERNS[:time_range]) do |match|
        prefix, separator = match[1], match[5]
        explicit = prefix || separator.match?(/\A[-–—]\z/) || match[3] || match[7] || match[4] || match[8]
        next nil if !explicit || (%w[and a].include?(separator.downcase) && !%w[between między miedzy].include?(prefix.to_s.downcase))

        end_period = match[8] || day_part_meridiem(match[9])
        finish = clock(match[6], match[7], end_period)
        start_period = match[4]
        if start_period == nil && end_period != nil
          start_period = end_period
          pm_start = clock(match[2], match[3], end_period)
          start_period = nil if pm_start == nil || finish == nil || pm_start[0] * 60 + pm_start[1] > finish[0] * 60 + finish[1]
        end
        start = clock(match[2], match[3], start_period)
        finish = [23, 59] if finish == nil && match[6].to_i == 24 && match[7].to_i == 0 && end_period == nil
        [start, finish] if start && finish
      end
      range ||= take(PATTERNS[:bare_range]) do |match|
        period = day_part_meridiem(match[5])
        start = clock(match[1], match[2], period)
        finish = clock(match[3], match[4], period)
        start = clock(match[1], match[2], nil) if period && start && finish && start[0] * 60 + start[1] > finish[0] * 60 + finish[1]
        finish = [23, 59] if finish == nil && match[3].to_i == 24 && match[4].to_i == 0 && period == nil
        [start, finish] if start && finish
      end
      if range
        @start, @finish = range
        return
      end
      @start = take(PATTERNS[:noon]) { [12, 0] }
      @start ||= take(PATTERNS[:prefixed_time]) { |match| clock(match[1], match[2], match[3] || day_part_meridiem(match[4])) }
      @start ||= take(PATTERNS[:plain_time]) { |match| clock(match[1], match[2], match[3] || match[4] || day_part_meridiem(match[5])) }
    end

    def clock(hour, minute, period)
      hour = hour.to_i
      minute = minute.to_i
      return nil if minute > 59
      if period != nil
        return nil if hour < 1 || hour > 12
        pm = period.downcase.start_with?("p")
        hour = hour % 12 + (pm ? 12 : 0)
      end
      return nil if hour > 23
      [hour, minute]
    end

    def day_part_meridiem(part)
      return nil if part == nil
      part.downcase.match?(/\A(?:rano|in\s+the\s+morning)\z/) ? "am" : "pm"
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
      romans = %w[i ii iii iv v vi vii viii ix x xi xii]
      index = romans.index(value.downcase)
      index && index + 1
    end

    def build_date(year, month, day)
      year = year == nil ? @today.year : year.to_i
      year += 2000 if year < 100
      return nil if month == nil || !Date.valid_date?(year, month, day)
      Date.new(year, month, day)
    end

    def unit_days(unit)
      unit.downcase.match?(/\A(?:week|tydz|tyg)/) ? 7 : 1
    end

    def month_index(word)
      word = word.downcase
      index = MONTHS.index { |names| names.include?(word) }
      index && index + 1
    end

    def weekday_index(word)
      word = word.downcase
      WEEKDAYS.index { |names| names.include?(word) }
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
      TRAILING_WORDS.include?(word.downcase) || word.match?(/\A[[:punct:]]+\z/)
    end
  end
end
