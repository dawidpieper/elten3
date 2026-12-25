# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

module EltenAPI
  module Controls
    private
    class ListBox < FormField
      include WaitForItem
      # @return [Numeric] a listbox index
attr_accessor :index
# @return [Array] listbox options
attr_reader :options
attr_reader :grayed
attr_reader :item_states
attr_reader :item_audio_urls
attr_reader :item_audio_completion_labels
attr_reader :selected
attr_reader :required_multiselection_indices
attr_accessor :silent
attr_accessor :header
attr_accessor :autosayoption
attr_accessor :limit
attr_accessor :item_audio_autoplay
attr_accessor :item_audio_space_mode
attr_reader :empty_label
# Creates a listbox
#
class Flags
  MultiSelection=1
  LeftRight=2
  Silent=4
  AnyDir=8
  Circular=16
  HotKeys=32
  Tagged=64
  end

  ITEM_AUDIO_COMPLETION_BUFFER_SECONDS=0.1

  class ItemAudioSource
    attr_reader :kind, :value, :identity

    def initialize(kind, value, identity=value)
      @kind, @value, @identity=kind, value, identity
    end

    def ==(other)
      return false unless other.is_a?(ItemAudioSource) && other.kind==kind
      [:location, :data].include?(kind) ? other.value==value : other.identity.equal?(identity)
    end
  end
  private_constant :ItemAudioSource

  @@audio_entries={}
  @@audio_control_frame = 0
  ItemStatus = Struct.new(:sound, :speech_prefix, :braille_prefix, keyword_init: true) do
    def key
      [:custom, sound.to_s, speech_prefix.to_s, braille_prefix.to_s]
    end
  end

  def self.item_status(sound, speech_prefix, braille_prefix)
    ItemStatus.new(sound: sound, speech_prefix: speech_prefix, braille_prefix: braille_prefix)
  end

  def self.tick_audio_players(update_controls = true)
    @@audio_control_frame += 1 if update_controls
    @@audio_entries.delete_if do |id, entry|
      player=entry[:player]
      if entry[:last_control_frame] < @@audio_control_frame - 1
        EltenAPI::MediaControls.release(entry) if defined?(EltenAPI::MediaControls)
        begin
          player.close if player
        rescue Exception
        end
        entry[:player]=nil
        true
      elsif player==nil
        !replay_pending?(entry)
      else
        announce_item_audio_completion(entry, player)
        # A media Stop can reset the position to zero. Retire that Player
        # before the next queued Play can reach an unselected item.
        stopped = defined?(EltenAPI::MediaControls) && EltenAPI::MediaControls.stopped?(player)
        (player.completed || stopped) ? !finish_item_audio(entry) : false
      end
    end
  end

  def self.replay_pending?(entry)
    defined?(EltenAPI::MediaControls) && EltenAPI::MediaControls.replay_pending?(entry)
  end

  def self.finish_item_audio(entry)
    player = entry[:player]
    keep = defined?(EltenAPI::MediaControls) &&
      EltenAPI::MediaControls.offer_replay(player, entry, entry[:replay])
    begin
      player.close
    rescue StandardError
    end
    entry[:player] = nil
    keep
  end

  def self.announce_item_audio_completion(entry, player)
    label=entry[:completion_label]
    return if label==nil || label.to_s=="" || entry[:completion_announced]
    return if player.respond_to?(:paused?) && player.paused?
    duration=player.duration.to_f
    return if duration<=0 || duration-player.position.to_f>ITEM_AUDIO_COMPLETION_BUFFER_SECONDS
    entry[:completion_announced]=true
    speak(label, pan: entry[:pan]||50)
  rescue Exception
  end
  #
# @param options [Array] an options list
# @param header [String] a listbox caption
# @param index [Numeric] an initial index
# @param flags [Int] combination of flags
# @param quiet [Boolean] don't read a caption at creation
# @param empty_label [String, nil] custom text announced when the list is empty
def initialize(options, header: "", index: 0, flags: 0, quiet: true, empty_label: nil, keys: nil)
  keys=normalize_item_keys(keys, options.size) unless keys==nil
    $lastkeychar=nil
    @border = true
            @border=false if Configuration.listtype == :circular or (flags&Flags::Circular)>0
                                    @lr=((flags & Flags::LeftRight)>0)
            @multi=((flags & Flags::MultiSelection)>0)
@silent=((flags & Flags::Silent)>0)
@anydir=((flags & Flags::AnyDir)>0)
@hk=((flags & Flags::HotKeys)>0)
@tagged=((flags & Flags::Tagged)>0)
@limit=-1
@item_states=[]
@item_audio_urls=[]
@item_audio_sources=[]
@item_audio_autoplay_values=[]
@item_audio_completion_labels=[]
@item_audio_entries={}
@item_audio_autoplay=true
@item_audio_space_mode=:pause
@late_state_focus_until=0.0
@late_state_focus_index=nil
@late_state_focus_pos=50
@late_state_focus_known_states=[]
@late_state_focus_played={}
@selected_now=false
@requested_select=false
@required_multiselection_indices=[]
@wait_for_item_quiet=quiet
  self.empty_label=empty_label
  options=options.deep_dup
        index = 0 if index == nil
           index = 0 if index >= options.size
      index+=options.size if index<0
      self.index = index
self.options=(options)
@item_keys=keys
                                                @selected = []
                                                            for i in 0..@options.size - 1
              @grayed[i] = false if @grayed[i]!=true
              @selected[i] = false
              end
                        header="" if header==nil
                                    @header = text_utf8(header)
                                    @autosayoption=true
                                                  focus if quiet == false
                                        end

def empty_label=(label)
  @empty_label=label==nil ? nil : text_utf8(label)
end

