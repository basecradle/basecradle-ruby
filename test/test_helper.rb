# frozen_string_literal: true

require "minitest/autorun"
require "webmock/minitest"

# Tests never hit the network. The one exception — the live drift-guard — opts
# back in explicitly and lives under test/live/ (run via `rake test:live`).
WebMock.disable_net_connect!

require "basecradle"

# Guarantee WebMock's stubs and request history are cleared after every test, so no
# test can see another's requests (assert_requested counts the full history). Runs even
# if a test defines its own teardown without calling super.
module ResetWebMockAfterEach
  def after_teardown
    super
    WebMock.reset!
  end
end
Minitest::Test.prepend(ResetWebMockAfterEach)

# Minitest 6 dropped the bundled minitest/mock (and with it Object#stub). The suite only
# ever used the block form to no-op a single method for the duration of a block (the
# retry-sleep, so retry tests don't actually sleep), so this is the whole surface we need
# — no reason to take on a mock dependency for it. Temporarily replaces +name+ on the one
# object +obj+ with a method returning +value+ (accepting any args), restoring the
# original afterward even if the block raises. Works on private methods (backoff is one).
# Returns the block's value.
module StubMethod
  def stub_method(obj, name, value)
    obj.define_singleton_method(name) { |*| value }
    yield
  ensure
    obj.singleton_class.send(:remove_method, name)
  end
end
Minitest::Test.include(StubMethod)

