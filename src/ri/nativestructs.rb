# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

module EltenNativeStructs
  LONG_SIZE = [0].pack("l!").bytesize
  POINTER_SIZE = [nil].pack("p").size
  POINTER_PACK = POINTER_SIZE == 8 ? "Q" : "L"
  SIGNED_POINTER_PACK = POINTER_SIZE == 8 ? "q" : "l"

  class << self
    def pointer_buffer(value = 0)
      return [value].pack("p") if value.is_a?(String)
      [value.to_i].pack(POINTER_PACK)
    end

    def pointer_value(buffer, offset = 0)
      return 0 if buffer == nil
      chunk = buffer[offset, POINTER_SIZE] || ""
      chunk += "\0" * (POINTER_SIZE - chunk.size)
      chunk.unpack(POINTER_PACK).first
    end

    def pointer_bytes(pointer, bytes)
      bytes = bytes.to_i
      return "".b if bytes <= 0
      pointer = pointer.to_i
      raise RangeError, "null native pointer with #{bytes} bytes requested" if pointer == 0
      require "fiddle"
      Fiddle::Pointer.new(pointer).to_s(bytes).b
    end

    def pointer_array(count)
      ([nil] * count.to_i).pack("p" * count.to_i)
    end

    def pointer_array_values(buffer, count)
      values = []
      (0...count.to_i).each do |i|
        values.push(pointer_value(buffer, i * POINTER_SIZE))
      end
      values
    end

    def long_value(buffer, offset = 0)
      buffer.unpack1("l!", offset: offset)
    end

    def set_long(buffer, offset, value)
      buffer[offset, LONG_SIZE] = [value.to_i].pack("l!")
    end

    def dword_buffer(value = 0)
      [value.to_i].pack("L")
    end

    def dword_value(buffer, offset = 0)
      return 0 if buffer == nil
      chunk = buffer[offset, 4] || ""
      chunk += "\0" * (4 - chunk.size)
      chunk.unpack("L").first
    end

    def set_dword(buffer, offset, value)
      buffer[offset, 4] = dword_buffer(value)
    end

    def set_word(buffer, offset, value)
      buffer[offset, 2] = [value.to_i].pack("S")
    end

    def set_pointer(buffer, offset, value)
      buffer[offset, POINTER_SIZE] = pointer_buffer(value || 0)
    end
  end
end
