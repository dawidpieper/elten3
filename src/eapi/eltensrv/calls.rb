# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

module EltenAPI
  module ConferenceCalls
    class Connection
      PEER_GRACE = 45
      INVITATION_TIMEOUT = 33
      attr_reader :call, :channel, :core
      attr_accessor :direct

      def initialize(call, channel, peer, direct, answered, core)
        @call, @channel, @peer, @direct, @core = call, channel, peer, direct, core
        @ringback = direct && !answered
        @state = answered ? "accepted" : "ringing"
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        @deadline = now + (answered ? PEER_GRACE : INVITATION_TIMEOUT)
        @next_check = now
      end

      def in_channel?
        Conference.core.equal?(@core) && Conference.opened? && (Conference.channel.id == @channel || Conference.waiting_channel_id == @channel)
      end

      def stop_ringback
        Conference.calling_stop if @ringback && in_channel?
        @ringback = false
      end

      def update(now)
        return :finish unless @call.current? && in_channel?
        users = Conference.channel.users.reject { |user| user.id == Conference.userid }
        @direct = false if users.any? { |user| !user.name.casecmp?(@peer) }
        peers = users.select { |user| user.name.casecmp?(@peer) }
        present = peers.any? { |user| !user.waiting }
        waiting = Conference.waiting_channel_id == @channel || peers.any?(&:waiting)
        @deadline = now + PEER_GRACE if waiting && @state == "accepted"
        if present
          stop_ringback if @ringback
          @peer_seen = true
          @deadline = now + PEER_GRACE
          return :finish unless @call.modern
        end

        if @pending && !@pending.alive?
          data = @pending.value
          @pending = nil
          if data
            return :ended if %w[declined cancelled ended].include?(data["state"])
            return :ended if data["state"] == "expired" && !present
            update_deadline(data, now) unless present || @peer_seen
            @state = data["state"]
            stop_ringback if @ringback && @state == "accepted"
          end
        end
        return :timeout if !present && now >= @deadline && !@pending
        poll(now, present) if @call.modern && @state != "legacy_closed" && !@pending && now >= @next_check
        nil
      end

      private

      def update_deadline(data, now)
        return unless @state == "ringing"
        if data["state"] == "accepted"
          @deadline = now + PEER_GRACE
        elsif (clock = ServerClock.now) && data["expires_at"].to_i.positive?
          @deadline = now + data["expires_at"].to_i - clock.to_i + 3
        elsif data["state"] == "ringing"
          @deadline = now + INVITATION_TIMEOUT
        end
      end

      def poll(now, present)
        @next_check = now + (present ? 15 : 3)
        @pending = Thread.new do
          @call.status(client: EltenLink::Client.new)
        rescue EltenLink::Error => e
          Log.warning("Call status failed: #{e.message}")
          nil
        end
      end
    end

    @connections = []
    @finishing = []

    class << self
      def track(call, channel, peer, direct: false, answered: false, core: Conference.core)
        others = @connections.select { |entry| entry.channel == channel && entry.core.equal?(core) }
        others.each { |entry| entry.direct = false }
        @connections << Connection.new(call, channel, peer, direct && others.empty?, answered, core)
      end

      def finish(call)
        @finishing.reject! { |thread| !thread.alive? }
        @finishing << Thread.new do
          client = EltenLink::Client.new
          begin
            call.finish(client: client)
          rescue EltenLink::Error => e
            raise unless call.modern && %w[network_error timeout].include?(e.code)
            call.finish(client: client)
          end
        rescue EltenLink::Error => e
          Log.warning("Call finish failed: #{e.message}")
        end
      end

      def shutdown
        @connections.shift(@connections.size).each { |entry| finish(entry.call) }
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
        @finishing.each { |thread| thread.join([deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max) }
      end

      def tick(now)
        return if @connections.empty?
        @connections.dup.each do |entry|
          result = entry.update(now)
          next unless result && @connections.delete(entry)
          entry.stop_ringback if entry.call.current?
          finish(entry.call) unless result == :ended
          if entry.direct && entry.call.current? && entry.in_channel? && [:ended, :timeout].include?(result)
            Conference.close
          end
        end
      end
    end
  end

  module EltenSRV
    private
    def self.cancel_call(id, client_context = nil)
      EltenLink::Calls.cancel(EltenLink.client(client_context || self), id)
      true
    rescue EltenLink::Error => e
      Log.warning("Call cancel failed: #{e.message}")
      false
    end
  end
end
