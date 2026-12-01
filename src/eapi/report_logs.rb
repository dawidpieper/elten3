# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

module EltenAPI
  module ReportLogs
    FILES = { current: "elten.log", previous: "elten.old.log" }.freeze

    def self.read(source)
      filename = FILES.fetch(source)
      token = Session.token.to_s.dup
      text = File.open(EltenPath.join(Dirs.eltendata, filename), "rb") do |file|
        size = file.stat.size
        snapshot = file.read(size)
        raise IOError, "The log changed while it was being read" if snapshot == nil || snapshot.bytesize != size
        snapshot
      end
      text.force_encoding(Encoding::UTF_8)
      raise Encoding::InvalidByteSequenceError, "The log is not valid UTF-8" if !text.valid_encoding?

      # This removes known credentials, not all personal information. The report still needs a preview.
      text.gsub!(token, "[REDACTED]") if !token.empty?
      text.gsub!(/([?&](?:name|token|password|autotoken|notificationstoken|access_token|refresh_token|api_key|apikey)=)[^\s&#<>"']*/i, '\1[REDACTED]')
      text
    end
  end
end
