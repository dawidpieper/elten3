class Mp3AudioEncoder < AudioEncoder
  BITRATES = [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 192, 224, 256, 320].freeze
  SAMPLE_RATES = [48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000].freeze

  class Stream
    attr_reader :handle

    def initialize(format, bitrate, callback = nil)
      raise Audio::EncodingError, "MP3 encoder is unavailable" if !Mp3AudioEncoder.available?
      raise ArgumentError, "Unsupported MP3 sample rate" if !SAMPLE_RATES.include?(format.sample_rate)
      raise ArgumentError, "MP3 requires mono or stereo PCM" if format.channels > 2
      raise Audio::FormatMismatch, "MP3 input must be float PCM" if format.sample_type != :float32le
      @input = Audio::PushStream.new(format: format)
      @callback = callback
      @handle = Bass::BASS_Encode_MP3_Start.call(@input.handle, "-b #{bitrate}", Bass::BASS_ENCODE_PAUSE, callback, nil)
      raise Audio::EncodingError, "Cannot start MP3 encoder: #{Bass.error_name}" if @handle == 0
    rescue Exception
      @input&.close
      raise
    end

    def write_pcm(buffer)
      return false if @handle == 0
      @input.format.frames_for_bytes(buffer.bytesize)
      Bass::BASS_Encode_Write.call(@handle, buffer, buffer.bytesize) != 0
    end

    def close
      return if @handle == 0
      handle, @handle = @handle, 0
      Bass.error_name if Bass::BASS_Encode_Stop.call(handle) == 0
    ensure
      if handle
        @input.close
        @callback = nil
      end
    end
  end

  def self.available?
    !!(defined?(Bass) && Bass::BASS_Encode_MP3_Start.is_a?(Fiddle::Function) &&
      Bass::BASS_Encode_Write.is_a?(Fiddle::Function) && Bass::BASS_Encode_Stop.is_a?(Fiddle::Function))
  end

  def initialize(bitrate = 192)
    @bitrate = Integer(bitrate)
    raise ArgumentError, "Unsupported MP3 bitrate" if !BITRATES.include?(@bitrate)
  end

  def start(output, frequency: 48000, channels: 2, source_channel: nil)
    raise Audio::EncodingError, "MP3 encoder is already started" if @encoder
    started = true
    super
    @written = 0
    @write_error = nil
    callback = Fiddle::Closure::BlockCaller.new(Fiddle::TYPE_VOID,
      [Bass::F_UINT, Bass::F_UINT, Bass::F_PTR, Bass::F_UINT, Bass::F_QWORD, Bass::F_PTR], Bass::BASS_ABI) do |_encoder, _channel, buffer, length, offset, _user|
      begin
        data = Fiddle::Pointer.new(buffer).to_s(length)
        offset == @written ? @output.write(data) : @output.rewrite(offset, data)
        @written = [@written, offset + length].max
      rescue StandardError => error
        @write_error ||= error
      end
    end
    format = Audio::Format.new(sample_rate: frequency, channels: channels)
    @encoder = Stream.new(format, @bitrate, callback)
    raise @write_error if @write_error
    self
  rescue Exception
    close if started
    raise
  end

  def feed(data)
    raise Audio::EncodingError, "MP3 encoder is closed" if !@encoder
    data = data.to_s
    raise Audio::FormatMismatch, "MP3 input must contain complete PCM frames" if data.bytesize % (@channels * 2) != 0
    return 0 if data.empty?
    pcm = data.unpack("s<*").map! { |sample| sample / 32768.0 }.pack("e*")
    result = @encoder.write_pcm(pcm)
    raise @write_error if @write_error
    raise Audio::EncodingError, "Cannot encode MP3: #{Bass.error_name}" if !result
    data.bytesize
  end

  def finish
    error = close
    raise @write_error if @write_error
    raise Audio::EncodingError, "Cannot finish MP3 encoder: #{error}" if error
  end

  def close
    @encoder&.close
  ensure
    @encoder = nil
  end

  def normalize_source?
    true
  end
end
