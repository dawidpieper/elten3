# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

module EltenAPI
  module Controls
    private
  class EditBox < FormField
    BRAILLE_CONTEXT_CHARS = 25_000
    READ_TEXT_BREAK_PATTERN = /\n|[!?\.,] /.freeze
    @@customactions=[]
    @@lastedits=[]
    attr_accessor :index
        attr_accessor :flags
    attr_reader :origtext
    attr_accessor :silent
    attr_accessor :audiotext
    attr_accessor :check
    attr_accessor :max_length
    attr_accessor :header
    attr_accessor :audiostream
    attr_accessor :detect_text_links
    attr_reader :permitted_characters, :denied_characters
        def initialize(header="", type: 0, text: "", quiet: true, init: false, silent: false, max_length: -1, detect_text_links: true)
      if type.is_a?(String)
        Log.warning("Text flags are no longer supported: "+Kernel.caller.join(" "))
        end
            @header=header
@flags=0
@flags=type if type.is_a?(Integer)
@silent=silent
@max_length=max_length
@detect_text_links=detect_text_links
      @index=@check=0
        set_text(text)
                @origtext=text
      @sounds=[]
@redo=[]
@undo=[]
@formats=[]
remember_last_edit(self) if (@flags&Flags::MultiLine)>0 && (@flags&Flags::ReadOnly)==0
@permitted_characters=[]
@denied_characters=[]
focus if quiet==false
end
    def remember_last_edit(edit)
      @@lastedits.push(edit)
      @@lastedits.delete_at(0) while @@lastedits.size>20
    end
    private :remember_last_edit
    def idle_update_frame?
      return false unless keyboard_input_idle?
      return false if (@flags & Flags::ReadOnly).zero? && EltenWindow.respond_to?(:character_input_pending?) && EltenWindow.character_input_pending?
      return false if @audioplayer!=nil || (@audiotext!=nil && @audiotext!="") || @audiostream!=nil
      true
    rescue Exception
      false
    end
    def update
super
focus if @audioplayer==nil and @audiotext!="" and @audiotext!=nil
if @selected==true
play_sound("editbox_textselected")
@selected=false
end
if idle_update_frame?
  esay
  return
end
      oldindex=@index
      oldcheck=@check
      oldtext=@text.dup
      if @audioplayer!=nil and key_pressed?(:key_escape)
          blur
      elsif @audioplayer!=nil && key_first_pressed?(0x20)
        if @audioplayer.paused?
          Programs.emit_event(:player_play)
          dialog_mute
          @audioplayer.play
          @audioplayed=true
        else
          @audioplayer.pause
        end
        return
      elsif @audioplayer && @audioplayed == false
        autoplay = Configuration.autoplay == :always || (Configuration.autoplay == :without_transcription && (@flags & Flags::Transcripted).zero?)
        if autoplay && !speech_output.speech_wait_status
          Programs.emit_event(:player_play)
          dialog_mute
          @audioplayer.play
          @audioplayed = true
        end
      end
      if @audioplayer!=nil && !@audioplayer.paused? && @audioplayer.completed == false
          @audioplayer.update
          return
                  end
navupdate
      editupdate
      ctrlupdate
      if oldindex!=@index or oldcheck!=@check or oldtext!=@text
          nvda_braille_text if defined?(NVDA) && NVDA.check
        end
            esay
        end
def editupdate
  return readupdate if (@flags&Flags::ReadOnly)!=0
      if (c=getkeychar)!="" and (c.to_i.to_s==c or (@flags&Flags::Numbers)==0) and (@flags&Flags::ReadOnly)==0
                speech_stop if Configuration.typingecho!=:characters and !(speech_output_nvda? and defined?(NVDA) && NVDA.check)
        einsert(c)
                               if ((wordendings=" ,./;'\\\[\]-=<>?:\"|\{\}_+`!@\#$%^&*()_+").include?(c)) and ((Configuration.typingecho == :words or Configuration.typingecho == :characters_and_words))
                 s=text_range_exclusive((@index>50?@index-50:0), @index)
                                  w=(s[(0 ... s.length).find_all { |i| wordendings.include?(s[i..i]) or s[i..i]=="\n"}.sort[-2]||0..(s.length-1)])
if (w=~/([a-zA-Z0-9ąćęłńóśźżĄĆĘŁŃÓŚŹŻ]+)/)!=nil
  espeech(w)
  play_sound("editbox_space") if c==" "
else
  espeech(c) if @interface_typingecho!=1
  end
elsif Configuration.typingecho==:characters or Configuration.typingecho==:characters_and_words
         espeech(c)
      end
    elsif c!=""
            play_sound("border") if c!=" "
      end
    if key_pressed?(:key_enter)
      speech_stop
      submit = keyboard_action_pressed?(:submit)
          if (@flags&Flags::MultiLine)>0 and submit==nil and (@flags&Flags::ReadOnly)==0
      einsert("\n")
      play_sound("editbox_endofline")
    elsif ((@flags&Flags::MultiLine)==0 or submit!=nil) and (@flags&Flags::ReadOnly)==0
      play_sound("listbox_select")
      trigger(:select, @index)
            end
          end
          delete_action = keyboard_action_pressed?(:delete_next_word, :delete_line_end)
          if raw_key_pressed?(:key_delete) and (@index<text_len or @check<text_len) and (@flags&Flags::ReadOnly)==0
            play_sound("editbox_delete")
            selection=selected_range
            c=selection || deletion_range(delete_action)
            c=selected_or_current_range if c==nil && delete_action==nil
            if c!=nil
              deleted_text=text_range(c[0],c[1])
              edelete(c[0],c[1])
              if delete_action!=nil && selection==nil
                espeech(deleted_text)
              else
                espeech(text_char(@index))
              end
            end
          end
          delete_action = keyboard_action_pressed?(:delete_previous_word, :delete_line_start)
          if raw_key_pressed?(:backspace) and (@index>0 or @check>0) and (@flags&Flags::ReadOnly)==0
            play_sound("editbox_delete")
            selection=selected_range
            c=selection || deletion_range(delete_action)
            if c==nil && delete_action==nil
              oind=ind=@index-1
              ind=char_borders(ind)[0]
              c=[ind,oind]
            end
            if c!=nil
              deleted_text=text_range(c[0],c[1])
              if delete_action!=nil && selection==nil
                espeech(deleted_text)
              else
                espeech(deleted_text.split("")[0])
              end
              edelete(c[0],c[1])
            end
                                                end
                    end
def readupdate
            if key_pressed?(:key_enter)
url=nil
@elements.each {|e| url=e.param[1] if (e.from<=@index and e.to>=@index) and (e.type==Element::Link || e.type==Element::Frame)}
if url == nil && !@elements.empty?
  beginning, ending = line_bounds
  @elements.each do |element|
    if (element.type == Element::Link || element.type == Element::Frame) && element.from >= beginning && element.to <= ending
      url = element.param[1]
    end
  end
