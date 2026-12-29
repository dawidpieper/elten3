# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper

module EltenLink
  class MessageUser
    attr_accessor :user, :read, :lastdate, :lastuser, :lastsubject, :lastid, :muted, :name, :is_user

    def initialize(user = "")
      @user = user
      @read = 0
      @lastdate = Time.at(0)
      @lastuser = ""
      @lastsubject = ""
      @lastid = 0
      @muted = false
      @name = ""
      @is_user = false
    end
  end

  class MessageConversation
    attr_accessor :subject, :read, :lastdate, :lastuser, :lastid

    def initialize(subject = "")
      @subject = subject
      @read = 0
      @lastdate = Time.at(0)
      @lastuser = ""
      @lastid = 0
    end
  end

  class Message
    attr_accessor :id, :receiver, :group_name, :sender, :sender_is_user, :subject, :mread, :marked, :date, :attachments,
      :text, :transcription, :audio_url, :attachments_names, :protected, :polls, :polls_names, :forwardedfrom

    def initialize(id = 0)
      @id = id.to_i
      @receiver = Session.name
      @sender = Session.name
      @sender_is_user = false
      @subject = ""
      @mread = 0
      @marked = 0
      @date = 0
      @attachments = []
      @attachments_names = []
      @protected = 0
      @polls = []
      @polls_names = []
      @text = ""
      @transcription = ""
      @audio_url = ""
      @forwardedfrom = ""
    end
  end

  class QuickMessage
    attr_accessor :id, :sender, :receiver, :group_name, :subject, :text, :audio_url, :forwardedfrom, :read

    def initialize(id: 0, sender: "", receiver: "", group_name: "", subject: "", text: "", audio_url: "", forwardedfrom: "", read: nil)
      @id = id.to_i
      @sender = sender.to_s
      @receiver = receiver.to_s
      @group_name = group_name.to_s
      @subject = subject.to_s
      @text = text.to_s
      @audio_url = audio_url.to_s
      @forwardedfrom = forwardedfrom.to_s
      @read = read == true || read == false ? read : nil
    end
  end

  class MessageUsersList
    attr_reader :users, :more

    def initialize(users:, more:)
      @users = users
      @more = more
    end
  end

  class MessageConversationsList
    attr_reader :conversations, :more, :name

    def initialize(conversations:, more:, name:)
      @conversations = conversations
      @more = more
      @name = name
    end
  end

  class MessagesList
    attr_reader :messages, :more, :name, :can_reply

    def initialize(messages:, more:, name:, can_reply:)
      @messages = messages
      @more = more
      @name = name
      @can_reply = can_reply
    end
  end

  module GroupCalls
    @mutex = Mutex.new
    @revision = 0

    class << self
      def active(group_id)
        @mutex.synchronize do
          session
          @calls[group_id] if @calls
        end
      end

      def revision
        @mutex.synchronize do
          session
          @revision
        end
      end

      def refresh(client)
        key = @mutex.synchronize do
          current = session
          return unless current && !@calls && !@requested
          @requested = true
          current
        end
        headers = { "X-Elten-Name" => key.first, "X-Elten-Token" => key.last }
        client.e_json_request("GET", "/api/v1/messages/group-calls", {}, headers: headers) do |answer, _|
          begin
            payload = JSON.parse(answer) if answer.is_a?(String)
            if payload.is_a?(Hash) && payload["success"] == true && payload["data"].is_a?(Hash)
              receive(key, payload["data"]["group_calls"], -1)
            end
          rescue JSON::ParserError
          ensure
            @mutex.synchronize { @requested = false if @session.equal?(key) }
          end
        end
      rescue StandardError => error
        @mutex.synchronize { @requested = false if @session.equal?(key) }
        Log.warning("Group call status request failed: #{error.message}")
      end

      def receive(key, calls, request_id)
        return unless calls.is_a?(Hash)
        @mutex.synchronize do
          return unless key && key == session && request_id >= @request_id
          return if request_id == -1 && !@session.equal?(key)
          @request_id = request_id
          @revision += 1 if @calls != calls
          @calls = calls
        end
      end

      private

      def session
        key = [Session.name, Session.token] if Session.logged?
        if @session != key
          @session = key
          @calls = nil
          @requested = false
          @request_id = -1
          @revision += 1
        end
        @session
      end
    end
  end

  module Messages
    class Submission
      PATH = "/api/v1/messages".freeze

      def initialize
        @pending = {}
      end

      def self.unconfirmed?(error)
        status = error.status.to_i
        return true if error.code == Client::ALREADY_SEEN || status == 408
        return false if (400..499).cover?(status)

        %w[network_error timeout invalid_json cancelled].include?(error.code.to_s) ||
          (500..599).cover?(status) ||
          (error.code == "api_error" && error.response.nil?)
      end

      def post(client, params, attachments:, polls:, audio: nil)
        params = params.merge("polls" => polls.join(",")) unless polls.to_a.empty?
        files = attachments.to_a.map do |file|
          stat = File.stat(file)
          [file, stat.size, stat.mtime.to_i, stat.mtime.nsec]
        end
        recipient = [Client.session_auth_params["name"], params.fetch("to").to_s.downcase]
        fingerprint = Digest::SHA256.hexdigest(JSON.generate([params, files, audio && Digest::SHA256.hexdigest(audio)]))
        pending = @pending[recipient]
        retrying = pending && pending[:fingerprint] == fingerprint
        unless retrying
          pending = @pending[recipient] = {
            fingerprint: fingerprint,
            operation_id: SecureRandom.alphanumeric(Client::REQUEST_ID_LENGTH),
            uploads: {}
          }
        end

        unless files.empty?
          ids = files.map { |key| pending[:uploads][key] ||= Attachments.send_file(client, key.first) }
          params = params.merge("attachments" => ids.join(","))
        end
        headers = { Client::OPERATION_ID_HEADER => pending[:operation_id] }
        if Client.cache_response_for_method?("POST")
          pending[:request_id] ||= SecureRandom.alphanumeric(Client::REQUEST_ID_LENGTH)
          headers[Client::REQUEST_ID_HEADER] = pending[:request_id]
        end

        first_unconfirmed_error = nil
        begin
          if audio
            client.api_binary_data("POST", PATH, audio, headers.merge("Content-Type" => "application/octet-stream"), params)
          else
            client.api_data("POST", PATH, params, headers: headers)
          end
        rescue Error => error
          unconfirmed = self.class.unconfirmed?(error)
          unless retrying || unconfirmed
            @pending.delete(recipient)
            raise
          end
          raise if Client.session_auth_params["name"] != recipient.first

          if first_unconfirmed_error.nil? && unconfirmed && error.code != "cancelled" &&
              error.code != Client::ALREADY_SEEN && error.retry_after.to_f <= 0
            first_unconfirmed_error = error
            retrying = true
            retry
          end

          unless recover(client, recipient, pending[:request_id], error)
            # Only the cached response can confirm the original result after a rejected retry.
            raise first_unconfirmed_error if first_unconfirmed_error && !unconfirmed
            raise
          end
        end
        @pending.delete(recipient)
        true
      end

      private

      def recover(client, recipient, request_id, error)
        return false unless request_id && (error.code == Client::ALREADY_SEEN || (400..499).cover?(error.status.to_i))

        !client.cached_operation_data(request_id, PATH).nil?
      rescue Error => original
        @pending.delete(recipient) unless self.class.unconfirmed?(original)
        raise
      end
    end

    @conversation_names = nil
    @conversation_names_time = 0

    class << self
      def conversation_name(client, conversation)
        refresh_conversation_names(client)
        @conversation_names[conversation] || conversation
      end

      def users(client, limit:)
        data = client.api_data("GET", "/api/v1/messages", { "limit" => limit })
        MessageUsersList.new(users: parse_users(data["participants"]), more: truthy?(data["more"]))
      end

      def groups(client)
        refresh_conversation_names(client)
        @conversation_names.map do |id, name|
          group = MessageUser.new(utf8(id))
          group.name = utf8(name)
          group
        end
      end

      def conversations(client, user:, limit:)
        data = client.api_data("GET", "/api/v1/messages", { "user" => user, "limit" => limit.to_i, "conversations" => "1" })
        parse_conversations(data)
      end

      def special_conversations(client, key)
        data = client.api_data("GET", "/api/v1/messages", { "special" => key.to_s, "limit" => 100 })
        parse_conversations(data)
      end

      def messages(client, user:, subject:, limit:)
        data = client.api_data("GET", "/api/v1/messages", {
          "user" => user,
          "subject" => subject,
          "ignore_subject" => subject == nil ? 1 : 0,
          "limit" => limit.to_s
        })
        parse_messages(client, data, user: user)
      end

      def flagged_messages(client)
        data = client.api_data("GET", "/api/v1/messages", { "flagged" => "1" })
        parse_messages(client, data, user: "")
      end

      def search_messages(client, term)
        data = client.api_data("GET", "/api/v1/messages", { "query" => term })
        parse_messages(client, data, user: "")
      end

      def filtered_search(client, filters, before: nil, limit: 50, &on_wait)
        params = filters.merge("limit" => limit)
        params["before"] = before if before
        data = client.api_data("POST", "/api/v1/search/messages", params, &on_wait)
        parse_messages(client, data, user: "")
      end

      def mark_read(client, id)
        client.api_data("PATCH", "/api/v1/messages/#{id.to_i}", { "read" => 1 })
      end

      def read_receipts(client, id)
        receipts = client.api_data("GET", "/api/v1/messages/#{id.to_i}/read-receipts")["receipts"]
        raise Error, "Missing message read receipts" unless receipts.is_a?(Array)

        receipts.map do |row|
          time = row["time"].to_i
          [utf8(row["user"]), time.positive? ? Time.at(time) : nil]
        end
      end

      def mark_all_read(client, user: nil)
        params = {}
        params["user"] = user if user != nil
        client.api_data("PATCH", "/api/v1/messages", params)
        true
      end

      def group_details(client, group_id)
        data = client.api_data("GET", "/api/v1/messages/group/#{group_id.to_s.urlenc}/users")
        settings = data.fetch("settings", {})
        {
          "users" => data.fetch("users").map(&:to_s),
          "admins" => data.fetch("admins", []).map(&:to_s),
          "activity" => parse_member_activity(data["activity"]),
          "settings" => {
            "members_can_invite" => truthy?(settings.fetch("members_can_invite", true)),
            "members_can_rename" => truthy?(settings.fetch("members_can_rename", true))
          }
        }
      end

      def group_users(client, group_id)
        group_details(client, group_id)["users"]
      end

      def save_group(client, name: nil, users: nil, group_id: nil, addusers: nil)
        if group_id
          params = {}
          params["name"] = name unless name.nil?
          params["add_users"] = addusers.join(",") unless addusers.to_a.empty?
          client.api_data("PATCH", "/api/v1/messages/group/#{group_id.to_s.urlenc}", params) unless params.empty?
        else
          client.api_data("POST", "/api/v1/messages/groups", { "name" => name, "users" => users.to_a.join(",") })
        end
        clear_conversation_names
        true
      end

      def update_group_settings(client, group_id, settings)
        client.api_data("PATCH", "/api/v1/messages/group/#{group_id.to_s.urlenc}/settings", settings)
      end

      def set_group_administrator(client, group_id, member, administrator)
        client.api_data("PATCH", "/api/v1/messages/group/#{group_id.to_s.urlenc}/members/#{member.to_s.urlenc}", { "administrator" => administrator })
      end

      def remove_group_member(client, group_id, member)
        client.api_data("DELETE", "/api/v1/messages/group/#{group_id.to_s.urlenc}/members/#{member.to_s.urlenc}")
      end

      def leave_group(client, group_id)
        client.api_data("DELETE", "/api/v1/messages/group/#{group_id.to_s.urlenc}/membership")
        clear_conversation_names
        true
      end

      def mute_group(client, group_id, seconds:)
        until_time = seconds.to_i > 0 ? Time.now.to_i + seconds.to_i : 0
        client.api_data("PUT", "/api/v1/messages/group/#{group_id.to_s.urlenc}/mute", { "until" => until_time })
        true
      end

      def unmute_group(client, group_id)
        client.api_data("DELETE", "/api/v1/messages/group/#{group_id.to_s.urlenc}/mute")
        true
      end

      def delete_user(client, user)
        client.api_data("DELETE", "/api/v1/messages", { "user" => user })
        true
      end

      def delete_conversation(client, user:, subject:)
        client.api_data("DELETE", "/api/v1/messages", { "user" => user, "subject" => subject })
        true
      end

      def delete_message(client, id)
        client.api_data("DELETE", "/api/v1/messages/#{id.to_i}")
        true
      end

      def set_marked(client, id, marked)
        client.api_data("PATCH", "/api/v1/messages/#{id.to_i}", { "marked" => marked ? 1 : 0 })
        true
      end

      def set_protected(client, id, protected_state)
        client.api_data("PATCH", "/api/v1/messages/#{id.to_i}", { "protected" => protected_state ? 1 : 0 })
        true
      end

      def forward(client, id, to:)
        client.api_data("POST", "/api/v1/messages/#{id.to_i}/forward", { "to" => to.to_s })
        true
      end

      def send_text(client, to:, subject:, text:, attachments: [], polls: [], admin: false, submission: Submission.new)
        params = { "to" => to, "subject" => subject, "text" => text.to_s }
        params["admin"] = "1" if admin
        submission.post(client, params, attachments: attachments, polls: polls)
      end

      def quick_last_id(client, timeout: Client::DEFAULT_TIMEOUT)
        client.api_data("GET", "/api/v1/messages/quick-read/last-id", nil, timeout: timeout)["id"].to_i
      end

      def quick_message(client, current_id:, direction:, skip_subject: nil, skip_user: nil, timeout: Client::DEFAULT_TIMEOUT)
        segment = direction.to_sym == :next ? "next" : "previous"
        params = {}
        params["skip_subject"] = skip_subject.to_s if skip_subject != nil && skip_subject.to_s != ""
        params["skip_user"] = skip_user.to_s if skip_user != nil && skip_user.to_s != ""
        data = client.api_data("GET", "/api/v1/messages/quick-read/#{current_id.to_i}/#{segment}", params, timeout: timeout)
        return nil unless truthy?(data["found"]) && data["id"].to_i.positive?

        QuickMessage.new(
          id: data["id"],
          sender: utf8(data["sender"]),
          receiver: utf8(data["receiver"]),
          group_name: utf8(data["group_name"]),
          subject: utf8(data["subject"]),
          text: content_text(data, "message"),
          audio_url: content_audio_url(data),
          forwardedfrom: utf8(data["forwardedfrom"]),
          read: data["read"]
        )
      end

      def send_audio(client, to:, subject:, data:, attachments: [], polls: [], submission: Submission.new)
        params = { "to" => to, "subject" => subject, "audio" => 1, "datasize" => data.bytesize }
        submission.post(client, params, attachments: attachments, polls: polls, audio: data)
      end

      private

      def refresh_conversation_names(client)
        return if @conversation_names != nil && @conversation_names_time >= Time.now.to_f - 90
        @conversation_names = {}
        payload = client.api_payload("GET", "/api/v1/messages/groups")
        if payload.is_a?(Hash) && Client.truthy?(payload["success"])
          ((payload["data"] || {})["groups"] || []).each do |row|
            @conversation_names[row["id"].to_s] = row["name"].to_s
          end
        end
        @conversation_names_time = Time.now.to_f
      end

      def clear_conversation_names
        @conversation_names_time = 0
      end

      def parse_users(rows)
        rows.to_a.map do |row|
          user = MessageUser.new(utf8(row["user"]))
          user.lastuser = utf8(row["last"])
          user.lastdate = Time.at(row["date"].to_i)
          user.lastsubject = utf8(row["subject"])
          user.read = truthy?(row["read"]) ? 1 : 0
          user.lastid = row["id"].to_i
          user.muted = truthy?(row["muted"])
          user.name = utf8(row["name"])
          user.is_user = truthy?(row["is_user"])
          user
        end
      end

      def parse_conversations(data)
        conversations = data["conversations"].to_a.map do |row|
          conversation = MessageConversation.new(utf8(row["subject"]))
          conversation.lastuser = utf8(row["last"])
          conversation.lastdate = Time.at(row["date"].to_i)
          conversation.read = truthy?(row["read"]) ? 1 : 0
          conversation.lastid = row["id"].to_i
          conversation
        end
        MessageConversationsList.new(
          conversations: conversations,
          more: truthy?(data["more"]),
          name: utf8(data["name"].to_s)
        )
      end

      def parse_messages(client, data, user:)
        messages = data["messages"].to_a.map do |row|
          message = Message.new(row["id"].to_i)
          message.sender = utf8(row["sender"])
          message.sender_is_user = truthy?(row["sender_is_user"])
          message.receiver = row.key?("receiver") ? utf8(row["receiver"]) : (message.sender == Session.name ? user : Session.name)
          message.group_name = utf8(row["group_name"])
          message.subject = utf8(row["subject"])
          message.date = Time.at(row["date"].to_i)
          message.mread = truthy?(row["read"]) ? 1 : 0
          message.marked = truthy?(row["marked"]) ? 1 : 0
          message.attachments = row["attachments"].is_a?(Array) ? row["attachments"].map(&:to_s) : row["attachments"].to_s.split(",")
          message.attachments.delete(nil) if message.attachments.size > 0
          message.attachments_names = Attachments.names(client, message.attachments, names: []) if message.attachments.size > 0
          message.protected = truthy?(row["protected"]) ? 1 : 0
          message.polls = row["polls"].is_a?(Array) ? row["polls"].map(&:to_i) : row["polls"].to_s.split(",").map { |id| id.to_i }
          message.polls_names = poll_names(client, message.polls)
          message.text = content_text(row, "message")
          message.transcription = utf8(row["transcription"])
          message.audio_url = content_audio_url(row)
          message.forwardedfrom = utf8(row["forwardedfrom"])
          message
        end
        MessagesList.new(
          messages: messages,
          more: truthy?(data["more"]),
          name: utf8(data["name"].to_s),
          can_reply: truthy?(data["can_reply"])
        )
      end

      def poll_names(client, polls)
        polls.map do |id|
          Polls.get(client, id).name
        rescue Error
          ""
        end
      end

      def parse_member_activity(data)
        return {} unless data.is_a?(Hash)
        data.each_with_object({}) do |(user, activity), result|
          next unless activity.is_a?(Hash)
          timestamp = activity["last_seen"].to_i
          result[user.to_s.downcase] = {
            "online" => activity["online"] == true,
            "last_seen" => timestamp.positive? ? Time.at(timestamp) : nil
          }
        end
      end

      def truthy?(value)
        value == true || value.to_s == "1" || value.to_s.downcase == "true"
      end

      def clean(value)
        EltenLink.clean_line(value)
      end

      def utf8(value)
        str = value.to_s.dup
        str.force_encoding(Encoding::UTF_8) if str.encoding != Encoding::UTF_8
        str.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
      end

      def content_text(row, key)
        utf8(row[key])
      end

      def content_audio_url(row)
        audio = row["audio"]
        return "" unless audio.is_a?(Hash) && audio["url"].to_s != ""

        Client.absolute_api_url(audio["url"])
      end
    end
  end
end
