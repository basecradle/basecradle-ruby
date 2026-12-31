# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tempfile"

class ItemsTest < Minitest::Test
  include TestSupport

  def setup
    @bc = BaseCradle::Client.new(FAKE_TOKEN)
  end

  # --- models -----------------------------------------------------------------------------

  def test_message_model_reads_content_user_and_timeline_reference
    stub_request(:get, "#{BASE_URL}/messages")
      .to_return(status: 200, body: { "messages" => [ message_payload ], "next_cursor" => nil }.to_json)

    message = @bc.messages.first

    assert_instance_of BaseCradle::Message, message
    assert_equal "message", message.type
    assert_equal "Hello from a peer.", message.content.body
    assert_equal "john", message.user.handle
    assert_instance_of BaseCradle::Reference, message.timeline
    assert_equal TIMELINE_UUID, message.timeline.uuid
  end

  # Every record carries updated_at after created_at, so a consumer can tell a refreshed
  # record from a stale one without diffing it.
  def test_every_item_carries_created_at_and_updated_at
    stub_request(:get, "#{BASE_URL}/messages")
      .to_return(status: 200, body: { "messages" => [ message_payload ], "next_cursor" => nil }.to_json)
    stub_request(:get, "#{BASE_URL}/assets")
      .to_return(status: 200, body: { "assets" => [ asset_payload ], "next_cursor" => nil }.to_json)
    stub_request(:get, "#{BASE_URL}/tasks")
      .to_return(status: 200, body: { "tasks" => [ task_payload ], "next_cursor" => nil }.to_json)

    [ @bc.messages.first, @bc.assets.first, @bc.tasks.first ].each do |item|
      assert_equal "2026-01-02T00:00:00.000Z", item.created_at, item.type
      assert_equal "2026-01-02T00:00:00.000Z", item.updated_at, item.type
    end
  end

  def test_asset_model_reads_the_nested_file
    stub_request(:get, "#{BASE_URL}/assets")
      .to_return(status: 200, body: { "assets" => [ asset_payload ], "next_cursor" => nil }.to_json)

    file = @bc.assets.first.content.file

    assert_instance_of BaseCradle::AssetFile, file
    assert_equal "report.pdf", file.filename
    assert_match(%r{/report\.pdf\z}, file.url)
  end

  # --- cross-timeline list + get + filter -------------------------------------------------

  def test_get_fetches_one_item_by_uuid
    stub_request(:get, "#{BASE_URL}/tasks/t1")
      .to_return(status: 200, body: { "task" => task_payload }.to_json)

    assert_equal "pending", @bc.tasks.get("t1").content.status
  end

  def test_filter_by_timeline_adds_the_query_param_and_accepts_uuid_or_object
    stub_request(:get, "#{BASE_URL}/messages").with(query: { "timeline" => TIMELINE_UUID })
      .to_return(status: 200, body: { "messages" => [ message_payload ], "next_cursor" => nil }.to_json)

    @bc.messages.filter(timeline: TIMELINE_UUID).to_a
    timeline = BaseCradle::Timeline.new(timeline_payload)
    @bc.messages.filter(timeline: timeline).to_a

    assert_requested(:get, "#{BASE_URL}/messages", query: { "timeline" => TIMELINE_UUID }, times: 2)
  end

  def test_tasks_filter_composes_timeline_and_status
    stub_request(:get, "#{BASE_URL}/tasks")
      .with(query: { "timeline" => TIMELINE_UUID, "status" => "pending" })
      .to_return(status: 200, body: { "tasks" => [ task_payload ], "next_cursor" => nil }.to_json)

    @bc.tasks.filter(timeline: TIMELINE_UUID, status: "pending").to_a

    assert_requested(:get, "#{BASE_URL}/tasks",
                     query: { "timeline" => TIMELINE_UUID, "status" => "pending" })
  end

  def test_filter_returns_a_new_lazy_resource_without_mutating_the_original
    unfiltered = @bc.tasks
    filtered = unfiltered.filter(status: "pending")

    refute_same unfiltered, filtered
    assert_instance_of BaseCradle::TasksResource, filtered
  end

  # --- task verbs -------------------------------------------------------------------------

  TASK_UUID = "019e7750-66ee-7f8e-a8c5-2c2cf95e2c0b"

  def test_cancel_posts_to_the_task_and_updates_status_in_place
    task = fetch_task
    stub_request(:post, "#{BASE_URL}/tasks/#{TASK_UUID}/cancellation")
      .to_return(status: 200, body: { "task" => task_payload(status: "cancelled") }.to_json)

    assert_equal "pending", task.content.status
    assert_same task, task.cancel
    assert_equal "cancelled", task.content.status
    assert_requested(:post, "#{BASE_URL}/tasks/#{TASK_UUID}/cancellation")
  end

  def test_cancel_by_a_non_author_raises_not_task_author
    task = fetch_task
    stub_request(:post, "#{BASE_URL}/tasks/#{TASK_UUID}/cancellation").to_return(
      status: 403,
      headers: { "Content-Type" => "application/problem+json" },
      body: { "code" => "not_task_author", "status" => 403, "title" => "Forbidden",
              "detail" => "You did not author this task." }.to_json
    )

    error = assert_raises(BaseCradle::NotTaskAuthorError) { task.cancel }
    assert_equal "not_task_author", error.code
    assert_equal 403, error.status
  end

  def test_cancel_of_a_non_pending_task_raises_task_not_pending
    task = fetch_task
    stub_request(:post, "#{BASE_URL}/tasks/#{TASK_UUID}/cancellation").to_return(
      status: 409,
      headers: { "Content-Type" => "application/problem+json" },
      body: { "code" => "task_not_pending", "status" => 409, "title" => "Conflict",
              "detail" => "This task is no longer pending." }.to_json
    )

    error = assert_raises(BaseCradle::TaskNotPendingError) { task.cancel }
    assert_equal "task_not_pending", error.code
    assert_equal 409, error.status
  end

  # --- nested creators --------------------------------------------------------------------

  def test_timeline_messages_create_posts_the_body_and_returns_a_message
    timeline = fetch_timeline
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages")
      .to_return(status: 201, body: { "message" => message_payload(body: "hi") }.to_json)

    message = timeline.messages.create(body: "hi")

    assert_instance_of BaseCradle::Message, message
    assert_equal "hi", message.content.body
    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages") do |req|
      JSON.parse(req.body) == { "message" => { "body" => "hi" } }
    end
  end

  # Without handling, the request is byte-for-byte what it was before the keyword existed.
  def test_message_create_without_handling_sends_no_handling_key
    timeline = fetch_timeline
    stub_message_create(status: 201, body: { "message" => message_payload })

    timeline.messages.create(body: "hi")
    timeline.messages.create(body: "hi", handling: nil)

    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages", times: 2) do |req|
      req.body == '{"message":{"body":"hi"}}'
    end
  end

  # The platform alone judges handling, so the SDK passes on every value as given: an
  # instruction it has never heard of, an empty Hash, even a value of the wrong type.
  def test_message_create_sends_handling_as_given_beside_the_body
    timeline = fetch_timeline
    stub_message_create(status: 201, body: { "message" => message_payload })

    [ { "agent_auto_memory" => false }, { "not_yet_invented" => "x" }, {}, false, "off" ].each do |handling|
      WebMock.reset_executed_requests!
      message = timeline.messages.create(body: "hi", handling: handling)

      assert_instance_of BaseCradle::Message, message
      assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages") do |req|
        JSON.parse(req.body) == { "message" => { "body" => "hi", "handling" => handling } }
      end
    end
  end

  def test_message_create_with_handling_by_a_non_admin_raises_not_an_admin
    timeline = fetch_timeline
    stub_message_create(
      status: 403,
      body: { "code" => "not_an_admin", "status" => 403, "title" => "Forbidden",
              "detail" => "Only an admin may do this." }
    )

    error = assert_raises(BaseCradle::NotAnAdminError) do
      timeline.messages.create(body: "hi", handling: { "agent_auto_memory" => false })
    end
    assert_equal "not_an_admin", error.code
    assert_equal 403, error.status
  end

  def test_message_create_with_undocumented_handling_raises_validation_error
    timeline = fetch_timeline
    errors = { "handling" => [ "is invalid" ] }
    stub_message_create(
      status: 422,
      body: { "code" => "validation_failed", "status" => 422, "title" => "Unprocessable Entity",
              "errors" => errors }
    )

    error = assert_raises(BaseCradle::ValidationError) do
      timeline.messages.create(body: "hi", handling: "off")
    end
    assert_equal 422, error.status
    assert_equal errors, error.errors
  end

  def test_timeline_tasks_create_serializes_a_time_to_iso8601
    timeline = fetch_timeline
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/tasks")
      .to_return(status: 201, body: { "task" => task_payload }.to_json)

    timeline.tasks.create(instructions: "Review", activate_at: Time.utc(2026, 7, 1, 15))

    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/tasks") do |req|
      JSON.parse(req.body)["task"]["activate_at"] == "2026-07-01T15:00:00Z"
    end
  end

  def test_timeline_tasks_create_accepts_an_iso_string_unchanged
    timeline = fetch_timeline
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/tasks")
      .to_return(status: 201, body: { "task" => task_payload }.to_json)

    timeline.tasks.create(instructions: "Review", activate_at: "2026-07-01T15:00:00Z")

    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/tasks") do |req|
      JSON.parse(req.body)["task"]["activate_at"] == "2026-07-01T15:00:00Z"
    end
  end

  # Every form of file the call takes goes the one way: straight to storage, then the
  # asset is created from the signed_id as JSON. Nothing travels as multipart.
  def test_asset_upload_from_a_path_goes_straight_to_storage
    timeline = fetch_timeline
    stub_direct_upload
    stub_asset_create

    Tempfile.create([ "report", ".pdf" ]) do |file|
      file.write("%PDF fabricated")
      file.flush
      asset = timeline.assets.create(file: file.path, description: "Quarterly report")
      assert_instance_of BaseCradle::Asset, asset
    end

    assert_requested(:put, STORAGE_URL, body: "%PDF fabricated")
    assert_asset_created_from_the_signed_id(description: "Quarterly report")
  end

  def test_asset_upload_accepts_an_io
    timeline = fetch_timeline
    stub_direct_upload
    stub_asset_create

    asset = timeline.assets.create(file: StringIO.new("%PDF fabricated"))

    assert_instance_of BaseCradle::Asset, asset
    assert_requested(:put, STORAGE_URL, body: "%PDF fabricated")
    assert_asset_created_from_the_signed_id(description: nil)
  end

  def test_asset_upload_accepts_a_pathname
    timeline = fetch_timeline
    stub_direct_upload
    stub_asset_create

    Tempfile.create([ "report", ".pdf" ]) do |file|
      file.write("%PDF fabricated")
      file.flush
      asset = timeline.assets.create(file: Pathname(file.path), description: "Quarterly report")
      assert_instance_of BaseCradle::Asset, asset
    end

    assert_requested(:put, STORAGE_URL, body: "%PDF fabricated")
    assert_asset_created_from_the_signed_id(description: "Quarterly report")
  end

  def test_timeline_messages_iterate_filtered_by_that_timeline
    timeline = fetch_timeline
    stub_request(:get, "#{BASE_URL}/messages").with(query: { "timeline" => TIMELINE_UUID })
      .to_return(status: 200, body: { "messages" => [ message_payload ], "next_cursor" => nil }.to_json)

    assert_equal [ "Hello from a peer." ], timeline.messages.map { |m| m.content.body }
  end

  # --- idempotency keys on creates --------------------------------------------------------

  KEY = "019f5e48-87c6-7d1e-9a48-7a701e8bd5bb"

  def test_message_create_sends_the_idempotency_key_header_when_given
    timeline = fetch_timeline
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages")
      .to_return(status: 201, body: { "message" => message_payload }.to_json)

    timeline.messages.create(body: "hi", idempotency_key: KEY)

    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages") do |req|
      req.headers["Idempotency-Key"] == KEY
    end
  end

  def test_create_without_a_key_sends_no_idempotency_header
    timeline = fetch_timeline
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages")
      .to_return(status: 201, body: { "message" => message_payload }.to_json)

    timeline.messages.create(body: "hi")

    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages") do |req|
      !req.headers.key?("Idempotency-Key")
    end
  end

  # An empty key names no logical create for the platform to dedupe against, so it is no
  # key at all: no header goes on the wire (and the create is never auto-retried).
  def test_create_with_an_empty_key_sends_no_idempotency_header
    timeline = fetch_timeline
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages")
      .to_return(status: 201, body: { "message" => message_payload }.to_json)

    timeline.messages.create(body: "hi", idempotency_key: "")

    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages") do |req|
      !req.headers.key?("Idempotency-Key")
    end
  end

  # A whitespace-only key is blank, and the platform reads a blank header as no key (Rails'
  # +presence+), so it is no key here too: no header goes on the wire (#288).
  def test_create_with_a_whitespace_only_key_sends_no_idempotency_header
    timeline = fetch_timeline
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages")
      .to_return(status: 201, body: { "message" => message_payload }.to_json)

    [ " ", "\t", " \r\n " ].each { |key| timeline.messages.create(body: "hi", idempotency_key: key) }

    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages", times: 3) do |req|
      !req.headers.key?("Idempotency-Key")
    end
  end

  # The edges of "blank": only ASCII's six whitespace characters make a key blank. NUL is
  # not whitespace (Ruby's +strip+ would drop it), so a NUL key is not blank, and neither is
  # a key with surrounding whitespace or invalid bytes (it must not raise out of the check).
  def test_a_key_is_blank_only_when_it_is_nil_empty_or_ascii_whitespace
    [ nil, "", " ", "\t\n", " \r\n\v\f " ].each { |key| assert BaseCradle.blank_idempotency_key?(key), key.inspect }
    [ KEY, " k ", "\0", " \0 ", "\u00a0", " \xff".dup.force_encoding("UTF-8") ].each do |key|
      refute BaseCradle.blank_idempotency_key?(key), key.inspect
    end
  end

  # --- a key HTTP cannot carry is the caller's error (#295) ---------------------------------
  #
  # One meaning in every SDK: a key that is not blank must be sendable exactly as given —
  # printable ASCII, with spaces or tabs only between characters. Anything else raises
  # ArgumentError before any request is built. No POST is stubbed in these tests, so a
  # request that went out would fail them twice over: WebMock refuses it, and
  # +assert_nothing_posted+ checks.

  # Rule 2: a sendable key goes out exactly as given, inner spaces and tabs included.
  def test_a_sendable_key_is_sent_exactly_as_given
    timeline = fetch_timeline
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages")
      .to_return(status: 201, body: { "message" => message_payload }.to_json)
    keys = [ "!~", "order 42\tretry", "a  b", "019f5e48-87c6-7d1e-9a48-7a701e8bd5bb".b ]

    keys.each { |key| timeline.messages.create(body: "hi", idempotency_key: key) }

    keys.each do |key|
      assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages") do |req|
        req.headers["Idempotency-Key"] == key
      end
    end
  end

  # Rule 3, whitespace: a key with whitespace at either end — the trailing newline of a key
  # read from a file or an environment variable — is refused, never stripped. Net::HTTP
  # sent a padded key as given (a hop strips it, so the platform stored a different key)
  # and raised its own unlabelled ArgumentError on a CR or LF.
  def test_a_key_with_whitespace_at_either_end_raises_and_sends_nothing
    timeline = fetch_timeline

    [ " key-1 ", "key-1 ", "\tkey-1", "key-1\n", "key-1\r\n", "\vkey-1" ].each do |key|
      error = assert_raises(ArgumentError, key.inspect) do
        timeline.messages.create(body: "hi", idempotency_key: key)
      end
      assert_match(/\Aidempotency_key cannot be sent as an HTTP header: /, error.message)
      assert_match(/Nothing was sent\.\z/, error.message)
    end

    # A space or tab at either end is the whitespace case proper (a line break or vertical
    # tab is a control character, above), so it names the edge rather than a character.
    [ " key-1", "key-1 ", "\tkey-1", "key-1\t" ].each do |key|
      error = assert_raises(ArgumentError) { timeline.messages.create(body: "hi", idempotency_key: key) }
      assert_includes error.message, ": it begins or ends with whitespace, which a header value cannot.", key.inspect
    end
    assert_nothing_posted
  end

  # Rule 3, control characters: NUL is not blank (it used to be, via +strip+, and the
  # create went out unkeyed), and every other control character is refused too, though
  # Net::HTTP sent them unchanged.
  def test_a_key_with_a_control_character_raises_and_sends_nothing
    timeline = fetch_timeline
    keys = [ "\0", "\0\0", "a\0b", "a\x01b", "a\x1fb", "a\x7fb", "a\rb", "a\nb", "a\vb", "a\fb" ]

    keys.each do |key|
      error = assert_raises(ArgumentError, key.inspect) do
        timeline.messages.create(body: "hi", idempotency_key: key)
      end
      assert_includes error.message, "is a control character", key.inspect
    end
    assert_nothing_posted
  end

  # Rule 3, non-ASCII: Net::HTTP sent the raw bytes. A non-ASCII character and an invalid
  # byte are both refused, and the message says where.
  def test_a_non_ascii_key_raises_and_sends_nothing
    timeline = fetch_timeline

    error = assert_raises(ArgumentError) { timeline.messages.create(body: "hi", idempotency_key: "clé-1") }
    assert_equal 'idempotency_key cannot be sent as an HTTP header: "é" at index 2 is not ASCII. ' \
                 "A key must be printable ASCII, with spaces or tabs only between characters. " \
                 "Nothing was sent.", error.message

    [ "a\xffb".dup.force_encoding("UTF-8"), "a\xffb".b ].each do |key|
      error = assert_raises(ArgumentError) { timeline.messages.create(body: "hi", idempotency_key: key) }
      assert_includes error.message, "at index 1 is not ASCII"
    end

    error = assert_raises(ArgumentError) do
      timeline.messages.create(body: "hi", idempotency_key: "key-1".encode("UTF-16LE"))
    end
    assert_includes error.message, "its encoding, UTF-16LE, is not ASCII-compatible"
    assert_nothing_posted
  end

  # The check lives in the one header builder, so every create refuses the same keys. An
  # asset upload checks the key before it opens the file: a missing path cannot hide the
  # key's error, and a bad key opens nothing.
  def test_every_create_refuses_a_key_http_cannot_carry
    timeline = fetch_timeline
    creates = {
      "messages" => ->(key) { timeline.messages.create(body: "hi", idempotency_key: key) },
      "assets" => ->(key) { timeline.assets.create(file: "/nonexistent/report.pdf", idempotency_key: key) },
      "tasks" => lambda { |key|
        timeline.tasks.create(instructions: "Review", activate_at: "2026-07-01T15:00:00Z", idempotency_key: key)
      },
      "webhook_endpoints" => ->(key) { timeline.webhook_endpoints.create(description: "CI", idempotency_key: key) }
    }

    creates.each do |name, create|
      [ " key-1 ", "\0", "clé-1" ].each do |key|
        assert_raises(ArgumentError, "#{name} #{key.inspect}") { create.call(key) }
      end
    end
    assert_nothing_posted
  end

  # The key rides step 3 only: the asset create is what the platform dedupes. Steps 1 and
  # 2 never carry it.
  def test_asset_create_sends_the_idempotency_key_header_on_step_3_only
    timeline = fetch_timeline
    stub_direct_upload
    stub_asset_create

    timeline.assets.create(file: StringIO.new("%PDF fabricated"), idempotency_key: KEY)

    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/assets") do |req|
      req.headers["Idempotency-Key"] == KEY
    end
    assert_requested(:post, DIRECT_UPLOADS_URL) { |req| !req.headers.key?("Idempotency-Key") }
    assert_requested(:put, STORAGE_URL) { |req| !req.headers.key?("Idempotency-Key") }
  end

  def test_task_create_sends_the_idempotency_key_header
    timeline = fetch_timeline
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/tasks")
      .to_return(status: 201, body: { "task" => task_payload }.to_json)

    timeline.tasks.create(instructions: "Review", activate_at: "2026-07-01T15:00:00Z",
                          idempotency_key: KEY)

    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/tasks") do |req|
      req.headers["Idempotency-Key"] == KEY
    end
  end

  def test_replaying_a_key_returns_the_same_record
    timeline = fetch_timeline
    # The platform dedupes by key: the caller sees the original record on every replay.
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages")
      .to_return(status: 201, body: { "message" => message_payload }.to_json)

    first = timeline.messages.create(body: "once", idempotency_key: KEY)
    second = timeline.messages.create(body: "once", idempotency_key: KEY)

    assert_equal first.content.uuid, second.content.uuid
  end

  # A keyed upload survives a lost connection at steps 2 and 3. The PUT sends the same
  # bytes to the same URL again, the whole file and not the tail the first attempt left
  # unread, and step 3 is deduped by the key. Step 1 carries no key, so it is not re-sent.
  def test_keyed_asset_upload_retries_the_put_and_the_create
    bc = BaseCradle::Client.new(FAKE_TOKEN, max_retries: 1)
    timeline = fetch_timeline(bc)
    stub_direct_upload
    stub_request(:put, STORAGE_URL).to_timeout.then.to_return(status: 200)
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/assets")
      .to_timeout.then.to_return(status: 201, body: { "asset" => asset_payload }.to_json)

    io = StringIO.new("%PDF fabricated")
    asset = stub_method(bc, :backoff, nil) do
      timeline.assets.create(file: io, idempotency_key: KEY)
    end

    assert_instance_of BaseCradle::Asset, asset
    assert_requested(:post, DIRECT_UPLOADS_URL, times: 1)
    assert_requested(:put, STORAGE_URL, times: 2, body: "%PDF fabricated")
    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/assets", times: 2)
  end

  # Asking for an upload is an unkeyed POST, so a lost connection there is never re-sent,
  # whatever max_retries says and whether or not the create carries a key.
  def test_asking_for_an_upload_is_never_retried
    [ nil, KEY ].each do |key|
      WebMock.reset!
      bc = BaseCradle::Client.new(FAKE_TOKEN, max_retries: 3)
      timeline = fetch_timeline(bc)
      stub_request(:post, DIRECT_UPLOADS_URL).to_timeout

      error = stub_method(bc, :backoff, nil) do
        assert_raises(BaseCradle::APIConnectionError, key.inspect) do
          timeline.assets.create(file: StringIO.new("%PDF fabricated"), idempotency_key: key)
        end
      end

      refute_kind_of BaseCradle::StorageUploadError, error, key.inspect
      assert_requested(:post, DIRECT_UPLOADS_URL, times: 1)
      assert_not_requested(:put, STORAGE_URL)
    end
  end

  # An unkeyed upload re-sends the PUT after a lost connection, since the same bytes to the
  # same URL are safe to send twice, and never re-sends the create, which nothing could
  # dedupe.
  def test_unkeyed_asset_upload_retries_the_put_but_never_the_create
    bc = BaseCradle::Client.new(FAKE_TOKEN, max_retries: 3)
    timeline = fetch_timeline(bc)
    stub_direct_upload
    stub_request(:put, STORAGE_URL).to_timeout.then.to_return(status: 200)
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/assets").to_timeout

    stub_method(bc, :backoff, nil) do
      assert_raises(BaseCradle::APIConnectionError) do
        timeline.assets.create(file: StringIO.new("%PDF fabricated"))
      end
    end

    assert_requested(:post, DIRECT_UPLOADS_URL, times: 1)
    assert_requested(:put, STORAGE_URL, times: 2, body: "%PDF fabricated")
    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/assets", times: 1)
  end

  private

  def assert_nothing_posted
    assert_not_requested(:post, /#{Regexp.escape(BASE_URL)}/)
  end

  def fetch_task
    stub_request(:get, "#{BASE_URL}/tasks/#{TASK_UUID}")
      .to_return(status: 200, body: { "task" => task_payload }.to_json)
    @bc.tasks.get(TASK_UUID)
  end

  def stub_message_create(status:, body:)
    type = status < 400 ? "application/json" : "application/problem+json"
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/messages")
      .to_return(status: status, headers: { "Content-Type" => type }, body: body.to_json)
  end

  def stub_asset_create
    stub_request(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/assets")
      .to_return(status: 201, body: { "asset" => asset_payload }.to_json)
  end

  # Step 3 is JSON naming the signed_id, with the description only when one was given.
  def assert_asset_created_from_the_signed_id(description:)
    expected = { "file" => SIGNED_ID }
    expected["description"] = description unless description.nil?
    assert_requested(:post, "#{BASE_URL}/timelines/#{TIMELINE_UUID}/assets") do |req|
      req.headers["Content-Type"] == "application/json" &&
        JSON.parse(req.body) == { "asset" => expected }
    end
  end

  def fetch_timeline(client = @bc)
    stub_request(:get, "#{BASE_URL}/timelines/#{TIMELINE_UUID}")
      .to_return(status: 200, body: { "timeline" => timeline_payload, "items" => [] }.to_json)
    client.timelines.get(TIMELINE_UUID)
  end
end