end
              if url!=nil
                speak(p_("EAPI_Form", "Opening a link..."))
        loop_update
        process_url(url)
        loop_update
        end
      end
      if raw_key_held?(:key_shift) && modifier_held?(:main_modifier)
        if key_pressed?(67)
          copy
        elsif key_pressed?(88)
          cut
        elsif key_pressed?(86)
          paste
          end
        end
              e=nil
      if key_pressed?(72)
      e=find_element(Element::Header,nil,raw_key_held?(:key_shift),@index)
    elsif (0x31..0x36).any? { |key| key_pressed?(key) }
      k=1
      (1..6).each {|i| k=i if key_pressed?(0x30+i)}
        e=find_element(Element::Header,k,raw_key_held?(:key_shift),@index)
      elsif key_pressed?(75)
        e=find_element([Element::Link,Element::Frame],nil,raw_key_held?(:key_shift),@index)
        elsif key_pressed?(73)
        e=find_element(Element::ListItem,nil,raw_key_held?(:key_shift),@index)
        end
  if e!=nil
    @index=@check=e.from
    espeech(text_range(e.from,e.to))
    EltenWindow.take_character(true) if defined?(EltenWindow) && EltenWindow.respond_to?(:take_character)
    elsif (character=getkeychar)!=""
    play_sound("border") unless audio? && character==" "
    end
  end
          def navupdate
            @vindex=raw_key_held?(:key_shift)?@check:@index
            prvindex=@vindex
            last=@vindex
            @ch=false
            macos_character_movement=false
            directional_selection_collapse=false
            navigation_action=keyboard_action_pressed?(:text_start, :text_end, :text_line_start, :text_line_end, :text_previous_word, :text_next_word, :text_previous_paragraph, :text_next_paragraph)
          if navigation_action==:text_start
            @vindex=0
            announce_navigation_position
          elsif navigation_action==:text_end
            @vindex=text_len
            announce_navigation_position
          elsif navigation_action==:text_line_start
            @vindex=line_beginning
            announce_navigation_character
          elsif navigation_action==:text_line_end
            @vindex=line_ending
            announce_navigation_character(true)
          elsif navigation_action==:text_previous_word
            move_word(:previous)
          elsif navigation_action==:text_next_word
            move_word(:next)
          elsif navigation_action==:text_previous_paragraph
            @vindex=previous_paragraph_index(@vindex)
            announce_navigation_position
          elsif navigation_action==:text_next_paragraph
            @vindex=next_paragraph_index(@vindex)
            announce_navigation_position
          elsif key_pressed?(:key_right) && !navigation_modifier_held? && !raw_key_held?(:key_shift) && @index!=@check
            @vindex=selection_bounds[1]
            @ch=true
            directional_selection_collapse=true
            announce_navigation_character(true)
          elsif key_pressed?(:key_left) && !navigation_modifier_held? && !raw_key_held?(:key_shift) && @index!=@check
            @vindex=selection_bounds[0]
            @ch=true
            directional_selection_collapse=true
            announce_navigation_character
          elsif EltenAPI::KeyboardScheme.macos_character_navigation? && key_pressed?(:key_right) && !navigation_modifier_held?
            macos_character_movement=true
            move_character_macos(:right)
          elsif EltenAPI::KeyboardScheme.macos_character_navigation? && key_pressed?(:key_left) && !navigation_modifier_held?
            macos_character_movement=true
            move_character_macos(:left)
          elsif key_pressed?(:key_right) && !navigation_modifier_held?
                                  @vindex=char_borders(@vindex)[1]
          if @vindex>=text_len
            if Configuration.soundthemeactivation == true
            play_sound("border")
          else
espeech(p_("EAPI_Form", "End of line"))
            end
                                      elsif @vindex==text_len-1
                    @vindex=text_len
                    if Configuration.soundthemeactivation == true
                    play_sound("editbox_endofline")
                  else
                    espeech(p_("EAPI_Form", "End of line"))
                    end
                  else
                              ind=char_borders(@vindex)[1]+1
        oi=ind
        e=char_borders(ind)[1]
                        espeech(text_range(oi,e))
                @vindex=oi
                              end
                                              elsif key_pressed?(:key_left) && !navigation_modifier_held?
        if @vindex<=0
          if Configuration.soundthemeactivation == true
          play_sound("border")
        else
          if text_len>0
          c=char_borders(0)
          espeech(text_range(c[0],c[1]))
            else
            espeech(p_("EAPI_Form", "End of line"))
            end
          end
                  else
                    ind=@vindex-1
                  ind=char_borders(ind)[0]
                                            espeech(text_range(ind,@vindex-1))
                @vindex=ind
              end
            elsif key_pressed?(:key_up) and !raw_key_held?(:key_insert) && !navigation_modifier_held?
              if !raw_key_held?(:key_shift) && @index!=@check
                @vindex=selection_bounds[0]
                @ch=true
                directional_selection_collapse=true
                announce_navigation_position
              else
              b, e = line_bounds
                            if b==0
                play_sound("border")
                espeech(e>0?(spoken_line(0,e-1)):"")
              else
                                l=@vindex-b
                bm, em = line_bounds(b-1)
                l=em-bm if em-bm<l
                l=0 if e-b<=1
                l=line_ending(bm-1)-bm-1 if raw_key_held?(:key_shift)
                                @vindex=bm+l
                espeech(em>0?(spoken_line(bm,em-1)):"")
                end
              end
            elsif key_pressed?(:key_down) and !raw_key_held?(:key_insert) && !navigation_modifier_held?
              if !raw_key_held?(:key_shift) && @index!=@check
                @vindex=selection_bounds[1]
                @ch=true
                directional_selection_collapse=true
                announce_navigation_position
              else
              b, e = line_bounds
              if e==text_len
                play_sound("border")
                espeech(spoken_line(b,e-1))
              else
                l=@vindex-b
                bp, ep = line_bounds(e+1)
                l=ep-bp if ep-bp<l
                l=0 if e-b<=1
                l=line_ending(@vindex+1)-bp if raw_key_held?(:key_shift)
                                @vindex=bp+l
                espeech(spoken_line(bp,ep-1))
                end
              end
        end
            if key_pressed?(:key_page_up) && !modifier_held?(:command)
              page_delta = -15
            elsif key_pressed?(:key_page_down) && !modifier_held?(:command)
              page_delta = 15
            end
            if page_delta
              beginning, ending = line_bounds
              if (page_delta < 0 && beginning == 0) || (page_delta > 0 && ending == text_len)
                play_sound("border")
              else
                @vindex, beginning, ending = page_line_target(page_delta, beginning, ending)
              end
              espeech(spoken_line(beginning, ending-1))
            end
              lastcheck=get_check(true)
              previous_selection=selection_bounds
              checked=false
                    select_all_action=keyboard_action_pressed?(:select_all)
                    if raw_key_held?(:key_shift)==false and select_all_action==nil and (@index!=@vindex or @ch!=false)
                      checked=true if @check!=@index
                      @check=@index=@vindex
                    elsif (raw_key_held?(:key_shift)==true and @check!=@vindex) or select_all_action!=nil
                      checked=true
            if select_all_action!=nil
                        @index=0
            @check=text_len
          else
            @check=@vindex
          end
        end
        if macos_character_movement
          announce_macos_selection_change(previous_selection, selection_bounds) if raw_key_held?(:key_shift)
        elsif !directional_selection_collapse && (lastcheck!="" || checked) && lastcheck!=get_check
                                    if @index!=@check
                                      chk=get_check
                                      if chk.include?(lastcheck)
                                        play_sound("editbox_textselected")
                                      if chk[0...lastcheck.length]==lastcheck
                                        chk[0...lastcheck.length]=""
                                      elsif chk[-1*lastcheck.length..-1]==lastcheck
                                        chk[-1*lastcheck.length..-1]=""
                                      end
                                    elsif lastcheck.include?(chk)
                                      play_sound("editbox_textunselected")
                                      if lastcheck[0...chk.length]==chk
                                        chk=lastcheck[chk.length..-1]
                                      elsif lastcheck[-1*chk.length..-1]==chk
                                        chk=lastcheck[0...-chk.length]
                                      end
                                    else
                                      play_sound("editbox_textselected")
                                      end
                                      @tosay=chk
                                    end
          end
          if last!=@vindex
          for e in @elements
            if last<e.from || last>e.to
              if @vindex>=e.from && @vindex<=e.to
                d=e.description
                @tosay=d+": "+@tosay
                end
              end
            end
          end
            esay
          end
          def ctrlupdate

  read_text(@index) if @index<text_len and (((key_held?(0x2d) and key_pressed?(:key_down)))) and (@audiotext==nil or @index>0)
  espeech(spoken_line(*line_bounds)) if key_held?(0x2d) and key_pressed?(:key_up)
  esay
end
def clear_sounds
  @sounds.clear
end
def add_sound(snd, volume: 100, pitch: 100)
  @sounds.push([snd, volume, pitch])
end
def remove_sound(snd)
  @sounds.delete_if { |sound, _, _| sound == snd }
end
def select_all
  return if text_len==0
  @index=0
            @check=text_len
            @selected=true
            end