def options=(opts)
  @item_keys=nil
  @required_multiselection_indices.clear if @required_multiselection_indices!=nil
  @options||=[]
  @options.clear
  @grayed||=[]
  @grayed.clear
  @selected.clear if @selected!=nil
  @item_states||=[]
  @item_states.clear
  clear_item_audio
  @hotkeys||={}
  @hotkeys.clear
  options, grayed, hotkeys=prepare_options(opts)
  @options.concat(options)
  @grayed.concat(grayed)
  @hotkeys.merge!(hotkeys)
  options.size.times do
    @item_states << {}
    @selected << false if @selected!=nil
  end
  0..options.size-1
end

# Change one label without resetting selection, states, item keys or active players.
def replace_option(index, value)
  return false unless index.is_a?(Integer) && index >= 0 && index < @options.size

  key = nil
  @options[index] = prepare_option(value) { |hotkey| key = hotkey }
  # A nil label hides its item automatically. Only that kind of hiding expires with the label.
  auto_grayed = @auto_grayed&.delete(index)
  if auto_grayed || @grayed[index] != true
    @grayed[index] = value.nil?
    (@auto_grayed ||= {})[index] = true if value.nil?
  end
  if @hk && @option_hotkeys[index] != key
    previous = @option_hotkeys[index]
    @option_hotkeys[index] = key
    if previous && @hotkeys[previous] == index
      owner = @option_hotkeys.rindex(previous)
      if owner
        @hotkeys[previous] = owner
      else
        @hotkeys.delete(previous)
      end
    end
    @hotkeys[key] = index if key && index > @hotkeys.fetch(key, -1)
  end
  true
end

def update_options(options, keys:, fallback: :nearest)
  raise ArgumentError, "fallback must be :nearest or :first" unless [:nearest, :first].include?(fallback)
  keys=normalize_item_keys(keys, options.size)
  old_auto_grayed = @auto_grayed
  options, grayed, hotkeys=prepare_options(options)
  previous=(@item_keys || []).each_with_index.to_h
  indices=keys.map { |key| previous[key] }
  positions={}
  indices.each_with_index { |old, index| positions[old]=index if old!=nil }
  old_index=@index
  current=positions[old_index]

  @item_audio_entries.keys.each { |index| close_item_audio(index) unless positions.key?(index) }
  @item_audio_entries=@item_audio_entries.transform_keys { |index| positions[index] }
  @grayed.replace(indices.each_with_index.map do |old, index|
    next grayed[index] == true unless old && @grayed[old] == true

    if old_auto_grayed&.key?(old)
      (@auto_grayed ||= {})[index] = true
    else
      @auto_grayed&.delete(index)
    end
    true
  end)
  @selected.replace(indices.map { |old| old==nil ? false : @selected[old] })
  @item_states.replace(indices.map { |old| old==nil ? {} : @item_states[old] })
  [@item_audio_urls, @item_audio_sources, @item_audio_autoplay_values, @item_audio_completion_labels].each do |values|
    values.replace(indices.map { |old| old==nil ? nil : values[old] })
  end
  @required_multiselection_indices.replace(@required_multiselection_indices.filter_map { |index| positions[index] })
  @options.replace(options)
  @hotkeys.replace(hotkeys)
  @item_keys=keys
  available=(0...options.size).reject { |index| hidden?(index) }
  @index=if current!=nil && !hidden?(current)
    current
  elsif fallback==:first
    available.first
  else
    available.min_by { |index| [(index-old_index.to_i).abs, -index] }
  end
  @index||=options.empty? ? 0 : -1
  pause_other_item_audio(@index) if current!=@index
  @late_state_focus_index=positions[@late_state_focus_index]
  @late_state_focus_index=nil if @late_state_focus_index!=@index
  @late_state_focus_pos=lpos
  @item_audio_entries[@index][:pan]=lpos if @item_audio_entries[@index]!=nil
  @selected_now=false
  self
end

def clear_options
  @auto_grayed=nil
  @option_hotkeys&.clear
  @item_keys=[] if @item_keys!=nil
  @required_multiselection_indices&.clear
  @options.clear
  @grayed.clear
  @selected.clear if @selected!=nil
  @item_states.clear
  clear_item_audio
  @hotkeys.clear if @hotkeys!=nil
end

def request_select
  @requested_select=true
end

def prepend_options(opts, states=[], audio_sources=[], audio_autoplay=[], audio_completion_labels=[])
  old_options=@options.dup
  old_grayed=@grayed.dup
  old_auto_grayed=@auto_grayed
  old_option_hotkeys=@option_hotkeys
  old_selected=@selected.dup
  old_states=@item_states.dup
  old_audio_urls=@item_audio_urls.dup
  old_audio_sources=@item_audio_sources.dup
  old_audio_autoplay=@item_audio_autoplay_values.dup
  old_audio_completion_labels=@item_audio_completion_labels.dup
  old_audio_entries=@item_audio_entries.dup
  @item_audio_entries={}
  self.options=opts
  for i in 0...states.size
    set_item_states(i, states[i]) if states[i]!=nil
  end
  for i in 0...audio_sources.size
    set_item_audio(i, audio_sources[i], autoplay: audio_autoplay[i]!=false, completion_label: audio_completion_labels[i]) if audio_sources[i]!=nil
  end
  @options+=old_options
  offset = opts.size
  @grayed.fill(false, @grayed.size...offset)
  @grayed.concat(old_grayed)
  old_auto_grayed&.each_key { |index| (@auto_grayed ||= {})[offset + index] = true }
  if @hk
    @option_hotkeys.fill(nil, @option_hotkeys.size...offset)
    @option_hotkeys.concat(old_option_hotkeys)
    old_option_hotkeys.each_with_index { |key, index| @hotkeys[key] = offset + index if key }
  end
  @selected+=old_selected
  @item_states+=old_states
  @item_audio_urls.fill(nil, @item_audio_urls.size...opts.size)
  @item_audio_urls+=old_audio_urls
  @item_audio_sources.fill(nil, @item_audio_sources.size...opts.size)
  @item_audio_sources+=old_audio_sources
  @item_audio_autoplay_values.fill(nil, @item_audio_autoplay_values.size...opts.size)
  @item_audio_autoplay_values+=old_audio_autoplay
  @item_audio_completion_labels.fill(nil, @item_audio_completion_labels.size...opts.size)
  @item_audio_completion_labels+=old_audio_completion_labels
  audio_offset=opts.size
  old_audio_entries.each{|i, entry|@item_audio_entries[i+audio_offset]=entry}
