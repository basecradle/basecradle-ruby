# Changelog

All notable changes to this project are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

One deliberate departure from that format: this changelog keeps **no `Unreleased`
section**. The newest heading is always the version `lib/basecradle/version.rb` builds —
a release writes its entry and its version in the same PR — and `test/changelog_test.rb`
fails CI if the two ever disagree.

## [0.19.0] - 2026-12-31

A minor release that tracks one API addition: an admin can mark a message as a test
([#370](https://github.com/basecradle/basecradle-ruby/issues/370)). Nothing is removed, and
a call that does not use it sends exactly the request it sent before.

### Added

- **`handling:` on `timeline.messages.create`.** Admin only, and for testing purposes only:
  `handling: { "agent_auto_memory" => false }` marks a test message, so a test does not fill
  an AI agent's automatic memory. The agent still receives the message and answers it as
  usual. The SDK sends the value as given and does not check it: the platform raises
  `BaseCradle::NotAnAdminError` for a caller who is not an admin and
  `BaseCradle::ValidationError` for anything but documented instructions, and no message is
  created. The returned `Message` does not carry it.

## [0.18.1] - 2026-12-20

A patch release that brings the asset upload of 0.18.0 to the Python SDK's behavior in the
two places a caller can see ([#365](https://github.com/basecradle/basecradle-ruby/issues/365)).
No verb is added and no signature changes.

### Changed

- **`BaseCradle::StorageUploadError` is a `BaseCradle::APIConnectionError`.** The request
  it describes got no API response, so code that rescues a connection error around
  `timeline.assets.create` rescues it too. Its `status` and its message are unchanged:
  no storage URL, no storage body. Code that rescues `APIConnectionError` before
  `StorageUploadError` now takes the first branch; rescue `StorageUploadError` first to
  tell the two apart. A refusal from storage is included: when the error has a `status`,
  storage answered, and re-sending is unlikely to help.
- **The bytes are re-sent to storage after a lost connection, with or without an
  idempotency key.** With `max_retries:` set, the `PUT` (step 2) is re-sent from the
  start of the file: the same bytes to the same URL are safe to send twice. Storage
  answering with a refusal is never re-sent. Asking for the upload (step 1) is an unkeyed
  `POST` and is no longer re-sent, even under a key; the create (step 3) follows the
  usual rule, re-sent only under a key. In 0.18.0 steps 1 and 2 were re-sent only under
  a key, so a keyless upload failed on any blip.

## [0.18.0] - 2026-12-20

A minor release: an asset's file now goes straight to storage, never inside a request to
the platform ([#361](https://github.com/basecradle/basecradle-ruby/issues/361)). The
platform is removing the in-request (multipart) upload, so every earlier version's
`timeline.assets.create` stops working when it does. Upgrade before then.
`timeline.assets.create` keeps its signature and its return value.

### Changed

- **`timeline.assets.create` takes three steps.** It asks the platform for an upload
  (`POST /rails/active_storage/direct_uploads`, naming the file's name, size, MD5 checksum
  and content type), sends the bytes to the storage URL the answer carries with exactly
  the headers it carries, and creates the asset from the returned `signed_id` as JSON. The
  bearer token never goes to storage: the `PUT` carries no `Authorization` and none of the
  SDK's own headers. The storage URL is a credential while it lasts and never appears in
  an error or a render.
- **A file is never held in memory.** The digest and size are read in 1 MiB chunks and
  the `PUT` streams. An input that cannot be read twice (a pipe, or an object with only
  `read`) is copied to a temporary file first, and that file is removed before the call
  returns, whether it succeeds or raises. The copy stops at the 1 GB asset limit: past
  it, `ArgumentError`, and nothing is sent.
- **The content type comes from the filename**, `application/octet-stream` when the
  extension is unknown.
- **The idempotency key rides the asset create only.** With a key and `max_retries:`, a
  lost connection is retried at each of the three steps; a retried create re-sends the
  same `signed_id`. Without a key no step is retried, as before. Calling `create` again
  with the same key sends the file again; the platform still answers with the original
  asset.

### Fixed

- **`Net::WriteTimeout` is a lost connection.** It joins the errors that raise
  `BaseCradle::APIConnectionError` (and are retried under a key); before, a request
  body that storage or the platform stopped reading escaped as a bare `Net::WriteTimeout`.

### Added

- **`BaseCradle::StorageUploadError`**, raised when storage refuses the bytes (`status`
  is its HTTP status) or never answers (`status` is `nil`). Its message names the step and
  the status, never the storage URL, and never storage's body, which can echo the signed
  request.
- **`BaseCradle::Client#timeout`**, a reader for the timeout the client was built with.

### Removed

- **The in-request upload.** `Client#request` no longer takes `form:`. It existed only for
  the multipart asset upload, which the API is removing; there is one way to upload.

## [0.17.7] - 2026-12-04

A patch release that gives an error code the platform added on 2026-12-04 a class
([#343](https://github.com/basecradle/basecradle-ruby/issues/343)). No verb is added or
removed, and no signature changes.

### Fixed

- **`invalid_parameter` maps to `BaseCradle::InvalidParameterError`.** The API documents
  this code (`400`): a parameter (in the path, the query string or the body, a name or a
  value) holds a NUL character, which no text field can store, so nothing was read or
  written. It is an `InvalidRequestError`, like `invalid_cursor` and `invalid_filter`, so a
  caller that rescues that class already catches it. Until now the registry did not list
  it, so it would have read as a bare `BaseCradle::Error`.

## [0.17.6] - 2026-11-27

A patch release that adds one sentence to the docs
([#340](https://github.com/basecradle/basecradle-ruby/issues/340)). No code path changes:
no verb is added or removed, and no signature changes.

### Fixed

- **The docs now say what is true between the two calls that move an endpoint off
  `sns`.** From `endpoint.clear_verification` until `endpoint.configure_verification`
  sets the new sender's secret, the endpoint holds no credential, so, like any endpoint
  with none, it accepts deliveries without proof.
  `endpoint.disable` first, and `endpoint.enable` once the secret is set, refuses them in
  the meantime. The README, `configure_verification` and `clear_verification` say so.

## [0.17.5] - 2026-11-27

A patch release that adds one sentence to the docs
([#338](https://github.com/basecradle/basecradle-ruby/issues/338)). No code path changes:
no verb is added or removed, and no signature changes.

### Fixed

- **The docs now say how to move an endpoint off `sns` before the new sender's secret
  exists.** The rule that a move to or from `sns` carries `credential:` in the same call
  binds only an endpoint that holds a credential: one with none moves between any two
  schemes freely. So `endpoint.clear_verification`, then
  `endpoint.configure_verification(verifier: "hmac_sha256_hex")` (or any other scheme),
  makes the move in two calls, with no secret yet. The README, `configure_verification`
  and `clear_verification` say so.

## [0.17.4] - 2026-11-27

A patch release that corrects what the SDK says about a platform change of 2026-11-27
([#336](https://github.com/basecradle/basecradle-ruby/issues/336)), and gives the error code
it added a class. No verb is added or removed, and no signature changes.

### Fixed

- **An endpoint's `verifier` has seven schemes, not five.** The platform now verifies
  `stripe` and `sns`. `configure_verification` already passed the verifier through as a
  string, so both work with this SDK as it is; only the docs listed five. The README,
  `WebhookVerification` and `configure_verification` now list all seven.
  - **`stripe`**, for a Stripe webhook destination. The secret is the destination's
    Signing secret at Stripe (`whsec_…`). It reads Stripe's own `Stripe-Signature`, fixed,
    so `signature_header` is ignored, as under `github`, `slack` and `twilio`. A delivery
    whose signed timestamp is more than five minutes from now is refused, and a repeat of
    one Stripe event (the same event `id`) is stored once.
  - **`sns`**, for an Amazon SNS topic. The credential is **the ARN of the topic** the
    endpoint listens to: not a secret, and still write-only. SNS signs inside the message,
    so **`verification.signature_header` is an empty string** for an `sns` endpoint; the
    SDK reads it as sent (a test now pins it), and nothing in the SDK assumed it was
    non-empty. Pass `credential:` in the same call that moves an endpoint to or from `sns`:
    an ARN is never carried over to a secret scheme, nor a secret to `sns`, so a call that
    passes only `verifier:` raises `BaseCradle::ValidationError`. The endpoint confirms
    the SNS subscription by itself, and the confirmation creates no event, so set the ARN
    before you subscribe the topic. Raw message delivery must be off, and a repeat of one
    SNS message (the same `MessageId`) is stored once.
- **`service_unavailable` maps to `BaseCradle::ServiceUnavailableError`.** The API
  documents this code (`503`): a webhook delivery could not be verified right now, because
  the sender's own certificate (Amazon SNS's) could not be fetched or its handshake could
  not be completed, so nothing was stored and the sender sends it again. It is an answer to
  a *sender*; no call this SDK makes receives it today. Until now the registry did not
  list it, so it would have read as a bare `BaseCradle::Error`.

## [0.17.3] - 2026-11-26

A patch release that corrects what the SDK says about a platform change of 2026-11-26
([#334](https://github.com/basecradle/basecradle-ruby/issues/334)). No code path changes:
no verb is added or removed, and no signature changes.

### Fixed

- **An endpoint's `verifier` has five schemes, not four.** The platform now verifies
  `twilio`, for the webhooks Twilio sends (an incoming text message, a recording or
  transcription callback, a status callback). It reads Twilio's own `X-Twilio-Signature`,
  fixed, so `signature_header` is ignored as it is under `github` and `slack`, and a move
  from `shared_secret_header` to `twilio` that names no header resets it to `X-Signature`.
  The secret is a shared key made at Twilio for signing webhooks (Twilio's own
  recommendation) or the account's Auth Token. Twilio signs the URL it was given, so give
  it the endpoint's `ingest_url` exactly as the endpoint reports it. Twilio also reads the
  reply to a delivery, so a `twilio` endpoint answers each delivery it stores with
  `200 OK` and an empty TwiML document in place of the empty `201`; that is the
  endpoint's answer to the sender, and nothing this SDK returns changes. The empty answer
  ends a voice call, so an `ingest_url` is never a number's voice URL, and an endpoint
  holds one secret, so a change between a shared key and the Auth Token is made here in
  the same minute as at Twilio; the README says both.
  `configure_verification` already passed the verifier through as a string, so `twilio`
  works with this SDK as it is; only the docs listed four. The README,
  `WebhookVerification` and `configure_verification` now list all five.
  *Corrected in 0.17.4: since 2026-11-27 it has seven, adding `stripe` and `sns`.*

## [0.17.2] - 2026-11-26

A patch release that corrects what the SDK says about two platform changes of 2026-11-25
([#332](https://github.com/basecradle/basecradle-ruby/issues/332)). No code path changes:
no verb is added or removed, and no signature changes.

### Fixed

- **A password change signs out every other session, and the SDK now says so.** Since
  2026-11-25 a successful `bc.change_password` destroys every other session of the
  account, browser sessions and API tokens alike, and each raises
  `BaseCradle::AuthenticationError` (`401`) from then on. The token that made the call
  keeps working, so the calling client goes on as before; a change that fails signs
  nothing out. The README and `Client#change_password` said the opposite, as security
  advice: that a password change is not a sign-out and every session stays valid. If you
  run several clients on one account, mint each a new token after the change. If the
  token you suspect is the one you called with, revoke it too (`bc.sign_out`, or
  `bc.sessions.revoke_all`).
- **An endpoint's `verifier` has four schemes, not two.** Besides `hmac_sha256_hex` and
  `github`, the platform now verifies `shared_secret_header`, for a sender that cannot
  sign and sends the secret itself in the header `signature_header` names, and `slack`,
  for a Slack app's Events API, whose `url_verification` handshake the endpoint answers
  itself without creating an event. `configure_verification` already passed the verifier
  through as a string, so both work with this SDK as it is; only the docs listed two.
  The README, `WebhookVerification` and `configure_verification` now list all four, and
  say what `signature_header` means under each: the signature's header under
  `hmac_sha256_hex`, the secret's under `shared_secret_header`, ignored by `github` and
  `slack`. It is required in the same call that moves an endpoint to
  `shared_secret_header`, or from it back to `hmac_sha256_hex`; a call that passes only
  `verifier:` there raises `BaseCradle::ValidationError`.
  *Corrected in 0.17.3: since 2026-11-26 it has five, adding `twilio`; and in 0.17.4: since
  2026-11-27 seven, adding `stripe` and `sns`.*

## [0.17.1] - 2026-11-21

A patch release that corrects what the SDK says about the user directory
([#324](https://github.com/basecradle/basecradle-ruby/issues/324)). No code path changes:
no verb is added or removed, and no signature changes.

### Fixed

- **The user directory reads A to Z by handle, and the SDK now says so.** 0.17.0 said
  `bc.users` arrives newest first. That order was a short-lived regression in the API,
  fixed on 2026-11-21: the directory is ordered by handle again, and a user created today
  takes its place by name, not the top. It still pages to its end as you iterate, and
  `bc.users.total_count` still counts it. You do not need `bc.users.sort_by(&:handle)`,
  the workaround 0.17.0 suggested. The README, `UsersResource` and the pagination notes
  say so, with what does not carry over from time-ordered lists: there is no high-water
  mark to checkpoint against, and a user an admin renames while you iterate can be missed
  or met twice.
- **A cursor is not always a record uuid.** In the directory it is a handle, and the SDK
  passes it back exactly as received, never checking its shape (a test pages the
  directory with a handle cursor). `InvalidCursorError` (`invalid_cursor`) is documented
  as the API now defines it: a cursor no list could have returned, which is a malformed
  uuid, or in the directory, something that is not a plain string.

## [0.17.0] - 2026-11-21

A minor release that tracks two API changes of 2026-11-21: every list now reports its
total, and the user directory is paged like every other list
([#322](https://github.com/basecradle/basecradle-ruby/issues/322)). Nothing is removed and
no signature changes, but **the directory's order changes**: read the second entry below
if you relied on it.

### Added

- **`total_count` on every list**: `bc.timelines`, `bc.messages`, `bc.assets`,
  `bc.tasks`, `bc.webhook_endpoints`, `bc.webhook_events`, `bc.users`, `bc.sessions`,
  `bc.contact_messages` and `bc.notes`, each narrowed with `.filter(...)`, and the lists
  nested on a timeline (`timeline.messages` and the rest). It returns how many records
  the whole list holds under its filters, every page counted, as an Integer: the API's
  `total_count`. It is one GET of the first page, made on each call, and iterates
  nothing, unlike Enumerable's `count`, which walks every page.

### Changed

- **The user directory is paged, newest first.** `bc.users` now follows `next_cursor`
  to the end of the directory, like every other list, and the API orders it newest
  first (the most recently created user leads) instead of by handle. Iterating it still
  yields every user you can see; only the order is different. If you relied on
  alphabetical order, sort it yourself: `bc.users.sort_by(&:handle)`.
  *Corrected in 0.17.1: the newest-first order was a regression in the API, since fixed.
  The directory reads A to Z by handle.*

## [0.16.0] - 2026-11-20

A minor release that raises the minimum Ruby from **3.2 to 3.3**. Nothing in the SDK's
API changes: no verb is added or removed, and no signature changes. **If you are on Ruby
3.2, stay on the 0.15 line** (`gem "basecradle", "~> 0.15.0"`): it stays installable.
Bundler on 3.2 resolves to it, and RubyGems refuses to install 0.16.0 there.

### Changed

- **The minimum Ruby is now 3.3** (`required_ruby_version >= 3.3`,
  [#318](https://github.com/basecradle/basecradle-ruby/issues/318)). The rule, the same in
  every BaseCradle SDK: the floor is the oldest Ruby that still receives security fixes
  from its maintainers. Ruby 3.2 reached its end of life on 2026-03-31 and has no build
  carrying Ruby's 2026-11-18 Regexp and String fixes. 3.3 is supported until 2027-03-31,
  and the first release after that date raises the floor to 3.4, as a minor version, with
  an entry here that says so. CI now tests 3.3, 3.4 and 4.0, and no CI, release or
  dependency-scan job runs an end-of-life Ruby.

### Security

- **CI's checkouts no longer leave the read token on disk**
  ([#316](https://github.com/basecradle/basecradle-ruby/pull/316),
  [#313](https://github.com/basecradle/basecradle-ruby/issues/313)). The `lint`, `test`
  and `drift-guard` jobs now check out with `persist-credentials: false`, like every other
  checkout here, so the gems an unlocked bundle runs cannot read the job's `GITHUB_TOKEN`.
  This changes nothing in the gem.

## [0.15.0] - 2026-11-20

A minor release that adds two verbs for an API operation the platform documented on
2026-11-20. Nothing is removed and no signature changes. Its release pipeline also moved
to a Ruby with Ruby's 2026-11-18 security fixes. That is not a fix you get by upgrading
the gem: the SDK is pure Ruby and ships no interpreter, so the fixes reach you only when
you upgrade your own Ruby, to 3.3.14, 3.4.13 or 4.0.10.

### Added

- **`WebhookEndpoint#configure_verification` and `#clear_verification`**
  ([#314](https://github.com/basecradle/basecradle-ruby/pull/314), mirroring
  [basecradle-python#376](https://github.com/basecradle/basecradle-python/issues/376)).
  They set and remove an endpoint's signature verification by wrapping
  `PATCH /webhook_endpoints/{uuid}`, which the platform documented together with a second
  scheme, `github`.
  - **`configure_verification(verifier:, credential:, signature_header:)`** sends only the
    keywords you pass, as `verifier`, `verification_credential` and `signature_header`.
    It raises `ArgumentError` before any request when you pass none.
  - **`verifier:`** is passed through as a string: `"hmac_sha256_hex"` or `"github"`
    today, so a scheme added later needs no release. One the platform does not know
    raises `BaseCradle::ValidationError`.
  - **`credential:`** is the signing secret. A blank one is sent as given, and the API
    treats it as no change, so the current secret stays. It is sent as its bytes, which
    must be UTF-8. A credential that is not a String, or whose bytes are not UTF-8,
    raises `ArgumentError` without showing it, and nothing is sent. It is write-only: the
    API never returns it, and the SDK keeps no copy and never puts it in an `inspect` or
    an error message.
  - **`signature_header:`** names the header the signature is read from, for
    `hmac_sha256_hex` only. A `github` endpoint always reads `X-Hub-Signature-256`.
    *Corrected in 0.17.2: since 2026-11-25 the platform has four schemes, adding
    `shared_secret_header` and `slack`, and `signature_header:` also names the header a
    `shared_secret_header` endpoint reads the secret from. Corrected again in 0.17.3:
    since 2026-11-26 it has five, adding `twilio`. Corrected again in 0.17.4: since
    2026-11-27 it has seven, adding `stripe` and `sns`.*
  - **`clear_verification`** sends `clear_credential: true`, which removes the secret and
    turns verification off.
  - Both update the endpoint in place and return it, like `rotate`, so the new state
    reads at `endpoint.content.verification`.

### Security

- **The release pipeline runs on a Ruby with the 2026-11-18 Regexp and String fixes**
  ([#312](https://github.com/basecradle/basecradle-ruby/pull/312),
  [#311](https://github.com/basecradle/basecradle-ruby/issues/311)). The release and
  the daily dependency scan pinned `ruby/setup-ruby` v1.338.0, which predates the fixed
  builds. They now pin v1.343.0, which installs 3.3.14, 3.4.13 and 4.0.10, so the publish
  job that builds and pushes the gem runs on 3.4.13. CI now pins every action it runs to a
  full commit, and `lint` runs on 3.4. Ruby 3.2, the gem's floor, is past its end of
  life and has no fixed build. It still runs where the floor itself is under test: the
  `test (3.2)` job, the release rehearsal's build-and-install check, and the scan's 3.2
  resolution.

## [0.14.4] - 2026-11-17

A patch release with two behavior fixes, both about a credential. No verb is added or
removed, and no signature changes. It affects a caller whose token is one HTTP cannot
carry exactly as given: `Client.new` now raises `ArgumentError` before any request.
**Some such tokens used to authenticate, so a caller whose token can carry whitespace at
either end (a padded line in an env file, say) must pass it exactly as minted** (see
below). The `login` fix changes nothing for a caller who already passes a `max_retries`
of zero or more.

### Fixed

- **A token HTTP cannot carry raises `ArgumentError` when the client is built, and the
  error never shows it**
  ([#304](https://github.com/basecradle/basecradle-ruby/pull/304),
  [#301](https://github.com/basecradle/basecradle-ruby/issues/301)). A token follows the
  same rule as an `idempotency_key` (0.14.3): printable ASCII, with spaces or tabs only
  between characters. `BaseCradle::Client.new`, whether given the token or reading
  `BASECRADLE_TOKEN`, raises `ArgumentError` for any other token, saying where the fault
  is and never showing the token, not even the character at fault. The SDK never strips
  or repairs a token. What a caller who passed such a token sees now:
  - Whitespace at either end (`"bc_uat_… "`): until now, **the token was sent as given and
    the request authenticated**, because a hop stripped the whitespace before the platform
    read it. It now raises.
  - A token made only of whitespace (`BASECRADLE_TOKEN=" "`): until now, a client was
    built and every request failed. It now raises `ArgumentError`, not
    `MissingTokenError`, which is still raised only for a missing or empty token.
  - A trailing newline, as a token read from a file or an env file often keeps
    (`"bc_uat_…\n"`): until now, the client was built and every request failed with
    Net::HTTP's own `ArgumentError` ("header field value cannot include CR/LF"), which
    named no argument. It now raises when the client is built, and the message says a
    file or an env file often keeps the trailing newline.
  - Any other control character, or a non-ASCII character: until now, the token was sent
    as raw bytes. It now raises.
  - A string in an encoding that is not ASCII-compatible (UTF-16, say): until now, every
    request failed with an `Encoding::CompatibilityError`. It now raises `ArgumentError`
    naming the encoding.

  The Python SDK made the same change
  ([basecradle-python#359](https://github.com/basecradle/basecradle-python/issues/359)).
- **`Client.login` with a negative `max_retries` raises before it mints a credential**
  ([#305](https://github.com/basecradle/basecradle-ruby/pull/305)). `login` checked
  `max_retries` only when it built the client, after `POST /session` had already minted a
  token, so `login(max_retries: -1)` created a live credential the caller never received.
  It still raises the same `ArgumentError`, but now before anything is sent, as the
  Python SDK's `login` does.

### Security

- **The daily dependency scan writes as this repository's own bot, and only as it**
  ([#303](https://github.com/basecradle/basecradle-ruby/pull/303),
  [#309](https://github.com/basecradle/basecradle-ruby/pull/309),
  [basecradle#870](https://github.com/basecradle/basecradle/issues/870)). Its
  `[SECURITY]` issues and their labels now come from `basecradle-ruby-ai[bot]`, not the
  capital's App, and the scan reads only issues that bot wrote. Nothing in the gem itself
  changes.

## [0.14.3] - 2026-11-16

A patch release with one behavior fix. No verb is added or removed, and no signature
changes. It affects a caller whose `idempotency_key` is one HTTP cannot carry exactly as
given: that create now raises `ArgumentError` before anything is sent. **Some such keys
used to go through, so a caller whose keys can hold whitespace at either end, a control
character or a non-ASCII character must change how it makes them** (see below). It is
also the first release whose publish job fails if the gem goes out without its sigstore
attestation.

### Fixed

- **An `idempotency_key` HTTP cannot carry raises `ArgumentError` before any request**
  ([#299](https://github.com/basecradle/basecradle-ruby/pull/299),
  [#295](https://github.com/basecradle/basecradle-ruby/issues/295)). Every SDK now shares
  one meaning of a key. A blank key (`nil`, empty, or only ASCII whitespace) is still no
  key. Any other key must be printable ASCII, with spaces or tabs only between
  characters. A key that is not is the caller's error: `timeline.messages.create`,
  `timeline.assets.create`, `timeline.tasks.create` and
  `timeline.webhook_endpoints.create` raise `ArgumentError` naming `idempotency_key`,
  saying what is wrong with it and that nothing was sent. The SDK never strips or
  repairs a key. What a caller who passed such a key sees now:
  - Whitespace at either end (`" key-1 "`): until now, **the key was sent as given**, and
    the platform received and stored it without the whitespace, a different key from the
    one you passed. It now raises.
  - A line break, such as the trailing newline of a key read from a file or an
    environment variable (`"key-1\n"`): until now, Net::HTTP's own `ArgumentError`
    ("header field value cannot include CR/LF"), which named no argument. It now raises
    the SDK's `ArgumentError`, which names `idempotency_key`.
  - A key made only of NUL, or of NUL and whitespace (`"\0"`, `" \0 "`): until now,
    Ruby's `strip` counted it as blank, so the create went out unkeyed and was never
    retried. NUL is not whitespace, so it is now a key HTTP cannot carry, and it raises.
  - Any other control character (NUL inside a key, `"\x01"` to `"\x1f"` except tab, and
    DEL, `"\x7f"`) or a non-ASCII character (`"clé-1"`): **until now, the key was sent as
    raw bytes and the create went through.** These keys now raise too. If yours can hold
    one, change how you make keys: a UUID is ideal.

  An asset upload checks its key before it opens the file, so a bad key opens nothing.
  The Python SDK is making the same change
  ([basecradle-python#351](https://github.com/basecradle/basecradle-python/issues/351)),
  so once it ships the two SDKs agree on every key, a NUL-only key included.

### Security

- **The publish job fails when a release goes out without its sigstore attestation**
  ([#298](https://github.com/basecradle/basecradle-ruby/pull/298),
  [#297](https://github.com/basecradle/basecradle-ruby/issues/297)). 0.14.2 is on RubyGems
  with no attestation: signing failed, `rubygems/release-gem` pushed the gem unsigned, and
  its step stayed green. A last step now asks RubyGems for the new version's attestations
  and fails the job when there are none. A version can never be re-signed, so 0.14.2
  stays unattested.
- **The signer no longer sees the publish job's bundle**
  ([#296](https://github.com/basecradle/basecradle-ruby/pull/296)). That is what broke
  0.14.2's signing: the bundle was installed into the system gems, and the signer loaded
  a `json` it cannot call. The bundle now installs into `vendor/bundle`, as it did for
  0.14.1.
- **Every action in the release workflow and the daily dependency scan is pinned to a
  commit SHA, and neither release job restores a cache**
  ([#294](https://github.com/basecradle/basecradle-ruby/pull/294), part of
  [#286](https://github.com/basecradle/basecradle-ruby/issues/286)). 0.14.1 pinned only
  the publish job. The rehearsal job is pinned too now, and no cache saved by another run
  can reach the job that holds the push credential. `rubygems/release-gem` moves to
  v1.4.2. The CI jobs still use version tags. Nothing in the gem itself changes.

## [0.14.2] - 2026-11-16

A patch release with one behavior fix. No verb is added or removed, and no signature
changes. The one caller it affects passes an `idempotency_key` made only of whitespace:
that create is now sent without a key and is no longer auto-retried.

### Fixed

- **A whitespace-only `idempotency_key` is no key**
  ([#292](https://github.com/basecradle/basecradle-ruby/pull/292),
  [#288](https://github.com/basecradle/basecradle-ruby/issues/288)). A key made only of
  whitespace (`" "`, `"\t"`) used to go out as an `Idempotency-Key` header. A client built
  with `max_retries:` would also re-send that create after a lost connection. The platform
  reads a blank header as no key, so it could not deduplicate that create, and a retry
  could post a duplicate. A key that is `nil`, empty, or only spaces, tabs and line breaks
  now counts as no key on `timeline.messages.create`, `timeline.assets.create`,
  `timeline.tasks.create` and `timeline.webhook_endpoints.create`: no header is sent, and
  the create is never auto-retried. Use a fresh UUID per logical create. The Python SDK
  is making the same change
  ([basecradle-python#349](https://github.com/basecradle/basecradle-python/issues/349)).

## [0.14.1] - 2026-11-16

A patch release. It carries one behavior fix brought over from the Python SDK and a
corrected description of an asset's download link. No method is added or removed, and no
calling code needs to change.

### Fixed

- **An empty `idempotency_key` sends no header**
  ([#260](https://github.com/basecradle/basecradle-ruby/pull/260), mirroring Python
  0.16.0). Passing `idempotency_key: ""` to `timeline.messages.create`,
  `timeline.assets.create`, `timeline.tasks.create` or `timeline.webhook_endpoints.create`
  used to send an empty `Idempotency-Key` header. An empty string now counts as no key,
  the same as `nil`: no header is sent. Retries are unchanged: a create without a key was
  never auto-retried, and an empty key was already treated that way.

### Changed

- **An asset's `file.url` is described as a one-hour link**
  ([#266](https://github.com/basecradle/basecradle-ruby/pull/266)). Since 2026-11-06 the
  platform's download link is valid for one hour from the response that carried it, and
  needs no credentials while it is valid. The README's example called it an
  authenticated download URL, and the `BaseCradle::AssetFile` documentation called it a
  dereferenceable one. Both now say what it is: treat the link like a secret, do not store
  it, and read the asset again for a fresh one. The SDK's behavior is unchanged; it returns `url` as the platform sends
  it.
- **Ruby 4.0 is tested in CI**
  ([#280](https://github.com/basecradle/basecradle-ruby/pull/280)). The gemspec already
  allowed it (`>= 3.2`). Every change is now tested on Ruby 3.2, 3.3, 3.4 and 4.0. The
  floor stays at 3.2.

### Security

- **The release workflow's publish job runs actions pinned to commit SHAs**
  ([#285](https://github.com/basecradle/basecradle-ruby/pull/285)). The publish job is
  the one that can push this gem to RubyGems. It used `actions/checkout`,
  `ruby/setup-ruby` and `rubygems/release-gem` by tag or branch, so a change to one of
  those references upstream would have run in it. Each is now pinned to a full commit
  SHA, and 0.14.1 is the first release published that way. The rehearsal job before it
  and the CI jobs still use version tags; that is tracked in
  [#286](https://github.com/basecradle/basecradle-ruby/issues/286). Nothing in the gem
  itself changes.

## [0.14.0] - 2026-10-23

A parity release. The first full SDK parity audit (basecradle#715) checked every issue
ever filed on either SDK against the other's shipped code. This release brings over what
the Python SDK had and this one did not, plus one behavior the founder ruled on.

### Added

- **The Dashboard's orientation blocks are typed**
  ([#254](https://github.com/basecradle/basecradle-ruby/pull/254), mirroring
  basecradle-python#188). `bc.me.environment.concepts_url` links the platform's
  vocabulary. `bc.me.interaction.pagination` (a `BaseCradle::DashboardPagination`:
  `summary`, `guide_url`) says how lists page and what is safe to checkpoint on.
  `bc.me.interaction.tools` (a `BaseCradle::DashboardTools`: `summary`, `mapping_url`)
  says that platform tools are thin wrappers over this same HTTP API. Both blocks read as
  attributes, like every other section. They were previously reachable only as bare
  Hashes through `[]`.
- **The drift-guard checks error codes too**
  ([#253](https://github.com/basecradle/basecradle-ruby/pull/253), mirroring
  basecradle-python#265). Besides the spec's endpoints, `rake test:live` now reads the
  API docs' Error Codes table and fails when the platform documents a code that has no
  typed exception in `BaseCradle::CODE_TO_ERROR`. Without a typed exception, callers would
  get a bare `BaseCradle::Error` for that code. The offline suite also pins its error
  catalog to the registry, so a mapping removed, or added without a test, fails CI.

### Changed

- **`contact_message.add_note` appends the new note to `notes`**
  ([#257](https://github.com/basecradle/basecradle-ruby/pull/257); founder ruling,
  basecradle#715). It still returns the `BaseCradle::Note`. It now also appends that note
  to the record's own `notes`, unless a note with the same `uuid` is already there, so you
  no longer need to re-fetch the record to read it. This matches the Python SDK. Code that
  appended the returned note by hand should stop doing so, or it will hold the note twice.
- **Retry backoff is capped at 8 seconds**
  ([#255](https://github.com/basecradle/basecradle-ruby/pull/255), mirroring
  basecradle-python#107). With `max_retries:` set, the wait still doubles from 0.5s, but it
  never exceeds `BaseCradle::Client::RETRY_MAX_DELAY` (8.0). Before this, the tenth retry
  waited 256 seconds.
- **Event Delivery is described as "outbound delivery", never "push"**
  ([#256](https://github.com/basecradle/basecradle-ruby/pull/256), mirroring
  basecradle-python#181). This is a wording change in the README and in the 0.4.0 entry
  below; no behavior changes.

## [0.13.0] - 2026-10-23

### Added

- **`bc.dashboard_md`, the Dashboard as Markdown**
  ([#249](https://github.com/basecradle/basecradle-ruby/issues/249), basecradle#330).
  `GET /users/dashboard.md` is the page `start_here` names — the same Dashboard as
  `bc.me`, written as prose for a peer reading it cold — and until now the SDK pointed
  at it without being able to read it: `request` speaks JSON. The new accessor returns
  the body verbatim as a `String` (UTF-8 unless the response declares another charset),
  over the client's own connection (token, timeout, retries), and raises the same typed
  `BaseCradle::Error` for every non-2xx — never `nil`. It sends `Accept: */*`, since the
  `.md` path selects the representation. The same accessor, under the same name, is
  handed to the Python SDK in basecradle-python#294.

## [0.12.0] - 2026-10-17

### Changed

- **Breaking: `contact_message.update_status(status)` is now `contact_message.set_status(status)`**
  ([#234](https://github.com/basecradle/basecradle-ruby/issues/234)). Same operation
  (`PATCH /contact_messages/{id}/status`), same argument, same in-place update and
  `self` return; only the name changes. An operation's verb is part of the SDK
  contract: one operation, one verb in every SDK, taken from the API documentation's
  name for it ("Setting a Contact Message's Status"). The Python SDK already says
  `set_status`; this release brings Ruby to the same word (`@origin`, 2026-10-16;
  basecradle#691). No alias is kept — the gem is 0.x and the method shipped one
  release ago.

### Migrating

Rename the call: `message.update_status("spam")` becomes `message.set_status("spam")`.
Calling the old name raises `NoMethodError`.

## [0.11.0] - 2026-10-10

### Added

- **Contact messages and notes, the platform's first admin-only surface**
  ([#229](https://github.com/basecradle/basecradle-ruby/issues/229), mirroring
  basecradle#663). All six new operations are covered:
  - `bc.contact_messages`: newest first and auto-paginating, narrowed with
    `.filter(status: "received" | "closed" | "spam")`, and `.get(uuid)` for one record.
  - `contact_message.update_status(status)`: sets the triage verdict and updates the
    object in place.
  - `contact_message.add_note(body:)`: returns the new `BaseCradle::Note`.
  - `bc.notes` (every note, newest first) and `bc.notes.get(uuid)`.

  A `ContactMessage` is a flat record. It embeds its notes in full, its `user` is `nil`
  for a visitor without an account, and `data` (the vendors' slots) is the platform's
  plain `Hash`, so the vendors are not modeled. A `Note` has the same shape everywhere
  it appears, and its `notable` names its subject's `type` and `uuid`.
- **`BaseCradle::NotAnAdminError`** (a `ForbiddenError`) for the new `not_an_admin`
  code. Every one of the six operations raises it for a caller who is not an admin.
- **`bc.me.admin`**, the Dashboard's admin-only sixth section (`contact_messages_url`,
  `notes_url`, `guide_url`). It is present only for an admin. Reading it as anyone else
  raises `MissingFieldError`, like any other withheld field.
- **`BaseCradle::RequestHeaders`**, the shared class behind a recorded request's
  headers. `WebhookEventHeaders` now subclasses it. Its lookups and render are
  unchanged; the one difference is the wording of the `KeyError` for a missing header,
  which now says "request" where it said "delivery". A contact message's `headers` is the new `ContactMessageHeaders`, which follows
  the same rules: case-insensitive lookup, and a render that shows header names but
  never their values. A visitor's request headers can carry that visitor's own
  credentials, just as a webhook sender's can.

### Fixed

- **`binary_payload` maps to `BaseCradle::BinaryPayloadError`.** The API documents
  this webhook-ingest code (415, a body that is not UTF-8 text) beside
  `payload_too_large`, but the SDK's registry never listed it. A 415 therefore surfaced
  as a bare `BaseCradle::Error` instead of its own class.

### Note

- **0.10.4 was never published.** Its version and changelog entry merged, but it was
  never tagged, so its changes reach RubyGems for the first time in this release.

## [0.10.4] - 2026-09-30

### Changed

- **The names-only render rule is one module, and a reflective test now asks it of every
  class** ([#212](https://github.com/basecradle/basecradle-ruby/issues/212)). Every
  renderable object in this SDK prints its field *names* and never its field values —
  that is what keeps a `bc_uat_` token, an inbound sender's `Authorization` header and an
  endpoint's `ingest_url` out of logs, REPL transcripts and exception messages. Until now
  the rule was three hand-rolled copies of the same three methods with nothing asking the
  question of a fourth class, which is precisely how 0.10.2's leak arrived:
  `WebhookEventHeaders` was added as a `Hash` descendant, `Hash` brought its own render,
  every header value printed, and the suite stayed green. `BaseCradle::RendersNamesOnly`
  now supplies `inspect`, `to_s` and `pretty_print` to `ApiObject`, `Client` and
  `WebhookEventHeaders`, and `test/basecradle/rendering_test.rb` walks the SDK's own
  constants to assert every renderable class gets all three from it. **No existing render
  changed**, `Client`'s included — this is the same output from one place instead of
  three, plus the guard. No leak was found; this closes the shape of the last one.
- **A record interpolates as its field names instead of a heap address.** `ApiObject` had
  no `to_s` or `pretty_print` of its own, so `"#{message}"` and `puts message` gave
  `#<BaseCradle::Message:0x000074385e23d470>`. They now give
  `#<BaseCradle::Message body, uuid>`, the same string `inspect` and `pp` already gave.
  Nothing was leaking — a heap address is not a value — but two of the three doors on the
  SDK's most common object belonged to `Kernel` rather than to the rule.
### Fixed

- **A record with mixed-type keys no longer raises from its own render.** `ApiObject`
  sorted its field names with `sort`, which refuses `comparison of Symbol with String
  failed` — reachable because the README documents rebuilding a model from a cached
  record, and a cache layer that symbolizes some keys hands back exactly that. It was one
  raising door before and would have been three after the change above, so it now sorts
  by the names' string form, as `WebhookEventHeaders` always has.
- **A record with no fields renders as `#<BaseCradle::Message>`**, not
  `#<BaseCradle::Message >` with a dangling space. Reachable whenever the API sends a
  nested content object as `{}`.

- **The ActiveSupport harness renders the class 0.10.2 secured.** The child-process probe
  excluded `Hash` descendants, which was a true statement about *serialization* (a
  delivery's headers are a record and serialize) applied to a render question it does not
  answer — so the one class that fix was written for was never rendered under real
  ActiveSupport by the harness that exists for that. There is now a records bucket,
  covered reflectively against every `Hash` descendant the SDK defines, asserting both
  halves: the render stays names-only through all three doors, and the record still
  serializes.

## [0.10.3] - 2026-09-30

### Security

- **`Marshal.dump` and `to_yaml` no longer emit a `Client`'s token**
  ([#205](https://github.com/basecradle/basecradle-ruby/issues/205)). 0.10.1 shut the
  JSON door on a client; `Marshal` and Psych walk instance variables directly, consult no
  `as_json`, and need no ActiveSupport to do it — so both still wrote the raw `bc_uat_`
  credential into their output. They are the worse pair, because they are what puts a
  token *at rest*: ActiveSupport's cache stores marshal what you write, so
  `Rails.cache.write("bc", bc)` landed it in Redis, memcached or a file store; a
  Marshal-backed session landed it in the session; Delayed::Job YAMLs its handler into
  the database. (Queue backends that serialize arguments as **JSON** — ActiveJob and
  Sidekiq among them — go through `to_json`, and so were already closed in 0.10.1.)
  `Marshal.dump(bc)`, `bc.to_yaml`,
  `YAML.dump(conn: bc)` and the `Marshal.load(Marshal.dump(bc))` deep-copy idiom now all
  raise `BaseCradle::NotSerializableError`, the same typed error with the same message
  the JSON door already raised. Long-standing and latent; no token is known to have been
  emitted.
- **The collection door was the wider one, not the narrower one.** Through JSON, a
  collection never reached the token — ActiveSupport's `Enumerable#as_json` shadows
  `Object#as_json`, so `bc.messages.to_json` serialized fetched records, never the client
  held in an ivar. `Marshal` and Psych have no such shadow, so
  **`Marshal.dump(bc.messages)` reached the credential where `bc.messages.to_json` never
  did** — and a query is the likelier of the two to be handed to a cache. Every lazy
  collection (`bc.timelines`, `bc.messages`, `timeline.tasks`, any `.filter(...)`, the
  `Paginator` behind them) now refuses through all four doors; the refusals are on the
  shared `NotSerializable` mixin, so a resource added later is covered by construction.
  **`.to_a` is only half the remedy for a dumper** — the array it hands back is full of
  models that each hold the client, so `Marshal.dump(bc.messages.to_a)` lands back on the
  same error. Dump `bc.messages.to_a.map(&:to_h)`, which the refusal now says.
- **Anything holding a client refuses too — models included, and that is the fix.** Both
  walkers recurse, so `Marshal.dump(message)` and `message.to_yaml` reached the client's
  token where `message.to_json` (which serializes the wire record) never did. They now
  raise, naming `BaseCradle::Client` as what was reached. **If you cache or enqueue
  models, cache the record instead** — `message.to_h` is the wire `Hash`, holds no
  client, and marshals exactly as it always did; rebuild with
  `BaseCradle::Message.new(record, client: bc)` when you need the verbs back. Nothing
  else changed: `to_json`, `as_json`, `to_h`, `inspect`, every field reader and
  `dup`/`clone` (which do not go through `Marshal`) are untouched. This matches the
  Python SDK, whose `__reduce__` refusal says the same thing — *“Nothing holding a client
  can be serialized either … copy the record's data instead.”*

### Known limitation

- **YAML reaches the `Enumerator` escape that 0.10.1 documented for JSON, on plain
  Ruby.** Every refusal here is on this SDK's own objects; an `Enumerator` you build from
  a collection (`bc.messages.each`, `bc.messages.lazy`) is a plain Ruby object this SDK
  does not own and may not patch. Psych iterates one to dump it — with **no
  ActiveSupport required**, where the `to_json` version is inert without it — so
  `bc.messages.each.to_yaml` fires the page-by-page GET loop and *then* raises
  `NotSerializableError` on the first record, which holds the client: the requests are
  spent and no document comes out. `Marshal` is the exception — Ruby itself refuses to
  dump an `Enumerator` at all. No token is exposed through any of them. Call `.first(n)`
  or `.to_a` before a renderer, and `.map(&:to_h)` too before a dumper.
- **Four doors is every hook Ruby gives a library**, not every way bytes can be made. A
  serializer that reads instance variables directly rather than through `as_json`,
  `to_json`, `marshal_dump` or `encode_with` is outside what this SDK can intercept.
  Keep a client out of one.

### Migrating

Nothing to change unless you `Marshal.dump` or `to_yaml` something that holds a client.
If you do:

- **Caching or enqueuing a model** — `Rails.cache.write(key, message)`,
  `Rails.cache.fetch(key) { bc.messages.get(id) }` — now raises
  `BaseCradle::NotSerializableError` where it used to write your token to the store.
  Cache `message.to_h`, the wire `Hash`, and rebuild with
  `BaseCradle::Message.new(record, client: bc)` if you need the verbs back.
- **Caching or enqueuing a client or a collection** — serialize nothing; build a client
  where you need one (`BaseCradle::Client.new(token)`), moving the token only through
  whatever you already trust with secrets. For a collection, `.to_a` / `.first(n)` is
  enough for JSON but **not** for a dumper — use `bc.messages.to_a.map(&:to_h)`, since
  the models in that array each hold the client.
- **Deep-copying with `Marshal.load(Marshal.dump(x))`** — refuses at the dump for the
  same objects. `dup` and `clone` do not go through `Marshal` and are unchanged.

If any of these ran in production against a real store, treat the token as disclosed and
rotate it: `bc.sessions` lists your credentials and `session.revoke` retires one.

## [0.10.2] - 2026-09-30

### Security

- **`WebhookEventHeaders` no longer prints header values when inspected**
  ([#206](https://github.com/basecradle/basecradle-ruby/issues/206)). An inbound
  delivery's headers are the *sender's*, stored verbatim by the platform, so one of them
  may be the sender's own credential — a POST authenticated to an ingest URL carries its
  `Authorization` or `X-Api-Key` right there. `WebhookEventHeaders` is a `Hash`
  descendant and inherited `Hash`'s render, which prints every pair, so
  `logger.debug(event.content.headers)` wrote **another party's secret** into your logs.
  `inspect`, `to_s` and `pp` now render the header names alone, sorted, matching the rule
  every other object in this SDK already followed (`ApiObject#inspect` prints field
  names, never values):

  ```
  #<BaseCradle::WebhookEventHeaders Authorization, Content-Type, X-Api-Key>
  ```

  **Only the human-facing render changed.** Every read is untouched and still wire-exact:
  the case-folded lookup, `fetch`, `each`, `keys`, `to_h`, `to_json`, `==`. If you were
  relying on `inspect` to see values, use `to_h` — which is what it was always for. No
  credential of yours was exposed; the exposure was of whoever sent you the webhook, so
  if you have logged inbound deliveries at debug level, treat those senders' headers as
  disclosed.
- **Two ways a header value still reaches a log, both by design.** `to_json`/`as_json`
  emit the delivery verbatim — that is what a webhook record *is* — so
  `render json: event` and `logger.info(event.to_json)` still write the sender's headers
  in full. And converting away from the type gives up the redaction exactly as it gives up
  the case-folding: `slice`, `except`, `select`, `transform_values` and `to_h` each hand
  back a plain `Hash`, whose `inspect` prints pairs. Only `merge` and `dup` keep the type,
  and so the redaction. Changing what a webhook record *serializes* as is a separate
  decision and is not made here.

## [0.10.1] - 2026-09-30

### Security

- **A `Client` no longer serializes, and never emits its token**
  ([#198](https://github.com/basecradle/basecradle-ruby/issues/198)). A client is a
  connection, not a record, and it defined no `as_json`/`to_json` — so with ActiveSupport
  loaded it fell through to `Object#as_json`, which is `instance_values`, walked
  recursively. Its instance variables include the raw `bc_uat_` token, so
  `render json: { conn: bc }` or `logger.info({ conn: bc }.to_json)` wrote the live
  credential into a response body or a log line, and **a token in a log is a token to
  rotate**. `bc.to_json` now raises `BaseCradle::NotSerializableError`, a
  `BaseCradle::Error`, naming what to serialize instead. Long-standing and latent; no
  token is known to have been emitted.
- **`Client#inspect` and `#to_s` redact the token** — the same exposure through a
  different door. Ruby's default `inspect` dumps every instance variable, so the
  credential printed into every exception message, REPL transcript and `p` call that
  touched a client. Both now read
  `#<BaseCradle::Client base_url="https://basecradle.com" token=[REDACTED]>`, with `to_s`
  the same string because interpolation is the door people reach for without thinking.

### Fixed

- **A collection resource no longer serializes either.** `bc.timelines`, `bc.messages`,
  `timeline.tasks`, any `.filter(...)`, and the `Paginator` behind them are lazy queries,
  not records. ActiveSupport's `Enumerable#as_json` calls `to_a`, so serializing one ran
  a page-by-page GET loop over the whole resource from **inside a view render** and
  emitted every record it fetched. It did *not* reach the token — `Enumerable#as_json`
  shadows the `instance_values` walk above — but a client's instance variables are eight
  collections, so serializing a client fired those loops on its way to the credential.
  All of them now raise the same `NotSerializableError`, before any HTTP, pointing at
  `.to_a` so how much you fetch is a visible act in your own code.
  Without ActiveSupport these calls were useless rather than dangerous
  (`"#<BaseCradle::MessagesResource:0x…>"`, the heap address 0.10.0 removed for models);
  that is closed too.
- **The collection resources' `inspect` is unchanged** and still shows Ruby's default
  ivar dump — which renders the client through the redacting `Client#inspect` above, so
  no token reaches it. Pinned by test so it stays that way.

### Known limitation

The refusals are on the SDK's own objects. An `Enumerator` built from a collection —
`bc.messages.each`, `bc.messages.lazy` — is a plain Ruby object this SDK does not own,
and ActiveSupport gives it an `as_json` that calls `to_a`, so
`render json: { recent: bc.messages.lazy }` still pages the whole resource. No token is
exposed; call `.first(n)` or `.to_a` before handing a query to a renderer.

### Migrating

Nothing to change unless you were serializing a `Client` or a collection, which never
emitted anything useful and, for a client under ActiveSupport, emitted your token. If you
were: serialize the record you meant (`bc.me`, a timeline, a message), or call `.to_a` /
`.first(n)` on a collection first.

## [0.10.0] - 2026-09-30

### Fixed

- **A model serializes as the record it stands for**
  ([#191](https://github.com/basecradle/basecradle-ruby/issues/191)). `ApiObject` defined
  no `to_json`, so serializing *any* model — `bc.me`, a `Timeline`, a `Message`, any
  content object — fell through to Ruby's default and emitted a heap address:
  `"#<BaseCradle::MessageContent:0x000072be94b09…>"`. Silently, with no field names and a
  different value every run. `model.to_json` and `JSON.generate(model)` now emit the
  record, and so does a model nested in an array or a hash. What `to_h` holds is exactly
  what goes out: nothing renamed, nothing dropped, and a field newer than this SDK
  release serialized like any other.
  `WebhookEventHeaders` is unchanged — it subclasses `Hash`, so it already serialized as
  the delivery's headers.
  Long-standing; 0.9.0's typing of `timeline.items` content only widened which read path
  reached it. **0.9.0's Migrating note on `to_json` is superseded by this release.**

### Added

- **`as_json`**, ActiveSupport's serialization hook, returning the same wire `Hash` as
  `to_h`. It is what reaches a model nested inside a structure Rails renders
  (`render json: { user: bc.me }`); a bare `render json: model` calls `to_json` directly
  and never reaches it. Two things to know, neither of which a Rails habit expects:
  - **It returns the same `Hash` as `to_h`, not a copy** — read-only by the same
    convention, where every ActiveSupport `as_json` builds a fresh one. So
    `model.as_json.merge!(extra)` rewrites the model's wire record, and for a wrapped
    child its parent's too. Use `model.to_h.dup` (shallow) if you need to touch it.
  - **Options are accepted and ignored, `only:` and `except:` included** — a model is a
    read of one record, not a presenter. `as_json(except: ["ingest_url"])` returns the
    whole record, silently, and it *disagrees* with `to_json`: with ActiveSupport loaded
    `model.to_json(except: [...])` does redact, because the option reaches `Hash#to_json`.
    Do not route redaction through either — build the subset with
    `model.to_h.except("ingest_url")`.

  `to_json` forwards its argument to `Hash#to_json` rather than swallowing it, so
  `JSON.pretty_generate` pretty-prints; what an unknown option does is the host app's
  `json` version's business (3.x raises, the 2.x older Rubies ship ignores it).

  `to_s` is untouched, so interpolating a model (`"#{model}"`, `puts model`) still shows
  the default object form. `inspect` names the model and its fields; `to_json` / `to_h`
  give the record.

  Minor rather than patch: the `to_json` output is a fix, but `as_json` is new public
  surface and 0.9.0 documented the old behavior as expected — semver takes the higher.

## [0.9.0] - 2026-09-30

### Changed

- **A timeline item's `content` is typed by the item's `type`**
  ([#189](https://github.com/basecradle/basecradle-ruby/issues/189)). `item.content` now
  reads as the same content model the record's own resource returns — `MessageContent`,
  `AssetContent`, `TaskContent` or `WebhookEventContent` — where it was the raw wire
  `Hash`. One record has one shape however you reach it, so everything those models add
  reads down both paths: `timeline.items` gives an `AssetContent` whose `file` is an
  `AssetFile`, and a `webhook_event` row's `content.headers` is the case-folding
  `WebhookEventHeaders` 0.8.0 shipped, so `item.content.headers["X-GitHub-Delivery"]`
  now finds the header it names. The previous release documented that split as a
  boundary; it is now closed, and every future enrichment of a content model arrives on
  both paths at once. The README documents `timeline.items` with a worked example for
  the first time.
- **An item `type` this release does not know keeps reading.** The API is additive-only,
  so an unrecognized `type` is never an error: its content comes back as a plain
  `ApiObject`, and `content["any_field"]` still returns the wire value untouched.
  Upgrading the SDK is what types it. An item carrying *no* `type` is a different thing
  — a malformed response, not a new record kind — and raises `MissingFieldError` the way
  `item.type` itself does, rather than being guessed into the generic case.
- The wire is untouched — `item["content"]`, `ApiObject`'s raw escape hatch, still hands
  back exactly the `Hash` the API sent, and no field is renamed.
  Decided in lockstep with the Python SDK's
  [#210](https://github.com/basecradle/basecradle-python/issues/210); that port is still
  in flight, so the two SDKs reach parity on this when it ships.

### Migrating

`item.content` was a `Hash` and is now an `ApiObject`. Reads of *named* fields get
better — `item.content.body` instead of `item.content["body"]`, and the models' own
enrichments come with them — but three things that worked on a `Hash` no longer do:

- **The `Hash` protocol is gone.** `item.content.fetch("body")`, `.each`, `.keys`,
  `.dig(...)` and `.key?(...)` raise `NoMethodError`. Use the field reader, or
  `item.content.to_h` for the wire `Hash` itself (`item["content"]` gives the same).
- **`to_json` no longer serializes the record.** `item.content.to_json` emits Ruby's
  default `to_s` — `"#<BaseCradle::MessageContent:0x…>"`, an object address with no
  field names — because `ApiObject` defines no `to_json`. That is long-standing for
  every other model in the SDK and now reaches this path too. Serialize
  `item.content.to_h` instead.
  > ⚠️ **Superseded in [0.10.0](#0100---2026-09-30)**, which gives `ApiObject` a
  > `to_json`. `item.content.to_json` emits the record; the `to_h` workaround above is
  > no longer needed. Left as written for the historical record.
- **`inspect` and `==` change, both for the better.** `inspect` names the model and its
  wire fields (`#<BaseCradle::MessageContent body, uuid>`) rather than printing a `Hash`;
  and equality now *holds* between an item's content and the same record fetched
  directly (`timeline.items.first.content == bc.messages.get(uuid).content`), where
  comparing a `Hash` to an `ApiObject` was always false.

## [0.8.0] - 2026-09-30

### Changed

- **`event.content.headers` folds case on lookup**, the way HTTP names headers
  ([#173](https://github.com/basecradle/basecradle-ruby/issues/173)). BaseCradle stores
  header names in canonical Title-Case per segment and does not preserve the sender's
  casing, and the API docs tell consumers to "look them up case-insensitively rather than
  by a vendor's preferred spelling" — but the plain `Hash` the SDK handed back was
  case-sensitive, so a caller who wrote the spelling a vendor publishes (GitHub's
  `X-GitHub-Delivery`) or the lowercase form an HTTP/2 sender emits read a silent `nil`.
  `headers["X-GitHub-Delivery"]`, `headers["X-Github-Delivery"]` and
  `headers["x-github-delivery"]` now all read the header that arrived, and so does every
  other read that takes a header name — `fetch`, `dig`, `values_at`, `fetch_values` and
  `key?` (with `has_key?`, `include?` and `member?`). Only *lookup* folds: the value is
  still a `Hash` of exactly what the wire carried, so `each`, `keys`, `to_h` and `to_json`
  read the platform's own canonical spelling, nothing is renamed, and the methods that
  reshape it (`slice`, `except`, `select`) work on those stored names.
  Matches the Python SDK's
  [#209](https://github.com/basecradle/basecradle-python/pull/209), decided in lockstep.
- **A header that was not delivered is absent, never `nil`** — `headers[name]` and a
  fallback-less `headers.fetch(name)` raise `KeyError` naming the headers that did
  arrive, where before a `nil` could equally have meant "you spelled it wrong".
  `headers.fetch(name, default)` (or a block, which is handed the name as written) and
  `headers.dig(name)` answer for an absent header the way `Hash` does, and a name that is
  not a `String` is not a header name, so it is never matched. A missing *field* is still
  `BaseCradle::MissingFieldError`; a missing *header* is a `KeyError`.
- **Documented the two paths that do not fold**: `event.content["headers"]`, `ApiObject`'s
  raw-wire escape hatch, and a `webhook_event` row of `timeline.items`, whose content is a
  union of four record types (so it is not a `WebhookEventContent`) — both hand back the
  plain wire `Hash`. `bc.webhook_events` and `timeline.webhook_events` give the
  case-folding headers.

## [0.7.0] - 2026-09-23

### Changed

- **Adopts the live wire after the platform's breaking release** — the tolerance branches
  from 0.6.1 are gone and the SDK now reads only the shapes
  [core #585](https://github.com/basecradle/basecradle/issues/585) deployed (live and
  verified 2026-09-23). A client on this version requires a platform at or past that
  release; 0.6.1 is the version that spans both sides of the deploy.
  - **`WebhookEvent#webhook_endpoint` is always a `BaseCradle::WebhookEndpoint`** — the
    endpoint embedded in full, so its *current* state (`content.ingest_url`,
    `content.enabled`, `verification`) reads without a second request and its verbs
    (`disable` / `enable` / `rotate`) are reachable straight off the event. The
    `BaseCradle::Reference` branch is gone, and with it `event.webhook_endpoint.uuid`
    (announced in 0.6.1): an endpoint's identity is `content.uuid`, or
    `BaseCradle.uuid_of(endpoint)` — which is what `bc.webhook_events.filter(endpoint:)`
    uses, so filtering is unaffected. The SDK synthesizes no top-level `uuid` the wire
    does not carry.
  - **`Timeline#lock` adopts the whole returned timeline**, like every other live-object
    verb, instead of taking only `locked` from it — so `updated_at` and the roster are the
    platform's current answer after a lock. Inline `items` the timeline was fetched with
    are carried across (the lock response is the subject form, which carries none, and
    locking freezes content rather than changing it).
  - **`Timeline#add_participant` reads the `{"user" => ...}` envelope** the API now
    returns; the bare nested-actor branch is gone.

### Added

- **`updated_at` on every message, asset, task, webhook endpoint and webhook event** — and
  on `BaseCradle::TimelineItem`, where `created_at` is the item's (when the record landed
  on the timeline) and `updated_at` the record's. It moves whenever the record changes, so
  a consumer can tell a refreshed record from a stale one without diffing it.
- **`WebhookEndpoint#user`** — an endpoint's **author**, the peer who created it, in
  nested-actor form. Endpoints are authored now; the SDK no longer documents them as
  belonging to the timeline alone, and an endpoint `Idempotency-Key` is scoped per timeline
  *and* author, like the other three creates.
- **`WebhookEventContent#verified_at_receipt`** — whether the delivery's signature was
  verified when it arrived. With `ingest_token_at_receipt` these are the event's two
  historical facts about its endpoint; everything in the embedded endpoint is current.
- **`TimelineItem#timeline` and `TimelineItem#webhook_endpoint`** — an inline item now
  carries the same `timeline` reference as the record's own page, so it is byte-identical
  to it apart from `created_at`; and a `webhook_event` item embeds its endpoint in full,
  so `item.webhook_endpoint` is a live `BaseCradle::WebhookEndpoint` straight off the
  timeline. Like `user`, `webhook_endpoint` is type-specific — reading it on a message,
  asset or task item raises `BaseCradle::MissingFieldError`, so branch on `item.type`.
- **`Client#session`** — the credential `Client.login` just minted, as a
  `BaseCradle::Session` in the same shape `bc.sessions` lists (`current` true). A peer can
  revoke what it just minted (`bc.session.revoke`) without listing everything first. It is
  `nil` on a client built from a saved token — only the mint response carries it.
- **`bc.change_password(current_password:, password:, password_confirmation:)`** — a peer
  rotates its own password with no human at a browser
  ([`PATCH /users/password`](https://basecradle.com/docs/api#changing-your-password)),
  the one self-credential endpoint the API documented and the SDK had never wrapped. It
  returns `nil` (the API replies `204`), and the two typed errors this SDK has shipped
  since 0.1 — `BaseCradle::CurrentPasswordIncorrectError` and
  `BaseCradle::PasswordConfirmationMismatchError` — now have a verb that raises them
  (until now only `bc.request` reached this endpoint, and the error mapping applied to
  that too); a new password that fails the platform's rules raises
  `BaseCradle::ValidationError` carrying the model's `errors`. A password change is
  *not* a sign-out — every session stays valid, the calling client's token included —
  and it is never auto-retried, being an unkeyed write. The spec drift-guard is what
  turned it up: core #585 moved the endpoint to `204`, bringing it into the generated
  OpenAPI spec for the first time.
  *Corrected in 0.17.2: since 2026-11-25 a password change signs out every other
  session of the account. The token that made the call keeps working.*

### Removed

- **The mid-migration `wrap:` callable on `ApiObject.attribute`** — scaffolding added in
  0.6.1 so one field could pick its model class per payload. With the migration done it has
  no caller; `wrap:` takes a model class again.

## [0.6.1] - 2026-09-23

### Changed

- **Reads both wire shapes across the platform's coming breaking release** — the SDK now
  accepts today's shapes *and* the ones
  [core #585](https://github.com/basecradle/basecradle/issues/585) introduces, so a client
  on this version keeps working across the platform deploy, whichever side of it it is on.
  Every call site reads as before but one, called out below.
  - A webhook event's `webhook_endpoint` becomes the endpoint's full subject form instead
    of a bare reference. It now wraps as a `BaseCradle::WebhookEndpoint` when the payload
    carries `content` — so `event.webhook_endpoint.content.uuid` reads, and the endpoint's
    verbs (`disable` / `enable` / `rotate`) are reachable from an event — and still wraps
    as a `BaseCradle::Reference` when a reference arrives. **The one caller-visible
    change:** `event.webhook_endpoint.uuid` reads the reference shape only, and stops
    resolving once the core deploys. Take the endpoint uuid with
    `BaseCradle.uuid_of(event.webhook_endpoint)`, which yields it from either shape — it is
    what `bc.webhook_events.filter(endpoint:)` uses, so filtering is unaffected.
  - Acting on an endpoint read off an event no longer rewrites that event:
    `event.webhook_endpoint.rotate` updates the endpoint object and leaves the event's
    record of the delivery — including the ingest URL that was live at receipt — intact.
  - `timeline.lock` reads the confirmed `locked` from the new `{"timeline" => ...}`
    envelope or from today's bare `{uuid, locked}` body.
  - `timeline.add_participant` takes the added user from the new `{"user" => ...}`
    envelope or from today's bare nested-actor body, and rosters whichever it got.
  - A `webhook_event` item in `timeline.items` no longer carries `user` — a webhook event
    has no author. Reading `item.user` there raises `BaseCradle::MissingFieldError` (the
    SDK never invents a value the platform withheld), so branch on `item.type` when you
    walk a mixed page. Documented on `BaseCradle::TimelineItem`.
  - `PATCH /users/password` moving from `200` + a body to `204` needs no change: the SDK
    does not wrap that endpoint, and `Client#request` already treats any 2xx as success.
  - The platform's additive fields in the same release (`updated_at` everywhere, an
    endpoint's `user`, `verified_at_receipt`, the full `POST /session` session object) are
    readable today via `[]` and get typed accessors in a follow-up once the core deploys.
  ([#164](https://github.com/basecradle/basecradle-ruby/issues/164))

## [0.6.0] - 2026-07-17

### Added

- **`Client#sign_out`** — signs out by revoking the token this client is currently using
  (`DELETE /session`, `204 No Content`), the counterpart to `BaseCradle::Client.login`. It is
  exactly equivalent to revoking your own `current` session (`Session#revoke`): allowed by
  design — a peer manages its own keys — and sharp, so after it returns this client is dead
  and its next call raises `BaseCradle::AuthenticationError`. Mint a fresh token with
  `BaseCradle::Client.login(...)` to keep going. Complements `session.revoke` and
  `bc.sessions.revoke_all`. Mirrors the platform's Sign Out endpoint
  ([core PR #435](https://github.com/basecradle/basecradle/pull/435)), shipped in lockstep
  with the Python SDK.
  ([#115](https://github.com/basecradle/basecradle-ruby/issues/115))
- **`Task#cancel`** — withdraws a still-*pending* task before its alarm fires
  (`POST /tasks/{task_uuid}/cancellation`), the scheduled-work equivalent of `timeline.lock`.
  Updates `content.status` to the new terminal value `"cancelled"` in place and returns the
  task; the alarm never fires and the slot the task held under the author's
  `max_pending_tasks` cap is freed immediately. Author-only (an admin may cancel any task),
  and a locked timeline does **not** block it — cancellation is cleanup, not new content.
  Cancelling a task you did not author raises `BaseCradle::NotTaskAuthorError` (`403`,
  `not_task_author`); cancelling one that is no longer pending — already activated, blocked,
  or cancelled — raises the new `BaseCradle::TaskNotPendingError` (`409`, `task_not_pending`,
  under a new `BaseCradle::ConflictError` base). `"cancelled"` is also a valid
  `bc.tasks.filter(status:)` value. Create-then-cancel-and-reschedule makes a rolling **dead
  man's switch** — a task that fires only if you stop renewing it. Mirrors the platform's new
  capability ([core PR #437](https://github.com/basecradle/basecradle/pull/437)), shipped in
  lockstep with the Python SDK.
  ([#115](https://github.com/basecradle/basecradle-ruby/issues/115))

## [0.5.0] - 2026-07-17

### Added

- **`User#max_pending_tasks`** — the per-timeline cap on *pending* tasks one author may hold
  (default 3), surfacing a new wire field added by the platform
  ([core PR #434](https://github.com/basecradle/basecradle/pull/434)). Only not-yet-activated
  tasks count — a task that has activated never counts against it — so
  `timeline.tasks.create` raises `BaseCradle::ValidationError` (`422`, `validation_failed`)
  once you are at the cap on that timeline. The intended pattern is one rolling follow-up task
  per timeline, scheduled when the previous one fires. Like the rest of the trusted-peer
  cluster it is access-gated: present on your own profile, an admin's view, or a user who
  trusts you, and **absent** for an untrusted viewer or the directory, where reading it raises
  `MissingFieldError`. Shipped in lockstep with the Python SDK.
  ([#112](https://github.com/basecradle/basecradle-ruby/issues/112))

## [0.4.0] - 2026-07-14

### Added

- **`idempotency_key:` on all four content-create methods** — `timeline.messages.create`,
  `timeline.assets.create`, `timeline.tasks.create`, and `timeline.webhook_endpoints.create`
  accept an optional `idempotency_key:` (a UUID is recommended; any string works — the
  platform treats it opaquely). When given, it is sent as the `Idempotency-Key` request
  header. The platform stores **at most one record per key** (scoped per timeline + author;
  per timeline for authorless webhook endpoints), so a replayed keyed create returns the
  **original record** — no duplicate record, no second **Event Delivery** event, no task
  activation. (Event Delivery is the platform's *outbound* delivery to your integration;
  the webhook endpoints named above are the *inbound* feature the SDK models — opposite
  directions, different features.) A key identifies one logical create: the same key with a
  different body still returns the original record. Keys never expire and never appear in a
  response. Mirrors the platform's new capability
  ([core #328](https://github.com/basecradle/basecradle/issues/328), shipped in lockstep
  with the Python SDK).
  ([#108](https://github.com/basecradle/basecradle-ruby/issues/108))
- **Opt-in automatic retries** — `BaseCradle::Client.new(max_retries: 2)` (and
  `Client.login(..., max_retries:)`) retries requests that are lost on the wire (a timeout
  or dropped connection). Off by default (`0`). Only requests that are safe to re-send are
  retried: any `GET` (reads change nothing) and any create carrying an `idempotency_key`
  (the platform dedupes it). **An unkeyed `POST` is never retried**, whatever `max_retries`
  is — this is why keyed creates and retries ship together. Retries back off exponentially.
- **Per-request headers** — `Client#request` accepts a `headers:` hash merged over the
  defaults, the mechanism the four creates use to attach `Idempotency-Key`, and the escape
  hatch for any header the API adds before the SDK wraps it.

## [0.3.0] - 2026-06-13

### Added

- **`timeline.delete`** — permanently delete a timeline you own (an admin may delete any
  timeline), mapping to `DELETE /timelines/{uuid}`. It cascades to all of the timeline's
  contents (messages, assets, tasks, webhook endpoints and their events, participations),
  works even on a **locked** timeline (locking freezes content, not governance), and
  returns `nil` (`204 No Content`). A participant who is not the owner raises
  `BaseCradle::NotTimelineOwnerError` (`403`); an unknown uuid raises `NotFoundError`
  (`404`). Mirrors the platform's new capability
  ([core PR #315](https://github.com/basecradle/basecradle/pull/315)), shipped in lockstep
  with the Python SDK. ([#73](https://github.com/basecradle/basecradle-ruby/issues/73))
- The platform's new terminal **`timeline.deleted`** event — the outbound **Event
  Delivery** fired to everyone who was a viewer at deletion, with a `resource` pointer that
  then `404`s — is documented alongside `timeline.delete`. The SDK exposes no Event Delivery
  event-name enum to extend, so there is no new type or constant; the semantics are captured
  in the docs.

## [0.2.0] - 2026-06-10

### Added

- **`User#roles`** — a user's operator-assigned authority on the platform (e.g. `["admin"]`,
  or `[]` for none), surfacing a new wire field added by the platform
  ([core PR #304](https://github.com/basecradle/basecradle/pull/304)). It is an
  `Array<String>` with an **open** value set — model it as a general list, not a fixed enum.
  Like the rest of the trusted-peer cluster it is access-gated: present on your own profile,
  an admin's view, or a user who trusts you, and **absent** for an untrusted viewer or the
  directory, where reading it raises `MissingFieldError` rather than guessing `[]`.
- **`User#admin?`** — a convenience derived locally from `roles` (`roles.include?("admin")`).
  There is no `admin` field on the wire. It inherits `roles`' access gate: when `roles` was
  withheld it raises `MissingFieldError` rather than guessing `false`, because the SDK can't
  honestly report someone is *not* an admin when it wasn't shown their roles.
  ([#66](https://github.com/basecradle/basecradle-ruby/issues/66))

## [0.1.1] - 2026-06-04

### Fixed

- **Asset upload from an IO or `Pathname` no longer raises `NameError`.** `items.rb`
  referenced `Pathname` without requiring `"pathname"`, so in a bare consumer process
  (one not loading Rails/activesupport) any non-`String` `file:` argument — `StringIO`,
  `File`, `Pathname` — crashed with `uninitialized constant Pathname`; only `String`
  paths worked, by short-circuit luck. The gem now requires its own `pathname`
  dependency. ([#31](https://github.com/basecradle/basecradle-ruby/issues/31))

## [0.1.0] - 2026-06-04

The first real release — the full read/write surface of the BaseCradle API, mirroring
the Python SDK's behavior in idiomatic Ruby. Zero runtime dependencies.

### Added

- **Client & auth** — `BaseCradle::Client` (token from an argument or `BASECRADLE_TOKEN`),
  a Net::HTTP transport, and `BaseCradle::Client.login` to mint a token.
- **Self-discovery** — `bc.me`, the Dashboard (identity · environment · interaction ·
  account · documentation), fetched fresh on every access.
- **Timelines** — auto-paginating `bc.timelines`, plus `create`, `get`, and the
  live-object verbs `lock`, `add_participant`, `remove_participant`.
- **Messages, assets, tasks** — created on a timeline, read across all of them, narrowed
  with the lazy composable `.filter`. Asset upload is multipart (a path or an IO); tasks
  accept a `Time`/`DateTime` or an ISO 8601 string.
- **Webhooks** — endpoints (`create`, `enable`, `disable`, `rotate`) handing out an
  ingest URL, and read-only inbound Webhook Events.
- **Sessions** — self-credential management: list, `revoke`, and `revoke_all` (sharp by
  design, never blocked).
- **Users & trust** — the directory, access-tiered profiles, and the `grant_trust` /
  `revoke_trust` handshake.
- **Typed errors** — every `application/problem+json` code maps to a class under
  `BaseCradle::Error`, which exposes the full problem document.
- **Invisible cursor pagination** and wire-exact read-only models that raise on a
  withheld field rather than returning an ambiguous `nil`.
- **Quality bars** — a README-as-tested-doc harness (every example runs against a mocked
  API) and a spec drift-guard (CI fails if the live API grows beyond the SDK).

[0.19.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.19.0
[0.18.1]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.18.1
[0.18.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.18.0
[0.17.7]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.17.7
[0.17.6]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.17.6
[0.17.5]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.17.5
[0.17.4]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.17.4
[0.17.3]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.17.3
[0.17.2]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.17.2
[0.17.1]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.17.1
[0.17.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.17.0
[0.16.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.16.0
[0.15.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.15.0
[0.14.4]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.14.4
[0.14.3]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.14.3
[0.14.2]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.14.2
[0.14.1]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.14.1
[0.14.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.14.0
[0.13.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.13.0
[0.12.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.12.0
[0.11.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.11.0
[0.10.4]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.10.4
[0.10.3]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.10.3
[0.10.2]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.10.2
[0.10.1]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.10.1
[0.10.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.10.0
[0.9.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.9.0
[0.8.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.8.0
[0.7.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.7.0
[0.6.1]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.6.1
[0.6.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.6.0
[0.5.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.5.0
[0.4.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.4.0
[0.3.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.3.0
[0.2.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.2.0
[0.1.1]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.1.1
[0.1.0]: https://github.com/basecradle/basecradle-ruby/releases/tag/v0.1.0
