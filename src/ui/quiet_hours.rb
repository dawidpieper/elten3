module EltenAPI
  module QuietHours
    def self.periods
      @periods ||= LocalConfig["DoNotDisturbSchedule", type: :array].select { |period| valid?(period) }
    end

    def self.replace(periods)
      LocalConfig["DoNotDisturbSchedule"] = periods
      @periods = nil
    end

    def self.valid?(period)
      return false unless period.is_a?(Hash)
      days = period["days"]
      return false unless days.is_a?(Array) && !days.empty? && days.all? { |day| day.is_a?(Integer) && day.between?(0, 6) }
      return false unless %w[start end].all? { |key| period[key].is_a?(Integer) && period[key].between?(0, 1439) }

      period["start"] != period["end"] && period["mode"].is_a?(Integer) && period["mode"].between?(1, 3)
    end

    def self.active(now)
      return [] if periods.empty?

      today = now.to_date
      minute = now.hour * 60 + now.min
      periods.filter_map do |period|
        first = period["start"]
        last = period["end"]
        if first < last
          next unless minute >= first && minute < last
          day = today
        else
          next if minute >= last && minute < first
          day = minute < last ? today - 1 : today
        end
        [day, period] if period["days"].include?(day.cwday - 1)
      end
    end
  end
end