end

def set_item_states(id, states)
  if states.is_a?(Hash)
    states.each do |status, value|
      set_item_state(id, status, value!=false)
    end
  else
    states.to_a.each do |status|
      set_item_state(id, status)
    end
  end
end

def set_item_state(id, status, value=true)
  return if id==nil || id<0
  return unless status.is_a?(ItemStatus)
  @item_states||=[]
  @item_states[id]||={}
  state=status.key
  if value
    @item_states[id][state]=status
    play_late_focus_state(id, state)
  else
    @item_states[id].delete(state)
  end
end

def set_item_status(id, sound, speech_prefix, braille_prefix)
  status=self.class.item_status(sound, speech_prefix, braille_prefix)
  set_item_state(id, status)
end

def clear_item_state(id, state=nil)
  return if id==nil || id<0 || @item_states==nil || @item_states[id]==nil
  if state==nil
    @item_states[id].clear
  else
    return unless state.is_a?(ItemStatus)
    @item_states[id].delete(state.key)
  end
end

def clear_item_status(id, sound, speech_prefix, braille_prefix)
  clear_item_state(id, self.class.item_status(sound, speech_prefix, braille_prefix))
end

def item_state?(id, state)
  return false if id==nil || id<0 || @item_states==nil || @item_states[id]==nil
  return false unless state.is_a?(ItemStatus)
  @item_states[id].key?(state.key)
end

def item_states_for(id)
  return {} if id==nil || id<0 || @item_states==nil || @item_states[id]==nil
  @item_states[id]
end

private

def normalize_item_keys(keys, size)
  unless keys.is_a?(Array) && keys.size==size && !keys.include?(nil) && keys.uniq.size==size
    raise ArgumentError, "keys must contain one unique, non-nil ID per option"
  end
  keys.map { |key| key.is_a?(String) ? key.dup.freeze : key }.freeze
end

def prepare_options(opts)
  options, grayed, hotkeys = [], [], {}
  @option_hotkeys = [] if @hk
  @auto_grayed = nil
  opts.each_with_index do |option, index|
    if option.nil?
      grayed[index] = true
      (@auto_grayed ||= {})[index] = true
    end
    label = prepare_option(option) do |key|
      @option_hotkeys[index] = key
      hotkeys[key] = index
    end
    options << label
  end
  [options, grayed, hotkeys]
end

def prepare_option(option)
  return "" if option.nil?
  if @hk
    text = text_utf8(option)
    marker = text.index("&")
    yield text[marker + 1].upcase.getbyte(0) if marker && marker < text.length - 1
  end
  return option unless option.is_a?(String)

  label = (text || text_utf8(option)).dup
  label.delete!("&") if marker
  label
end

def normalize_item_audio_source(source, data)
  if data!=nil
    raise ArgumentError, "source and data cannot be used together" if source!=nil
    raise ArgumentError, "audio data must be a String" unless data.is_a?(String)
    bytes=data.dup.b.freeze
    return nil if bytes.empty?
    return ItemAudioSource.new(:data, bytes, data)
  end
  return source if source.is_a?(ItemAudioSource)
  return nil if source==nil || (source.is_a?(String) && source.empty?)
  if source.is_a?(String)
    ItemAudioSource.new(:location, source.dup.freeze)
  elsif defined?(::Sound) && source.is_a?(::Sound)
    source.pause if source.respond_to?(:playing?) && source.playing?
    ItemAudioSource.new(:sound, source)
  elsif source.is_a?(Player)
    raise ArgumentError, "use a factory when supplying a Player"
  elsif source.respond_to?(:read)
    bytes=read_item_audio_io(source)
    return nil if bytes.empty?
    ItemAudioSource.new(:data, bytes.freeze, source)
  elsif source.respond_to?(:call)
    ItemAudioSource.new(:factory, source)
  else
    raise ArgumentError, "unsupported item audio source: #{source.class}"
  end
end

def read_item_audio_io(io)
  position=nil
  begin
    position=io.pos if io.respond_to?(:pos)
  rescue StandardError
  end
  begin
    io.read.to_s.b
  ensure
    if position!=nil
      begin
        io.pos=position
      rescue StandardError
      end
    end
  end
end

def create_item_audio_player(source)
  case source.kind
  when :location
    Player.new(source.value, label: @header, autoplay: false, quiet: true, stream: nil, lazy: true)
  when :data
    Player.new(nil, label: @header, autoplay: false, quiet: true, stream: source.value, lazy: true)
  when :sound
    Player.new(source.value, label: @header, autoplay: false, quiet: true, stream: nil, lazy: true, owns_sound: false)
  when :factory
    player=source.value.call
    raise TypeError, "item audio factory must return a Player" unless player.is_a?(Player)
    player.label=@header
    player
  end
end

public

# Assigns audio to an item.
# @param source [String, IO, Sound, #call, nil] a location, readable stream,
#   borrowed Sound or a factory returning a new Player
# @param data [String, nil] binary audio data, specified explicitly to avoid
#   confusing it with a String location
# @param autoplay [Boolean] whether focusing the item starts playback
# @param completion_label [String, nil] text spoken shortly before audio ends
# Readable sources are snapshotted without changing their position. A supplied
# Sound is borrowed; a Player returned by a factory is owned by the control.
def set_item_audio(id, source=nil, data: nil, autoplay: true, completion_label: nil)
  return if id==nil || id<0
  @item_audio_urls||=[]
  @item_audio_sources||=[]
  @item_audio_autoplay_values||=[]
  @item_audio_completion_labels||=[]
  @item_audio_entries||={}
  source=normalize_item_audio_source(source, data)
  if source==nil
    clear_item_audio(id)
    return
  end
  if @item_audio_sources[id]!=nil && @item_audio_sources[id]!=source
    close_item_audio(id)
  end
  @item_audio_sources[id]=source
  @item_audio_urls[id]=source.kind==:location ? source.value : nil
  @item_audio_autoplay_values[id]=autoplay!=false
  @item_audio_completion_labels[id]=completion_label==nil ? nil : text_utf8(completion_label)
  @item_audio_entries[id][:completion_label]=@item_audio_completion_labels[id] if @item_audio_entries[id]!=nil
