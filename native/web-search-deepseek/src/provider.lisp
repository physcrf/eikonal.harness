;;;; provider.lisp --- the DeepSeek-backed web search provider
;;;;
;;;; Port of `packages/web/web-search-deepseek/src/provider.ts' and the wire
;;;; declarations of its `types.ts'.  DeepSeek search through an Anthropic-
;;;; compatible Messages model call with the native `web_search_20250305' server
;;;; tool.  Each search costs a model turn, but returns structured result blocks;
;;;; the absence of those blocks is an error rather than a prose-scraping
;;;; fallback.
;;;;
;;;; The wire format and the HTTP client are provider-private; nothing here uses
;;;; the `llm' seam.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The wire vocabulary is read through EIKONAL.HARNESS.UTIL.JSON's plist model
;;;;     `types.ts' declares interfaces for shapes that arrive already parsed.
;;;;     There is no parsed-JSON class here: a JSON object is a plist keyed by
;;;;     strings, an array a general vector, `null' the symbol CL:NULL, `false'
;;;;     NIL, and `true' T, so a block is read with JSON-OBJECT-FIELD rather than
;;;;     by property access.  A missing field and a field holding false are the
;;;;     same NIL, which is why every read that must tell them apart takes the
;;;;     presence second value where the original's `??' does.
;;;;   The request body is a wire plist with string keys
;;;;     `JSON.stringify(body)' over camelCase and snake_case field names is
;;;;     JSON-STRINGIFY over a plist whose keys are the wire names verbatim, so
;;;;     `max_tokens' and `max_uses' are spelled with their underscores rather
;;;;     than mapped to keywords.
;;;;   There is no asynchrony
;;;;     `resolveApiKey' and `fetch' answer promises upstream.  The credentials
;;;;     store and the HTTP transport answer synchronously here, so the provider
;;;;     is synchronous throughout and the abort signal is observed at the
;;;;     checkpoints the original already has rather than raced against a
;;;;     pending operation.  A pre-aborted call still resolves nothing and
;;;;     dispatches nothing; a resolver that aborts the caller synchronously is
;;;;     still seen as an abort before dispatch.
;;;;   The HTTP transport is an option, and the seam's own by default
;;;;     `fetch' with `redirect: "error"' becomes EIKONAL.HARNESS.UTIL.HTTP:HTTP-REQUEST,
;;;;     which sets MAX-REDIRECTS to zero, so a 3xx reaches this file as a status
;;;;     it classifies instead of following a cross-origin `Location'.  The
;;;;     request is a plist and the answer is a response plist.  The transport is
;;;;     an option rather than a platform global — the seam EIKONAL.HARNESS.LLM.LLM-DEEPSEEK
;;;;     established — so the tests can observe the request the way the
;;;;     original's `vi.stubGlobal' did.
;;;;   An abort is an ABORT-SIGNAL and its reason a condition
;;;;     `AbortSignal.reason' is EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL-REASON, which
;;;;     answers the condition the signal was aborted with.  `DOMException'
;;;;     abort detection has no counterpart: the transport cannot be interrupted,
;;;;     so there is no in-flight fetch error to classify as an abort.

(in-package #:eikonal.harness.native.web-search-deepseek)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +deepseek-provider-id+ "deepseek-official"
  :test #'equalp
  :documentation "The stable id this provider registers under.")

