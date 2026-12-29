module Audio
  class RecordingEdit
    Region = Data.define(:first, :frames)

    Clip = Data.define(:input, :first, :frames, :gain, :muted, :regions) do
      def duration
        input.format.seconds_for_frames(frames)
      end

      def source
        return input if first == 0 && frames == input.frame_count
        input.segment(from: input.format.seconds_for_frames(first), to: input.format.seconds_for_frames(first + frames))
      end

      def render
        return Audio.silence(duration: duration, format: input.format) if muted
        gain == 100 ? source : source.with_attribute(VolumeSoundAttribute, gain / 100.0)
      end
    end

    attr_reader :clips, :selected, :revision, :error

    def initialize(source, time_limit: 0)
      @format = source.format.with(sample_type: :float32le)
      source = source.convert(format: @format)
      @limit = @format.frames_for_seconds(time_limit) if time_limit > 0
      frames = source.frame_count
      raise ArgumentError, "Recording must have a known, positive duration" unless frames && frames > 0
      @limited = @limit && frames > @limit
      frames = @limit if @limited
      @original = Clip.new(source, 0, frames, 100, false, [Region.new(0, frames)].freeze)
      @undo = []
      @redo = []
      @revision = 0
      restore([[@original], [], 0])
    end

    def limited?
      @limited
    end

    def changed?
      return true if @offsets.last != @original.frames
      @clips.each_with_index.any? do |clip, i|
        clip.input != @original.input || clip.first != @offsets[i] || clip.gain != 100 || clip.muted
      end
    end

    def duration
      @format.seconds_for_frames(@offsets.last)
    end

    def position
      @format.seconds_for_frames(@cursor)
    end

    def position=(seconds)
      @cursor = @format.frames_for_seconds(seconds).clamp(0, @offsets.last)
    end

    def positions_for(original_seconds)
      frame = @format.frames_for_seconds(original_seconds)
      positions = []
      offset = 0
      @clips.each do |clip|
        clip.regions.each do |region|
          if region.first && frame >= region.first && frame < region.first + region.frames
            positions << @format.seconds_for_frames(offset + frame - region.first)
          end
          offset += region.frames
        end
      end
      positions
    end

    def marker
      @marker && @format.seconds_for_frames(@marker)
    end

    def index
      (@offsets.bsearch_index { |offset| offset > @cursor } || @clips.size) - 1
    end

    def start_of(i)
      @format.seconds_for_frames(@offsets.fetch(i))
    end

    def selection_duration
      @format.seconds_for_frames(@selected.sum { |i| @clips[i].frames })
    end

    def navigate(direction)
      target = index + direction
      return unavailable unless target.between?(0, @clips.size - 1)
      @cursor = @offsets[target]
      @error = nil
      true
    end

    def mark_start
      return unavailable if @cursor == @offsets.last
      select([], marker: @cursor)
    end

    def mark_end
      return unavailable(:selection) unless @marker && @marker < @cursor
      mark_range(@marker, @cursor)
    end

    def adjust_boundary(edge, delta)
      step = @format.frames_for_seconds(delta)
      if @marker && edge == :start
        target = @marker + step
        return unavailable unless target.between?(0, @offsets.last - 1)
        @cursor = target
        return select([], marker: target)
      end
      return unavailable(:selection) if @selected.empty? || @selected.last - @selected.first + 1 != @selected.size
      first = @offsets[@selected.first]
      last = @offsets[@selected.last + 1]
      if edge == :start
        first += step
      else
        last += step
      end
      return unavailable if first < 0 || last > @offsets.last || first >= last
      mark_range(first, last, edge: edge)
    end

    def toggle_selection
      i = index
      select(@selected.include?(i) ? @selected - [i] : (@selected + [i]).sort)
    end

    def select_all
      select(@clips.each_index.to_a)
    end

    def clear_selection
      select([])
    end

    def split
      return unavailable if @offsets.include?(@cursor)
      i = index
      selected = @selected.map { |n| n > i ? n + 1 : n }
      selected.insert(selected.index(i) + 1, i + 1) if selected.include?(i)
      change(slice(@clips, 0, @cursor) + slice(@clips, @cursor, @offsets.last), selected, @cursor)
    end

    def move(direction)
      moving = @selected.empty? ? [index] : @selected
      return unavailable if moving.first + direction < 0 || moving.last + direction >= @clips.size
      clips = @clips.dup
      order = direction > 0 ? moving.reverse : moving
      order.each { |i| clips[i], clips[i + direction] = clips[i + direction], clips[i] }
      cursor = clips.take(moving.first + direction).sum(&:frames)
      change(clips, @selected.map { |i| i + direction }, cursor)
    end

    def adjust_gain(delta)
      transform { |clip| clip.with(gain: (clip.gain + delta).clamp(1, 300)) }
    end

    def toggle_mute
      mute = !targets.all? { |i| @clips[i].muted }
      transform { |clip| clip.with(muted: mute) }
    end

    def fade(direction, seconds)
      requested = @format.frames_for_seconds(seconds) if seconds
      return unavailable if requested && requested <= 0
      clips = @clips.dup
      groups(targets).each do |group|
        first = @offsets[group.first]
        last = @offsets[group.last + 1]
        length = requested ? [requested, last - first].min : last - first
        start = direction == :in ? first : last - length
        group.each do |i|
          offset = @offsets[i] - start
          next if offset >= length || offset + clips[i].frames <= 0
          clips[i] = fade_clip(clips[i], direction, offset, length)
        end
      end
      change(clips, @selected, @cursor)
    end

    def peak
      peak = 0.0
      render(@clips.values_at(*targets)).each_buffer do |buffer|
        yield if block_given?
        low, high = PCM.decode(buffer.data, buffer.format).minmax
        peak = [peak, -low, high].max
      end
      peak
    end

    def normalize(peak)
      return unavailable unless peak.finite? && peak > 0 && peak != 1
      transform do |clip|
        clip.muted ? clip : clip.with(input: clip.source.with_attribute(VolumeSoundAttribute, 1.0 / peak), first: 0)
      end
    end

    def copy
      return unavailable(:selection) if @selected.empty?
      @clipboard = @clips.values_at(*@selected)
      @error = nil
      true
    end

    def cut
      copied = @clips.values_at(*@selected)
      return false unless delete
      @clipboard = copied
      true
    end

    def paste
      return unavailable unless @clipboard
      insert(@clipboard)
    end

    def insert_silence(seconds)
      frames = @format.frames_for_seconds(seconds)
      return unavailable if frames <= 0
      silence = Audio.silence(duration: seconds, format: @format)
      insert([Clip.new(silence, 0, frames, 100, false, [Region.new(nil, frames)].freeze)])
    end

    def delete
      return unavailable(:selection) if @selected.empty?
      return unavailable(:empty) if @selected.size == @clips.size
      change(@clips.values_at(*unselected), [], @offsets[@selected.first])
    end

    def trim
      return unavailable(:selection) if @selected.empty?
      return unavailable if @selected.size == @clips.size
      change(@clips.values_at(*@selected), [], 0)
    end

    def join
      return unavailable(:selection) if @selected.size < 2 || @selected.last - @selected.first + 1 != @selected.size
      clips = @clips.dup
      parts = clips[@selected.first..@selected.last]
      clips[@selected.first..@selected.last] = merge(parts)
      change(clips, [@selected.first], @offsets[@selected.first])
    end

    def reset
      change([@original], [], 0)
    end

    def undo
      return unavailable if @undo.empty?
      @redo << snapshot
      restore(@undo.pop)
    end

    def redo
      return unavailable if @redo.empty?
      @undo << snapshot
      restore(@redo.pop)
    end

    def source(mode = :all)
      @error = nil
      case mode
      when :all
        render(@clips)
      when :current
        @clips[index].render
      when :selection, :without
        return unavailable(:selection, nil) if @selected.empty?
        return render(@clips.values_at(*@selected)) if mode == :selection
        return unavailable(:empty, nil) if @selected.size == @clips.size
        render(cut_preview)
      else
        raise ArgumentError, "Unknown recording preview mode"
      end
    end

    private

    def unavailable(reason = nil, result = false)
      @error = reason
      result
    end

    def select(indices, marker: nil)
      @selected = indices.freeze
      @marker = marker
      @range_base = nil
      @error = nil
      true
    end

    def snapshot
      [@clips, @selected, @cursor, @marker, @range_base]
    end

    def restore(state)
      @clips, @selected, @cursor, @marker, @range_base = state
      @clips.freeze
      @selected.freeze
      @offsets = [0]
      @clips.each { |clip| @offsets << @offsets.last + clip.frames }
      @revision += 1
      @error = nil
      true
    end

    def change(clips, selected, cursor, range_base: nil)
      return unavailable if @clips == clips && @selected == selected && @cursor == cursor && !@marker
      @undo << snapshot
      @redo.clear
      restore([clips, selected, cursor, nil, range_base])
    end

    def intersect(parts, first, last)
      offset = 0
      parts.filter_map do |part|
        from = [first - offset, 0].max
        to = [last - offset, part.frames].min
        offset += part.frames
        next if from >= to
        to - from == part.frames ? part : yield(part, from, to)
      end
    end

    def slice(clips, first, last)
      intersect(clips, first, last) do |clip, from, to|
        regions = intersect(clip.regions, from, to) do |region, start, finish|
          Region.new(region.first && region.first + start, finish - start)
        end
        clip.with(first: clip.first + from, frames: to - from, regions: regions.freeze)
      end
    end

    def merge(parts)
      frames = parts.sum(&:frames)
      regions = parts.flat_map(&:regions).freeze
      if parts.all? { |part| part.gain == parts.first.gain && part.muted == parts.first.muted }
        if parts.each_cons(2).all? { |a, b| a.input == b.input && a.first + a.frames == b.first }
          return parts.first.with(frames: frames, regions: regions)
        end
        return parts.first.with(input: Audio.concat(*parts.map(&:source)), first: 0, frames: frames, regions: regions)
      end
      Clip.new(render(parts), 0, frames, 100, false, regions)
    end

    def mark_range(first, last, edge: :end)
      base = @range_base || @clips
      before = slice(base, 0, first)
      middle = slice(base, first, last)
      after = slice(base, last, @offsets.last)
      selected = (before.size...before.size + middle.size).to_a
      change(before + middle + after, selected, edge == :start ? first : last, range_base: base)
    end

    def insert(parts)
      frames = parts.sum(&:frames)
      return unavailable(:limit) if @limit && @offsets.last + frames > @limit
      before = slice(@clips, 0, @cursor)
      after = slice(@clips, @cursor, @offsets.last)
      selected = (before.size...before.size + parts.size).to_a
      change(before + parts + after, selected, @cursor + frames)
    end

    def unselected
      @clips.each_index.to_a - @selected
    end

    def targets
      @selected.empty? ? @clips.each_index.to_a : @selected
    end

    def transform
      clips = @clips.dup
      targets.each { |i| clips[i] = yield clips[i] }
      change(clips, @selected, @cursor)
    end

    def groups(indices)
      indices.slice_when { |a, b| b != a + 1 }
    end

    def fade_clip(clip, direction, offset, length)
      left = [-offset, 0].max
      right = [length - 1 - offset, clip.frames - 1].min
      if length == 1
        points = [[@format.seconds_for_frames(left), 0.0]]
        neighbour = direction == :in ? left + 1 : left - 1
        points << [@format.seconds_for_frames(neighbour), 1.0] if neighbour.between?(0, clip.frames - 1)
      else
        points = [left, right].uniq.map do |frame|
          progress = (offset + frame).to_f / (length - 1)
          [@format.seconds_for_frames(frame), direction == :in ? progress : 1.0 - progress]
        end
      end
      clip.with(input: clip.source.with_attribute(VolumeSoundAttribute, envelope: points), first: 0)
    end

    def cut_preview
      window = @format.frames_for_seconds(2)
      groups(unselected).flat_map do |group|
        parts = @clips.values_at(*group)
        frames = parts.sum(&:frames)
        if group.first == 0
          slice(parts, [frames - window, 0].max, frames)
        elsif group.last == @clips.size - 1
          slice(parts, 0, [window, frames].min)
        elsif frames > 2 * window
          slice(parts, 0, window) + slice(parts, frames - window, frames)
        else
          parts
        end
      end
    end

    def render(clips)
      clips.size == 1 ? clips.first.render : Audio.concat(*clips.map(&:render))
    end
  end
end