def setformatting(type, params=nil)
  range=selected_range
                              if range!=nil
                                from,to=range
                                s=false
                                for e in @elements
                                  next if e.type!=type
                                  s=true if e.from>=from && e.from<=to
                                  s=true if e.to>=from && e.to<=to
                                  s=true if e.from<from && e.to>to
                                end
                                if s==true
                                  del=[]
                                  ins=[]
                                  for e in @elements
                                    next if e.type!=type
                                    if e.from>=from && e.to<=to
                                      del.push(e)
                                    elsif e.from<from && e.to>from
                                      if e.to<to
                                        e.to=from-1
                                      else
                                        el=Element.new(to+1, e.to, type)
                                        del.push(e)
                                        ins.push(el)
                                                                                e.to=from-1
                                        end
                                        elsif e.from<to && e.to>to
                                      if e.from>from
                                        e.from=to+1
                                      else
                                        el=Element.new(e.from, from-1, type)
                                        ins.push(el)
                                                                                                                        e.from=to+1
                                      end
                                    end
                                  end
                                  del.each{|e| @elements.delete(e)}
                                  ins.each{|el| @elements.push(el)}
                                  play_sound("editbox_delete")
                                  else
                                    el=Element.new(from, to, type)
                                    @elements.push(el)
                                    play_sound("editbox_bigletter")
                                  end
                                                                  else
  if @formats.include?(type)
    @formats.delete(type)
    play_sound("editbox_delete")
  else
    @formats.push(type)
    espeech(Element.description(type))
  end
  end
  end
def context(menu, submenu=false)
  c=Proc.new {|menu|
  if (@flags&Flags::Formattable)>0
    menu.submenu(p_("EAPI_Form", "Format")) {|m|
    m.option(p_("EAPI_Form", "Bold"), nil, "b") {
    if requires_premiumpackage("scribe")
    setformatting(Element::Bold)
    end
    }
    m.option(p_("EAPI_Form", "Italic"), nil, "i") {
    if requires_premiumpackage("scribe")
    setformatting(Element::Italic)
    end
    }
    m.option(p_("EAPI_Form", "Underline"), nil, "u") {
    if requires_premiumpackage("scribe")
    setformatting(Element::Underline)
    end
    }
    m.submenu(p_("EAPI_Form", "Heading")) {|n|
        for i in 1..6
      n.option(p_("EAPI_Form", "Heading level %{level}")%{:level=>i}, i, i.to_s) {|level|
      if requires_premiumpackage("scribe")
      a, b = line_bounds(@vindex, true)
      del=[]
      s=false
      for e in @elements
        if e.type==Element::Header && ((e.from>=a && e.from<=b) || (e.to>=a && e.to<=b))
          s=true if e.param==level
          del.push(e)
          end
      end
      del.each{|e| @elements.delete(e)}
      if s==false
      el=Element.new(a, b, Element::Header, level)
      @elements.push(el)
      play_sound("editbox_bigletter")
    elsif s==true
      play_sound("editbox_delete")
      end
      end
      }
      end
    }
    }
    menu.submenu(p_("EAPI_Form", "Insert")) {|m|
    m.option(p_("EAPI_Form", "Link")) {
      if requires_premiumpackage("scribe")
    form=Form.new([
    EditBox.new(p_("EAPI_Form", "URL"), type: 0, text: "", quiet: true),
    EditBox.new(p_("EAPI_Form", "Label"), type: 0, text: "", quiet: true),
    Button.new(p_("EAPI_Form", "Add")),
    Button.new(_("Cancel"))
    ])
    loop do
      loop_update
      form.update
      break if key_pressed?(:key_escape) or form.fields[3].pressed?
      if form.fields[2].pressed?
        url=form.fields[0].text
        label=form.fields[1].text
        ind=@index
        einsert(label)
                el=Element.new(ind, ind+label.length-1, Element::Link, url)
        @elements.push(el)
        break
        end
    end
    loop_update
    speak(text_range(*line_bounds))
    end
    }
    }
  end
  menu.option(p_("EAPI_Form", "Read from cursor"), nil, "A") {
  read_text(@index) if @index<text_len
  }
  menu.option(p_("EAPI_Form", "Read line"), nil, "L") {
  espeech(spoken_line(*line_bounds))
  }
  if defined?(SpeechToFile) && SpeechToFile.available?
    menu.option(p_("EAPI_Form", "Read to file")) {
      SpeechToFile.from_edit_box(self)
    }
  end
  menu.option(p_("EAPI_Form", "Copy"), nil, "c") {
copy
  }
  if (@flags&Flags::ReadOnly)==0
    menu.option(p_("EAPI_Form", "Cut"), nil, "x") {
cut
  }
  menu.option(p_("EAPI_Form", "Paste"), nil, "v") {
paste
  }
  menu.option(p_("EAPI_Form", "Undo"), nil, "z") {
eundo
  }
  menu.option(p_("EAPI_Form", "Redo"), nil, EltenAPI::KeyboardScheme.action(:redo)) {
eredo
  }
  if defined?(SpellCheck) && (!SpellCheck.respond_to?(:available?) || SpellCheck.available?)
    menu.option(p_("EAPI_Form", "Spell check"), nil, "S") {
    if requires_premiumpackage("scribe")
  espellcheck
  end
  }
  end
  menu.submenu(p_("EAPI_Form", "Load last text")) {|m|
  for e in @@lastedits
    next if e==self
    t=(e.header+": "+e.text)[0...200]
    m.option(t, e) {|e|
    remember_last_edit(self.deep_dup) if @text!=""
    set_text(e.text)
    }
    end
  }
  end
  if (@flags&Flags::MultiLine)>0
    menu.option(p_("EAPI_Form", "Find"), nil, "f") {
search
    }
  end
  if (@flags&Flags::Password)==0
    menu.option(p_("EAPI_Form", "Quick translation"), nil, "t") {
      if requires_premiumpackage("scribe")
        espeech(translatetext(0,Configuration.language,get_check))
      end
    }
    menu.option(p_("EAPI_Form", "Translate"), nil, "T") {
      if requires_premiumpackage("scribe")
        translator(get_check)
      end
    }
  end
  for a in @@customactions
      menu.option(a[0]) {
    a[1].call(self)
  }
    end
  }
    s=@header+" - "+p_("EAPI_Form", "Text field")+" ("+_("Context menu")+")"
  s=p_("EAPI_Form", "Edit") if submenu==false
    menu.submenu(s) {|m|c.call(m)}
  super(menu, submenu)
