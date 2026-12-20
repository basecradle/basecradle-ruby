# frozen_string_literal: true

require "digest"
require "net/http"
require "pathname"
require "tempfile"
require "uri"

require_relative "errors"

module BaseCradle
  # The one way a file reaches BaseCradle: straight to storage, never inside a request to
  # the platform. Creating an asset (TimelineAssets#create) takes three steps, and this
  # module is the first two:
  #
  # 1. Ask the platform for an upload (+POST /rails/active_storage/direct_uploads+), naming
  #    the file's name, size, MD5 checksum and content type. The answer carries a
  #    +signed_id+, a storage URL, and the headers to send the bytes with.
  # 2. +PUT+ the bytes to that URL with exactly those headers: no +Authorization+, none of
  #    the SDK's own headers. The bearer token never goes to storage.
  # 3. Create the asset from the +signed_id+ (TimelineAssets#create).
  #
  # The storage URL is a credential: whoever holds it may write the blob until it expires.
  # It lives only in local variables here, never in an instance variable, an error message
  # or a render. Storage's error body is never shown either, since some stores echo the
  # signed request back in it.
  #
  # A file is never held in memory. The digest and the size are read in chunks, and the
  # +PUT+ streams from the file. An input that cannot be read twice (a pipe, a socket, an
  # object with only +read+) is spooled to a temporary file first, and that file is removed
  # before the call returns, whether it succeeds or raises.
  module DirectUpload
    PATH = "/rails/active_storage/direct_uploads"
    CHUNK_SIZE = 1024 * 1024
    DEFAULT_CONTENT_TYPE = "application/octet-stream"

    # The asset limit, 1 GB. The platform enforces it at step 1; the SDK uses it only to
    # stop copying an unseekable input to disk, which would otherwise run until the input
    # ends (or the disk fills) before the platform could refuse it.
    MAX_BYTES = 1024**3

    # The content type a filename's extension names. Ruby's standard library has no MIME
    # table, and the SDK takes no runtime dependency for one; an extension missing here is
    # sent as +application/octet-stream+.
    CONTENT_TYPES = {
      ".7z" => "application/x-7z-compressed",
      ".aac" => "audio/aac",
      ".avi" => "video/x-msvideo",
      ".bmp" => "image/bmp",
      ".css" => "text/css",
      ".csv" => "text/csv",
      ".doc" => "application/msword",
      ".docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
      ".epub" => "application/epub+zip",
      ".flac" => "audio/flac",
      ".gif" => "image/gif",
      ".gz" => "application/gzip",
      ".heic" => "image/heic",
      ".htm" => "text/html",
      ".html" => "text/html",
      ".ico" => "image/vnd.microsoft.icon",
      ".jpeg" => "image/jpeg",
      ".jpg" => "image/jpeg",
      ".js" => "text/javascript",
      ".json" => "application/json",
      ".m4a" => "audio/mp4",
      ".md" => "text/markdown",
      ".mov" => "video/quicktime",
      ".mp3" => "audio/mpeg",
      ".mp4" => "video/mp4",
      ".odp" => "application/vnd.oasis.opendocument.presentation",
      ".ods" => "application/vnd.oasis.opendocument.spreadsheet",
      ".odt" => "application/vnd.oasis.opendocument.text",
      ".oga" => "audio/ogg",
      ".ogg" => "audio/ogg",
      ".ogv" => "video/ogg",
      ".opus" => "audio/opus",
      ".pdf" => "application/pdf",
      ".png" => "image/png",
      ".ppt" => "application/vnd.ms-powerpoint",
      ".pptx" => "application/vnd.openxmlformats-officedocument.presentationml.presentation",
      ".rtf" => "application/rtf",
      ".svg" => "image/svg+xml",
      ".tar" => "application/x-tar",
      ".tif" => "image/tiff",
      ".tiff" => "image/tiff",
      ".tsv" => "text/tab-separated-values",
      ".txt" => "text/plain",
      ".wav" => "audio/wav",
      ".weba" => "audio/webm",
      ".webm" => "video/webm",
      ".webp" => "image/webp",
      ".xls" => "application/vnd.ms-excel",
      ".xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      ".xml" => "application/xml",
      ".yaml" => "application/yaml",
      ".yml" => "application/yaml",
      ".zip" => "application/zip"
    }.freeze

    # The headers Net::HTTP adds to every request on its own. Step 2 sends exactly the
    # headers the platform returned, so these are removed before they are set.
    NET_HTTP_DEFAULT_HEADERS = %w[accept accept-encoding user-agent].freeze

    module_function

    # Steps 1 and 2 for +file+ (a path, a Pathname, or a binary IO read from its current
    # position). Returns the +signed_id+ step 3 attaches.
    #
    # Step 1 is an unkeyed +POST+, so, like every other, it is never re-sent. Step 2 is
    # re-sent after a lost connection under the client's +max_retries+, with or without an
    # idempotency key on the create: a +PUT+ of the same bytes to the same URL is safe to
    # repeat. Step 3 follows the client's ordinary rule (TimelineAssets#create).
    def upload(client, file)
      with_source(file) do |filename, source|
        checksum, byte_size = digest(source)
        blob = client.request("POST", PATH, json: { "blob" => {
          "filename" => filename, "byte_size" => byte_size, "checksum" => checksum,
          "content_type" => content_type_for(filename)
        } })
        target = blob.fetch("direct_upload")
        send_to_storage(client, source, byte_size, target.fetch("url"), target.fetch("headers"))
        blob.fetch("signed_id")
      end
    end

    # The content type a filename's extension names, or +application/octet-stream+.
    def content_type_for(filename)
      CONTENT_TYPES.fetch(File.extname(filename.to_s).downcase, DEFAULT_CONTENT_TYPE)
    end

    # Yields the filename and a source: a callable that yields an IO positioned at the
    # start of the file's bytes, as many times as it is called.
    #
    # A path is opened afresh each time, and closed. A caller's IO is never closed (it is
    # the caller's); one that can seek is returned to where it stood, and one that cannot
    # is spooled to a temporary file, removed when the block ends. A spool that passes
    # the asset limit raises ArgumentError, and nothing is sent.
    def with_source(file)
      if file.is_a?(String) || file.is_a?(Pathname)
        path = file.to_s
        yield File.basename(path), ->(&use) { File.open(path, "rb", &use) }
      else
        name = file.respond_to?(:path) && file.path ? File.basename(file.path) : "file"
        start = seekable_position(file)
        if start
          yield name, lambda { |&use|
            file.seek(start)
            use.call(file)
          }
        else
          Tempfile.create("basecradle-upload") do |spool|
            spool.binmode
            limit = spool_limit
            if IO.copy_stream(file, spool, limit + 1) > limit
              raise ArgumentError, "file is over the #{limit}-byte asset limit. It cannot be read twice, " \
                                   "so it was being copied to a temporary file first; that copy stopped " \
                                   "at the limit and was removed. Nothing was sent."
            end
            yield name, lambda { |&use|
              spool.rewind
              use.call(spool)
            }
          end
        end
      end
    end

    # How far an unseekable input is spooled before it is refused: the asset limit.
    def spool_limit
      MAX_BYTES
    end

    # Where a caller's IO stands, when it can be returned there; +nil+ when it cannot (a
    # pipe answers +pos+ with ESPIPE; an object with only +read+ has no +pos+ at all).
    def seekable_position(io)
      return nil unless io.respond_to?(:pos) && io.respond_to?(:seek)

      position = io.pos
      io.seek(position)
      position
    rescue IOError, SystemCallError
      nil
    end

    # The base64 MD5 digest and the byte size of the source, read in chunks.
    def digest(source)
      md5 = Digest::MD5.new
      size = 0
      source.call do |io|
        buffer = +""
        while io.read(CHUNK_SIZE, buffer)
          md5.update(buffer)
          size += buffer.bytesize
        end
      end
      [ md5.base64digest, size ]
    end

    # Step 2, re-sent from the file's start after a lost connection, up to the client's
    # +max_retries+ times. An answer from storage, a refusal included, is never re-sent: it
    # reached us. A failure of any kind raises StorageUploadError, naming the step and the
    # status, and never the URL.
    def send_to_storage(client, source, byte_size, url, headers)
      uri = storage_uri(url)
      response = begin
        client.retry_lost_connections(true) do
          source.call { |io| put(uri, io, byte_size, headers, client.timeout) }
        end
      rescue APIConnectionError => e
        # Scoped to the sending alone: StorageUploadError is an APIConnectionError too, so a
        # rescue around the whole method would catch the refusal raised below.
        raise StorageUploadError, "Sending the file to storage (step 2 of 3) failed: #{e.message}"
      end
      return if (200..299).cover?(response.code.to_i)

      raise StorageUploadError.new(
        "Sending the file to storage (step 2 of 3) failed: storage answered HTTP #{response.code}.",
        status: response.code.to_i
      )
    end

    # The storage URL as a URI, or StorageUploadError when it is not an absolute http(s)
    # URL. URI's own error quotes the string it could not parse, so it is never the cause.
    def storage_uri(url)
      uri = begin
        URI.parse(url.to_s)
      rescue URI::InvalidURIError
        nil
      end
      return uri if uri.is_a?(URI::HTTP) && uri.host

      raise StorageUploadError, "Sending the file to storage (step 2 of 3) failed: the platform " \
                                "returned a storage URL that is not an absolute http(s) URL."
    end

    # One streamed PUT, carrying exactly +headers+. Net::HTTP's own retry of an idempotent
    # request is off: it would resend from a stream already read to its end.
    def put(uri, io, byte_size, headers, timeout)
      request = Net::HTTP::Put.new(uri)
      NET_HTTP_DEFAULT_HEADERS.each { |name| request.delete(name) }
      headers.each { |name, value| request[name] = value }
      request.content_length = byte_size
      request.body_stream = io

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = timeout
      http.read_timeout = timeout
      http.write_timeout = timeout
      http.max_retries = 0
      http.start { |conn| conn.request(request) }
    rescue *Client::CONNECTION_ERRORS => e
      # Named by its class alone, and not kept as the cause: the URL is a credential, and a
      # low-level error's message is not this SDK's to vouch for.
      raise APIConnectionError, "storage at #{uri.host} could not be reached (#{e.class})", cause: nil
    end
  end
end
