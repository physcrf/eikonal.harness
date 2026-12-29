;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of the two specs beside `web-fetch-http': `fetch-http.spec.ts' and
;;;; `proxy.spec.ts'.  The cases follow the original's groups: the policy helpers,
;;;; the public-network policy, provider success, caps, redirects, invalid URLs
;;;; and abort, and native service registration.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The transport is a fixture, not a stubbed global
;;;;     The original stubs `undici' or spies on `publicHttpNetwork'.  Here the
;;;;     provider carries a `:fetch' option, so a recording transport observes the
;;;;     same request plist EIKONAL.HARNESS.UTIL.HTTP would send.  The custom resolver the
;;;;     provider tests inject stands in for `vi.spyOn(publicHttpNetwork, "resolve")'.
;;;;   The proxy cases are not ported
;;;;     `proxy.spec.ts' drives a real proxy and a real origin server to prove a
;;;;     request is tunnelled and that loopback is never routed through a proxy.
;;;;     There is no proxy policy in this port — the transport is EIKONAL.HARNESS.UTIL.HTTP,
;;;;     whose proxy behavior belongs to its own suite — so those cases have no
;;;;     counterpart.  The one pure predicate that file also exercises,
;;;;     `isNonPublicIpLiteral', is ported here directly.
;;;;   Redirects are classified, never followed
;;;;     The transport answers a redirect rather than following it, and the
;;;;     provider has no dispatcher to re-issue a hop, so every 3xx is refused
;;;;     with `WEB_REDIRECT_BLOCKED'.  The original's same-origin, cross-origin,
;;;;     relative, and hop-cap cases all drove the following loop and are not
;;;;     ported; what survives is that a redirect answer is a provider error.
;;;;   The byte cap is applied to the decoded body
;;;;     The transport hands over a string, so `maxResponseBytes' is checked
;;;;     against the declared `Content-Length' and then applied to the string's
;;;;     UTF-8 size.  The stream-read cases that need a socket to under-report a
;;;;     growing body are rewritten against the string the fixture supplies.
;;;;   The declared charset is validated, not used to decode
;;;;     The transport already decoded as UTF-8, so the non-UTF-8 decode case
;;;;     becomes a check that the declared label is accepted and the body passed
;;;;     through; CHARSET-ENCODING is exercised directly for the label mapping.
;;;;   Timeouts and in-flight aborts are not portable
;;;;     `deadline' and an in-flight `AbortSignal' have no synchronous
;;;;     counterpart, so the timeout cases (WEB_FETCH_TIMEOUT) and the in-flight
;;;;     abort case are not ported.  What survives is a pre-aborted call, a
;;;;     resolver or transport that aborts synchronously, and a transport failure
;;;;     observed under an aborted signal.
;;;;   The module is mounted as a native service
;;;;     The original loads the Cordis plugin `web-fetch-http'.  Here
;;;;     MOUNT-WEB-FETCH-HTTP constructs WEB-FETCH-HTTP-SERVICE from the web seam
;;;;     instance the mount resolves with the native host's HOST-SERVICE and the
;;;;     transport capability the fixture supplies, then mounts it through
;;;;     NATIVE-CONTEXT-PLUGIN with `:provide nil': the service's effect is the
;;;;     provider registration inside the web seam, not a tree key.  The
;;;;     plugin-lifecycle cases become behavioral: a disposed fiber unregisters the
;;;;     provider, and a refused configuration fails activation with the original
;;;;     message.  No plugin metadata is asserted, because a native service states
;;;;     no plugin spec.