end
def espellcheck
  return if !defined?(SpellCheck) || (SpellCheck.respond_to?(:available?) && !SpellCheck.available?)
  sclangs=SpellCheck.languages
  return if sclangs.size==0
  langs=[]
  langnames=[]
  lnindex=0
  for lk in Lists.langs.keys
    next if !sclangs.map{|l|l[0..1].downcase}.include?(lk[0..1].downcase)
    langs.push(lk)
    l=Lists.langs[lk]
    langnames.push(l['name']+" ("+l['nativeName']+")")
    lnindex=langs.size-1 if lk[0..1].downcase==Configuration.language[0..1].downcase
    end
  splt=@text+""
      form = Form.new([
  lst_languages = ListBox.new(langnames, header: p_("EAPI_Form", "Language"), index: lnindex),
  btn_replace = Button.new(p_("EAPI_Form", "Replace")),
  btn_cancel = Button.new(_("Cancel"))
  ], index: 0, silent: false, quiet: true)
  errors=[]
  lst_languages.on(:move) {
  form.fields[1...-2]=[]
  form.show_all
  errors=SpellCheck.check(langs[lst_languages.index], @text)
  errors=errors.reject{|e|SpellCheckDictionary.match?(splt[e.index...(e.index+e.length)])}
  for error in errors
        phr=splt[error.index...(error.index+error.length)]
        frgb=-1
        frge=0
        pfrgb=error.index-60
        pfrgb=0 if pfrgb<0
        pfrge=error.index+error.length+60
        pfrge=splt.length-1 if pfrge>=splt.length
                for i in pfrgb..pfrge
          if i<error.index&& frgb==-1
          frgb=i if splt[i-1..i-1]==" " || i==0
          elsif i>error.index+error.length
          frge=i if splt[i+1..i+1]==" " || i+1==splt.length
          end
        end
            frg=splt[frgb..frge]||""
    letphr="("+phr.split("").join(", ")+")"
    options=[]
    for sug in error.suggestions
      letsug="("+sug.split("").join(", ")+")"
      opt=sug+" "+letsug
      options.push(opt)
    end
    label=phr+" "+letphr+": "+frg
    lst = ListBox.new([p_("EAPI_Form", "Ignore")]+options+[p_("EAPI_Form", "Add to dictionary"), p_("EAPI_Form", "Use custom text")], header: label)
edt = EditBox.new(label, type: 0, text: phr)
lst.on(:move) {
for i in 0...errors.size
  l=form.fields[1+i*2]
  e=form.fields[1+i*2+1]
  next if l==nil || e==nil
  if l.index==l.options.size-1
    form.show(e)
  else
    form.hide(e)
    end
  end
}
        form.insert_before(btn_replace, lst)
    form.insert_before(btn_replace, edt)
    form.hide(edt)
    end
  }
  lst_languages.trigger(:move)
  btn_cancel.on(:press) {form.resume}
  form.cancel_button=btn_cancel
  btn_replace.on(:press) {
  chindex=0
  repls=0
  added=0
  for i in 0...errors.size
    l=form.fields[1+i*2]
    idx=l.index
    if idx==l.options.size-2
      word=(@text||"")[errors[i].index, errors[i].length]||""
      added+=1 if dictionary_add_dialog(word)
    elsif idx>0
      corr=""
      if idx<l.options.size-1
      corr=errors[i].suggestions[idx-1]
    else
      corr=form.fields[1+i*2+1].text
      end
      csize=corr.length
      splt[(errors[i].index+chindex)...(errors[i].index+errors[i].length+chindex)]=corr
            chindex+=csize-errors[i].length
      repls+=1
      end
    end
    if repls>0
      set_text(splt)
      alert(np_("EAPI_Form", "%{count} word replaced", "%{count} words replaced", repls)%{:count=>repls.to_s})
      alert(np_("EAPI_Form", "%{count} entry added to the dictionary", "%{count} entries added to the dictionary", added)%{:count=>added.to_s}, false) if added>0
      form.resume
    elsif added>0
      alert(np_("EAPI_Form", "%{count} entry added to the dictionary", "%{count} entries added to the dictionary", added)%{:count=>added.to_s})
      lst_languages.trigger(:move)
    else
      form.resume
      end
  }
  form.accept_button = btn_replace
  form.wait
  focus
  loop_update
  end
def dictionary_add_dialog(word)
  result=false
  begin
    dialog_open
    loop_update
    dform = Form.new([
      dpat = EditBox.new(p_("EAPI_Form", "Pattern"), type: 0, text: word, quiet: true),
      dtype = ListBox.new([p_("EAPI_Form", "Whole word"), p_("EAPI_Form", "Match anywhere"), p_("EAPI_Form", "Regular expression")], header: p_("EAPI_Form", "Match type")),
      dcase = CheckBox.new(p_("EAPI_Form", "Case sensitive"), checked: false),
      btn_save = Button.new(p_("EAPI_Form", "Save to dictionary")),
      btn_cancel = Button.new(_("Cancel"))
    ], index: 0, silent: false, quiet: true)
    dform.cancel_button=btn_cancel
    btn_cancel.on(:press) {dform.resume}
    btn_save.on(:press) {
      case SpellCheckDictionary.add(dpat.text, match_type: dtype.index, case_sensitive: dcase.value)
      when :added
        result=true
        dform.resume
      when :duplicate
        alert(p_("EAPI_Form", "This entry is already in the dictionary."))
      when :invalid
        alert(p_("EAPI_Form", "Invalid regular expression."))
      when :empty
        alert(p_("EAPI_Form", "Please enter a pattern."))
        end
    }
    dform.accept_button=btn_save
    dform.wait
  ensure
    dialog_close
    loop_update
  end
  result
  end
def copy
      Clipboard.text = get_check.gsub("\n","\r\n")
    alert(p_("EAPI_Form", "copied"), false)
  end
  def cut
        Clipboard.text=get_check.gsub("\n","\r\n")
    if (range=selected_range)
      edelete(range[0],range[1])
    end
    alert(p_("EAPI_Form", "Cut out"), false)

  end
  def paste
        einsert(text_utf8(Clipboard.text).delete("\r"))
    alert(p_("EAPI_Form", "pasted"), false)
  end
  def eundo
    return if @undo.size==0
          u=@undo.last
        @undo.delete_at(@undo.size-1)
u[0]==1?delete_inserted_undo(u[1],u[2]):einsert(u[2],u[1],false)
                    @redo.push(u)
          alert(p_("EAPI_Form", "undone"), false)
        end
        def eredo
          return if @redo.size==0
                r=@redo.last
        @redo.delete_at(@redo.size-1)
                r[0]==2?delete_inserted_undo(r[1],r[2]):einsert(r[2],r[1],false)
                    @undo.push(r)
          alert(p_("EAPI_Form", "Redone"), false)
        end
        def search
                search=input_text(p_("EAPI_Form", "Enter a phrase to look for"),flags: 0,text: @lastsearch||"",escapable: true, permitted_characters: [], denied_characters: [], max_length: 0, move_to_end: false, select_all: true)
      if search!=nil
        @lastsearch=search
            ind=@index<text_len-1?text_range(@index+1,text_len-1).downcase.index(search.downcase):0
      ind+=@index+1 if ind!=nil
  ind=text_range(0,@index).downcase.index(search.downcase) if ind==nil
    if ind==nil
  alert(p_("EAPI_Form", "No match found."), false)
else
  @index=@check=ind
  read_text(@index)
  end
  end

  end

  def text_len(value=@text)
    return @text_length if value.equal?(@text) && @text_length!=nil
    value.to_s.length
  end

  def text_byte_offset(index)
    index = clamp_text_index(index)
    return 0 if index <= 0
    return @text.bytesize if index >= text_len
    @text[0...index].to_s.bytesize
  end

  def clamp_text_index(index, allow_end=true)
    max = text_len
    max -= 1 unless allow_end
    max = 0 if max < 0
    index = index.to_i
    index = 0 if index < 0
    index = max if index > max
    index
  end

  def text_char(index)
    index = index.to_i
    return "" if index < 0 || index >= text_len
    @text[index] || ""
  end

  def text_range(from, to)
    from = clamp_text_index(from)
    to = clamp_text_index(to)
    return "" if to < from
    @text[from..to] || ""
  end

  def text_range_exclusive(from, to)
    from = clamp_text_index(from)
    to = clamp_text_index(to)
    return "" if to <= from
    @text[from...to] || ""
  end

  def text_replace!(from, to, value, exclusive=false)
    from = clamp_text_index(from)
    to = clamp_text_index(to)
    old_length = text_len
    value = value.to_s
    if exclusive
      return if to < from
      removed = to - from
      @text[from...to] = value
    else
      return if to < from
      removed = to - from + 1
      @text[from..to] = value
    end
    @text_length = old_length - removed + character_length(value)
    @text_generation += 1
  end

  def selected_range
    return nil if @index == @check
    from, to = [@index, @check].map { |i| clamp_text_index(i) }.sort
    to -= 1
    return nil if to < from
    [from, to]
  end

  def selected_or_current_range
    selected_range || [clamp_text_index(@index, false), clamp_text_index(@index, false)]
  end

  def character_length(value)
    value.to_s.length
  end

  def delete_inserted_undo(index, text)
    len = character_length(text)
    return if len == 0
    edelete(index, index + len - 1, false)
  end

  def line_bounds(index=@vindex, absolute=false)
    index = clamp_text_index(index)
    previous_lf = @text.rindex("\n", index-1) if index > 0
    beginning = previous_lf ? previous_lf + 1 : 0
    ending = @text.index("\n", index) || text_len
    each_wrap_start(beginning, ending, absolute) do |position|
      return [beginning, position-1] if position > index
      beginning = position
    end
    [beginning, ending]
  end

  def line_beginning(index=@vindex, absolute=false)
    return 0 if index.to_i <= 0
    line_bounds(index, absolute).first
  end

  def line_ending(index=@vindex, absolute=false)
    line_bounds(index, absolute).last
  end

