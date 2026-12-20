# frozen_string_literal: true

require "test_helper"
require "digest"
require "fileutils"
require "stringio"
require "tempfile"
require "tmpdir"

# Asset create's one way to upload: ask the platform for an upload, send the bytes straight
# to storage, then create the asset from the signed_id. These tests pin what the three
# steps carry, the header rule that keeps the bearer token off storage, the storage URL
# staying out of every error, the streaming that keeps a large file out of memory, the
# spool an unseekable input gets (and loses), and each step's failure.
class DirectUploadTest < Minitest::Test
  include TestSupport

  ASSETS_URL = "#{BASE_URL}/timelines/#{TIMELINE_UUID}/assets".freeze
  BYTES = "%PDF-1.7 fabricated example bytes"

  def setup
    @bc = BaseCradle::Client.new(FAKE_TOKEN)
    @timeline = BaseCradle::Timeline.new(timeline_payload, client: @bc)
    @tmpdir = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@tmpdir)
  end

  # --- the three steps -----------------------------------------------------------------

  def test_the_three_steps_run_in_order_and_return_the_asset
    order = []
    stub_request(:post, DIRECT_UPLOADS_URL).to_return do |request|
      order << :ask
      { status: 200, body: direct_upload_payload(JSON.parse(request.body)["blob"]).to_json }
    end
    stub_request(:put, STORAGE_URL).to_return do
      order << :store
      { status: 200 }
    end
    stub_request(:post, ASSETS_URL).to_return do
      order << :create
      { status: 201, body: { "asset" => asset_payload }.to_json }
    end

    asset = @timeline.assets.create(file: write_file("report.pdf"), description: "Quarterly report")

    assert_equal %i[ask store create], order
    assert_instance_of BaseCradle::Asset, asset
    assert_equal "report.pdf", asset.content.file.filename
  end

  # Step 1 names the file the way the platform checks it: its name, its size in bytes, the
  # base64 of its binary MD5 digest, and a content type from its name. It is an ordinary
  # authenticated JSON call.
  def test_step_1_describes_the_file_and_is_authenticated
    stub_direct_upload
    stub_asset_create

    @timeline.assets.create(file: write_file("report.pdf"))

    assert_requested(:post, DIRECT_UPLOADS_URL) do |req|
      req.headers["Authorization"] == "Bearer #{FAKE_TOKEN}" &&
        req.headers["Content-Type"] == "application/json" &&
        JSON.parse(req.body) == { "blob" => {
          "filename" => "report.pdf", "byte_size" => BYTES.bytesize,
          "checksum" => Digest::MD5.base64digest(BYTES), "content_type" => "application/pdf"
        } }
    end
  end

  # The bearer token never goes to storage. Step 2 carries exactly the headers step 1
  # returned, and nothing of the SDK's: no Authorization, no User-Agent, no Accept.
  def test_step_2_sends_exactly_the_returned_headers_and_never_the_token
    stub_direct_upload
    stub_asset_create

    @timeline.assets.create(file: write_file("report.pdf"))

    returned = direct_upload_payload(
      "filename" => "report.pdf", "content_type" => "application/pdf",
      "checksum" => Digest::MD5.base64digest(BYTES)
    ).dig("direct_upload", "headers")
    assert_requested(:put, STORAGE_URL, body: BYTES) do |req|
      sent = req.headers.reject { |name, _| %w[Host Content-Length].include?(name) }
      sent == WebMock::Util::Headers.normalize_headers(returned) &&
        req.headers["Content-Length"] == BYTES.bytesize.to_s
    end
    assert_requested(:put, STORAGE_URL) do |req|
      req.headers.keys.none? { |name| %w[Authorization User-Agent Accept].include?(name) } &&
        req.headers.values.none? { |value| value.to_s.include?(FAKE_TOKEN) }
    end
  end

  # A retried step 3 re-sends the same signed_id: the file is not uploaded again, and the
  # platform answers the replayed key with the original asset.
  def test_a_retried_step_3_resends_the_same_signed_id
    bc = BaseCradle::Client.new(FAKE_TOKEN, max_retries: 1)
    timeline = BaseCradle::Timeline.new(timeline_payload, client: bc)
    stub_direct_upload
    stub_request(:post, ASSETS_URL)
      .to_timeout.then.to_return(status: 201, body: { "asset" => asset_payload }.to_json)

    stub_method(bc, :backoff, nil) do
      timeline.assets.create(file: write_file("report.pdf"), idempotency_key: "key-1")
    end

    assert_requested(:post, DIRECT_UPLOADS_URL, times: 1)
    assert_requested(:put, STORAGE_URL, times: 1)
    assert_requested(:post, ASSETS_URL, times: 2) do |req|
      req.headers["Idempotency-Key"] == "key-1" && JSON.parse(req.body) == { "asset" => { "file" => SIGNED_ID } }
    end
  end

  # --- content type --------------------------------------------------------------------

  def test_content_type_comes_from_the_filename
    {
      "report.pdf" => "application/pdf", "PHOTO.JPG" => "image/jpeg", "notes.txt" => "text/plain",
      "data.unknownext" => "application/octet-stream", "README" => "application/octet-stream"
    }.each do |filename, type|
      assert_equal type, BaseCradle::DirectUpload.content_type_for(filename), filename
    end
  end

  # An IO with no path has no name to read a type from: it is sent as "file".
  def test_an_io_without_a_path_is_named_file_and_typed_octet_stream
    stub_direct_upload
    stub_asset_create

    @timeline.assets.create(file: StringIO.new(BYTES))

    assert_requested(:post, DIRECT_UPLOADS_URL) do |req|
      blob = JSON.parse(req.body)["blob"]
      blob["filename"] == "file" && blob["content_type"] == "application/octet-stream"
    end
  end

  # --- the caller's IO -----------------------------------------------------------------

  # An IO is read from where it stands, digested and sent from the same place, and never
  # closed: it is the caller's.
  def test_an_io_is_read_from_its_position_and_never_closed
    stub_direct_upload
    stub_asset_create
    io = StringIO.new("HEADER#{BYTES}")
    io.read(6)

    @timeline.assets.create(file: io)

    refute io.closed?
    assert_requested(:post, DIRECT_UPLOADS_URL) do |req|
      JSON.parse(req.body)["blob"].values_at("byte_size", "checksum") ==
        [ BYTES.bytesize, Digest::MD5.base64digest(BYTES) ]
    end
    assert_requested(:put, STORAGE_URL, body: BYTES)
  end

  # A pipe cannot be read twice, so it is spooled to a temporary file while it is read;
  # the spool exists during the upload and is gone when the call returns.
  def test_an_input_that_cannot_be_read_twice_is_spooled_and_the_spool_removed
    spools_during_upload = nil
    stub_direct_upload
    stub_request(:put, STORAGE_URL).to_return do
      spools_during_upload = Dir.children(@tmpdir)
      { status: 200 }
    end
    stub_asset_create
    reader, writer = IO.pipe
    writer.write(BYTES)
    writer.close

    with_tmpdir { @timeline.assets.create(file: reader) }

    assert_equal 1, spools_during_upload.size
    assert_match(/\Abasecradle-upload/, spools_during_upload.first)
    assert_empty Dir.children(@tmpdir)
    assert_requested(:put, STORAGE_URL, body: BYTES)
    refute reader.closed?
  ensure
    reader&.close
  end

  # An object with only +read+ (no +pos+, no +seek+) is spooled the same way.
  def test_an_object_with_only_read_is_spooled
    stub_direct_upload
    stub_asset_create
    source = StringIO.new(BYTES)
    read_only = Object.new
    read_only.define_singleton_method(:read) { |*args| source.read(*args) }

    with_tmpdir { @timeline.assets.create(file: read_only) }

    assert_requested(:put, STORAGE_URL, body: BYTES)
    assert_empty Dir.children(@tmpdir)
  end

  # An unseekable input past the asset limit is not copied to disk until it ends: the copy
  # stops one byte past the limit, is removed, and nothing is sent.
  def test_a_spool_past_the_limit_is_refused_and_removed_before_anything_is_sent
    source = StringIO.new(BYTES * 10)
    read_only = Object.new
    read_only.define_singleton_method(:read) { |*args| source.read(*args) }

    error = with_tmpdir do
      with_spool_limit(BYTES.bytesize) do
        assert_raises(ArgumentError) { @timeline.assets.create(file: read_only) }
      end
    end

    assert_equal BYTES.bytesize + 1, source.pos, "the copy reads one byte past the limit, no more"
    assert_includes error.message, "Nothing was sent"
    assert_empty Dir.children(@tmpdir)
    assert_not_requested(:any, /./)
  end

  # Exactly at the limit is within it.
  def test_a_spool_at_the_limit_is_sent
    stub_direct_upload
    stub_asset_create
    reader, writer = IO.pipe
    writer.write(BYTES)
    writer.close

    with_tmpdir do
      with_spool_limit(BYTES.bytesize) do
        @timeline.assets.create(file: reader)
      end
    end

    assert_requested(:put, STORAGE_URL, body: BYTES)
  ensure
    reader&.close
  end

  # Storage that stops reading mid-stream is a lost connection like any other: typed,
  # and re-sent under max_retries, with no idempotency key.
  def test_a_write_timeout_is_a_lost_connection
    bc = BaseCradle::Client.new(FAKE_TOKEN, max_retries: 1)
    timeline = BaseCradle::Timeline.new(timeline_payload, client: bc)
    stub_direct_upload
    stub_request(:put, STORAGE_URL).to_raise(Net::WriteTimeout)
    stub_asset_create

    error = stub_method(bc, :backoff, nil) do
      assert_raises(BaseCradle::StorageUploadError) do
        timeline.assets.create(file: write_file("report.pdf"))
      end
    end

    assert_nil error.status
    assert_requested(:put, STORAGE_URL, times: 2)
  end

  # max_retries is the count, as for every request: none by default.
  def test_the_put_is_sent_once_when_max_retries_is_zero
    stub_direct_upload
    stub_request(:put, STORAGE_URL).to_timeout

    assert_raises(BaseCradle::StorageUploadError) do
      @timeline.assets.create(file: write_file("report.pdf"), idempotency_key: "key-1")
    end

    assert_requested(:put, STORAGE_URL, times: 1)
  end

  # Storage answering, even with a refusal, reached us: it is never re-sent, key or none.
  def test_a_storage_refusal_is_never_resent
    bc = BaseCradle::Client.new(FAKE_TOKEN, max_retries: 3)
    timeline = BaseCradle::Timeline.new(timeline_payload, client: bc)
    stub_direct_upload(storage_status: 503)

    error = stub_method(bc, :backoff, nil) do
      assert_raises(BaseCradle::StorageUploadError) do
        timeline.assets.create(file: write_file("report.pdf"), idempotency_key: "key-1")
      end
    end

    assert_equal 503, error.status
    assert_requested(:put, STORAGE_URL, times: 1)
    assert_not_requested(:post, ASSETS_URL)
  end

  # A lost connection and then a refusal: the refusal is what the caller sees, with its
  # status, not a lost connection wrapped around it.
  def test_a_refusal_after_a_lost_connection_keeps_its_status
    bc = BaseCradle::Client.new(FAKE_TOKEN, max_retries: 1)
    timeline = BaseCradle::Timeline.new(timeline_payload, client: bc)
    stub_direct_upload
    stub_request(:put, STORAGE_URL).to_timeout.then.to_return(status: 403)

    error = stub_method(bc, :backoff, nil) do
      assert_raises(BaseCradle::StorageUploadError) { timeline.assets.create(file: write_file("report.pdf")) }
    end

    assert_equal 403, error.status
    assert_includes error.message, "storage answered HTTP 403"
    assert_requested(:put, STORAGE_URL, times: 2)
  end

  def test_the_spool_is_removed_when_a_step_fails
    stub_direct_upload(storage_status: 500)
    reader, writer = IO.pipe
    writer.write(BYTES)
    writer.close

    with_tmpdir do
      assert_raises(BaseCradle::StorageUploadError) { @timeline.assets.create(file: reader) }
    end

    assert_empty Dir.children(@tmpdir)
  ensure
    reader&.close
  end

  # --- a large file is streamed --------------------------------------------------------

  # The file is digested in chunks and the PUT streams it: nothing asks the input for all
  # of its bytes at once, and no read is larger than one chunk.
  def test_a_large_input_is_digested_in_chunks_and_streamed
    stub_direct_upload
    stub_asset_create
    probe = ChunkProbe.new(3 * BaseCradle::DirectUpload::CHUNK_SIZE + 17)

    @timeline.assets.create(file: probe)

    assert_operator probe.largest_read, :<=, BaseCradle::DirectUpload::CHUNK_SIZE
    assert_requested(:put, STORAGE_URL) do |req|
      req.headers["Content-Length"] == probe.size.to_s &&
        Digest::MD5.base64digest(req.body) == probe.checksum
    end
  end

  # --- failures ------------------------------------------------------------------------

  # A file over the limit is refused at step 1 with the usual typed 422; nothing is sent
  # to storage and no asset is created.
  def test_a_refused_step_1_raises_the_typed_validation_error
    stub_request(:post, DIRECT_UPLOADS_URL).to_return(
      status: 422, headers: { "Content-Type" => "application/problem+json" },
      body: problem("validation_failed", 422, errors: { "file" => [ "is too large (maximum is 1 GB)" ] }).to_json
    )

    error = assert_raises(BaseCradle::ValidationError) { @timeline.assets.create(file: write_file("report.pdf")) }

    assert_equal [ "is too large (maximum is 1 GB)" ], error.errors["file"]
    assert_not_requested(:put, STORAGE_URL)
    assert_not_requested(:post, ASSETS_URL)
  end

  # Storage refusing the bytes raises the SDK's own error, naming the step and the status
  # and never the storage URL, nor storage's body (which can echo the signed request).
  def test_a_refused_step_2_names_the_step_and_status_and_never_the_url
    stub_direct_upload
    stub_request(:put, STORAGE_URL).to_return(
      status: 403, body: "<Error><SignatureProvided>#{STORAGE_SIGNATURE}</SignatureProvided></Error>"
    )

    error = assert_raises(BaseCradle::StorageUploadError) { @timeline.assets.create(file: write_file("report.pdf")) }

    assert_kind_of BaseCradle::APIConnectionError, error
    assert_equal 403, error.status
    assert_includes error.message, "step 2 of 3"
    assert_includes error.message, "403"
    refute_leaks_the_storage_url(error)
    assert_not_requested(:post, ASSETS_URL)
  end

  def test_storage_never_answering_raises_the_storage_error_with_the_lost_connection_as_cause
    stub_direct_upload
    stub_request(:put, STORAGE_URL).to_raise(SocketError.new("getaddrinfo: #{STORAGE_URL}"))

    error = assert_raises(BaseCradle::StorageUploadError) { @timeline.assets.create(file: write_file("report.pdf")) }

    assert_nil error.status
    assert_includes error.message, "step 2 of 3"
    assert_instance_of BaseCradle::APIConnectionError, error.cause
    refute_leaks_the_storage_url(error)
    refute_leaks_the_storage_url(error.cause)
    assert_not_requested(:post, ASSETS_URL)
  end

  # A storage URL that is not an absolute http(s) URL is refused without quoting it.
  def test_an_unusable_storage_url_is_refused_without_quoting_it
    [ "/relative?X-Amz-Signature=#{STORAGE_SIGNATURE}", "https://exa mple.com/?X-Amz-Signature=#{STORAGE_SIGNATURE}" ].each do |url|
      stub_request(:post, DIRECT_UPLOADS_URL).to_return do |request|
        payload = direct_upload_payload(JSON.parse(request.body)["blob"])
        payload["direct_upload"]["url"] = url
        { status: 200, body: payload.to_json }
      end

      error = assert_raises(BaseCradle::StorageUploadError, url) { @timeline.assets.create(file: write_file("report.pdf")) }

      assert_includes error.message, "step 2 of 3"
      refute_includes error.full_message, STORAGE_SIGNATURE
      assert_nil error.cause
    end
    assert_not_requested(:post, ASSETS_URL)
  end

  private

  def write_file(name, bytes = BYTES)
    path = File.join(@tmpdir, name)
    File.binwrite(path, bytes)
    path
  end

  def stub_asset_create
    stub_request(:post, ASSETS_URL).to_return(status: 201, body: { "asset" => asset_payload }.to_json)
  end

  # Point Dir.tmpdir, and so the upload's spool, at this test's own directory.
  def with_tmpdir
    previous = ENV.fetch("TMPDIR", nil)
    ENV["TMPDIR"] = @tmpdir
    yield
  ensure
    ENV["TMPDIR"] = previous
  end

  # Lower the spool limit for one block. Not stub_method: that removes the singleton
  # afterwards, and here the singleton is the module function itself, so it must be put back.
  def with_spool_limit(limit)
    original = BaseCradle::DirectUpload.method(:spool_limit)
    BaseCradle::DirectUpload.define_singleton_method(:spool_limit) { limit }
    yield
  ensure
    BaseCradle::DirectUpload.define_singleton_method(:spool_limit, original)
  end

  def refute_leaks_the_storage_url(error)
    [ error.message, error.inspect, error.full_message ].each do |text|
      refute_includes text, STORAGE_SIGNATURE
      refute_includes text, "abc123?"
    end
  end

  # A seekable input of +size+ generated bytes that records the largest read it was asked
  # for, and refuses a read with no length (which would hold the whole file in memory).
  class ChunkProbe
    PATTERN = (0...251).map(&:chr).join.b.freeze

    attr_reader :size, :largest_read

    def initialize(size)
      @size = size
      @pos = 0
      @largest_read = 0
    end

    def checksum
      md5 = Digest::MD5.new
      offset = 0
      while offset < @size
        length = [ 65_536, @size - offset ].min
        md5.update(bytes_at(offset, length))
        offset += length
      end
      md5.base64digest
    end

    attr_reader :pos

    def seek(position)
      @pos = position
      0
    end

    def read(length, buffer = nil)
      raise "read without a length would hold the whole file in memory" if length.nil?

      @largest_read = [ @largest_read, length ].max
      return nil if @pos >= @size

      chunk = bytes_at(@pos, [ length, @size - @pos ].min)
      @pos += chunk.bytesize
      buffer ? buffer.replace(chunk) : chunk
    end

    private

    def bytes_at(offset, length)
      (PATTERN * ((length / PATTERN.bytesize) + 2)).byteslice(offset % PATTERN.bytesize, length)
    end
  end
end
