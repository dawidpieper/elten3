# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper

module EltenLink
  ClientStateProfile = Struct.new(:fullname, :gender, keyword_init: true)
  ClientStateChat = Struct.new(:enabled, :last, keyword_init: true)
  ClientStateCounts = Struct.new(
    :messages,
    :followed_threads,
    :followed_blogs,
    :blog_comments,
    :followed_forums,
    :forum_posts,
    :friends,
    :birthdays,
    :mentions,
    :followed_blog_posts,
    :blog_followers,
    :blog_mentions,
    :group_invitations,
    keyword_init: true
  )
  ClientState = Struct.new(:time, :version_string, :profile, :chat, :counts, keyword_init: true)

  BuildInfo = Struct.new(:build_id, :version_string, keyword_init: true) do
    def to_i
      build_id.to_i
    end

    def present?
      build_id != nil
    end
  end

  ClientUpdateInfo = Struct.new(:build_id, :current_build_id, :version_string, :update, keyword_init: true) do
    def update?
      update == true
    end
  end

  InstallerInfo = Struct.new(:filename, :size, :sha256, :url, keyword_init: true) do
    def valid?
      filename.to_s != "" && size.to_i > 0 && sha256.to_s.match?(/\A[0-9a-f]{64}\z/i) && url.to_s != ""
    end
  end

  AppUpdateInfo = Struct.new(:id, :path, :name, :version, :build_id, :current_build_id, :elten_api_version, :author, :size, :url, :branch, keyword_init: true)

  SystemUpdateInfo = Struct.new(:client, :apps, keyword_init: true) do
    def client_update?
      client != nil && client.update?
    end

    def app_updates?
      apps.to_a.size > 0
    end
  end

  class ServerDataSnapshot
    attr_reader :revision, :values

    def initialize(data)
      unless data.is_a?(Hash) && data["revision"].is_a?(String) && data["revision"].match?(/\A[0-9a-f]{64}\z/) && data["values"].is_a?(Hash)
        raise Error.new("Invalid server data", code: "system.invalid_client_data")
      end

      @revision = data["revision"].dup.freeze
      @values = JSON.parse(JSON.generate(data["values"], max_nesting: false), max_nesting: false, freeze: true)
      freeze
    end
  end

  module System
    class << self
      def server_data(client)
        ServerDataSnapshot.new(client.api_data("GET", "/api/v1/system/client-data"))
      end

      def connected?(client)
        ["/api/v1/system/time", "/api/v1/system/build-id"].any? do |path|
          payload = client.api_payload("GET", path)
          payload.is_a?(Hash) && Client.truthy?(payload["success"])
        end
      end

      def build_id(client, branch: nil, os: nil, current_build_id: nil, timeout: Client::DEFAULT_TIMEOUT)
        build_info(client, branch: branch, os: os, current_build_id: current_build_id, timeout: timeout).build_id
      end

      def build_info(client, branch: nil, os: nil, current_build_id: nil, timeout: Client::DEFAULT_TIMEOUT)
        params = {}
        params["branch"] = branch if branch != nil
        params["os"] = os if os != nil
        params["build_id"] = normalize_build_id(current_build_id) if normalize_build_id(current_build_id) != nil
        data = client.api_data("GET", "/api/v1/system/build-id", params, timeout: timeout)
        BuildInfo.new(build_id: normalize_build_id(data["build_id"]), version_string: data["version_string"].to_s)
      rescue EltenLink::Error => e
        Log.warning("Build ID check failed: #{e.code} #{e.message}")
        BuildInfo.new(build_id: nil, version_string: "")
      end

      def updates(client, branch: nil, os: nil, current_build_id: nil, apps: [])
        params = {}
        params["branch"] = branch if branch != nil
        params["os"] = os if os != nil
        params["current_build_id"] = normalize_build_id(current_build_id) if normalize_build_id(current_build_id) != nil
        session_params = Client.session_auth_params
        params["name"] = session_params["name"] if session_params["name"].to_s != ""
        params["app_branches"] = true
        params["apps"] = apps.to_a.filter_map do |app|
          selected = app.is_a?(Hash) ? app["branch"] : (app.branch if app.respond_to?(:branch))
          next if selected == "local"
          build_id = normalize_build_id(app.respond_to?(:build_id) ? app.build_id : app["build_id"])
          {
            "id" => app.respond_to?(:id) ? app.id.to_s : app["id"].to_s,
            "branch" => selected,
            "build_id" => build_id
          }
        end
        data = client.api_data("POST", "/api/v1/system/updates", params)
        updates_from_response(data, params["apps"])
      rescue EltenLink::Error => e
        Log.warning("Updates check failed: #{e.code} #{e.message}")
        SystemUpdateInfo.new(client: ClientUpdateInfo.new(build_id: nil, current_build_id: nil, version_string: "", update: false), apps: [])
      end

      def updates_from_response(data, apps, &display_name)
        client_data = data["client"].is_a?(Hash) ? data["client"] : {}
        installed = apps.to_h { |app| [app["id"].downcase, app] }
        data["branch_changes"].to_a.each do |change|
          id = change["id"].to_s.downcase
          local = installed[id]
          installed[id] = local.merge("branch" => nil) if local && local["branch"] == change["from"]
        end
        app_updates = (data["apps"] || data["app_updates"]).to_a.filter_map do |row|
          local = installed[row["id"].to_s.downcase]
          branch = row["branch"]
          next unless local && local["branch"] == branch
          current = normalize_build_id(row["current_build_id"])
          next if current && normalize_build_id(local["build_id"]) != current

          AppUpdateInfo.new(
            id: row["id"].to_s,
            path: row["path"].to_s,
            name: (display_name&.call(row) || row["name"]).to_s,
            version: row["version"].to_s,
            build_id: normalize_build_id(row["build_id"]),
            current_build_id: current,
            branch: branch,
            elten_api_version: row["elten_api_version"].to_s,
            author: row["author"].to_s,
            size: row["size"].to_i,
            url: row["url"].to_s
          )
        end
        SystemUpdateInfo.new(
          client: ClientUpdateInfo.new(
            build_id: normalize_build_id(client_data["build_id"]),
            current_build_id: normalize_build_id(client_data["current_build_id"]),
            version_string: client_data["version_string"].to_s,
            update: Client.truthy?(client_data["update"])
          ),
          apps: app_updates
        )
      end

      def normalize_build_id(value)
        return nil if value == nil

        text = value.to_s.strip
        return nil if text == "" || text == "0"

        text
      end

      def installer_module(branch:, os:)
        params = {
          "branch" => branch.to_s,
          "os" => os.to_s
        }
        "api/v1/system/installer/download?" + params.map { |key, value| "#{query_escape(key)}=#{query_escape(value)}" }.join("&")
      end

      def installer_url(base_url = nil, branch:, os:)
        Client.absolute_api_url("/#{installer_module(branch: branch, os: os)}")
      end

      def installer(client, branch:, os:)
        data = client.api_data("GET", "/api/v1/system/installer", {
          "branch" => branch.to_s,
          "os" => os.to_s
        })
        url = data["url"].to_s
        info = InstallerInfo.new(
          filename: data["filename"].to_s,
          size: data["size"].to_i,
          sha256: data["sha256"].to_s.downcase,
          url: url == "" ? "" : Client.absolute_api_url(url)
        )
        unless info.valid?
          raise Error.new("Invalid installer metadata", code: "system.invalid_installer_metadata", module_name: "/api/v1/system/installer")
        end
        info
      end

      def extra_url(name)
        Client.absolute_api_url("/api/v1/system/extras/#{name.to_s.urlenc}/download")
      end

      def soundfont_url
        extra_url("soundfont.sf2")
      end

      def server_time(client, timeout: Client::DEFAULT_TIMEOUT)
        server_time_from_data(client.api_data("GET", "/api/v1/system/time", nil, timeout: timeout))
      end

      def measure_realtime_state(client)
        measure_request(client, "/api/v1/system/realtime-state")
      end

      def measure_forum_structure(client)
        measure_request(client, "/api/v1/forum")
      end

      def measure_messages_conversations(client)
        measure_request(client, "/api/v1/messages", { "conversations" => 1 })
      end

      def measure_blog_list(client)
        measure_request(client, "/api/v1/blogs")
      end

      def logout_autologin(client, computer)
        client.api_data("DELETE", "/api/v1/session", { "computer" => computer })
        true
      end

      def logout_session(client)
        client.api_data("DELETE", "/api/v1/session", {})
        true
      end

      def bug_report(client, info)
        client.api_data("POST", "/api/v1/system/bug-reports", { "buginfo" => info })
        true
      end

      def client_state(client, branch: nil, os: nil)
        params = { "client" => "1" }
        params["branch"] = branch if branch != nil
        params["os"] = os if os != nil
        data = client.api_data("GET", "/api/v1/system/client-state", params)
        version = data["version"] || {}
        profile = data["profile"] || {}
        chat = data["chat"] || {}
        counts = data["counts"] || {}
        ClientState.new(
          time: Time.at(data["time"].to_i),
          version_string: version["version_string"].to_s,
          profile: ClientStateProfile.new(
            fullname: profile["fullname"].to_s,
            gender: profile["gender"].to_i
          ),
          chat: ClientStateChat.new(
            enabled: Client.truthy?(chat["enabled"]),
            last: chat["last"].to_s
          ),
          counts: ClientStateCounts.new(
            messages: counts["messages"].to_i,
            followed_threads: counts["followed_threads"].to_i,
            followed_blogs: counts["followed_blogs"].to_i,
            blog_comments: counts["blog_comments"].to_i,
            followed_forums: counts["followed_forums"].to_i,
            forum_posts: counts["forum_posts"].to_i,
            friends: counts["friends"].to_i,
            birthdays: counts["birthdays"].to_i,
            mentions: counts["mentions"].to_i,
            followed_blog_posts: counts["followed_blog_posts"].to_i,
            blog_followers: counts["blog_followers"].to_i,
            blog_mentions: counts["blog_mentions"].to_i,
            group_invitations: counts["group_invitations"].to_i
          )
        )
      end

      private

      def server_time_from_data(data)
        value = data["time"] if data.is_a?(Hash)
        unless (value.is_a?(Integer) || value.is_a?(Float)) && value.to_f.finite? && value > 0
          raise Error.new("Invalid server time", code: "system.invalid_server_time", module_name: "/api/v1/system/time")
        end
        Time.at(value)
      end

      def measure_request(client, path, params = {})
        started = Time.now.to_f
        response = client.json("GET", path, params, timeout: 30)
        response.nil? ? 0 : Time.now.to_f - started
      end

      def query_escape(value)
        string = value.to_s.dup
        string.force_encoding(Encoding::UTF_8) if string.encoding == Encoding::ASCII_8BIT
        string = string.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
        string.gsub(/([^ a-zA-Z0-9_.-]+)/) do |match|
          match.bytes.map { |byte| "%" + byte.to_s(16).rjust(2, "0").upcase }.join
        end.tr(" ", "+")
      end

    end
  end
end