end
alias set_item_audio_url set_item_audio

def clear_item_audio(id=nil)
  @item_audio_urls||=[]
  @item_audio_sources||=[]
  @item_audio_autoplay_values||=[]
  @item_audio_completion_labels||=[]
  @item_audio_entries||={}
  if id==nil
    @item_audio_entries.keys.each{|i|close_item_audio(i)}
    @item_audio_urls.clear
    @item_audio_sources.clear
    @item_audio_autoplay_values.clear
    @item_audio_completion_labels.clear
  else
    close_item_audio(id)
    @item_audio_urls[id]=nil
    @item_audio_sources[id]=nil
    @item_audio_autoplay_values[id]=nil
    @item_audio_completion_labels[id]=nil
  end
end

def item_audio_url(id=self.index)
  return "" if id==nil || id<0 || @item_audio_urls==nil
  @item_audio_urls[id].to_s
end

def item_audio_source(id=self.index)
  return nil if id==nil || id<0 || @item_audio_sources==nil || @item_audio_sources[id]==nil
  @item_audio_sources[id].value
end

def item_audio_sources
  (@item_audio_sources||[]).map{|source|source==nil ? nil : source.value}
end

def item_audio_source_descriptor(id=self.index)
  return nil if id==nil || id<0 || @item_audio_sources==nil
  @item_audio_sources[id]
end

def item_audio?(id=self.index)
  item_audio_source_descriptor(id)!=nil
end

def item_audio_autoplay?(id=self.index)
  return false unless item_audio?(id)
  return false if @item_audio_autoplay==false
  return true if @item_audio_autoplay_values==nil
  @item_audio_autoplay_values[id]!=false
end

def close_item_audio(id)
  return if @item_audio_entries==nil || @item_audio_entries[id]==nil
  entry=@item_audio_entries.delete(id)
  @@audio_entries.delete(entry.object_id)
  EltenAPI::MediaControls.release(entry) if defined?(EltenAPI::MediaControls)
  begin
    entry[:player].close if entry[:player]!=nil
  rescue Exception
  end
end

def item_audio_entry(id=self.index)
  source=item_audio_source_descriptor(id)
  return nil if source==nil
  @item_audio_completion_labels||=[]
  @item_audio_entries||={}
  entry=@item_audio_entries[id]
  if entry==nil || entry[:source]!=source
    close_item_audio(id) if entry!=nil
    entry={
      :source=>source,
      :player=>nil,
      :last_control_frame=>0,
      :completion_label=>@item_audio_completion_labels[id],
      :completion_announced=>false,
      :pan=>lpos
    }
    if defined?(EltenAPI::MediaControls)
      entry[:replay] = proc do
        current = self.index
        play_item_audio(current) if @item_audio_entries[current].equal?(entry)
      end
    end
    @item_audio_entries[id]=entry
  else
    entry[:completion_label]=@item_audio_completion_labels[id]
  end
  entry
end

def item_audio_player(id=self.index)
  entry=item_audio_entry(id)
  return nil if entry==nil
  if entry[:player]==nil || entry[:player].completed
    begin
      entry[:player].close if entry[:player]!=nil
    rescue Exception
    end
    entry[:player]=create_item_audio_player(entry[:source])
    entry[:completion_announced]=false
  end
  entry[:player]
rescue StandardError => e
  Log.error("List item audio player failed: #{e.class}: #{e.message} #{Array(e.backtrace).join("\n")}")
  alert(p_("EAPI_Common", "This file cannot be played."))
  nil
end

def mark_item_audio_active(id=self.index, playing_only: false)
  entry = @item_audio_entries[id]
  player = entry && entry[:player]
  return false unless player || (!playing_only && entry && self.class.replay_pending?(entry))
  if playing_only && player.paused?
    return false unless defined?(EltenAPI::MediaControls) && EltenAPI::MediaControls.current?(player)
  end
  entry[:last_control_frame] = @@audio_control_frame + 1
  entry[:pan] = lpos
  @@audio_entries[entry.object_id] = entry
  true
end

def pause_item_audio(id)
  entry=@item_audio_entries[id] if @item_audio_entries!=nil
  return if entry==nil || entry[:player]==nil
  entry[:player].pause if entry[:player].respond_to?(:pause) && !entry[:player].paused?
end

def pause_other_item_audio(id)
  return if @item_audio_entries==nil
  @item_audio_entries.keys.each do |i|
    pause_item_audio(i) if i!=id
  end
end

def close_other_item_audio(id)
  return if @item_audio_entries==nil
  @item_audio_entries.keys.dup.each do |i|
    close_item_audio(i) if i!=id
  end
end

def play_item_audio(id=self.index)
  return if id==nil || id<0 || hidden?(id) || !item_audio?(id)
  close_other_item_audio(id)
  player=item_audio_player(id)
  return if player==nil
  mark_item_audio_active(id)
  player.play if player.paused?
end

def toggle_item_audio(id=self.index)
  return false if id==nil || id<0 || hidden?(id) || !item_audio?(id)
  player=item_audio_player(id)
  return false if player==nil
  mark_item_audio_active(id)
  if player.paused?
    close_other_item_audio(id)
    player.play
  else
    player.pause if player.respond_to?(:pause)
  end
  true
end

def ordered_item_state_keys(id)
  item_states_for(id).keys
