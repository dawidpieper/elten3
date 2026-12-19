# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.


module EltenAPI
  module FeedConversations
    SORT_KEYS = { feed: "FeedSort", conversation: "FeedConversationSort" }.freeze

    def self.ascending?(scope)
      LocalConfig[SORT_KEYS.fetch(scope), "descending", type: :string] == "ascending"
    end

    def self.set_sort(scope, order)
      SORT_KEYS.each do |view, key|
        LocalConfig[key] = order if scope == :all || scope == view
      end
    end

    def self.muted?(id, user: EltenAPI::Structs::Session.name)
      EltenAPI::Structs::Session.feed_subscription(id)&.state == "unfollowed" || locally_muted?(id, user: user)
    end

    def self.locally_muted?(id, user: EltenAPI::Structs::Session.name)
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

      def initialize(user:)
        @user = user
        @expanded = Hash.new(true)
        @rows = []
        @representatives = {}
        @expandable = {}
      end

      def expanded?(feed)
        @expanded[feed.conversation_id]
      end

      def representative?(feed)
        @representatives[feed.conversation_id]&.id == feed.id
      end

      def expandable?(feed)
        @expandable.key?(feed.conversation_id)
      end

      def expand(feed)
        @expanded.delete(feed.conversation_id)
      end

      def collapse(feed)
        @expanded[feed.conversation_id] = false
      end

      def rebuild(messages, ascending: false)
        groups = messages.select { |feed| feed.message != "" || feed.audio_url != "" }.group_by(&:conversation_id)
        @expandable.clear
        @representatives = {}
        @rows = groups.flat_map do |id, group|
          representative = group.find { |feed| feed.id == id } || group.min_by(&:id)
          @representatives[id] = representative
          group.select do |feed|
            next true if feed.equal?(representative) || !Common::FeedMessage.mentions_user?(feed.message, @user)
            @expandable[id] = true
            @expanded[id]
          end
        end
        @rows.sort_by!(&:id)
        @rows.reverse! unless ascending
        @rows
      end

      def index_for(feed)
        return nil unless feed
        @rows.index { |row| row.id == feed.id } ||
          @rows.index { |row| row.id == @representatives[feed.conversation_id]&.id }
      end
    end
  end
end
