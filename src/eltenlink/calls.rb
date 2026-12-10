# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper

module EltenLink
  class CallHistoryEntry
    attr_accessor :caller, :user, :unanswered, :time
  end

  module Calls
    class Invitation
      attr_reader :id, :modern, :caller

      def initialize(client, id = nil, session: nil)
        @client = client
        @id = id.to_i if id
        @session = session || Client.session_auth_params.values_at("name", "token")
        @appid = $appid
        @headers = { "X-Elten-Name" => @session.first, "X-Elten-Token" => @session.last }
      end

      def current?
        @session == Client.session_auth_params.values_at("name", "token") && @appid == $appid
      end

      def invite(channel, user)
        allowed = case channel.invitation_policy
        when :all then true
        when :list then channel.invitation_users.any? { |name| name.casecmp?(user) }
        end
        unless channel.id.positive? && allowed
          raise Error.new("User is not callable in this channel", code: "calls.not_callable")
        end
        data = @client.api_data("POST", "/api/v1/calls", {
          "channel" => channel.id, "channel_password" => channel.password, "user" => user, "call_protocol" => 2
        }, headers: @headers)
        @id = data["id"].to_i
        raise Error, "Invalid call ID" unless @id.positive?
        @modern = data["call_protocol"].to_s == "2"
        self
      end

      def status(absolute: false, client: @client)
        params = { "call_protocol" => 2, "appid" => @appid, "absolute" => absolute ? 1 : 0 }
        data = client.api_data("GET", "/api/v1/calls/#{@id}", params, headers: @headers)
        unless data["id"].to_i == @id && (data["state"].is_a?(String) || (!@modern && data.key?("active")))
          raise Error, "Invalid call status"
        end
        data
      end

      def respond(action)
        data = status
        return unless current?
        @modern = data.key?("state")
        @caller = data["caller"]
        if @modern
          return data if action == "accept" && owned_answer?(data)
          return unless data["state"] == "ringing"
          begin
            data = transition(action)
          rescue Error => e
            raise unless action == "accept" && %w[network_error timeout cancelled].include?(e.code)
            data = status
            raise e unless owned_answer?(data)
          end
          return data if owned_answer?(data) && action == "accept"
          return data if data["state"] == "declined" && action == "decline"
        elsif Client.truthy?(data["active"])
          finish
          return data
        end
        nil
      end

      def finish(client: @client)
        if @modern
          transition("finish", client)
        else
          client.api_data("DELETE", "/api/v1/calls/#{@id}", nil, headers: @headers)
        end
      end

      private

      def owned_answer?(data)
        data["state"] == "accepted" && data["owned"] == true
      end

      def transition(action, client = @client)
        client.api_data("POST", "/api/v1/calls/#{@id}/transition",
          { "action" => action, "appid" => @appid }, headers: @headers)
      end
    end

    class << self
      def history(client)
        data = client.api_data("GET", "/api/v1/calls", { "call_protocol" => 2 })
        calls = []
        data["calls"].to_a.each do |row|
          call = CallHistoryEntry.new
          call.caller = row["caller"].to_s
          call.user = row["user"].to_s
          unanswered = row["unanswered"]
          call.unanswered = unanswered == true || unanswered.to_s == "1" || unanswered.to_s.downcase == "true"
          call.time = row["time"].to_i
          calls << call
        end
        calls
      end

      def call_user(client, channel, user)
        Invitation.new(client).invite(channel, user).id
      end

      def cancel(client, call_id)
        client.api_data("DELETE", "/api/v1/calls/#{call_id.to_i}")
        true
      end

      def active?(client, call_id, absolute: false)
        data = client.api_data("GET", "/api/v1/calls/#{call_id.to_i}", { "absolute" => absolute ? 1 : 0 })
        value = data["active"]
        value == true || value.to_s == "1" || value.to_s.downcase == "true"
      end
    end
  end
end
