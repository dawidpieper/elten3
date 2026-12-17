# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3.

module Audio
  class Broadcast
    def initialize(server:, password:, format:, name: nil, public: false, bitrate: 128)
      bitrate = Integer(bitrate)
      @encoder = Mp3AudioEncoder::Stream.new(format, bitrate)
      result = Bass::BASS_Encode_CastInit.call(@encoder.handle, server, password, "audio/mpeg",
        name, nil, nil, nil, nil, bitrate, public == true ? 1 : 0)
      raise EncodingError, "Cannot start broadcast: #{Bass.error_name}" if result == 0
    rescue Exception
      close
      raise
    end

    def write_pcm(buffer)
      @encoder.write_pcm(buffer)
    end

    def close
      @encoder&.close
    end
  end
end
