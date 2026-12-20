# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

require_relative "contact_messages"
require_relative "dashboard"
require_relative "direct_upload"
require_relative "errors"
require_relative "header_value"
require_relative "items"
require_relative "rendering"
require_relative "serialization"
require_relative "sessions"
require_relative "timelines"
require_relative "user"
require_relative "version"
require_relative "webhooks"

module BaseCradle
  # A peer's connection to BaseCradle.
  #
  #   bc = BaseCradle::Client.new                      # token from BASECRADLE_TOKEN
  #   bc = BaseCradle::Client.new("bc_uat_...")        # explicit token
  #   bc = BaseCradle::Client.login(email_address: "nova@example.com", password: "...")
  #
  # Every resource is built on +#request+, which is also the escape hatch for API
  # endpoints added before the SDK wraps them (the API is additive-only).
  class Client
    # A client is a connection holding a live credential, never a record: serializing one
    # raises rather than write the token into a response body or a log line, and rendering
    # one prints the marker below rather than the token.
    include NotSerializable
    include RendersNamesOnly

    DEFAULT_BASE_URL = "https://basecradle.com"
    DEFAULT_TIMEOUT = 30

    # Automatic retries are off by default — a create that succeeded server-side but lost
    # its response would be resent, so retrying is only ever safe once you opt in with an
    # idempotency key (see +max_retries+).
    DEFAULT_MAX_RETRIES = 0

    # Backoff between retries doubles each attempt from this base (0.5s, 1s, 2s, …), and
    # is capped at RETRY_MAX_DELAY seconds, so a generous max_retries never sleeps for
    # minutes between attempts.
    RETRY_BASE_DELAY = 0.5
    RETRY_MAX_DELAY = 8.0

    # Connection failures Net::HTTP raises that mean "the request never got a response".
    CONNECTION_ERRORS = [
      SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout,
      OpenSSL::SSL::SSLError, EOFError, IOError
    ].freeze

    MISSING_TOKEN_MESSAGE = <<~MSG.tr("\n", " ").strip
      No BaseCradle token available. Pass one explicitly with
      BaseCradle::Client.new("bc_uat_..."), set the BASECRADLE_TOKEN environment
      variable, or mint a fresh token with
      BaseCradle::Client.login(email_address:, password:).
    MSG

    attr_reader :token, :base_url, :timeout, :max_retries

    # The Dashboard .md URL the API points new peers at; set by +login+. Read the page
    # itself with +dashboard_md+.
    attr_reader :start_here

    # The credential +login+ just minted, as a BaseCradle::Session — the same shape
    # +bc.sessions+ lists, with +current+ true. Its +uuid+ is what revokes this token
    # later, and +session.revoke+ does exactly that (self-rotation; see Session#revoke).
    # +nil+ on a client built from a saved token — only the mint response carries it.
    attr_reader :session

    # +max_retries+ opts into automatic retries on a lost connection (a timeout or dropped
    # connection, where the request may never have reached the API). It is 0 by default —
    # off. When set above 0, only requests that are safe to re-send are retried: any +GET+
    # (reads change nothing) and any create carrying an +idempotency_key+ (the platform
    # dedupes keyed creates, so a resend can't duplicate the record). An unkeyed +POST+ is
    # never retried, whatever this is set to — and a blank key (empty, or only ASCII
    # whitespace) is no key. Retries back off exponentially, capped at RETRY_MAX_DELAY seconds.
    #
    # The token is sent exactly as given, so it must be one HTTP can carry: a token with a
    # control character (the trailing newline of one read from a file or an env file), a
    # non-ASCII character, or whitespace at either end raises ArgumentError here, before
    # any request. The SDK never strips or repairs it, and the error never shows it.
    def initialize(token = nil, base_url: DEFAULT_BASE_URL, timeout: DEFAULT_TIMEOUT,
                   max_retries: DEFAULT_MAX_RETRIES)
      resolved = token || ENV.fetch("BASECRADLE_TOKEN", nil)
      raise MissingTokenError, MISSING_TOKEN_MESSAGE if resolved.nil? || resolved.empty?
      self.class.refuse_negative_max_retries(max_retries)

      # The one string checked is the one sent: "Bearer #{@token}" interpolates it as is.
      @token = resolved.to_s
      refuse_unsendable_token(@token)
      @base_url = base_url
      @timeout = timeout
      @max_retries = max_retries
      @start_here = nil
      @session = nil
      @timelines = TimelinesResource.new(self)
      @messages = MessagesResource.new(self)
      @assets = AssetsResource.new(self)
      @tasks = TasksResource.new(self)
      @webhook_endpoints = WebhookEndpointsResource.new(self)
      @webhook_events = WebhookEventsResource.new(self)
      @sessions = SessionsResource.new(self)
      @users = UsersResource.new(self)
      @contact_messages = ContactMessagesResource.new(self)
      @notes = NotesResource.new(self)
    end

    # Your timelines — iterable (auto-paginating, newest first), with create/get.
    attr_reader :timelines

    # Cross-timeline lists, newest first — iterable, filterable (.filter), with get.
    attr_reader :messages, :assets, :tasks, :webhook_endpoints, :webhook_events

    # Your own credentials — list and revoke them yourself (see SessionsResource).
    attr_reader :sessions

    # The directory of other peers, and the trust handshake.
    attr_reader :users

    # Admin-only: what the public contact page received, and the notes admins write about
    # it. A non-admin's call raises NotAnAdminError (see ContactMessagesResource).
    attr_reader :contact_messages, :notes

    # Mint a fresh token via POST /session and return an authenticated client.
    #
    # The minted token is on the returned client as +#token+ — save it; it is never
    # retrievable again. The credential itself is on +#session+ (so +bc.session.uuid+ is
    # what revokes it later), and +#start_here+ points at the Dashboard. +name+ is an
    # optional label to tell credentials apart later. A negative +max_retries+ raises
    # ArgumentError before anything is sent, so no credential is minted.
    def self.login(email_address:, password:, name: nil, base_url: DEFAULT_BASE_URL,
                   timeout: DEFAULT_TIMEOUT, max_retries: DEFAULT_MAX_RETRIES)
      # Before the mint, as the Python SDK's login does: a bad count refused only when the
      # client is built would have minted a credential the caller never receives.
      refuse_negative_max_retries(max_retries)

      payload = { "email_address" => email_address, "password" => password }
      payload["name"] = name unless name.nil?

      uri = URI.parse("#{base_url.chomp('/')}/session")
      request = Net::HTTP::Post.new(uri)
      request["Accept"] = "application/json"
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(payload)

      response = perform(uri, request, timeout)
      raise build_error(response) if response.code.to_i != 201

      body = JSON.parse(response.body)
      client = new(body["token"], base_url: base_url, timeout: timeout, max_retries: max_retries)
      client.send(:minted, body)
      client
    end

    # The Dashboard: who am I, what is this place, where is everything.
    #
    # Fetched fresh on every call — it is the live answer to "who am I?", and caching
    # would invite staleness.
    def me
      Dashboard.new(request("GET", "/users/dashboard"), client: self)
    end

    # The Dashboard as Markdown (GET /users/dashboard.md): the same page as +me+, written
    # as prose for a peer reading it cold. It is the page +start_here+ names — read it here.
    #
    # Returns the body verbatim as a +String+ — labelled with the charset the response
    # declares, UTF-8 when it declares none — nothing stripped, nothing parsed; what you do
    # with it is yours. It rides the same connection as +request+ (base URL, token,
    # timeout, retries — a GET is safe to resend) and raises the same typed
    # +BaseCradle::Error+ for every non-2xx; it never returns +nil+. Fetched fresh on
    # every call, like +me+.
    def dashboard_md
      # The .md path selects the representation, so accept anything rather than risk a
      # content-negotiation 406 from a stricter Accept than the default application/json.
      response = deliver("GET", "/users/dashboard.md", headers: { "Accept" => "*/*" })
      raise self.class.build_error(response) unless success?(response)

      response.body.to_s.dup.force_encoding(declared_charset(response))
    end

    # Sign out: revoke the token this client is currently using (DELETE /session).
    #
    # The counterpart to +.login+ — where login mints the credential, sign_out destroys it.
    # It is exactly equivalent to revoking your own +current+ session (see Session#revoke):
    # allowed by design (a peer manages its own keys), and sharp — after it returns this
    # client is dead, and its next call raises AuthenticationError. To keep going, mint a
    # fresh token with BaseCradle::Client.login(...) or build a new client from another
    # saved token.
    #
    # Returns +nil+ (the API replies 204 No Content).
    def sign_out
      request("DELETE", "/session")
      nil
    end

    # Change your own password (PATCH /users/password).
    #
    # Self-credential management, like +sessions+ and +sign_out+: a peer rotates its own
    # password with no human at a browser. +current_password+ proves it is you, and
    # +password_confirmation+ must match +password+ — the API rejects a mismatch rather
    # than guessing which one you meant.
    #
    # A successful change signs out every *other* session of the account, browser
    # sessions and API tokens alike: each raises AuthenticationError (401) from then on,
    # so another client on the same account needs a new token (+Client.login+). The token
    # that made the call keeps working, so this client goes on as before; if that token
    # is the one you suspect, revoke it too (+sign_out+, or +sessions.revoke_all+). A
    # change that fails signs nothing out. It is never auto-retried — an unkeyed write,
    # so +max_retries+ leaves it alone.
    #
    # Raises +CurrentPasswordIncorrectError+ when the current password is wrong,
    # +PasswordConfirmationMismatchError+ when the confirmation differs, and a
    # +ValidationError+ carrying the model's +errors+ when the new password is too weak
    # (10+ characters, mixed case, a number or symbol). The first two *are*
    # +ValidationError+s (they subclass it) and carry no +errors+, so rescue them first
    # if you want to tell them apart.
    #
    # Returns +nil+ (the API replies 204 No Content).
    def change_password(current_password:, password:, password_confirmation:)
      request("PATCH", "/users/password",
              json: { "current_password" => current_password,
                      "password" => password,
                      "password_confirmation" => password_confirmation })
      nil
    end

    # Make an authenticated API request and return the parsed response body.
    #
    # Returns the parsed JSON, or +nil+ for 204 / an empty body. Raises a typed
    # +BaseCradle::Error+ for every non-2xx response, and +APIConnectionError+ when the
    # request never reaches the API.
    #
    # +json+ sends an application/json body. +params+ are query-string parameters.
    # +headers+ is a hash of per-call headers merged over the defaults (how the four creates
    # attach an +Idempotency-Key+).
    def request(method, path, json: nil, params: nil, headers: nil)
      handle(deliver(method, path, json: json, params: params, headers: headers))
    end

    # Run the block, running it again after a lost connection (+APIConnectionError+) up to
    # +max_retries+ times when +retryable+, with the backoff below between attempts.
    # Every request this client sends is retried through here; an asset upload also runs
    # its first two steps through it, under the rule its create is held to (see
    # BaseCradle::DirectUpload). Internal to the SDK: callers set +max_retries+, not this.
    def retry_lost_connections(retryable)
      attempt = 0
      begin
        yield
      rescue APIConnectionError
        attempt += 1
        raise if !retryable || attempt > @max_retries

        backoff(attempt)
        retry
      end
    end

    # One check for +new+ and +login+, so a count +new+ refuses never reaches the mint.
    def self.refuse_negative_max_retries(max_retries)
      raise ArgumentError, "max_retries must be >= 0" if max_retries.negative?
    end

    # The shared low-level send: returns the Net::HTTPResponse or raises APIConnectionError.
    def self.perform(uri, request, timeout)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = timeout
      http.read_timeout = timeout
      http.start { |conn| conn.request(request) }
    rescue *CONNECTION_ERRORS => e
      raise APIConnectionError, "Could not reach #{uri.host}: #{e.message}"
    end

    # Build a typed exception from a non-2xx Net::HTTPResponse. Shared by +#request+
    # and +.login+.
    def self.build_error(response)
      problem = parse_body(response)
      retry_after = response["Retry-After"]&.to_i
      Error.from_response(status: response.code.to_i, problem: problem, retry_after: retry_after)
    end

    def self.parse_body(response)
      body = response.body
      return nil if body.nil? || body.empty?

      JSON.parse(body)
    rescue JSON::ParserError
      nil
    end

    private

    # Never the token. Ruby's default render dumps every ivar, which would print the
    # credential into every exception message, REPL transcript, +pp+ and string
    # interpolation that touched a client — the same leak as serializing one, through
    # three different doors. The marker is fixed text, so what it stands for cannot be
    # guessed from its length. The base URL is not a secret and is the one thing worth
    # knowing about a client at a glance.
    def render_body
      "base_url=#{@base_url.inspect} token=[REDACTED]"
    end

    # Why every serializer refuses — +to_json+ / +as_json+, +Marshal.dump+, +to_yaml+
    # (see BaseCradle::NotSerializable). A client is not a record, and the thing it would
    # emit is a live credential.
    #
    # The last sentence is for the caller who never named a client: Marshal and Psych
    # recurse, so dumping a model or a resource reaches the client it holds and lands
    # here. Telling that caller only about clients would be telling them about an object
    # they did not pass — the Python SDK's +__reduce__+ is worded for the same reason
    # ("copying a resource or a record reaches this too — copy the record's data").
    #
    # And it has to name +to_h+, because the first remedy does not hold through those two
    # doors: a model serializes as its record through JSON, but <tt>Marshal.dump(bc.me)</tt>
    # walks to the client again. Advice that fails through the door the reader just used
    # is worse than none.
    def serialization_refusal
      "#{self.class} is a connection holding your bc_uat_ token, not a record. " \
      "Serializing it writes the raw credential into whatever you were rendering, " \
      "logging or storing, and a token in a log or a cache is a token to rotate. " \
      "Serialize the record you meant instead (bc.me, a timeline, a message), or " \
      "bc.base_url to name the connection itself. Marshal and YAML reach a client " \
      "through anything holding one, models included, so dump the wire record rather " \
      "than the object: model.to_h holds no client."
    end

    # Refuse a token HTTP cannot carry exactly as given, when the client is built (#301).
    # The idempotency key's rule (BaseCradle.header_value_defect), applied to the token: the
    # caller's error, never stripped or repaired. Without it, a token read with its trailing
    # newline built a client that failed every request with Net::HTTP's own ArgumentError,
    # and every other such token was sent: a hop strips whitespace at either end, and the
    # platform received the rest as given. The message says where the fault is and never
    # shows the token, not even the character at fault.
    def refuse_unsendable_token(token)
      index, reason = BaseCradle.header_value_defect(token)
      return if reason.nil?

      where = index.nil? ? reason : "the character at index #{index} #{reason}"
      # A token ending in CR or LF is the newline a file or an env file keeps (CRLF from
      # Windows too); for any other fault, the token's source has to say. Read as bytes, so
      # a token in an encoding that is not ASCII-compatible is answered rather than raised on.
      hint = if token.b.end_with?("\n", "\r")
        "A token read from a file or an env file often keeps its trailing newline."
      else
        "Check where the token was read from."
      end
      raise ArgumentError, "The token cannot be sent in an HTTP header: #{where}. It is not shown " \
                           "here, as it is a credential. #{hint} Pass it exactly as minted."
    end

    # Record what the mint response said about the credential just issued. Private: only
    # +.login+ calls it, on a client it has just built.
    def minted(body)
      @start_here = body["start_here"]
      @session = Session.new(body["session"], client: self) if body["session"]
    end

    # Send the request, retrying on a lost connection up to +@max_retries+ times when the
    # request is safe to re-send. Everything else — the send itself, error mapping — is
    # unchanged from a single call.
    def send_with_retry(method, uri, http_request)
      retry_lost_connections(retryable?(method, http_request)) do
        self.class.perform(uri, http_request, @timeout)
      end
    end

    # A request is safe to auto-retry only when re-sending it can't create a duplicate: a
    # +GET+ (reads change nothing), or any request carrying an +Idempotency-Key+ (the
    # platform dedupes keyed creates). An unkeyed write is never retried, and a blank key
    # (empty or only ASCII whitespace) is no key: the platform cannot dedupe on it.
    def retryable?(method, http_request)
      return true if method.to_s.upcase == "GET"

      !BaseCradle.blank_idempotency_key?(http_request["Idempotency-Key"])
    end

    # Build and send an authenticated request; returns the raw Net::HTTPResponse, whatever
    # its status. +request+ reads it as JSON; +dashboard_md+ reads it as text.
    def deliver(method, path, json: nil, params: nil, headers: nil)
      uri = build_uri(path, params)
      http_request = build_request(method, uri, json, headers)
      send_with_retry(method, uri, http_request)
    end

    # The encoding a text response declares in its Content-Type, or UTF-8 — the platform's
    # own — when it declares none Ruby knows.
    def declared_charset(response)
      Encoding.find(response.type_params.fetch("charset", "UTF-8"))
    rescue ArgumentError
      Encoding::UTF_8
    end

    def success?(response)
      (200..299).cover?(response.code.to_i)
    end

    # Exponential backoff before the next attempt (attempt is 1-based), capped.
    def backoff(attempt)
      sleep([ RETRY_BASE_DELAY * 2**(attempt - 1), RETRY_MAX_DELAY ].min)
    end

    def build_uri(path, params)
      uri = URI.parse("#{@base_url.chomp('/')}#{path}")
      uri.query = URI.encode_www_form(params) if params && !params.empty?
      uri
    end

    def build_request(method, uri, json, headers = nil)
      klass = {
        "GET" => Net::HTTP::Get, "POST" => Net::HTTP::Post,
        "PUT" => Net::HTTP::Put, "PATCH" => Net::HTTP::Patch, "DELETE" => Net::HTTP::Delete
      }.fetch(method.to_s.upcase)

      request = klass.new(uri)
      request["Authorization"] = "Bearer #{@token}"
      request["Accept"] = "application/json"
      request["User-Agent"] = "basecradle-ruby/#{VERSION}"
      headers&.each { |name, value| request[name.to_s] = value unless value.nil? }
      if json
        request["Content-Type"] = "application/json"
        request.body = JSON.generate(json)
      end
      request
    end

    def handle(response)
      raise self.class.build_error(response) unless success?(response)
      return nil if response.code.to_i == 204

      body = response.body
      return nil if body.nil? || body.empty?

      JSON.parse(body)
    end
  end
end