(in-package #:eikonal.harness.native.web-fetch-http/tests)

(def-suite web-fetch-http-suite
  :description "The native public HTTP(S) fetch provider: URL and content policy, caps, redirects, registration, and refusal.")

(in-suite web-fetch-http-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signalled-error (thunk)
  "The condition THUNK signalled, or NIL when it answered."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signals-code (expected thunk)
  "Whether THUNK signalled a HARNESS.ERROR carrying the code EXPECTED."
  (let ((condition (signalled-error thunk)))
    (and condition
         (typep condition 'web-error)
         (equal (harness.error.code condition) expected))))

(defun signals-message (expected thunk)
  "Whether THUNK signalled a harness error whose message contains EXPECTED."
  (let ((condition (signalled-error thunk)))
    (and condition
         (typep condition 'web-error)
         (let ((message (harness.error.message condition)))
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

(defun last-request () (first *requests*))

(defun header-value (headers name)
  "The value of NAME in a header plist, or NIL."
  (loop for (key value) on headers by #'cddr
        when (string-equal key name) return value))

(defun response (&key (status 200) (content-type "text/plain")
                      content-length body)
  "A response plist carrying BODY, with the headers a case states."
  (let ((headers '()))
    (when content-type
      (setf headers (append headers (list "content-type" content-type))))
    (when content-length
      (setf headers (append headers (list "content-length" (princ-to-string content-length)))))
    (list :status status :headers headers :body body)))

(defun public-address-resolver (hostname)
  "A deterministic resolver answering one public address for any HOSTNAME."
  (declare (ignore hostname))
  (list "93.184.216.34"))

(defparameter *options*
  (list :max-response-bytes 5000000
        :max-body-chars 100000
        :timeout-ms 5000
        :max-redirects 5
        :user-agent "test-agent/1.0"
        :resolve-addresses #'public-address-resolver)
  "The limit options every provider fixture is built over.

The resolver is injected so no fixture reaches real DNS.  A case that tests the
resolver replaces it with its own function.")

(defun options (&rest overrides)
  "The fixture options with OVERRIDES applied."
  (let ((result (copy-list *options*)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf result key) value))
    result))

(defun provider (&rest overrides)
  "A provider over the fixture options, with OVERRIDES applied.

Both the transport and the resolver are injected, so a fixture never reaches the
network."
  (make-http-fetch-provider (apply #'options overrides)))

(defun run-fetch (provider url &optional signal)
  "Run one fetch of URL through PROVIDER."
  (web-fetch-provider-fetch provider (make-web-fetch-request :url url) signal))

;;; ---------------------------------------------------------------------------
;;; Policy helpers
;;; ---------------------------------------------------------------------------

(test validates-scheme-credentials-and-length
  (is (equal "example.com"
             (fetch-url-hostname (validate-fetch-url "https://example.com/x"))))
  (is (equal "/preflight"
             (fetch-url-path (parse-fetch-url "https://example.com/preflight"))))
  (is (signals-code "WEB_INVALID_URL" (lambda () (validate-fetch-url "ftp://example.com"))))
  (is (signals-code "WEB_INVALID_URL" (lambda () (validate-fetch-url "not a url"))))
  (is (signals-code "WEB_BLOCKED_URL"
                    (lambda () (validate-fetch-url "https://user:pass@example.com"))))
  (let* ((prefix "https://example.com/")
         (exact (concatenate 'string
                             prefix
                             (make-string (- +web-fetch-max-url-length+ (length prefix))
                                          :initial-element #\a))))
    (is (equal exact (fetch-url-href (validate-fetch-url exact))))
    (is (signals-code "WEB_INVALID_URL"
                      (lambda () (validate-fetch-url (concatenate 'string exact "a")))))))

(test classifies-content-types
  (is (eq :html (classify-content-type "text/html; charset=utf-8")))
  (is (eq :html (classify-content-type "application/xhtml+xml")))
  (is (eq :text (classify-content-type "text/plain")))
  (is (eq :text (classify-content-type "application/json")))
  (is (eq :text (classify-content-type "application/activity+json")))
  (is (null (classify-content-type "image/png")))
  (is (null (classify-content-type nil))))

(test parses-the-charset-parameter
  (is (equal "utf-8" (parse-charset "text/html; charset=UTF-8")))
  (is (equal "iso-8859-1" (parse-charset "text/plain; charset=\"iso-8859-1\"")))
  (is (null (parse-charset "text/plain")))
  (is (null (parse-charset "text/plain charset=utf-8")))
  (is (null (parse-charset nil))))

(test builds-an-encoding-for-a-charset-and-defaults-to-utf-8
  (is (eq :utf-8 (charset-encoding nil)))
  (is (eq :iso-8859-1 (charset-encoding "iso-8859-1")))
  (is (signals-code "WEB_UNSUPPORTED_CONTENT_TYPE"
                    (lambda () (charset-encoding "not-a-charset")))))

;;; ---------------------------------------------------------------------------
;;; Provider success
;;; ---------------------------------------------------------------------------

(test fetches-a-text-body
  (reset-requests)
  (let ((p (provider :fetch (recording-transport (response :body "hello world")))))
    (let ((result (run-fetch p "http://example.test/")))
      (is (= 200 (web-fetch-result-status-code result)))
      (is (eq :text (web-fetch-body-kind (web-fetch-result-body result))))
      (is (equal "hello world" (web-fetch-body-content (web-fetch-result-body result))))
      (is (not (web-fetch-result-truncated result))))
    (is (web-fetch-provider-available-p p))))

(test fetches-an-html-body-and-classifies-it-as-html
  (let ((p (provider :fetch (recording-transport (response :content-type "text/html"
                                                           :body "<h1>hi</h1>")))))
    (let ((result (run-fetch p "http://example.test/")))
      (is (eq :html (web-fetch-body-kind (web-fetch-result-body result))))
      (is (equal "<h1>hi</h1>" (web-fetch-body-content (web-fetch-result-body result)))))))

(test sends-the-configured-user-agent-and-accept-header
  (reset-requests)
  (let ((p (provider :fetch (recording-transport (response :body "ok")))))
    (run-fetch p "http://example.test/")
    (let ((request (last-request)))
      (is (eq :get (getf request :method)))
      (is (equal "http://example.test/" (getf request :url)))
      (is (equal "test-agent/1.0" (header-value (getf request :headers) "user-agent")))
      (is (search "text/html" (header-value (getf request :headers) "accept"))))))

(test returns-a-non-2xx-response-as-a-result-not-an-error
  (let ((p (provider :fetch (recording-transport (response :status 404 :body "nope")))))
    (let ((result (run-fetch p "http://example.test/")))
      (is (= 404 (web-fetch-result-status-code result)))
      (is (equal "nope" (web-fetch-body-content (web-fetch-result-body result)))))))

;;; ---------------------------------------------------------------------------
;;; Caps
;;; ---------------------------------------------------------------------------

(test rejects-an-over-cap-content-length-with-web-fetch-too-large
  (let ((p (provider :max-response-bytes 10
                     :fetch (recording-transport
                             (response :content-length 999999
                                       :body (make-string 100 :initial-element #\x))))))
    (is (signals-code "WEB_FETCH_TOO_LARGE" (lambda () (run-fetch p "http://example.test/"))))))

(test truncates-a-body-that-grows-past-the-byte-cap
  (let ((p (provider :max-response-bytes 4
                     :fetch (recording-transport (response :body "abcdefghij")))))
    (let ((result (run-fetch p "http://example.test/")))
      (is (equal "abcd" (web-fetch-body-content (web-fetch-result-body result))))
      (is (web-fetch-result-truncated result)))))

(test does-not-flag-a-body-that-exactly-fills-the-byte-cap-as-truncated
  (let ((p (provider :max-response-bytes 4
                     :fetch (recording-transport (response :body "abcd")))))
    (let ((result (run-fetch p "http://example.test/")))
      (is (equal "abcd" (web-fetch-body-content (web-fetch-result-body result))))
      (is (not (web-fetch-result-truncated result))))))

(test truncates-a-decoded-body-past-the-character-cap
  (let ((p (provider :max-body-chars 3
                     :fetch (recording-transport (response :body "abcdefghij")))))
    (let ((result (run-fetch p "http://example.test/")))
      (is (equal "abc" (web-fetch-body-content (web-fetch-result-body result))))
      (is (web-fetch-result-truncated result)))))

(test rejects-an-unsupported-content-type
  (let ((p (provider :fetch (recording-transport (response :content-type "image/png" :body "binary")))))
    (is (signals-code "WEB_UNSUPPORTED_CONTENT_TYPE"
                      (lambda () (run-fetch p "http://example.test/"))))))

(test rejects-a-response-with-no-content-type-at-all
  (let ((p (provider :fetch (recording-transport (response :content-type nil :body "no type")))))
    (is (signals-code "WEB_UNSUPPORTED_CONTENT_TYPE"
                      (lambda () (run-fetch p "http://example.test/"))))))

(test accepts-a-declared-content-length-within-the-cap
  (let ((p (provider :fetch (recording-transport (response :content-length 5 :body "sized")))))
    (let ((result (run-fetch p "http://example.test/")))
      (is (equal "sized" (web-fetch-body-content (web-fetch-result-body result))))
      (is (not (web-fetch-result-truncated result))))))

(test accepts-a-declared-non-utf-8-charset-and-passes-the-body-through
  (let ((p (provider :fetch (recording-transport
                             (response :content-type "text/plain; charset=iso-8859-1"
                                       :body "café")))))
    (is (equal "café"
               (web-fetch-body-content (web-fetch-result-body (run-fetch p "http://example.test/")))))))

(test rejects-an-unsupported-declared-charset
  (let ((p (provider :fetch (recording-transport
                             (response :content-type "text/plain; charset=not-a-charset"
                                       :body "x")))))
    (is (signals-code "WEB_UNSUPPORTED_CONTENT_TYPE"
                      (lambda () (run-fetch p "http://example.test/"))))))

;;; ---------------------------------------------------------------------------
;;; Redirects
;;; ---------------------------------------------------------------------------

(test classifies-a-redirect-answer-as-a-provider-error
  (dolist (status '(301 302 303 307 308))
    (let ((p (provider :fetch (recording-transport (response :status status :content-type nil)))))
      (is (signals-code "WEB_REDIRECT_BLOCKED" (lambda () (run-fetch p "http://example.test/")))))))

(test max-redirects-zero-still-refuses-a-redirect-but-fetches-a-direct-200
  (let ((p (provider :max-redirects 0
                     :fetch (recording-transport (response :status 302 :content-type nil)))))
    (is (signals-code "WEB_REDIRECT_BLOCKED" (lambda () (run-fetch p "http://example.test/")))))
  (let ((p (provider :max-redirects 0
                     :fetch (recording-transport (response :body "direct")))))
    (is (equal "direct"
               (web-fetch-body-content (web-fetch-result-body (run-fetch p "http://example.test/")))))))

;;; ---------------------------------------------------------------------------
;;; Invalid URLs and abort
;;; ---------------------------------------------------------------------------

(test rejects-a-non-http-scheme-before-any-network-access
  (reset-requests)
  (let ((p (provider :fetch (recording-transport (response :body "x")))))
    (is (signals-code "WEB_INVALID_URL" (lambda () (run-fetch p "ftp://example.com"))))
    (is (null *requests*))))

(test rejects-credentials-in-the-url
  (let ((p (provider :fetch (recording-transport (response :body "x")))))
    (is (signals-code "WEB_BLOCKED_URL"
                      (lambda () (run-fetch p "http://user:pass@127.0.0.1/"))))))

(test refuses-non-public-address-literals-before-any-network-access
  (reset-requests)
  (let ((p (provider :fetch (recording-transport (response :body "x")))))
    (dolist (url '("http://127.0.0.1/"
                   "http://127.0.0.1:3080/"
                   "http://169.254.169.254/latest/meta-data/"
                   "http://10.1.2.3/"
                   "http://172.16.0.1/"
                   "http://192.168.1.1/"
                   "http://localhost:3080/"
                   "http://[::1]/"))
      (is (signals-code "WEB_BLOCKED_ADDRESS" (lambda () (run-fetch p url)))))
    (is (null *requests*))))

(test a-deployment-can-opt-out-of-the-literal-address-check
  (reset-requests)
  (let ((p (provider :block-private-addresses nil
                     :fetch (recording-transport (response :body "loopback")))))
    (is (equal "loopback"
               (web-fetch-body-content
                (web-fetch-result-body (run-fetch p "http://127.0.0.1/")))))
    (is (= 1 (length *requests*)))))

(test refuses-a-public-name-that-resolves-to-a-private-address
  (reset-requests)
  (let ((p (provider :resolve-addresses
                     (lambda (hostname)
                       (declare (ignore hostname))
                       (list "10.0.0.7"))
                     :fetch (recording-transport (response :body "should not arrive")))))
    (is (signals-code "WEB_BLOCKED_ADDRESS"
                      (lambda () (run-fetch p "http://public.example/"))))
    (is (null *requests*))))

(test refuses-a-name-with-one-public-and-one-private-address
  (reset-requests)
  (let ((p (provider :resolve-addresses
                     (lambda (hostname)
                       (declare (ignore hostname))
                       (list "93.184.216.34" "192.168.1.20"))
                     :fetch (recording-transport (response :body "should not arrive")))))
    (is (signals-code "WEB_BLOCKED_ADDRESS"
                      (lambda () (run-fetch p "http://mixed.example/"))))
    (is (null *requests*))))

(test refuses-a-private-literal-without-resolving
  (reset-requests)
  (let ((resolver-calls 0))
    (let ((p (provider :resolve-addresses
                       (lambda (hostname)
                         (declare (ignore hostname))
                         (incf resolver-calls)
                         (list "93.184.216.34"))
                       :fetch (recording-transport (response :body "x")))))
      (is (signals-code "WEB_BLOCKED_ADDRESS"
                        (lambda () (run-fetch p "http://127.0.0.1/"))))
      (is (zerop resolver-calls))
      (is (null *requests*)))))

(test fails-closed-when-the-resolver-signals
  (reset-requests)
  (let ((p (provider :resolve-addresses
                     (lambda (hostname)
                       (declare (ignore hostname))
                       (error "resolver unavailable"))
                     :fetch (recording-transport (response :body "should not arrive")))))
    (is (signals-code "WEB_BLOCKED_ADDRESS"
                      (lambda () (run-fetch p "http://public.example/"))))
    (is (null *requests*))))

(test fails-closed-when-the-resolver-returns-no-addresses
  (reset-requests)
  (let ((p (provider :resolve-addresses (lambda (hostname)
                                          (declare (ignore hostname))
                                          nil)
                     :fetch (recording-transport (response :body "should not arrive")))))
    (is (signals-code "WEB_BLOCKED_ADDRESS"
                      (lambda () (run-fetch p "http://empty.example/"))))
    (is (null *requests*))))

(test fails-closed-when-the-resolver-returns-a-non-address
  (reset-requests)
  (let ((p (provider :resolve-addresses (lambda (hostname)
                                          (declare (ignore hostname))
                                          (list "not-an-address"))
                     :fetch (recording-transport (response :body "should not arrive")))))
    (is (signals-code "WEB_BLOCKED_ADDRESS"
                      (lambda () (run-fetch p "http://garbage.example/"))))
    (is (null *requests*))))

(test resolves-a-public-name-and-leaves-the-request-and-result-shapes-unchanged
  (reset-requests)
  (let ((seen '()))
    (let ((p (provider :resolve-addresses
                       (lambda (hostname)
                         (push hostname seen)
                         (list "93.184.216.34"))
                       :fetch (recording-transport (response :body "public body")))))
      (let ((result (run-fetch p "http://public.example/path")))
        ;; The resolver saw the hostname and only the hostname; the request and
        ;; result values carry no extra resolver field.
        (is (equal '("public.example") seen))
        (is (equal "http://public.example/path" (getf (last-request) :url)))
        (is (equal "http://public.example/path" (web-fetch-result-url result)))
        (is (equal 200 (web-fetch-result-status-code result)))
        (is (equal "public body"
                   (web-fetch-body-content (web-fetch-result-body result))))
        (is (not (web-fetch-result-truncated result)))))))

(test classifies-resolved-and-literal-addresses
  ;; The resolver check reuses the policy's address classifier, including
  ;; IPv4-mapped IPv6 spellings, so both halves agree on what is non-public.
  (dolist (address '("10.0.0.1" "127.0.0.1" "169.254.169.254"
                     "::1" "::ffff:127.0.0.1" "::ffff:10.0.0.1"
                     "fc00::1" "fe80::1" "ff02::1"))
    (is (non-public-address-p address) "~a should be non-public" address))
  (dolist (address '("93.184.216.34" "8.8.8.8" "2606:4700:4700::1111"))
    (is (not (non-public-address-p address)) "~a should be public" address))
  (is (address-literal-p "127.0.0.1"))
  (is (address-literal-p "::1"))
  (is (not (address-literal-p "public.example"))))

(test honors-a-pre-aborted-signal
  (reset-requests)
  (let* ((signal (make-abort-signal))
         (p (provider :fetch (recording-transport (response :body "x")))))
    (abort-signal-abort signal (make-condition 'simple-error :format-control "caller stopped"))
    (is (signals-code "WEB_ABORTED" (lambda () (run-fetch p "http://example.test/" signal))))
    (is (null *requests*))))

(test maps-an-abort-observed-at-the-transport-to-aborted
  (reset-requests)
  (let* ((signal (make-abort-signal))
         (p (provider :fetch (lambda (request)
                               (declare (ignore request))
                               (abort-signal-abort signal
                                                   (make-condition 'simple-error
                                                                   :format-control "timeout reason"))
                               (error "network unreachable")))))
    (is (signals-code "WEB_ABORTED" (lambda () (run-fetch p "http://example.test/" signal))))))

(test maps-a-network-failure-to-provider-error
  (let ((p (provider :fetch (lambda (request)
                              (declare (ignore request))
                              (error "connection refused")))))
    (let ((condition (signalled-error (lambda () (run-fetch p "http://example.test/")))))
      (is (equal "WEB_PROVIDER_ERROR" (harness.error.code condition)))
      (is (search "web fetch failed: connection refused"
                  (harness.error.message condition))))))

;;; ---------------------------------------------------------------------------
;;; Native service registration
;;; ---------------------------------------------------------------------------

(defun mount-web (ctx)
  "Mount the web seam with the HTTP fetch provider configured, and answer it.

HOST-SERVICE asks CTX and falls back to its root, which is how the sibling native
fixtures resolve an instance a composition provides."
  (eikonal.harness.test-support.web-testkit:mount-native-web
   ctx (list :fetch-provider +local-fetch-provider-id+))
  (host:host-service ctx +web-service-name+))

(defun mount-web-fetch-http (ctx &key configuration fetch)
  "Mount the native fetch provider over CTX's web seam, as the tree's row does.

The instance is constructed from the web seam instance HOST-SERVICE resolves, the
HTTP transport capability FETCH, and the row's own CONFIGURATION.  The compat
bridge mounts it with `:provide nil', because the service publishes nothing under
a tree key: its effect is the provider registration inside the seam.  Answers the
plugin fiber, whose disposal stops the service and withdraws the registration."
  (let ((service (make-web-fetch-http-service
                  :context ctx
                  :web (host:host-service
                        ctx +web-service-name+)
                  :fetch fetch
                  :configuration
                  (make-web-fetch-http-config configuration))))
    (eikonal.harness.util.test-support:mount-test-plugin ctx 'native-context-plugin (list :services (list service) :provide nil))))

(test registers-the-provider-into-the-web-seam-hmr-safe
  (reset-requests)
  (let* ((ctx (make-context))
         (web (mount-web ctx))
         (fiber (mount-web-fetch-http
                 ctx :fetch (recording-transport (response :body "hello")))))
    (is (eq :active (fiber-state fiber)))
    (let ((result (web-runtime-fetch web (make-web-fetch-request :url "http://8.8.8.8/"))))
      (is (= 200 (web-fetch-result-status-code result)))
      (is (equal "hello" (web-fetch-body-content (web-fetch-result-body result)))))
    (fiber-dispose fiber)
    (is (signals-code "WEB_PROVIDER_CONFIGURED_MISSING"
                      (lambda () (web-runtime-fetch web (make-web-fetch-request :url "http://8.8.8.8/")))))))

(test rejects-a-non-positive-resource-limit-at-service-activation
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (mount-web-fetch-http ctx :configuration (list :max-response-bytes -1))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "maxResponseBytes must be a positive finite number"
                  (princ-to-string (fiber-error fiber)))))))

(test rejects-a-zero-timeout-at-service-activation
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (mount-web-fetch-http ctx :configuration (list :timeout-ms 0))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "timeoutMs must be a positive finite number"
                  (princ-to-string (fiber-error fiber)))))))

(test rejects-a-timeout-beyond-the-timer-range-at-service-activation
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (mount-web-fetch-http ctx :configuration (list :timeout-ms 2147483648))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "timeoutMs must be no greater than 2147483647"
                  (princ-to-string (fiber-error fiber)))))))

(test rejects-a-fractional-redirect-cap-at-service-activation
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (mount-web-fetch-http ctx :configuration (list :max-redirects 1.5))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "maxRedirects must be a non-negative integer"
                  (princ-to-string (fiber-error fiber)))))))

(test rejects-a-negative-redirect-cap-at-service-activation
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (mount-web-fetch-http ctx :configuration (list :max-redirects -1))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "maxRedirects must be a non-negative integer"
                  (princ-to-string (fiber-error fiber)))))))

(test accepts-a-zero-redirect-cap-as-valid-config
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (mount-web-fetch-http
                  ctx
                  :configuration (list :max-redirects 0)
                  :fetch (recording-transport (response :body "ok")))))
      (is (eq :active (fiber-state fiber)))
      (fiber-dispose fiber))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests web-fetch-http-suite "Harness native public HTTP(S) fetch provider service")
