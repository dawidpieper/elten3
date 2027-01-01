# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

require "digest/sha2"
require "fileutils"
require "tmpdir"

class Scene_Programs
  PROGRAM_LANGUAGE_FILTER_KEY = "ProgramsLanguageFilter"
  PROGRAM_LANGUAGE_FILTER_KNOWN_OR_ENGLISH = "known_or_english"
  PROGRAM_LANGUAGE_FILTER_KNOWN = "known"
  PROGRAM_LANGUAGE_FILTER_ALL = "all"
  AutomaticUpdateDownload = Struct.new(:session, :program, :installed_snapshot, :directory, :file, :token, :thread, :succeeded)
  private_constant :AutomaticUpdateDownload

  def initialize(initial_action=nil, close_after_updates: false)
    @category=initial_action==:updates ? :updates : nil
    @close_after_updates=close_after_updates
    @update_installed=false
    @author=nil
    @positions={}
    @catalogue={}
    @branches={}
    @publication_index={}
    @catalogue_available=false
  end

  def main
    refresh_programs
    build_view(announce_header: true)
    loop do
      loop_update
      if @refresh
        remember_selection
        @installed=Programs.local_entries
        break if @close_after_updates && @update_installed && available_updates.empty?
        @update_installed=false
        build_view
      end
      @sel.update
      break if $scene!=self
      next if @refresh
      if key_pressed?(:key_escape) || (@sel.collapsed? && @category!=nil)
        break if @category==nil
        @category==:authors && @author!=nil ? change_view(:authors) : change_view(nil)
      elsif @sel.selected? || @sel.expanded?
        program=@sel.index>=0 ? @items[@sel.index] : nil
        next if program==nil
        if @category==nil
          change_view(program, reset_selection: true)
        elsif @category==:authors && @author==nil
          change_view(:authors, program, reset_selection: true)
        else
          activate_program(program)
        end
      end
    end
    $scene=Scene_Main.new if $scene==self
  end

  def category_labels
    labels = {
      updates: p_("Programs", "Available updates"),
      installed: p_("Programs", "Installed programs"),
      featured: p_("Programs", "Featured programs"),
      popular: p_("Programs", "Most installed programs"),
      recent: p_("Programs", "Recently updated programs"),
      authors: p_("Programs", "Programs by author")
    }
    labels[:publications] = p_("Programs", "My publications") unless @publication_index.empty?
    labels
  end

  def program_list?
    @category!=nil && (@category!=:authors || @author!=nil)
  end

  def remember_selection
    return if @sel==nil
    item=@items[@sel.index] if @sel.index>=0
    @positions[[@category, @author]]={
      key: selection_key(item), index: @sel.index,
      column: @sel.is_a?(TableBox) ? @sel.column : 0
    }
  end

  def selection_key(program)
    return program if program==nil || program.is_a?(String) || program.is_a?(Symbol)
    uuid=program_uuid(program)
    uuid=="" ? program.path.to_s : uuid
  end

  def change_view(category, author=nil, reset_selection: false)
    remember_selection
    @category, @author=category, author
    @positions[[@category, @author]]&.merge!(key: nil, index: 0) if reset_selection
    build_view
  end

  def build_view(announce_header: false)
    labels=category_labels
    @category=nil if @category==:publications && !labels.key?(:publications)
    if @category==nil
      labels.delete(:updates) if available_updates.empty?
      @items=labels.keys
      options=labels.values
      header=p_("Programs", "Program centre")
    elsif @category==:authors && @author==nil
      @items=visible_server_programs.map{|program|server_program_author(program)}.reject(&:empty?).uniq.polsort
      options=@items
      header=labels[:authors]
    else
      @items=category_programs
      header=@author==nil ? labels[@category] : p_("Programs", "Programs by %{author}")%{author: @author}
    end
    position=@positions[[@category, @author]]||{}
    index=@items.find_index{|item|selection_key(item)==position[:key]}
    index||=[[position[:index].to_i, @items.size-1].min, 0].max
    empty=if @category==:installed
      p_("Programs", "No programs installed.")
    elsif !@catalogue_available && @branches.empty?
      p_("Programs", "The program catalogue is unavailable.")
    elsif @category==:updates
      p_("Programs", "No updates available.")
    else
      p_("Programs", "No programs available.")
    end
    if program_list?
      @sel=TableBox.new(
        [p_("Programs", "Name"), p_("Programs", "Description"), p_("Programs", "Installed version"),
          p_("Programs", "Latest version"), p_("Programs", "Active installations"), p_("Programs", "Author"),
          p_("Programs", "Status"), p_("Programs", "Branch")],
        @items.map{|program|program_row(program)}, index: index, column: position[:column].to_i,
        header: header, empty_label: empty, quiet: true
      )
      @items.each_with_index do |program, row|
        installed=installed_program_for(program)
        if installed==nil
          @sel.set_row_status(row, "listbox_itemfuture", p_("Programs", "not installed")+":", p_("Programs", "not installed"))
        elsif update_available?(installed, remote_program_for(program))
          @sel.set_row_status(row, "listbox_itemnew", p_("Programs", "Update available")+":", p_("Programs", "Update available"))
        end
      end
    else
      @sel=ListBox.new(options, index: index, header: header, empty_label: empty, quiet: true)
    end
    @sel.bind_context{|menu|context(menu)}
    @refresh=false
    if announce_header
      @sel.focus
    elsif @items.empty?
      alert(empty, false)
    else
      @sel.sayoption
    end
  end

  def refresh_programs
    programs=fetch_server_programs
    @installed=Programs.local_entries
    @catalogue_available=programs!=nil
    set_catalogue(programs || [])
    @refresh=true
    @catalogue_available
  end

  def set_catalogue(programs)
    @catalogue = programs.select { |app| installable_branch?(app) }.group_by { |app| program_uuid(app) }
    @branches = @catalogue.transform_values { |apps| apps.select { |app| remote_program_api_compatible?(app) } }
    changes = {}
    @installed.each do |installed|
      next unless installed.installation_source == "server" && installed.branch
      uuid = program_uuid(installed)
      next if @catalogue.fetch(uuid, []).any? { |app| app.branch == installed.branch }
      changes[uuid] = installed.branch if branch_options(installed).any? { |app| app.branch.nil? }
    end
    if Programs.restore_default_branches(changes)
      @installed.each do |installed|
        next unless changes.key?(program_uuid(installed)) && changes[program_uuid(installed)] == installed.branch
        installed.branch = installed.release_id = nil
      end
    end
  end

  def installable_branch?(app)
    return false unless remote_program_platform_compatible?(app)
    return build_id_present?(app.build_id) || !app.version.to_s.empty? if app.release_id.nil? && app.branch.nil?

    app.release_id.to_i > 0 && build_id_present?(app.build_id)
  end

  def branch_options(program)
    @branches.fetch(program_uuid(program), [])
  end

  def branch_preferences
    @branch_preferences ||= LocalConfig[branch_preferences_key, type: :hash]
  end

  def branch_preferences_key
    "ProgramBranches:#{Session.name.to_s.downcase}"
  end

  # For new installs, a saved choice wins. Lower numbers take precedence (default branch 0, others 1-255).
  # A tie for the lowest number returns nil so the user can choose from all compatible builds.
  def preferred_branch(options)
    return options.first if options.size <= 1

    preference = branch_preferences[program_uuid(options.first)]
    chosen = options.find { |app| app.branch == preference }
    return chosen if chosen

    best = options.min_by(&:branch_priority)
    best if options.one? { |app| app.branch_priority == best.branch_priority }
  end

  def remote_program_for(program)
    options = branch_options(program)
    installed = installed_program_for(program)
    return preferred_branch(options) unless installed

    options.find { |app| app.branch == installed.branch }
  end

  def branch_status(installed)
    return p_("Programs", "Choose a branch") unless installed
    return p_("Programs", "Branch unavailable. Updates paused.") if installed.installation_source == "server"

    p_("Programs", "Local program")
  end

  def branch_name(app)
    return app.branch_name.empty? ? p_("Programs", "Default") : app.branch_name if app.branch.nil?
    return app.branch if app.branch_name.empty? || app.branch_name == app.branch

    "#{app.branch_name} (#{app.branch})"
  end

  def branch_label(installed, remote)
    return p_("Programs", "Local installation") if installed&.branch == "local"
    name = remote ? branch_name(remote) : installed&.branch
    return branch_status(installed) unless name

    p_("Programs", "Branch %{name}") % { name: name }
  end

  def same_installed_release?(installed, remote)
    return false if installed.branch == "local" && remote.sha256.to_s.empty?

    Programs.same_release?(remote, installed.package_sha256, installed.release_id)
  end

  def choose_branch(options, current = nil, installed: nil)
    return options.first if options.size <= 1
    labels = options.map do |app|
      name = branch_name(app)
      if installed&.branch == "local"
        action = same_installed_release?(installed, app) ? p_("Programs", "Track %{branch}") : p_("Programs", "Switch to %{branch}")
        name = action % { branch: name }
      end
      [name, app.version, app.branch_description].reject { |s| s.to_s.empty? }.join(", ")
    end
    index = selector(labels, header: p_("Programs", "Choose a branch for %{name}") % { name: options.first.name },
      start_index: options.index(current) || 0, cancel_index: -1)
    options[index] if index >= 0
  end

  def confirm_branch_change(installed, chosen, same_release:)
    message = if installed.branch == "local" && same_release
      p_("Programs", "Track updates for %{name} on branch %{branch} without reinstalling?")
    elsif installed.branch == "local" && installed.version == chosen.version
      p_("Programs", "Replace the local installation of %{name} %{version} with the package from branch %{branch}? This may install an older build.")
    else
      p_("Programs", "Switch %{name} from version %{old} to %{version} on branch %{branch}? This may install an older version.")
    end
    confirm(message % { name: chosen.name, old: installed.version, version: chosen.version, branch: branch_name(chosen) })
  end

  def change_branch(program, options)
    installed = installed_program_for(program)
    current = remote_program_for(program)
    chosen = choose_branch(options, current, installed: installed)
    return if !chosen || (installed && chosen == current && installed.branch == chosen.branch)

    if installed
      same_release = same_installed_release?(installed, chosen)
      return unless confirm_branch_change(installed, chosen, same_release:)
      if same_release
        return unless confirm_unverified_program_install(chosen)
        Programs.switch_installed_branch(installed, chosen)
      else
        return unless install_remote_program(chosen, switching: true)
      end
    end
    # Only an explicit choice overrides publication priorities on future installs.
    if options.size > 1
      branch_preferences[program_uuid(chosen)] = chosen.branch
      LocalConfig[branch_preferences_key] = branch_preferences
    end
    @refresh = true
  rescue StandardError => error
    show_program_install_error(error)
  end

  def visible_server_programs
    representatives = @catalogue.values.map { |options| remote_program_for(options.first) || options.first }
    filter_server_programs(representatives)
  end

  def published_programs
    @publication_index.map do |uuid, entry|
      options = @branches.fetch(uuid, [])
      preferred_branch(options) || options.first || @catalogue[uuid]&.first || EltenLink::Apps.package_from(
        "id" => uuid, "name" => entry["filename"] || uuid, "owner" => entry["owner"])
    end
  end

  def category_programs
    programs=case @category
    when :installed
      @installed
    when :updates
      available_updates.map(&:first)
    when :publications
      published_programs
    when :featured
      visible_server_programs.select(&:recommended)
    when :authors
      visible_server_programs.select{|program|server_program_author(program)==@author}
    else
      visible_server_programs
    end
    programs=programs.sort_by do |program|
      name=EltenSystemHelpers.locale_sort_key(program.name.to_s)
      case @category
      when :popular
        count=program.active_installations
        [count==nil ? 1 : 0, -count.to_i, name, program_uuid(program)]
      when :recent
        [-program.update_time.to_i, name, program_uuid(program)]
      else
        [name, program_uuid(program)]
      end
    end
    programs.map{|program|installed_program_for(program)||program}
  end

  def program_row(program)
    installed=installed_program_for(program)
    remote=remote_program_for(program)
    latest=if remote!=nil
      remote.version.to_s if installed==nil || update_available?(installed, remote)
    elsif @catalogue_available
      branch_status(installed) if installed
    else
      p_("Programs", "Catalogue unavailable")
    end
    branch = if !installed && branch_options(program).empty?
      p_("Programs", "No branch available for installation.")
    else
      branch_label(installed, remote)
    end
    [program.name.to_s, (remote||program).description.to_s, installed&.version&.to_s, latest,
      branch_options(program).first&.active_installations, server_program_author(remote||program),
      installed!=nil ? status_label(installed) : p_("Programs", "not installed"), branch]
  end

  def activate_program(program)
    installed=installed_program_for(program)
    remote=remote_program_for(program)
    return show_program_details(program) if !installed && branch_options(program).empty?
    remote ||= choose_branch(branch_options(program)) unless installed
    return if !installed && !remote
    if remote!=nil && (installed==nil || update_available?(installed, remote))
      @refresh=true if install_remote_program(remote)
    elsif openable_program?(installed)
      open_program(installed)
    else
      show_program_details(program)
    end
  end

  def openable_program?(program)
    program_class=program_scene_class(program)
    program_class!=nil && !program_class.hidden?
  end

  def open_program(program)
    program_class=program_scene_class(program)
    return if program_class==nil || program_class.hidden?
    insert_scene(program_class.new, true)
    @refresh=true
  end

  def context(menu)
    program=@items[@sel.index] if program_list? && @sel.index>=0
    if program!=nil
      installed=installed_program_for(program)
      remote=remote_program_for(program)
      menu.option(p_("Programs", "Open")) { open_program(installed) } if openable_program?(installed)
      options = branch_options(program)
      if options.size > 1
        menu.option(p_("Programs", "Change branch")) { change_branch(program, options) }
      elsif installed && !remote && options.one?
        action = if installed.branch != "local"
          p_("Programs", "Reinstall")
        elsif same_installed_release?(installed, options.first)
          p_("Programs", "Track server version")
        else
          p_("Programs", "Switch to server version")
        end
        menu.option(action) { change_branch(program, options) }
      end
      if remote || (!installed && !options.empty?)
        action=if installed==nil
          p_("Programs", "Install")
        elsif update_available?(installed, remote)
          p_("Programs", "Update")
        else
          p_("Programs", "Reinstall")
        end
        menu.option(action) { @refresh=true if install_remote_program(remote || choose_branch(options)) }
      end
      menu.option(p_("Programs", "Details")) { show_program_details(program) }
      installed_context(menu, installed) if installed
      publication_context(menu, program)
    end
    if Session.logged?
      menu.option(p_("Programs", "Publish a new program"), nil, "n") { manage_publication(:new) }
    end
    menu.option(p_("Programs", "Install from file"), nil, "I") { install_from_file }
    menu.option(p_("Programs", "Check for updates")) { check_updates }
    server_program_language_filter_menu(menu) { @refresh=true }
    menu.option(p_("Programs", "Refresh"), nil, "r") { refresh_programs }
  end

  def publication_context(menu, program)
    uuid = program_uuid(program)
    entry = @publication_index[uuid]
    return unless entry

    if entry["publish"]
      menu.option(p_("Programs", "Publish a new version"), nil, "p") { manage_publication(:publish, uuid) }
    end
    menu.option(p_("Programs", "Branches")) { manage_publication(:branches, uuid) }
    if entry["owner"] == Session.name
      menu.option(p_("Programs", "Program access")) { manage_publication(:users, uuid) }
      menu.option(p_("Programs", "Collaborators")) { manage_publication(:team, uuid) }
      if entry["delete_revision"]
        menu.option(p_("Programs", "Remove this program from the server")) do
          remove_publication(uuid, program.name, entry["delete_revision"])
        end
      end
    end
    menu.option(p_("Programs", "Copy UUID")) do
      Clipboard.text = uuid
      alert(_("Copied"))
    end
  end

  def remove_publication(uuid, name, revision)
    question = p_("Programs", "Remove %{name} from the server? This cannot be undone. Installed copies will be kept.")
    return unless confirm(question % { name: name })

    EltenLink::Apps.delete_publication(elten_link, uuid, revision: revision)
    alert(p_("Programs", "Program removed from the server."))
    refresh_programs
  rescue EltenLink::Error => error
    alert(p_("Programs", "Cannot remove the program from the server. %{error}") % { error: error.message })
    refresh_programs if Publications::RELOAD_ERRORS.include?(error.code)
  end

  def manage_publication(action, uuid = nil)
    if Publications.new.run(action, uuid)
      refresh_programs
    else
      @refresh = true
    end
  end

  def installed_context(menu, program)
    program_class = program_scene_class(program)
    if program_class != nil && Programs.runtime_registered?(program_class.app_runtime)
      if program_class.respond_to?(:program_settings)
        menu.option(p_("Programs", "Settings")) { invoke_program_action(program, :program_settings) }
      end
      if program_class.respond_to?(:program_changelog)
        menu.option(p_("Programs", "Changelog")) { show_program_changelog(program) }
      end
    end
    if program_loaded?(program)
      menu.option(p_("Programs", "Unload")) {
        case selector([p_("Programs", "Unload for this session only"), p_("Programs", "Unload and do not load automatically"), _("Cancel")], header: p_("Programs", "Unload program %{name}")%{name: program.name}, cancel_index: 2)
        when 0
          unload_program_entry(program)
        when 1
          unload_program_always(program)
        end
      }
    elsif program_loadable?(program)
      menu.option(p_("Programs", "Load")) { load_program_entry(program) }
      if program.registered
        menu.option(p_("Programs", "Unload always")) {
          confirm(p_("Programs", "Keep program %{name} disabled?")%{name: program.name}) { unload_program_always(program) }
        }
      end
    end
    menu.option(p_("Programs", "Uninstall"), nil, :del) {
      case selector([p_("Programs", "Uninstall program"), p_("Programs", "Remove program and data"), _("Cancel")], header: p_("Programs", "What do you want to do with %{name}?")%{name: program.name}, cancel_index: 2, flags: 1)
      when 0
        confirm(p_("Programs", "Uninstall the program %{name}? The program data will be kept.")%{name: program.name}) {
          remove_program_entry(program, remove_data: false)
          alert(p_("Programs", "Program uninstalled."))
          @refresh=true
        }
      when 1
        confirm(p_("Programs", "Remove the program %{name} and all its data?")%{name: program.name}) {
          remove_program_entry(program, remove_data: true)
          alert(p_("Programs", "Program and data removed."))
          @refresh=true
        }
      end
    }
    program_class=program_scene_class(program)
    if program_class!=nil && !program_class.hidden?
      menu.option(p_("Programs", "Add this program to quick actions"), nil, "q") {
        if QuickActions.create(program_class, program.name.to_s+" (#{p_("Programs", "Program")})")
          alert(p_("Programs", "Program added to quick actions"), false)
        else
          alert(_("Error"))
        end
      }
    end
  end

     def program_loaded?(program)
       program!=nil && program.respond_to?(:status) && program.status==:loaded
     end

     def program_loadable?(program)
       return false if program==nil || !program.respond_to?(:status)
       return false if program.status==:loaded
       return false if program.respond_to?(:id) && program.id.to_s==""
       program.status==:not_loaded
     end

     def load_program_entry(program)
       entry=program_realpath(program)
       if entry==nil || entry==""
         alert(p_("Programs", "Program could not be loaded."))
         return false
       end
       if Programs.load_sig(entry)
         setlocale(Configuration.language)
         alert(p_("Programs", "Program loaded."))
         @refresh=true
         true
       else
         alert(p_("Programs", "Program could not be loaded."))
         false
       end
     end

     def unload_program_entry(program)
       entry=program_realpath(program)
       if entry==nil || entry==""
         alert(p_("Programs", "Program could not be unloaded."))
         return false
       end
       if Programs.delete(entry)
         alert(p_("Programs", "Program unloaded."))
         @refresh=true
         true
       else
         alert(p_("Programs", "Program is not loaded."))
         false
       end
     end

     def unload_program_always(program)
       entry=program_realpath(program)
       if entry==nil || entry==""
         alert(p_("Programs", "Program could not be unloaded."))
         return false
       end
       Programs.set_entry_loaded(entry,false)
       Programs.delete(entry) if program_loaded?(program)
       alert(p_("Programs", "Program disabled."))
       @refresh=true
       true
     end

  def invoke_program_action(program, action)
    program_class = program_scene_class(program)
    return if program_class == nil || !program_class.respond_to?(action)
    runtime = program_class.app_runtime
    return if !Programs.runtime_registered?(runtime)
    begin
      Programs.with_runtime(runtime) do
        result = program_class.public_send(action)
        yield(result) if block_given?
      end
    rescue StandardError, ScriptError => error
      Programs.report_execution_error(program_class, error, runtime: runtime)
    end
    @sel.focus if $scene.equal?(self)
  end

  def show_program_changelog(program)
    invoke_program_action(program, :program_changelog) do |text|
      if text != nil && !text.is_a?(String)
        raise Programs::ProgramError, "program_changelog must return a String or nil"
      end
      if text == nil || text.strip.empty?
        alert(p_("Programs", "No changelog available."))
      else
        display_text(text, header: p_("Programs", "Changelog: %{name}") % {name: program.name}, markdown: true)
      end
    end
  end

  def show_program_details(program)
    installed=installed_program_for(program)
    remote=remote_program_for(program)
    if !installed && branch_options(program).empty?
      lines = [program.name, server_program_author(program), program_uuid(program),
        p_("Programs", "No branch available for installation.")]
      return display_text(lines.join("\n"), header: p_("Programs", "Program details"))
    end
    lines=[
      p_("Programs", "Name: %{name}")%{name: program.name.to_s},
      p_("Programs", "Author: %{author}")%{author: server_program_author(remote||program)},
      p_("Programs", "UUID: %{uuid}")%{uuid: program_uuid(program)},
      p_("Programs", "Build ID: %{build}")%{build: program.build_id.to_s},
      p_("Programs", "Elten API: %{version}")%{version: program.elten_api_version.to_s},
      p_("Programs", "Platforms: %{platforms}")%{platforms: Array(program.platforms).join(", ")},
      p_("Programs", "Size: %{size}")%{size: format_size(program.size)}
    ]
    lines << branch_label(installed, remote)
    lines << remote.branch_description if remote && !remote.branch_description.empty?
    description=(remote||program).description.to_s
    lines.push(p_("Programs", "Description: %{description}")%{description: description}) unless description.empty?
    if remote!=nil
      lines.push(p_("Programs", "Latest version: %{version}")%{version: remote.version.to_s})
      lines.push(p_("Programs", "Creation time: %{time}")%{time: format_registry_time(remote.creation_time)})
      lines.push(p_("Programs", "Last update: %{time}")%{time: format_registry_time(remote.update_time)})
      count=remote.active_installations
      lines.push(p_("Programs", "Active installations (last 7 days): %{count}")%{count: count==nil ? p_("Programs", "Unknown") : count})
    elsif @catalogue_available
      lines.push(branch_status(installed)) if installed
    else
      lines.push(p_("Programs", "The program catalogue is unavailable."))
    end
    if installed!=nil
      program=installed
      lines.push(
        p_("Programs", "Installed version: %{version}")%{version: program.version.to_s},
        p_("Programs", "Installation: %{type}")%{type: installation_label(program)},
        p_("Programs", "Installed from: %{source}")%{source: installation_source_label(program)},
        p_("Programs", "Status: %{status}")%{status: status_label(program)}
      )
      lines.push(p_("Programs", "Installation time: %{time}")%{time: format_registry_time(program.installation_time)}) if program.installation_time.to_i>0
      lines.push(p_("Programs", "Local update time: %{time}")%{time: format_registry_time(program.update_time)}) if program.update_time.to_i>0
      lines.push(p_("Programs", "Folder ID: %{id}")%{id: program_storage_id(program)})
      lines.push(p_("Programs", "Loaded at startup: %{loaded}")%{loaded: program.registry_loaded ? p_("Programs", "yes") : p_("Programs", "no")})
      lines.push(p_("Programs", "Entry: %{path}")%{path: program.realpath.to_s})
      lines.push(p_("Programs", "Path: %{path}")%{path: program_file_path(program)})
      lines.push(p_("Programs", "Source: %{path}")%{path: program_source_path(program)})
      lines.push(p_("Programs", "Data path: %{path}")%{path: program_data_path(program)})
      lines.push(p_("Programs", "Cache path: %{path}")%{path: program_cache_path(program)})
      if program.signature_info.is_a?(Hash)
        lines.push(p_("Programs", "Signed by: %{subject}")%{subject: program.signature_info[:subject].to_s})
        lines.push(p_("Programs", "Signature fingerprint: %{fingerprint}")%{fingerprint: program.signature_info[:fingerprint].to_s})
      end
      lines.push(p_("Programs", "Error: %{error}")%{error: program.error.to_s}) if program.error.to_s!=""
    end
    input_text(p_("Programs", "Program details"), flags: EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly, text: lines.join("\n"), escapable: true)
  end

     def program_realpath(program)
       entry=program.respond_to?(:realpath) ? program.realpath.to_s : ""
       if entry==""
         found=Programs.installed_entry_for_id(program_uuid(program)) if program_uuid(program)!=""
         entry=found.realpath.to_s if found!=nil
       end
       entry
     end

     def program_file_path(program)
       entry=program_realpath(program)
       entry=="" ? "" : EltenPath.join(Dirs.apps,entry)
     end

     def program_source_path(program)
       path=program.respond_to?(:source_path) ? program.source_path.to_s : ""
       return path if path!=""
       file=program_file_path(program)
       return "" if file==""
       if File.file?(file)
         file
       elsif program.respond_to?(:main) && program.main.to_s!=""
         EltenPath.join(file,program.main.to_s)
       else
         file
       end
     end

     def program_data_path(program)
       id=program_storage_id(program)
       id=="" ? "" : EltenPath.join(Programs.apps_data_root,id)
     end

     def program_cache_path(program)
       id=program_storage_id(program)
       id=="" ? "" : EltenPath.join(Programs.apps_cache_root,id)
     end

     def program_storage_id(program)
       return program.storage_id.to_s if program.respond_to?(:storage_id) && program.storage_id.to_s!=""
       entry=program_realpath(program)
       entry.to_s=="" ? "" : Programs.entry_storage_id(entry)
     end

     def installation_label(program)
       case program.install_type
       when :signed_application_bundle
         p_("Programs", "signed application bundle")
       when :application_bundle
         p_("Programs", "application bundle")
       when :code_file
         p_("Programs", "code file")
       when :legacy
         p_("Programs", "legacy format")
       when :incompatible
         p_("Programs", "incompatible")
       else
         p_("Programs", "unknown")
       end
     end

     def installation_source_label(program)
       source=program.respond_to?(:installation_source) ? program.installation_source.to_s : ""
       case source
       when "server"
         p_("Programs", "server")
       when "file"
         p_("Programs", "file")
       when "autodetected", ""
         p_("Programs", "autodetection")
       else
         source
       end
     end

     def format_registry_time(value)
       time=value.to_i
       return "" if time<=0
       Time.at(time).strftime("%Y-%m-%d %H:%M:%S")
     rescue Exception
       value.to_s
     end

     def status_label(program)
       case program.status
       when :loaded
         p_("Programs", "loaded")
       when :not_loaded
         p_("Programs", "not loaded")
       when :unsupported_platform
         p_("Programs", "unsupported platform")
       when :developer_mode_only
         p_("Programs", "developer mode only")
       when :not_signed
         p_("Programs", "not signed")
       when :legacy
         p_("Programs", "unsupported legacy format")
       when :incompatible
         p_("Programs", "incompatible")
       when :invalid
         p_("Programs", "invalid")
       else
         program.status.to_s
       end
     end

     def server_program_author(program)
       if program.respond_to?(:owner)
         uploader=program.owner.to_s
         return uploader if uploader!=""
       end
       program.respond_to?(:author) ? program.author.to_s : ""
     end

     def server_program_language_filter
       mode=LocalConfig[PROGRAM_LANGUAGE_FILTER_KEY, PROGRAM_LANGUAGE_FILTER_KNOWN_OR_ENGLISH, type: :string]
       [PROGRAM_LANGUAGE_FILTER_KNOWN_OR_ENGLISH, PROGRAM_LANGUAGE_FILTER_KNOWN, PROGRAM_LANGUAGE_FILTER_ALL].include?(mode) ? mode : PROGRAM_LANGUAGE_FILTER_KNOWN_OR_ENGLISH
     end

     def filter_server_programs(programs)
       mode=server_program_language_filter
       return Array(programs) if mode==PROGRAM_LANGUAGE_FILTER_ALL
       known=Session.languages.to_s.split(",").filter_map{|language|normalize_server_program_language(language)}.uniq
       known.push("en") if mode==PROGRAM_LANGUAGE_FILTER_KNOWN_OR_ENGLISH && !known.include?("en")
       Array(programs).select do |program|
         installed_program_for(program)!=nil || !(server_program_languages(program)&known).empty?
       end
     end

     def server_program_languages(program)
       languages=[]
       if program.respond_to?(:supported_languages)
         languages.concat(Array(program.supported_languages))
       end
       languages.push(program.main_language) if program.respond_to?(:main_language)
       languages.filter_map{|language|normalize_server_program_language(language)}.uniq
     end

     def normalize_server_program_language(language)
       match=/\A([a-zA-Z]{2})(?:[-_][a-zA-Z]{2})?\z/.match(language.to_s.strip)
       match==nil ? nil : match[1].downcase
     end

     def server_program_language_filter_menu(menu, &on_change)
       menu.submenu(p_("Programs", "Language filter")) do |submenu|
         [
           [PROGRAM_LANGUAGE_FILTER_KNOWN_OR_ENGLISH, p_("Programs", "Hide programs in foreign languages except English")],
           [PROGRAM_LANGUAGE_FILTER_KNOWN, p_("Programs", "Hide all programs in unknown languages")],
           [PROGRAM_LANGUAGE_FILTER_ALL, p_("Programs", "Show all programs, including those in unknown languages")]
         ].each do |mode,label|
           submenu.option(label) do
             LocalConfig[PROGRAM_LANGUAGE_FILTER_KEY]=mode
             on_change.call if on_change!=nil
           end
         end
       end
     end

     def self.request_automatic_update_check(session = [Session.name, Session.token])
       return unless Session.logged? && session == [Session.name, Session.token]
       if @automatic_update_session != session
         cancel_automatic_update_check
         @automatic_update_session = session
       end
       unless automatic_updates_enabled?(session)
         cancel_automatic_update_check
         return
       end
       downloading = @automatic_update_download && !@automatic_update_download.token.cancelled?
       @automatic_update_requested = true unless @automatic_update_task || downloading || !Array(@automatic_update_programs).empty?
     end

     def self.cancel_automatic_update_check
       @automatic_update_task&.cancel
       @automatic_update_task = nil
       @automatic_update_snapshots = nil
       @automatic_update_download&.token&.cancel
       @automatic_update_programs = []
       @automatic_update_requested = false
     end

     def self.stop_automatic_updates
       cancel_automatic_update_check
       download = @automatic_update_download
       if download
         thread = download.thread
         if thread && !thread.join(1)
           thread.kill
           thread.join
         end
         cleanup_automatic_update_download
       end
       @automatic_update_session = nil
     end

     def self.automatic_updates_enabled?(session)
       Session.logged? && session == [Session.name, Session.token] &&
         load_configuration_boolean("Updates", "AutoUpdatePrograms", false)
     end

     def self.automatic_updates_ready?(session)
       automatic_updates_enabled?(session) && Thread.current == $mainthread && $currentthread == $mainthread &&
         !$scene.is_a?(Scene_Programs) && ([$scene] + Array($scenes)).none? { |scene| scene.is_a?(Program) || Programs.runtime_for(scene) != nil } &&
         Programs.current_runtime == nil &&
         !modal_interaction_active? && !call_window_active? && !scene_restart_requested?
     end

     def self.finish_automatic_update_check
       return if @automatic_update_processing
       @automatic_update_processing = true
       begin
         cancel_automatic_update_check unless automatic_updates_enabled?(@automatic_update_session)
         if (download = @automatic_update_download)
           return if download.thread.alive?
           current = !download.token.cancelled? && automatic_updates_enabled?(download.session)
           return if current && !automatic_updates_ready?(download.session)
           begin
             new.install_automatic_update(download) if current
           ensure
             cleanup_automatic_update_download
           end
           return
         end
         return unless automatic_updates_ready?(@automatic_update_session)
         if @automatic_update_task
           outcome = @automatic_update_task.take
           return unless outcome
           @automatic_update_task = nil
           snapshots = @automatic_update_snapshots
           @automatic_update_snapshots = nil
           if outcome.error
             Log.warning("Automatic program update check failed: #{outcome.error.message}")
             return
           end
           @automatic_update_programs = new.automatic_program_updates(outcome.value, snapshots)
         elsif !Array(@automatic_update_programs).empty?
           program, snapshot = @automatic_update_programs.shift
           start_automatic_update_download(program, snapshot) if new.automatic_update_snapshot(program) == snapshot
         elsif @automatic_update_requested
           @automatic_update_requested = false
           @automatic_update_snapshots = new.automatic_program_snapshots
           @automatic_update_task = EltenAPI::Tasks.start do |token|
             EltenLink::Apps.list(EltenLink::Client.new, os: Programs.platform_target, branches: true, cancellation_token: token)
           end
         end
       rescue EltenAPI::Tasks::Busy => error
         Log.warning("Cannot start program update check: #{error.message}")
       ensure
         @automatic_update_processing = false
       end
     end

     def self.start_automatic_update_download(program, installed_snapshot)
       token = EltenAPI::Tasks::CancellationToken.new
       directory = Dir.mktmpdir(["elten-program-", ""], Dirs.temp)
       download = AutomaticUpdateDownload.new(@automatic_update_session, program, installed_snapshot, directory, nil, token)
       @automatic_update_download = download
       download.file = EltenPath.join(directory, Programs.remote_package_filename(program))
       download.thread = EltenLink::Client.new.e_download_file(EltenLink::Apps.package_url(program), download.file,
         headers: EltenLink::Apps.download_headers(program), cancellation_token: token) do |result, _data|
         download.succeeded = true if result.is_a?(Integer)
       end
     rescue StandardError => error
       Log.warning("Automatic program download failed: #{error.class}: #{error.message}")
       cleanup_automatic_update_download
       NotificationGroups.program_update_failed(program, installed_snapshot.first)
     end

     def self.cleanup_automatic_update_download
       download = @automatic_update_download
       return if download == nil || download.thread&.alive?
       begin
         FileUtils.remove_entry(download.directory) if File.directory?(download.directory)
       rescue StandardError => error
         Log.warning("Automatic program package cleanup failed: #{error.class}: #{error.message}")
       ensure
         @automatic_update_download = nil
       end
     end

     def automatic_program_snapshots
       Programs.local_entries.each_with_object({}) do |installed, snapshots|
         next if installed.installation_source != "server" || program_uuid(installed) == ""
         snapshots[program_uuid(installed)] = automatic_program_snapshot(installed)
       end
     end

     def automatic_program_snapshot(installed)
       [normalize_build_id(installed.build_id), installed.version.to_s, installed.installation_source, installed.realpath.to_s,
         installed.branch, installed.release_id]
     end

     def automatic_program_updates(programs, snapshots)
       @installed = Programs.local_entries.select do |entry|
         snapshots[program_uuid(entry)] == automatic_program_snapshot(entry)
       end
       set_catalogue(programs)
       available_updates.map { |installed, remote| [remote, automatic_program_snapshot(installed)] }
     end

     def automatic_update_snapshot(program)
       @installed = Programs.local_entries
       installed = installed_program_for(program)
       return unless installed != nil && installed.installation_source == "server" && update_available?(installed, program)
       automatic_program_snapshot(installed)
     end

     def install_automatic_update(download)
       return unless automatic_update_snapshot(download.program) == download.installed_snapshot
       unless download.succeeded && File.file?(download.file)
         Log.warning("Automatic program download failed for #{download.program.name}")
         NotificationGroups.program_update_failed(download.program, download.installed_snapshot.first)
         return
       end
       installed = Programs.install_package(download.file, preferred_program: download.program, installation_source: "server")
       NotificationGroups.program_updated(download.program)
       setlocale(Configuration.language)
       Log.info("Automatically updated program #{download.program.name}")
     rescue StandardError, ScriptError => error
       Log.warning("Automatic program installation failed: #{error.class}: #{error.message}")
       NotificationGroups.program_update_failed(download.program, download.installed_snapshot.first) unless installed
     end

     def check_updates
       return unless refresh_programs
       updates=available_updates
       if updates.empty?
         alert(p_("Programs", "All installed programs are up to date."))
         return
       end
       lines=[p_("Programs", "Updates available:"), ""]
       updates.each do |installed, remote|
         lines.push("#{remote.name} #{installed.version} -> #{remote.version}")
       end
       lines.push("", p_("Programs", "Do you want to update all programs now?"))
       confirm(lines.join("\n")) { install_updates(updates) }
     end

     def install_updates(updates)
       token = EltenAPI::Tasks::CancellationToken.new
       failed=[]
       updates.each do |_installed, remote|
         if install_remote_program(remote, ask: false, cancellation_token: token)
           @refresh=true
         elsif token.cancelled?
           alert(p_("Programs", "Installation cancelled."))
           return
         else
           failed.push(remote.name)
         end
       end
       if failed.empty?
         alert(p_("Programs", "Updates installed."))
       else
         alert(p_("Programs", "Some updates could not be installed: %{names}")%{:names=>failed.join(", ")})
       end
     end

     def fetch_server_programs
       @publication_index = {}
       EltenLink::Apps.list(elten_link, os: Programs.platform_target, branches: true) do |index|
         @publication_index = index if Session.logged?
       end
     rescue EltenLink::Error => e
       Log.warning("Apps list failed: #{e.message}")
       alert(p_("Programs", "The list of programs could not be loaded."))
       nil
     end

     def available_updates
       updates=[]
       @installed.each do |installed|
         next if program_uuid(installed)==""
         remote=remote_program_for(installed)
         updates.push([installed,remote]) if remote!=nil && update_available?(installed,remote)
       end
       updates
     end

     def update_available?(installed, remote)
       return false if installed==nil || remote==nil || installed.branch != remote.branch
       return false if !remote_program_api_compatible?(remote) || !remote_program_platform_compatible?(remote)
       if installed.respond_to?(:build_id) && remote.respond_to?(:build_id) && build_id_present?(installed.build_id) && build_id_present?(remote.build_id)
         normalize_build_id(installed.build_id)!=normalize_build_id(remote.build_id)
       else
         installed.version.to_s!=remote.version.to_s
       end
     end

     def normalize_build_id(value)
       return nil if value == nil

       text=value.to_s.strip
       return nil if text=="" || text=="0"

       text
     end

     def build_id_present?(value)
       normalize_build_id(value)!=nil
     end

     def remote_program_platform_compatible?(program)
       targets = ["all", "universal", "*", Programs.platform_family, Programs.platform_target]
       Array(program.platforms).any? { |platform| targets.include?(platform.to_s.strip.downcase) }
     end

     def remote_program_api_compatible?(program)
       program!=nil && program.respond_to?(:elten_api_version) && Programs.api_version_compatible?(program.elten_api_version)
     end

     def install_remote_program(program, ask: true, switching: false, cancellation_token: nil)
       return false if program==nil
       if !remote_program_api_compatible?(program)
         alert(p_("Programs", "This program requires Elten API %{required}. The current Elten API version is %{current}.")%{
           :required=>program.elten_api_version.to_s,
           :current=>Programs.elten_api_version
         }) if ask
         return false
       end
       if !remote_program_platform_compatible?(program)
         alert(p_("Programs", "This program does not support the current platform %{current}. Supported platforms: %{required}.")%{
           current: platform_target, required: Array(program.platforms).join(", ")
         }) if ask
         return false
       end
       updating=update_available?(installed_program_for(program), program)
       if ask && !switching
         confirmed=false
         confirm(install_details(program, format_size(program.size), nil, updating: updating)) { confirmed=true }
         return false if !confirmed
       end
       return false if !confirm_unverified_program_install(program)
       tempfile=nil
       tempdir=nil
       installed_entry=nil
       install_error=nil
       cancelled=false
       begin
         tempdir=Dir.mktmpdir(["elten-program-", ""], Dirs.temp)
         tempfile=EltenPath.join(tempdir, Programs.remote_package_filename(program))
         package_url=EltenLink::Apps.package_url(program)
         downloaded=download_file(package_url, tempfile, can_cancel: true, override: true, cancellation_token: cancellation_token,
           headers: EltenLink::Apps.download_headers(program))
         if !downloaded || !File.file?(tempfile)
           cancelled=true
         else
           installed_entry=Programs.install_package(tempfile,
             preferred_program: program, installation_source: "server")
         end
       rescue Exception => e
         Log.warning("Program installation failed: #{e.class}: #{e.message}")
         install_error=e
       ensure
         waiting_end rescue nil
         begin
           if tempdir!=nil && File.directory?(tempdir)
             FileUtils.remove_entry(tempdir)
           elsif tempfile!=nil && File.file?(tempfile)
             File.delete(tempfile)
           end
         rescue Exception => e
           Log.warning("Program package cleanup failed: #{e.class}: #{e.message}")
         end
       end
       if installed_entry!=nil
         NotificationGroups.program_updated(program) if updating || switching
         alert(p_("Programs", "Installation completed.")) if ask
         setlocale(Configuration.language)
         @update_installed=true if updating
         true
       elsif install_error!=nil
         show_program_install_error(install_error) if ask
         false
       else
         alert(p_("Programs", "Installation cancelled.")) if ask && cancelled
         false
       end
     end

     def confirm_unverified_program_install(program)
       return true if (entry = installed_program_for(program)) && entry.branch != "local"
       return true if program.respond_to?(:verified?) && program.verified? == true

       confirmed=false
       confirm(unverified_program_warning(program)) { confirmed=true }
       confirmed
     end

     def unverified_program_warning(program)
       p_("Programs", "Warning! The program %{name} was released by 3rd party developer. It will have access to your computer, including your files and data. Install programs only from publishers you trust. Do you want to continue?")%{
         :name=>program.name.to_s
       }
     end

     def install_from_file
       file=get_file(p_("Programs", "Select program package"), path: EltenPath.with_separator(Dirs.documents), save: false, extensions: [".eltsetup"])
       return if file==nil || file==""
       install_setup_file(file)
     end

     def install_setup_file(file, package_name: nil)
       if File.extname(file).downcase!=".eltsetup"
         alert(p_("Programs", "The selected file is not an Elten program package."))
         return
       end
       begin
         info=Programs.setup_package_info(file)
       rescue Exception => e
         Log.warning("Program package read failed: #{e.class}: #{e.message}")
         show_program_install_error(e)
         return
       end
       confirm(install_details(info[:manifest], format_size(info[:size]), package_name || File.basename(file))) {
         install_package_file(file, info)
       }
     end

     def install_package_file(file, info=nil)
       waiting
       installed_entry=nil
       install_error=nil
       begin
         info=Programs.setup_package_info(file) if info==nil
         installed_entry=Programs.install_package(file, info: info, installation_source: "file")
       rescue Exception => e
         Log.warning("Program local installation failed: #{e.class}: #{e.message}")
         install_error=e
       ensure
         waiting_end
       end
       if installed_entry!=nil
         alert(p_("Programs", "Installation completed."))
         setlocale(Configuration.language)
         @refresh=true
       elsif install_error!=nil
         show_program_install_error(install_error)
       else
         alert(p_("Programs", "Installation cancelled."))
       end
     end

     def install_details(program, size, package_file=nil, updating: false)
       question=updating ? p_("Programs", "Do you want to update this program?") : p_("Programs", "Do you want to install this program?")
       lines=[question, ""]
       lines << branch_label(nil, program) if program.respond_to?(:branch_name)
       lines.push(p_("Programs", "Name: %{name}")%{:name=>program.name.to_s}) if program.respond_to?(:name)
       lines.push(p_("Programs", "Description: %{description}")%{:description=>program.description.to_s}) if program.respond_to?(:description) && program.description.to_s!=""
       lines.push(p_("Programs", "Version: %{version}")%{:version=>program.version.to_s}) if program.respond_to?(:version)
       lines.push(p_("Programs", "Build ID: %{build}")%{:build=>program.build_id.to_s}) if program.respond_to?(:build_id)
       author=program.respond_to?(:owner) ? server_program_author(program) : (program.respond_to?(:author) ? program.author.to_s : "")
       lines.push(p_("Programs", "Author: %{author}")%{:author=>author}) if author!=""
       lines.push(p_("Programs", "Elten API: %{version}")%{:version=>program.elten_api_version.to_s}) if program.respond_to?(:elten_api_version)
       if program.respond_to?(:platforms)
         lines.push(p_("Programs", "Platforms: %{platforms}")%{:platforms=>Array(program.platforms).join(", ")})
       end
       lines.push(p_("Programs", "Package: %{file}")%{:file=>package_file.to_s}) if package_file!=nil && package_file.to_s!=""
       lines.push(p_("Programs", "Size: %{size}")%{:size=>size.to_s})
       lines.join("\n")
     end

     def show_program_install_error(error)
       message = program_install_error_message(error)
       if simple_program_install_error?(error)
         alert(message)
       else
         details = message.to_s.dup
         trace = if Programs.respond_to?(:clean_program_backtrace)
           Programs.clean_program_backtrace(error)
         else
           Array(error.respond_to?(:backtrace) ? error.backtrace : nil)
         end
         if trace.empty? && error.respond_to?(:cause) && error.cause
           trace = if Programs.respond_to?(:clean_program_backtrace)
             Programs.clean_program_backtrace(error.cause)
           else
             Array(error.cause.respond_to?(:backtrace) ? error.cause.backtrace : nil)
           end
         end
         if trace.size > 0
           details += "\n\n#{p_("Program", "Backtrace:")}\n#{trace.join("\n")}"
         end
         display_text(details, header: _("Error"))
       end
     end

     def simple_program_install_error?(error)
       program_install_error_cause(error, Programs::UnsupportedAPIVersionError) != nil ||
         program_install_error_cause(error, Programs::UnsupportedEltenLinkContractError) != nil ||
         program_install_error_cause(error, Programs::UnsupportedPlatformError) != nil ||
         program_install_error_cause(error, Programs::ProgramSigning::VerificationUnavailableError) != nil ||
         program_install_error_cause(error, Programs::ProgramSigning::MissingSignatureError) != nil
     end

     def program_install_error_message(error)
       if (specific=program_install_error_cause(error, Programs::UnsupportedAPIVersionError))!=nil
         return p_("Programs", "This program requires Elten API %{required}. The current Elten API version is %{current}.")%{
           :required=>specific.required,
           :current=>specific.current
         }
       end
       if (specific=program_install_error_cause(error, Programs::UnsupportedEltenLinkContractError))!=nil
         return p_("Programs", "This program requires EltenLink contract %{required}. The current contract version is %{current}.")%{
           :required=>specific.required,
           :current=>specific.current
         }
       end
       if (specific=program_install_error_cause(error, Programs::UnsupportedPlatformError))!=nil
         return p_("Programs", "This program does not support the current platform %{current}. Supported platforms: %{required}.")%{
           :current=>specific.current,
           :required=>specific.required.join(", ")
         }
       end
       if program_install_error_cause(error, Programs::ProgramSigning::VerificationUnavailableError)!=nil
         return p_("Programs", "The program package signature cannot be verified because trusted signing information is unavailable.")
       end
       if program_install_error_cause(error, Programs::ProgramSigning::MissingSignatureError)!=nil
         return p_("Programs", "The program package is not signed.")
       end
       if (specific=program_install_error_cause(error, Programs::ProgramSigning::SignatureError))!=nil
         return p_("Programs", "The program package signature could not be verified: %{reason}")%{
           :reason=>program_install_error_detail(specific)
         }
       end
       p_("Programs", "The program could not be installed: %{reason}")%{
         :reason=>program_install_error_detail(error)
       }
     end

     def program_install_error_cause(error, klass)
       current=error
       seen={}
       while current!=nil && !seen[current.object_id]
         return current if current.is_a?(klass)
         seen[current.object_id]=true
         current=current.respond_to?(:cause) ? current.cause : nil
       end
       nil
     end

     def program_install_error_detail(error)
       detail=error.respond_to?(:message) ? error.message.to_s : error.to_s
       detail=error.class.to_s if detail=="" && error!=nil
       detail.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
     rescue Exception
       p_("Programs", "Unknown error")
     end

     def format_size(size)
       size=size.to_i
       if size>1024**3
         (((size*100.0/1024**3).round)/100.0).to_s+"GB"
       elsif size>1024**2
         (((size*100.0/1024**2).round)/100.0).to_s+"MB"
       elsif size>1024
         (((size*100.0/1024).round)/100.0).to_s+"kB"
       else
         size.to_s+"B"
       end
     end

     def program_uuid(program)
       return "" if program==nil || !program.respond_to?(:id)
       program.id.to_s.downcase
     end

     def program_scene_class(program)
       uuid=program_uuid(program)
       return nil if uuid==""
       Programs.list.find{|cls| cls.respond_to?(:app_uuid) && cls.app_uuid.to_s.downcase==uuid}
     end

     def same_program?(a,b)
       aid=program_uuid(a)
       bid=program_uuid(b)
       return aid==bid if aid!="" && bid!=""
       a!=nil && b!=nil && a.path.to_s==b.path.to_s && a.author.to_s==b.author.to_s && a.name.to_s==b.name.to_s
     end

     def installed_program_for(program)
       (@installed||=Programs.local_entries).find{|entry| same_program?(entry,program)}
     end

     def remove_program_entry(program, remove_data: false)
       entry=program.respond_to?(:realpath) ? program.realpath : nil
       if entry==nil || entry==""
         found=Programs.installed_entry_for_id(program_uuid(program)) if program_uuid(program)!=""
         entry=found.realpath if found!=nil
       end
       storage_id=program_storage_id(program)
       if entry!=nil && entry!=""
         Programs.set_entry_loaded(entry,false)
         Programs.delete(entry, reason: :uninstall)
       end
       Programs.cleanup_uninstalled_program(storage_id, entry: entry, remove_data: remove_data)
     end

  end
  
