# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.

module EltenAPI
  class UserReport
    include EltenAPI

    attr_reader :template

    def initialize(kind)
      @kind = kind
      fields = [area_field, text_field("description", p_("UserReport", "Short description"), "Short description", type: "text")]
      case kind
      when :bug
        fields << text_field("steps", p_("UserReport", "What did you do before the problem? Describe each step in order."), "Steps to reproduce")
        fields << text_field("actual", p_("UserReport", "What happened?"), "Actual behaviour")
        fields << text_field("expected", p_("UserReport", "What should have happened?"), "Expected behaviour")
      when :change
        fields << text_field("current", p_("UserReport", "Current behaviour"), "Current behaviour")
        fields << text_field("proposed", p_("UserReport", "Proposed behaviour"), "Proposed behaviour")
        fields << text_field("reason", p_("UserReport", "Why is this change needed, and how would it help?"), "Need and benefit")
      when :feature
        fields << text_field("proposal", p_("UserReport", "Proposal"), "Proposal")
        fields << text_field("reason", p_("UserReport", "Reason for the proposal"), "Reason for the proposal")
      else
        raise ArgumentError, "Unknown report kind: #{kind}"
      end
      fields << text_field("technical_details", p_("UserReport", "Error message or technical details (optional, not translated)"), "Technical details", required: false)
      @template = EltenLink::ForumTemplate.new("automatic_tags" => [kind.to_s], "fields" => fields)
    end

    def logs_required?
      @kind == :bug
    end

    def render(title, answers, localised: false)
      template = @template
      if localised
        fields = template.fields.map { |field| field.merge("heading" => field["label"], "mode" => "default") }
        template = EltenLink::ForumTemplate.new(template.definition.merge("fields" => fields))
      end
      values = template.render(title.to_s.strip, answers)
      tags = localised ? [] : values["template_tags"].map { |tag| "[#{tag}]" }
      { "title" => (tags + [values["title"]]).join(" "), "text" => values["text"] }
    end

    def translatable_fields
      @template.fields.select { |field| %w[text multiline].include?(field["type"]) && field["id"] != "technical_details" }
    end

    def environment(localised: false)
      lines = if localised
        [p_("UserReport", "Environment"), p_("UserReport", "Elten: %{version}"),
          p_("UserReport", "Build: %{build}"), p_("UserReport", "Operating system: %{system}"),
          p_("UserReport", "Ruby: %{ruby}")]
      else
        ["Environment", "Elten: %{version}", "Build: %{build}", "Operating system: %{system}", "Ruby: %{ruby}"]
      end
      lines.delete_at(2) if Elten.build_id.to_s.empty?
      values = { version: Elten.version, build: Elten.build_id, system: EltenSystemHelpers.os_version, ruby: RUBY_DESCRIPTION }
      lines.map { |line| line % values }.join("\r\n")
    end

    private

    def text_field(id, label, heading, type: "multiline", required: true)
      { "id" => id, "label" => label, "heading" => heading, "type" => type, "required" => required }
    end

    def area_field
      options = [
        ["general", p_("UserReport", "General")],
        ["interface", p_("UserReport", "Interface")],
        ["forum", p_("UserReport", "Forum")],
        ["blogs", p_("UserReport", "Blogs")],
        ["messages", p_("UserReport", "Messages")],
        ["conferences", p_("UserReport", "Conferences")],
        ["programs", p_("UserReport", "Programs")],
        ["calendar", p_("UserReport", "Calendar")],
        ["other", p_("UserReport", "Other")]
      ]
      { "id" => "area", "label" => p_("UserReport", "Which part of Elten does this concern?"), "type" => "select", "mode" => "tag",
        "required" => true, "options" => options.map { |id, label| { "id" => id, "label" => label, "output" => id } } }
    end
  end
end