def previous_word_index(index)
  index = clamp_text_index(index)
  index -= 1 while index>0 && word_separator?(text_char(index-1))
  index -= 1 while index>0 && !word_separator?(text_char(index-1))
  index
end
def next_word_index(index)
  index = clamp_text_index(index)
  index += 1 while index<text_len && !word_separator?(text_char(index))
  index += 1 while index<text_len && word_separator?(text_char(index))
  index
end
def next_word_end_index(index)
  index = clamp_text_index(index)
  index += 1 while index<text_len && word_separator?(text_char(index))
  index += 1 while index<text_len && !word_separator?(text_char(index))
  index
end
def word_navigation_index(index, direction)
  target=EltenAPI::KeyboardScheme.word_navigation_target(direction)
  return previous_word_index(index) if direction==:previous && target==:beginning
  return next_word_index(index) if direction==:next && target==:beginning
  return next_word_end_index(index) if direction==:next && target==:end

  raise ArgumentError, "Unsupported word navigation: #{direction} to #{target}"
end
def move_word(direction)
  previous_index=@vindex
  @vindex=word_navigation_index(@vindex,direction)
  if @vindex==previous_index
    if Configuration.soundthemeactivation==true
      play_sound("border")
    else
      espeech(p_("EAPI_Form", "End of line"))
    end
  elsif direction==:next && @vindex==text_len
    play_sound("editbox_endofline")
  else
    announce_word_at_navigation_target(direction)
  end
end
def announce_word_at_navigation_target(direction)
  target=EltenAPI::KeyboardScheme.word_navigation_target(direction)
  if target==:end
    ending=@vindex-1
    beginning=ending
    beginning-=1 while beginning>0 && !word_separator?(text_char(beginning-1))
  else
    beginning=@vindex
    beginning+=1 while beginning<text_len && word_separator?(text_char(beginning))
    return if beginning>=text_len
    ending=beginning
    ending+=1 while ending+1<text_len && !word_separator?(text_char(ending+1))
  end
  espeech(text_range(beginning,ending))
end
def previous_paragraph_index(index)
  index = clamp_text_index(index)
  beginning = line_beginning(index, true)
  return beginning if index>beginning
  return 0 if beginning<=0
  line_beginning(beginning-1, true)
end
def next_paragraph_index(index)
  ending = line_ending(clamp_text_index(index), true)
  ending<text_len ? ending+1 : text_len
end
def word_separator?(character)
  character==" " || character=="\n" || character=="\t"
end
def deletion_range(action)
  case action
  when :delete_previous_word
    from=previous_word_index(@index)
    from<@index ? [from,@index-1] : nil
  when :delete_next_word
    to=next_word_index(@index)
    to>@index ? [@index,to-1] : nil
  when :delete_line_start
    from=line_beginning(@index)
    from<@index ? [from,@index-1] : nil
  when :delete_line_end
    to=line_ending(@index)
    to>@index ? [@index,to-1] : nil
  end
end
  def markdown_link_starts(from, to)
    return [] if (@flags & Flags::MarkDown) == 0 || from > to
    @elements.filter_map do |element|
      [element.from, from].max if element.type == Element::Link && element.from <= to && element.to >= from
    end.uniq.sort
  end

  def spoken_line(from, to)
    line = text_range(from, to)
    markdown_link_starts(from, to).reverse_each do |position|
      line.insert(position - from, p_("EAPI_Form", "Link") + " ")
    end
    line
  end

  def announce_navigation_position
    if text_len==0
      espeech("")
      return
    end
    beginning, ending = line_bounds(@vindex, true)
    espeech(ending>beginning ? spoken_line(beginning,ending-1) : "")
  end
  def announce_navigation_character(end_of_line=false)
    character=text_char(@vindex)
    character="\n" if character=="" && end_of_line
    espeech(character) if character!=""
  end
  def move_character_macos(direction)
    if direction==:right
      if @vindex>=text_len
        if Configuration.soundthemeactivation==true
          play_sound("border")
        else
          espeech(p_("EAPI_Form", "End of line"))
        end
        return
      end
      from,to=char_borders(@vindex)
      espeech(text_range(from,to))
      @vindex=to+1
    else
      if @vindex<=0
        if Configuration.soundthemeactivation==true
          play_sound("border")
        elsif text_len>0
          from,to=char_borders(0)
          espeech(text_range(from,to))
        else
          espeech(p_("EAPI_Form", "End of line"))
        end
        return
      end
      from,to=char_borders(@vindex-1)
      espeech(text_range(from,to))
      @vindex=from
    end
  end
  def selection_bounds(index=@index, check=@check)
    [clamp_text_index(index),clamp_text_index(check)].sort
  end
  def interval_difference(range, other)
    from,to=range
    return [] if from>=to
    ranges=[]
    left_to=[to,other[0]].min
    ranges.push([from,left_to]) if from<left_to
    right_from=[from,other[1]].max
    ranges.push([right_from,to]) if right_from<to
    ranges
  end
  def announce_macos_selection_change(previous, current)
    return if previous==current
    added=interval_difference(current,previous)
    removed=interval_difference(previous,current)
    if !added.empty?
      play_sound("editbox_textselected")
      ranges=added
    elsif !removed.empty?
      play_sound("editbox_textunselected")
      ranges=removed
    else
      return
    end
    @tosay=ranges.map{|range|text_range_exclusive(range[0],range[1])}.join
  end
  def char_borders(ind)
    ind = clamp_text_index(ind)
    return [ind, ind]
    end
  def each_wrap_start(beginning, ending, absolute)
    return if absolute == true || ending - beginning <= 120
    return if (@flags & Flags::MultiLine) == 0 || (@flags & Flags::DisableLineWrapping) != 0 || Configuration.linewrapping == false

    # A visual line breaks at the first non-space after a space beyond column 120.
    position = beginning
    line_start = beginning
    wrap_pending = false
    @text[beginning...ending].each_codepoint do |codepoint|
      if codepoint == 0x20
        wrap_pending = true if position - line_start > 120
      elsif wrap_pending
        yield position
        line_start = position
        wrap_pending = false
      end
      position += 1
    end
  end
  private :each_wrap_start

  def get_vlines(beginning, ending, absolute=false)
    starts = [beginning]
    each_wrap_start(beginning, ending, absolute) { |position| starts << position }
    starts << ending + 1
  end

  def get_lines
        return [0] if text_len==0
        ns=(0...text_len).find_all {|c| text_char(c)=="\n"}
        ns.push(text_len-1)
        lines=[]
        for i in 0..ns.size-1
                    prior=-1
          prior=ns[i-1] if i>0
          lines+=get_vlines(prior+1,ns[i])
          lines.delete_at(-1)
          end
              return lines
          end
  def page_line_target(delta, beginning, ending)
    column = @vindex - beginning
    delta.abs.times do
      if delta < 0
        break if beginning == 0
        beginning, ending = line_bounds(beginning-1)
      else
        break if ending == text_len
        beginning, ending = line_bounds(ending+1)
      end
    end
    position = [beginning + column, ending].min
    # A negative cursor set through index= can land before the target line.
    beginning, ending = line_bounds(position) if position < beginning
    [position, beginning, ending]
  end
  private :page_line_target

  def move_page_lines(delta)
    page_line_target(delta, *line_bounds).first
  end
  def get_check(checkOnly=false)
  return @text if @index==@check && !checkOnly
  return "" if @index==@check && checkOnly
  range = selected_range
  return "" if range == nil
  return text_range(range[0], range[1])
end
def get_check_or_all
  c=get_check
  c=@text if c.length<=2
  return c
  end
  def einsert(text,index=@index,toundo=true)
    text=text.to_s.dup
    text.force_encoding(Encoding::UTF_8) if text.encoding!=Encoding::UTF_8
    text=text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
    if @denied_characters.size>0 && @denied_characters.include?(text.split(""))
      play_sound("border")
      return
    end
    if @permitted_characters.size>0
      for c in text.split("")
        if !@permitted_characters.include?(c)
                play_sound("border")
      return
          end
      end
    end
    if toundo==true && (range = selected_range)
      index = range[0]
      edelete(range[0], range[1])
    end
                              index=clamp_text_index(index)
    text.delete!("\n") if (@flags&Flags::ReadOnly)!=0
    if (@flags&EditBox::Flags::Numbers)>0
    text=text.to_i.to_s
    text="" if text!="0" and text.to_i==0
  end
  text_length = character_length(text)
          if @max_length>=0 and text_len+text_length>@max_length
            play_sound("border")
            return
            end
  @undo.push([1,index,text]) if toundo==true