class Scene_Programs::Publications
  RELOAD_ERRORS = %w[apps.publication_changed apps.program_permission_required apps.package_not_found].freeze

  def run(action, uuid = nil)
    scene = $scene
    @positions = {}
    @changed = false
    if action == :new
      new_program
    elsif load_document(uuid)
      action == :publish ? publish : go(action)
    end
    browse(scene)
    @changed
  end

  private

  def browse(scene)
    while @view && $scene == scene
      control = @view
      loop_update
      break unless $scene == scene
      next unless control == @view

      control.update
      next unless control == @view && $scene == scene
      if key_pressed?(:key_escape) || control.collapsed?
        back
      elsif (control.selected? || control.expanded?) && selected
        open_item(selected)
      end
    end
  end

  def load_document(uuid, required: true)
    @doc = Programs.publications(uuid: uuid).find { |doc| doc["uuid"] == uuid }
    if required && !@doc
      @changed = true
      @view = nil
      alert(p_("Programs", "This publication is no longer available."))
      return false
    end
    @assigned = @releases = nil
    true
  rescue EltenLink::Error, KeyError => e
    alert(p_("Programs", "Cannot load publications. %{error}") % { error: e.message })
    false
  end

  def reload
    @changed = true
    go(*@path) if load_document(@doc["uuid"]) && @view
  end

  def selected
    @items[@view.index] if @view.index >= 0
  end

  def item_key(item)
    item.is_a?(Hash) ? item.fetch("id") { item["name"] } : item
  end

  def go(*path, select: nil)
    if @view
      column = @view.is_a?(TableBox) ? @view.column : 0
      @positions[@path] = [item_key(selected), @view.index, column]
    end
    if [:team, :users].include?(path.first) && !owner?
      @changed = true
      @view = nil
      return
    end
    @access = @doc
    if path.size == 2
      @access = @doc["branches"].find { |b| b["id"] == path.last }
      path.pop unless @access && manage_access?(@access)
    end
    @path = path
    @page = path.size == 2 ? :users : path.first
    key, index, column = @positions[path]
    @preferred = select || key
    @index, @column = index.to_i, column.to_i
    build_view
    @view.bind_context { |menu| context(menu) }
    if @items.empty? || @page == :users
      @view.focus
    else
      @view.sayoption
    end
  end

  def back
    if @path.size == 2 && !@draft_form
      go(:branches)
    else
      @view = nil
    end
  end

  def show(items, header, columns: nil, empty: nil, &row)
    @items = items
    index = items.index { |item| item_key(item) == @preferred } if @positions.key?(@path) || @preferred
    index ||= @index.clamp(0, [items.size - 1, 0].max)
    options = { index: index, header: header, empty_label: empty, quiet: true }
    labels = row ? items.map(&row) : items
    @view = if columns
      TableBox.new(columns, labels, column: @column, **options)
    else
      ListBox.new(labels, **options)
    end
  end

  def build_view
    name = program_name(@doc)
    sections = { branches: p_("Programs", "Branches"),
      users: p_("Programs", "Program access"), team: p_("Programs", "Collaborators") }
    header = [name, sections[@page]].compact.join(", ")
    case @page
    when :branches
      show(@doc["branches"], header, columns: [p_("Programs", "Name"), p_("Programs", "Branch ID"),
        p_("Programs", "Version"), p_("Programs", "Build ID"), p_("Programs", "Status"),
        p_("Programs", "Platforms"), p_("Programs", "Access"), p_("Programs", "Priority")]) do |branch|
        file = release_for(branch)
        [branch["name"], branch["id"] || p_("Programs", "Default branch"), version(file), file&.dig("build_id"),
          status(branch), file && platforms(file["platforms"]), audience(branch), priority(branch).to_s]
      end
    when :users
      if @access != @doc
        header = [name, @access["name"], p_("Programs", "Branch access")].join(", ")
        header += ". " + p_("Programs", "Users also need access to the program.") if restricted?(@doc)
      end
      empty = restricted?(@access) ? p_("Programs", "No users added.") : p_("Programs", "Use the context menu to restrict access.")
      show(Array(@access["users"]), [header, audience(@access)].join(", "), empty: empty)
    when :team
      show(@doc.fetch("collaborators", []), header, empty: p_("Programs", "No collaborators."),
        columns: team_columns, &method(:team_row))
    end
  end

  def team_columns
    [p_("Programs", "User"), p_("Programs", "Publishing"), *rights.values]
  end

  def team_row(member)
    [member["name"], publishing_scope(member), *rights.keys.map { |key| member[key] ? _("Yes") : _("No") }]
  end

  def open_item(item)
    case @page
    when :branches then branch_details(item)
    when :users then usermenu(item)
    when :team then edit_member(item)
    end
  end

  def owner?
    !@doc["permissions"]
  end

  def permission?(right)
    owner? || @doc["permissions"][right]
  end

  def manage_access?(branch)
    !branch["id"].nil? && permission?("users") && branch["users"].is_a?(Array)
  end

  def publisher?(branch)
    return true if owner?

    targets = @doc["permissions"]["publish"]
    targets == "all" || targets.include?(branch["id"])
  end

  def publishable
    @doc["branches"].select { |b| b["enabled"] && publisher?(b) }
  end

  def release_for(branch)
    @releases ||= @doc["releases"].to_h { |file| [file["id"], file] }
    @releases[branch["release_id"]]
  end

  def assigned(file)
    @assigned ||= @doc["branches"].group_by { |b| b["release_id"] }
    @assigned.fetch(file["id"], [])
  end

  def assignable?(file)
    assigned(file).any? { |b| publisher?(b) }
  end

  def context(menu)
    item = selected
    case @page
    when :branches then branch_menu(menu, item)
    when :users then access_menu(menu, item)
    when :team then team_menu(menu, item)
    end
    menu.option(_("Refresh"), nil, "r") { reload } unless @draft_form
  end

  def team_menu(menu, item)
    menu.option(p_("Programs", "Add collaborator"), nil, "n") { edit_member }
    return unless item

    menu.option(p_("Programs", "Edit permissions"), nil, "e") { edit_member(item) }
    menu.option(p_("Programs", "Remove collaborator"), nil, :del) { remove_member(item) }
    menu.useroption(item["name"])
  end

  def branch_menu(menu, branch)
    if branch
      file = release_for(branch)
      if !@draft_form && publisher?(branch)
        menu.option(p_("Programs", "Publish a new version"), nil, "p") { publish(branch) } if branch["enabled"]
        release_actions(menu, branch, file)
      end
      if owner? && file
        menu.option(p_("Programs", "Withdraw version")) { set_release(choose_branches(assigned(file), branch), nil) }
      end
      if permission?("branches")
        menu.option(p_("Programs", "Edit branch"), nil, "e") { edit_branch(branch) } if branch["id"]
        menu.option(branch["enabled"] ? _("Disable") : _("Enable")) { save_branch(branch.merge("enabled" => !branch["enabled"])) }
      end
      if manage_access?(branch)
        menu.option(p_("Programs", "Branch access")) do
          go(:branches, branch["id"])
          browse($scene) if @draft_form
        end
      end
      if branch["id"]
        menu.option(p_("Programs", "Copy branch ID")) { copy(branch["id"]) }
        menu.option(p_("Programs", "Delete branch"), nil, :del) { delete_branch(branch) } if permission?("branches")
      end
    end
    menu.option(p_("Programs", "Add branch"), nil, "n") { edit_branch } if permission?("branches")
  end

  def release_actions(menu, branch, file)
    others = @doc["branches"].select { |b| b["release_id"] != branch["release_id"] && publisher?(b) }
    sources = others.select { |b| release_for(b) }
    unless sources.empty?
      menu.option(p_("Programs", "Assign version from another branch")) { pick_source(branch, sources) }
    end
    if file && !others.empty?
      menu.option(p_("Programs", "Share this version with other branches")) { set_release(choose_branches(others), file) }
    end
  end

  def access_menu(menu, user, scope = @access)
    if restricted?(scope)
      menu.option(p_("Programs", "Add user"), nil, "n") { add_user(scope) }
      if user
        menu.option(p_("Programs", "Remove user"), nil, :del) { remove_user(scope, user) }
        menu.useroption(user)
      end
    end
    if !@draft_form && scope.equal?(@doc) && owner?
      label = restricted?(@doc) ? p_("Programs", "Make public") : p_("Programs", "Restrict access")
      menu.option(label) { toggle_program_access }
    end
  end

  def save(select: nil)
    changes = JSON.parse(JSON.generate(@doc))
    yield changes
    return if changes == @doc

    if @draft_form
      @doc = changes
      refresh_draft(@view ? nil : select)
    else
      @doc = Programs.configure_publication(changes.except("releases"))
      @changed = true
    end
    @assigned = @releases = nil
    go(*@path, select: select) if @view
    true
  rescue EltenLink::Error => e
    publication_error(e)
  end

  def publication_error(error)
    alert(p_("Programs", "Could not save the publication. %{error}") % { error: error.message })
    return if @draft_form || !error.is_a?(EltenLink::Error)

    reload if RELOAD_ERRORS.include?(error.code)
  end

  def save_branch(branch)
    save(select: branch["id"]) do |doc|
      previous = doc["branches"].find { |b| b["id"] == branch["id"] }
      previous ? previous.replace(branch) : doc["branches"] << branch
    end
  end

  def delete_branch(branch)
    return if branch["id"].nil?

    question = p_("Programs", "Delete branch %{name}?") % { name: branch["name"] }
    return unless confirm(question + removal_warning([branch]))

    save do |doc|
      doc["branches"].delete(branch)
      doc["collaborators"]&.delete_if do |member|
        member["publish"].delete(branch["id"]) if member["publish"].is_a?(Array)
        member["publish"].empty? && rights.keys.none? { |key| member[key] }
      end
    end
  end

  def removal_warning(targets)
    kept = (@doc["branches"] - targets).map { |b| b["release_id"] }
    lost = @doc["releases"].reject { |file| kept.include?(file["id"]) }
    return "" if lost.empty?

    "\n" + p_("Programs", "Packages removed from their last branch will be deleted: %{files}") %
      { files: lost.map { |file| file["filename"] }.join(", ") }
  end

  def same_build(build_id)
    id = EltenLink::Apps.normalize_build_id(build_id)
    return [] unless id

    @doc["releases"].select { |file| EltenLink::Apps.normalize_build_id(file["build_id"]) == id }
  end

  def replacement_conflict(matches, targets, digest)
    matches.find do |file|
      (!digest || file["sha256"] != digest) && targets.any? { |b| b["release_id"] == file["id"] }
    end
  end

  def confirm_release(summary, targets, conflict = nil)
    text = summary.join("\n") + removal_warning(targets)
    return confirm(text) unless conflict

    warning = p_("Programs", "Build ID %{id} already exists. Users with this Build ID will not detect the update.") %
      { id: conflict["build_id"] }
    selector([_("Cancel"), p_("Programs", "Force publication")], header: [warning, text].join("\n"),
      start_index: 0, cancel_index: 0) == 1
  end

  def set_release(targets, file)
    return if targets.nil? || targets.empty?

    if file
      targets = targets.reject { |b| b["release_id"] == file["id"] }
      if targets.empty?
        alert(p_("Programs", "This package is already assigned to the selected branches."))
        return
      end
      conflict = replacement_conflict(same_build(file["build_id"]), targets, file["sha256"])
      message = p_("Programs", "Assign %{version} to these branches?") % { version: release_label(file) }
    else
      message = p_("Programs", "Withdraw the current version from these branches?")
    end
    return unless confirm_release([message, *targets.map { |b| branch_label(b) }], targets, conflict)

    ids = targets.map { |b| b["id"] }
    save do |doc|
      doc["branches"].each { |b| b["release_id"] = file && file["id"] if ids.include?(b["id"]) }
    end
  end

  def change_users(scope, select: nil)
    save(select: select) do |doc|
      target = scope.equal?(@doc) ? doc : doc["branches"].find { |b| b["id"] == scope["id"] }
      yield target["users"]
    end
  end

  def toggle_program_access
    question = if restricted?(@doc)
      public_warning
    else
      p_("Programs", "Restrict access to the owner until users are added?")
    end
    return unless confirm(question)

    save { |doc| doc["users"] = doc["users"] ? nil : [] }
  end

  def public_warning
    p_("Programs", "Remove this restriction and clear its user list? Other access restrictions still apply.")
  end

  def new_user(existing)
    user = input_user(p_("Programs", "User name"))
    return if user.nil? || user.empty?
    if ["guest", @doc["owner"], *existing].any? { |name| user.casecmp?(name) }
      alert(p_("Programs", "This user is the owner, a guest or already on the list."))
      return
    end
    user
  end

  def add_user(scope)
    user = new_user(scope["users"])
    return unless user
    if !scope.equal?(@doc) && @doc["users"] && !@doc["users"].include?(user)
      alert(p_("Programs", "This user will also need access to the program."))
    end
    change_users(scope, select: user) { |users| users << user }
  end

  def remove_user(scope, user)
    return unless confirm(p_("Programs", "Remove %{user} from this access list?") % { user: user })

    change_users(scope) { |users| users.delete(user) }
  end

  def remove_member(member)
    return unless confirm(p_("Programs", "Remove %{user} as a collaborator?") % { user: member["name"] })

    save { |doc| doc["collaborators"].delete(member) }
  end

  def copy(value)
    Clipboard.text = value
    alert(_("Copied"))
  end

  def package_file
    file = get_file(p_("Programs", "Select program package"), path: EltenPath.with_separator(Dirs.documents),
      save: false, extensions: [".eltsetup"])
    file unless file.to_s.empty?
  end

  def read_manifest(file)
    Programs.setup_package_info(file).fetch(:manifest)
  rescue StandardError => e
    alert(p_("Programs", "Cannot read the package. %{error}") % { error: e.message })
    nil
  end

  def new_program
    file = package_file
    return unless file
    manifest = read_manifest(file)
    return unless manifest

    uuid = manifest.id.downcase
    return unless load_document(uuid, required: false)
    return publish(file: file) if @doc

    @doc = { "uuid" => uuid, "name" => manifest.name, "owner" => Session.name, "revision" => 0,
      "branches" => [{ "id" => nil, "name" => "Default", "description" => "", "users" => nil,
                       "priority" => 0, "enabled" => true, "release_id" => nil }],
      "users" => nil, "collaborators" => [], "releases" => [] }
    draft_form(file, manifest)
  end

  module DraftBranchSelection
    attr_accessor :branches

    def options=(labels)
      update_options(labels, keys: branches.map { |b| b["id"] || :default })
      branches.each_with_index { |b, i| selected[i] = false unless b["enabled"] }
    end

    def select_multiselection_indices(indices)
      enabled = indices.select { |i| branches[i]&.dig("enabled") }
      if enabled.empty? && !indices.empty?
        alert(p_("Programs", "This branch is disabled."))
        return :limit
      end
      super(enabled)
    end
  end

  def package_details(manifest)
    [manifest.name, p_("Programs", "Version: %{version}") % { version: manifest.version },
      p_("Programs", "Build ID: %{build}") % { build: manifest.build_id },
      p_("Programs", "Platforms: %{platforms}") % { platforms: platforms(manifest.platforms) }]
  end

  def draft_form(file, manifest)
    original = @doc
    info = EditBox.new(p_("Programs", "Program"), type: EditBox::Flags::ReadOnly | EditBox::Flags::MultiLine,
      text: package_details(manifest).join("\n"))
    restricted = CheckBox.new(p_("Programs", "Restrict program access"))
    @draft_users = ListBox.new([], header: p_("Programs", "Users"), empty_label: p_("Programs", "No users added."))
    @draft_branches = TableBox.new([p_("Programs", "Name"), p_("Programs", "Branch ID"), p_("Programs", "Status"),
      p_("Programs", "Access"), p_("Programs", "Priority")], header: p_("Programs", "Branches"),
      flags: ListBox::Flags::MultiSelection)
    @draft_branches.sel.extend(DraftBranchSelection)
    @draft_team = TableBox.new(team_columns, header: p_("Programs", "Collaborators"),
      empty_label: p_("Programs", "No collaborators."))
    submit = Button.new(p_("Programs", "Publish"))
    cancel = Button.new(_("Cancel"))
    @draft_form = Form.new([info, restricted, @draft_users, @draft_branches, @draft_team, submit, cancel], quiet: true)
    @draft_form.cancel_button = cancel
    refresh_draft
    @draft_branches.sel.selected[0] = true

    restricted.on(:change) do
      if !restricted.checked && !@doc["users"].to_a.empty? && !confirm(public_warning)
        restricted.checked = true
        restricted.focus
        next
      end
      save { |doc| doc["users"] = restricted.checked ? [] : nil }
    end
    @draft_users.bind_context { |menu| access_menu(menu, @draft_users.options[@draft_users.index], @doc) }
    @draft_users.on(:select) do
      user = @draft_users.options[@draft_users.index]
      usermenu(user) if user
    end
    @draft_branches.bind_context { |menu| branch_menu(menu, @doc["branches"][@draft_branches.index]) }
    @draft_branches.sel.on(:select) { branch_details(@doc["branches"][@draft_branches.index]) }
    @draft_team.bind_context { |menu| team_menu(menu, @doc["collaborators"][@draft_team.index]) }
    @draft_team.sel.on(:select) do
      member = @doc["collaborators"][@draft_team.index]
      edit_member(member) if member
    end
    submit.on(:press) { @draft_form.resume if publish_draft(file, manifest) }
    cancel.on(:press) do
      unchanged = @doc == original && @draft_branches.sel.multiselections == [0]
      @draft_form.resume if unchanged || confirm(p_("Programs", "Discard this unpublished program and its settings?"))
    end
    @draft_form.wait
  end

  def refresh_draft(select = nil)
    users = Array(@doc["users"])
    restricted?(@doc) ? @draft_form.show(@draft_users) : @draft_form.hide(@draft_users)
    @draft_users.update_options(users, keys: users)
    @draft_branches.sel.branches = @doc["branches"]
    @draft_branches.rows = @doc["branches"].map do |branch|
      name = branch["id"] ? branch["name"] : p_("Programs", "Default branch")
      [name, branch["id"], status(branch), audience(branch), priority(branch).to_s]
    end
    @draft_branches.reload
    @draft_team.rows = @doc["collaborators"].map { |member| team_row(member) }
    @draft_team.reload
    @draft_team.index = @draft_team.index.clamp(0, [@draft_team.rows.size - 1, 0].max)
    return unless select

    field = @draft_form.fields[@draft_form.index]
    items = case field
    when @draft_users then users
    when @draft_branches then @doc["branches"]
    when @draft_team then @doc["collaborators"]
    end
    index = items&.index { |item| item_key(item) == select }
    field.index = index if index
  end

  def publish_draft(file, manifest)
    targets = @doc["branches"].values_at(*@draft_branches.sel.multiselections)
    if targets.empty?
      message = publishable.empty? ? p_("Programs", "No enabled branches available for publishing.") :
        p_("Programs", "Select at least one branch.")
      alert(message)
      @draft_form.index = @draft_branches
      @draft_form.focus
      return
    end
    current = read_manifest(file)
    return unless current
    if current.raw != manifest.raw
      alert(p_("Programs", "The package has changed. Select it again."))
      return
    end

    summary = [p_("Programs", "Publish %{package}?") % { package: manifest.name },
      p_("Programs", "Program access: %{access}") % { access: audience(@doc) }, p_("Programs", "Branches")]
    targets.each do |branch|
      name = branch["id"] ? branch_name(branch) : p_("Programs", "Default branch")
      summary << (restricted?(branch) ? [name, audience(branch)].join(", ") : name)
    end
    upload(file, targets) if confirm(summary.join("\n"))
  end

  def publish(branch = nil, file: nil)
    branches = publishable
    if branches.empty?
      alert(p_("Programs", "No enabled branches available for publishing."))
      return
    end
    file ||= package_file
    return unless file
    manifest = read_manifest(file)
    return unless manifest
    unless manifest.id.casecmp?(@doc["uuid"])
      alert(p_("Programs", "This package belongs to another program."))
      return
    end

    targets = choose_branches(branches, branch)
    return unless targets
    matches = same_build(manifest.build_id)
    unless matches.empty?
      digest = Digest::SHA256.file(file).hexdigest
      existing = matches.find { |release| release["sha256"] == digest }
      return set_release(targets, existing) if existing && assignable?(existing)
      conflict = existing ? replacement_conflict(matches, targets, digest) : matches.first
    end

    summary = [p_("Programs", "Publish %{package}?") % { package: File.basename(file) }, *package_details(manifest),
      p_("Programs", "Program access: %{access}") % { access: audience(@doc) }, p_("Programs", "Branches")]
    summary.concat(targets.map { |b| branch_label(b) })
    return unless confirm_release(summary, targets, conflict)

    upload(file, targets)
  rescue EltenLink::Error, Programs::ProgramError, ArgumentError, SystemCallError => e
    publication_error(e)
  end

  def upload(file, targets)
    Programs.upload_package(file, uuid: @doc["uuid"], branches: targets.map { |b| b["id"] },
      publication: @doc.except("releases"))
    @changed = true
    alert(p_("Programs", "Package published."))
    if @view
      @view = nil unless load_document(@doc["uuid"])
      go(*@path) if @view
    end
    true
  rescue EltenLink::Error, Programs::ProgramError, ArgumentError, SystemCallError => e
    publication_error(e)
    false
  end

  def dialog(fields, submit = _("Save"), setup: nil)
    accept = Button.new(submit)
    cancel = Button.new(_("Cancel"))
    form = Form.new([*fields, accept, cancel])
    form.accept_button = accept
    form.cancel_button = cancel
    setup&.call(form)
    result = nil
    cancel.on(:press) { form.resume }
    accept.on(:press) do
      result = yield
      form.resume if result
    end
    form.wait
    result
  end

  def multi_select(header, labels)
    list = ListBox.new(labels, header: header, flags: ListBox::Flags::MultiSelection)
    labels.each_index { |i| list.selected[i] = yield(i) }
    list
  end

  def choose_branches(branches, initial = nil)
    return branches if branches.one?

    list = multi_select(p_("Programs", "Select branches"), branches.map { |b| branch_label(b) }) do |i|
      branches[i] == initial
    end
    list.index = branches.index(initial) if initial
    dialog([list], _("OK")) do
      if list.multiselections.empty?
        alert(p_("Programs", "Select at least one branch."))
        next
      end
      branches.values_at(*list.multiselections)
    end
  end

  def pick_source(branch, sources)
    labels = sources.map { |source| [branch_name(source), release_label(release_for(source))].join(", ") }
    list = ListBox.new(labels, header: p_("Programs", "Select the source branch"))
    source = dialog([list], _("OK")) { sources[list.index] }
    set_release([branch], release_for(source)) if source
  end

  def edit_branch(original = nil)
    return if original && original["id"].nil?

    id = if original
      EditBox.new(p_("Programs", "Branch ID"), type: EditBox::Flags::ReadOnly,
        text: original["id"])
    else
      EditBox.new(p_("Programs", "Branch ID, up to 16 letters A-Z, digits or underscores"), max_length: 16)
    end
    name = EditBox.new(p_("Programs", "Display name"), text: original&.fetch("name").to_s, max_length: 128)
    description = EditBox.new(p_("Programs", "Description"), type: EditBox::Flags::MultiLine,
      text: original&.fetch("description").to_s, max_length: 1024)
    enabled = CheckBox.new(_("Enabled"), checked: !original || original["enabled"])
    rank = EditBox.new(p_("Programs", "Installation priority, 1 to 255. Lower values take precedence."),
      type: EditBox::Flags::Numbers, text: original ? priority(original).to_s : "255", max_length: 3)
    fields = [id, name, description, enabled, rank]
    if owner?
      restricted = CheckBox.new(p_("Programs", "Restrict branch access"), checked: original && restricted?(original))
      fields << restricted
    end

    branch = dialog(fields) do
      key = original ? original["id"] : id.text.strip
      if !original && (!EltenLink::Apps.valid_branch_id?(key) || @doc["branches"].any? { |b| b["id"] == key })
        alert(p_("Programs", "Invalid or duplicate branch ID."))
        next
      end
      title = name.text.strip
      title = key if title.empty? && !original
      if title.empty?
        alert(p_("Programs", "Enter a display name."))
        next
      end
      unless rank.text.match?(/\A[0-9]{1,3}\z/) && rank.text.to_i.between?(1, 255)
        alert(p_("Programs", "Enter a priority between 1 and 255."))
        next
      end
      row = original ? original.dup : { "id" => key, "users" => nil, "release_id" => nil }
      if restricted
        next if row["users"] && !restricted.checked && !confirm(public_warning)

        row["users"] = restricted.checked ? Array(row["users"]) : nil
      end
      row.merge("name" => title, "description" => description.text.delete("\r"), "enabled" => enabled.checked,
        "priority" => rank.text.to_i)
    end
    save_branch(branch) if branch
  end

  def rights
    { "users" => p_("Programs", "Manage branch users"), "tables" => p_("Programs", "Developer access to tables"),
      "branches" => p_("Programs", "Manage branches") }
  end

  def publishing_scope(member)
    targets = member["publish"]
    return p_("Programs", "All branches") if targets == "all"
    return _("None") if targets.empty?

    @doc["branches"].select { |b| targets.include?(b["id"]) }.map { |b| b["name"] }.join(", ")
  end

  def edit_member(original = nil)
    name = original ? original["name"] : new_user(@doc.fetch("collaborators", []).map { |m| m["name"] })
    return unless name

    targets = original ? original["publish"] : []
    modes = [_("None"), p_("Programs", "All branches"), p_("Programs", "Selected branches")]
    mode = ListBox.new(modes, header: p_("Programs", "Publishing permission for %{user}") % { user: name },
      index: targets == "all" ? 1 : (targets.empty? ? 0 : 2))
    ids = @doc["branches"].map { |b| b["id"] }
    branches = multi_select(modes[2], @doc["branches"].map { |b| branch_name(b) }) do |i|
      targets == "all" || targets.include?(ids[i])
    end
    flags = rights.to_h { |key, label| [key, CheckBox.new(label, checked: original && original[key])] }
    visibility = proc do |form|
      mode.on(:move) { mode.index == 2 ? form.show(branches) : form.hide(branches) }
      mode.trigger(:move)
    end
    member = dialog([mode, branches, *flags.values], setup: visibility) do
      if mode.index == 2 && branches.multiselections.empty?
        alert(p_("Programs", "Select at least one branch."))
        next
      end
      if mode.index.zero? && flags.values.none?(&:checked)
        alert(p_("Programs", "Grant at least one permission or remove the collaborator."))
        next
      end
      publish = [[], "all", ids.values_at(*branches.multiselections)][mode.index]
      flags.transform_values(&:checked).merge("name" => name, "publish" => publish)
    end
    return unless member

    save(select: name) do |doc|
      members = doc["collaborators"] ||= []
      members[members.index(original) || members.size] = member
    end
  end

  def restricted?(row)
    row.key?("users") ? !row["users"].nil? : row["restricted"]
  end

  def audience(row)
    row = @doc if row.key?("id") && row["id"].nil?
    return _("Unknown") unless row.key?("users") || row.key?("restricted")
    return p_("Programs", "Public") unless restricted?(row)
    return p_("Programs", "Owner only") if row["users"] == []

    p_("Programs", "Private")
  end

  def platforms(values)
    return _("Unknown") unless values
    return p_("Programs", "All platforms") if values.empty? || !(values & %w[all universal *]).empty?

    values.join(", ")
  end

  def status(branch)
    branch["enabled"] ? _("Enabled") : _("Disabled")
  end

  def program_name(doc)
    return doc["name"] if doc["name"]

    main = doc["branches"].find { |b| b["id"].nil? }
    release = doc["releases"].find { |file| file["id"] == main&.fetch("release_id") }
    file = doc["releases"].last
    [release&.dig("name"), file&.dig("name"), file&.dig("filename"), doc["uuid"]].find { |s| !s.to_s.strip.empty? }
  end

  def version(file)
    return p_("Programs", "Unpublished") unless file

    file["version"].to_s.empty? ? "##{file["id"]}" : file["version"]
  end

  def priority(branch)
    branch["id"].nil? ? 0 : branch.fetch("priority", 255)
  end

  def branch_name(branch)
    id = branch["id"] || p_("Programs", "Default branch")
    [branch["name"], id].uniq.join(", ")
  end

  def branch_label(branch)
    file = release_for(branch)
    [branch_name(branch), version(file), file&.dig("build_id"), status(branch),
      file && platforms(file["platforms"]), audience(branch)].compact.join(", ")
  end

  def release_label(file)
    [version(file), file["build_id"], file["filename"], platforms(file["platforms"])].compact.join(", ")
  end

  def branch_details(branch)
    lines = [branch_name(branch), branch["description"], status(branch), audience(branch),
      p_("Programs", "Installation priority: %{priority}") % { priority: priority(branch) }]
    lines << p_("Programs", "Users also need access to the program.") if branch["id"] && restricted?(@doc)
    file = release_for(branch)
    lines << p_("Programs", "Version: %{version}") % { version: version(file) }
    if file
      lines << file["filename"]
      lines << file["name"]
      lines << p_("Programs", "Build ID: %{build}") % { build: file["build_id"] } if file["build_id"]
      lines << p_("Programs", "Platforms: %{platforms}") % { platforms: platforms(file["platforms"]) }
      lines << p_("Programs", "Author: %{author}") % { author: file["author"] } unless file["author"].to_s.empty?
      lines << p_("Programs", "Size: %{bytes} bytes") % { bytes: file["size"] } if file["size"]
      others = assigned(file) - [branch]
      unless others.empty?
        lines << p_("Programs", "Also published on: %{branches}") % { branches: others.map { |b| branch_name(b) }.join(", ") }
      end
    end
    display_text(lines.reject { |line| line.to_s.empty? }.join("\n"), header: p_("Programs", "Branch details"))
  end
end

class Struct_Programs_Program
    attr_accessor :id, :name, :size, :version, :build_id, :author, :path
    attr_reader :realpath
def self.load(path)
  entry=Programs.installed_entry(path)
  return nil if entry==nil
  new(entry.path, entry.name, entry.version, entry.author, entry.size, entry.realpath, entry.build_id, entry.id)
end
def initialize(path, name, version, author, size, realpath=nil, build_id=nil, id="")
  @id=id.to_s
  @realpath=realpath
  @name=name
  @version=version
  @build_id=normalize_build_id(build_id)
  @author=author
  @size=size.to_i
  @path=path
  end
def normalize_build_id(value)
  return nil if value==nil
  text=value.to_s.strip
  return nil if text=="" || text=="0"
  text
end
end