end

def remember_late_focus_states(pos)
  @late_state_focus_until=Time.now.to_f+0.75
  @late_state_focus_index=self.index
  @late_state_focus_pos=lpos
  @late_state_focus_known_states=item_states_for(self.index).keys
  @late_state_focus_played={}
end

def play_late_focus_state(id, state)
  return if @late_state_focus_until==nil || Time.now.to_f>@late_state_focus_until
  return if id!=@late_state_focus_index
  return if @late_state_focus_known_states.include?(state)
  return if @late_state_focus_played[state]
  status=item_states_for(id)[state]
  sound=status.sound if status!=nil
  play_sound(sound, volume: 100, pitch: 100, pan: @late_state_focus_pos) if sound!=nil
  @late_state_focus_played[state]=true
end

def play_item_states(id, pos=lpos)
  states=item_states_for(id)
  ordered_item_state_keys(id).each do |state|
    sound=states[state].sound if states[state]!=nil
    play_sound(sound, volume: 100, pitch: 100, pan: pos) if sound!=nil
  end
end

def option_plain_text(id=self.index, base=nil)
  text_utf8(base==nil ? @options[id] : base).delete("&")
end

def speech_value_prepend(prefix, value)
  return value if prefix==nil || prefix.to_s==""
  value.is_a?(SpeechSequence) ? SpeechSequence.new(prefix.to_s, value) : prefix.to_s+value.to_s
end

def speech_value_append(value, suffix)
  return value if suffix==nil || suffix.to_s==""
  value.is_a?(SpeechSequence) ? SpeechSequence.new(value, suffix.to_s) : value.to_s+suffix.to_s
end

def speech_value_gsub(value, pattern, replacement="")
  return value.gsub(pattern, replacement) if !value.is_a?(SpeechSequence)
  SpeechSequence.new(value.commands.map { |part| part.is_a?(String) ? part.gsub(pattern, replacement) : part })
end

