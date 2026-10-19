;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of the four specs beside `web-search-deepseek': `deepseek.spec.ts',
;;;; `egress.spec.ts', `redirect.spec.ts', and `settings.spec.ts'.  The cases
;;;; follow the original's groups: response mapping, availability, request
;;;; mapping, settings changes mid-search, error handling, and plugin
;;;; registration.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The transport is a fixture, not a stubbed global
;;;;     `vi.stubGlobal('fetch', …)' becomes an option the provider carries, so
;;;;     the port observes the same request plist EIKONAL.HARNESS.UTIL.HTTP would send.  The
;;;;     one thing a stub cannot prove is that a redirect is not followed; that
;;;;     is the transport's own guarantee and EIKONAL.HARNESS.UTIL.HTTP's suite asserts it
;;;;     (`a-redirect-is-answered-rather-than-followed'), so the case here only
;;;;     checks that this file classifies the 3xx answer as a provider error.
;;;;   Execution is synchronous
;;;;     `await expect(…).rejects' becomes a call that either answers or signals;
;;;;     SIGNALLED-ERROR and SIGNALS-CODE are the two helpers every failure case
;;;;     reads.  Neither the async race in `abortable' nor the abort-detection
;;;;     of `DOMException' has a counterpart, so the cases that could only exist
;;;;     while an operation was pending — an uncooperative resolver that never
;;;;     settles, an abort during body parse — are not ported.  Their observed
;;;;     contracts survive: a pre-aborted call resolves and dispatches nothing,
;;;;     a resolver that aborts synchronously is an abort before dispatch, and a
;;;;     transport failure under an aborted signal is cancellation.
;;;;   Messages name the condition the way this port renders it
;;;;     `String(error)' prefixes `Error: ' in JavaScript, so the original's
;;;;     resolver-failure message reads `…failed: Error: credential backend
;;;;     failed'.  A Common Lisp condition renders without that prefix, so the
;;;;     case asserts the port's own wording.
;;;;   The egress case is not ported
;;;;     `installProxyFromEnvironment' has no counterpart here; the transport is
;;;;     EIKONAL.HARNESS.UTIL.HTTP, whose proxy behavior belongs to its own suite.  The
;;;;     credential-rotation case is not ported either, because the local
;;;;     credential provider (`credentials-local') is not yet in this checkout.
;;;;   A window frame from a second context is not ported
;;;;     The original has one `settings.spec.ts' case per layer; the composition
;;;;     entry, a stored value, a detached provider, and an unloaded plugin are
;;;;     all covered here through the section's own lifecycle.

(in-package #:eikonal.harness.web.web-search-deepseek/tests)

(def-suite web-search-deepseek-suite
  :description "The DeepSeek web search provider: response mapping, availability, request mapping, and refusal.")

(in-suite web-search-deepseek-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signalled-error (thunk)
  "The condition THUNK signalled, or NIL when it answered."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signals-code (expected thunk)
  "Whether THUNK signalled a HARNESS-ERROR carrying the code EXPECTED."
  (let ((condition (signalled-error thunk)))
    (and condition
         (typep condition 'eikonal.harness.web.web:web-error)
         (equal (harness-error-code condition) expected))))

(defun signals-message (expected thunk)
  "Whether THUNK signalled a harness error whose message contains EXPECTED."
  (let ((condition (signalled-error thunk)))
    (and condition
         (typep condition 'eikonal.harness.web.web:web-error)
         (let ((message (harness-error-message condition)))
           (and message (search expected message))))))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defvar *requests* '()
  "The requests the recording transport has been handed, most recent first.")

(defun reset-requests () (setf *requests* '()))

(defun recording-transport (response)
  "A transport answering RESPONSE and pushing each request onto *REQUESTS*."
  (lambda (request) (push request *requests*) response))

(defun failing-transport (condition)
  "A transport signalling CONDITION instead of answering."
  (lambda (request) (declare (ignore request)) (error condition)))

(defun last-request () (first *requests*))

(defun header-value (headers name)
  "The value of NAME in the seam's header plist, or NIL."
  (loop for (key value) on headers by #'cddr
        when (string-equal key name) return value))

(defun json-response (body &optional (status 200))
  "A response plist carrying BODY as a JSON body with STATUS."
  (list :status status :headers '("content-type" "application/json") :body body))

(defparameter *options*
  '(:api-key "ds-key"
    :base-url "https://api.deepseek.test/anthropic/v1"
    :model "deepseek-chat"
    :api-version "2023-06-01"
    :max-tokens 4096
    :max-uses 5)
  "The options every provider fixture is built over.")

(defun options (&rest overrides)
  "The fixture options with OVERRIDES applied."
  (let ((result (copy-list *options*)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf result key) value))
    result))

(defun provider (&rest overrides)
  "A provider over the fixture options, with OVERRIDES applied."
  (let ((opts (apply #'options overrides)))
    (make-deepseek-search-provider (lambda () opts))))

(defun run-search (&key (query "q") signal (provider (provider)))
  "Run one search through PROVIDER."
  (web-search-provider-search provider (make-web-search-request :query query) signal))

(defun search-response ()
  "A parsed response with one result block plus a text block carrying a snippet."
  (list "content"
        (vector
         (list "type" "text"
               "text" "Here is what I found."
               "citations" (vector (list "type" "web_search_result_location"
                                         "url" "https://a.test"
                                         "cited_text" "excerpt for A")))
         (list "type" "web_search_tool_result"
               "content" (vector (list "type" "web_search_result"
                                       "url" "https://a.test"
                                       "title" "A"
                                       "page_age" "2026-02-02")
                                 (list "type" "web_search_result"
                                       "url" "https://b.test"
                                       "title" "B"))))))

(defun success-response ()
  "The transport response carrying SEARCH-RESPONSE as its JSON body."
  (json-response (json-stringify (search-response))))

(defun expected-body (&key (query "hello") (model "deepseek-chat")
                           (max-tokens 4096) (max-uses 5))
  "The Messages body the provider is expected to send."
  (list "model" model
        "max_tokens" max-tokens
        "messages" (vector
                    (list "role" "user"
                          "content" (vector
                                     (list "type" "text"
                                           "text" (format nil
                                                          "Perform a web search for the query: ~a"
                                                          query)))))
        "tools" (vector
                 (list "type" "web_search_20250305"
                       "name" "web_search"
                       "max_uses" max-uses))))

(defun text-block (&rest citations)
  "A text block carrying CITATIONS, each a (URL . TEXT) pair."
  (list "type" "text"
        "citations" (coerce (loop for (url . text) in citations
                                  collect (list "url" url "cited_text" text))
                            'vector)))

(defun result-item (url &key title page-age)
  "A `web_search_result' item for URL."
  (list "type" "web_search_result" "url" url
        "title" title
        "page_age" page-age))

;;; ---------------------------------------------------------------------------
;;; citationSnippets
;;; ---------------------------------------------------------------------------

(test citation-snippets-maps-url-to-cited-text-first-occurrence-wins
  (let ((map (citation-snippets
              (vector (text-block (cons "https://a.test" "first")
                                  (cons "https://a.test" "second"))
                      (text-block (cons "https://b.test" "b text"))))))
    (is (equal "first" (gethash "https://a.test" map)))
    (is (equal "b text" (gethash "https://b.test" map)))))

(test citation-snippets-ignores-citations-missing-url-or-cited-text
  (let ((map (citation-snippets
              (vector (list "type" "text"
                            "citations" (vector (list "url" "https://a.test")
                                                (list "cited_text" "orphan")
                                                (list "url" "" "cited_text" "empty url")))))))
    (is (= 0 (hash-table-count map)))))

;;; ---------------------------------------------------------------------------
;;; mapAnthropicResponse
;;; ---------------------------------------------------------------------------

(test joins-result-items-to-snippets-and-maps-page-age-to-published-at
  (let* ((result (map-anthropic-response (search-response)))
         (sources (web-search-result-sources result)))
    (is (= 2 (length sources)))
    (is (equal "https://a.test" (web-search-source-url (aref sources 0))))
    (is (equal "A" (web-search-source-title (aref sources 0))))
    (is (equal "excerpt for A" (web-search-source-snippet (aref sources 0))))
    (is (equal "2026-02-02" (web-search-source-published-at (aref sources 0))))
    (is (equal "https://b.test" (web-search-source-url (aref sources 1))))
    (is (equal "B" (web-search-source-title (aref sources 1))))
    (is (null (web-search-source-snippet (aref sources 1))))
    (is (null (web-search-source-published-at (aref sources 1))))
    (is (not (web-search-result-truncated result)))))

(test dedupes-repeated-urls-across-result-blocks-first-wins
  (let ((result
          (map-anthropic-response
           (list "content"
                 (vector (list "type" "web_search_tool_result"
                               "content" (vector (result-item "https://a.test" :title "first")))
                         (list "type" "web_search_tool_result"
                               "content" (vector (result-item "https://a.test" :title "second"))))))))
    (is (= 1 (length (web-search-result-sources result))))
    (is (equal "first" (web-search-source-title
                        (aref (web-search-result-sources result) 0))))))

(test skips-non-result-items-and-items-with-an-empty-url
  (let ((result
          (map-anthropic-response
           (list "content"
                 (vector (list "type" "web_search_tool_result"
                               "content" (vector
                                          (list "type" "web_search_result_error"
                                                "url" "https://err.test")
                                          (result-item "")
                                          (result-item "https://ok.test"))))))))
    (is (= 1 (length (web-search-result-sources result))))
    (is (equal "https://ok.test"
               (web-search-source-url (aref (web-search-result-sources result) 0))))))

(test omits-optional-fields-when-absent-or-empty
  (let ((result
          (map-anthropic-response
           (list "content"
                 (vector (list "type" "web_search_tool_result"
                               "content" (vector (result-item "https://a.test"
                                                              :title "" :page-age ""))))))))
    (let ((source (aref (web-search-result-sources result) 0)))
      (is (equal "https://a.test" (web-search-source-url source)))
      (is (null (web-search-source-title source)))
      (is (null (web-search-source-published-at source))))))

(test tolerates-a-text-block-with-no-citations
  (let ((result
          (map-anthropic-response
           (list "content"
                 (vector (list "type" "text" "text" "no citations here")
                         (list "type" "web_search_tool_result"
                               "content" (vector (result-item "https://a.test" :title "A"))))))))
    (is (= 1 (length (web-search-result-sources result))))
    (is (equal "https://a.test"
               (web-search-source-url (aref (web-search-result-sources result) 0))))))

(test tolerates-a-result-block-with-no-content-array
  (let ((result
          (map-anthropic-response
           (list "content"
                 (vector (list "type" "web_search_tool_result")
                         (list "type" "web_search_tool_result"
                               "content" (vector (result-item "https://a.test"))))))))
    (is (= 1 (length (web-search-result-sources result))))
    (is (equal "https://a.test"
               (web-search-source-url (aref (web-search-result-sources result) 0))))))

(test signals-provider-error-when-no-result-block-is-present
  (is (signals-code
       "WEB_PROVIDER_ERROR"
       (lambda ()
         (map-anthropic-response
          (list "content" (vector (list "type" "text" "text" "just prose, no search"))))))))

(test signals-provider-error-when-content-is-absent-entirely
  (is (signals-code "WEB_PROVIDER_ERROR"
                    (lambda () (map-anthropic-response (json-parse "{}"))))))

;;; ---------------------------------------------------------------------------
;;; Availability
;;; ---------------------------------------------------------------------------

(test is-unavailable-without-a-key
  (is (not (web-search-provider-available-p (provider :api-key "")))))

(test is-available-with-a-key
  (is (web-search-provider-available-p (provider))))

(test is-misconfigured-when-the-base-url-is-unparseable
  (is (not (web-search-provider-available-p (provider :base-url "not a url")))))

(test is-misconfigured-when-request-limits-are-not-positive-integers
  (is (not (web-search-provider-available-p (provider :max-tokens 0))))
  (is (not (web-search-provider-available-p (provider :max-uses 0))))
  (is (not (web-search-provider-available-p (provider :max-uses 1.5)))))

;;; ---------------------------------------------------------------------------
;;; Request mapping
;;; ---------------------------------------------------------------------------

(test records-and-posts-the-same-messages-request-with-the-web-search-tool
  (reset-requests)
  (let ((log '())
        (recorded nil))
    (let ((p (provider :record-request (lambda (request)
                                         (setf recorded request)
                                         (push :record log))
                       :fetch (lambda (request)
                                (push :dispatch log)
                                (push request *requests*)
                                (success-response)))))
      (run-search :provider p :query "hello")
      (let ((request (last-request)))
        (is (equal "https://api.deepseek.test/anthropic/v1/messages"
                   (getf request :url)))
        (is (eq :post (getf request :method)))
        (is (equal "ds-key" (header-value (getf request :headers) "x-api-key")))
        (is (equal "Bearer ds-key" (header-value (getf request :headers) "authorization")))
        (is (equal "2023-06-01" (header-value (getf request :headers) "anthropic-version")))
        (is (equalp (expected-body) (json-parse (getf request :body)))))
      ;; the record ran, and it ran before dispatch
      (is (equal '(:dispatch :record) log))
      (is (equal "https://api.deepseek.test/anthropic/v1/messages"
                 (nth-value 0 (json-object-field recorded "endpoint"))))
      (is (equal "2023-06-01" (nth-value 0 (json-object-field recorded "apiVersion"))))
      (is (equalp (expected-body)
                  (nth-value 0 (json-object-field recorded "body")))))))

(test an-unaborted-signal-lets-the-search-proceed
  ;; The original asserts the transport saw the very AbortSignal object.  The
  ;; seam's transport cannot be interrupted, so the signal is observed at this
  ;; file's checkpoints instead; what survives is that a signal which has not
  ;; aborted changes nothing.
  (reset-requests)
  (let ((p (provider :fetch (recording-transport (success-response)))))
    (let ((result (run-search :provider p :signal (make-abort-signal))))
      (is (not (web-search-result-truncated result)))
      (is (= 1 (length *requests*))))))

;;; ---------------------------------------------------------------------------
;;; Settings changes mid-search
;;; ---------------------------------------------------------------------------

(test serves-one-search-from-one-section-even-when-settings-land-during-resolution
  (reset-requests)
  (let* ((transport (recording-transport (success-response)))
         (before (options :api-key "" :base-url "https://before.test/v1"
                                   :model "model-before" :max-uses 2
                                   :fetch transport))
         (after (options :api-key "" :base-url "https://after.test/v1"
                                  :model "model-after" :max-uses 9
                                  :fetch transport))
         (current before)
         (calls 0))
    (let ((p (make-deepseek-search-provider
              (lambda ()
                (incf calls)
                (let ((snapshot (copy-list current)))
                  (setf (getf snapshot :resolve-api-key)
                        (lambda () (setf current after) "key-from-before"))
                  snapshot)))))
      (run-search :provider p :query "q")
      ;; One snapshot for the whole operation: the key resolved from `before'
      ;; never reaches `after''s origin.
      (is (= 1 calls))
      (let ((request (last-request)))
        (is (equal "https://before.test/v1/messages" (getf request :url)))
        (is (equal "key-from-before" (header-value (getf request :headers) "x-api-key")))
        (is (equalp (expected-body :query "q" :model "model-before" :max-uses 2)
                    (json-parse (getf request :body))))))))

;;; ---------------------------------------------------------------------------
;;; Error handling
;;; ---------------------------------------------------------------------------

(test does-not-resolve-or-dispatch-for-a-pre-aborted-call
  (let* ((resolved nil)
         (recorded nil)
         (dispatched nil)
         (signal (make-abort-signal))
         (p (provider :api-key ""
                      :resolve-api-key (lambda () (setf resolved t) "late-key")
                      :record-request (lambda (request)
                                        (declare (ignore request))
                                        (setf recorded t))
                      :fetch (lambda (request)
                               (declare (ignore request))
                               (setf dispatched t)
                               nil))))
    (abort-signal-abort signal (make-condition 'simple-error :format-control "caller stopped"))
    (is (signals-code "WEB_ABORTED" (lambda () (run-search :provider p :signal signal))))
    (is (not resolved))
    (is (not recorded))
    (is (not dispatched))))

(test resolves-credentials-under-an-active-signal
  (reset-requests)
  (let ((signal (make-abort-signal))
        (p (provider :api-key "" :resolve-api-key (lambda () "resolved-key")
                     :fetch (recording-transport (success-response)))))
    (let ((result (run-search :provider p :signal signal)))
      (is (not (web-search-result-truncated result)))
      (is (equal "resolved-key"
                 (header-value (getf (last-request) :headers) "x-api-key"))))))

(test maps-a-credential-resolver-rejection-to-provider-error
  (is (signals-message
       "DeepSeek search credential resolution failed: credential backend failed"
       (lambda ()
         (run-search :provider (provider :api-key ""
                                         :resolve-api-key
                                         (lambda () (error "credential backend failed")))))))
  (is (signals-code
       "WEB_PROVIDER_ERROR"
       (lambda ()
         (run-search :provider (provider :api-key ""
                                         :resolve-api-key
                                         (lambda () (error "credential backend failed"))))))))

(test uses-the-default-credential-reference-when-no-resolver-is-configured
  (is (signals-message
       "DeepSeek search has no API key for \"DEEPSEEK_API_KEY\""
       (lambda () (run-search :provider (provider :api-key ""))))))

(test observes-cancellation-triggered-synchronously-by-credential-resolution
  (let* ((signal (make-abort-signal))
         (dispatched nil)
         (p (provider :api-key ""
                      :resolve-api-key
                      (lambda ()
                        (abort-signal-abort
                         signal
                         (make-condition 'simple-error :format-control "resolver cancelled caller"))
                        "unused-key")
                      :fetch (lambda (request)
                               (declare (ignore request))
                               (setf dispatched t)
                               nil))))
    (is (signals-code "WEB_ABORTED" (lambda () (run-search :provider p :signal signal))))
    (is (not dispatched))))

(test maps-an-http-error-to-provider-error-with-the-provider-message
  (let ((p (provider :fetch (recording-transport
                             (json-response
                              (json-stringify (list "error" (list "message" "rate limited")))
                              429)))))
    (let ((condition (signalled-error (lambda () (run-search :provider p)))))
      (is (equal "WEB_PROVIDER_ERROR" (harness-error-code condition)))
      (is (search "DeepSeek API error (HTTP 429): rate limited"
                  (harness-error-message condition)))
      (is (search "The web search request used endpoint \"https://api.deepseek.test/anthropic/v1/messages\"."
                  (harness-error-message condition)))
      (is (search "Search endpoint configuration is separate from chat."
                  (harness-error-message condition))))))

(test handles-a-string-form-error-body
  (let ((p (provider :fetch (recording-transport
                             (json-response
                              (json-stringify (list "error" "bad request"))
                              400)))))
    (is (signals-message "DeepSeek API error (HTTP 400): bad request"
                         (lambda () (run-search :provider p))))))

(test keeps-a-status-line-message-when-the-error-body-is-not-json
  (let ((p (provider :fetch (recording-transport (json-response "upstream error" 503)))))
    (is (signals-message "DeepSeek API error (HTTP 503)"
                         (lambda () (run-search :provider p))))))

(test keeps-the-status-line-message-when-the-json-error-body-carries-no-detail
  (let ((p (provider :fetch (recording-transport (json-response "{}" 500)))))
    (is (signals-message "DeepSeek API error (HTTP 500)"
                         (lambda () (run-search :provider p))))))

(test maps-an-abort-observed-at-the-transport-to-aborted
  (let* ((signal (make-abort-signal))
         (p (provider :fetch (lambda (request)
                               (declare (ignore request))
                               (abort-signal-abort
                                signal
                                (make-condition 'simple-error :format-control "timeout reason"))
                               (error "network unreachable")))))
    (is (signals-code "WEB_ABORTED" (lambda () (run-search :provider p :signal signal))))))

(test maps-an-unparseable-success-body-to-provider-error
  (let ((p (provider :fetch (recording-transport (json-response "not json")))))
    (is (signals-code "WEB_PROVIDER_ERROR" (lambda () (run-search :provider p))))))

(test maps-a-well-formed-body-of-the-wrong-shape-to-provider-error
  (let ((p (provider :fetch (recording-transport (json-response "{\"content\":{}}")))))
    (is (signals-code "WEB_PROVIDER_ERROR" (lambda () (run-search :provider p))))))

(test maps-a-network-failure-to-provider-error
  (let ((p (provider :fetch (failing-transport
                             (make-condition 'simple-error :format-control "connection refused")))))
    (let ((condition (signalled-error (lambda () (run-search :provider p)))))
      (is (equal "WEB_PROVIDER_ERROR" (harness-error-code condition)))
      (is (search "The web search request used endpoint \"https://api.deepseek.test/anthropic/v1/messages\"."
                  (harness-error-message condition))))))

(test strict-mode-flows-through-a-prose-only-response
  (let ((p (provider :fetch (recording-transport
                             (json-response
                              (json-stringify
                               (list "content" (vector (list "type" "text"
                                                             "text" "no search happened")))))))))
    (let ((condition (signalled-error (lambda () (run-search :provider p)))))
      (is (equal "WEB_PROVIDER_ERROR" (harness-error-code condition)))
      (is (search "Search endpoint configuration is separate from chat."
                  (harness-error-message condition))))))

;;; ---------------------------------------------------------------------------
;;; The redirect policy
;;; ---------------------------------------------------------------------------

(test classifies-a-redirect-answer-as-a-provider-error
  ;; The transport does not follow a redirect — EIKONAL.HARNESS.UTIL.HTTP sets
  ;; MAX-REDIRECTS to zero and its own suite proves the Location is never
  ;; contacted — so a 3xx arrives here and is a provider error.
  (dolist (status '(301 302 303 307 308))
    (let ((p (provider :fetch (recording-transport (json-response "" status)))))
      (is (signals-code "WEB_PROVIDER_ERROR" (lambda () (run-search :provider p)))))))

;;; ---------------------------------------------------------------------------
;;; Plugin registration
;;; ---------------------------------------------------------------------------

(defun mount-web (ctx)
  "Mount the web seam with the DeepSeek provider configured."
  (context-plugin ctx 'web-runtime (list :search-provider +deepseek-provider-id+))
  (context-get ctx +web-service-name+))

(defun web-search (web &key (query "q"))
  "Run one search through the web seam."
  (web-runtime-search web (make-web-search-request :query query)))

(test registers-the-provider-into-the-web-seam-hmr-safe
  (reset-requests)
  (let* ((ctx (make-context))
         (web (mount-web ctx))
         (fiber (context-plugin ctx 'web-search-deepseek
                                (list :api-key "ds-key"
                                      :fetch (recording-transport (success-response))))))
    (is (eq :active (fiber-state fiber)))
    (is (not (web-search-result-truncated (web-search web))))
    (fiber-dispose fiber)
    (is (signals-code "WEB_PROVIDER_CONFIGURED_MISSING" (lambda () (web-search web))))))

(test rejects-a-zero-max-tokens-at-plugin-construction
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (context-plugin ctx 'web-search-deepseek
                                 (list :api-key "ds-key" :max-tokens 0))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "max-tokens expected number >= 1"
                  (princ-to-string (fiber-error fiber)))))))

(test rejects-a-zero-max-uses-at-plugin-construction
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (context-plugin ctx 'web-search-deepseek
                                 (list :api-key "ds-key" :max-uses 0))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "max-uses expected number >= 1"
                  (princ-to-string (fiber-error fiber)))))))

(test rejects-a-fractional-max-uses-at-plugin-construction
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (context-plugin ctx 'web-search-deepseek
                                 (list :api-key "ds-key" :max-uses 1.5))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "max-uses expected number multiple of 1"
                  (princ-to-string (fiber-error fiber)))))))

(test falls-back-to-the-env-key-and-defaults-when-config-omits-them
  (reset-requests)
  (let ((previous (sb-posix:getenv "DEEPSEEK_API_KEY"))
        (transport (recording-transport (success-response))))
    (sb-posix:setenv "DEEPSEEK_API_KEY" "env-key" 1)
    (unwind-protect
         (let* ((ctx (make-context)))
           (mount-web ctx)
           ;; The original calls `apply(ctx, {})' directly; so does this.
           (web-search-deepseek ctx (list :fetch transport))
           (web-search (context-get ctx +web-service-name+))
           (let ((request (last-request)))
             (is (equal "https://api.deepseek.com/anthropic/v1/messages"
                        (getf request :url)))
             (is (equal "env-key" (header-value (getf request :headers) "x-api-key")))
             (is (equalp (expected-body :query "q" :model "deepseek-v4-flash")
                         (json-parse (getf request :body))))))
      (if previous
          (sb-posix:setenv "DEEPSEEK_API_KEY" previous 1)
          (sb-posix:unsetenv "DEEPSEEK_API_KEY")))))

(test reports-an-actionable-credential-error-when-neither-config-nor-env-supplies-a-key
  (let ((previous (sb-posix:getenv "DEEPSEEK_API_KEY")))
    (sb-posix:unsetenv "DEEPSEEK_API_KEY")
    (unwind-protect
         (let* ((ctx (make-context))
                (web (mount-web ctx)))
           (web-search-deepseek ctx (list))
           (let ((condition (signalled-error (lambda () (web-search web)))))
             (is (equal "WEB_PROVIDER_CREDENTIAL_MISSING" (harness-error-code condition)))
             (is (search "store it through the credentials service"
                         (harness-error-message condition)))))
      (when previous
        (sb-posix:setenv "DEEPSEEK_API_KEY" previous 1)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let ((*warnings* '()))
    (let* ((results (run 'web-search-deepseek-suite))
           (passed (results-status results)))
      (explain! results)
      (format t "~&~:[FAILED~;PASSED~]: Harness DeepSeek web search provider Common Lisp port~%"
              passed)
      (unless passed
        (error "The harness DeepSeek web search provider test suite failed."))
      passed)))