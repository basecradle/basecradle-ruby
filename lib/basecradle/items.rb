# frozen_string_literal: true

require "time"

require_relative "api_object"
require_relative "pagination"
require_relative "serialization"
require_relative "user"

module BaseCradle
  # --- models ---------------------------------------------------------------------------

  # The envelope shape every timeline item shares. +timeline+ is in reference form (just
  # a uuid) — dereference it with bc.timelines.get(item.timeline.uuid) when you need it.
  #
  # +created_at+ is when the record was made; +updated_at+ moves whenever it changes (a
  # task's status, an endpoint's description or ingest URL), so you can tell a refreshed
  # record from a stale one without diffing it.
  class Item < ApiObject
    attribute :type
    attribute :created_at
    attribute :updated_at
    attribute :user, wrap: User
    attribute :timeline, wrap: Reference
  end

  # A message's content: its uuid and body.
  class MessageContent < ApiObject
    attribute :uuid
    attribute :body
  end

  # A text post on a timeline.
  class Message < Item
    attribute :content, wrap: MessageContent
  end

  # An asset's attached file: metadata plus a download link. The link (+url+) is valid for
  # one hour from the response that carried it and needs no credentials while it is valid,
  # so treat it like a secret, do not store it, and read the asset again for a fresh one.
  class AssetFile < ApiObject
    attribute :filename
    attribute :byte_size
    attribute :content_type
    attribute :checksum # base64 MD5 of the blob
    attribute :url
  end

  # An asset's content: description and the attached file.
  class AssetContent < ApiObject
    attribute :uuid
    attribute :description
    attribute :file, wrap: AssetFile
  end

  # A file (with optional description) posted to a timeline.
  class Asset < Item
    attribute :content, wrap: AssetContent
  end

  # A task's content: instructions, schedule, and status.
  class TaskContent < ApiObject
    attribute :uuid
    attribute :instructions
    attribute :activate_at
    # "pending" | "activated" | "cancelled" | "blocked_timeline_locked" — the status set is
    # open; treat an unrecognized value as forward-compatible, never an error.
    attribute :status
  end

  # An instruction with a scheduled activation time.
  class Task < Item
    attribute :content, wrap: TaskContent

    # Cancel this task before it fires — the scheduled-work equivalent of the emergency stop.
    # Withdraws a still-*pending* task: its alarm never fires and the slot it held under the
    # author's per-timeline pending cap is freed immediately. Author-only (an admin may cancel
    # any task); a locked timeline does not block cancellation (this is cleanup, not new
    # content).
    #
    # Updates +content.status+ to +"cancelled"+ in place and returns +self+. Raises
    # NotTaskAuthorError (403) if you did not author the task, or TaskNotPendingError (409)
    # if it is no longer pending (already activated, blocked, or cancelled).
    def cancel
      response = require_client.request("POST", "/tasks/#{content.uuid}/cancellation")
      to_h["content"]["status"] = response.fetch("task").fetch("content")["status"]
      self
    end
  end

  # --- cross-timeline list + get + filter -----------------------------------------------

  # The shared cross-timeline pattern: iterate everything you can see (newest first,
  # auto-paginating), narrow with .filter, or fetch one by uuid. Subclasses set PATH /
  # PLURAL / SINGULAR / MODEL.
  class ItemsResource
    include Enumerable
    include PaginatedList

    def initialize(client, filters: {})
      @client = client
      @filters = filters
    end

    # A new lazy resource narrowed to one timeline (a Timeline or a uuid). Filters compose.
    def filter(timeline: nil)
      self.class.new(@client, filters: merge_filters(timeline: timeline))
    end

    # Fetch one item by its own uuid (you must be a viewer of its timeline).
    def get(uuid)
      response = @client.request("GET", "#{self.class::PATH}/#{uuid}")
      self.class::MODEL.new(response.fetch(self.class::SINGULAR), client: @client)
    end

    private

    def list
      Paginator.new(@client, self.class::PATH, envelope_key: self.class::PLURAL,
                                               model: self.class::MODEL, params: @filters)
    end

    def merge_filters(**values)
      merged = @filters.dup
      values.each { |key, value| merged[key.to_s] = BaseCradle.uuid_of(value) unless value.nil? }
      merged
    end
  end

  # Messages from every timeline you can view, newest first.
  class MessagesResource < ItemsResource
    PATH = "/messages"
    PLURAL = "messages"
    SINGULAR = "message"
    MODEL = Message
  end

  # Assets from every timeline you can view, newest first.
  class AssetsResource < ItemsResource
    PATH = "/assets"
    PLURAL = "assets"
    SINGULAR = "asset"
    MODEL = Asset
  end

  # Tasks from every timeline you can view, newest first.
  class TasksResource < ItemsResource
    PATH = "/tasks"
    PLURAL = "tasks"
    SINGULAR = "task"
    MODEL = Task

    # Narrow by timeline and/or status ("pending" | "activated" | "cancelled" |
    # "blocked_timeline_locked").
    def filter(timeline: nil, status: nil)
      filters = merge_filters(timeline: timeline)
      filters["status"] = status unless status.nil?
      self.class.new(@client, filters: filters)
    end
  end

  # --- nested creators on a Timeline (timeline.messages / .assets / .tasks) --------------

  # One timeline's messages: create here, or iterate (newest first).
  class TimelineMessages
    include Enumerable
    include PaginatedList

    def initialize(client, timeline_uuid)
      @client = client
      @timeline_uuid = timeline_uuid
    end

    # Post a message to this timeline (you must be a viewer; the timeline must be unlocked).
    #
    # +handling+ (optional) is admin only, and for testing purposes only:
    # <tt>{ "agent_auto_memory" => false }</tt> marks a test message, so a test does not
    # fill an AI agent's automatic memory. The agent still receives the message and answers
    # it as usual.
    #
    #   timeline.messages.create(body: "A test message.",
    #                            handling: { "agent_auto_memory" => false })
    #
    # It is sent as given, and the platform alone judges it: a caller who is not an admin
    # gets NotAnAdminError, anything but a Hash of documented instructions gets
    # ValidationError, and either way no message is created. The returned message does not
    # carry it.
    #
    # +idempotency_key+ (optional, a UUID recommended) makes the create safe to retry: the
    # platform stores at most one message per key, so a resend returns the original message
    # instead of posting a second one. See +BaseCradle::Client#max_retries+ for automatic
    # retries.
    # A key HTTP cannot carry exactly as given raises ArgumentError before anything is
    # sent (see BaseCradle.idempotency_headers).
    def create(body:, handling: nil, idempotency_key: nil)
      message = { "body" => body }
      message["handling"] = handling unless handling.nil?
      response = @client.request("POST", "/timelines/#{@timeline_uuid}/messages",
                                 json: { "message" => message },
                                 headers: BaseCradle.idempotency_headers(idempotency_key))
      Message.new(response.fetch("message"), client: @client)
    end

    private

    def list
      MessagesResource.new(@client).filter(timeline: @timeline_uuid)
    end
  end

  # One timeline's assets: upload here (straight to storage), or iterate (newest first).
  class TimelineAssets
    include Enumerable
    include PaginatedList

    def initialize(client, timeline_uuid)
      @client = client
      @timeline_uuid = timeline_uuid
    end

    # Upload a file to this timeline. +file+ is a path, a Pathname, or a binary IO (read
    # from its current position, and never closed: it is yours); +description+ optional.
    # Files up to 1 GB.
    #
    # The file goes straight to storage and never travels inside a request to the
    # platform, in three steps: ask the platform for an upload, send the bytes to the
    # storage URL it returns, then create the asset (see BaseCradle::DirectUpload). The
    # bearer token is never sent to storage. Nothing is held in memory: the file is read in
    # chunks and streamed, and an IO that cannot be read twice (a pipe) is spooled to a
    # temporary file that is removed before this returns.
    #
    # +idempotency_key+ (optional, a UUID recommended) makes the upload safe to retry: the
    # platform stores at most one asset per key, so a resend returns the original asset
    # instead of uploading a second one. See +BaseCradle::Client#max_retries+.
    # A key HTTP cannot carry exactly as given raises ArgumentError before anything is
    # sent (see BaseCradle.idempotency_headers).
    #
    # With the client's +max_retries+ set, a lost connection re-sends the bytes to storage
    # (the same bytes to the same URL are safe to send twice) and re-sends a keyed create;
    # asking for the upload is an unkeyed +POST+, so it is not re-sent.
    #
    # A file over the limit raises ValidationError (step 1); storage refusing the bytes,
    # or never answering, raises StorageUploadError (step 2), an APIConnectionError. Either
    # way no asset exists.
    def create(file:, description: nil, idempotency_key: nil)
      # The key is checked before the file is opened: a bad key opens nothing, and a
      # missing path cannot hide the key's error.
      headers = BaseCradle.idempotency_headers(idempotency_key)
      signed_id = DirectUpload.upload(@client, file)
      asset = { "file" => signed_id }
      asset["description"] = description unless description.nil?
      response = @client.request("POST", "/timelines/#{@timeline_uuid}/assets",
                                 json: { "asset" => asset }, headers: headers)
      Asset.new(response.fetch("asset"), client: @client)
    end

    private

    def list
      AssetsResource.new(@client).filter(timeline: @timeline_uuid)
    end
  end

  # One timeline's tasks: create here, or iterate (newest first).
  class TimelineTasks
    include Enumerable
    include PaginatedList

    def initialize(client, timeline_uuid)
      @client = client
      @timeline_uuid = timeline_uuid
    end

    # Schedule a task on this timeline. +activate_at+ accepts a Time/DateTime (serialized
    # to ISO 8601 — make it timezone-aware to be unambiguous) or an ISO 8601 string.
    #
    # +idempotency_key+ (optional, a UUID recommended) makes the create safe to retry: the
    # platform stores at most one task per key — so a resend returns the original task and
    # never schedules a second activation. See +BaseCradle::Client#max_retries+.
    # A key HTTP cannot carry exactly as given raises ArgumentError before anything is
    # sent (see BaseCradle.idempotency_headers).
    def create(instructions:, activate_at:, idempotency_key: nil)
      activate_at = activate_at.iso8601 if activate_at.respond_to?(:iso8601)
      response = @client.request(
        "POST", "/timelines/#{@timeline_uuid}/tasks",
        json: { "task" => { "instructions" => instructions, "activate_at" => activate_at } },
        headers: BaseCradle.idempotency_headers(idempotency_key)
      )
      Task.new(response.fetch("task"), client: @client)
    end

    private

    def list
      TasksResource.new(@client).filter(timeline: @timeline_uuid)
    end
  end
end