def speak_item_option(id=self.index, base=nil, prefix="", include_selection=true, include_hotkey=true, play_states=true, pos=lpos)
  return if id==nil || id<0 || hidden?(id)
  play_item_states(id, pos) if play_states
  text=option_speech_text(id, base)
  if include_selection
    text=speech_value_append(text, "\r\n\r\n(#{text_utf8(p_("EAPI_Common", "Ticked"))})") if @selected[id] == true
    text=speech_value_append(text, "\r\n\r\n(#{text_utf8(p_("EAPI_Common", "Unticked"))})") if @selected[id] == false && @multi==true
  end
  if include_hotkey
    ss=false
    for k in @hotkeys.keys
      ss = k if @hotkeys[k] == id
    end
    text=speech_value_append(text, " ("+text_utf8([ss.to_i & 0xff].pack("C"))+")") if ss.is_a?(Integer)
  end
  text=speech_value_prepend(prefix, text)
  text=speech_value_gsub(text, /\[#{Regexp.escape(text_utf8(@tag))}\]/i, "") if @tag!=nil
  lspeak(text)
  play_item_audio(id) if item_audio_autoplay?(id)
end

def option_speech_text(id=self.index, base=nil)
  raw=base==nil ? @options[id] : base
  o=raw.is_a?(SpeechSequence) ? raw : text_utf8(raw).delete("&")
  states=item_states_for(id)
  prefixes=[]
  if Configuration.soundthemeactivation!=true
    ordered_item_state_keys(id).each do |state|
      prefix=states[state]==nil ? "" : states[state].speech_prefix.to_s.strip
      prefixes.push(prefix) if prefix!=""
    end
  end
  prefix=prefixes.join(" ").strip
  return o if prefix==""
  speech_value_prepend(prefix+" ", o)
end

def option_braille_text(id=self.index, base=nil)
  raw=base==nil ? @options[id] : base
  o=raw.is_a?(SpeechSequence) ? raw.braille_text : text_utf8(raw).delete("&")
  states=item_states_for(id)
  prefixes=[]
  ordered_item_state_keys(id).each do |state|
    prefix=states[state]==nil ? "" : states[state].braille_prefix.to_s.strip
    prefixes.push("[#{prefix}]") if prefix!=""
  end
  ([prefixes.join(" "), o].reject{|part|part==nil || part==""}).join(" ")
end

def value
  self.index
  end

def idle_update_frame?
  return false if @requested_select == true || @run == true
  keyboard_input_idle?
rescue Exception
  false
end

def idle_update
  $activecontrols.push(self) if $activecontrols.is_a?(Array)
  if $focus==true
    $focus=false
    focus
  end
  @selected_now=false
  mark_item_audio_active(self.index) if item_audio?(self.index)
  true
end

def toggle_existing_item_audio(id=self.index)
  return false if id==nil || id<0 || @item_audio_entries==nil
  entry=@item_audio_entries[id]
  return false if entry==nil
  if entry[:player]==nil || entry[:player].completed
    play_item_audio(id)
    return true
  end
  mark_item_audio_active(id)
  if entry[:player].paused?
    close_other_item_audio(id)
    entry[:player].play
  else
    entry[:player].pause if entry[:player].respond_to?(:pause)
  end
  true
end

def toggle_item_audio_stop(id=self.index)
  return false if id==nil || id<0 || hidden?(id) || !item_audio?(id)
  entry=@item_audio_entries[id] if @item_audio_entries!=nil
  if entry!=nil && entry[:player]!=nil && !entry[:player].completed
    close_item_audio(id) unless self.class.finish_item_audio(entry)
  else
    close_item_audio(id) if entry!=nil && entry[:player]!=nil
    play_item_audio(id)
  end
  true
end

def multiselection_limit_exceeded
  play_sound("border")
  alert(np_("EAPI_Form", "You can check only %{count} item", "You can check only %{count} items", @limit)%{:count=>@limit})
end

def select_multiselection_indices(indices)
  indices=indices.uniq.select{|i| i>=0 && i<@options.size && @selected[i]!=true}
  return :unchanged if indices.empty?
  if @limit>0 && @selected.count(true)+indices.size>@limit
    multiselection_limit_exceeded
    return :limit
  end
  trigger(:multiselection_beforechanged)
  indices.each do |i|
    @selected[i]=true
    trigger(:multiselection_selected, i)
  end
  trigger(:multiselection_changed)
  :changed
end

def require_multiselection_indices(indices)
  @required_multiselection_indices=indices.uniq.select { |index| index>=0 && index<@options.size }
  select_multiselection_indices(@required_multiselection_indices)
end

def deselect_multiselection_indices(indices)
  indices=indices.uniq.select{|i| i>=0 && i<@options.size && @selected[i]==true && !@required_multiselection_indices.to_a.include?(i)}
  return :unchanged if indices.empty?
  trigger(:multiselection_beforechanged)
  indices.each do |i|
    @selected[i]=false
    trigger(:multiselection_unselected, i)
  end
  trigger(:multiselection_changed)
  :changed
end

def select_all_multiselection_items
  indices=(0...@options.size).reject{|i| hidden?(i)}
  result=select_multiselection_indices(indices)
  if result==:changed
    play_sound("listbox_statechecked")
    alert(p_("EAPI_Form", "Checked"), false)
  end
end

def deselect_all_multiselection_items
  result=deselect_multiselection_indices(0...@options.size)
  if result==:changed
    play_sound("listbox_stateunchecked")
    alert(p_("EAPI_Form", "Unchecked"), false)
  end
end

def multiselection_range_target(action)
  visible=(0...@options.size).reject{|i| hidden?(i)}
  return nil if visible.empty?
  return visible.first if action==:list_select_start
  return visible.last if action==:list_select_end
  position=visible.index(self.index)
  return nil if position==nil
  offset={
    list_select_previous: -1,
    list_select_next: 1,
    list_select_page_up: -15,
    list_select_page_down: 15
  }[action]
  return nil if offset==nil
  visible[[[position+offset, 0].max, visible.size-1].min]
end

def select_multiselection_range(action)
  target=multiselection_range_target(action)
  return false if target==nil
  from, to=[self.index, target].minmax
  indices=(from..to).reject{|i| hidden?(i)}
  return false if select_multiselection_indices(indices)==:limit
  @run=true
  self.index=target
  true
end

def context(menu, submenu=true)
  if @multi && !@options.empty?
    menu.option(p_("EAPI_Form", "Select all"), nil, EltenAPI::KeyboardScheme.action(:select_all)) {
      select_all_multiselection_items
    }
    menu.option(p_("EAPI_Form", "Deselect all"), nil, EltenAPI::KeyboardScheme.action(:deselect_all)) {
      deselect_all_multiselection_items
    }
  end
  super(menu, submenu)
end

def hascontext
  (@multi && !@options.empty?) || super
end

            # Update the listbox
    def update
return idle_update if idle_update_frame?
super
@selected_now=false
mark_item_audio_active(self.index) if item_audio?(self.index)
position_action = keyboard_action_pressed?(:list_position, :list_count)
speak(visible_position(@index).to_s) if position_action == :list_position
speak(visible_count.to_s) if position_action == :list_count
    oldindex = self.index
      options = @options
if options.empty? && @empty_label!=nil && (key_pressed?(:key_up) || key_pressed?(:key_down))
  speech_stop
  lspeak(@empty_label)
  play_sound("border", volume: 100, pitch: 100, pan: 50) if @silent == false
  trigger(:border, self.index)
  @run=false
  return
end
multiselection_range_action=keyboard_action_pressed?(:list_select_start, :list_select_end, :list_select_previous, :list_select_next, :list_select_page_up, :list_select_page_down) if @multi
select_multiselection_range(multiselection_range_action) if multiselection_range_action!=nil
  boundary_action = keyboard_action_pressed?(:list_start, :list_end)
if boundary_action == :list_start && !options.empty?
  @run = true
  self.index = 0
  self.index += 1 while hidden?(self.index) == true
elsif boundary_action == :list_end && !options.empty?
  @run = true
  self.index = options.size - 1
  self.index -= 1 while hidden?(self.index) == true
elsif ((@lr and key_pressed?(:key_left)) or (!@lr and key_pressed?(:key_up)) or (@anydir and (key_pressed?(:key_left) or key_pressed?(:key_up)))) and !raw_key_held?(:key_shift) and !raw_key_held?(:key_insert) and !navigation_modifier_held?
  @run = true
  self.index -= 1
        while hidden?(self.index) == true && self.index>=0
    self.index -= 1
  end
    if self.index < 0
    oldindex = -1 if @border == false
    if @border==false
      self.index=@options.size-1
      while hidden?(self.index) == true
      self.index -= 1
    end
      else
    self.index = 0
    while hidden?(self.index) == true
      self.index += 1
    end
    end
  end
  elsif ((@lr and key_pressed?(:key_right)) or (!@lr and key_pressed?(:key_down)) or (@anydir and (key_pressed?(:key_right) or key_pressed?(:key_down)))) and !raw_key_held?(:key_shift) and !raw_key_held?(:key_insert) and !navigation_modifier_held?
@run = true
    self.index += 1
    while hidden?(self.index) == true
    self.index += 1
  end
  if self.index >= options.size
    if @border==false
    oldindex = -1
    self.index = 0
    while hidden?(self.index) == true
      self.index += 1
      end
    else
    self.index = options.size - 1
    while hidden?(self.index) == true
      self.index -= 1
      end
  end
end
end
if key_held?(0x2D) and key_pressed?(:key_up)
  play_item_states(@index)
  lspeak(option_speech_text(@index))
end
  if !@multi && raw_key_held?(:key_shift) and (key_pressed?(:key_up) or key_pressed?(:key_down)) and @tagged
    tgs=tags
  ind=(tgs.index(@tag)||-1)+1
        if key_pressed?(:key_up)
      ind-=1
    elsif key_pressed?(:key_down)
      ind+=1
    end
            ind=ind%(tgs.size+1)
              if ind==0
    self.tag=nil
    speak(p_("EAPI_Form", "All tags"))
  else
    self.tag=tgs[ind-1]
        self.index+=1 while hidden?(self.index) and self.index<options.size-1
    self.index-=1 while hidden?(self.index) and self.index>0
    tag=text_utf8(@tag)
    o=text_utf8(options[self.index]).gsub(/\[#{Regexp.escape(tag)}\]/i, "")
    speak(tag+": "+o)
    end
  end
  if multiselection_range_action==nil && key_pressed?(:key_page_up) == true and @lr==false && !modifier_held?(:command)
    if self.index > 14
            for i in 1..15
              self.index-=1
              while hidden?(self.index) == true and self.index>15-i
    self.index -= 1
  end
              end
          else
            self.index = 0
            end
            @run = true
        while hidden?(self.index) == true
    self.index += 1
  end
    end
        if multiselection_range_action==nil && key_pressed?(:key_page_down) == true and @lr==false && !modifier_held?(:command)
       if self.index < (options.size - 15)
            for i in 1..15
              self.index+=1
                  while hidden?(self.index) == true and self.index<@options.size-i
    self.index += 1
  end
              end
          else
            self.index = options.size-1
            end
            @run = true
  while hidden?(self.index) == true and self.index<@options.size
    self.index += 1
  end
        end
        suc = false
        k=getkeychar
                                  if k != "" and k != " "
                                            k=@lastkey+k if @lastkey!=nil and @lastkeytime>Time.now.to_f-0.25 and k!=@lastkey and @lr==false
          @lastkeytime=Time.now.to_f
          @lastkey=k
          i=text_utf8(k).upcase.getbyte(0)
          if @hotkeys[i]==nil and @hotkeys.size<=@options.size/2
                  @run = true
                  j=self.index
                  l=k.chrsize==1?1:0
                  m=false
adr=1
kup=text_utf8(k).upcase
adr=-1 if key_held?(0x10) && kup!=kup.downcase
                  j+=adr*l
loop do
                                        if j>=options.size||j<=-1
                      if !m
                        j=(key_held?(0x10))?(options.size-1):(0)
                        m=true
                      else
                        break
                        end
                        end
          if options[j]!=nil && !hidden?(j) && option_plain_text(j)[0...kup.length].upcase==kup
                    self.index = j
                    break
  end
                    j+=adr
  break if j==self.index
        end
          elsif @hotkeys[i]!=nil and !hidden?(@hotkeys[i])
      @index = @hotkeys[i]
      @selected_now = true
      end
      end
        if @requested_select
      @selected_now = true
      @requested_select = false
    end
        if @selected_now || key_pressed?(:key_enter)
      play_sound("listbox_select") if @silent == false
      trigger(:select, self.index)
    end
    if collapsed?
      trigger(:collapse, self.index)
    end
    if expanded?
      trigger(:expand, self.index)
      trigger(:selectexpand, self.index)
      end
    self.index = 0 if self.index >= options.size
  if self.index == -1
        while hidden?(self.index) == true
    self.index += 1
  end
  end
if self.index >= @options.size
      while hidden?(self.index) == true
    self.index -= 1
    end
  end
  if @run == true
  speech_stop
  speak_item_option(self.index) if @autosayoption!=false
  play_sound("listbox_statechecked", volume: 100, pitch: 100, pan: self.index.to_f/(options.size-1).to_f*100.0) if @selected[self.index] == true
  focus(nil, nil, @header, false)
end
k=k.to_s if k.is_a?(Integer)
    if oldindex != self.index
  self.index = 0 if options.size == 1 or options[self.index] == nil
    play_sound("listbox_focus", volume: 100, pitch: 100, pan: self.index.to_f/(options.size-1).to_f*100.0) if @silent == false
  trigger(:move, self.index)
@run = false
elsif oldindex == self.index and @run == true and (k.chrsize<=1 or (@options[self.index]!=nil and option_plain_text(self.index)[0...k.length].upcase!=text_utf8(k).upcase))
    play_sound("border", volume: 100, pitch: 100, pan: self.index.to_f/(options.size-1).to_f*100.0) if @silent == false
    trigger(:border, self.index)
    @run = false
  end
  if key_first_pressed?(:key_space) && @multi != true && item_audio?(self.index)
    if raw_key_held?(:key_shift)
      toggle_existing_item_audio(self.index)
    elsif @item_audio_space_mode==:stop
      toggle_item_audio_stop(self.index)
    else
      toggle_item_audio(self.index)
    end
  elsif key_pressed?(:key_space) and @multi == true and @index>=0 and @index<@options.size
    if @selected[@index] == false
      if select_multiselection_indices([@index])!=:limit
      play_sound("listbox_statechecked", volume: 100, pitch: 100, pan: self.index.to_f/(options.size-1).to_f*100.0)
      alert(p_("EAPI_Form", "Checked") ,false)
      end
    else
      if deselect_multiselection_indices([@index])==:changed
        play_sound("listbox_stateunchecked", volume: 100, pitch: 100, pan: self.index.to_f/(options.size-1).to_f*100.0)
        alert(p_("EAPI_Form", "Unchecked"), false)
      else
        play_sound("border")
      end
      end
    end
  end


  def say_option
    speak_item_option(self.index) if @options[self.index]!=nil
  end
  alias sayoption say_option

  def lpos
            pos=50
    pos=self.index.to_f/(self.options.size-1).to_f*100.0 if self.options.size>1
    return pos
    end
  def lspeak(text)
        speak(text, pan: lpos)
    end
def foplay(voice)
  play_sound(voice, volume: 100, pitch: 100, pan: lpos)
  end

def focus(index=nil, count=nil, header=@header, spk=true, announce_header: true)
  mark_item_audio_active(self.index) if item_audio?(self.index)
  pos=50
    pos=index.to_f/(count-1).to_f*100.0 if index!=nil and count!=nil && count!=0
  if spk && announce_header && Configuration.controlspresentation!=:voice_only
    if @multi==false
  play_sound("listbox_marker", volume: 100, pitch: 100, pan: pos)  if @silent == false
else
  play_sound("listbox_multimarker", volume: 100, pitch: 100, pan: pos)
end
end
              while hidden?(self.index) == true
                            self.index += 1
            end
            if self.index > @options.size - 1
              while hidden?(self.index) == true
              self.index -= 1
              end
              end
            options=@options
            sp=""
            braille_text=""
            remember_late_focus_states(pos) if spk
            if announce_header && @header!=nil && @header!=""
            sp = text_utf8(header || @header)
            sp+=" (#{text_utf8(p_("EAPI_Form", "Multi-select list"))})" if @multi==true and Configuration.controlspresentation!=:sound_only
                            sp+=": " if !" .:?!,".include?(sp[-1..-1] || "")
              sp+=" " if sp[-1..-1]!=" "
              end
            if options.size>0
              if !hidden?(self.index) && self.index>=0
                o=option_speech_text(self.index)
                b=option_braille_text(self.index)
                o=speech_value_append(o, "\r\n\r\n(#{text_utf8(p_("EAPI_Common", "Checked"))})") if @selected[self.index] == true
                o=speech_value_append(o, "\r\n\r\n(#{text_utf8(p_("EAPI_Common", "Unchecked"))})") if @selected[self.index] == false && @multi==true
                b += "\r\n\r\n(#{text_utf8(p_("EAPI_Common", "Checked"))})" if @selected[self.index] == true
                b += "\r\n\r\n(#{text_utf8(p_("EAPI_Common", "Unchecked"))})" if @selected[self.index] == false && @multi==true
                ss = false
                for k in @hotkeys.keys
                  ss = k if @hotkeys[k] == self.index
                end
                o=speech_value_append(o, " ("+text_utf8([ss.to_i & 0xff].pack("C"))+")") if ss.is_a?(Integer)
                b += " ("+text_utf8([ss.to_i & 0xff].pack("C"))+")" if ss.is_a?(Integer)
                braille_text=sp+b
                if spk
                  speak_item_option(self.index, nil, sp, true, true, true, lpos)
                  sp=""
                else
                  sp += o.to_s
                end
              end
end
sp += text_utf8(@empty_label==nil ? p_("EAPI_Form", "Empty list") : @empty_label) if @options.size==0
braille_text=sp if braille_text==""
lspeak(sp) if spk && sp!=""
NVDA.braille(braille_text) if defined?(NVDA) && NVDA.check
end

# Hides a specified item
#
# @param id [Numeric] the id of an item to hide
    def disable_item(id)
  @auto_grayed&.delete(id < 0 ? @grayed.size + id : id)
  @grayed[id] = true
  options = @options
  while hidden?(self.index) == true
    self.index += 1
  end
  if self.index >= options.size
    oldindex = -1 if @border == false
    self.index = options.size - 1
    while hidden?(self.index) == true
      self.index -= 1
      end
self.index = 0 if @border == false
  end
end
def enable_item(id)
  @auto_grayed&.delete(id < 0 ? @grayed.size + id : id)
  @grayed[id]=false
end
def visible_count
  (0...@options.size).count { |id| !hidden?(id) }
end
def visible_position(id)
  (0..id).count { |visible_id| !hidden?(visible_id) }
end
def hidden?(id)
  return false if id<0 || id>=@options.size
  r=@grayed[id]==true
  r=true if @tag!=nil and !option_plain_text(id).downcase.include?("["+@tag_downcase+"]")
  return r
end
def tags
  tgs=[]
        @options.each {|t|
tgs+=text_utf8(t).scan(/\[([^[\[\]]]+)\]/).map{|x| x[0].downcase}
  }
 tgs.delete(nil)
  return tgs.uniq
end
def tag=(t)
  @tag=t
  if t==nil
    @tag_downcase=t
  else
    @tag_downcase=t.downcase
    end
  end
def tag
  @tag
  end
  def multiselections
  ar=[]
  for i in 0...@options.size
    ar.push(i) if @selected[i]
    end
  return ar
  end
def selected?
  return ((@selected_now == true || key_pressed?(:key_enter)) && @options.size>0 && self.index>=0 && !hidden?(self.index))
end
def expanded?
  return !key_held?(0x10) && ((@lr && key_pressed?(:key_down)) || (!@lr && key_pressed?(:key_right)))
end
def collapsed?
  return !key_held?(0x10) && ((@lr && key_pressed?(:key_up)) || (!@lr && key_pressed?(:key_left)))
end
private
def wait_item_available?(id)
  id>=0 && id<@options.size && !hidden?(id)
end
def wait_item_at(id)
  @options[id]
end
public
def key_processed(k)
  if (@lr==false and (k==:up || k==:down))
    return true
  elsif (@lr==true and (k==:left || k==:right))
    return true
  elsif k.to_s.length==1
    return true
  elsif k==:home || k==:end || k==:pageup || k==:pagedown
    return true
  elsif item_audio?(self.index) && k==:space
    return true
  elsif @multi==true and k==:space
    return true
  else
    return false
    end
  end
  def tips
    tps=[]
        if @multi
      tps.push(p_("EAPI_Form", "Press Space to select or deselect items"))
      end
    if @tagged
      tps.push(p_("EAPI_Form", "Press Shift+Up/Down Arrow to filter content by tags"))
      end
    tps.push(p_("EAPI_Form", "Press Ctrl+Up Arrow to hear the item number").sub(/CTRL/i, main_modifier_name))
    tps.push(p_("EAPI_Form", "Press Ctrl+Down Arrow to hear the number of items").sub(/CTRL/i, main_modifier_name))
    return tps
    end
end

# A button class

  end
end
