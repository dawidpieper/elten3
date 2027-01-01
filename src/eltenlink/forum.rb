# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper

require "digest"
require "json"
require "securerandom"
require "uri"

module EltenLink
  class ForumStructure
    attr_reader :groups, :forums, :threads, :ident, :raw_cache, :loaded_at, :url_templates

    ReuseState = Struct.new(:valid)
    private_constant :ReuseState

    def initialize(groups:, forums:, threads:, ident:, raw_cache:, loaded_at: Time.now.to_f, url_templates: {},
      templates_offset: nil, reuse_state: nil)
      @groups = groups
      @forums = forums
      @threads = threads
      @ident = ident.frozen? ? ident : ident.dup.freeze
      @raw_cache = raw_cache.frozen? ? raw_cache : raw_cache.dup.freeze
      @loaded_at = loaded_at
      @url_templates = url_templates
      @templates_offset = templates_offset
      # Keep the caller-visible Hash mutable without letting edits alter the wire cache.
      @template_snapshot = url_templates.transform_values(&:dup) if templates_offset && url_templates.values.all?(String)
      @reuse_state = reuse_state || ReuseState.new(true)
    end

    def reusable?
      @reuse_state.valid
    end

    def invalidate!
      @reuse_state.valid = false
    end

    def confirmed(templates)
      return unless reusable? && @templates_offset

      # The server hashes the rows separately from its URL templates. The latter
      # are the final field in raw_cache and may change with the same ident.
      raw = @raw_cache
      unless templates == @template_snapshot
        raw = (raw.byteslice(0, @templates_offset) << JSON.generate(templates) << "}").freeze
      end
      self.class.new(groups: @groups, forums: @forums, threads: @threads, ident: @ident, raw_cache: raw,
        url_templates: templates, templates_offset: @templates_offset, reuse_state: @reuse_state)
    end

    def to_h
      { "groups" => @groups, "forums" => @forums, "threads" => @threads, "url_templates" => @url_templates }
    end
  end

  ForumThreadPage = Struct.new(:time, :count, :read_posts, :followed, :posts, keyword_init: true)
  ForumTrashThread = Struct.new(
    :id, :name, :forum_fullname, :forum_id, :last_update, :trashed, :thread_trashed, :forum_trashed,
    :contains_trashed_posts, :meta,
    keyword_init: true
  )
  ForumTrashPage = Struct.new(:posts, :trashed, :thread_trashed, :forum_trashed, keyword_init: true)
  ForumUserPost = Struct.new(:post_id, :thread_id, :text, :transcription, :audio_url, :date, :format, :meta, keyword_init: true)
  ForumUserPostsPage = Struct.new(:posts, :more, :next_before, keyword_init: true)
  ForumThreadStats = Struct.new(:followers, :mentions, :authors, :readers, :readers_below_half, :readers_above_90, :readers_all, keyword_init: true)
  ForumSearchResult = Struct.new(:thread, :count, :last_match_date, keyword_init: true)
  ForumMember = Struct.new(:user, :role, :inherit, :totime, keyword_init: true)
  ForumTag = Struct.new(:id, :label, :taglist, keyword_init: true)
  ForumGroupSize = Struct.new(:audio, :attachments, :text, keyword_init: true) do
    def total
      audio.to_i + attachments.to_i + text.to_i
    end
  end

  module Forum
    class Submission
      attr_reader :state

      def initialize(state = nil)
        @uploads = {}
        return unless state.is_a?(Hash)
        ids = state.values_at("operation_id", "request_id")
        @state = state if ids.all? { |id| id.is_a?(String) && /\A[A-Za-z0-9]{48}\z/.match?(id) }
      end

      def attachment_ids(client, files)
        return nil if files.empty?
        files.map do |file|
          stat = File.stat(file)
          @uploads[[file, stat.size, stat.mtime]] ||= Attachments.send_file(client, file)
        end
      end

      def post(client, path, params, audio: nil, questions: nil)
        # A multipart boundary changes on each attempt. Identify the recording by its contents.
        content = [Client.session_auth_params["name"], path, params, questions, audio && Digest::SHA256.hexdigest(audio)]
        fingerprint = Digest::SHA256.hexdigest(JSON.generate(content))
        if @state.nil? || @state["fingerprint"] != fingerprint
          append_to = yield if block_given?
          return nil if append_to == :cancel
          @state = { "fingerprint" => fingerprint, "operation_id" => SecureRandom.alphanumeric(Client::REQUEST_ID_LENGTH),
                     "request_id" => SecureRandom.alphanumeric(Client::REQUEST_ID_LENGTH) }
          @state["append_to"] = append_to if append_to
        end
        params = params.merge("append_to" => @state["append_to"]) if @state["append_to"]
        headers = { Client::OPERATION_ID_HEADER => @state["operation_id"] }
        headers[Client::REQUEST_ID_HEADER] = @state["request_id"] if Client.cache_response_for_method?("POST")
        begin
          data = if audio
                   body, content_headers = audio_question_payload(audio, questions)
                   client.api_binary_data("POST", path, body, headers.merge(content_headers), params)
                 else
                   client.api_data("POST", path, params, headers: headers)
                 end
        rescue Error => error
          request_id = headers[Client::REQUEST_ID_HEADER]
          raise unless request_id && (error.code == Client::ALREADY_SEEN || (400..499).cover?(error.status.to_i))
          data = original_result(client, request_id, path)
          raise if data.nil?
        end
        @state = nil
        @uploads.clear
        data
      end

      private

      def original_result(client, request_id, path)
        client.cached_operation_data(request_id, path)
      rescue Error => original
        # A retry can be rejected before deduplication (for example by a rate limit).
        # Only a cached rejection establishes what happened to the original submission.
        status = original.status.to_i
        @state = nil if (400..499).cover?(status) && status != 408 && original.code != Client::ALREADY_SEEN
        raise
      end

      def audio_question_payload(audio, questions)
        audio = audio.to_s.b
        return [audio, { "Content-Type" => "application/octet-stream" }] if questions == nil || questions.empty?
        definition = JSON.generate(questions).b
        begin
          boundary = "Elten#{SecureRandom.hex(16)}"
        end while audio.include?(boundary) || definition.include?(boundary)
        body = "--#{boundary}\r\nContent-Disposition: form-data; name=\"questions\"\r\n\r\n".b
        body << definition << "\r\n--#{boundary}\r\n".b
        body << "Content-Disposition: form-data; name=\"file\"; filename=\"post.opus\"\r\nContent-Type: audio/ogg\r\n\r\n".b
        body << audio << "\r\n--#{boundary}--\r\n".b
        [body, { "Content-Type" => "multipart/form-data; boundary=#{boundary}" }]
      end
    end

    FEATURED_THREAD_FIELDS = %i[
      thread_introductions
      thread_hydepark
      thread_moderation
      thread_welcome
    ].freeze

    class << self
      def structure(client, last_ident: nil, last_cache: nil, old_groups: [], old_forums: [], old_threads: [],
        previous: nil, session_auth: nil)
        auth = session_auth && { "name" => session_auth["name"].to_s.dup, "token" => session_auth["token"].to_s.dup }
        params = auth ? auth.dup : {}
        if last_ident.to_s != "" && last_cache.to_s != ""
          params["ident"] = last_ident.to_s
          params["increment"] = 1
        end
        data = client.api_data("GET", "/api/v1/forum", params)
        if truthy?(data["unchanged"])
          response_ident = data["ident"].to_s
          if params["ident"] && (response_ident.empty? || response_ident == params["ident"])
            if previous.is_a?(ForumStructure) && previous.ident == response_ident && previous.raw_cache.equal?(last_cache)
              confirmed = previous.confirmed(structure_url_templates(data["url_templates"]))
              return confirmed if confirmed
            end
            cached = cached_structure_data(last_cache)
            data = cached&.merge("ident" => params["ident"], "url_templates" => data["url_templates"])
          else
            data = nil
          end
        elsif truthy?(data["incremental"])
          data = params["ident"] && expand_incremental_structure(data, cached_structure_data(last_cache, incremental: true))
        else
          return build_structure(data)
        end

        restored = build_structure(data, from_cache: true) if data
        return restored if restored

        data = auth ? client.api_data("GET", "/api/v1/forum", auth) : client.api_data("GET", "/api/v1/forum")
        if truthy?(data["unchanged"]) || truthy?(data["incremental"])
          raise Error.new("Expected a full forum structure", code: "invalid_response")
        end
        build_structure(data)
      end

      def url_from_template(template, id)
        return nil unless template.is_a?(String) && id.is_a?(Integer) && id.positive?
        valid = true
        substituted = false
        url = template.gsub(/\{\{|\}\}|\{id\}|[{}]/) do |token|
          case token
          when "{{"
            "%7B"
          when "}}"
            "%7D"
          when "{id}"
            substituted = true
            id.to_s
          else
            valid = false
            ""
          end
        end
        return nil unless valid && substituted
        uri = URI.parse(url)
        url if uri.is_a?(URI::HTTP) && !uri.host.to_s.empty?
      rescue URI::InvalidURIError
        nil
      end

      def thread(client, thread_id:)
        data = client.api_data("GET", "/api/v1/forum/#{thread_id.to_i}")
        posts = data["posts"].to_a.map { |row| build_post(row) }
        Attachments.cache_infos(data["attachments"], ids: posts.flat_map(&:attachments)) if data["attachments"].is_a?(Array)
        ForumThreadPage.new(
          time: data["time"].to_i,
          count: data["count"].to_i,
          read_posts: data["read_posts"].to_i,
          followed: truthy?(data["followed"]),
          posts: posts
        )
      end

      def trash_threads(client, group_id:)
        data = client.api_data("GET", "/api/v1/forum/group/#{group_id.to_i}/trash")
        data["threads"].to_a.map do |row|
          ForumTrashThread.new(
            id: row["id"].to_i,
            name: row["name"].to_s,
            forum_fullname: row["fullname"].to_s,
            forum_id: row["forumid"].to_i,
            last_update: row["last_update"].to_i,
            trashed: truthy?(row["trashed"]),
            thread_trashed: truthy?(row["thread_trashed"]),
            forum_trashed: truthy?(row["forum_trashed"]),
            contains_trashed_posts: truthy?(row["contains_trashed_posts"]),
            meta: row["meta"].to_s
          )
        end
      end

      def trash_thread(client, thread_id:)
        data = client.api_data("GET", "/api/v1/forum/#{thread_id.to_i}/trash")
        ForumTrashPage.new(
          posts: data["posts"].to_a.map { |row| build_post(row) },
          trashed: truthy?(data["trashed"]),
          thread_trashed: truthy?(data["thread_trashed"]),
          forum_trashed: truthy?(data["forum_trashed"])
        )
      end

      def delete_trashed_posts(client, thread_id:)
        client.api_data("DELETE", "/api/v1/forum/#{thread_id.to_i}/trash", {})
        true
      end

      def user_posts(client, user:, before: nil, limit: 50)
        data = client.api_data("GET", "/api/v1/forum/users/#{user.to_s.urlenc}/posts", clean_hash(
          "before" => before,
          "limit" => limit
        ))
        posts = data["posts"].to_a.map do |row|
          ForumUserPost.new(
            post_id: row["postid"].to_i,
            thread_id: row["threadid"].to_i,
            text: content_text(row, "text"),
            transcription: row["transcription"].to_s,
            audio_url: content_audio_url(row),
            date: forum_post_date(row["date"]),
            format: row["format"].to_i,
            meta: row["meta"].to_s
          )
        end
        ForumUserPostsPage.new(
          posts: posts,
          more: truthy?(data["more"]),
          next_before: data["next_before"].nil? ? nil : data["next_before"].to_i
        )
      end

      def posted_in_threads(client, threads:)
        thread_ids = Array(threads).flatten.map(&:to_i).select(&:positive?).uniq.sort
        raise ArgumentError, "threads must contain at least one positive identifier" if thread_ids.empty?

        params = thread_ids.length == 1 ? { "thread" => thread_ids.first } : { "threads" => thread_ids }
        data = client.api_data("GET", "/api/v1/forum/authored-threads", params)
        statuses = data["threads"].to_a.each_with_object({}) do |row, result|
          result[row["thread"].to_i] = truthy?(row["posted"])
        end
        thread_ids.each_with_object({}) do |thread_id, result|
          result[thread_id] = statuses.fetch(thread_id, false)
        end
      end

      def posted_in_thread?(client, thread_id:)
        posted_in_threads(client, threads: thread_id).fetch(thread_id.to_i, false)
      end

      def search(client, query:, type: nil, transcriptions: false)
        data = client.api_data("GET", "/api/v1/forum", clean_hash(
          "query" => query,
          "type" => type,
          "transcriptions" => truth_param(transcriptions)
        ))
        data["results"].to_a.map do |row|
          ForumSearchResult.new(thread: row["thread"].to_i, count: row["count"].to_i, last_match_date: row["last_match_date"]&.to_i)
        end
      end

      def popular_threads(client)
        data = client.api_data("GET", "/api/v1/forum", { "popular" => "1" })
        data["threads"].to_a.map { |row| row["thread"].to_i }
      end

      def popular_groups(client, threads:)
        groups_by_thread = Array(threads).each_with_object({}) do |thread, groups|
          thread_id = thread.respond_to?(:id) ? thread.id.to_i : 0
          group_id = if thread.respond_to?(:forum) && thread.forum.respond_to?(:group)
            thread.forum.group.respond_to?(:id) ? thread.forum.group.id.to_i : 0
          else
            0
          end
          groups[thread_id] = group_id if thread_id.positive? && group_id.positive?
        end

        popular_threads(client).filter_map { |thread_id| groups_by_thread[thread_id.to_i] }.uniq
      end

      def mark_forum_as_read(client, forumid:)
        client.api_data("PATCH", "/api/v1/forum", { "forum" => forumid.to_i })
        true
      end

      def mark_group_as_read(client, group_id:)
        client.api_data("PATCH", "/api/v1/forum", { "group_id" => group_id })
        true
      end

      def mark_thread_as_read(client, thread_id:)
        client.api_data("PATCH", "/api/v1/forum", { "thread" => thread_id })
        true
      end

      def follow_thread(client, thread_id:)
        client.api_data("POST", "/api/v1/forum/followed-threads", { "thread" => thread_id })
        true
      end

      def unfollow_thread(client, thread_id:)
        client.api_data("DELETE", "/api/v1/forum/followed-thread/#{thread_id.to_i}", {})
        true
      end

      def follow_forum(client, forumid:)
        client.api_data("POST", "/api/v1/forum/followed-forums", { "forum" => forumid.to_i })
        true
      end

      def unfollow_forum(client, forumid:)
        client.api_data("DELETE", "/api/v1/forum/followed-forum/#{forumid.to_i}", {})
        true
      end

      def thread_stats(client, thread_id:)
        data = client.api_data("GET", "/api/v1/forum/#{thread_id.to_i}/stats")
        ForumThreadStats.new(
          followers: data["followers"].to_i,
          mentions: data["mentions"].to_i,
          authors: data["authors"].to_i,
          readers: data["readers"].to_i,
          readers_below_half: data["readers_below_half"].to_i,
          readers_above_90: data["readers_above_90"].to_i,
          readers_all: data["readers_all"].to_i
        )
      end

      def set_thread_marked(client, thread_id:, marked:)
        client.api_data("PATCH", "/api/v1/forum/#{thread_id.to_i}", { "marked" => truth_param(marked) })
        true
      end

      def move_thread(client, thread_id:, forum_id:)
        client.api_data("PATCH", "/api/v1/forum/#{thread_id.to_i}", { "forum" => forum_id.to_i })
        true
      end

      def move_threads(client, thread_ids:, forum_id:)
        client.api_data("PATCH", "/api/v1/forum/threads/move", { "threads" => thread_ids, "forum" => forum_id.to_i })
        true
      end

      def set_thread_meta(client, thread_id:, meta:)
        client.api_data("PATCH", "/api/v1/forum/#{thread_id.to_i}", { "meta" => meta })
        true
      end

      def rename_thread(client, thread_id:, name:)
        client.api_data("PATCH", "/api/v1/forum/#{thread_id.to_i}", { "name" => name })
        true
      end

      def delete_thread(client, thread_id:, permanent: false)
        params = permanent ? { "delete_from_trash" => 1 } : {}
        client.api_data("DELETE", "/api/v1/forum/#{thread_id.to_i}", params)
        true
      end

      def restore_thread(client, thread_id:, forum_id: nil)
        client.api_data("PATCH", "/api/v1/forum/#{thread_id.to_i}/untrash", clean_hash(
          "recursive" => 1,
          "forum" => forum_id.nil? ? nil : forum_id.to_i
        ))
        true
      end

      def delete_threads(client, thread_ids:)
        client.api_data("DELETE", "/api/v1/forum/threads", { "threads" => thread_ids })
        true
      end

      def set_thread_closed(client, thread_id:, closed:)
        client.api_data("PATCH", "/api/v1/forum/#{thread_id.to_i}", { "closed" => truth_param(closed) })
        true
      end

      def set_threads_closed(client, thread_ids:, closed:)
        client.api_data("PATCH", "/api/v1/forum/threads/closed", {
          "threads" => thread_ids,
          "closed" => truth_param(closed)
        })
        true
      end

      def set_thread_pinned(client, thread_id:, pinned:)
        client.api_data("PATCH", "/api/v1/forum/#{thread_id.to_i}", { "pinned" => truth_param(pinned) })
        true
      end

      def offer_thread(client, thread_id:, group_id:, reason: nil)
        return offer_threads(client, thread_ids: [thread_id], group_id: group_id, reason: reason) unless reason.to_s.strip.empty?
        client.api_data("PATCH", "/api/v1/forum/#{thread_id.to_i}", { "offered" => group_id })
        true
      end

      def offer_threads(client, thread_ids:, group_id:, reason: nil)
        reason = reason.to_s.strip
        params = { "threads" => thread_ids, "group" => group_id }
        if reason.empty?
          client.api_data("PATCH", "/api/v1/forum/threads/offer", params)
        else
          client.api_data("POST", "/api/v1/forum/threads/offer", params.merge("reason" => reason))
        end
        true
      end

      def accept_thread_offer(client, thread_id:, forum_id:)
        client.api_data("PATCH", "/api/v1/forum/#{thread_id.to_i}/offer", { "forum" => forum_id.to_i })
        true
      end

      def refuse_thread_offer(client, thread_id:)
        client.api_data("PATCH", "/api/v1/forum/#{thread_id.to_i}", { "offered" => 0 })
        true
      end

      def create_thread(client, forumid:, name:, text:, follow: false, polls: nil, attachments: nil, format: 0, questions: nil, submission: Submission.new)
        params = clean_hash(
          "forum" => forumid.to_i,
          "thread_name" => name,
          "text" => text,
          "follow" => truth_param(follow),
          "polls" => csv_value(polls),
          "questions" => questions,
          "attachments" => csv_value(attachments),
          "format" => format
        )
        submission.post(client, "/api/v1/forum", params)["thread"].to_i
      end

      def create_audio_thread(client, forumid:, name:, audio:, follow: false, questions: nil, submission: Submission.new)
        params = { "forum" => forumid.to_i, "thread_name" => name, "audio" => 1, "follow" => truth_param(follow) }
        submission.post(client, "/api/v1/forum", params, audio: audio, questions: questions)["thread"].to_i
      end

      def create_post(client, **options)
        submit_reply(client, **options)["id"].to_i
      end

      def submit_reply(client, thread_id:, text:, attachments: nil, format: 0, questions: nil, submission: Submission.new, &choose_append_target)
        params = clean_hash("text" => text, "questions" => questions, "attachments" => csv_value(attachments), "format" => format)
        submission.post(client, "/api/v1/forum/#{thread_id.to_i}", params, &choose_append_target)
      end

      def create_audio_post(client, thread_id:, audio:, questions: nil, submission: Submission.new)
        submission.post(client, "/api/v1/forum/#{thread_id.to_i}", { "audio" => 1 }, audio: audio, questions: questions)["id"].to_i
      end

      def post_questions(client, post_id:)
        client.api_data("GET", "/api/v1/forum/post/#{post_id.to_i}/questions")
      end

      def create_post_question(client, post_id:, question:)
        client.api_data("POST", "/api/v1/forum/post/#{post_id.to_i}/questions", question)
      end

      def edit_post_question(client, post_id:, question_id:, question:)
        client.api_data("PATCH", "/api/v1/forum/post/#{post_id.to_i}/questions/#{question_id.to_i}", question)
      end

      def delete_post_question(client, post_id:, question_id:)
        client.api_data("DELETE", "/api/v1/forum/post/#{post_id.to_i}/questions/#{question_id.to_i}")
      end

      def answer_post_question(client, post_id:, question_id:, answer_id:)
        client.api_data("PUT", "/api/v1/forum/post/#{post_id.to_i}/questions/#{question_id.to_i}/answer", { "answer" => answer_id })
      end

      def withdraw_post_question_answer(client, post_id:, question_id:)
        client.api_data("DELETE", "/api/v1/forum/post/#{post_id.to_i}/questions/#{question_id.to_i}/answer")
      end

      def set_post_meta(client, post_id:, meta:)
        client.api_data("PATCH", "/api/v1/forum/post/#{post_id.to_i}", { "meta" => meta })
        true
      end

      def edit_post(client, post_id:, text:, attachments: nil, format: 0)
        client.api_data("PATCH", "/api/v1/forum/post/#{post_id.to_i}", clean_hash(
          "text" => text,
          "attachments" => csv_value(attachments),
          "format" => format
        ))
        true
      end

      def delete_post(client, post_id:, permanent: false)
        params = permanent ? { "delete_from_trash" => 1 } : {}
        client.api_data("DELETE", "/api/v1/forum/post/#{post_id.to_i}", params)
        true
      end

      def restore_post(client, post_id:, thread_id: nil)
        client.api_data("PATCH", "/api/v1/forum/post/#{post_id.to_i}/untrash", clean_hash(
          "destination_thread" => thread_id.nil? ? nil : thread_id.to_i
        ))
        true
      end

      def delete_posts(client, post_ids:)
        client.api_data("DELETE", "/api/v1/forum/posts", { "posts" => post_ids })
        true
      end

      def move_post(client, post_id:, thread_id:)
        client.api_data("PATCH", "/api/v1/forum/post/#{post_id.to_i}/move", { "destination_thread" => thread_id })
        true
      end

      def merge_posts(client, thread_id:, post_ids:, adjacent: false, revision: nil)
        params = clean_hash("thread" => thread_id, "posts" => post_ids, "adjacent" => adjacent, "revision" => revision)
        client.api_data(revision ? "PATCH" : "POST", "/api/v1/forum/posts/merge", params)
      end

      def move_posts(client, post_ids:, thread_id: nil, before_post_id: nil)
        if thread_id.nil? == before_post_id.nil?
          raise ArgumentError, "exactly one post move destination is required"
        end

        client.api_data("PATCH", "/api/v1/forum/posts/move", clean_hash(
          "posts" => post_ids,
          "destination_thread" => thread_id,
          "destination_post" => before_post_id
        ))
        true
      end

      def reorder_post(client, post_id:, before_post_id:)
        client.api_data("PATCH", "/api/v1/forum/post/#{post_id.to_i}/move", { "destination_post" => before_post_id.to_i })
        true
      end

      def set_post_locked(client, post_id:, locked:)
        client.api_data("PATCH", "/api/v1/forum/post/#{post_id.to_i}/locked", { "locked" => truth_param(locked) })
        true
      end

      def set_posts_locked(client, post_ids:, locked:)
        client.api_data("PATCH", "/api/v1/forum/posts/locked", {
          "posts" => post_ids,
          "locked" => truth_param(locked)
        })
        true
      end

      def like_post(client, post_id:)
        client.api_data("PUT", "/api/v1/forum/post/#{post_id.to_i}/like", {})
        true
      end

      def unlike_post(client, post_id:)
        client.api_data("DELETE", "/api/v1/forum/post/#{post_id.to_i}/like", {})
        true
      end

      def post_likes(client, post_id:)
        data = client.api_data("GET", "/api/v1/forum/post/#{post_id.to_i}/likes")
        data["users"].to_a.map(&:to_s)
      end

      def original_post(client, post_id:)
        data = client.api_data("GET", "/api/v1/forum/post/#{post_id.to_i}/original")
        data["original"].to_s
      end

      def report_post(client, post_id:, comment:, suggestion: nil, suggestion_flags: nil, suggestion_range: nil)
        client.api_data("POST", "/api/v1/forum/post/#{post_id.to_i}/reports", clean_hash(
          "comment" => comment,
          "suggestion" => suggestion,
          "suggestion_flags" => suggestion_flags,
          "suggestion_range" => suggestion_range
        ))
        true
      end

      def list_bookmarks(client, thread_id: nil)
        data = client.api_data("GET", "/api/v1/forum/bookmarks", clean_hash("thread" => thread_id))
        data["bookmarks"].to_a.map { |row| build_bookmark(row) }
      end

      def create_bookmark(client, thread_id:, post_id:, description:)
        data = client.api_data("POST", "/api/v1/forum/bookmarks", { "thread" => thread_id, "post" => post_id, "description" => description })
        data["id"].to_i
      end

      def delete_bookmark(client, bookmark_id:)
        client.api_data("DELETE", "/api/v1/forum/bookmark/#{bookmark_id.to_i}", {})
        true
      end

      def list_mentions(client, all: false)
        data = client.api_data("GET", "/api/v1/forum/mentions", { "all" => truth_param(all) })
        data["mentions"].to_a.map { |row| build_mention(row) }
      end

      def create_mention(client, user:, thread_id:, post_id:, message:)
        create_mentions(client, users: [user], thread_id: thread_id, post_id: post_id, message: message).first
      end

      def create_mentions(client, users:, thread_id:, post_id:, message:)
        data = client.api_data("POST", "/api/v1/forum/mentions", { "users" => users, "thread" => thread_id, "post" => post_id, "message" => message })
        data["ids"].to_a.map(&:to_i)
      end

      def notice_mention(client, mention_id:)
        client.api_data("PATCH", "/api/v1/forum/mention/#{mention_id.to_i}/noticed", {})
        true
      end

      def list_forum_templates(client, forumid:)
        data = client.api_data("GET", "/api/v1/forum/forum/#{forumid.to_i}/templates")
        data["templates"]
      end

      def set_forum_templates(client, forumid:, templates:)
        data = client.api_data("PUT", "/api/v1/forum/forum/#{forumid.to_i}/templates", { "templates" => templates })
        data["templates"]
      end

      def list_forum_tags(client, forumid:)
        data = client.api_data("GET", "/api/v1/forum/forum/#{forumid.to_i}/tags")
        data["tags"].to_a.map { |row| build_tag(row) }
      end

      def create_forum_tag(client, forumid:, label:, taglist:)
        data = client.api_data("POST", "/api/v1/forum/forum/#{forumid.to_i}/tags", clean_hash(
          "label" => label,
          "taglist" => taglist
        ))
        data["id"].to_i
      end

      def delete_forum_tag(client, forumid:, tag_id:)
        client.api_data("DELETE", "/api/v1/forum/forum/#{forumid.to_i}/tags/#{tag_id.to_i}", {})
        true
      end

      def group_members(client, group_id:)
        data = client.api_data("GET", "/api/v1/forum/group/#{group_id.to_i}/members")
        data["members"].to_a.map do |row|
          ForumMember.new(
            user: row["user"].to_s,
            role: row["role"].to_i,
            inherit: truthy?(row["inherit"]),
            totime: row["totime"].to_i
          )
        end
      end

      def group_most_active_members(client, group_id:)
        data = client.api_data("GET", "/api/v1/forum/group/#{group_id.to_i}/most-active-members")
        data["members"].to_a.map { |row| row.is_a?(Hash) ? row["user"].to_s : row.to_s }
      end

      def group_size(client, group_id:)
        data = client.api_data("GET", "/api/v1/forum/group/#{group_id.to_i}/size")
        ForumGroupSize.new(
          audio: data["audio_size"].to_i,
          attachments: data["attachments_size"].to_i,
          text: data["text_size"].to_i
        )
      end

      def join_group(client, group_id:)
        data = client.api_data("POST", "/api/v1/forum/group/#{group_id.to_i}/membership", {})
        data["role"].to_i
      end

      def leave_group(client, group_id:)
        client.api_data("DELETE", "/api/v1/forum/group/#{group_id.to_i}/membership", {})
        true
      end

      def create_group(client, name:, description:, lang:, public:, open:)
        data = client.api_data("POST", "/api/v1/forum/groups", clean_hash(
          "name" => name,
          "description" => description,
          "lang" => lang,
          "public" => truth_param(public),
          "open" => truth_param(open)
        ))
        data["id"].to_i
      end

      def update_group(client, group_id:, name: nil, description: nil, public: nil, open: nil)
        client.api_data("PATCH", "/api/v1/forum/group/#{group_id.to_i}", clean_hash(
          "name" => name,
          "description" => description,
          "public" => public.nil? ? nil : truth_param(public),
          "open" => open.nil? ? nil : truth_param(open)
        ))
        true
      end

      def delete_group(client, group_id:)
        client.api_data("DELETE", "/api/v1/forum/group/#{group_id.to_i}", {})
        true
      end

      def invite_user(client, group_id:, user:)
        data = client.api_data("POST", "/api/v1/forum/group/#{group_id.to_i}/invitations", { "user" => user })
        data["role"].to_i
      end

      def update_member(client, group_id:, user:, action:, inherit: nil, totime: nil)
        client.api_data("PATCH", "/api/v1/forum/group/#{group_id.to_i}/members/#{user.to_s.urlenc}", clean_hash(
          "action" => action,
          "inherit" => inherit.nil? ? nil : truth_param(inherit),
          "totime" => totime
        ))
        true
      end

      def group_motd(client, group_id:)
        data = client.api_data("GET", "/api/v1/forum/group/#{group_id.to_i}/motd")
        data["text"].to_s
      end

      def update_group_motd(client, group_id:, text:)
        client.api_data("PATCH", "/api/v1/forum/group/#{group_id.to_i}/motd", { "text" => text })
        true
      end

      def group_regulations(client, group_id:)
        data = client.api_data("GET", "/api/v1/forum/group/#{group_id.to_i}/regulations")
        data["text"].to_s
      end

      def update_group_regulations(client, group_id:, text:)
        client.api_data("PATCH", "/api/v1/forum/group/#{group_id.to_i}/regulations", { "text" => text })
        true
      end

      def group_reports(client, group_id:)
        data = client.api_data("GET", "/api/v1/forum/group/#{group_id.to_i}/reports")
        data["reports"].to_a.map { |row| build_report(row) }
      end

      def resolve_report(client, group_id:, report_id:, status:, reason: nil, use_suggestion: false)
        client.api_data("PATCH", "/api/v1/forum/group/#{group_id.to_i}/reports/#{report_id.to_i}", clean_hash(
          "status" => status,
          "reason" => reason,
          "use_suggestion" => use_suggestion ? 1 : nil
        ))
        true
      end

      def group_log(client, group_id:)
        data = client.api_data("GET", "/api/v1/forum/group/#{group_id.to_i}/log")
        data["entries"].to_a.map { |row| build_log_entry(row) }
      end

      def get_group_settings(client, group_id:)
        client.api_data("GET", "/api/v1/forum/group/#{group_id.to_i}/settings")
      end

      def update_group_settings(client, group_id:, settings:)
        client.api_data("PATCH", "/api/v1/forum/group/#{group_id.to_i}/settings", settings.to_h)
        true
      end

      def create_forum(client, group_id:, name:, description: nil, type: 0, private: false)
        data = client.api_data("POST", "/api/v1/forum/group/#{group_id.to_i}/forums", clean_hash(
          "name" => name,
          "description" => description,
          "type" => type,
          "private" => truth_param(private)
        ))
        data["forumid"].to_i
      end

      def update_forum(client, forumid:, name: nil, description: nil, type: nil, private: nil)
        client.api_data("PATCH", "/api/v1/forum/forum/#{forumid.to_i}", clean_hash(
          "name" => name,
          "description" => description,
          "type" => type,
          "private" => private.nil? ? nil : truth_param(private)
        ))
        true
      end

      def set_forum_meta(client, forumid:, meta:)
        client.api_data("PATCH", "/api/v1/forum/forum/#{forumid.to_i}", { "meta" => meta })
        true
      end

      def set_forum_closed(client, forumid:, closed:)
        client.api_data("PATCH", "/api/v1/forum/forum/#{forumid.to_i}", { "closed" => truth_param(closed) })
        true
      end

      def move_forum(client, forumid:, position:)
        client.api_data("PATCH", "/api/v1/forum/forum/#{forumid.to_i}", { "position" => position.to_i })
        true
      end

      def delete_forum(client, forumid:)
        client.api_data("DELETE", "/api/v1/forum/forum/#{forumid.to_i}", {})
        true
      end

      private

      def build_structure(data, from_cache: false)
        groups = build_groups(data["groups"])
        forums = build_forums(data["forums"], groups, require_parents: from_cache)
        return unless forums
        threads = build_threads(data["threads"], forums, require_parents: from_cache)
        return unless threads

        validate_group_featured_threads(groups, threads)
        raw_cache_data = raw_structure_data(data)
        raw_cache = JSON.generate(raw_cache_data).freeze
        templates = raw_cache_data.fetch("url_templates")
        templates_offset = raw_cache.bytesize - JSON.generate(templates).bytesize - 1
        ident = data["ident"].to_s
        ident = Digest::SHA256.hexdigest(raw_cache)[0, 40] if ident.empty?
        ForumStructure.new(groups: groups, forums: forums, threads: threads, ident: ident, raw_cache: raw_cache,
          url_templates: templates, templates_offset: templates_offset)
      rescue NoMethodError, TypeError, RangeError, JSON::GeneratorError
        # A legacy caller can supply valid JSON with a field the model cannot convert.
        raise unless from_cache
        nil
      end

      def cached_structure_data(raw_cache, incremental: false)
        data = JSON.parse(raw_cache.to_s)
        return nil unless data.is_a?(Hash)
        return nil unless data["groups"].is_a?(Array) && data["forums"].is_a?(Array) && data["threads"].is_a?(Array)
        # A delta validates old rows while building its lookup by ID.
        return data if incremental
        return nil unless data["groups"].all? { |row| row.is_a?(Hash) && structure_id?(row["id"]) }
        return nil unless data["forums"].all? { |row| row.is_a?(Hash) && structure_id?(row["forumid"]) }
        return nil unless data["threads"].all? { |row| row.is_a?(Hash) && structure_id?(row["id"]) && structure_id?(row["forumid"]) }

        raw_structure_data(data)
      rescue JSON::ParserError
        nil
      end

      def structure_id?(id)
        return id.positive? if id.is_a?(Integer)

        id.is_a?(String) && Integer(id, 10, exception: false)&.positive?
      end

      def raw_structure_data(data)
        {
          "groups" => data["groups"].to_a,
          "forums" => data["forums"].to_a,
          "threads" => data["threads"].to_a,
          "url_templates" => structure_url_templates(data["url_templates"])
        }
      end

      def structure_url_templates(templates)
        templates.is_a?(Hash) ? templates.slice("group", "forum", "thread") : {}
      end

      def expand_incremental_structure(data, cached_data)
        return nil if cached_data == nil

        groups = expand_incremental_rows(data["groups"], cached_data["groups"], "id")
        forums = expand_incremental_rows(data["forums"], cached_data["forums"], "forumid")
        threads = expand_incremental_rows(data["threads"], cached_data["threads"], "id", "forumid")
        return nil if groups == nil || forums == nil || threads == nil

        {
          "ident" => data["ident"].to_s,
          "groups" => groups,
          "forums" => forums,
          "threads" => threads,
          "url_templates" => data["url_templates"]
        }
      end

      def expand_incremental_rows(rows, old_rows, id_key, parent_key = nil)
        return unless rows.is_a?(Array)

        old_by_id = {}
        old_rows.each do |row|
          return unless row.is_a?(Hash)
          id = row[id_key]
          return unless structure_id?(id)
          return if parent_key && !structure_id?(row[parent_key])
          old_by_id[id.to_i] = row
        end
        rows.map do |row|
          return unless row.is_a?(Hash)
          if row.key?("ref")
            ref = row["ref"]
            return unless row.size == 1
            ref = Integer(ref, 10, exception: false) if ref.is_a?(String)
            old_by_id.fetch(ref) { return }
          else
            return unless structure_id?(row[id_key])
            return if parent_key && !structure_id?(row[parent_key])
            row
          end
        end
      end

      def build_groups(rows)
        rows.to_a.map do |row|
          group = Struct_Forum_Group.new(row["id"].to_i)
          group.name = row["name"].to_s
          group.founder = row["founder"].to_s
          group.description = row["description"].to_s
          group.lang = row["lang"].to_s
          group.recommended = truthy?(row["recommended"])
          group.members_can_invite = truthy?(row["members_can_invite"])
          group.open = truthy?(row["open"])
          group.public = truthy?(row["public"])
          group.role = row["role"].to_i
          group.forums = row["forums"].to_i
          group.threads = row["threads"].to_i
          group.posts = row["posts"].to_i
          group.readposts = row["readposts"].to_i
          group.acmembers = row["acmembers"].to_i
          group.created = row["created"].to_i
          group.hasregulations = truthy?(row["hasregulations"])
          group.hasmotd = truthy?(row["hasmotd"])
          group.hasnewmotd = group.hasmotd && truthy?(row["hasnewmotd"])
          group.preventpolls = truthy?(row["preventpolls"])
          group.preventattachments = truthy?(row["preventattachments"])
          group.allowpostreporting = truthy?(row["allowpostreporting"])
          group.reportreasons = row["reportreasons"].to_a.map(&:to_s)
          group.audiolimit = row["audiolimit"].to_i
          group.blog = row["blog"].to_s
          group.showpostreports = row["showpostreports"].to_i
          group.parent = row["parent"].to_i
          group.applyglobalbans = truthy?(row["applyglobalbans"])
          group.hidden = truthy?(row["hidden"])
          FEATURED_THREAD_FIELDS.each do |field|
            group.public_send("#{field}=", row[field.to_s].to_i)
          end
          group
        end
      end

      def build_forums(rows, groups, require_parents: false)
        group_by_id = groups.each_with_object({}) { |group, result| result[group.id] = group }
        rows.to_a.map do |row|
          forum = Struct_Forum_Forum.new(row["forumid"].to_i)
          forum.fullname = row["name"].to_s
          forum.type = row["type"].to_i
          forum.group = group_by_id.fetch(row["group_id"].to_i) do
            return if require_parents
            Struct_Forum_Group.new(0)
          end
          forum.description = row["description"].to_s
          forum.meta = row["meta"].to_s
          forum.has_templates = truthy?(row["has_templates"])
          forum.closed = truthy?(row["closed"])
          forum.private = truthy?(row["private"])
          forum.followed = truthy?(row["followed"])
          forum.threads = row["threads"].to_i
          forum.posts = row["posts"].to_i
          forum.readposts = row["readposts"].to_i
          forum
        end
      end

      def build_threads(rows, forums, require_parents: false)
        forum_by_id = forums.each_with_object({}) { |forum, result| result[forum.id] = forum }
        rows.to_a.map do |row|
          thread = Struct_Forum_Thread.new(row["id"].to_i)
          thread.name = row["name"].to_s
          thread.meta = row["meta"].to_s
          thread.author = row["author"].to_s
          thread.forum = forum_by_id.fetch(row["forumid"].to_i) do
            return if require_parents
            nil
          end
          thread.pinned = truthy?(row["pinned"])
          thread.closed = truthy?(row["closed"])
          thread.followed = truthy?(row["followed"])
          thread.marked = truthy?(row["marked"])
          thread.lastupdate = row["last_update"].to_i
          thread.posts = row["posts"].to_i
          thread.readposts = row["readposts"].to_i
          thread.offered = row["offered"].to_i
          thread.offer_reason = row["offer_reason"].to_s
          thread
        end
      end

      def validate_group_featured_threads(groups, threads)
        group_by_thread_id = threads.each_with_object({}) do |thread, result|
          group = thread.forum&.group
          result[thread.id] = group.id if group != nil
        end
        groups.each do |group|
          FEATURED_THREAD_FIELDS.each do |field|
            thread_id = group.public_send(field).to_i
            group.public_send("#{field}=", 0) unless group_by_thread_id[thread_id] == group.id
          end
        end
      end

      def build_post(row)
        post = Struct_Forum_Post.new(row["id"].to_i)
        author = row["author"].to_s
        post.raw_author = author
        post.audio_post = row["type"].to_i != 0
        post.author = author.respond_to?(:maintext) ? author.maintext : author
        post.authorname = author.respond_to?(:lore) ? author.lore : ""
        post.post = content_text(row, "text")
        post.meta = row["meta"].to_s
        post.signature = row["signature"].to_s
        post.audio_url = content_audio_url(row) if post.respond_to?(:audio_url=)
        post.date = forum_post_date(row["date"])
        post.append_until = row["append_until"].to_i
        post.polls = csv_list(row["polls"]).map(&:to_i)
        post.questions_count = row["questions_count"].to_i
        post.attachments = csv_list(row["attachments"])
        post.liked = truthy?(row["liked"])
        post.edited = truthy?(row["edited"])
        post.locked = truthy?(row["locked"])
        post.likes = row["likes"].to_i
        post.format = row["format"].to_i
        post.transcription = row["transcription"].to_s
        post.banned = truthy?(row["banned"])
        post.archived = truthy?(row["archived"])
        post.trashed = truthy?(row["trashed"]) if post.respond_to?(:trashed=)
        post
      end

      def forum_post_date(value)
        text = value.to_s
        return "" if text.empty?
        return text.sub(/\A(\d{4}-\d{2}-\d{2} \d{2}:\d{2}):\d{2}\z/) { Regexp.last_match(1) } unless text.match?(/\A\d+\z/)

        timestamp = text.to_i
        return "" if timestamp <= 0

        format_date(Time.at(timestamp), false, false)
      rescue StandardError
        Time.at(timestamp).strftime("%Y-%m-%d %H:%M")
      end

      def build_bookmark(row)
        bookmark = Struct_Forum_Bookmark.new(row["id"].to_i)
        bookmark.description = row["description"].to_s
        bookmark.thread = row["thread"].to_i
        bookmark.post = row["post"].to_i
        bookmark
      end

      def build_mention(row)
        mention = Struct_Forum_Mention.new(row["id"].to_i)
        mention.author = row["author"].to_s
        mention.thread = row["thread"].to_i
        mention.post = row["post"].to_i
        mention.message = row["message"].to_s
        mention.time = Time.at(row["time"].to_i)
        mention
      end

      def build_tag(row)
        ForumTag.new(id: row["id"].to_i, label: row["label"].to_s, taglist: row["taglist"].to_s)
      end

      def build_report(row)
        report = Struct_Forum_Report.new
        report.id = row["id"].to_i
        report.user = row["user"].to_s
        report.thread = row["thread"].to_i
        report.post = row["post"].to_i
        report.postvalue = row["post_value"].to_s
        report.content = row["content"].to_s
        report.creationtime = Time.at(row["creation_time"].to_i) if row["creation_time"].to_i.positive?
        report.solved = truthy?(row["solved"])
        report.status = row["status"].to_i
        report.reason = row["reason"].to_s
        report.solutiontime = Time.at(row["solution_time"].to_i) if row["solution_time"].to_i.positive?
        report.moderator = row["moderator"].to_s
        report.suggestion = row["suggestion"].to_s
        report.suggestion = nil if report.suggestion.empty?
        report.suggestion_flags = row["suggestion_flags"].to_h.transform_keys(&:to_s)
        report.suggestion_range = row["suggestion_range"].to_s
        report.suggestion_range = nil if report.suggestion_range.empty?
        report.suggestion_used = truthy?(row["suggestion_used"])
        report
      end

      def build_log_entry(row)
        entry = Struct_Forum_LogEntry.new
        entry.id = row["id"].to_i
        entry.user = row["user"].to_s
        entry.action = row["action"].to_s
        entry.time = row["time"].to_i
        entry.group1 = row["group1"].to_i
        entry.forum1 = row["forum1id"].to_i
        entry.thread1 = row["thread1"].to_i
        entry.post1 = row["post1"].to_i
        entry.group2 = row["group2"].to_i
        entry.forum2 = row["forum2id"].to_i
        entry.thread2 = row["thread2"].to_i
        entry.post2 = row["post2"].to_i
        entry.oldcontent = row["oldcontent"].to_s
        entry.newcontent = row["newcontent"].to_s
        entry
      end

      def content_text(row, key)
        row[key].to_s
      end

      def content_audio_url(row)
        audio = row["audio"]
        return "" unless audio.is_a?(Hash) && audio["url"].to_s != ""

        Client.absolute_api_url(audio["url"])
      end

      def clean_hash(hash)
        hash.each_with_object({}) { |(key, value), result| result[key] = value unless value.nil? }
      end

      def csv_value(value)
        return nil if value.nil?
        return value.map(&:to_s).reject(&:empty?).join(",") if value.is_a?(Array)

        value.to_s
      end

      def csv_list(value)
        value.to_s.split(",").reject(&:empty?)
      end

      def truth_param(value)
        truthy?(value) ? 1 : 0
      end

      def truthy?(value)
        value == true || value.to_s == "1" || value.to_s.downcase == "true"
      end
    end
  end
end
