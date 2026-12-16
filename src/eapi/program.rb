# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

require_relative "programsigning" if !defined?(Programs::ProgramSigning)
require_relative "program_package_metadata" if !defined?(Programs::ProgramPackageMetadata)
require "fileutils"
require "json"
require "monitor"
require "ostruct"
require "stringio"

module Programs
  MAGIC = "Elten3AppPackage".b
  ELTEN_API_VERSION = "3.0.5".freeze
  ELTENLINK_CONTRACT_VERSION = "3.0".freeze
  MANIFEST_BEGIN = /^\=begin[ \t]+Elten3AppInfo[ \t]*\r?\n/.freeze
  MANIFEST_END = /^\=end[ \t]+Elten3AppInfo[ \t]*$/m.freeze
  UUID_PATTERN = /\A[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i.freeze
  SOUND_EXTENSIONS = %w[.ogg .opus .wav .wave .mp3 .flac .aac .m4a .wma .spx .webm].freeze

  @@programs = []
  @@bypaths = {}
  @@listeners = []
  @@configs = {}
  @@runtimes = {}
  @@runtime_by_prefix = {}
  @@runtime_by_root = {}
  @@runtime_path_cache = {}
  @@apps_registry_cache = nil
  @@client_apps_revision = 0
  @@client_apps_snapshot = nil
  @@client_apps_retry_at = 0.0

  PACKAGE_METADATA_CACHE_LIMIT = 128
  PACKAGE_METADATA_MAX_BYTES = 64 * 1024
  PackageMetadata = Data.define(:fingerprint, :validity, :manifest_json, :main, :signature_info)
  private_constant :PACKAGE_METADATA_CACHE_LIMIT, :PACKAGE_METADATA_MAX_BYTES, :PackageMetadata
  @package_metadata_cache = {}
  @package_metadata_mutex = Mutex.new

  class ProgramError < StandardError
  end

  class UnsupportedAPIVersionError < ProgramError
    attr_reader :program, :required, :current

    def initialize(program:, required:, current: ELTEN_API_VERSION)
      @program = program.to_s
      @required = required.to_s
      @current = current.to_s
      super("Program #{@program} requires unsupported Elten API #{@required}")
    end
  end

  class UnsupportedEltenLinkContractError < ProgramError
    attr_reader :program, :required, :current

    def initialize(program:, required:, current: ELTENLINK_CONTRACT_VERSION)
      @program = program.to_s
      @required = required.to_s
      @current = current.to_s
      super("Program #{@program} requires unsupported EltenLink contract #{@required}")
    end
  end

  class UnsupportedPlatformError < ProgramError
    attr_reader :program, :required, :current

    def initialize(program:, required:, current:)
      @program = program.to_s
      @required = Array(required).map(&:to_s)
      @current = current.to_s
      super("Program #{@program} does not support platform #{@current}")
    end
  end

  class UnsupportedExecutionBackendError < ProgramError
    attr_reader :backend

    def initialize(backend:, source: nil)
      @backend = backend.to_s
      location = source.to_s == "" ? "" : " in #{source}"
      super("Unsupported program execution backend #{@backend.inspect}#{location}")
    end
  end

  module Execution
    DEFAULT_BACKEND = "runtime".freeze

    class Spec
      attr_reader :backend

      def initialize(value = nil, source = nil)
        if value == nil
          @backend = DEFAULT_BACKEND
        elsif value.is_a?(Hash)
          backend = value["backend"]
          @backend = backend == nil || backend.to_s.strip == "" ? DEFAULT_BACKEND : backend.to_s.downcase.strip
        else
          raise ProgramError, "Invalid program execution declaration in #{source}"
        end
        @backend = @backend.freeze
        Execution.backend_class(@backend, source: source)
        freeze
      end

      def to_h
        { "backend" => @backend }
      end
    end

    class Backend
      attr_reader :runtime, :namespace

      def initialize(runtime)
        @runtime = runtime
      end

      def evaluate(_code, _filename, _line = 1)
        raise NotImplementedError
      end

      def resolve_constant(name)
        parts = name.to_s.split("::").reject { |part| part == "" }
        current = @namespace
        parts.each do |part|
          raise ProgramError, "Invalid main_class #{name}" if part !~ /\A[A-Z]\w*\z/
          raise ProgramError, "Main class #{name} not found" if !current.const_defined?(part.to_sym, false)
          current = current.const_get(part.to_sym, false)
        end
        current
      end

      def box?
        false
      end

      def native_box?
        false
      end

      def dispose(_reason = :unload)
      end
    end

    class RuntimeBackend < Backend
      def initialize(runtime)
        super
        @namespace = Programs.namespace_for(runtime.manifest)
      end

      def evaluate(code, filename, line = 1)
        @namespace.module_eval(code, filename, line)
      end

      def dispose(_reason = :unload)
        Programs.remove_runtime_namespace(@runtime)
      end
    end

    class NativeBoxBridge
      def initialize(runtime)
        @runtime = runtime
        @top_level = TOPLEVEL_BINDING.receiver
        @loaded_features = $LOADED_FEATURES.map { |feature| feature.to_s.tr("\\", "/") }.freeze
      end

      def require_program_file(path)
        return true if @runtime != nil && @runtime.require_file(path)
        return false if host_feature_loaded?(path)
        nil
      end

      def require_relative_program_file(path, caller_path)
        return true if @runtime != nil && @runtime.require_relative_file(path, caller_path)
        nil
      end

      def top_level_method?(name)
        @top_level != nil && @top_level.respond_to?(name, true)
      end

      def call_top_level(name, *args, **kwargs, &block)
        raise NoMethodError, "undefined host method #{name}" if !top_level_method?(name)
        Programs.with_runtime(@runtime) do
          @top_level.__send__(name, *args, **kwargs, &block)
        end
      end

      def close
        @runtime = nil
        @top_level = nil
        @loaded_features = nil
      end

      private

      def host_feature_loaded?(path)
        requested = path.to_s.tr("\\", "/")
        return false if requested == ""
        extensions = ["", ".rb", ".so", ".bundle", ".dll"]
        Array(@loaded_features).any? do |loaded|
          extensions.any? do |extension|
            candidate = requested.end_with?(extension) ? requested : requested + extension
            loaded == candidate || loaded.end_with?("/" + candidate)
          end
        end
      end
    end

    class BoxBackend < Backend
      BRIDGE_CONSTANT = :ELTEN_APP_BOX_BRIDGE
      HOST_CONSTANT_EXCLUSIONS = [:EltenPrograms, BRIDGE_CONSTANT].freeze

      def initialize(runtime)
        super
        @native = Execution.native_box_available?
        if @native
          begin
            initialize_native_box
          rescue Exception => e
            Log.warning("Cannot initialize native Ruby::Box, using compatibility wrapper: #{e.class}: #{e.message}") if defined?(Log)
            @bridge.close if @bridge != nil
            @bridge = nil
            @binding = nil
            @native = false
          end
        end
        @namespace = Programs.namespace_for(runtime.manifest) if !@native
      end

      def evaluate(code, filename, line = 1)
        if @native
          Kernel.eval(code, @binding, filename, line)
        else
          @namespace.module_eval(code, filename, line)
        end
      end

      def box?
        true
      end

      def native_box?
        @native
      end

      def dispose(_reason = :unload)
        if @native
          @bridge.close if @bridge != nil
          if @namespace != nil && @namespace.const_defined?(BRIDGE_CONSTANT, false)
            @namespace.send(:remove_const, BRIDGE_CONSTANT)
          end
          @binding = nil
        else
          Programs.remove_runtime_namespace(@runtime)
        end
      rescue Exception => e
        Log.warning("Cannot dispose program Box: #{e.class}: #{e.message}") if defined?(Log)
      end

      private

      def initialize_native_box
        @namespace = Ruby::Box.new
        expose_host_constants
        @bridge = NativeBoxBridge.new(@runtime)
        @namespace.const_set(BRIDGE_CONSTANT, @bridge)
        @namespace.eval(native_box_bootstrap)
        @binding = @namespace.eval("Kernel.binding")
      end

      def expose_host_constants
        Object.constants(false).each do |name|
          next if HOST_CONSTANT_EXCLUSIONS.include?(name)
          next if @namespace.const_defined?(name, false)
          next if Object.autoload?(name) != nil
          @namespace.const_set(name, Object.const_get(name, false))
        rescue NameError
          next
        end
      end

      def native_box_bootstrap
        <<~RUBY
          module EltenAppBoxTopLevelBridge
            private

            def method_missing(name, *args, **kwargs, &block)
              bridge = ::#{BRIDGE_CONSTANT}
              return bridge.call_top_level(name, *args, **kwargs, &block) if bridge.top_level_method?(name)
              super
            end

            def respond_to_missing?(name, include_private = false)
              ::#{BRIDGE_CONSTANT}.top_level_method?(name) || super
            end
          end

          Object.include(EltenAppBoxTopLevelBridge)

          module Kernel
            unless private_method_defined?(:__elten_app_box_original_require)
              alias __elten_app_box_original_require require
              alias __elten_app_box_original_require_relative require_relative

              def require(path)
                result = ::#{BRIDGE_CONSTANT}.require_program_file(path)
                return result if result != nil
                __elten_app_box_original_require(path)
              end

              def require_relative(path)
                location = caller_locations(1, 1)[0]
                caller_path = location && (location.absolute_path || location.path)
                result = ::#{BRIDGE_CONSTANT}.require_relative_program_file(path, caller_path)
                return result if result != nil
                __elten_app_box_original_require_relative(path)
              end
            end
          end
        RUBY
      end
    end

    @backends = {}

    class << self
      def register(name, backend_class)
        name = name.to_s.downcase.strip.freeze
        raise ArgumentError, "Execution backend name cannot be empty" if name == ""
        raise ArgumentError, "Execution backend must inherit from Programs::Execution::Backend" if !backend_class.is_a?(Class) || !(backend_class <= Backend)
        @backends[name] = backend_class
      end

      def backend_class(name, source: nil)
        name = name.to_s.downcase.strip
        backend = @backends[name]
        raise UnsupportedExecutionBackendError.new(backend: name, source: source) if backend == nil
        backend
      end

      def build(spec, runtime)
        backend_class(spec.backend).new(runtime)
      end

      def backends
        @backends.keys.sort.freeze
      end

      def native_box_available?
        return false if !defined?(Ruby::Box)
        return false if !Ruby::Box.is_a?(Class) || !Ruby::Box.respond_to?(:new)
        return false if !Ruby::Box.respond_to?(:enabled?) || !Ruby::Box.enabled?
        required = [:eval, :require, :require_relative]
        required.all? { |method| Ruby::Box.instance_methods.include?(method) }
      rescue Exception
        false
      end
    end

    register(DEFAULT_BACKEND, RuntimeBackend)
    register("box", BoxBackend)
  end

  class ServerAppDefinition
    attr_reader :uuid, :tables, :max_public_resources_bytes, :max_private_resources_bytes_per_user

    def initialize(uuid:, tables:, protected:, notifications: false, max_public_resources_bytes: nil, max_private_resources_bytes_per_user: nil)
      value = uuid == nil ? nil : uuid.to_s.strip
      value = nil if value == ""
      raise ProgramError, "Invalid server application UUID #{uuid.inspect}" if value != nil && value !~ UUID_PATTERN
      raise ProgramError, "Server application tables must be a hash" if !tables.is_a?(Hash)
      raise ProgramError, "Server application protection must be a boolean" if protected != true && protected != false
      raise ProgramError, "Server application notification support must be a boolean" if notifications != true && notifications != false

      [max_public_resources_bytes, max_private_resources_bytes_per_user].each do |limit|
        raise ProgramError, "Resource storage limits must be non-negative integers" unless limit.nil? || limit.is_a?(Integer) && limit >= 0
      end
      @max_public_resources_bytes = max_public_resources_bytes
      @max_private_resources_bytes_per_user = max_private_resources_bytes_per_user
      @uuid = value
      @tables = immutable_copy(tables)
      @protected = protected
      @notifications = notifications
      freeze
    end

    def protected?
      @protected
    end

    def notifications?
      @notifications
    end

    def with_uuid(uuid)
      self.class.new(uuid: uuid, tables: @tables, protected: @protected, notifications: @notifications,
        max_public_resources_bytes: @max_public_resources_bytes, max_private_resources_bytes_per_user: @max_private_resources_bytes_per_user)
    end

    private

    def immutable_copy(value)
      case value
      when Hash
        value.each_with_object({}) { |(key, entry), result| result[immutable_copy(key)] = immutable_copy(entry) }.freeze
      when Array
        value.map { |entry| immutable_copy(entry) }.freeze
      when String
        value.dup.freeze
      else
        value
      end
    end
  end

  class NotificationPresentation
    attr_accessor :title, :body, :sound, :action
    attr_reader :metadata

    def initialize(title: "", body: "", sound: "notification", action: nil, metadata: {})
      raise ProgramError, "Notification presentation metadata must be a hash" if !metadata.is_a?(Hash)

      @title = title.to_s
      @body = body.to_s
      @sound = sound == nil ? nil : sound.to_s
      @action = action
      @metadata = metadata.dup.freeze
      @default_suppressed = false
    end

    def suppress_default!
      @default_suppressed = true
      self
    end

    def default_suppressed?
      @default_suppressed == true
    end

    def alert
      [@title, @body].map(&:to_s).reject(&:empty?).join(": ")
    end
  end

  class AppNotification
    attr_reader :id, :app_uuid, :type, :sender, :created_at, :metadata, :fallback_text

    def initialize(id:, app_uuid:, type:, sender:, created_at:, metadata:, fallback_text: "")
      @id = id.to_i
      @app_uuid = app_uuid.to_s
      @type = type.to_s
      @sender = sender.to_s
      @created_at = created_at.to_i
      @metadata = metadata.is_a?(Hash) ? metadata.dup.freeze : {}.freeze
      @fallback_text = fallback_text.to_s
      freeze
    end

    def local?
      false
    end

    def lifecycle(interval: 900, expires_after_receipt: nil, &block)
      NotificationLifecycle.new(interval: interval, expires_after_receipt: expires_after_receipt, &block)
    end

    def presentation(title: "", body: "", sound: "notification", action: nil, metadata: {})
      NotificationPresentation.new(title: title, body: body, sound: sound, action: action, metadata: metadata)
    end
  end

  class NotificationActionScene
    def initialize(program_class, action, notification)
      @program_class = program_class
      @action = action
      @notification = notification
    end

    def main
      if @notification.local? && !Programs::LocalNotifications.include?(@notification)
        $scene = Scene_Main.new
        return
      end

      program = @program_class.new
      with_scene_context(program) do
        runtime = Programs.runtime_for(@program_class)
        result = Programs.with_runtime(runtime) do
          if @notification.local? && @action.respond_to?(:call)
            @action.call(@notification)
          else
            program.notification_action(@action, @notification)
          end
        end
        program.finalize(result, reason: :notification)
      end
    rescue Exception => error
      if program != nil
        Programs.handle_execution_error(error, program)
      else
        Programs.report_execution_error(@program_class, error, runtime: Programs.runtime_for(@program_class))
      end
      $scene = Scene_Main.new
    end
  end

  class Leaderboard
    DEFAULT_RETRY_DELAYS = [5.0, 30.0, 120.0].freeze

    attr_reader :last_error

    def initialize(table, order: nil, retry_delays: DEFAULT_RETRY_DELAYS, log_label: "Leaderboard")
      raise ArgumentError, "Leaderboard table must support select and insert" if !table.respond_to?(:select) || !table.respond_to?(:insert)

      @table = table
      @order = order
      @retry_delays = Array(retry_delays).map(&:to_f)
      raise ArgumentError, "Leaderboard retry delays cannot be empty" if @retry_delays.empty?
      raise ArgumentError, "Leaderboard retry delays cannot be negative" if @retry_delays.any?(&:negative?)

      @log_label = log_label.to_s
      @available = nil
      @failure_count = 0
      @retry_at = nil
      @last_error = nil
      @state_mutex = Mutex.new
    end

    def available?
      return true if state_available?
      return false if !request_allowed?

      @table.select(limit: 1)
      mark_success
      true
    rescue EltenLink::Error => error
      handle_error(error)
      false
    end

    def top(where: nil, order: nil, limit: 25, offset: nil)
      return [] if !request_allowed?

      rows = @table.select(where: where, order: order || @order, limit: limit, offset: offset)
      mark_success
      rows.to_a
    rescue EltenLink::Error => error
      handle_error(error)
      []
    end

    def submit(values)
      return false if !request_allowed?

      @table.insert(values)
      mark_success
      true
    rescue EltenLink::Error => error
      handle_error(error)
      false
    end

    private

    def state_available?
      @state_mutex.synchronize { @available == true }
    end

    def request_allowed?
      @state_mutex.synchronize do
        @available != false || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= @retry_at
      end
    end

    def mark_success
      @state_mutex.synchronize do
        @available = true
        @failure_count = 0
        @retry_at = nil
        @last_error = nil
      end
    end

    def handle_error(error)
      return if error.code.to_s == "cancelled"

      @state_mutex.synchronize do
        delay = @retry_delays[[@failure_count, @retry_delays.size - 1].min]
        @failure_count += 1
        @available = false
        @retry_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + delay
        @last_error = error
      end
      Log.warning("#{@log_label} unavailable: #{error.class}: #{error.message}")
    end
  end

  class EventListener
    attr_accessor :event, :cls, :proc

    def call
      proc.call if proc.is_a?(Proc)
    end
  end

  class Manifest
    attr_reader :id, :raw_name, :raw_description, :version, :build_id, :elten_api_version, :eltenlink_contract_version, :author, :main, :main_class, :platforms, :menu, :gems, :required_assets, :execution, :raw,
      :localized_names, :localized_descriptions, :name_languages, :description_languages, :main_language, :supported_languages, :sources_default_encoding

    def initialize(raw, source)
      @raw = raw.is_a?(Hash) ? raw : {}
      @source = source
      @id = string_value("id")
      @raw_name = string_value("name")
      @raw_description = string_value("description")
      @version = string_value("version", "version_string")
      @build_id = normalize_build_id(string_value("build_id", "BuildID"))
      @elten_api_version = string_value("EltenAPIVersion")
      @eltenlink_contract_version = string_value("EltenLinkContractVersion")
      @author = string_value("author")
      @main = string_value("main", "file")
      @main_class = string_value("main_class", "class")
      @platforms = Array(@raw["platforms"]).map { |platform| platform.to_s.downcase.strip }.reject { |platform| platform == "" }
      @menu = @raw["menu"].is_a?(Hash) ? @raw["menu"] : {}
      @gems = Array(@raw["gems"]).map { |gem| gem.is_a?(Hash) ? gem["name"].to_s : gem.to_s }.reject { |gem| gem == "" }
      @required_assets = normalize_required_assets(@raw["required_assets"])
      @execution = Execution::Spec.new(@raw["execution"], @source)
      @sources_default_encoding = Programs::ProgramPackageMetadata.normalize_sources_default_encoding(@raw["sources_default_encoding"])
      @main_language = normalize_main_language(@raw["main_language"])
      @supported_languages_declared = @raw.key?("supported_languages")
      @supported_languages = normalize_supported_languages(@raw["supported_languages"])
      @localized_names = normalize_localizations(@raw["localized_names"], "localized_names")
      @localized_descriptions = normalize_localizations(@raw["localized_descriptions"], "localized_descriptions")
      add_raw_localization(@localized_names, @raw_name)
      add_raw_localization(@localized_descriptions, @raw_description)
      @localized_names.freeze
      @localized_descriptions.freeze
      @name_languages = @localized_names.keys.sort.freeze
      @description_languages = @localized_descriptions.keys.sort.freeze
      validate
    end

    def name(language = nil)
      localized_value(@localized_names, @raw_name, language)
    end

    def description(language = nil)
      localized_value(@localized_descriptions, @raw_description, language)
    end

    def supported_languages_declared?
      @supported_languages_declared
    end

    def required_asset_names(type)
      @required_assets[type.to_s] || []
    end

    def menu_label
      value = @menu["main"]
      value = name if value == nil || value.to_s == ""
      value.to_s
    end

    def hidden?
      @menu["hidden"] == true
    end

    def user_menu
      @menu["user"].is_a?(Hash) ? @menu["user"] : {}
    end

    def supports_current_platform?
      family = Programs.platform_family
      target = Programs.platform_target
      @platforms.include?("all") || @platforms.include?("universal") || @platforms.include?("*") || @platforms.include?(family) || @platforms.include?(target)
    end

    def namespace_name
      "P" + @id.delete("-")
    end

    def to_config(main_file = nil)
      {
        :id => @id,
        :name => name,
        :description => description,
        :raw_name => @raw_name,
        :raw_description => @raw_description,
        :name_languages => @name_languages,
        :description_languages => @description_languages,
        :main_language => @main_language,
        :supported_languages => @supported_languages,
        :version => @version,
        :build_id => @build_id,
        :elten_api_version => @elten_api_version,
        :eltenlink_contract_version => @eltenlink_contract_version,
        :author => @author,
        :file => main_file || @main,
        :main_class => @main_class,
        :platforms => @platforms,
        :gems => @gems
      }
    end

    private

    def string_value(*keys)
      keys.each do |key|
        value = @raw[key]
        return value.to_s if value != nil && value.to_s != ""
      end
      ""
    end

    def integer_value(*keys)
      keys.each do |key|
        value = @raw[key]
        return Integer(value) if value != nil && value.to_s != ""
      end
      nil
    rescue ArgumentError
      nil
    end

    def normalize_build_id(value)
      return nil if value == nil

      text = value.to_s.strip
      return nil if text == "" || text == "0"

      text
    end

    def normalize_required_assets(value)
      return {}.freeze if value == nil
      value = { "sounds" => value } if value.is_a?(Array)
      raise ProgramError, "Invalid required_assets in #{@source}" if !value.is_a?(Hash)
      assets = {}
      value.each do |type, names|
        type = type.to_s.strip
        raise ProgramError, "Empty required asset type in #{@source}" if type == ""
        names = names.is_a?(Array) ? names : [names]
        assets[type] = names.map { |name| name.to_s.strip }.reject { |name| name == "" }.uniq.freeze
      end
      assets.freeze
    end

    def normalize_main_language(value)
      return :unknown if value == nil || value.to_s.strip == ""
      Programs::ProgramPackageMetadata.normalize_language!(value, "main_language", :allow_unknown => true).to_sym
    end

    def normalize_supported_languages(value)
      return [].freeze if !@supported_languages_declared
      languages = Programs::ProgramPackageMetadata.normalize_languages(value, "supported_languages").map(&:to_sym)
      languages << @main_language if @main_language != :unknown && !languages.include?(@main_language)
      languages.sort.freeze
    end

    def normalize_localizations(value, field)
      Programs::ProgramPackageMetadata.normalize_localizations(value, field).each_with_object({}) do |(language, text), result|
        result[language.to_sym] = text.freeze
      end
    end

    def add_raw_localization(localizations, value)
      return if @main_language == :unknown || value == "" || localizations.key?(@main_language)
      localizations[@main_language] = value
    end

    def localized_value(localizations, raw_value, language)
      requested = language == nil ? current_elten_language : normalize_requested_language(language)
      candidates = [requested, :en, @main_language].compact.reject { |candidate| candidate == :unknown }.uniq
      candidates.each do |candidate|
        value = localizations[candidate]
        return value if value != nil && value != ""
      end
      localizations.keys.sort.each do |candidate|
        value = localizations[candidate]
        return value if value != nil && value != ""
      end
      raw_value.to_s
    end

    def current_elten_language
      return nil if !defined?(Configuration) || !Configuration.respond_to?(:language)
      normalize_requested_language(Configuration.language)
    rescue Exception
      nil
    end

    def normalize_requested_language(value)
      language = Programs::ProgramPackageMetadata.normalize_language(value)
      language == nil ? nil : language.to_sym
    end

    def validate
      raise ProgramError, "Missing program id in #{@source}" if @id == ""
      raise ProgramError, "Invalid program UUID #{@id.inspect} in #{@source}" if @id !~ UUID_PATTERN
      raise ProgramError, "Missing program name in #{@source}" if @raw_name == ""
      raise ProgramError, "Missing program author in #{@source}" if @author == ""
      raise ProgramError, "Missing program version in #{@source}" if @version == ""
      raise ProgramError, "Missing program build_id in #{@source}" if @build_id == nil
      raise ProgramError, "Missing EltenAPIVersion in #{@source}" if @elten_api_version == ""
      if !Programs.api_version_compatible?(@elten_api_version)
        raise UnsupportedAPIVersionError.new(program: @raw_name, required: @elten_api_version)
      end
      if @eltenlink_contract_version != "" && !Programs.eltenlink_contract_version_compatible?(@eltenlink_contract_version)
        raise UnsupportedEltenLinkContractError.new(program: @raw_name, required: @eltenlink_contract_version)
      end
      raise ProgramError, "Missing program main_class in #{@source}" if @main_class == ""
      raise ProgramError, "Missing program platforms in #{@source}" if @platforms.empty?
    end
  end

  class CodeManifestParser
    class << self
      def parse_file(file)
        parse(File.binread(file), file)
      end

      def parse(code, source)
        json = extract(code, source)
        Manifest.new(JSON.parse(json), source)
      rescue JSON::ParserError => e
        raise ProgramError, "Invalid Elten3AppInfo JSON in #{source}: #{e.message}"
      end

      def has_manifest?(code)
        MANIFEST_BEGIN.match?(code.to_s)
      end

      private

      def extract(code, source)
        text = code.to_s
        start_match = MANIFEST_BEGIN.match(text)
        raise ProgramError, "Missing Elten3AppInfo in #{source}" if start_match == nil
        rest = text[start_match.end(0)..-1].to_s
        end_match = MANIFEST_END.match(rest)
        raise ProgramError, "Unclosed Elten3AppInfo in #{source}" if end_match == nil
        rest[0...end_match.begin(0)].to_s
      end
    end
  end

  class EltenAppPackage
    attr_reader :file, :manifest, :code_files, :sound_files, :language_files, :native_files, :signature_info
    attr_reader :metadata_validity

    def initialize(file)
      @file = file
      @code_files = {}
      @sound_files = {}
      @language_files = {}
      @native_files = {}
      @signature_info = nil
      parse
    end

    def self.package?(file)
      return false if !File.file?(file)
      header = File.open(file, "rb") { |io| io.read([MAGIC.bytesize, ProgramSigning::SIGNATURE_MAGIC.bytesize].max) }.to_s.b
      header.start_with?(MAGIC) || header.start_with?(ProgramSigning::SIGNATURE_MAGIC)
    rescue Exception
      false
    end

    def self.manifest_from_data(data, source = "eltenapp")
      data = ProgramSigning.decode_package(data.to_s.b, :source => source)[:code_file]
      raise ProgramError, "Wrong eltenapp header in #{source}" if data.byteslice(0, MAGIC.bytesize) != MAGIC
      metadata_size = data.byteslice(MAGIC.bytesize, 4).to_s.unpack1("L<")
      raise ProgramError, "Missing eltenapp metadata in #{source}" if metadata_size == nil
      metadata = decompress_data(data.byteslice(MAGIC.bytesize + 4, metadata_size), "metadata")
      Manifest.new(JSON.parse(metadata), source)
    rescue JSON::ParserError => e
      raise ProgramError, "Invalid eltenapp metadata JSON in #{source}: #{e.message}"
    end

    private

    def parse
      decoded = ProgramSigning.decode_package(File.binread(@file), :source => @file)
      verify_package_signature(decoded)
      StringIO.open(decoded[:code_file]) do |io|
        magic = io.read(MAGIC.bytesize)
        raise ProgramError, "Wrong eltenapp header in #{@file}" if magic != MAGIC
        metadata_size = read_u32(io)
        metadata_payload = io.read(metadata_size).to_s.b
        metadata = decompress(metadata_payload, "metadata")
        @manifest = Manifest.new(JSON.parse(metadata), @file)
        until io.eof?
          type = read_u8(io)
          case type
          when 1
            name, content = read_named_content(io)
            @code_files[name] = decompress(content, name).to_s
          when 2
            name, content = read_named_content(io)
            @sound_files[name] = content
          when 3
            code = normalize_language_code(io.read(2).to_s)
            content_size = read_u32(io)
            content = io.read(content_size).to_s.b
            @language_files[code] = decompress(content, "locale/#{code}.mo").to_s.b
          when 4
            name, content = read_named_content(io)
            @native_files[name] = content
          else
            raise ProgramError, "Unsupported eltenapp file type #{type} in #{@file}"
          end
        end
      end
      @manifest.instance_variable_set(:@main, "__app.rb") if @manifest.main == "" && @code_files.key?("__app.rb")
      raise ProgramError, "Missing main file in #{@file}" if @manifest.main == ""
      raise ProgramError, "Main file #{@manifest.main} not found in #{@file}" if !@code_files.key?(normalize_name(@manifest.main))
    rescue JSON::ParserError => e
      raise ProgramError, "Invalid eltenapp metadata JSON in #{@file}: #{e.message}"
    rescue ProgramSigning::SignatureError => e
      raise ProgramError, "Invalid or missing eltenapp signature in #{@file}: #{e.message}"
    end

    def decompress(data, name)
      self.class.decompress_data(data, name)
    rescue LoadError
      raise ProgramError, "ZSTD support is unavailable while reading #{name}"
    rescue Exception => e
      raise ProgramError, "Cannot decompress #{name}: #{e.class}: #{e.message}"
    end

    def self.decompress_data(data, name)
      require "zstd-ruby" if !defined?(Zstd)
      Zstd.decompress(data.to_s.b)
    end

    def read_u8(io)
      data = io.read(1)
      raise ProgramError, "Unexpected end of #{@file}" if data == nil || data.bytesize != 1
      data.unpack1("C")
    end

    def read_u16(io)
      data = io.read(2)
      raise ProgramError, "Unexpected end of #{@file}" if data == nil || data.bytesize != 2
      data.unpack1("S<")
    end

    def read_u32(io)
      data = io.read(4)
      raise ProgramError, "Unexpected end of #{@file}" if data == nil || data.bytesize != 4
      data.unpack1("L<")
    end

    def read_named_content(io)
      name_size = read_u16(io)
      name = io.read(name_size).to_s.force_encoding(Encoding::UTF_8)
      name = sanitize_name(name)
      content_size = read_u32(io)
      [name, io.read(content_size).to_s.b]
    end

    def verify_package_signature(decoded)
      @signature_info = ProgramSigning.verify_decoded!(decoded, :source => @file) do |root, certificate|
        not_before = [root.not_before, certificate.not_before].max
        not_after = [root.not_after, certificate.not_after].min
        @metadata_validity = not_before..not_after
      end
    rescue ProgramSigning::SignatureError => e
      if ProgramSigning.developer_mode?
        @metadata_validity = (nil..nil) unless decoded[:signed]
        Log.warning("Program signature ignored in developer mode for #{@file}: #{e.message}")
      else
        raise ProgramError, "Invalid or missing eltenapp signature in #{@file}: #{e.message}"
      end
    end

    def sanitize_name(name)
      normalized = normalize_name(name)
      raise ProgramError, "Unsafe path #{name.inspect} in #{@file}" if normalized == "" || normalized.start_with?("/") || normalized.include?("../")
      normalized
    end

    def normalize_name(name)
      name.to_s.tr("\\", "/").sub(/\A\.\//, "")
    end

    def normalize_language_code(code)
      code.to_s[0, 2].to_s.downcase
    end
  end

  class SoundAsset
    attr_reader :name, :logical_path, :extension

    def initialize(runtime, name, logical_path, physical_path: nil, data: nil)
      @runtime = runtime
      @name = name.to_s
      @logical_path = logical_path.to_s
      @physical_path = physical_path
      @data = data == nil ? nil : data.to_s.b
      @extension = File.extname(@logical_path).downcase
    end

    def path
      return @physical_path if @physical_path != nil
      @runtime.materialize_asset(@logical_path, @data)
    end

    def data
      return File.binread(@physical_path) if @physical_path != nil && File.file?(@physical_path)
      @data.to_s.b
    end

    def create_sound(sample: false, loop: false, effect_buffer: nil, effect_buffer_seconds: nil)
      return nil if !defined?(::Sound)
      sound = nil
      if sample == true || (@physical_path != nil && File.file?(@physical_path))
        source = path
        return nil if source == nil || source.to_s == ""
        if effect_buffer == nil && effect_buffer_seconds == nil
          sound = ::Sound.new(source, sample: sample, loop: loop)
        else
          options = { :sample => sample, :loop => loop }
          options[:effect_buffer] = effect_buffer if effect_buffer != nil
          options[:effect_buffer_seconds] = effect_buffer_seconds if effect_buffer_seconds != nil
          sound = ::Sound.new(source, **options)
        end
      else
        source = @data.to_s.b
        return nil if source.bytesize == 0
        if effect_buffer == nil && effect_buffer_seconds == nil
          sound = ::Sound.new(stream: source.dup.b, loop: loop)
        else
          options = { :stream => source.dup.b, :loop => loop }
          options[:effect_buffer] = effect_buffer if effect_buffer != nil
          options[:effect_buffer_seconds] = effect_buffer_seconds if effect_buffer_seconds != nil
          sound = ::Sound.new(**options)
        end
      end
      if !sound.opened?
        sound.close rescue nil
        return nil
      end
    rescue Exception => e
      Log.warning("Program sound asset #{@name} failed: #{e.class}: #{e.message}")
      sound.close rescue nil
      nil
    else
      begin
        yield sound if block_given?
      rescue Exception
        sound.close rescue nil
        raise
      end
      sound
    end

    def create_spatial_sound(position:, sample: false, loop: false, interpolation: :bilinear, effect_buffer: nil, effect_buffer_seconds: nil, hrtf: nil, spatial_blend: 1.0)
      options = { :sample => sample, :loop => loop }
      if effect_buffer == nil && effect_buffer_seconds == nil
        options[:effect_buffer] = :interactive
      else
        options[:effect_buffer] = effect_buffer if effect_buffer != nil
        options[:effect_buffer_seconds] = effect_buffer_seconds if effect_buffer_seconds != nil
      end
      sound = create_sound(**options)
      return nil if sound == nil
      sound.spatialize(position: position, interpolation: interpolation, hrtf: hrtf, spatial_blend: spatial_blend)
    rescue Exception => e
      Log.warning("Program spatial sound asset #{@name} failed: #{e.class}: #{e.message}")
      sound.close rescue nil
      nil
    else
      begin
        yield sound if block_given?
      rescue Exception
        sound.close rescue nil
        raise
      end
      sound
    end

    def play(volume: 100, pitch: 100, pan: 50, ignore_elten_volume: false)
      return false if !defined?(Bass)
      stream = create_bass_stream
      return false if stream.to_i == 0
      result = Bass.play_autofree_stream(stream) do |channel|
        apply_bass_attributes(channel, volume: volume, pitch: pitch, pan: pan, ignore_elten_volume: ignore_elten_volume)
      end
      result != 0
    rescue Exception => e
      Log.warning("Program sound asset #{@name} play failed: #{e.class}: #{e.message}")
      false
    end

    private

    def create_bass_stream
      if @physical_path != nil && File.file?(@physical_path)
        Bass.create_file_stream_from_path(@physical_path, 0, Bass::BASS_STREAM_AUTOFREE)
      else
        source = @data.to_s
        return 0 if source.bytesize == 0
        Bass.create_file_stream_from_memory(source, Bass::BASS_STREAM_AUTOFREE)
      end
    end

    def apply_bass_attributes(stream, volume:, pitch:, pan:, ignore_elten_volume:)
      volume = normalize_volume(volume, ignore_elten_volume: ignore_elten_volume)
      Bass::BASS_ChannelSetAttribute.call(stream, 2, volume.to_f / 100.0 * 0.5)
      apply_pitch(stream, pitch)
      if Configuration.usepan == true
        Bass::BASS_ChannelSetAttribute.call(stream, 3, pan.to_f / 50.0 - 1.0)
      end
    end

    def normalize_volume(volume, ignore_elten_volume:)
      volume = volume.to_f
      if ignore_elten_volume == true
        volume = volume.abs
        volume = 100 if volume > 100
        return volume
      end
      if volume >= 0
        master = Configuration.volume.to_f
        volume = volume * master / 100.0
        volume = 100 if volume > 100
        volume = 1 if volume < 1
        volume.to_i
      else
        volume *= -1
        volume = 100 if volume > 100
        volume
      end
    end

    def apply_pitch(stream, pitch)
      return if pitch.to_f == 100.0
      f = [0].pack("f")
      Bass::BASS_ChannelGetAttribute.call(stream, 1, f)
      frequency = f.unpack1("f").to_f * pitch.to_f / 100.0
      Bass::BASS_ChannelSetAttribute.call(stream, 1, frequency)
    end
  end

  class Runtime
    attr_reader :entry_id, :root, :manifest, :namespace, :execution, :virtual_files, :sound_assets, :language_files

    def initialize(entry_id:, root:, manifest:, virtual_files: {}, language_files: {}, native_files: {}, package_file: nil)
      @entry_id = entry_id
      @root = root
      @manifest = manifest
      @virtual_files = {}
      virtual_files.each { |name, code| @virtual_files[normalize_name(name)] = code.to_s }
      @native_files = {}
      native_files.each { |name, data| @native_files[normalize_name(name).downcase] = data.to_s.b }
      @package_file = package_file
      @loaded = {}
      @native_loaded = {}
      @native_materialized = false
      @sound_assets = {}
      @sound_pool = nil
      @managed_resources = EltenAPI::Resources::Registry.new
      @json_file_monitors = {}
      @json_file_monitors_guard = Monitor.new
      @language_files = {}
      language_files.each { |code, data| @language_files[normalize_language_code(code)] = data.to_s.b }
      @execution = Execution.build(@manifest.execution, self)
      @namespace = @execution.namespace
      @gem_load_paths = collect_gem_load_paths
      @native_lookup = build_native_lookup
      collect_physical_sound_assets
      Programs.register_runtime(self)
    end

    def virtual_prefix
      "eltenapp://#{@manifest.id}/"
    end

    def main_virtual_path
      virtual_path(@manifest.main)
    end

    def load_main
      load_program_file(@manifest.main)
    end

    def load_program_file(name)
      logical = normalize_name(name)
      return false if @loaded[logical]
      code = code_for(logical)
      raise ProgramError, "Cannot load missing program file #{logical}" if code == nil
      encoding = @manifest.sources_default_encoding
      code = code.dup.force_encoding(encoding) if encoding != nil
      @loaded[logical] = true
      Programs.with_runtime(self) { @execution.evaluate(code, virtual_path(logical), 1) }
      true
    end

    def resolve_constant(name)
      @execution.resolve_constant(name)
    end

    def execution_backend
      @manifest.execution.backend
    end

    def box?
      @execution.box?
    end

    def native_box?
      @execution.native_box?
    end

    def dispose_execution(reason = :unload)
      @execution.dispose(reason) if @execution != nil
    end

    def require_file(name)
      candidate_names(name).each do |logical|
        if code_for(logical) != nil
          load_program_file(logical)
          return true
        end
      end
      native = native_for(name)
      if native != nil
        load_native_file(native[0])
        return true
      end
      false
    end

    def require_relative_file(name, caller_path)
      base = logical_path_from_runtime_path(caller_path)
      return false if base == nil
      require_file(join_logical(File.dirname(base), name.to_s))
    end

    def code_for(logical)
      logical = normalize_name(logical)
      return @virtual_files[logical] if @virtual_files.key?(logical)
      physical = physical_path(logical)
      return File.binread(physical) if physical != nil && File.file?(physical)
      nil
    end

    def physical_path(logical = "")
      return nil if @root == nil || @root == ""
      logical = normalize_name(logical)
      return @root if logical == ""
      path = File.expand_path(EltenPath.join(@root, logical))
      root_path = File.expand_path(@root)
      return nil if path != root_path && !path.start_with?(root_path + File::SEPARATOR)
      path
    rescue Exception
      nil
    end

    def virtual_path(logical)
      virtual_prefix + normalize_name(logical)
    end

    def root_path
      @root.to_s
    end

    def asset_path(path)
      physical_path(path)
    end

    def data_dir
      path = Programs.app_data_dir(@entry_id)
      FileUtils.mkdir_p(path) if !File.directory?(path)
      path
    end

    def data_path(path = "")
      path = normalize_name(path)
      return data_dir if path == ""
      full = File.expand_path(EltenPath.join(data_dir, path))
      root = File.expand_path(data_dir)
      raise ProgramError, "Unsafe app data path #{path.inspect}" if full != root && !full.start_with?(root + File::SEPARATOR)
      FileUtils.mkdir_p(File.dirname(full)) if !File.directory?(File.dirname(full))
      full
    end

    def cache_path(path = "")
      path = normalize_name(path)
      root = Programs.app_cache_dir(@entry_id)
      FileUtils.mkdir_p(root) if !File.directory?(root)
      return root if path == ""
      full = File.expand_path(EltenPath.join(root, path))
      root = File.expand_path(root)
      raise ProgramError, "Unsafe app cache path #{path.inspect}" if full != root && !full.start_with?(root + File::SEPARATOR)
      FileUtils.mkdir_p(File.dirname(full)) if !File.directory?(File.dirname(full))
      full
    end

    def read_json(path, default: nil)
      file = data_path(path)
      with_json_file_monitor(file) { read_json_file(file) { default } }
    rescue Exception
      default
    end

    def write_json(path, data)
      file = data_path(path)
      with_json_file_monitor(file) { write_json_file(file, data) }
    end

    def update_json(path, default: nil)
      raise ArgumentError, "update_json requires a block" if !block_given?
      file = data_path(path)
      with_json_file_monitor(file) do
        value = read_json_file(file) { duplicate_json_value(default) }
        yield value
        write_json_file(file, value)
        value
      end
    end

    def read_text(path, default: "")
      file = data_path(path)
      return default if !File.file?(file)
      File.binread(file).to_s.force_encoding(Encoding::UTF_8)
    rescue Exception
      default
    end

    def write_text(path, text)
      write_binary(path, text.to_s.encode(Encoding::UTF_8, invalid: :replace, undef: :replace))
    end

    def read_binary(path, default: "".b)
      file = data_path(path)
      return default if !File.file?(file)
      File.binread(file)
    rescue Exception
      default
    end

    def write_binary(path, data)
      file = data_path(path)
      write_binary_file(file, data)
    end

    def add_sound_asset(logical_path, data: nil, physical_path: nil)
      ext = File.extname(logical_path).downcase
      return if !SOUND_EXTENSIONS.include?(ext)
      name = File.basename(logical_path, ext)
      @sound_assets[name] = SoundAsset.new(self, name, logical_path, physical_path: physical_path, data: data)
    end

    def sound_asset(name)
      @sound_assets[name.to_s]
    end

    def required_assets
      @manifest.required_assets
    end

    def missing_required_assets
      missing = {}
      required_assets.each do |type, names|
        absent = names.reject { |name| required_asset_available?(type, name) }
        missing[type] = absent if !absent.empty?
      end
      missing
    end

    def required_assets_available?
      missing_required_assets.empty?
    end

    def validate_required_assets!
      missing = missing_required_assets
      return true if missing.empty?
      details = missing.map { |type, names| "#{type}: #{names.join(', ')}" }.join("; ")
      raise ProgramError, "Program #{@manifest.name} is missing required assets (#{details})"
    end

    def sound_asset_path(name)
      asset = sound_asset(name)
      asset == nil ? nil : asset.path
    end

    def sound_asset_data(name)
      asset = sound_asset(name)
      asset == nil ? nil : asset.data
    end

    def create_sound_from_asset(name, sample: false, loop: false, effect_buffer: nil, effect_buffer_seconds: nil, &block)
      asset = sound_asset(name)
      return nil if asset == nil
      return asset.create_sound(sample: sample, loop: loop, &block) if effect_buffer == nil && effect_buffer_seconds == nil
      options = { :sample => sample, :loop => loop }
      options[:effect_buffer] = effect_buffer if effect_buffer != nil
      options[:effect_buffer_seconds] = effect_buffer_seconds if effect_buffer_seconds != nil
      asset.create_sound(**options, &block)
    end

    def create_spatial_sound_from_asset(name, position:, sample: false, loop: false, interpolation: :bilinear, effect_buffer: nil, effect_buffer_seconds: nil, &block)
      asset = sound_asset(name)
      return nil if asset == nil
      asset.create_spatial_sound(
        position: position,
        sample: sample,
        loop: loop,
        interpolation: interpolation,
        effect_buffer: effect_buffer,
        effect_buffer_seconds: effect_buffer_seconds,
        &block
      )
    end

    def sound_pool(max_voices: SoundPool::DEFAULT_MAX_VOICES)
      if @sound_pool == nil || @sound_pool.closed?
        @sound_pool = SoundPool.new(max_voices: max_voices)
      else
        @sound_pool.max_voices = max_voices
      end
      @sound_pool
    end

    def play_sound_from_asset(name, volume: 1.0, sample: false, loop: false, spatial: nil, interpolation: :bilinear, effect_buffer: nil, effect_buffer_seconds: nil, max_voices: SoundPool::DEFAULT_MAX_VOICES)
      if spatial == nil
        sound = create_sound_from_asset(
          name,
          sample: sample,
          loop: loop,
          effect_buffer: effect_buffer,
          effect_buffer_seconds: effect_buffer_seconds
        )
      else
        sound = create_spatial_sound_from_asset(
          name,
          position: spatial,
          sample: sample,
          loop: loop,
          interpolation: interpolation,
          effect_buffer: effect_buffer,
          effect_buffer_seconds: effect_buffer_seconds
        )
      end
      return nil if sound == nil
      sound.volume = volume.to_f
    rescue Exception => e
      Log.warning("Managed program sound #{name} failed: #{e.class}: #{e.message}")
      sound.close rescue nil
      nil
    else
      begin
        yield sound if block_given?
      rescue Exception
        sound.close rescue nil
        raise
      end
      begin
        sound_pool(max_voices: max_voices).play(sound)
      rescue Exception => e
        Log.warning("Managed program sound #{name} failed: #{e.class}: #{e.message}")
        sound.close rescue nil
        nil
      end
    end

    def close_sound_pool
      @sound_pool.close if @sound_pool != nil
      @sound_pool = nil
      nil
    end

    def managed_resources
      if @managed_resources == nil || @managed_resources.closed?
        @managed_resources = EltenAPI::Resources::Registry.new
      end
      @managed_resources
    end

    def manage(resource, release: :close, &block)
      managed_resources.manage(resource, release: release, &block)
    end

    def release(resource, close: false)
      @managed_resources != nil && @managed_resources.release(resource, close: close)
    end

    def close_managed_resources
      @managed_resources == nil ? 0 : @managed_resources.close
    end

    def language_data(code)
      code = normalize_language_code(code)
      data = @language_files[code]
      return data if data != nil
      path = physical_path(EltenPath.join("locale", "#{code}.mo"))
      return File.binread(path) if path != nil && File.file?(path)
      nil
    end

    def play_app_sound(name, volume: 100, pitch: 100, pan: 50, ignore_elten_volume: false)
      asset = sound_asset(name)
      asset != nil && asset.play(volume: volume, pitch: pitch, pan: pan, ignore_elten_volume: ignore_elten_volume)
    rescue Exception => e
      Log.warning("Program sound #{name} failed: #{e.class}: #{e.message}")
      false
    end

    def materialize_asset(logical_path, data)
      file = cache_path(EltenPath.join("assets", logical_path))
      File.binwrite(file, data.to_s.b) if !File.file?(file) || File.size(file) != data.to_s.bytesize
      file
    end

    def materialize_native_files
      return if @native_materialized
      platform_prefix = Programs.platform_target.downcase + "/"
      @native_files.each do |logical, data|
        next if !logical.start_with?(platform_prefix)
        relative = logical[platform_prefix.size..-1]
        file = cache_path(EltenPath.join("native", relative))
        File.binwrite(file, data.to_s.b) if !File.file?(file) || File.size(file) != data.to_s.bytesize
      end
      @native_materialized = true
    end

    def logical_source_path(path)
      logical_path_from_runtime_path(path)
    end

    private

    def with_json_file_monitor(file)
      monitor = @json_file_monitors_guard.synchronize do
        entry = (@json_file_monitors[file] ||= [Monitor.new, 0])
        entry[1] += 1
        entry[0]
      end
      monitor.synchronize { yield }
    ensure
      if monitor != nil
        @json_file_monitors_guard.synchronize do
          entry = @json_file_monitors[file]
          if entry != nil && entry[0].equal?(monitor)
            entry[1] -= 1
            @json_file_monitors.delete(file) if entry[1] == 0
          end
        end
      end
    end

    def read_json_file(file)
      return yield if !File.file?(file)
      begin
        JSON.parse(File.binread(file))
      rescue Exception
        yield
      end
    end

    def write_json_file(file, data)
      payload = JSON.generate(data)
      payload = payload.to_s.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
      write_binary_file(file, payload)
    end

    def duplicate_json_value(value)
      JSON.parse(JSON.generate(value))
    end

    def write_binary_file(file, data)
      tmp = file + ".tmp-#{$$}-#{Thread.current.object_id}"
      File.binwrite(tmp, data.to_s.b)
      FileUtils.mv(tmp, file)
      true
    ensure
      File.delete(tmp) if tmp != nil && File.file?(tmp) rescue nil
    end

    def collect_physical_sound_assets
      audio = physical_path("Audio")
      return if audio == nil || !File.directory?(audio)
      Dir.children(audio).each do |entry|
        path = File.join(audio, entry)
        add_sound_asset("Audio/#{entry}", physical_path: path) if File.file?(path)
      end
    rescue Exception => e
      Log.warning("Cannot collect program sound assets for #{@entry_id}: #{e.class}: #{e.message}")
    end

    def required_asset_available?(type, name)
      case type.to_s
      when "sounds"
        return true if sound_asset(name) != nil
        extension = File.extname(name).downcase
        extension != "" && sound_asset(File.basename(name, extension)) != nil
      when "files"
        logical = normalize_name(name)
        @virtual_files.key?(logical) || begin
          path = physical_path(logical)
          path != nil && File.file?(path)
        end
      when "languages"
        language_data(name) != nil
      when "native"
        native_for(name) != nil
      else
        false
      end
    end

    def candidate_names(name)
      base = normalize_name(name)
      values = [base]
      values << "#{base}.rb" if File.extname(base) == ""
      values << EltenPath.join(base, "__app.rb") if File.extname(base) == ""
      if !base.start_with?("gems/")
        @gem_load_paths.each do |load_path|
          gem_base = join_logical(load_path, base)
          values << gem_base
          values << "#{gem_base}.rb" if File.extname(gem_base) == ""
        end
      end
      values.uniq
    end

    def native_for(name)
      native_candidate_names(name).each do |candidate|
        logical = @native_lookup[candidate]
        return [logical, @native_files[logical]] if logical != nil && @native_files.key?(logical)
      end
      nil
    end

    def native_candidate_names(name)
      ext = Programs.native_extension
      base = normalize_name(name)
      values = [base]
      values << "#{base}#{ext}" if File.extname(base) == ""
      values << "#{base}.so" if File.extname(base) == "" && ext != ".so"
      if !base.start_with?("gems/")
        @gem_load_paths.each do |load_path|
          gem_base = join_logical(load_path, base)
          values << gem_base
          values << "#{gem_base}#{ext}" if File.extname(gem_base) == ""
          values << "#{gem_base}.so" if File.extname(gem_base) == "" && ext != ".so"
        end
      end
      values.map { |value| normalize_name(value).downcase }.uniq
    end

    def load_native_file(logical)
      return false if @native_loaded[logical]
      materialize_native_files
      relative = logical.sub(/\A#{Regexp.escape(Programs.platform_target.downcase)}\//, "")
      path = cache_path(EltenPath.join("native", relative))
      @native_loaded[logical] = true
      begin
        Programs.original_require(path)
      rescue Exception
        @native_loaded.delete(logical)
        raise
      end
      true
    end

    def collect_gem_load_paths
      paths = @virtual_files.keys.grep(/\Agems\/[^\/]+\/lib\//).map { |file| file.sub(/\/lib\/.*\z/, "/lib") }
      gems_root = physical_path("gems")
      if gems_root != nil && File.directory?(gems_root)
        Dir.glob(File.join(gems_root, "*", "lib")).each do |path|
          rel = EltenPath.relative_from(path, @root) rescue nil
          paths << normalize_name(rel) if rel != nil
        end
      end
      paths.uniq.sort
    end

    def build_native_lookup
      lookup = {}
      platform_prefix = Programs.platform_target.downcase + "/"
      @native_files.keys.each do |logical|
        next if !logical.start_with?(platform_prefix)
        relative = logical[platform_prefix.size..-1]
        native_aliases(relative).each { |key| lookup[key] ||= logical }
      end
      lookup
    end

    def native_aliases(relative)
      relative = normalize_name(relative).downcase
      values = [relative, relative.sub(/\.(so|bundle|dll|dylib)\z/i, "")]
      if (index = relative.index("/lib/")) != nil
        tail = relative[(index + 5)..-1]
        values << tail
        values << tail.sub(/\.(so|bundle|dll|dylib)\z/i, "")
      end
      if (index = relative.index("/extensions/")) != nil
        tail = relative[(index + 12)..-1]
        values << tail
        values << tail.sub(/\.(so|bundle|dll|dylib)\z/i, "")
      end
      values << File.basename(relative)
      values << File.basename(relative).sub(/\.(so|bundle|dll|dylib)\z/i, "")
      values.compact.reject { |value| value == "" }.uniq
    end

    def logical_path_from_runtime_path(path)
      normalized = path.to_s.tr("\\", "/")
      return normalized[virtual_prefix.size..-1] if normalized.start_with?(virtual_prefix)
      physical = File.expand_path(path).tr("\\", "/").downcase rescue nil
      root = File.expand_path(@root).tr("\\", "/").downcase rescue nil
      return nil if physical == nil || root == nil
      return "" if physical == root
      return physical[(root.size + 1)..-1] if physical.start_with?(root + "/")
      nil
    end

    def join_logical(base, path)
      parts = []
      (normalize_name(base).split("/") + normalize_name(path).split("/")).each do |part|
        next if part == "" || part == "."
        part == ".." ? parts.pop : parts << part
      end
      parts.join("/")
    end

    def normalize_name(name)
      name.to_s.tr("\\", "/").sub(/\A\.\//, "")
    end

    def normalize_language_code(code)
      code.to_s[0, 2].to_s.downcase
    end
  end

  class << self
    include EltenAPI

    def pathindexed?
      current_runtime != nil
    end

    def current_runtime
      Thread.current[:elten_program_runtime]
    end

    def current_execution_backend
      runtime = current_runtime
      runtime == nil ? nil : runtime.execution_backend
    end

    def box?
      runtime = current_runtime
      runtime != nil && runtime.box?
    end

    def native_box?
      runtime = current_runtime
      runtime != nil && runtime.native_box?
    end

    def native_box_available?
      Execution.native_box_available?
    end

    def with_runtime(runtime)
      previous = Thread.current[:elten_program_runtime]
      Thread.current[:elten_program_runtime] = runtime
      yield
    ensure
      Thread.current[:elten_program_runtime] = previous
    end

    def runtime_registered?(runtime)
      return false if runtime == nil
      @@runtimes.values.any? { |registered| registered.equal?(runtime) }
    end

    def register_runtime(runtime)
      @@runtimes[runtime.entry_id] = runtime
      @@runtime_by_prefix[runtime.virtual_prefix] = runtime
      if runtime.root.to_s != ""
        root = File.expand_path(runtime.root).tr("\\", "/").downcase rescue nil
        @@runtime_by_root[root] = runtime if root != nil
      end
    ensure
      @@runtime_path_cache = {}
    end

    def namespace_for(manifest)
      Object.const_set(:EltenPrograms, Module.new) if !Object.const_defined?(:EltenPrograms, false)
      root = Object.const_get(:EltenPrograms)
      name = manifest.namespace_name.to_sym
      if root.const_defined?(name, false)
        namespace = root.const_get(name, false)
        return namespace if runtime_namespace_active?(namespace)
        root.send(:remove_const, name)
      end
      root.const_set(name, Module.new)
    end

    def unregister_runtime(runtime, reason = :unload)
      return if runtime == nil
      classes = @@bypaths[runtime.entry_id] || []
      classes.each do |program|
        program.close_app_cache if program.respond_to?(:close_app_cache)
      end
      if defined?(EltenAPI::Scheduler)
        EltenAPI::Scheduler.unregister_program_runtime(runtime, reason,
          :remove_state => reason.to_sym == :uninstall)
      end
      runtime.close_managed_resources if runtime.respond_to?(:close_managed_resources)
      runtime.close_sound_pool if runtime.respond_to?(:close_sound_pool)
      MediaFinders.unregister_owner(runtime) if defined?(MediaFinders) && MediaFinders.respond_to?(:unregister_owner)
      MediaEncoders.unregister_owner(runtime) if defined?(MediaEncoders) && MediaEncoders.respond_to?(:unregister_owner)
      Extensions.unregister_runtime(runtime, reason) if defined?(Extensions)
      remove_program_locale(runtime) if respond_to?(:remove_program_locale, true)
      @@runtimes.delete(runtime.entry_id) if @@runtimes[runtime.entry_id].equal?(runtime)
      @@runtime_by_prefix.delete(runtime.virtual_prefix)
      root = File.expand_path(runtime.root).tr("\\", "/").downcase rescue nil
      @@runtime_by_root.delete(root) if root != nil
      @@runtime_path_cache = {}
      if runtime.respond_to?(:dispose_execution)
        runtime.dispose_execution(reason)
      else
        remove_runtime_namespace(runtime)
      end
    end

    def runtime_namespace_active?(namespace)
      @@runtimes.each_value.any? { |runtime| runtime.namespace.equal?(namespace) }
    end

    def remove_runtime_namespace(runtime)
      return if runtime == nil || runtime_namespace_active?(runtime.namespace)
      return if !Object.const_defined?(:EltenPrograms, false)
      root = Object.const_get(:EltenPrograms)
      name = runtime.manifest.namespace_name.to_sym
      return if !root.const_defined?(name, false)
      return if !root.const_get(name, false).equal?(runtime.namespace)
      root.send(:remove_const, name)
    rescue Exception => e
      Log.warning("Cannot remove program namespace #{runtime.manifest.namespace_name}: #{e.class}: #{e.message}")
    end

    def remove_all_program_namespaces
      Object.send(:remove_const, :EltenPrograms) if Object.const_defined?(:EltenPrograms, false)
    rescue Exception => e
      Log.warning("Cannot remove program namespaces: #{e.class}: #{e.message}")
    end

    def platform_family
      if defined?(EltenSystemHelpers) && EltenSystemHelpers.respond_to?(:platform_os)
        EltenSystemHelpers.platform_os.to_s
      elsif defined?(EltenBoot) && EltenBoot.respond_to?(:platform_tags)
        EltenBoot.platform_tags.first.to_s.split("-", 2).first
      else
        "unknown"
      end
    end

    def platform_target
      return EltenSystemHelpers.platform_target if defined?(EltenSystemHelpers) && EltenSystemHelpers.respond_to?(:platform_target)
      cpu = RbConfig::CONFIG["host_cpu"].to_s.downcase
      arch = cpu =~ /arm|aarch64/ ? "arm64" : (cpu =~ /64/ ? "x64" : "x86")
      "#{platform_family}-#{arch}"
    end

    def elten_api_version
      ELTEN_API_VERSION
    end

    def eltenlink_contract_version
      ELTENLINK_CONTRACT_VERSION
    end

    def api_version_compatible?(required)
      required_parts = parse_api_version(required)
      current_parts = parse_api_version(ELTEN_API_VERSION)
      return false if required_parts == nil || current_parts == nil
      max = [required_parts.size, current_parts.size].max
      required_parts += [0] * (max - required_parts.size)
      current_parts += [0] * (max - current_parts.size)
      return false if required_parts[0] != current_parts[0]
      (current_parts <=> required_parts).to_i >= 0
    end

    def eltenlink_contract_version_compatible?(required)
      required_parts = parse_api_version(required)
      current_parts = parse_api_version(ELTENLINK_CONTRACT_VERSION)
      return false if required_parts == nil || required_parts.size < 2 || current_parts == nil
      required_parts[0, 2] == current_parts[0, 2]
    end

    # Uploads an .eltsetup package using the current authenticated EltenLink
    # session. Set priority in publication[:branches] for new installs.
    # The branches argument selects upload targets regardless of their priority.
    def upload_package(file, original_filename: nil, uuid: nil, timeout: nil, cancellation_token: nil, branches: nil, publication: nil)
      EltenLink::Apps.upload_package(
        EltenLink.client(nil),
        file,
        uuid: uuid,
        original_filename: original_filename,
        branches: branches,
        publication: publication,
        timeout: timeout,
        cancellation_token: cancellation_token
      )
    end

    def publications(uuid: nil)
      EltenLink::Apps.publications(EltenLink.client(nil), uuid: uuid)
    end

    # Branch priority is 0 for the main branch and 1-255 for other branches.
    # Lower numbers win on first install. Changes never switch installed programs.
    def configure_publication(publication)
      EltenLink::Apps.configure_publication(EltenLink.client(nil), publication)
    end

    def setup_package_info(file)
      open_zip(file) do |zip|
        entries = zip_entries(zip)
        setup_file = entries.find { |entry| normalize_entry_name(entry.name) == "__manifest.json" }
        raise ProgramError, "Missing __manifest.json in #{file}" if setup_file == nil
        setup_payload = setup_payload_from_json(zip_read(setup_file), "#{file}:__manifest.json")
        packages = entries.select do |entry|
          name = normalize_entry_name(entry.name)
          !name.end_with?("/") && File.extname(name).downcase == ".eltenapp"
        end
        raise ProgramError, "Missing eltenapp payload in #{file}" if packages.empty?
        raise ProgramError, "More than one eltenapp payload in #{file}" if packages.size > 1
        payload_entries = entries.map { |entry| normalize_entry_name(entry.name) }.reject do |name|
          name == "" || name.end_with?("/") || name == "__manifest.json"
        end
        app_entry = packages[0]
        app_name = normalize_entry_name(app_entry.name)
        app_manifest = EltenAppPackage.manifest_from_data(zip_read(app_entry), "#{file}:#{app_name}")
        validate_setup_payload!(setup_payload, app_manifest, file, app_name)
        {
          :payload => setup_payload,
          :manifest => app_manifest,
          :entry => app_name,
          :entries => payload_entries,
          :single_file => payload_entries.size == 1 && payload_entries[0] == app_name,
          :size => (File.size(file) rescue 0)
        }
      end
    rescue Zip::Error => e
      raise ProgramError, "Invalid setup ZIP #{file}: #{e.message}"
    end

    def open_zip(file, &block)
      require "zip"
      Zip::File.open(file, &block)
    end

    def zip_entries(zip)
      zip.entries
    end

    def zip_read(entry)
      entry.get_input_stream { |io| io.read }
    end

    def zip_extract(entry, destination)
      FileUtils.mkdir_p(File.dirname(destination))
      entry.get_input_stream do |input|
        File.open(destination, "wb") do |output|
          while (chunk = input.read(64 * 1024))
            output.write(chunk)
          end
        end
      end
    end

    def safe_zip_entry_name(entry)
      name = normalize_entry_name(entry.respond_to?(:name) ? entry.name : entry.to_s)
      raise ProgramError, "Unsafe package path #{name}" if name == "" || name.start_with?("/") || name.split("/").include?("..") || name.include?(":")

      name
    end

    def zip_directory_entry?(entry)
      name = entry.respond_to?(:name) ? entry.name.to_s : entry.to_s
      name.end_with?("/") || (entry.respond_to?(:directory?) && entry.directory?)
    end

    def validate_setup_package!(file)
      setup_package_info(file)[:payload]
    end

    def require_in_current_program(name)
      runtime = current_runtime || runtime_from_caller
      return false if runtime == nil
      runtime.require_file(name)
    rescue ProgramError => e
      Log.error("Program require failed: #{e.message}")
      false
    end

    def require_relative_in_current_program(name, caller_path)
      runtime = runtime_from_path(caller_path)
      return false if runtime == nil
      runtime.require_relative_file(name, caller_path)
    rescue ProgramError => e
      Log.error("Program require_relative failed: #{e.message}")
      false
    end

    def original_require(path)
      Object.new.send(:__elten_program_original_require, path)
    end

    def native_extension
      return EltenSystemHelpers.native_extension if defined?(EltenSystemHelpers) && EltenSystemHelpers.respond_to?(:native_extension)
      ".so"
    end

    def runtime_from_caller
      return nil if @@runtime_by_prefix.empty? && @@runtime_by_root.empty?
      previous_path = nil
      caller_locations(2, 12).each do |location|
        path = location.absolute_path || location.path
        next if path == previous_path
        previous_path = path
        runtime = runtime_from_path(path)
        return runtime if runtime != nil
      end
      nil
    end

    def runtime_from_path(path)
      return nil if path == nil
      path = path.to_s
      cache = @@runtime_path_cache
      return cache[path] if cache.key?(path)
      if path.start_with?("eltenapp:")
        prefix = path.tr("\\", "/")[%r{\Aeltenapp://[^/]+/}]
        runtime = @@runtime_by_prefix[prefix]
        return runtime if runtime != nil
      end
      return nil if @@runtime_by_root.empty?
      if path.start_with?("~") || path.match?(%r{\A[A-Za-z]:(?![/\\])})
        path = File.expand_path(path) rescue nil
        return nil if path == nil
      end
      directory = (File.absolute_path?(path) ? nil : Dir.pwd) rescue nil
      key = directory == nil ? path : [directory, path.dup.freeze]
      cache.fetch(key) do
        physical = File.expand_path(path, directory).tr("\\", "/").downcase rescue nil
        runtime = nil
        if physical != nil
          @@runtime_by_root.each do |root, candidate|
            if physical == root || (physical.start_with?(root) && physical.getbyte(root.bytesize) == 47)
              runtime = candidate
              break
            end
          end
        end
        cache.shift if cache.size >= 4096
        cache[key] = runtime
      end
    end

    def runtime_for(target)
      cls = target.is_a?(Class) ? target : target.class
      if cls.respond_to?(:app_runtime)
        runtime = cls.app_runtime
        return runtime if runtime.is_a?(Runtime)
      end
      class_name = Module.instance_method(:name).bind(cls).call.to_s
      return nil if class_name == ""
      @@runtimes.each_value do |runtime|
        namespace = runtime.namespace.name.to_s
        return runtime if class_name == namespace || class_name.start_with?(namespace + "::")
      end
      nil
    rescue StandardError
      nil
    end

    def runtime_from_error(error, scene=nil)
      return nil if !error.is_a?(StandardError)
      associated = error.instance_variable_get(:@elten_program_runtime)
      return associated if associated.is_a?(Runtime)
      Array(error.backtrace_locations).each do |location|
        [location.path, location.absolute_path].compact.uniq.each do |path|
          runtime = runtime_from_path(path)
          return runtime if runtime != nil
        end
      end
      Array(error.backtrace).each do |line|
        path = line.to_s.sub(/:\d+(?::in .*)?\z/, "")
        runtime = runtime_from_path(path)
        return runtime if runtime != nil
      end
      runtime_for(error.class) || (scene == nil ? nil : runtime_for(scene))
    rescue StandardError
      nil
    end

    def associate_error_runtime(error, runtime)
      error.instance_variable_set(:@elten_program_runtime, runtime) if error != nil && runtime.is_a?(Runtime)
      error
    rescue StandardError
      error
    end

    def handle_execution_error(error, scene=nil)
      runtime = runtime_from_error(error, scene)
      return false if runtime == nil
      begin
        finalize_scene_after_error(scene) if scene != nil && runtime_for(scene).equal?(runtime)
        report_execution_error(scene || error.class, error, runtime: runtime)
      rescue Exception => handler_error
        Log.error("Cannot handle program error: #{handler_error.class}: #{handler_error.message}") if defined?(Log)
      end
      true
    end

    def finalize_scene_after_error(scene)
      return if scene == nil
      if defined?(Program) && scene.is_a?(Program)
        scene.finalize(reason: :error)
      elsif scene.respond_to?(:close, true)
        scene.__send__(:close)
      end
    rescue Exception => error
      Log.error("Program cleanup failed: #{error.class}: #{error.message}\n#{Array(error.backtrace).join("\n")}")
    end

    def report_execution_error(target, error, runtime: nil)
      runtime ||= runtime_for(target)
      name = program_display_name(target, runtime)
      raw_trace = Array(error.backtrace).join("\n")
      Log.error("Program #{name} failed: #{error.class}: #{error.message}\n#{raw_trace}")
      error_name = clean_program_identifier(error.class.name.to_s, runtime)
      message = clean_program_identifier(error.message.to_s, runtime)
      trace = clean_program_backtrace(error, runtime)
      details = "#{error_name}: #{message}"
      details += "\n\n#{p_("Program", "Backtrace:")}\n#{trace.join("\n")}" if trace.size > 0
      input_text(
        p_("Program", "Error in program %{name}") % { name: name },
        flags: EditBox::Flags::MultiLine | EditBox::Flags::ReadOnly,
        text: details,
        escapable: true
      )
    rescue Exception => report_error
      Log.error("Cannot display program error: #{report_error.class}: #{report_error.message}") if defined?(Log)
    end

    def program_display_name(target, runtime=nil)
      name = runtime.manifest.name.to_s if runtime != nil
      cls = target.is_a?(Class) ? target : target.class
      name = cls.name.to_s if name == nil || name == ""
      clean_program_identifier(name, runtime)
    rescue StandardError
      p_("Program", "Unknown program")
    end

    def clean_program_backtrace(error, runtime=nil)
      locations = Array(error.backtrace_locations)
      if locations.size == 0
        return Array(error.backtrace).map { |line| clean_program_identifier(line, runtime) }
      end
      if runtime != nil
        last_program_frame = locations.rindex { |location| logical_program_path(location, runtime) != nil }
        locations = locations[0..last_program_frame] if last_program_frame != nil
      end
      locations.map do |location|
        path = display_backtrace_path(location, runtime)
        label = clean_program_identifier(location.base_label.to_s, runtime)
        line = location.lineno.to_i
        label == "" ? "#{path}:#{line}" : "#{path}:#{line}:in #{label}"
      end
    end

    def display_backtrace_path(location, runtime=nil)
      logical = logical_program_path(location, runtime)
      return logical if logical != nil
      path = (location.path || location.absolute_path).to_s
      path = clean_program_identifier(path, runtime).tr("\\", "/")
      src_index = path.rindex("/src/")
      return path[(src_index + 1)..-1] if src_index != nil
      gems_index = path.rindex("/gems/")
      return path[(gems_index + 1)..-1] if gems_index != nil
      absolute = path.start_with?("/") || path.start_with?("//") || path.match?(/\A[A-Za-z]:\//)
      absolute ? File.basename(path) : path
    rescue StandardError
      File.basename(location.path.to_s)
    end

    def logical_program_path(location, runtime)
      return nil if runtime == nil
      [location.path, location.absolute_path].compact.uniq.each do |candidate|
        logical = runtime.logical_source_path(candidate)
        return logical if logical != nil && logical != ""
      end
      nil
    rescue StandardError
      nil
    end

    def clean_program_identifier(value, runtime=nil)
      text = value.to_s.dup
      if runtime != nil
        text.gsub!(runtime.virtual_prefix, "")
        namespace = runtime.namespace.name.to_s
        text.gsub!(namespace + "::", "") if namespace != ""
        text.gsub!(namespace, runtime.manifest.name.to_s) if namespace != ""
      end
      text.gsub!(%r{eltenapp://[0-9a-f-]+/}i, "")
      text.gsub!(/EltenPrograms::P[0-9a-f]+::/i, "")
      text
    end

    def register(cls, path = nil, listed = nil, initialize_class: true)
      return if !cls.is_a?(Class)
      listed = (cls < Program) if listed == nil
      if path != nil
        Log.debug("Registering class #{cls} to program #{path}")
        @@bypaths[path] ||= []
        @@bypaths[path].push(cls) if !@@bypaths[path].include?(cls)
      else
        Log.warning("Registered program class without identification: #{cls}")
      end
      if listed
        added = !@@programs.include?(cls)
        @@programs.push(cls) if added
        if added
          activate_program_class(cls)
          initialize_program_class(cls) if initialize_class
        end
      end
    end

    def activate_program_class(cls)
      return if !cls.is_a?(Class) || !cls.respond_to?(:activate)
      runtime = runtime_for(cls)
      with_runtime(runtime) { cls.activate }
    end

    def discover(cls)
      return if !cls.is_a?(Class)
      return if cls == Program || !(cls < Program)
      runtime = current_runtime || runtime_from_caller
      if runtime != nil
        Log.debug("Discovered program class #{cls.name || cls.inspect}")
      else
        Log.debug("Registered new program class #{cls.name || cls.inspect}")
        register(cls)
      end
    end

    def initialize_program_class(cls)
      return if !cls.is_a?(Class)
      runtime = runtime_for(cls)
      Thread.new do
        begin
          with_runtime(runtime) do
            cls.init
            user_menu = cls.respond_to?(:user_menu_options) ? cls.user_menu_options : {}
            if user_menu.is_a?(Hash) && !user_menu.empty?
              $usermenuextra = {} if $usermenuextra == nil
              user_menu.each do |key, value|
                $usermenuextra[key] = [cls] + Array(value)
              end
            end
          end
        rescue Exception => e
          Log.error("Error loading program #{cls}: #{e}, #{e.backtrace}")
        end
      end
    end

    def unregister(program)
      program.close_app_cache if program.is_a?(Class) && program.respond_to?(:close_app_cache)
      i = 0
      while i < @@listeners.size
        if @@listeners[i].cls == program
          @@listeners.delete_at(i)
        else
          i += 1
        end
      end
      Log.debug("Unregistering program class #{program}")
      return if !program.is_a?(Class)
      @@programs.delete(program)
      if $usermenuextra.is_a?(Hash)
        $usermenuextra.delete_if { |_key, value| value.is_a?(Array) && value[0] == program }
      end
      QuickActions.unregister_program(program) if defined?(QuickActions) && QuickActions.respond_to?(:unregister_program)
      MediaFinders.unregister(program) if defined?(MediaFinders) && MediaFinders.list.include?(program)
      MediaEncoders.unregister(program) if defined?(MediaEncoders) && MediaEncoders.list.include?(program)
      EditBox.unregister_class(program) if defined?(EditBox)
    end

    def delete(path, reason: :unload)
      Log.info("Deleting program #{path}")
      forget_package_metadata(path) if reason == :reload || reason == :uninstall
      runtime = @@runtimes[path]
      if runtime != nil && runtime.equal?(current_runtime)
        Log.warning("Cannot unload program #{path} while it is executing")
        return false
      end
      classes = @@bypaths[path] || []
      removed = runtime != nil || classes.size > 0
      unregister_runtime(runtime, reason)
      @@bypaths.delete(path)
      @@configs.delete(path)
      classes.each { |cls| unregister(cls) }
      removed
    end

    def delete_all(reason = :unload)
      Log.info("Flushing programs data")
      @@bypaths.keys.dup.each { |key| delete(key, :reason => reason) }
      count = @@programs.size
      unregister(@@programs[0]) while @@programs.size > 0
      @@configs.clear
      @@runtimes.each_value { |runtime| remove_program_locale(runtime) } if respond_to?(:remove_program_locale, true)
      @@runtimes.clear
      @@runtime_by_prefix.clear
      @@runtime_by_root.clear
      @@runtime_path_cache = {}
      remove_all_program_namespaces
      count
    end

    def appsdata_dir
      if defined?(Dirs) && Dirs.respond_to?(:appsdata) && Dirs.appsdata.to_s != ""
        Dirs.appsdata
      elsif defined?(Dirs) && Dirs.respond_to?(:apps) && Dirs.apps.to_s != ""
        File.dirname(Dirs.apps)
      else
        "apps"
      end
    end

    def apps_registry_file
      EltenPath.join(appsdata_dir, "apps.json")
    end

    def apps_data_root
      EltenPath.join(appsdata_dir, "data")
    end

    def apps_cache_root
      EltenPath.join(appsdata_dir, "cache")
    end

    def entry_storage_id(entry)
      name = normalize_entry_name(entry.to_s).split("/")[0].to_s
      name = name.sub(/\.eltenapp\z/i, "")
      name = name.gsub(/[\\\/:*?"<>|]/, "_").strip
      name == "" ? "program" : name
    end

    def app_data_dir(entry)
      EltenPath.join(apps_data_root, storage_id_for_entry(entry))
    end

    def app_cache_dir(entry)
      EltenPath.join(apps_cache_root, storage_id_for_entry(entry))
    end

    def apps_registry
      return @@apps_registry_cache if @@apps_registry_cache != nil
      file = apps_registry_file
      return @@apps_registry_cache = { "apps" => {} } if !File.file?(file)
      data = JSON.parse(File.binread(file).to_s)
      apps = data.is_a?(Hash) && data["apps"].is_a?(Hash) ? data["apps"] : {}
      @@apps_registry_cache = { "apps" => apps }
    rescue Exception => e
      Log.warning("Ignoring invalid apps registry #{file}: #{e.class}: #{e.message}")
      @@apps_registry_cache = { "apps" => {} }
    end

    def save_apps_registry(registry)
      file = apps_registry_file
      FileUtils.mkdir_p(File.dirname(file))
      apps = registry.is_a?(Hash) && registry["apps"].is_a?(Hash) ? registry["apps"] : {}
      apps.each_value do |record|
        next if !record.is_a?(Hash)
        record.delete("entry")
        record.delete("installation_source_path")
      end
      tmp = "#{file}.tmp-#{$$}-#{Thread.current.object_id}"
      File.binwrite(tmp, JSON.pretty_generate({ "apps" => apps }))
      FileUtils.mv(tmp, file)
      @@apps_registry_cache = { "apps" => apps }
      @@client_apps_revision += 1
      true
    rescue Exception => e
      Log.warning("Cannot save apps registry #{file}: #{e.class}: #{e.message}")
      false
    ensure
      File.delete(tmp) if tmp != nil && File.file?(tmp) rescue nil
    end

    def registry_record(entry)
      apps_registry["apps"][storage_id_for_entry(entry)]
    end

    def registry_known?(entry)
      registry_record(entry) != nil
    end

    def registry_loaded?(entry)
      record = registry_record(entry)
      record.is_a?(Hash) && record["loaded"] == true
    end

    def registry_uuid_for_storage_id(storage_id)
      record = apps_registry["apps"][storage_id.to_s]
      record.is_a?(Hash) ? record["uuid"].to_s : ""
    end

    def registry_storage_id_for_uuid(uuid)
      uuid = uuid.to_s.downcase
      return "" if uuid == ""
      apps_registry["apps"].each do |storage_id, record|
        next if !record.is_a?(Hash)
        return storage_id.to_s if record["uuid"].to_s.downcase == uuid
      end
      ""
    end

    def storage_id_for_entry(entry, uuid: nil)
      uuid = uuid.to_s.downcase
      if uuid == ""
        begin
          source = discover_source(entry, metadata_only: true)
          uuid = source[:manifest].id.to_s.downcase if source != nil && source[:manifest] != nil
        rescue Exception
        end
      end
      registered = registry_storage_id_for_uuid(uuid)
      return registered if registered != ""
      entry_storage_id(entry)
    end

    def remove_registry_storage(storage_id)
      storage_id = storage_id.to_s
      return false if storage_id == ""
      registry = apps_registry
      apps = registry["apps"]
      return false if !apps.is_a?(Hash)
      removed = apps.delete(storage_id) != nil
      save_apps_registry(registry) if removed
      removed
    end

    def cleanup_uninstalled_program(storage_id, entry: nil, remove_data: false)
      storage_id = storage_id.to_s
      return false if storage_id == "" && (entry == nil || entry.to_s == "")
      EltenAPI::Scheduler.remove_program(storage_id) if defined?(EltenAPI::Scheduler) && storage_id != ""
      remove_app_storage_path(Dirs.apps, entry) if entry != nil && entry.to_s != ""
      if remove_data && storage_id != ""
        remove_app_storage_path(apps_data_root, storage_id)
        remove_app_storage_path(apps_cache_root, storage_id)
        remove_registry_storage(storage_id)
      end
      @@client_apps_revision += 1
      true
    end

    def remove_app_storage_path(root, storage_id)
      root_path = File.expand_path(root.to_s).tr("\\", "/")
      target_path = File.expand_path(EltenPath.join(root.to_s, storage_id.to_s)).tr("\\", "/")
      compared_root = root_path
      compared_target = target_path
      if RUBY_PLATFORM =~ /mswin|mingw/i
        compared_root = compared_root.downcase
        compared_target = compared_target.downcase
      end
      raise ProgramError, "Invalid program storage path" if compared_target == compared_root || !compared_target.start_with?(compared_root + "/")
      FileUtils.rm_rf(target_path) if File.exist?(target_path)
      true
    rescue Exception => error
      Log.warning("Program storage cleanup failed for #{storage_id}: #{error.class}: #{error.message}")
      false
    end
    private :remove_app_storage_path

    def installed_branch(record)
      return nil unless record.is_a?(Hash)
      case normalize_installation_source(record["installation_source"])
      when "file" then "local"
      when "server" then record["branch"]
      end
    end

    def restore_default_branches(changes)
      return false if changes.empty?

      apps = apps_registry["apps"].dup
      changed = false
      apps.each do |key, record|
        next unless record.is_a?(Hash) && record["installation_source"] == "server"
        branch = changes[record["uuid"].to_s.downcase]
        next unless branch && installed_branch(record) == branch

        apps[key] = record.merge("branch" => nil, "release_id" => nil)
        changed = true
      end
      changed && save_apps_registry("apps" => apps)
    end

    def same_release?(remote, digest, release_id)
      return remote.sha256 == digest if remote.sha256
      remote.release_id && remote.release_id == release_id
    end

    def switch_installed_branch(installed, remote)
      registry = apps_registry
      key = installed.storage_id
      record = registry["apps"].fetch(key)
      unless record["uuid"].to_s.casecmp?(remote.id) && same_release?(remote, record["package_sha256"], record["release_id"])
        raise ProgramError, "Program has changed"
      end
      updated = record.merge("installation_source" => "server", "branch" => remote.branch, "release_id" => remote.release_id)
      raise ProgramError, "Cannot save program branch" unless save_apps_registry("apps" => registry["apps"].merge(key => updated))
    end

    def register_app_entry(entry, uuid:, loaded:, installation_source: nil, installation_details: nil)
      registry = { "apps" => apps_registry["apps"].transform_values(&:dup) }
      apps = registry["apps"]
      uuid = uuid.to_s.downcase
      key = registry_storage_id_for_uuid(uuid)
      key = entry_storage_id(entry) if key == ""
      apps.each do |other_key, record|
        next if other_key == key || !record.is_a?(Hash)
        record["loaded"] = false if uuid != "" && record["uuid"].to_s.downcase == uuid
      end
      record = apps[key].is_a?(Hash) ? apps[key] : {}
      previous_uuid = record["uuid"].to_s.downcase
      now = Time.now.to_i
      uuid_changed = uuid != "" && previous_uuid != "" && previous_uuid != uuid
      record["uuid"] = uuid if uuid != ""
      record["loaded"] = loaded == true
      record.delete("entry")
      if record["installation_time"].to_s.to_i <= 0 || uuid_changed
        record["installation_time"] = now
      end
      if installation_source != nil || uuid_changed
        %w[branch release_id package_sha256].each { |field| record.delete(field) }
        record.merge!(installation_details) if installation_details
      end
      if installation_source != nil
        record["installation_source"] = normalize_installation_source(installation_source)
        record["update_time"] = now
      elsif record["installation_source"].to_s == ""
        record["installation_source"] = "autodetected"
      end
      record["update_time"] = now if uuid_changed
      record["update_time"] = record["installation_time"].to_s.to_i if record["update_time"].to_s.to_i <= 0
      apps[key] = record
      save_apps_registry(registry)
    end

    def set_entry_loaded(entry, loaded)
      uuid = ""
      begin
        source = discover_source(entry, metadata_only: true)
        uuid = source[:manifest].id if source != nil && source[:manifest] != nil
      rescue Exception
      end
      record = registry_record(entry)
      uuid = record["uuid"].to_s if uuid == "" && record.is_a?(Hash)
      source = record.is_a?(Hash) ? nil : "autodetected"
      register_app_entry(entry, uuid: uuid, loaded: loaded == true, installation_source: source)
    end

    def normalize_installation_source(source)
      value = source.to_s.downcase.strip.tr("-", "_")
      return "server" if value == "server"
      return "file" if value == "file" || value == "local_file"
      return "autodetected" if value == "" || value == "auto" || value == "autodetect" || value == "autodetected"
      value
    end

    def migrate_legacy_apps_layout
      root = appsdata_dir
      src = Dirs.apps
      return if root.to_s == "" || src.to_s == ""
      return if File.expand_path(root) == File.expand_path(src)
      FileUtils.mkdir_p(src)
      reserved = %w[src data cache apps.json inis]
      Dir.children(root).each do |entry|
        next if reserved.include?(entry.downcase) || ignored_program_entry?(entry)
        old_path = EltenPath.join(root, entry)
        next if !File.file?(old_path) && !File.directory?(old_path)
        next if !legacy_layout_program_entry?(old_path, entry)
        new_path = EltenPath.join(src, entry)
        if File.exist?(new_path)
          Log.warning("Cannot migrate program #{entry}: destination already exists")
          next
        end
        FileUtils.mv(old_path, new_path)
        Log.info("Migrated program #{entry} to apps/src")
      end
    rescue Exception => e
      Log.warning("Legacy apps layout migration failed: #{e.class}: #{e.message}")
    end

    def legacy_layout_program_entry?(path, entry)
      if File.file?(path)
        ext = File.extname(entry).downcase
        return true if ext == ".eltenapp"
        return ext == ".rb" && legacy_program_source?(File.binread(path))
      end
      return false if !File.directory?(path)
      return true if File.file?(EltenPath.join(path, "__app.rb")) || File.file?(EltenPath.join(path, "__app.ini"))
      return true if Dir.glob(EltenPath.join(path, "*.eltenapp")).any?
      Dir.glob(EltenPath.join(path, "**", "*.rb")).any? do |file|
        code = File.binread(file)
        CodeManifestParser.has_manifest?(code) || legacy_program_source?(code)
      end
    rescue Exception
      false
    end

    def load_all
      Log.info("Loading programs")
      records = apps_registry["apps"].select { |_storage_id, record| record.is_a?(Hash) && record["loaded"] == true }
      return if records.empty?

      entries_by_uuid = {}
      pending_uuids = records.values.to_h { |record| [record["uuid"].to_s.downcase, true] }
      pending_uuids.delete("")
      unless pending_uuids.empty?
        Dir.children(Dirs.apps).each do |entry|
          next if ignored_program_entry?(entry)
          source = discover_source(entry, metadata_only: true)
          next unless source

          uuid = source[:manifest].id.downcase
          entries_by_uuid[uuid] = entry if pending_uuids.delete(uuid)
          break if pending_uuids.empty?
        rescue StandardError
          # One unreadable package must not prevent other programs from loading.
        end
      end
      records.each do |storage_id, record|
        entry = registry_entry_for_record(storage_id, record, entries_by_uuid: entries_by_uuid)
        next if entry == "" || ignored_program_entry?(entry)
        next if !program_entry?(entry)
        load_sig(entry, persist: false)
      end
    rescue Exception => e
      Log.error("Programs loading failed: #{e.class}: #{e.message}, #{e.backtrace}")
    end

    def program_entry?(entry)
      return false if ignored_program_entry?(entry)
      full = EltenPath.join(Dirs.apps, entry)
      return File.file?(full) && File.extname(entry).downcase == ".eltenapp" if File.file?(full)
      return false if !File.directory?(full)
      discover_source(entry, metadata_only: true) != nil
    rescue Exception
      false
    end

    def local_entries
      Dir.children(Dirs.apps).reject { |entry| ignored_program_entry?(entry) }.map { |entry| local_entry(entry) }.compact
    rescue Exception
      []
    end

    def registry_entry_for_record(storage_id, record, entries_by_uuid: nil)
      uuid = record.is_a?(Hash) ? record["uuid"].to_s.downcase : ""
      if uuid != ""
        entry = entries_by_uuid ? entries_by_uuid[uuid].to_s : entry_for_uuid(uuid)
        return entry if entry != ""
      end
      entry_for_storage_id(storage_id)
    end

    def entry_for_uuid(uuid)
      uuid = uuid.to_s.downcase
      return "" if uuid == ""
      Dir.children(Dirs.apps).reject { |entry| ignored_program_entry?(entry) }.each do |entry|
        source = discover_source(entry, metadata_only: true)
        return entry if source != nil && source[:manifest] != nil && source[:manifest].id.to_s.downcase == uuid
      rescue Exception
      end
      ""
    rescue Exception
      ""
    end

    def entry_for_storage_id(storage_id)
      storage_id = storage_id.to_s
      return "" if storage_id == ""
      entries = Dir.children(Dirs.apps).reject { |entry| ignored_program_entry?(entry) }.select do |entry|
        entry_storage_id(entry) == storage_id && program_entry?(entry)
      end
      entries.size == 1 ? entries[0].to_s : ""
    rescue Exception
      ""
    end

    def client_app_uuids(refresh: false)
      @@client_apps_revision += 1 if refresh
      revision = @@client_apps_revision
      return @@client_apps_snapshot.last if @@client_apps_snapshot&.first == revision
      return nil if !refresh && Process.clock_gettime(Process::CLOCK_MONOTONIC) < @@client_apps_retry_at
      ids = Dir.children(Dirs.apps).reject { |entry| ignored_program_entry?(entry) }.filter_map do |entry|
        source = discover_source(entry, metadata_only: true)
        source[:manifest].id.to_s.downcase if source && source[:manifest]
      end
      return nil unless revision == @@client_apps_revision
      value = ids.select { |id| id.match?(UUID_PATTERN) }.uniq.sort.join(";").freeze
      @@client_apps_snapshot = [revision, value]
      value
    rescue StandardError => error
      @@client_apps_retry_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60
      Log.warning("Cannot read client application UUIDs: #{error.class}: #{error.message}")
      nil
    end

    def installed_entries
      local_entries.select { |entry| entry.respond_to?(:id) && entry.id.to_s != "" }
    end

    def ignored_program_entry?(entry)
      entry.to_s.start_with?(".")
    end

    def installed_entry(entry)
      local_entry(entry)&.then { |record| record.id.to_s == "" ? nil : record }
    rescue Exception => e
      Log.warning("Cannot read installed program #{entry}: #{e.class}: #{e.message}")
      nil
    end

    def local_entry(entry)
      full = EltenPath.join(Dirs.apps, entry)
      source = discover_source(entry, metadata_only: true)
      if source == nil
        status = legacy_program_entry?(entry, full) ? :legacy : :invalid
        return local_entry_record(
          entry: entry,
          id: "",
          name: entry.sub(/\.eltenapp\z/i, ""),
          version: "",
          build_id: nil,
          author: "",
          size: local_entry_size(full),
          install_type: status,
          status: status
        )
      end

      manifest = source[:manifest]
      status = if !manifest.supports_current_platform?
                 :unsupported_platform
               elsif source[:type] == :ruby && !ProgramSigning.developer_mode?
                 :developer_mode_only
               elsif @@runtimes.key?(entry)
                 :loaded
               else
                 :not_loaded
               end
      local_entry_record(
        entry: entry,
        id: manifest.id,
        name: manifest.name,
        description: manifest.description,
        raw_name: manifest.raw_name,
        raw_description: manifest.raw_description,
        repository_url: manifest.raw["repository_url"],
        name_languages: manifest.name_languages,
        description_languages: manifest.description_languages,
        main_language: manifest.main_language,
        supported_languages: manifest.supported_languages,
        version: manifest.version,
        build_id: manifest.build_id,
        author: manifest.author,
        size: source[:size].to_i,
        install_type: source_install_type(source),
        status: status,
        source_type: source[:type],
        source_path: source[:source_path] || source[:package_file],
        signature_info: source[:signature_info],
        elten_api_version: manifest.elten_api_version,
        platforms: manifest.platforms,
        main: source[:main]
      )
    rescue ProgramError => e
      unsigned_file = unsigned_package_error?(e) ? unsigned_package_file(full) : nil
      unsigned = unsigned_file != nil
      manifest = unsigned ? unsigned_package_manifest(unsigned_file) : nil
      status = if unsigned
                 :not_signed
               elsif legacy_program_entry?(entry, full)
                 :legacy
               else
                 :incompatible
               end
      local_entry_record(
        entry: entry,
        id: manifest == nil ? "" : manifest.id,
        name: manifest == nil ? entry.sub(/\.eltenapp\z/i, "") : manifest.name,
        description: manifest == nil ? "" : manifest.description,
        raw_name: manifest == nil ? entry.sub(/\.eltenapp\z/i, "") : manifest.raw_name,
        raw_description: manifest == nil ? "" : manifest.raw_description,
        repository_url: manifest == nil ? nil : manifest.raw["repository_url"],
        name_languages: manifest == nil ? [] : manifest.name_languages,
        description_languages: manifest == nil ? [] : manifest.description_languages,
        main_language: manifest == nil ? :unknown : manifest.main_language,
        supported_languages: manifest == nil ? [] : manifest.supported_languages,
        version: manifest == nil ? "" : manifest.version,
        build_id: manifest == nil ? nil : manifest.build_id,
        author: manifest == nil ? "" : manifest.author,
        size: local_entry_size(full),
        install_type: unsigned ? :application_bundle : status,
        status: status,
        source_type: unsigned ? :eltenapp : nil,
        source_path: unsigned ? unsigned_file : nil,
        elten_api_version: manifest == nil ? "" : manifest.elten_api_version,
        platforms: manifest == nil ? [] : manifest.platforms,
        main: manifest == nil ? "" : manifest.main,
        error: e.message
      )
    rescue Exception => e
      local_entry_record(
        entry: entry,
        id: "",
        name: entry.sub(/\.eltenapp\z/i, ""),
        version: "",
        build_id: nil,
        author: "",
        size: local_entry_size(full),
        install_type: :invalid,
        status: :invalid,
        error: e.message
      )
    end

    def normalize_build_id(value)
      return nil if value == nil

      text = value.to_s.strip
      return nil if text == "" || text == "0"

      text
    end

    def local_entry_record(entry:, id:, name:, version:, build_id:, author:, size:, install_type:, status:, source_type: nil, source_path: nil, signature_info: nil, elten_api_version: "", platforms: [], main: "", error: nil,
      description: "", raw_name: nil, raw_description: "", repository_url: nil, name_languages: [], description_languages: [], main_language: :unknown, supported_languages: [])
      storage_id = storage_id_for_entry(entry, uuid: id)
      record = apps_registry["apps"][storage_id]
      installation_source = record.is_a?(Hash) ? record["installation_source"].to_s : "autodetected"
      installation_source = "autodetected" if installation_source == ""
      OpenStruct.new(
        :id => id.to_s,
        :path => storage_id,
        :storage_id => storage_id,
        :realpath => entry,
        :name => name.to_s,
        :description => description.to_s,
        :raw_name => (raw_name == nil ? name : raw_name).to_s,
        :raw_description => raw_description.to_s,
        :repository_url => repository_url,
        :name_languages => Array(name_languages).map(&:to_sym),
        :description_languages => Array(description_languages).map(&:to_sym),
        :main_language => main_language.to_sym,
        :supported_languages => Array(supported_languages).map(&:to_sym),
        :version => version.to_s,
        :build_id => normalize_build_id(build_id),
        :author => author.to_s,
        :size => size.to_i,
        :install_type => install_type,
        :source_type => source_type,
        :source_path => source_path.to_s,
        :signature_info => signature_info,
        :elten_api_version => elten_api_version.to_s,
        :platforms => Array(platforms).map(&:to_s),
        :main => main.to_s,
        :status => status,
        :loaded => status == :loaded,
        :registered => record.is_a?(Hash),
        :registry_loaded => record.is_a?(Hash) && record["loaded"] == true,
        :installation_source => installation_source,
        :branch => installed_branch(record),
        :release_id => record && record["release_id"],
        :package_sha256 => record && record["package_sha256"],
        :installation_time => record.is_a?(Hash) ? record["installation_time"].to_s.to_i : 0,
        :update_time => record.is_a?(Hash) ? record["update_time"].to_s.to_i : 0,
        :error => error.to_s
      )
    end

    def legacy_program_entry?(entry, full = nil)
      full ||= EltenPath.join(Dirs.apps, entry)
      return false if !File.exist?(full)
      if File.file?(full)
        return false if File.extname(full).downcase == ".eltenapp"
        return legacy_program_source?(File.binread(full)) if File.extname(full).downcase == ".rb"
        return false
      end
      return true if File.file?(EltenPath.join(full, "__app.ini"))
      Dir.glob(EltenPath.join(full, "**", "*.rb")).any? { |file| legacy_program_source?(File.binread(file)) }
    rescue Exception
      false
    end

    def legacy_program_source?(code)
      text = code.to_s
      text.include?("EltenAppInfo") && !text.include?("Elten3AppInfo")
    end

    def local_entry_size(path)
      File.directory?(path) ? directory_size(path) : (File.size(path) rescue 0)
    end

    def installed_entry_for_id(id)
      id = id.to_s.downcase
      return nil if id == ""
      installed_entries.find { |entry| entry.respond_to?(:id) && entry.id.to_s.downcase == id }
    end

    def source_install_type(source)
      return :code_file if source[:type] != :eltenapp
      source[:signature_info] == nil ? :application_bundle : :signed_application_bundle
    end

    def unsigned_package_error?(error)
      current = error
      while current != nil
        return true if current.is_a?(ProgramSigning::MissingSignatureError)
        current = current.respond_to?(:cause) ? current.cause : nil
      end
      false
    end

    def unsigned_package_manifest(file)
      EltenAppPackage.manifest_from_data(File.binread(file), file)
    rescue Exception
      nil
    end

    def unsigned_package_file(full)
      return full if File.file?(full) && File.extname(full).downcase == ".eltenapp"
      if File.directory?(full)
        packages = Dir.children(full).select { |name| File.file?(EltenPath.join(full, name)) && File.extname(name).downcase == ".eltenapp" }
        return EltenPath.join(full, packages[0]) if packages.size == 1
      end
      nil
    rescue Exception
      nil
    end

    def load_sig(entry, persist: true, installation_source: nil, installation_details: nil, raise_errors: false)
      Log.info("Loading program #{entry}")
      return true if @@runtimes.key?(entry)
      runtime = nil
      source = discover_source(entry)
      raise ProgramError, "Program #{entry} has no Elten3AppInfo" if source == nil
      manifest = source[:manifest]
      raise ProgramError, "Code file programs can be loaded only in developer mode" if source[:type] == :ruby && !ProgramSigning.developer_mode?
      @@configs[entry] = manifest.to_config(source[:main])
      if !manifest.supports_current_platform?
        Log.info("Skipping program #{manifest.name}: unsupported platform #{platform_target}")
        if raise_errors
          raise UnsupportedPlatformError.new(program: manifest.name, required: manifest.platforms, current: platform_target)
        end
        return false
      end
      runtime = Runtime.new(
        :entry_id => entry,
        :root => source[:root],
        :manifest => manifest,
        :virtual_files => source[:virtual_files] || {},
        :package_file => source[:package_file],
        :language_files => source[:language_files] || {},
        :native_files => source[:native_files] || {},
      )
      load_runtime_locale(runtime)
      (source[:sound_files] || {}).each { |name, data| runtime.add_sound_asset(name, :data => data) }
      runtime.validate_required_assets!
      runtime.load_main
      main_class = resolve_main_class(runtime)
      bind_manifest(main_class, runtime)
      register(main_class, entry, true, :initialize_class => false)
      if persist
        source = installation_source
        source = "autodetected" if source == nil && registry_record(entry) == nil
        saved = register_app_entry(entry, uuid: manifest.id, loaded: true, installation_source: source,
          installation_details: installation_details)
        raise ProgramError, "Cannot save program installation" if installation_details && !saved
      end
      initialize_program_class(main_class)
      true
    rescue Exception => e
      rollback_program_load(entry, runtime)
      Log.error("Failed to load program #{entry}: #{e.class}: #{e.message}, #{e.backtrace}")
      raise if raise_errors
      false
    end

    def rollback_program_load(entry, runtime)
      classes = @@bypaths[entry] || []
      unregister_runtime(runtime, :load_rollback)
      @@bypaths.delete(entry)
      @@configs.delete(entry)
      classes.each { |cls| unregister(cls) }
      true
    rescue Exception => error
      Log.error("Cannot roll back program #{entry}: #{error.class}: #{error.message}")
      false
    end

    def discover_source(entry, metadata_only: false)
      full = EltenPath.join(Dirs.apps, entry)
      if File.file?(full) && File.extname(entry).downcase == ".eltenapp"
        package_source(entry, full, nil, metadata_only: metadata_only)
      elsif File.directory?(full)
        discover_folder_source(entry, full, metadata_only: metadata_only)
      else
        nil
      end
    end

    def discover_folder_source(entry, folder, metadata_only: false)
      packages = Dir.children(folder).select { |name| File.file?(EltenPath.join(folder, name)) && File.extname(name).downcase == ".eltenapp" }
      if packages.size == 1
        source = package_source(entry, EltenPath.join(folder, packages[0]), folder, metadata_only: metadata_only)
        validate_setup_folder!(folder, source[:manifest], packages[0])
        return source
      elsif packages.size > 1
        raise ProgramError, "More than one eltenapp file in #{entry}"
      end

      default = EltenPath.join(folder, "__app.rb")
      if File.file?(default)
        return code_source(entry, folder, "__app.rb", default)
      end

      matches = []
      Dir.glob(EltenPath.join(folder, "**", "*.rb")).each do |file|
        code = File.binread(file)
        matches << file if CodeManifestParser.has_manifest?(code)
      end
      raise ProgramError, "More than one Elten3AppInfo block in #{entry}" if matches.size > 1
      return nil if matches.empty?
      rel = EltenPath.relative_from(matches[0], folder)
      code_source(entry, folder, rel, matches[0])
    end

    def package_source(entry, package_file, root, metadata_only: false)
      if metadata_only
        manifest, signature_info, size = package_metadata(package_file)
      else
        package = EltenAppPackage.new(package_file)
        manifest = package.manifest
        signature_info = package.signature_info
        size = File.size(package_file) rescue 0
      end
      source = {
        :type => :eltenapp,
        :manifest => manifest,
        :root => root,
        :main => manifest.main,
        :package_file => package_file,
        :signature_info => signature_info,
        :source_path => package_file,
        :size => size
      }
      unless metadata_only
        source.merge!(:virtual_files => package.code_files, :sound_files => package.sound_files,
          :language_files => package.language_files, :native_files => package.native_files)
      end
      source
    end

    # Inventory reads may reuse metadata. Loading and installation parse and
    # verify the package independently.
    private def package_metadata(file)
      path = File.expand_path(file)
      stat = File.stat(path)
      developer_mode = ProgramSigning.developer_mode?
      fingerprint = package_metadata_fingerprint(stat, developer_mode)
      cached = @package_metadata_mutex.synchronize do
        candidate = @package_metadata_cache.delete(path)
        if candidate && candidate.fingerprint == fingerprint && candidate.validity.cover?(Time.now)
          @package_metadata_cache[path] = candidate
        end
      end
      if cached
        manifest = Manifest.new(JSON.parse(cached.manifest_json), file)
        manifest.instance_variable_set(:@main, cached.main.dup)
        return [manifest, cached.signature_info&.transform_values(&:dup), stat.size]
      end

      package = EltenAppPackage.new(file)
      cache_package_metadata(path, fingerprint, developer_mode, package) if package.metadata_validity
      [package.manifest, package.signature_info, stat.size]
    end

    private def cache_package_metadata(path, fingerprint, developer_mode, package)
      manifest_json = JSON.generate(package.manifest.raw)
      return if manifest_json.bytesize > PACKAGE_METADATA_MAX_BYTES
      return unless fingerprint == package_metadata_fingerprint(File.stat(path), developer_mode)

      metadata = PackageMetadata.new(fingerprint, package.metadata_validity, manifest_json,
        package.manifest.main.dup, package.signature_info&.transform_values(&:dup))
      @package_metadata_mutex.synchronize do
        @package_metadata_cache[path] = metadata
        @package_metadata_cache.shift while @package_metadata_cache.size > PACKAGE_METADATA_CACHE_LIMIT
      end
    rescue JSON::JSONError, SystemCallError
      # A package can still be listed if its metadata could not be cached.
    end

    private def package_metadata_fingerprint(stat, developer_mode)
      [stat.dev, stat.ino, stat.size, stat.mtime, stat.ctime, developer_mode]
    end

    private def forget_package_metadata(entry)
      path = File.expand_path(EltenPath.join(Dirs.apps, entry))
      @package_metadata_mutex.synchronize do
        @package_metadata_cache.delete_if { |file, _| file == path || File.dirname(file) == path }
      end
    end

    def validate_setup_folder!(folder, app_manifest, app_entry)
      manifest_file = EltenPath.join(folder, "__manifest.json")
      return if !File.file?(manifest_file)
      payload = setup_payload_from_json(File.binread(manifest_file), manifest_file)
      validate_setup_payload!(payload, app_manifest, manifest_file, app_entry)
    end

    def setup_payload_from_json(data, source)
      setup = JSON.parse(data.to_s)
      type = setup["type"].to_s.downcase
      raise ProgramError, "Invalid setup type in #{source}" if type != "application" && type != "app"
      payload = setup["payload"]
      raise ProgramError, "Missing setup payload in #{source}" if !payload.is_a?(Hash)
      payload
    rescue JSON::ParserError => e
      raise ProgramError, "Invalid setup manifest JSON in #{source}: #{e.message}"
    end

    def validate_setup_payload!(payload, app_manifest, source, app_entry = nil)
      setup_id = payload["id"].to_s
      raise ProgramError, "Missing setup application id in #{source}" if setup_id == ""
      raise ProgramError, "Setup/application UUID mismatch in #{source}: #{setup_id} != #{app_manifest.id}" if setup_id.downcase != app_manifest.id.downcase
      entry = payload["entry"].to_s
      return if app_entry == nil || entry == ""
      raise ProgramError, "Setup entry mismatch in #{source}: #{entry} != #{app_entry}" if normalize_entry_name(entry) != normalize_entry_name(app_entry)
    end

    def normalize_entry_name(name)
      name.to_s.tr("\\", "/").sub(/\A\.\//, "")
    end

    def parse_api_version(version)
      parts = version.to_s.strip.split(".")
      return nil if parts.empty? || parts.any? { |part| part !~ /\A\d+\z/ }
      parts.map(&:to_i)
    end

    def code_source(entry, folder, main, file)
      manifest = CodeManifestParser.parse_file(file)
      manifest.instance_variable_set(:@main, main)
      {
        :type => :ruby,
        :manifest => manifest,
        :root => folder,
        :main => main,
        :virtual_files => {},
        :sound_files => {},
        :native_files => {},
        :source_path => file,
        :size => directory_size(folder)
      }
    end

    def directory_size(folder)
      Dir.glob(EltenPath.join(folder, "**", "*")).sum { |file| File.file?(file) ? File.size(file).to_i : 0 }
    rescue Exception
      0
    end

    def resolve_main_class(runtime)
      current = runtime.resolve_constant(runtime.manifest.main_class)
      raise ProgramError, "Main class #{runtime.manifest.main_class} is not a Program" if !(current < Program)
      current
    end

    def bind_manifest(cls, runtime)
      cls.instance_variable_set(:@app_info, runtime.manifest)
      cls.instance_variable_set(:@app_runtime, runtime)
      set_class_constant(cls, :Name, runtime.manifest.name)
      set_class_constant(cls, :Description, runtime.manifest.description)
      set_class_constant(cls, :Version, runtime.manifest.version)
      set_class_constant(cls, :BuildID, runtime.manifest.build_id)
      set_class_constant(cls, :EltenAPIVersion, runtime.manifest.elten_api_version)
      set_class_constant(cls, :Author, runtime.manifest.author)
      set_class_constant(cls, :MainLanguage, runtime.manifest.main_language)
      set_class_constant(cls, :SupportedLanguages, runtime.manifest.supported_languages)
      set_class_constant(cls, :MainMenuOption, runtime.manifest.menu_label)
      set_class_constant(cls, :NoMenuItem, runtime.manifest.hidden?)
      set_class_constant(cls, :UserMenuOptions, runtime.manifest.user_menu)
      app_id = runtime.manifest.raw["app_id"] || runtime.manifest.raw["appid"] || 0
      set_class_constant(cls, :AppID, app_id.to_i)
    end

    def set_class_constant(cls, name, value)
      cls.send(:remove_const, name) if cls.const_defined?(name, false)
      cls.const_set(name, value)
    end

    def list
      @@programs
    end

    def notification_programs
      @@programs.select do |program|
        definition = program.respond_to?(:server_app_definition) ? program.server_app_definition : nil
        definition != nil && definition.notifications? && definition.uuid != nil
      end
    end

    def notification_app_uuids
      notification_programs.map { |program| program.server_app_uuid.to_s.downcase }.reject(&:empty?).uniq.sort
    end

    def notification_program(app_uuid)
      uuid = app_uuid.to_s.downcase
      notification_programs.find { |program| program.server_app_uuid.to_s.downcase == uuid }
    end

    def app_notification_from(value)
      payload = notification_value(value, :payload)
      payload = {} unless payload.is_a?(Hash)
      metadata = payload["metadata"] || payload[:metadata]
      metadata = {} unless metadata.is_a?(Hash)
      AppNotification.new(
        id: notification_value(value, :id),
        app_uuid: notification_value(value, :app_uuid),
        type: payload["type"] || payload[:type] || notification_value(value, :alert),
        sender: payload["sender"] || payload[:sender],
        created_at: notification_value(value, :date),
        metadata: metadata,
        fallback_text: notification_value(value, :alert)
      )
    end

    def map_app_notification(value)
      notification = value.is_a?(AppNotification) ? value : app_notification_from(value)
      program = notification_program(notification.app_uuid)
      return [nil, notification, nil] if program == nil

      presentation = begin
        with_runtime(runtime_for(program)) { program.map_notification(notification) }
      rescue Exception => error
        Log.error("Program notification mapping failed for #{program}: #{error.class}: #{error.message}") if defined?(Log)
        nil
      end
      presentation = nil unless presentation.is_a?(NotificationPresentation)
      presentation ||= NotificationPresentation.new(
        title: program.name.to_s,
        body: notification.fallback_text.empty? ? notification.type : notification.fallback_text,
        sound: "notification"
      )
      [program, notification, presentation]
    end

    def receive_app_notification(value)
      program, notification, presentation = map_app_notification(value)
      return [nil, notification, nil] if program == nil

      begin
        with_runtime(runtime_for(program)) { program.notification_received(notification, presentation) }
      rescue Exception => error
        Log.error("Program notification receipt hook failed for #{program}: #{error.class}: #{error.message}") if defined?(Log)
      end
      [program, notification, presentation]
    end

    def notification_value(value, key)
      if value.is_a?(Hash)
        value[key.to_s] || value[key]
      elsif value.respond_to?(key)
        value.__send__(key)
      end
    end
    private :notification_value

    def register_event_listener(event, cls, proc)
      listener = EventListener.new
      listener.event = event
      listener.cls = cls
      listener.proc = proc
      @@listeners.push(listener)
    end

    def emit_event(event)
      @@listeners.each { |listener| listener.call if listener.event == event }
    end

    def get_conf(path)
      entry = installed_entry(path)
      if entry == nil
        @@configs[path] = nil
        return nil, nil, nil, nil
      end
      @@configs[path] = {
        :id => nil,
        :name => entry.name,
        :author => entry.author,
        :version => entry.version,
        :build_id => entry.build_id,
        :file => nil
      }
      [entry.name, entry.author, entry.version, nil]
    end

    def configs
      @@configs.dup
    end

    def language_locale_data(code)
      code = code.to_s[0, 2].to_s.downcase
      data = []
      @@runtimes.each_value do |runtime|
        locale = runtime.language_data(code)
        data << locale if locale != nil
      end
      data
    end

    def load_runtime_locale(runtime)
      load_program_locale(runtime, Configuration.language) if respond_to?(:load_program_locale, true)
    rescue StandardError => e
      Log.warning("Cannot load program locale #{runtime.entry_id}: #{e.class}: #{e.message}") if defined?(Log)
    end
  end
end

module Kernel
  unless method_defined?(:__elten_program_original_require)
    alias __elten_program_original_require require
    alias __elten_program_original_require_relative require_relative

    def require(path)
      return true if Programs.require_in_current_program(path)
      __elten_program_original_require(path)
    end

    def require_relative(path)
      location = caller_locations(1, 1)[0]
      return true if Programs.require_relative_in_current_program(path, location && location.path)
      base = location && (location.absolute_path || location.path)
      return __elten_program_original_require_relative(path) if base == nil
      __elten_program_original_require(File.expand_path(path.to_s, File.dirname(base)))
    end
  end
end

class Program
  public
  Name = ""
  Description = ""
  Version = "0.0"
  BuildID = nil
  EltenAPIVersion = Programs::ELTEN_API_VERSION
  Author = ""
  UserMenuOptions = {}
  MainMenuOption = nil
  AppID = 0
  NoMenuItem = false
  MainLanguage = :unknown
  SupportedLanguages = []

  class << self
    attr_reader :app_info, :app_runtime

    def execution_backend
      runtime = @app_runtime || Programs.current_runtime
      runtime == nil ? nil : runtime.execution_backend
    end

    def box?
      runtime = @app_runtime || Programs.current_runtime
      runtime != nil && runtime.box?
    end

    def native_box?
      runtime = @app_runtime || Programs.current_runtime
      runtime != nil && runtime.native_box?
    end

    def activate
    end

    def init
    end

    def map_notification(_notification)
      nil
    end

    def notification_lifecycle(_notification)
      nil
    end

    def notification_received(_notification, _presentation)
    end

    def get_configuration
      nil
    end

    def set_configuration(_configuration)
      nil
    end

    def name(language = nil)
      @app_info == nil ? const_get(:Name) : @app_info.name(language)
    end

    def raw_name
      @app_info == nil ? const_get(:Name) : @app_info.raw_name
    end

    def description(language = nil)
      @app_info == nil ? const_get(:Description) : @app_info.description(language)
    end

    def raw_description
      @app_info == nil ? const_get(:Description) : @app_info.raw_description
    end

    def name_languages
      return @app_info.name_languages if @app_info != nil
      language = main_language
      language == :unknown || raw_name.to_s == "" ? [] : [language]
    end

    def description_languages
      return @app_info.description_languages if @app_info != nil
      language = main_language
      language == :unknown || raw_description.to_s == "" ? [] : [language]
    end

    def main_language
      return @app_info.main_language if @app_info != nil
      value = Programs::ProgramPackageMetadata.normalize_language(const_get(:MainLanguage), :allow_unknown => true)
      value == nil ? :unknown : value.to_sym
    end

    def supported_languages
      return @app_info.supported_languages if @app_info != nil
      Array(const_get(:SupportedLanguages)).map do |language|
        value = Programs::ProgramPackageMetadata.normalize_language(language)
        value == nil ? nil : value.to_sym
      end.compact.uniq.sort
    end

    def version
      @app_info == nil ? const_get(:Version) : @app_info.version
    end

    def build_id
      @app_info == nil ? const_get(:BuildID) : @app_info.build_id
    end

    def elten_api_version
      @app_info == nil ? const_get(:EltenAPIVersion) : @app_info.elten_api_version
    end

    def author
      @app_info == nil ? const_get(:Author) : @app_info.author
    end

    def menu_label
      @app_info == nil ? (const_get(:MainMenuOption) || name) : @app_info.menu_label
    end

    def hidden?
      @app_info == nil ? const_get(:NoMenuItem) == true : @app_info.hidden?
    end

    def user_menu_options
      @app_info == nil ? const_get(:UserMenuOptions) : @app_info.user_menu
    end

    def app_file(file = "")
      return file if @app_runtime == nil
      @app_runtime.physical_path(file) || file
    end

    alias appfile app_file

    def asset_path(path)
      @app_runtime == nil ? app_file(path) : @app_runtime.asset_path(path)
    end

    def data_path(path = "")
      @app_runtime == nil ? app_file(path) : @app_runtime.data_path(path)
    end

    def cache_path(path = "")
      @app_runtime == nil ? app_file(path) : @app_runtime.cache_path(path)
    end

    def read_json(path, default: nil)
      @app_runtime == nil ? default : @app_runtime.read_json(path, :default => default)
    end

    def write_json(path, data)
      @app_runtime != nil && @app_runtime.write_json(path, data)
    end

    def update_json(path, default: nil, &block)
      @app_runtime != nil && @app_runtime.update_json(path, default: default, &block)
    end

    def read_text(path, default: "")
      @app_runtime == nil ? default : @app_runtime.read_text(path, :default => default)
    end

    def write_text(path, text)
      @app_runtime != nil && @app_runtime.write_text(path, text)
    end

    def read_binary(path, default: "".b)
      @app_runtime == nil ? default : @app_runtime.read_binary(path, :default => default)
    end

    def write_binary(path, data)
      @app_runtime != nil && @app_runtime.write_binary(path, data)
    end

    def sound_asset(name)
      @app_runtime == nil ? nil : @app_runtime.sound_asset(name)
    end

    def required_assets
      @app_runtime == nil ? {} : @app_runtime.required_assets
    end

    def missing_required_assets
      @app_runtime == nil ? {} : @app_runtime.missing_required_assets
    end

    def required_assets_available?
      @app_runtime == nil || @app_runtime.required_assets_available?
    end

    def validate_required_assets!
      @app_runtime == nil ? true : @app_runtime.validate_required_assets!
    end

    def sound_asset_path(name)
      @app_runtime == nil ? nil : @app_runtime.sound_asset_path(name)
    end

    def sound_asset_data(name)
      @app_runtime == nil ? nil : @app_runtime.sound_asset_data(name)
    end

    def create_sound_from_asset(name, sample: false, loop: false, effect_buffer: nil, effect_buffer_seconds: nil, &block)
      return nil if @app_runtime == nil
      return @app_runtime.create_sound_from_asset(name, sample: sample, loop: loop, &block) if effect_buffer == nil && effect_buffer_seconds == nil
      options = { :sample => sample, :loop => loop }
      options[:effect_buffer] = effect_buffer if effect_buffer != nil
      options[:effect_buffer_seconds] = effect_buffer_seconds if effect_buffer_seconds != nil
      @app_runtime.create_sound_from_asset(name, **options, &block)
    end

    def create_spatial_sound_from_asset(name, position:, sample: false, loop: false, interpolation: :bilinear, effect_buffer: nil, effect_buffer_seconds: nil, &block)
      return nil if @app_runtime == nil
      @app_runtime.create_spatial_sound_from_asset(
        name,
        position: position,
        sample: sample,
        loop: loop,
        interpolation: interpolation,
        effect_buffer: effect_buffer,
        effect_buffer_seconds: effect_buffer_seconds,
        &block
      )
    end

    def sound_pool(max_voices: SoundPool::DEFAULT_MAX_VOICES)
      @app_runtime == nil ? nil : @app_runtime.sound_pool(max_voices: max_voices)
    end

    def play_sound_from_asset(name, volume: 1.0, sample: false, loop: false, spatial: nil, interpolation: :bilinear, effect_buffer: nil, effect_buffer_seconds: nil, max_voices: SoundPool::DEFAULT_MAX_VOICES, &block)
      return nil if @app_runtime == nil
      @app_runtime.play_sound_from_asset(
        name,
        volume: volume,
        sample: sample,
        loop: loop,
        spatial: spatial,
        interpolation: interpolation,
        effect_buffer: effect_buffer,
        effect_buffer_seconds: effect_buffer_seconds,
        max_voices: max_voices,
        &block
      )
    end

    def close_sound_pool
      @app_runtime.close_sound_pool if @app_runtime != nil
    end

    def managed_resources
      @app_runtime == nil ? nil : @app_runtime.managed_resources
    end

    def manage(resource, release: :close, &block)
      raise Programs::ProgramError, "Managed resources require an application runtime" if @app_runtime == nil
      @app_runtime.manage(resource, release: release, &block)
    end

    def release(resource, close: false)
      @app_runtime != nil && @app_runtime.release(resource, close: close)
    end

    def close_managed_resources
      @app_runtime == nil ? 0 : @app_runtime.close_managed_resources
    end

    def play_app_sound(name, volume: 100, pitch: 100, pan: 50, ignore_elten_volume: false)
      @app_runtime != nil && @app_runtime.play_app_sound(name, volume: volume, pitch: pitch, pan: pan, ignore_elten_volume: ignore_elten_volume)
    end

    def app_uuid
      @app_info == nil ? const_get(:AppID).to_s : @app_info.id.to_s
    end

    def server_app(uuid: nil, tables: {}, protected: false, notifications: false, max_public_resources_bytes: nil, max_private_resources_bytes_per_user: nil)
      @server_app_definition = Programs::ServerAppDefinition.new(
        uuid: uuid,
        tables: tables,
        protected: protected,
        notifications: notifications,
        max_public_resources_bytes: max_public_resources_bytes,
        max_private_resources_bytes_per_user: max_private_resources_bytes_per_user
      )
    end

    def server_app_definition
      @server_app_definition
    end

    def server_app_uuid
      definition = server_app_definition
      definition == nil ? app_uuid : definition.uuid.to_s
    end

    def register_server_app(name: nil, data: nil, tables: nil, tables_protected: false, notifications: false, max_public_resources_bytes: nil, max_private_resources_bytes_per_user: nil)
      EltenLink::Apps.register(
        EltenLink.client(self),
        :name => (name || self.name),
        :data => data,
        :tables => tables,
        :tables_protected => tables_protected,
        :notifications => notifications,
        max_public_resources_bytes: max_public_resources_bytes,
        max_private_resources_bytes_per_user: max_private_resources_bytes_per_user
      )
    end

    def register_server_app!
      definition = required_server_app_definition
      raise Programs::ProgramError, "Server application is already registered as #{definition.uuid}" if definition.uuid != nil

      uuid = register_server_app(
        tables: definition.tables,
        tables_protected: definition.protected?,
        notifications: definition.notifications?,
        max_public_resources_bytes: definition.max_public_resources_bytes,
        max_private_resources_bytes_per_user: definition.max_private_resources_bytes_per_user
      )
      raise Programs::ProgramError, "Server application registration returned an invalid UUID" if uuid.to_s !~ Programs::UUID_PATTERN

      @server_app_definition = definition.with_uuid(uuid)
      uuid
    end

    def update_server_app(uuid = nil, name: nil, data: nil, tables: nil, tables_protected: nil, notifications: nil, max_public_resources_bytes: nil, max_private_resources_bytes_per_user: nil, expected_schema_revision: nil)
      EltenLink::Apps.update(
        EltenLink.client(self),
        uuid || app_uuid,
        :name => (name || self.name),
        :data => data,
        :tables => tables,
        :tables_protected => tables_protected,
        :notifications => notifications,
        max_public_resources_bytes: max_public_resources_bytes,
        max_private_resources_bytes_per_user: max_private_resources_bytes_per_user,
        expected_schema_revision: expected_schema_revision
      )
    end

    def preview_server_app_update(uuid = nil, name: nil, data: nil, tables: nil, tables_protected: nil, notifications: nil, max_public_resources_bytes: nil, max_private_resources_bytes_per_user: nil)
      EltenLink::Apps.preview_update(
        EltenLink.client(self),
        uuid || app_uuid,
        name: name || self.name,
        data: data,
        tables: tables,
        tables_protected: tables_protected,
        notifications: notifications,
        max_public_resources_bytes: max_public_resources_bytes,
        max_private_resources_bytes_per_user: max_private_resources_bytes_per_user
      )
    end

    def preview_server_schema
      definition = required_server_app_definition
      raise Programs::ProgramError, "Server application UUID is not set" if definition.uuid == nil

      preview_server_app_update(
        definition.uuid,
        tables: definition.tables,
        tables_protected: definition.protected?,
        notifications: definition.notifications?,
        max_public_resources_bytes: definition.max_public_resources_bytes,
        max_private_resources_bytes_per_user: definition.max_private_resources_bytes_per_user
      )
    end

    def update_server_schema!(expected_schema_revision: nil)
      definition = required_server_app_definition
      raise Programs::ProgramError, "Server application UUID is not set" if definition.uuid == nil

      update_server_app(
        definition.uuid,
        tables: definition.tables,
        tables_protected: definition.protected?,
        notifications: definition.notifications?,
        max_public_resources_bytes: definition.max_public_resources_bytes,
        max_private_resources_bytes_per_user: definition.max_private_resources_bytes_per_user,
        expected_schema_revision: expected_schema_revision
      )
    end

    def notify_local(body, title: nil, sound: "notification", action: nil, metadata: {},
      type: "", expires_in: 0, lifecycle: nil, &block)
      Programs::LocalNotifications.create(self, body, title: title, sound: sound, action: action,
        metadata: metadata, type: type, expires_in: expires_in, lifecycle: lifecycle, &block)
    end

    def send_notification(user, type:, metadata: {}, expires_in: 0, key: nil)
      definition = required_server_app_definition
      raise Programs::ProgramError, "Server application UUID is not set" if definition.uuid == nil
      raise Programs::ProgramError, "Server application does not declare notification support" if !definition.notifications?

      EltenLink::Apps.notify(
        EltenLink.client(self),
        appid: definition.uuid,
        user: user,
        type: type,
        metadata: metadata,
        expires_in: expires_in,
        key: key
      )
    end

    def revoke_sent_notification(user, key:)
      definition = required_server_app_definition
      raise Programs::ProgramError, "Server application UUID is not set" if definition.uuid == nil
      raise Programs::ProgramError, "Server application does not declare notification support" if !definition.notifications?

      EltenLink::Apps.revoke_notification(EltenLink.client(self), appid: definition.uuid, user: user, key: key)
    end

    def server_table(name, uuid = nil)
      EltenLink::Apps.table(EltenLink.client(self), server_app_identifier(uuid), name)
    end

    def leaderboard(name, order: nil, retry_delays: Programs::Leaderboard::DEFAULT_RETRY_DELAYS, log_label: "Leaderboard")
      Programs::Leaderboard.new(server_table(name), order: order, retry_delays: retry_delays, log_label: log_label)
    end

    def server_resources(uuid = nil)
      EltenLink::Apps.resources(EltenLink.client(self), server_app_identifier(uuid))
    end

    def user_state(collection: "")
      definition = required_server_app_definition
      raise Programs::ProgramError, "Server application UUID is not set" if definition.uuid == nil

      EltenLink::UserState.new(EltenLink.client(self), app_uuid: definition.uuid, collection: collection, owner: self)
    end

    def server_private_resources(uuid = nil)
      EltenLink::Apps.private_resources(EltenLink.client(self), server_app_identifier(uuid))
    end

    def delete_server_app(uuid = nil)
      EltenLink::Apps.delete(EltenLink.client(self), server_app_identifier(uuid))
    end

    def required_server_app_definition
      server_app_definition || raise(Programs::ProgramError, "Server application is not declared")
    end

    def server_app_identifier(uuid)
      return uuid if uuid != nil

      definition = server_app_definition
      return app_uuid if definition == nil
      raise Programs::ProgramError, "Server application UUID is not set" if definition.uuid == nil

      definition.uuid
    end

    private :required_server_app_definition, :server_app_identifier

    def on(event, &proc)
      Programs.register_event_listener(event, self, proc)
    end

    def extension(name, &block)
      raise Programs::ProgramError, "Program extensions require an application runtime" if @app_runtime == nil
      raise Programs::ProgramError, "Program extension API is unavailable" if !defined?(Programs::Extensions)
      Programs::Extensions.register(@app_runtime, name, &block)
    end

    def register_quickaction(ident, label, &proc)
      QuickActions.register_proc(self, ident, label, proc)
    end

    def inherited(cls)
      Programs.discover(cls)
    end
  end

  def app
    self.class.app_runtime
  end

  def execution_backend
    self.class.execution_backend
  end

  def box?
    self.class.box?
  end

  def native_box?
    self.class.native_box?
  end

  def name(language = nil)
    self.class.name(language)
  end

  def raw_name
    self.class.raw_name
  end

  def description(language = nil)
    self.class.description(language)
  end

  def raw_description
    self.class.raw_description
  end

  def name_languages
    self.class.name_languages
  end

  def description_languages
    self.class.description_languages
  end

  def main_language
    self.class.main_language
  end

  def supported_languages
    self.class.supported_languages
  end

  def version
    self.class.version
  end

  def build_id
    self.class.build_id
  end

  def elten_api_version
    self.class.elten_api_version
  end

  def author
    self.class.author
  end

  def menu_label
    self.class.menu_label
  end

  def hidden?
    self.class.hidden?
  end

  def user_menu_options
    self.class.user_menu_options
  end

  def app_uuid
    self.class.app_uuid
  end

  def asset_path(path)
    self.class.asset_path(path)
  end

  def data_path(path = "")
    self.class.data_path(path)
  end

  def cache_path(path = "")
    self.class.cache_path(path)
  end

  def read_json(path, default: nil)
    self.class.read_json(path, default: default)
  end

  def write_json(path, data)
    self.class.write_json(path, data)
  end

  def update_json(path, default: nil, &block)
    self.class.update_json(path, default: default, &block)
  end

  def read_text(path, default: "")
    self.class.read_text(path, default: default)
  end

  def write_text(path, text)
    self.class.write_text(path, text)
  end

  def read_binary(path, default: "".b)
    self.class.read_binary(path, default: default)
  end

  def write_binary(path, data)
    self.class.write_binary(path, data)
  end

  def server_app_definition
    self.class.server_app_definition
  end

  def server_app_uuid
    self.class.server_app_uuid
  end

  def notify_local(body, title: nil, sound: "notification", action: nil, metadata: {},
    type: "", expires_in: 0, lifecycle: nil, &block)
    self.class.notify_local(body, title: title, sound: sound, action: action,
      metadata: metadata, type: type, expires_in: expires_in, lifecycle: lifecycle, &block)
  end

  def send_notification(user, type:, metadata: {}, expires_in: 0, key: nil)
    self.class.send_notification(user, type: type, metadata: metadata, expires_in: expires_in, key: key)
  end

  def revoke_sent_notification(user, key:)
    self.class.revoke_sent_notification(user, key: key)
  end

  def notification_action(_action, _notification)
    false
  end

  def server_table(name, uuid = nil)
    self.class.server_table(name, uuid)
  end

  def leaderboard(name, order: nil, retry_delays: Programs::Leaderboard::DEFAULT_RETRY_DELAYS, log_label: "Leaderboard")
    Programs::Leaderboard.new(server_table(name), order: order, retry_delays: retry_delays, log_label: log_label)
  end

  def server_resources(uuid = nil)
    self.class.server_resources(uuid)
  end

  def server_private_resources(uuid = nil)
    self.class.server_private_resources(uuid)
  end

  def user_state(collection: "")
    definition = self.class.server_app_definition
    if definition == nil || definition.uuid == nil
      raise Programs::ProgramError, "Server application UUID is not set"
    end

    EltenLink::UserState.new(EltenLink.client(self), app_uuid: definition.uuid, collection: collection, owner: self)
  end

  def delete_server_app(uuid = nil)
    self.class.delete_server_app(uuid)
  end

  def sound_asset(name)
    self.class.sound_asset(name)
  end

  def required_assets
    self.class.required_assets
  end

  def missing_required_assets
    self.class.missing_required_assets
  end

  def required_assets_available?
    self.class.required_assets_available?
  end

  def validate_required_assets!
    self.class.validate_required_assets!
  end

  def sound_asset_path(name)
    self.class.sound_asset_path(name)
  end

  def sound_asset_data(name)
    self.class.sound_asset_data(name)
  end

  def create_sound_from_asset(name, sample: false, loop: false, effect_buffer: nil, effect_buffer_seconds: nil, &block)
    return self.class.create_sound_from_asset(name, sample: sample, loop: loop, &block) if effect_buffer == nil && effect_buffer_seconds == nil
    options = { :sample => sample, :loop => loop }
    options[:effect_buffer] = effect_buffer if effect_buffer != nil
    options[:effect_buffer_seconds] = effect_buffer_seconds if effect_buffer_seconds != nil
    self.class.create_sound_from_asset(name, **options, &block)
  end

  def create_spatial_sound_from_asset(name, position:, sample: false, loop: false, interpolation: :bilinear, effect_buffer: nil, effect_buffer_seconds: nil, &block)
    self.class.create_spatial_sound_from_asset(
      name,
      position: position,
      sample: sample,
      loop: loop,
      interpolation: interpolation,
      effect_buffer: effect_buffer,
      effect_buffer_seconds: effect_buffer_seconds,
      &block
    )
  end

  def sound_pool(max_voices: SoundPool::DEFAULT_MAX_VOICES)
    self.class.sound_pool(max_voices: max_voices)
  end

  def play_sound_from_asset(name, volume: 1.0, sample: false, loop: false, spatial: nil, interpolation: :bilinear, effect_buffer: nil, effect_buffer_seconds: nil, max_voices: SoundPool::DEFAULT_MAX_VOICES, &block)
    self.class.play_sound_from_asset(
      name,
      volume: volume,
      sample: sample,
      loop: loop,
      spatial: spatial,
      interpolation: interpolation,
      effect_buffer: effect_buffer,
      effect_buffer_seconds: effect_buffer_seconds,
      max_voices: max_voices,
      &block
    )
  end

  def close_sound_pool
    self.class.close_sound_pool
  end

  def play_app_sound(name, volume: 100, pitch: 100, pan: 50, ignore_elten_volume: false)
    self.class.play_app_sound(name, volume: volume, pitch: pitch, pan: pan, ignore_elten_volume: ignore_elten_volume)
  end

  def managed_resources
    @managed_resources ||= EltenAPI::Resources::Registry.new
  end

  def communication(multi_session: false)
    @communication_endpoints ||= {}
    endpoint = @communication_endpoints[multi_session]
    return endpoint if endpoint && !endpoint.closed?
    @communication_endpoints[multi_session] = manage(EltenAPI::Communication::Endpoint.new(
      app_id: app_uuid, context: self, multi_session: multi_session
    ))
  end

  def live_sessions
    @live_sessions = nil if @live_sessions != nil && @live_sessions.closed?
    @live_sessions ||= manage(EltenAPI::LiveSessions::Endpoint.new(app_id: app_uuid, client: EltenLink.client(self)))
  end

  def manage(resource, release: :close, &block)
    @managed_resources = nil if @managed_resources != nil && @managed_resources.closed?
    managed_resources.manage(resource, release: release, &block)
  end

  def release(resource, close: false)
    @managed_resources != nil && @managed_resources.release(resource, close: close)
  end

  def close_managed_resources
    return 0 if @managed_resources == nil
    resources = @managed_resources
    @managed_resources = nil
    resources.close
  end

  def finalize(v = nil, reason: :normal)
    previous_unwinding = Thread.current.thread_variable_get(:elten_restart_unwinding)
    raise ArgumentError, "Invalid program finalization reason #{reason.inspect}" if ![:normal, :error, :notification, :restart].include?(reason)
    return v if @program_finalized == true
    @program_finalized = true
    Thread.current.thread_variable_set(:elten_restart_unwinding, true) if reason == :restart

    cleanup_error = nil
    {
      "close hook" => proc { close },
      "managed resources" => proc { close_managed_resources },
      "sound pool" => proc { self.class.close_sound_pool }
    }.each do |label, action|
      begin
        action.call
      rescue Exception => error
        cleanup_error ||= error
        Log.error("Program #{self.class} #{label} cleanup failed: #{error.class}: #{error.message}\n#{Array(error.backtrace).join("\n")}") if defined?(Log)
      end
    end

    raise cleanup_error if cleanup_error != nil && reason == :normal
    return v if reason == :error || reason == :restart

    if reason == :notification
      $scene = Scene_Main.new
      return v
    end

    Log.info("Program exited #{self.class}")
    alert(p_("Program", "The program has been closed."))
    $scene = Scene_Main.new
    v
  ensure
    Thread.current.thread_variable_set(:elten_restart_unwinding, previous_unwinding) if reason == :restart
  end

  def finish(v = nil)
    reason = scene_restart_unwinding? || scene_restart_requested? ? :restart : :normal
    finalize(v, reason: reason)
  end

  def close
  end

  def on(event, &proc)
    self.class.on(event, &proc)
  end

  def register_quickaction(ident, label, &proc)
    self.class.register_quickaction(ident, label, &proc)
  end

  def exit(v = 0)
    finish(v)
  end

  protected

  def appsignature
    [self.class.name, self.class.version, self.class.author].join("\r\n")
  end

  def app_file(file = "")
    self.class.app_file(file)
  end

  alias appfile app_file

  def app_cache
    self.class.app_cache
  end

  def self.app_cache
    @appcache = FileCache.new(cache_path("cache.dat")) if @appcache == nil
    @appcache
  end

  def self.close_app_cache
    return false if @appcache == nil
    cache = @appcache
    cache.close
    @appcache = nil
    true
  end

  def signaled(_user, _packet)
  end

  def signal(user, packet)
    fail(ArgumentError, "Not JSON-convertable value") if !packet.is_a?(String) && !packet.is_a?(Array) && !packet.is_a?(Hash) && packet != nil && packet != false && packet != true && !packet.is_a?(Integer)
    fail(ArgumentError, "user must be a string") if !user.is_a?(String)
    appid = self.class.app_uuid
    fail(RuntimeError, "AppID not set") if appid.to_s.empty? || appid.to_s == "0"
    EltenLink::Apps.signal(EltenLink.client(self), :appid => appid, :user => user, :packet => packet)
  end
end

class EltenApp
  attr_reader :file

  def initialize(file)
    @file = file
    @package = Programs::EltenAppPackage.new(file)
  end

  def manifest
    @package.manifest.raw
  end

  def name(language = nil)
    @package.manifest.name(language)
  end

  def raw_name
    @package.manifest.raw_name
  end

  def description(language = nil)
    @package.manifest.description(language)
  end

  def raw_description
    @package.manifest.raw_description
  end

  def name_languages
    @package.manifest.name_languages
  end

  def description_languages
    @package.manifest.description_languages
  end

  def main_language
    @package.manifest.main_language
  end

  def supported_languages
    @package.manifest.supported_languages
  end

  def version
    @package.manifest.version
  end

  def build_id
    @package.manifest.build_id
  end

  def author
    @package.manifest.author
  end
end

require_relative "unsigned_package_builder" if !defined?(Programs::UnsignedPackageBuilder)
