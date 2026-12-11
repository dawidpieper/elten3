# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

class Scene_Notes
  def initialize(note_id: nil)
    @note_id = note_id
  end

  def main(index=0)
    unless Session.logged?
      alert(_("This section is unavailable for guests"))
      $scene=Scene_Main.new
      return
      end
  @notes = fetch_notes
  if @notes == nil
    $scene=Scene_Main.new
    return
  end
  if @note_id
    note = @notes.find { |item| item.id == @note_id }
    note ? show(note) : alert(p_("Notes", "The note is no longer available."))
    $scene = Scene_Main.new
    return
  end
  @sel=ListBox.new(note_options(@notes),header: p_("Notes", "Notes"), index: index, flags: 0, quiet: false)
  @sel.bind_context{|menu|context(menu)}
  loop do
    loop_update
    @sel.update
    $scene=Scene_Main.new if key_pressed?(:key_escape)
    if key_pressed?(:key_enter) and @notes.size>0
        show(@notes[@sel.index])
        @sel.focus if @refresh!=true
              end
              if @refresh == true
                    @refresh = false
                    refresh_notes(@sel.index)
          end
      break if $scene!=self
    end
  end
  def context(menu)
    if @sel.index<@notes.size    
    note=@notes[@sel.index]
    menu.option(p_("Notes", "Read")) {
              show(note)
    }
    menu.option(p_("Notes", "Edit"), nil, "e") {
                show(note,true)
                @sel.focus if @refresh!=true
    }
    if note.author==Session.name
    menu.option(_("Delete"), nil, :del) {
                  delete(note)
    }
    menu.option(p_("Notes", "Rename")) {
    rename(note)
    }
  else
    menu.option(p_("Notes", "Don't share this note"), nil, :del) {
                  delete(note)
    }
  end
  end
    menu.option(p_("Notes", "New note"), nil, "n") {
          $scene=Scene_Notes_New.new
  }
  menu.option(_("Refresh"), nil, "r") {
  @refresh=true
  }
            end
  def fetch_notes
    EltenLink::Notes.list(elten_link)
  rescue EltenLink::Error => e
    Log.warning("Notes list failed: #{e.message}")
    alert(_("Error"))
    nil
  end
  def note_options(notes)
    notes.map { |note|
      note.name+"\r\n#{p_("Notes", "Author")}: "+note.author+"\r\n#{p_("Notes", "Modified")}: "+format_date(note.modified, false, false)
    }
  end
  def refresh_notes(index)
    notes=fetch_notes
    if notes==nil
      @sel.focus
      return false
    end
    @notes=notes
    @sel.options=note_options(@notes)
    @sel.index=[[index.to_i, 0].max, [@notes.size-1, 0].max].min
    @notes.empty? ? @sel.focus : @sel.sayoption
    true
  end
  def show(note, edit=false)
    if edit
      @refresh = NoteEditor.new(note).run || @refresh
      return
    end
    shares = EltenAPI::Tasks.run(title: p_("Notes", "Loading note")) do
      EltenLink::Notes.shares(EltenLink::Client.new, note)
    end
    shares = shares.map { |user| user == Session.name ? note.author : user }
    content = EditBox.new(note.name, type: EditBox::Flags::MultiLine | EditBox::Flags::ReadOnly, text: note.text, quiet: true)
    edit_button = Button.new(p_("Notes", "Edit"))
    delete_button = Button.new(_("Delete")) if note.author == Session.name
    close = Button.new(_("Close"))
    form = Form.new([content, ListBox.new(shares, header: p_("Notes", "Note shared with")), edit_button, delete_button, close])
    form.cancel_button = close
    open_editor = false
    edit_button.on(:press) { open_editor = true; form.resume }
    close.on(:press) { form.resume }
    delete_button&.on(:press) { form.resume if delete(note) }
    form.bind_context do |menu|
      menu.option(p_("Notes", "Edit"), nil, "e") { edit_button.press }
    end
    form.wait
    @refresh = NoteEditor.new(note).run || @refresh if open_editor
  rescue EltenAPI::Tasks::Cancelled
  rescue EltenLink::Error => error
    Log.warning("Note read failed: #{error.message}")
    alert(error.code == "notes.not_found" ? p_("Notes", "The note is no longer available.") : _("Error"))
  end
def delete(note)
  id=note.id
if note.author==Session.name
  cnf=p_("Notes", "Do you really want to delete %{name}?")%{:name => note.name}
  else
  cnf=p_("Notes", "Do you really want to stop sharing %{name}? It will be deleted from your list of notes.")%{:name => note.name}
  end
  if !confirm(cnf)
    return false
  else
    begin
      EltenLink::Notes.delete(elten_link, note)
    rescue EltenLink::Error => e
      Log.warning("Note delete failed: #{e.message}")
      alert(_("Error"))
      return false
else
    alert(p_("Notes", "The note has been deleted."))
    end
    @refresh=true
    return true
        end
      end
      def rename(note)
        name = input_text(p_("Notes", "New note name"), flags: 0, text: note.name, escapable: true)
        if name!=nil and name!=note.name
          begin
            EltenLink::Notes.rename(elten_link, note, name)
          rescue EltenLink::Error => e
            Log.warning("Note rename failed: #{e.message}")
            alert(_("Error"))
          else
            alert(p_("Notes", "The note has been renamed"))
          end
          end
          @refresh=true
        end
        end

class Scene_Notes_New
  def main
    NoteEditor.new.run
    $scene = Scene_Notes.new
  end
end