(alexandria:define-constant +deepseek-default-base-url+ "https://api.deepseek.com/anthropic/v1"
  :test #'equalp
  :documentation "Default auxiliary-search endpoint, including `/v1'; `/messages' is appended.

`$DEEPSEEK_SEARCH_BASE_URL' overrides it independently of the conversation
adapter's endpoint.  Both share the API key.")

(alexandria:define-constant +deepseek-default-model+ "deepseek-v4-flash"
  :test #'equalp
  :documentation "Default Anthropic-format model name, aligned with the repository's vocabulary.")

(alexandria:define-constant +deepseek-default-api-version+ "2023-06-01"
  :test #'equalp
  :documentation "Default `anthropic-version' header value.")

(alexandria:define-constant +deepseek-default-max-tokens+ 4096
  :test #'equalp
  :documentation "Default upper bound on generated tokens for the Messages request.")

(alexandria:define-constant +deepseek-default-max-uses+ 5
  :test #'equalp
  :documentation "Default maximum `web_search' server-tool uses per request.")

(alexandria:define-constant +user-agent+ "deepseek-harness/0.0.1"
  :test #'equalp
  :documentation "Attribution header sent on every request.  Bump with the package version.")

(alexandria:define-constant +messages-suffix+ "/messages"
  :test #'equalp
  :documentation "Appended to the configured base URL, which already carries `/v1'.")

(alexandria:define-constant +search-base-url-env+ "DEEPSEEK_SEARCH_BASE_URL"
  :test #'equalp
  :documentation "Auxiliary-search endpoint override, read through the launch environment.

Independent of the conversation adapter's `$DEEPSEEK_BASE_URL' and of the
protocol it selected.")

(alexandria:define-constant +default-api-key-env+ "DEEPSEEK_API_KEY"
  :test #'equalp
  :documentation "Credential reference named when the configuration states none.")

(defparameter +search-endpoint-guidance+
  (concatenate 'string
               "Search endpoint configuration is separate from chat. If that endpoint is not intended, "
               "guide the user to Settings > Plugins > Plugin configuration > Web search, where they can "
               "change and save Endpoint. If that settings page is unavailable, the user can set "
               "DEEPSEEK_SEARCH_BASE_URL or configure web-search-deepseek.baseURL to a trusted "
               "Anthropic-compatible Messages API base. Only the user should choose or change the endpoint.")
  "The recovery sentence every post-dispatch failure carries.")

;;; ---------------------------------------------------------------------------
;;; Reading the wire
;;; ---------------------------------------------------------------------------

(defun %field (object name)
  "The value NAME holds in the JSON OBJECT, or NIL when it states none."
  (nth-value 0 (json-object-field object name)))

(defun %array (value)
  "VALUE's elements when it is a JSON array, else the empty list.

A JSON array is a general vector; a string is a vector too, so the element type
is what tells them apart, exactly as EIKONAL.HARNESS.UTIL.JSON's own array test does."
  (if (and (vectorp value) (eq (array-element-type value) t))
      (coerce value 'list)
      '()))

(defun %nonempty-string (value)
  "VALUE when it is a non-empty string, else NIL.

The original spells `value !== undefined && value.length > 0' at every optional
field; this is that test in one place."
  (and (stringp value) (plusp (length value)) value))

(defun %positive-integer-p (value)
  "Whether VALUE is a positive integer, standing in for `Number.isInteger' plus a
positive bound.  A Common Lisp ratio or float is not an INTEGERP, so `1.5' is
refused the way `Number.isInteger(1.5)' is."
  (and (integerp value) (plusp value)))

(defun %parseable-url-p (value)
  "Whether VALUE is an absolute URL, standing in for `URL.canParse'.

A scheme followed by something is what an absolute URL requires; the original
delegates the rest of the grammar to the platform parser, and nothing here reads
any component of the URL beyond appending `/messages' to it."
  (and (stringp value)
       (let ((colon (position #\: value)))
         (and colon
              (plusp colon)
              (let ((scheme (subseq value 0 colon)))
                (and (plusp (length scheme))
                     (every (lambda (character)
                              (or (alpha-char-p character)
                                  (digit-char-p character)
                                  (find character "+-.")))
                            scheme)
                     (> (length value) (1+ colon))))))))

;;; ---------------------------------------------------------------------------
;;; Mapping a Messages response
;;; ---------------------------------------------------------------------------

(defun citation-snippets (blocks)
  "A URL to cited-text table built from every text block's citations.

This is the snippet source: Anthropic `web_search_result' items carry
`url'/`title'/`page_age' but typically no inline snippet — the excerpt lives in a
separate `text' block's citation, keyed by URL, first occurrence wins.

BLOCKS is the response's content array; non-text blocks are skipped."
  (let ((map (make-hash-table :test #'equal)))
    (dolist (block (%array blocks) map)
      (when (equal (%field block "type") "text")
        (dolist (cite (%array (%field block "citations")))
          (let ((url (%nonempty-string (%field cite "url")))
                (text (%nonempty-string (%field cite "cited_text"))))
            (when (and url text (not (gethash url map)))
              (setf (gethash url map) text))))))))

(defun map-anthropic-response (response)
  "Map a DeepSeek Anthropic Messages RESPONSE to a normalized search result.

Walks `web_search_tool_result' blocks for citeable `web_search_result' items,
joins each to its citation excerpt as `snippet', and dedupes by URL (a
`max_uses > 1' request can surface the same URL across searches).  The web
service owns the final `maxResults' truncation, so `truncated' is always NIL
here.

Signals WEB-ERROR `WEB_PROVIDER_ERROR' when native search produced no result
block."
  (let* ((blocks (%array (%field response "content")))
         (result-blocks (remove-if-not
                         (lambda (block)
                           (equal (%field block "type") "web_search_tool_result"))
                         blocks)))
    (when (null result-blocks)
      (error 'web-error
             :message (concatenate 'string
                                   "DeepSeek returned no web_search_tool_result blocks; "
                                   "the request may not have triggered native web search")
             :code "WEB_PROVIDER_ERROR"))
    (let ((snippets (citation-snippets (%field response "content")))
          (seen (make-hash-table :test #'equal))
          (sources '()))
      (dolist (block result-blocks)
        (dolist (item (%array (%field block "content")))
          (let ((url (%field item "url")))
            (when (and (equal (%field item "type") "web_search_result")
                       (stringp url)
                       (plusp (length url))
                       (not (gethash url seen)))
              (setf (gethash url seen) t)
              (push (make-web-search-source
                     :url url
                     :title (%nonempty-string (%field item "title"))
                     :snippet (%nonempty-string (gethash url snippets))
                     :published-at (%nonempty-string (%field item "page_age")))
                    sources)))))
      (make-web-search-result :sources (coerce (nreverse sources) 'vector)
                              :truncated nil))))

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(defun %check-aborted (signal)
  "Signal WEB-ERROR `WEB_ABORTED' when SIGNAL has already aborted.

Standing in for the original's `throwIfSearchAborted' and for the abort half of
`abortable': with no asynchrony to race, its checks are the checkpoints."
  (when (and signal (abort-signal-aborted-p signal))
    (error 'web-error
           :message "DeepSeek search aborted"
           :code "WEB_ABORTED"
           :cause (abort-signal-reason signal))))

(defun %endpoint-error (endpoint message &optional cause)
  "Signal WEB-ERROR `WEB_PROVIDER_ERROR' naming ENDPOINT and how to change it.

Every failure that occurs after request dispatch begins carries the recovery
sentence; a failure before dispatch does not."
  (error 'web-error
         :message (format nil "~a~%~%The web search request used endpoint ~s. ~a"
                          message endpoint +search-endpoint-guidance+)
         :code "WEB_PROVIDER_ERROR"
         :cause cause))

;;; ---------------------------------------------------------------------------
;;; The provider
;;; ---------------------------------------------------------------------------

(defclass deepseek-search-provider (web-search-provider)
  ((resolve-options :initarg :resolve-options :reader %resolve-options))
  (:documentation
   "The DeepSeek-backed search provider.

HTTP redirects fail as `WEB_PROVIDER_ERROR'; failures after dispatch name the
endpoint and tell the model how the user can configure it."))

(defun make-deepseek-search-provider (resolve-options)
  "Construct the provider over RESOLVE-OPTIONS.

RESOLVE-OPTIONS is a thunk answering the option plist for the NEXT operation,
snapshotted once at each operation's entry so one search never mixes two settings
sections.  A thunk rather than a value because the plugin's settings section can
change between searches, and re-registering the provider to carry a new endpoint
would make the seam's selection observable to the user as a flicker.

The option plist is `(:api-key :resolve-api-key :api-key-env :base-url :model
:api-version :max-tokens :max-uses :record-request :fetch)', which is the
original's `DeepSeekSearchProviderOptions'.  `:fetch' has no upstream
counterpart: it is the transport seam the port needs where the original calls the
platform's `fetch'."
  (make-instance 'deepseek-search-provider
                 :id +deepseek-provider-id+
                 :resolve-options resolve-options))

(defun %transport (options)
  "The transport OPTIONS names, or the seam's own when it states none."
  (or (json-object-field options :fetch) #'http-request))

(defmethod web-search-provider-available-p ((provider deepseek-search-provider))
  "Whether the provider is usable right now: a key source, a parseable endpoint,
and the two positive request limits."
  (let ((options (funcall (%resolve-options provider))))
    (and (or (plusp (length (or (json-object-field options :api-key) "")))
             (json-object-field options :resolve-api-key))
         (%parseable-url-p (json-object-field options :base-url))
         (%positive-integer-p (json-object-field options :max-tokens))
         (%positive-integer-p (json-object-field options :max-uses)))))

(defun %resolve-api-key (options signal)
  "Resolve one operation's credential, without retaining it anywhere.

OPTIONS is the caller's snapshot, so the key and the endpoint it is sent to come
from one section."
  (%check-aborted signal)
  (let ((literal (json-object-field options :api-key)))
    (when (and literal (plusp (length literal)))
      (return-from %resolve-api-key literal)))
  (let* ((resolver (json-object-field options :resolve-api-key))
         (resolved (handler-case (and resolver (funcall resolver))
                     (error (condition)
                       (error 'web-error
                              :message (format nil
                                               "DeepSeek search credential resolution failed: ~a"
                                               condition)
                              :code "WEB_PROVIDER_ERROR"
                              :cause condition)))))
    ;; A resolver that aborted the caller synchronously — the original's test
    ;; that cancellation triggered by credential resolution is observed — is an
    ;; abort, not a key.
    (%check-aborted signal)
    (when (%nonempty-string resolved)
      (return-from %resolve-api-key resolved)))
  (let ((ref (or (json-object-field options :api-key-env) +default-api-key-env+)))
    (error 'web-error
           :message (format nil
                            (concatenate 'string
                                         "DeepSeek search has no API key for ~s; store it through "
                                         "the credentials service (the web Models page writes it), "
                                         "export it in the launching environment, or set a literal "
                                         "\"apiKey\" in the web-search-deepseek config")
                            ref)
           :code "WEB_PROVIDER_CREDENTIAL_MISSING")))

(defun %request-body (options request)
  "The Anthropic Messages body for one search REQUEST.

A wire plist whose keys are the field names verbatim, so JSON-STRINGIFY writes
`max_tokens' and `max_uses' as the provider spells them."
  (list "model" (json-object-field options :model)
        "max_tokens" (json-object-field options :max-tokens)
        "messages" (vector
                    (list "role" "user"
                          "content" (vector
                                     (list "type" "text"
                                           "text" (format nil
                                                          "Perform a web search for the query: ~a"
                                                          (web-search-request-query request))))))
        "tools" (vector
                 (list "type" "web_search_20250305"
                       "name" "web_search"
                       "max_uses" (json-object-field options :max-uses)))))

(defun %error-detail (parsed)
  "The provider's own explanation of an HTTP error body, or NIL.

`WebError.error' is a string or an object with a `message'; either falls back to
a top-level `message'."
  (let* ((error (%field parsed "error"))
         (from-error (cond ((stringp error) error)
                           ((json-object-p error) (%field error "message"))
                           (t nil))))
    (or (%nonempty-string from-error)
        (%nonempty-string (%field parsed "message")))))

(defun %signal-http-error (endpoint status text)
  "Signal the refusal for a non-2xx STATUS, enriching it from TEXT when it parses.

A malformed or non-JSON error body — normal for a gateway 5xx or 429 — can only
cost a richer provider message, never the real status."
  (let ((message (format nil "DeepSeek API error (HTTP ~d)" status)))
    (handler-case
        (let ((detail (%error-detail (json-parse text))))
          (when detail
            (setf message (format nil "~a: ~a" message detail))))
      (json-error () nil))
    (%endpoint-error endpoint message)))

(defun %read-success (endpoint text)
  "Map a 2xx body to a search result, or signal the endpoint failure.

A WEB-ERROR the mapper raised keeps its own wording; anything else is reported as
an unprocessable body."
  (handler-case (map-anthropic-response (json-parse text))
    (web-error (condition)
      (%endpoint-error endpoint (harness.error.message condition) condition))
    (json-error (condition)
      (%endpoint-error
       endpoint
       (format nil "DeepSeek returned an unprocessable response body: ~a" condition)
       condition))))

(defmethod web-search-provider-search ((provider deepseek-search-provider)
                                       request &optional signal)
  "Run one search through the Anthropic-compatible Messages API."
  ;; One snapshot for the whole operation, so the key and the endpoint it is
  ;; sent to come from one settings section.
  (let* ((options (funcall (%resolve-options provider)))
         (api-key (%resolve-api-key options signal)))
    (%check-aborted signal)
    (let* ((endpoint (concatenate 'string (json-object-field options :base-url) +messages-suffix+))
           (body (%request-body options request))
           (record (json-object-field options :record-request)))
      ;; A throw here prevents dispatch, so model-visible auxiliary input cannot
      ;; escape logging.
      (when record
        (funcall record (list "endpoint" endpoint
                              "apiVersion" (json-object-field options :api-version)
                              "body" body)))
      (%check-aborted signal)
      (let ((response
              (handler-case
                  (funcall (%transport options)
                           (list :url endpoint
                                 :method :post
                                 :headers (list "x-api-key" api-key
                                                ;; Official DeepSeek expects
                                                ;; `x-api-key'; an
                                                ;; Anthropic-compatible proxy may
                                                ;; expect `Authorization: Bearer'
                                                ;; — send both so either resolves.
                                                "authorization"
                                                (concatenate 'string "Bearer " api-key)
                                                "anthropic-version"
                                                (json-object-field options :api-version)
                                                "content-type" "application/json"
                                                "accept" "application/json"
                                                "user-agent" +user-agent+)
                                 :body (json-stringify body)))
                (error (condition)
                  ;; The original's abort check inside the fetch catch: an
                  ;; in-flight abort is cancellation, not a provider failure.
                  (%check-aborted signal)
                  (%endpoint-error
                   endpoint
                   (format nil "DeepSeek search request failed: ~a" condition)
                   condition)))))
        (%check-aborted signal)
        (let ((status (json-object-field response :status)))
          (if (and (integerp status) (<= 200 status) (< status 300))
              (%read-success endpoint (json-object-field response :body))
              (%signal-http-error endpoint status (json-object-field response :body))))))))
