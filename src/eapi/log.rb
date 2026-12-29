# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

module EltenAPI
module Log  
class Entry
    attr_reader :level, :message, :time
    attr_accessor:first_occurrence, :occurrences
    def initialize(level, message, time, occurrences=1)
      @level=level
      @message=message
      @time=time
    @occurrences=occurrences
      end
    def to_s(dsplevel=true, dspdate=true)
w=""
if @occurrences>1
  w+="#{@occurrences}x: "
  end
if dsplevel
  case self.level
  when -1
    w+="D: "
    when 0
     w+="I: "
     when 1
       w+="W: "
       when 2
         w+="E: "
       end
     end
     w+=self.message
     if @first_occurrence!=nil
       t=sprintf("%02d:%02d:%02d", self.first_occurrence.hour, self.first_occurrence.min, self.first_occurrence.sec)
    w+=" (#{t} -" if dspdate==true
       end
       t=sprintf("%02d:%02d:%02d", self.time.hour, self.time.min, self.time.sec)
    w+=" "
    w+="(" if @first_occurrence==nil && dspdate==true
       w+="#{t})" if dspdate==true
  return w
      end
  end
MAX_ENTRIES = 4_096
  MAX_HEADINGS = 32
  Events = []
  @events_by_level = {-1 => Events, 0 => [], 1 => [], 2 => []}
  @headings = []
  @mutex = Mutex.new
  @logfile = nil

  class << self
    include EltenAPI

    def add(level, msg, tm = nil)
      entry = Entry.new(level, msg.to_s.dup.freeze, tm || Time.now)
      @mutex.synchronize do
        if level.nil?
          @headings << entry
          @headings.shift if @headings.size > MAX_HEADINGS
        else
          @events_by_level.each do |minimum, events|
            next if level < minimum

            if matching_entries?(events.last, entry)
              events[-1] = combine(events.last, entry)
            else
              events << entry
              events.shift if events.size > MAX_ENTRIES
            end
          end
        end
        write_entry(entry)
      end
    end

    def debug(msg)
      add(-1, msg)
    end

    def info(msg)
      add(0, msg)
    end

    def warning(msg)
      add(1, msg)
    end

    def error(msg)
      add(2, msg)
    end

    def head(msg)
      add(nil, msg)
    end

    def get(limit = 100, level = 0, dsplevel = true, dspdate = true)
      headings, entries = @mutex.synchronize do
        latest = []
        if limit > 0
          minimum = @events_by_level.keys.reverse_each.find { |candidate| candidate <= level }
          events = @events_by_level.fetch(minimum, Events)
          events.reverse_each do |entry|
            next if entry.level < level

            if matching_entries?(latest.last, entry)
              latest[-1] = combine(entry, latest.last)
            elsif latest.size < limit
              latest << entry
            else
              break
            end
          end
        end
        [@headings.dup, latest.reverse]
      end

      [headings, entries].map do |group|
        group.map { |entry| entry.to_s(dsplevel, dspdate) }.join("\r\n")
      end.join("\r\n")
    end

    private

    def matching_entries?(left, right)
      left && left.level == right.level && left.message == right.message
    end

    def combine(earlier, later)
      entry = later.dup
      entry.occurrences += earlier.occurrences
      entry.first_occurrence = earlier.first_occurrence || earlier.time
      entry
    end

    def write_entry(entry)
      @logfile = open_log if @logfile.nil?
      @logfile.write(entry.to_s + "\n") if @logfile
    rescue IOError, SystemCallError
      begin
        @logfile.close if @logfile
      rescue IOError, SystemCallError
      ensure
        @logfile = false
      end
    end

    def open_log
      path = EltenPath.join(Dirs.eltendata, "elten.log")
      oldpath = EltenPath.join(Dirs.eltendata, "elten.old.log")
      File.rename(path, oldpath) if File.file?(path)
      File.open(path, "wb").tap { |file| file.sync = true }
    end
  end
end
end