class NoteEditor
  def initialize(note=nil)
    @note = note
    @owner = note == nil || note.author == Session.name
    @saved = false
    @uncertain = false
  end

  def run
    @shares = @note == nil ? [] : EltenAPI::Tasks.run(title: p_("Notes", "Loading note")) do
      EltenLink::Notes.shares(EltenLink::Client.new, @note)
    end
    @shares = @shares.uniq(&:downcase)
    @users = @shares.dup
    @title = EditBox.new(p_("Notes", "note title"), type: @owner ? 0 : EditBox::Flags::ReadOnly, text: @note&.name.to_s, quiet: true)
    @content = EditBox.new(p_("Notes", "Note content"), type: EditBox::Flags::MultiLine, text: @note&.text.to_s, quiet: true)
    @people = ListBox.new(share_options, header: p_("Notes", "Note shared with"))
    @save = Button.new(_("Save"))
    cancel = Button.new(_("Cancel"))
    @form = Form.new([@title, @content, @people, @save, cancel])
    @form.header = @note == nil ? p_("Notes", "Add") : p_("Notes", "Edit")
    @form.accept_button = @save
    @form.cancel_button = cancel
    @form.on(:move) { @form.accept_button = @form.index == 2 ? nil : @save }
    @title.on(:change) { update_save_button }
    @content.on(:change) { update_save_button }
    @people.on(:select) { add_users if @owner && @people.index == @users.size }
    @people.bind_context do |menu|
      if @owner
        menu.option(_("Add")) { add_users }
        menu.option(_("Remove"), nil, :del) { remove_user } if @people.index < @users.size
      end
    end
    @save.on(:press) { save }
    cancel.on(:press) do
      @form.resume if !changed? || confirm(p_("Notes", "Are you sure you want to close this note without saving?"))
    end
    update_save_button
    @form.wait
    @saved
  rescue EltenAPI::Tasks::Cancelled
    false
  rescue EltenLink::Error => error
    Log.warning("Note editor failed: #{error.message}")
    alert(_("Error"))
    @saved
  end

  def share_options
    users = @users.map { |user| !@owner && user == Session.name ? @note.author : user }
    @owner ? users + [_("Add")] : users
  end

  def add_users
    users = input_users(p_("Notes", "Who do you want to share this note with?"))
    return if users == nil
    users.each do |user|
      next if user.casecmp?(@note&.author || Session.name) || @users.any? { |existing| existing.casecmp?(user) }
      @users << user
    end
    @people.options = share_options
    @people.focus
  end

  def remove_user
    return unless @owner && @people.index.between?(0, @users.size - 1)
    @users.delete_at(@people.index)
    @people.options = share_options
    @people.index = [@people.index, @users.size].min
    @people.focus
  end

  def changed?
    @title.text != @note&.name.to_s || @content.text != @note&.text.to_s ||
      @users.map(&:downcase).sort != @shares.map(&:downcase).sort
  end

  def update_save_button
    if @uncertain || @title.text.empty? || @content.text.empty?
      @form.hide(@save)
    else
      @form.show(@save)
    end
  end

  def save
    return if @uncertain || @title.text.empty? || @content.text.empty?
    name, text, users = @title.text, @content.text, @users.dup
    result = EltenAPI::Tasks.run(title: p_("Notes", "Saving note"), cancellable: false) do
      save_changes(name, text, users)
    end
    @note, @shares = result[:note], result[:shares]
    @saved ||= result[:changed] || result[:uncertain]
    if result[:error] == nil
      @form.resume
    else
      Log.warning("Note save failed: #{result[:error].message}")
      @uncertain = result[:uncertain]
      update_save_button
      message = if @uncertain
        p_("Notes", "Saving could not be confirmed. Some changes may already be saved. Close and reopen the note before saving again.")
      else
        p_("Notes", "Not all changes were saved. Your entries are still in the form. You can try saving again.")
      end
      alert(message)
    end
  end

  def save_changes(name, text, users)
    note = @note
    shares = @shares.dup
    result = {note: note, shares: shares, changed: false}
    client = EltenLink::Client.new
    writing = false
    if note == nil
      writing = true
      id = EltenLink::Notes.create(client, name, text)
      writing = false
      note = EltenLink::Note.new(id: id, name: name, text: text)
      result[:note] = note
      result[:changed] = true
    else
      if @owner && note.name != name
        writing = true
        EltenLink::Notes.rename(client, note, name)
        writing = false
        note.name = name
        result[:changed] = true
      end
      if note.text != text
        writing = true
        EltenLink::Notes.update(client, note, text)
        writing = false
        note.text = text
        result[:changed] = true
      end
    end
    if @owner
      removed = @shares.reject { |user| users.any? { |desired| desired.casecmp?(user) } }
      added = users.reject { |user| @shares.any? { |existing| existing.casecmp?(user) } }
      return result if removed.empty? && added.empty?
      # Refresh access before applying only the changes made in this editor.
      current = EltenLink::Notes.shares(client, note)
      removed.each do |user|
        if current.any? { |existing| existing.casecmp?(user) }
          writing = true
          EltenLink::Notes.delete_share(client, note, user)
          writing = false
          result[:changed] = true
        end
        shares.reject! { |existing| existing.casecmp?(user) }
      end
      added.each do |user|
        unless current.any? { |existing| existing.casecmp?(user) }
          writing = true
          EltenLink::Notes.add_share(client, note, user)
          writing = false
          result[:changed] = true
        end
        shares << user
      end
    end
    result
  rescue EltenLink::Error => error
    result[:error] = error
    result[:uncertain] = writing && (!error.status.to_i.between?(400, 499) || error.status.to_i == 408)
    result
  end
end

class Struct_Note < EltenLink::Note
  def initialize(id=0)
    super(id: id)
  end
end