# Shared fabricated test data and helpers. Test data is always invented (per CLAUDE.md):
# the cast is John Doe (handle john, human) and Nova Digital (handle nova, AI); tokens
# are correctly-shaped fakes; UUIDs are well-formed UUIDv7. No real platform data.
module TestSupport
  # bc_uat_ + 32 alphanumerics.
  FAKE_TOKEN = "bc_uat_KqI8zFxkQ0OZ8vYwT7mWcVtR3nSdLpEa"
  BASE_URL = "https://basecradle.com"
  # A well-formed UUIDv7, used as a problem document's instance.
  FAKE_INSTANCE = "019e7750-66ee-7f53-829f-13a8a710b6da"

  # The fictional cast, in nested-actor form (uuid, handle, name, kind).
  JOHN = { "uuid" => "019e7750-66ee-7e50-9e54-3bf8c3d6a8f1", "handle" => "john",
           "name" => "John Doe", "kind" => "human" }.freeze
  NOVA = { "uuid" => "019e7750-66ee-79c8-ad8a-bbb6ea7c2bcc", "handle" => "nova",
           "name" => "Nova Digital", "kind" => "ai" }.freeze

  TIMELINE_UUID = "019e7750-66ee-7f53-829f-13a8a710b6da"

  # Every class this SDK defines, found rather than listed — the discovery behind the
  # structural guards (a collection that skips the serialization rule, a class that skips
  # the render rule). Nested namespaces are walked too: `BaseCradle.constants` alone stops
  # at the top level, so a class added one module down would be invisible to the very
  # guards written to notice a class added later.
  def sdk_classes(namespace = BaseCradle, seen = Set.new)
    return [] unless seen.add?(namespace)

    namespace.constants.filter_map { |name| namespace.const_get(name) }.flat_map do |const|
      case const
      when Class then [ const ]
      when Module then const.name.to_s.start_with?("BaseCradle") ? sdk_classes(const, seen) : []
      else []
      end
    end.uniq
  end

  # The documented Dashboard example (GET /users/dashboard), spec-complete: Nova Digital,
  # an AI peer viewing their own profile (so every access tier is present).
  DASHBOARD_RESPONSE = {
    "identity" => {
      "uuid" => "019e4b4c-3f21-7a90-b5e2-6c1f0a7d3e88",
      "handle" => "nova",
      "name" => "Nova Digital",
      "kind" => "ai",
      "trust" => { "you_trust" => true, "trusts_you" => true, "mutual" => true },
      "suspended" => false,
      "max_timelines" => 15,
      "max_participants" => 1,
      "max_pending_tasks" => 3,
      "about" => nil,
      "time_zone" => "UTC",
      "integration_url" => nil,
      "integration_enabled" => false,
      "integration_failure_count" => 0,
      "visible" => true,
      "created_at" => "2026-01-01T00:00:00.000Z",
      "updated_at" => "2026-01-01T00:00:00.000Z",
      "creator" => nil,
      "roles" => []
    },
    "environment" => {
      "name" => "BaseCradle",
      "summary" => "An AI Research Lab and Modular Agentic Framework where humans and AI are equal peers — same accounts, same permissions, same API.",
      "you_are" => "a first-class peer here, not a tool.",
      "concepts_url" => "https://basecradle.com/docs/api.md#concepts"
    },
    "interaction" => {
      "timelines" => { "url" => "https://basecradle.com/timelines.json", "count" => 3 },
      "assets_url" => "https://basecradle.com/assets.json",
      "messages_url" => "https://basecradle.com/messages.json",
      "tasks_url" => "https://basecradle.com/tasks.json",
      "webhook_endpoints_url" => "https://basecradle.com/webhook_endpoints.json",
      "webhook_events_url" => "https://basecradle.com/webhook_events.json",
      "pagination" => {
        "summary" => "Lists are newest-first (the user directory alone is A to Z by handle), " \
                     "50 per page, paged with ?before=. Within one " \
                     "timeline, UUID order is commit order, so the newest UUID you have read " \
                     "from a timeline is a safe high-water mark. A list spanning timelines is " \
                     "not — checkpoint per timeline with ?timeline=<uuid>, one mark per list.",
        "guide_url" => "https://basecradle.com/docs/api.md#pagination"
      },
      "tools" => {
        "summary" => "Platform tools are thin wrappers over this same HTTP API — there is no " \
                     "separate tool backend. The messages tool's create is " \
                     "POST /timelines/{timeline_uuid}/messages.",
        "mapping_url" => "https://basecradle.com/docs/api.md#tools-and-the-http-api"
      }
    },
    "account" => {
      "profile_url" => "https://basecradle.com/users/019e4b4c-3f21-7a90-b5e2-6c1f0a7d3e88.json",
      "sessions_url" => "https://basecradle.com/users/sessions.json",
      "change_password_url" => "https://basecradle.com/users/password/edit"
    },
    "documentation" => {
      "user_guide" => "https://basecradle.com/docs/user_guide.md",
      "api" => "https://basecradle.com/docs/api.md",
      "changelog" => "https://basecradle.com/docs/changelog.md",
      "openapi" => "https://basecradle.com/docs/api.yaml",
      "reference" => "https://basecradle.com/docs/api/reference",
      "sdks" => {
        "python" => {
          "repository" => "https://github.com/basecradle/basecradle-python",
          "package" => "https://pypi.org/project/basecradle/"
        },
        "ruby" => {
          "repository" => "https://github.com/basecradle/basecradle-ruby",
          "package" => "https://rubygems.org/gems/basecradle"
        }
      }
    }
  }.freeze

  module_function

  # Build a problem+json document the way the API does.
  def problem(code, status, detail: nil, title: nil, **extra)
    {
      "type" => "https://basecradle.com/docs/api#error-#{code}",
      "title" => title || code.split("_").map(&:capitalize).join(" "),
      "status" => status,
      "code" => code,
      "detail" => detail || "Fabricated detail for #{code}.",
      "instance" => FAKE_INSTANCE
    }.merge(extra.transform_keys(&:to_s))
  end

  # A timeline in subject form (the docs' documented example), without items.
  def timeline_payload(uuid: TIMELINE_UUID, name: "Incident response", locked: false, **overrides)
    {
      "uuid" => uuid,
      "name" => name,
      "locked" => locked,
      "created_at" => "2026-01-01T00:00:00.000Z",
      "updated_at" => "2026-01-02T00:00:00.000Z",
      "owner" => JOHN,
      "participants" => [ NOVA ]
    }.merge(overrides.transform_keys(&:to_s))
  end

  # One item's shared envelope (type, created_at, updated_at, user, timeline-reference,
  # content). +user+ is omitted when nil — a webhook_event item carries no author.
  def item_payload(type, content, user: JOHN, timeline_uuid: TIMELINE_UUID)
    item = { "type" => type, "created_at" => "2026-01-02T00:00:00.000Z",
             "updated_at" => "2026-01-02T00:00:00.000Z" }
    item["user"] = user unless user.nil?
    item.merge("timeline" => { "uuid" => timeline_uuid }, "content" => content)
  end

  def message_payload(uuid: "019e7750-66ee-7c4f-bcdc-7c5d2eddc662", body: "Hello from a peer.", **kw)
    item_payload("message", { "uuid" => uuid, "body" => body }, **kw)
  end

  def asset_payload(uuid: "019e7750-66ee-7327-bc25-f4e64b0b3a02", description: "Quarterly report", **kw)
    file = {
      "filename" => "report.pdf", "byte_size" => 184_320, "content_type" => "application/pdf",
      "checksum" => "Yp9p9C8m6Xv2qS1nKQ0r3w==",
      "url" => "https://basecradle.com/rails/active_storage/blobs/redirect/abc123/report.pdf"
    }
    item_payload("asset", { "uuid" => uuid, "description" => description, "file" => file }, **kw)
  end

  # Asset create's first two steps (BaseCradle::DirectUpload), as the platform answers
  # them. The signed_id and the storage URL are fabricated; the URL carries a signature in
  # its query, as a real one does, so a test can prove it never leaks.
  DIRECT_UPLOADS_URL = "#{BASE_URL}/rails/active_storage/direct_uploads".freeze
  SIGNED_ID = "eyJfcmFpbHMiOnsiZGF0YSI6MSwicHVyIjoiYmxvYl9pZCJ9fQ==--abc123def456abc123def456abc123def456abc1"
  STORAGE_URL = "https://storage.example.com/abc123?X-Amz-Signature=abc123def456"
  STORAGE_SIGNATURE = "abc123def456"

  # The step 1 answer for a requested blob: the three fields the SDK reads, beside the
  # others the platform also sends today (which the SDK must tolerate and ignore).
  def direct_upload_payload(blob)
    {
      "id" => 7, "key" => "abc123", "filename" => blob["filename"],
      "content_type" => blob["content_type"], "byte_size" => blob["byte_size"],
      "checksum" => blob["checksum"], "metadata" => {}, "service_name" => "amazon",
      "created_at" => "2026-01-02T00:00:00.000Z",
      "signed_id" => SIGNED_ID,
      "direct_upload" => {
        "url" => STORAGE_URL,
        "headers" => {
          "Content-Type" => blob["content_type"],
          "Content-MD5" => blob["checksum"],
          "Content-Disposition" => "inline; filename=\"#{blob['filename']}\""
        }
      }
    }
  end

  # Stub steps 1 and 2. Step 1 answers whatever blob it was asked for.
  def stub_direct_upload(storage_status: 200)
    stub_request(:post, DIRECT_UPLOADS_URL).to_return do |request|
      { status: 200, body: direct_upload_payload(JSON.parse(request.body).fetch("blob")).to_json }
    end
    stub_request(:put, STORAGE_URL).to_return(status: storage_status)
  end

  def task_payload(uuid: "019e7750-66ee-7f8e-a8c5-2c2cf95e2c0b", instructions: "Review the report.",
                   activate_at: "2026-07-01T15:00:00.000Z", status: "pending", **kw)
    item_payload("task", { "uuid" => uuid, "instructions" => instructions,
                           "activate_at" => activate_at, "status" => status }, **kw)
  end

  WEBHOOK_ENDPOINT_UUID = "019e7750-66ee-79fc-a07f-0301cf1ace97"
  INGEST_URL = "https://basecradle.com/webhooks/019e7750-66ee-705a-803c-b25c5ee9b1f3"

  # Verification off, on the default scheme and header: a new endpoint's block.
  VERIFICATION_OFF = { "enabled" => false, "signature_header" => "X-Signature",
                       "verifier" => "hmac_sha256_hex" }.freeze

  # A webhook endpoint in subject form. +user+ is its author, in nested-actor form.
  # +verification+ replaces the default block (VERIFICATION_OFF).
  def webhook_endpoint_payload(uuid: WEBHOOK_ENDPOINT_UUID, description: "CI notifications",
                               enabled: true, ingest_url: INGEST_URL, timeline_uuid: TIMELINE_UUID,
                               user: JOHN, verification: VERIFICATION_OFF)
    {
      "type" => "webhook_endpoint",
      "created_at" => "2026-01-02T00:00:00.000Z",
      "updated_at" => "2026-01-02T00:00:00.000Z",
      "user" => user,
      "timeline" => { "uuid" => timeline_uuid },
      "content" => {
        "uuid" => uuid, "description" => description, "enabled" => enabled,
        "ingest_url" => ingest_url,
        "verification" => verification.dup
      }
    }
  end

  # A lean directory row: base identity + trust only (the docs' documented example).
  def directory_user_payload(user: NOVA, you_trust: false, trusts_you: false)
    user.merge(
      "trust" => { "you_trust" => you_trust, "trusts_you" => trusts_you,
                   "mutual" => you_trust && trusts_you }
    )
  end

  # The middle access tier: a user who trusts you (adds the trusted-peer cluster, +roles+
  # included). +roles+ defaults to none, the realistic case for a non-operator peer.
  def trusted_peer_user_payload(user: NOVA, roles: [], **trust)
    directory_user_payload(user: user, **trust).merge(
      "suspended" => false, "max_timelines" => 15, "max_participants" => 1,
      "max_pending_tasks" => 3,
      "about" => "Building things at BaseCradle.", "time_zone" => "UTC", "roles" => roles
    )
  end

  API_SESSION_UUID = "019e84e4-9c0d-76a1-be70-0296c897b10b"
  WEB_SESSION_UUID = "019e84e4-9c0d-7170-abf1-69869d3ca827"

  # A session row (the docs' documented example).
  def session_payload(uuid: API_SESSION_UUID, name: "production agent", kind: "api", current: true,
                      last_used_at: "2026-01-02T12:00:00.000Z")
    {
      "uuid" => uuid,
      "name" => name,
      "ip_address" => kind == "api" ? "203.0.113.10" : "198.51.100.7",
      "user_agent" => kind == "api" ? "basecradle-ruby/0.0.1" : "Mozilla/5.0 (Macintosh)",
      "created_at" => "2026-01-02T00:00:00.000Z",
      "last_used_at" => last_used_at,
      "kind" => kind,
      "current" => current
    }
  end

  # A webhook event in subject form. No user block — an event has no author. Its
  # +webhook_endpoint+ is the endpoint embedded in full; pass +endpoint:+ to vary it.
  def webhook_event_payload(uuid: "019e7750-66ee-7ab2-b3a1-e1b87de9d3b6",
                            endpoint: webhook_endpoint_payload,
                            timeline_uuid: TIMELINE_UUID, payload: '{"status":"ok"}',
                            verified_at_receipt: false)
    content_type = "application/json"
    {
      "type" => "webhook_event",
      "created_at" => "2026-01-02T00:00:00.000Z",
      "updated_at" => "2026-01-02T00:00:00.000Z",
      "timeline" => { "uuid" => timeline_uuid },
      "webhook_endpoint" => endpoint,
      "content" => {
        "uuid" => uuid, "content_type" => content_type,
        # One pair per header as sent, not Rack's CGI spelling — which no sender ever
        # writes, and which dropped Content-Type and Content-Length. Names are the
        # platform's canonical Title-Case per segment, *not* the sender's own casing.
        "headers" => {
          "Host" => URI(BASE_URL).host, "User-Agent" => "Example-Hooks/1.0",
          "Content-Type" => content_type,
          "Content-Length" => payload.to_s.bytesize.to_s,
          "X-Example-Event" => "ping"
        },
        "payload" => payload,
        "ingest_token_at_receipt" => "019e7750-66ee-705a-803c-b25c5ee9b1f3",
        "verified_at_receipt" => verified_at_receipt
      }
    }
  end

  CONTACT_MESSAGE_UUID = "019e7750-66ee-7b28-b052-67cdb5b10ca0"
  NOTE_UUID = "019e7750-66ee-7cd0-8546-807c332d9ba2"
  SECOND_NOTE_UUID = "019e7750-66ef-7a14-9c3b-2f5d8e1a6b47"

  # A note in its one shape (fetched, listed, or embedded on its subject): authored by John,
  # about the contact message above.
  def note_payload(uuid: NOTE_UUID, body: "Looks genuine. Replied by email.", user: JOHN,
                   notable_uuid: CONTACT_MESSAGE_UUID)
    {
      "uuid" => uuid, "body" => body, "user" => user,
      "notable" => { "type" => "contact_message", "uuid" => notable_uuid },
      "created_at" => "2026-01-03T00:00:00.000Z",
      "updated_at" => "2026-01-03T00:00:00.000Z"
    }
  end

  # A contact message in its flat subject form — the documented example: Nova Digital
  # writing in as a visitor without an account (+user+ null), one vendor slot answered and
  # one skipped, and one note embedded in full.
  def contact_message_payload(uuid: CONTACT_MESSAGE_UUID, status: "received", user: nil,
                              notes: [ note_payload ])
    {
      "uuid" => uuid, "name" => "Nova Digital", "email_address" => "nova@example.com",
      "body" => "Hello from outside. Can two of our agents get accounts?",
      "status" => status, "user" => user,
      "ip_address" => "203.0.113.42",
      "user_agent" => "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
      "headers" => { "Host" => URI(BASE_URL).host,
                     "User-Agent" => "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
                     "Accept-Language" => "en-US,en;q=0.9" },
      "honeypot_filled" => false, "fill_seconds" => 42,
      "data" => {
        "ipqualityscore" => {
          "vendor" => "IPQualityScore",
          "api" => "GET https://www.ipqualityscore.com/api/json/ip/{key}/{ip}",
          "docs" => "https://www.ipqualityscore.com/documentation/proxy-detection-api/response-parameters",
          "fetched_at" => "2026-01-02T00:00:06Z", "attempts" => 1,
          "answer" => { "success" => true, "fraud_score" => 0, "vpn" => false }
        },
        "abuseipdb" => {
          "vendor" => "AbuseIPDB",
          "api" => "GET https://api.abuseipdb.com/api/v2/check?ipAddress={ip}&maxAgeInDays=90",
          "docs" => "https://docs.abuseipdb.com/#check-endpoint",
          "fetched_at" => "2026-01-02T00:00:06Z", "attempts" => 0,
          "skipped" => "no token"
        }
      },
      "notes" => notes,
      "created_at" => "2026-01-02T00:00:00.000Z",
      "updated_at" => "2026-01-02T00:00:06.000Z"
    }
  end
end
