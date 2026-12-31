# frozen_string_literal: true

module BaseCradle
  # Root of every exception this SDK raises. Rescue +BaseCradle::Error+ to catch
  # everything.
  #
  # For errors that came from an API response, the problem document is exposed:
  # +status+, +code+, +title+, +detail+, +instance+, and +problem+ (the full parsed
  # document). For errors that never reached the API (missing token, connection
  # failure), those are +nil+.
  class Error < StandardError
    attr_reader :status, :code, :title, :detail, :instance, :problem

    def initialize(message = nil, status: nil, code: nil, title: nil, detail: nil, instance: nil,
                   problem: nil)
      super(message)
      @status = status
      @code = code
      @title = title
      @detail = detail
      @instance = instance
      @problem = problem
    end
  end

  # No token was provided and BASECRADLE_TOKEN is not set.
  class MissingTokenError < Error; end

  # A model field was accessed that the API did not return (access-gated, or not part of
  # this response form). The SDK raises rather than return an ambiguous nil.
  class MissingFieldError < Error; end

  # A Client or a collection resource was serialized — +to_json+ / +as_json+,
  # +Marshal.dump+, or +to_yaml+ / +YAML.dump+. Neither is a record: a Client holds your
  # bearer token, and a collection is a lazy query that holds the client and would page
  # the whole API from inside your renderer. The SDK refuses loudly rather than emit a
  # credential or a heap address — see BaseCradle::NotSerializable.
  #
  # It is also how a caller who serialized *neither* gets here: +Marshal+ and Psych
  # recurse, so dumping a model reaches the client it holds and raises this, naming
  # BaseCradle::Client. Dump the record's own data, +model.to_h+, which holds no client.
  class NotSerializableError < Error; end

  # The request never got an API response (DNS failure, refused connection, timeout).
  # The underlying exception is preserved as +cause+.
  class APIConnectionError < Error; end

  # Step 2 of an asset upload failed: sending the file's bytes to storage (see
  # BaseCradle::DirectUpload). +status+ is the HTTP status storage answered with, or +nil+
  # when storage never answered (the lost connection is +cause+). The message names the
  # step and the status, never the storage URL, which is a credential, and never storage's
  # response body, which can echo the signed request. No asset was created.
  #
  # It is an APIConnectionError, because the request it describes got no API response, so
  # code that rescues APIConnectionError around an asset create rescues this one too. A
  # refusal is one as well: a +status+ means storage answered, and sending the same thing
  # again will most likely be refused again.
  class StorageUploadError < APIConnectionError; end

  # --- 401: authentication ---------------------------------------------------------------

  # Authentication failed (HTTP 401).
  class AuthenticationError < Error; end

  # +unauthorized+ — the Bearer token is missing or invalid.
  class UnauthorizedError < AuthenticationError; end

  # +invalid_credentials+ — sign-in failed: the email address or password is wrong.
  class InvalidCredentialsError < AuthenticationError; end

  # +invalid_signature+ — webhook ingest: the delivery did not prove it holds the
  # endpoint's secret. Its signature (or, under "shared_secret_header", its secret header)
  # is missing or does not match, or a signed timestamp is more than five minutes from now,
  # or, under "sns", the message is not from the endpoint's topic.
  class InvalidSignatureError < AuthenticationError; end

  # --- 403: account / permissions --------------------------------------------------------

  # +account_suspended+ — credentials were valid but the account is suspended.
  class AccountSuspendedError < Error; end

  # Authenticated but not allowed (HTTP 403).
  class ForbiddenError < Error; end

  # +not_a_viewer+ — you are not a viewer (owner or participant) of the timeline.
  class NotAViewerError < ForbiddenError; end

  # +not_timeline_owner+ — the action requires being the timeline's owner.
  class NotTimelineOwnerError < ForbiddenError; end

  # +timeline_locked+ — the timeline is locked and not accepting new content.
  class TimelineLockedError < ForbiddenError; end

  # +not_task_author+ — the action (e.g. cancelling a task) requires being the task's
  # author (an admin may act on any task).
  class NotTaskAuthorError < ForbiddenError; end

  # +not_an_admin+ — the surface is admin-only (contact messages and notes), or the request
  # used something only an admin may send (a message's +handling+).
  class NotAnAdminError < ForbiddenError; end

  # --- 404 --------------------------------------------------------------------------------

  # +not_found+ — no record exists for the given UUID (or it is hidden from you).
  class NotFoundError < Error; end

  # --- 409: conflict with the resource's current state -----------------------------------

  # The request conflicts with the resource's current state (HTTP 409).
  class ConflictError < Error; end

  # +task_not_pending+ — the task cannot be cancelled because it is no longer pending: it
  # has already activated, was blocked, or was already cancelled.
  class TaskNotPendingError < ConflictError; end

  # --- 422: validation --------------------------------------------------------------------

  # A submitted record failed validation (HTTP 422). +errors+ maps attribute name to a
  # list of messages (empty when the API sent none).
  class ValidationError < Error
    attr_reader :errors

    def initialize(message = nil, errors: nil, **kwargs)
      super(message, **kwargs)
      @errors = errors || {}
    end
  end

  # +current_password_incorrect+ — password change: the current password is incorrect.
  class CurrentPasswordIncorrectError < ValidationError; end

  # +password_confirmation_mismatch+ — the new password and its confirmation differ.
  class PasswordConfirmationMismatchError < ValidationError; end

  # --- 429 --------------------------------------------------------------------------------

  # +rate_limited+ — too many requests in the window. +retry_after+ is the number of
  # seconds to wait (from the +Retry-After+ header), or +nil+ if the header was absent.
  class RateLimitedError < Error
    attr_reader :retry_after

    def initialize(message = nil, retry_after: nil, **kwargs)
      super(message, **kwargs)
      @retry_after = retry_after
    end
  end

  # --- 400: malformed requests ------------------------------------------------------------

  # The request was malformed (HTTP 400).
  class InvalidRequestError < Error; end

  # +invalid_cursor+ — the +before+ pagination cursor is not one a list could have returned:
  # not a valid record UUID, or, in the user directory (whose cursor is a handle), not a
  # plain string.
  class InvalidCursorError < InvalidRequestError; end

  # +invalid_filter+ — a list filter value is malformed.
  class InvalidFilterError < InvalidRequestError; end

  # +invalid_parameter+ — a parameter (in the path, the query string or the body, a name or
  # a value) holds a NUL character, which no text field can store. Nothing was read or
  # written.
  class InvalidParameterError < InvalidRequestError; end

  # --- webhook ingest ----------------------------------------------------------------------

  # +endpoint_disabled+ — webhook ingest: the endpoint is not accepting deliveries.
  class EndpointDisabledError < Error; end

  # +payload_too_large+ — webhook ingest: the request body exceeds the maximum size.
  class PayloadTooLargeError < Error; end

  # +binary_payload+ — webhook ingest: the request body is not UTF-8 text (HTTP 415).
  class BinaryPayloadError < Error; end

  # +service_unavailable+ — webhook ingest: the delivery could not be verified right now,
  # because the sender's own certificate could not be fetched (Amazon SNS's) or its
  # handshake could not be completed (HTTP 503). Nothing was stored; the sender sends it
  # again. It is an answer to a *sender*: no call this SDK makes receives it today.
  class ServiceUnavailableError < Error; end

  # --- the code => class registry ----------------------------------------------------------

  # Every API error is an RFC 9457 application/problem+json document with a stable,
  # machine-readable +code+. Each code maps to its own exception class.
  CODE_TO_ERROR = {
    "unauthorized" => UnauthorizedError,
    "invalid_credentials" => InvalidCredentialsError,
    "invalid_signature" => InvalidSignatureError,
    "account_suspended" => AccountSuspendedError,
    "not_a_viewer" => NotAViewerError,
    "not_timeline_owner" => NotTimelineOwnerError,
    "timeline_locked" => TimelineLockedError,
    "not_task_author" => NotTaskAuthorError,
    "not_an_admin" => NotAnAdminError,
    "not_found" => NotFoundError,
    "task_not_pending" => TaskNotPendingError,
    "validation_failed" => ValidationError,
    "current_password_incorrect" => CurrentPasswordIncorrectError,
    "password_confirmation_mismatch" => PasswordConfirmationMismatchError,
    "rate_limited" => RateLimitedError,
    "invalid_cursor" => InvalidCursorError,
    "invalid_filter" => InvalidFilterError,
    "invalid_parameter" => InvalidParameterError,
    "endpoint_disabled" => EndpointDisabledError,
    "payload_too_large" => PayloadTooLargeError,
    "binary_payload" => BinaryPayloadError,
    "service_unavailable" => ServiceUnavailableError
  }.freeze

  class Error
    # Build the right exception for a non-2xx API response.
    #
    # +problem+ is the parsed problem+json document (a Hash) or +nil+. Unknown codes
    # fall back to +BaseCradle::Error+ (the API is additive-only; a new error code must
    # never crash the SDK), and non-problem+json bodies produce a bare +Error+ carrying
    # just the HTTP status.
    def self.from_response(status:, problem:, retry_after: nil)
      unless problem.is_a?(Hash) && problem.key?("code")
        return new("API request failed with HTTP #{status}", status: status,
                                                              problem: problem.is_a?(Hash) ? problem : nil)
      end

      code = problem["code"]
      detail = problem["detail"]
      title = problem["title"]
      message = detail || title || "API request failed with HTTP #{status}"
      common = {
        status: problem.fetch("status", status),
        code: code,
        title: title,
        detail: detail,
        instance: problem["instance"],
        problem: problem
      }

      error_class = CODE_TO_ERROR.fetch(code, self)

      if error_class <= ValidationError
        error_class.new(message, errors: problem["errors"], **common)
      elsif error_class <= RateLimitedError
        error_class.new(message, retry_after: retry_after, **common)
      else
        error_class.new(message, **common)
      end
    end
  end
end