@undo.delete_at(0) if @undo.size>100
@redo=[] if toundo==true
    applied=[]
        for e in @elements
      i=@formats.find_index(e.type)
      if e.from<=index && e.to>=index && (text!="\n" || i!=nil)
        play_sound('signal')
        e.to+=text_length
        applied[i]=true if i!=nil
      elsif i!=nil && applied[i]!=true && e.to==index-1
        play_sound('right')
        e.to+=text_length
        applied[i]=true if i!=nil
      elsif e.from>index
        e.from+=text_length
        e.to+=text_length
        end
      end
    for i in 0...@formats.size
      if applied[i]!=true
        e=Element.new(index, index, @formats[i])
        @elements.push(e)
        end
      end
          @text.insert(index,text)
      @text_generation += 1
      @text_length=text_len+text_length
      @index=index+text_length
      NVDA.braille(text, @index, true, 1, index, @index) if defined?(NVDA) && NVDA.check
  @check=@index
  trigger(:insert, index, text)
  trigger(:change)
end
def edelete(from,to,toundo=true)
from=clamp_text_index(from)
to=clamp_text_index(to)
return if to<from || text_len==0
@check=@index=from if @index>from
deleted_text=text_range(from,to)
deleted_length=character_length(deleted_text)
@undo.push([2,from,deleted_text]) if toundo==true
@redo=[] if toundo==true
@undo.delete_at(0) if @undo.size>100
del=[]
for e in @elements
  if e.to<from
    next
  elsif e.from>to
    e.from-=deleted_length
    e.to-=deleted_length
  elsif e.from<from && e.to>to
    e.to-=deleted_length
  elsif e.from<from && e.to>=from
    e.to=from-1
  elsif e.from<=to && e.to>to
    e.from=from
    e.to-=deleted_length
  elsif e.from>=from && e.to<=to
    del.push(e)
    end
  end
  del.each{|e| @elements.delete(e)}
c=deleted_length
if c<20
c.times {
NVDA.braille("", @index, true, -1, from, @index) if defined?(NVDA) && NVDA.check
}
end
begin
text_replace!(from,to,"")
rescue Exception
  end
trigger(:delete, from, to)
trigger(:change)
@check=@index
  end
  def espeech(text)
  @tosay=text
  end
def esay
  if @tosay!="" and @tosay!=nil
        if (@flags&Flags::Password)==0
          speech_stop
    speak(@tosay)
  else
    play_sound("editbox_passwordchar")
  end
  @tosay=""
end
end
def audio?
  return @isaudio==true
end
def add_speak_callback(index, &block)
  raise ArgumentError, "A block is required" if block==nil
  index=index.to_i
  raise ArgumentError, "Speech callback index cannot be negative" if index<0
  @speak_callbacks||={}
  @speak_callbacks[index]||=[]
  @speak_callbacks[index].push(block)
  block
end
def remove_speak_callbacks
  @speak_callbacks={}
  @speak_callbacks_generation=@speak_callbacks_generation.to_i+1
end
def set_text(text,reset=true,reset_speak_callbacks: true)
  @text_generation=@text_generation.to_i+1
  remove_speak_callbacks if reset_speak_callbacks
  @isaudio=false
  text=text.to_s.dup
  text.force_encoding(Encoding::UTF_8) if text.encoding!=Encoding::UTF_8
  text=text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
          @text=EltenLink.legacy_line_to_text(text.delete("\r"), eol: "\n")
    @text.chop! while @text.end_with?("\n")
    @text_length=nil
    @elements=[]
    if (@flags&Flags::MarkDown)!=0
          @text.gsub!(/(^http(s?)\:\/\/([^\n]+)$)/) {"[#{$1}](#{$1})"}
      md_proceed
    elsif (@flags&Flags::HTML)!=0
      html_proceed
    else
      append_text_links if (@flags&Flags::ReadOnly)>0 && @detect_text_links
    end
    @text_length=@text.length
    @index=@check=0 if reset==true
  @index=text_len if @index>text_len
