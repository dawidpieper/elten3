# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.


module EltenAPI
  # Notification preferences are local to the signed-in account on this installation.
  module FeedConversations
    def self.muted?(id, user: EltenAPI::Structs::Session.name)
      LocalConfig["MutedFeedConversations:#{user.to_s.downcase}", type: :array_of_numerics].include?(id)
    end

    def self.set_muted(id, muted)
      key = "MutedFeedConversations:#{EltenAPI::Structs::Session.name.to_s.downcase}"
      ids = LocalConfig[key, type: :array_of_numerics]
      muted ? ids.push(id).uniq! : ids.delete(id)
      LocalConfig[key] = ids
    end

    class View
      attr_reader :rows

      def initialize
        @expanded = {}
        @loaded = {}
        @rows = []
        @representatives = {}
      end

      def expanded?(feed)
        @expanded.key?(feed.conversation_id)
      end

      def representative?(feed)
        @representatives[feed.conversation_id] == feed.id
      end

      def has_replies?(feed)
        feed.responses > 0 || feed.response > 0 || @conversation_sizes.to_h.fetch(feed.conversation_id, 0) > 1
      end

      def expand(feed, messages)
        id = feed.conversation_id
        @loaded[id] = messages.select { |message| message.conversation_id == id }.to_h { |message| [message.id, message] }
        @expanded[id] = true
      end

      def collapse(feed)
        @expanded.delete(feed.conversation_id)
      end

      def rebuild(messages)
        records = @loaded.values.reduce({}) { |all, group| all.merge(group) }
        messages.each { |message| records[message.id] = message }
        groups = records.values.select { |feed| feed.message != "" || feed.audio_url != "" }.group_by(&:conversation_id)
        @conversation_sizes = groups.transform_values(&:size)
        @representatives = {}
        @rows = groups.keys.sort.reverse.flat_map do |id|
          group = groups[id].sort_by(&:id).reverse
          representative = group.find { |feed| feed.id == id } || group.last
          @representatives[id] = representative.id
          @expanded[id] ? group : [representative]
        end
      end

      def index_for(feed)
        return nil unless feed
        @rows.index { |row| row.id == feed.id } ||
          @rows.index { |row| row.id == @representatives[feed.conversation_id] }
      end
    end
  end
end