end
alias settext set_text
def md_proceed
  @elements=[]
  ind=0
            @text.gsub!(/(\[[^\]]+\])(\[[^\]]+\])/) do
                            a=$1
              b=$2
              if ( (/^[\t ]*#{Regexp.escape($2)}\:[\t ]*([^\n]+\n?)/)=~@text)!=nil
                                a+"(#{$1})"
                else
              a+b
              end
            end
            @text.gsub!(/(^[\t ]*(\[[^\]]+\])\:[ %t]*([^\n]+)$)/) do
              if @text.indices($3).size>1
                ""
              else
                $1
              end
            end
            @text.gsub!(/\[\:(\d+)\]/) {"["+$1+"]"}
      ind=0
      while (m=text_range(ind,text_len-1).match(/(^[ \t]*([\#]+)[ \t]*([^\n]*)$)|(^([^\n]+)\n[ \t]*([\=\-]+)$)|(\[([^\]]+)\]\(([^[ \)]]+)([ ]*)((\"[^\"]*\")?)\))|(^([*-])([^\n]+)$)/))!=nil
                                    b=ind+m.begin(0)
    e=ind+m.end(0)
    if m.values_at(1)[0]!=nil
                          cnt=text_range(b,e-2).strip
        level=0
            level=cnt.count("#")
              while " \t\#=-".include?(text_char(b))
                text_replace!(b,b,"")
                e-=1
                end
              @elements.push(Element.new(b,e-1,Element::Header,level))
            elsif m.values_at(4)[0]!=nil
                            text_replace!(ind+m.begin(6),ind+m.end(6),"")
              e-=(m.values_at(6)[0].length+1)
              level=1
              level=2 if m.values_at(6)[0..0]=="-"
              @elements.push(Element.new(b,e,Element::Header,level))
              elsif m.values_at(7)[0]!=nil
                                  label=m.values_at(8)[0]
    url=m.values_at(9)[0]
        text_replace!(b,e-1,label)
    e=b+label.length
                        @elements.push(Element.new(b,e-1,Element::Link,[0,url]))
                      elsif m.values_at(13)!=nil
                        @elements.push(Element.new(b,e,Element::ListItem))
                                            end
                      ind=b+1
                    end
                  end
def html_proceed
  @elements=[]
  fragment=EltenAPI::Html.fragment(@text)
  output=+""
  fragment.children.each { |node| html_append_node(node, output) }
  @text=output.gsub("\u00a0", " ")
  append_text_links if (@flags&Flags::ReadOnly)>0 && @detect_text_links
end

def append_text_links
  offset=0
  while (match=@text.match(/http(s?)\:\/\/([^\"\<\>\: \n]+)/, offset))!=nil
    ind=match.begin(0)
    tail=text_range(ind,text_len-1)
    len=tail.index(/[ \n]/)||text_len-ind
    last=ind+len-1
    covered=@elements.any? do |element|
      (element.type==Element::Link || element.type==Element::Frame) && element.from<=last && element.to>=ind
    end
    @elements.push(Element.new(ind,last,Element::Link,[0,text_range_exclusive(ind,ind+len)])) if !covered
    offset=match.end(0)
  end
end

def html_append_node(node, output)
  if node.text?
    output << node.text
    return
  end
  return if !node.element?

  tag=node.name.to_s.downcase
  return if html_ignored_tag?(tag)

  case tag
  when "br"
    output << "\n"
    return
  when "iframe"
    html_append_frame(node, output)
    return
  when "img"
    label=(node["alt"].to_s.empty? ? node["title"].to_s : node["alt"].to_s)
    output << label if label != ""
    return
  end

  html_append_block_break(tag, output, before: true)
  start=output.length
  node.children.each { |child| html_append_node(child, output) }
  if tag=="a" && output.length==start && node["href"].to_s!=""
    output << node["href"].to_s
  end
  finish=output.length-1
  element=html_element_for_node(tag, node, start, finish)
  @elements << element if element != nil
  html_append_block_break(tag, output, before: false)
end

def html_append_frame(node, output)
  src=node["src"].to_s
  label=node["title"].to_s
  label=src if label==""
  return if label==""

  start=output.length
  output << label
  @elements << Element.new(start, output.length-1, Element::Frame, [label, src])
end

def html_element_for_node(tag, node, start, finish)
  return nil if finish<start

  case tag
  when "b", "strong"
    Element.new(start, finish, Element::Bold)
  when "i", "em"
    Element.new(start, finish, Element::Italic)
  when "u"
    Element.new(start, finish, Element::Underline)
  when "a"
    href=node["href"].to_s
    href=="" ? nil : Element.new(start, finish, Element::Link, [0, href])
  when "ul"
    Element.new(start, finish, Element::List, 0)
  when "ol"
    Element.new(start, finish, Element::List, 1)
  when "li"
    Element.new(start, finish, Element::ListItem)
  else
    if tag.length==2 && tag[0]=="h" && tag[1].to_i.between?(1, 6)
      Element.new(start, finish, Element::Header, tag[1].to_i)
    else
      Element.new(start, finish, Element::HTML, [tag, html_node_attributes(node)])
    end
  end
end

def html_node_attributes(node)
  attrs={}
  node.attribute_nodes.each { |attr| attrs[attr.name.to_s]=attr.value.to_s }
  attrs
end

def html_ignored_tag?(tag)
  ["script", "style", "audio", "source"].include?(tag)
end

def html_block_tag?(tag)
  return true if tag.length==2 && tag[0]=="h" && tag[1].to_i.between?(1, 6)
  ["address", "article", "aside", "blockquote", "div", "dl", "fieldset", "figcaption", "figure", "footer", "form", "header", "hr", "main", "nav", "ol", "p", "pre", "section", "table", "tbody", "td", "tfoot", "th", "thead", "tr", "ul", "li"].include?(tag)
end

def html_append_block_break(tag, output, before:)
  return if !html_block_tag?(tag)
  return if output.empty? || output.end_with?("\n")
  output << "\n"
end
                def find_element(type=0,flags=nil,revdir=false,index=@index)
                  e=Element.new(text_len,-1,0)
                  for el in @elements
                    e=el if (((!type.is_a?(Array) && el.type==type) || (type.is_a?(Array) && type.include?(el.type))) and (flags==nil or el.param==flags)) and (((revdir==false and el.from>index and el.from<e.from) or (revdir==true and el.to<index and el.to>e.to)))
                  end
                  return nil if e.type==0
                  return e
                  end
def finalize
  text_str
  end
  def text_str
    Log.warning("Method EditBox::text_str is deprecated and will be removed soon. Use EditBox::text or EditBox::text_html instead. Callback: "+Kernel.caller.join("   "))
  return @text.gsub("\n",EltenLink::LEGACY_LINE)
end
def text
  return @text.gsub("\n","\r\n")
end
def text_html
  r=""
  objs={}
  for e in @elements
    objs[e.from]||=[]
    objs[e.from].push(e.html_open)
    t=e.to
    t+=1 if text_char(t)!="\n"
    objs[t]||=[]
    objs[t].insert(0, e.html_close)
  end
  l=0
  for k in objs.keys.sort
    o=objs[k]
    r+=html_encode(text_range_exclusive(l,k))
    for b in o
      r+=b
    end
    l=k
  end
  r+=html_encode(text_range(l,text_len-1))
  EltenAPI::Html.fragment(r).to_html
end
def value
  text
  end
  def focus(index=nil,count=nil,spk=true)
    pos=50
    pos=index.to_f/(count-1).to_f*100.0 if index!=nil and count!=nil && count!=0
    if !audio?
    play_sound("editbox_marker", volume: 100, pitch: 100, pan: pos) if spk && Configuration.controlspresentation!=:voice_only
  else
    play_sound("editbox_audiomarker", volume: 100, pitch: 100, pan: pos) if spk && Configuration.controlspresentation!=:voice_only
    end
      if spk && @sounds!=nil
        @sounds.each do |sound, volume, pitch|
          play_sound(sound, volume: volume, pitch: pitch, pan: pos)
          end
        end
      tp=p_("EAPI_Form", "Text field")
      tp=p_("EAPI_Form", "Text") if (@flags&Flags::ReadOnly)>0
      tp=p_("EAPI_Form", "Media") if @audiotext!=nil
      tph=tp+": "
      tph="" if Configuration.controlspresentation==:sound_only
      head=@header.to_s + "... " + tph
                              nvda_braille_text(true) if defined?(NVDA) && NVDA.check
                              if @audiotext!=nil
                                                                @audioplayer = Player.new(@audiotext, label: @header, autoplay: false, quiet: true, stream: nil, lazy: true) if @audioplayer==nil
                                @audioplayed=false
                              elsif @audiostream!=nil
                                  @audioplayer = Player.new(nil, label: @header, autoplay: false, quiet: true,stream: @audiostream, lazy: true) if @audioplayer==nil
                                @audioplayed=false
                              end
                              if audio? && (Configuration.autoplay==:always || (Configuration.autoplay!=:always && (@flags&Flags::Transcripted)==0))
                                speak(head)
                                return
                                end
    track = (@flags & (Flags::MultiLine | Flags::ReadOnly)) != 0
    read_text(0, head, track_cursor: track, track_delay: @index.zero? ? 0 : 5) if spk
                      end
                            def audio?
                              return @audiotext!=nil || @audiostream!=nil || @audioplayer!=nil
                              end
                      def blur
                                                if @audioplayer!=nil && !@audioplayer.paused?
                        @audioplayer.stop
                        end
                        end
    def clear_audio_player
      if @audioplayer!=nil
        @audioplayer.close if @audioplayer.respond_to?(:sound) && @audioplayer.sound!=nil
        @audioplayer=nil
      end
      @audioplayed=false
    rescue Exception
      @audioplayer=nil
      @audioplayed=false
    end
    def audio_url
      @audiotext
    end
    def audio_url=(u)
      clear_audio_player if u==nil || @audiotext!=u || @audiostream!=nil
      @audiotext=u
      @audiostream=nil if u==nil
      end
    def read_text(index=0, head="", track_cursor: true, track_delay: 0)
      return speak(head) if @text=="" and head!="" and head!=nil
      return if @text==""
      if defined?(JAWS) && Configuration.voice == "JAWS" && (@flags & Flags::Password) != 0
        return speak(head) unless head.to_s.empty?
        return
      end

      index = clamp_text_index(index)
      len = text_len
      read_limit = defined?(EltenAPI::Speech::DEFAULT_SPEECH_TEXT_LIMIT) ? EltenAPI::Speech::DEFAULT_SPEECH_TEXT_LIMIT.to_i : 75_000
      limit_end = read_limit>0 ? [index+read_limit, len].min : len
      commands=[]
      if track_cursor && track_delay.positive?
        deadline = nil
        commands << SpeechCommands::CustomCommand.new(immediate: true) do
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + track_delay
        end
        tracking_ready = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline }
      end
      start_byte = text_byte_offset(index)
      end_byte = text_byte_offset(limit_end)
      fragment_char = index
      fragment_byte = start_byte
      breaks={}
      tail = @text.byteslice(start_byte, end_byte - start_byte).to_s
      tail.force_encoding(@text.encoding)
      tail.to_enum(:scan, READ_TEXT_BREAK_PATTERN).each do
        match = Regexp.last_match
        break_char = index + match.end(0)
        break_byte = start_byte + match.byteoffset(0)[1]
        next if break_char <= fragment_char || break_char >= limit_end
        breaks[break_char]=break_byte
      end
      (@speak_callbacks||{}).each_key do |callback_index|
        next if callback_index<index || callback_index>=limit_end
        breaks[callback_index]=text_byte_offset(callback_index)
      end
      links = markdown_link_starts(index, limit_end - 1).to_h { |position| [position, true] }
      links.each_key { |position| breaks[position] = text_byte_offset(position) }
      initial_callbacks=(@speak_callbacks||{})[fragment_char]
      if head!=nil && head!="" && initial_callbacks!=nil && initial_callbacks.size>0
        commands.push(head.to_s+"\n")
        head=""
      end
      breaks.sort.each do |break_char, break_byte|
        next if break_char <= fragment_char || break_char >= limit_end
        append_read_text_fragment(commands, fragment_char, fragment_byte, break_byte, head, links[fragment_char], track_cursor:, &tracking_ready)
        head = ""
        fragment_char = break_char
        fragment_byte = break_byte
      end
      if fragment_char < limit_end
        append_read_text_fragment(commands, fragment_char, fragment_byte, end_byte, head, links[fragment_char], track_cursor:, &tracking_ready)
      elsif !head.to_s.empty?
        commands << head.to_s
      end
      append_read_position(commands, limit_end, callbacks: limit_end == len, track_cursor:, &tracking_ready)
      speak_sequence(SpeechSequence.new(commands), limit: 0)
    end

      def append_read_text_fragment(commands, position, byte_from, byte_to, head="", link=false, track_cursor: true, &tracking_ready)
        fragment = @text.byteslice(byte_from, byte_to - byte_from).to_s
        fragment.force_encoding(@text.encoding)
        fragment = fragment.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
        fragment = p_("EAPI_Form", "Link") + " " + fragment if link
        fragment = head.to_s + "\n" + fragment if head!=nil && head!=""
        append_read_position(commands, position, track_cursor:, &tracking_ready)
        commands.push(fragment)
      end

      private def append_read_position(commands, position, callbacks: true, track_cursor:, &tracking_ready)
        text_generation = @text_generation
        callbacks_generation = @speak_callbacks_generation
        actions = @speak_callbacks&.[](position)&.dup if callbacks
        commands << SpeechCommands::CustomCommand.new do
          next unless @text_generation == text_generation
          if track_cursor && @index == @check && (!tracking_ready || tracking_ready.call)
            @index = @check = position
          end
          actions&.each do |action|
            break unless @text_generation == text_generation && @speak_callbacks_generation == callbacks_generation
            action.call
          end
        end
      end

      def nvda_braille_text(include_header=false)
        text, cursor = braille_payload(include_header)
        NVDA.braille(text, cursor, false, 0, nil, cursor)
      end

      def braille_payload(include_header=false)
        len = text_len
        cursor = clamp_text_index(@index)
        from = 0
        to = len
        if len > BRAILLE_CONTEXT_CHARS
          half = BRAILLE_CONTEXT_CHARS / 2
          from = cursor - half
          from = 0 if from < 0
          to = from + BRAILLE_CONTEXT_CHARS
          if to > len
            to = len
            from = to - BRAILLE_CONTEXT_CHARS
            from = 0 if from < 0
          end
        end
        prefix = from > 0 ? "...\n" : ""
        suffix = to < len ? "\n..." : ""
        body = text_range_exclusive(from, to)
        text = prefix + body + suffix
        cursor_pos = prefix.length + cursor - from
        if include_header
          header = text_utf8(@header) + "\n"
          text = header + text
          cursor_pos += header.length
        end
        [text, cursor_pos]
      end
    class Flags
MultiLine=1
ReadOnly=2
Password=4
  Numbers=8
  DisableLineWrapping=16
  MarkDown=32
  HTML=64
  Formattable=128
  Transcripted=256
end
    class Element
    attr_accessor :from, :to, :type, :param
    Header=1
    Link=2
    List=3
        ListItem=4
    Quote=5
    Bold=11
    Italic=12
        Underline=13
    Frame=14
        HTML=99
    def initialize(from=0,to=0,type=0,param=nil)
      @from,@to,@type,@param=from,to,type,param
            try_html if @type==HTML
    end
    def try_html
      return if !@param.is_a?(Array) || @param.size<2
      tag=@param[0]
      if tag.size==2&&tag[0..0]=="h"&&tag[1..1].to_i>0
        @type=Header
        @param=tag[1..1].to_i
        return
        end
      case tag
      when "b"
        @type=Bold
        @param=""
        when "i"
        @type=Italic
        @param=""
        when "u"
        @type=Underline
        @param=""
        when "a"
          @type=Link
          @param=[0,@param[1]['href']]
          when "ul"
            @type=List
            @param=0
            when "ol"
              @type=List
              @param=1
              when "li"
                @type=ListItem
                when "iframe"
                @type=Frame
                src=@param[1]['src']
                title=@param[1]['title']||src
                @param=[title, src]
      end
    end
    def description
      self.class.description(@type, @param)
    end
def html_open
  case @type
  when Bold
    "<b>"
  when Italic
    "<i>"
  when Underline
    "<u>"
  when Header
    "<h#{@param}>"
  when Link
    href=@param.is_a?(Array) ? @param[1].to_s : ""
    "<a href=\"#{EltenAPI::Html.escape(href)}\">"
  when List
    @param==0 ? "<ul>" : "<ol>"
  when ListItem
    "<li>"
  when HTML
    tag=@param.is_a?(Array) ? @param[0].to_s : ""
    attrs=@param.is_a?(Array) && @param[1].is_a?(Hash) ? @param[1] : {}
    return "" if tag==""
    attributes=attrs.map { |k, v| "#{EltenAPI::Html.escape(k)}=\"#{EltenAPI::Html.escape(v)}\"" }.join(" ")
    attributes=="" ? "<#{tag}>" : "<#{tag} #{attributes}>"
  else
    ""
  end
end

def html_close
  case @type
  when Bold
    "</b>"
  when Italic
    "</i>"
  when Underline
    "</u>"
  when Header
    "</h#{@param}>"
  when Link
    "</a>"
  when List
    @param==0 ? "</ul>" : "</ol>"
  when ListItem
    "</li>"
  when HTML
    tag=@param.is_a?(Array) ? @param[0].to_s : ""
    tag=="" ? "" : "</#{tag}>"
  else
    ""
  end
end
    def ignore?
      excl = ["script", "audio", "source"]
      return @type==HTML && excl.include?(@param[0])
      end
      def self.description(t, param=nil)
      case t
      when Bold
        return p_("EAPI_Form", "Bold")
        when Italic
          return p_("EAPI_Form", "Italic")
          when Underline
            return p_("EAPI_Form", "Underline")
            when Header
              return p_("EAPI_Form", "Heading level %{level}")%{:level=>param}
              when Link
                return p_("EAPI_Form", "Link")
                when List
                  return p_("EAPI_Form", "List")
                  when ListItem
                    return p_("EAPI_Form", "List item")
    when Frame
                    return p_("EAPI_Form", "Frame")
                    else
      return ""
      end
      end
    end
    def key_processed(k)
      return false if k==:enter && (modifier_held?(:main_modifier) || (@flags&Flags::MultiLine)==0)
     return true
   end
   def self.add_customaction(name, cls, &b)
     @@customactions.push([name, b, cls]) if b!=nil
   end
   def self.unregister_class(cls)
     for a in @@customactions.dup
       @@customactions.delete(a) if a[2]==cls
       end
     end
     def hascontext
       return true
     end
     def tips
                tips=[]
       if (@flags&Flags::HTML)>0 || (@flags&Flags::MarkDown)>0
         tips.push(p_("EAPI_Form", "Use H or the number keys 1 to 6 to navigate to the next heading"))
         tips.push(p_("EAPI_Form", "Use k to navigate to the next link"))
         tips.push(p_("EAPI_Form", "Use i to navigate to the next list item"))
         tips.push(p_("EAPI_Form", "Use the above shortcuts with shift to navigate to the previous items"))
       end
       return tips
       end
end

class UsernamesEditBox < EditBox
  def initialize(header="", **options)
    super
    add_tip(p_("EAPI_Form", "Separate usernames with commas or semicolons. Press the Down Arrow key to select a contact."))
    bind_context { |menu| menu.option(p_("EAPI_Form", "Select contact")) { choose_contact } }
  end

  def update
    super
    choose_contact if key_pressed?(:key_up) || key_pressed?(:key_down)
  end

  private

  def choose_contact
    user = selectcontact
    if user != nil && !user.empty?
      names = parse_usernames(text)
      names << user unless names.any? { |name| name.casecmp?(user) }
      set_text(names.join(", "))
    end
    focus
  end
end

  end
end
