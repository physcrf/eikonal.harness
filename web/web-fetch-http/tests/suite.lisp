;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of the two specs beside `web-fetch-http': `fetch-http.spec.ts' and
;;;; `proxy.spec.ts'.  The cases follow the original's groups: the policy helpers,
;;;; the public-network policy, provider success, caps, redirects, invalid URLs
;;;; and abort, and plugin registration.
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

(in-package #:eikonal.harness.web.web-fetch-http/tests)

(def-suite web-fetch-http-suite
  :description "The public HTTP(S) fetch provider: URL and content policy, public addresses, caps, redirects, and refusal.")

(in-suite web-fetch-http-suite)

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
         (typep condition 'web-error)
         (equal (harness-error-code condition) expected))))

(defun signals-message (expected thunk)
  "Whether THUNK signalled a harness error whose message contains EXPECTED."
  (let ((condition (signalled-error thunk)))
    (and condition
         (typep condition 'web-error)
         (let ((message (harness-error-message condition)))
           (and message (search expected message))))))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defvar *requests* '()
  "The requests the recording transport has been handed, most recent first.")

(defvar *resolved-hosts* '()
  "The hostnames the recording resolver has been asked for, most recent first.")

(defun reset-requests () (setf *requests* '() *resolved-hosts* '()))

(defun recording-transport (response)
  "A transport answering RESPONSE and pushing each request onto *REQUESTS*."
  (lambda (request) (push request *requests*) response))

(defun public-resolver (&optional (address "8.8.8.8") (family 4))
  "A resolver answering one public ADDRESS of FAMILY, recording each hostname."
  (lambda (hostname signal)
    (declare (ignore signal))
    (push hostname *resolved-hosts*)
    (list (make-public-address :address address :family family))))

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

(defparameter *options*
  '(:max-response-bytes 5000000
    :max-body-chars 100000
    :timeout-ms 5000
    :max-redirects 5
    :user-agent "test-agent/1.0")
  "The limit options every provider fixture is built over.")

(defun options (&rest overrides)
  "The fixture options with OVERRIDES applied."
  (let ((result (copy-list *options*)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf result key) value))
    result))

(defun provider (&rest overrides)
  "A provider over the fixture options, with OVERRIDES applied.

A public resolver is filled in unless the caller states one, so a fixture never
reaches the network; a case that needs the real resolution passes
`#'resolve-public-addresses' explicitly."
  (let ((opts (apply #'options overrides)))
    (unless (getf opts :resolve-addresses)
      (setf (getf opts :resolve-addresses) (public-resolver)))
    (make-http-fetch-provider opts)))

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
;;; Public-network policy
;;; ---------------------------------------------------------------------------

(test accepts-only-globally-reachable-unicast-addresses
  (dolist (address '("8.8.8.8" "2001:4860:4860::8888" "::ffff:8.8.8.8"))
    (is (is-public-ip-address address) address))
  (dolist (address '("0.0.0.0"
                     "10.0.0.1"
                     "100.64.0.1"
                     "127.0.0.1"
                     "169.254.169.254"
                     "192.0.2.1"
                     "224.0.0.1"
                     "255.255.255.255"
                     ;; ipaddr.js's as112 and amt anycast /24s: not `unicast'
                     ;; there, so the original refuses them too.
                     "192.31.196.1"
                     "192.52.193.1"
                     "192.175.48.1"
                     "::"
                     "::1"
                     "fe80::1"
                     ;; fec0::/10 deprecated site-local: still used inside some
                     ;; local networks, which is why it must not read as public.
                     "fec0::1"
                     "100::1"
                     "fc00::1"
                     "ff02::1"
                     "::ffff:127.0.0.1"
                     ;; rfc6145 (::ffff:0:0:0/96) is NOT the IPv4-mapped prefix.
                     "::ffff:0:0:0"
                     "64:ff9b::808:808"
                     ;; 2001::/23 reserved, 5f00::/16 segment routing,
                     ;; 3fff::/20 reserved, 2620:4f:8000::/48 as112-v6.
                     "2001:2::1"
                     "5f00::1"
                     "3fff::1"
                     "2620:4f:8000::1"
                     "not-an-ip"))
    (is (not (is-public-ip-address address)) address)))

(test retains-one-fully-public-dns-answer-set
  (reset-requests)
  (let ((resolver (lambda (hostname signal)
                    (declare (ignore hostname signal))
                    (list (make-public-address :address "8.8.4.4" :family 4)
                          (make-public-address :address "2001:4860:4860::8888" :family 6)))))
    (let ((result (resolve-public-addresses "example.test" nil resolver)))
      (is (= 2 (length result)))
      (is (equal "8.8.4.4" (public-address-address (first result))))
      (is (equal "2001:4860:4860::8888" (public-address-address (second result)))))))

(test rejects-the-whole-dns-answer-set-when-one-address-is-not-public
  (let ((resolver (lambda (hostname signal)
                    (declare (ignore hostname signal))
                    (list (make-public-address :address "8.8.8.8" :family 4)
                          (make-public-address :address "127.0.0.1" :family 4)))))
    (is (signals-code "WEB_BLOCKED_URL"
                      (lambda () (resolve-public-addresses "rebinding.test" nil resolver))))))

(test rejects-empty-and-invalid-resolver-results
  (is (signals-code "WEB_PROVIDER_ERROR"
                    (lambda () (resolve-public-addresses "empty.test" nil
                                                         (lambda (hostname signal)
                                                           (declare (ignore hostname signal))
                                                           '())))))
  (is (signals-code "WEB_PROVIDER_ERROR"
                    (lambda () (resolve-public-addresses "family.test" nil
                                                         (lambda (hostname signal)
                                                           (declare (ignore hostname signal))
                                                           (list (make-public-address :address "8.8.8.8" :family 0)))))))
  (is (signals-code "WEB_PROVIDER_ERROR"
                    (lambda () (resolve-public-addresses "mismatch.test" nil
                                                         (lambda (hostname signal)
                                                           (declare (ignore hostname signal))
                                                           (list (make-public-address :address "::1" :family 4))))))))

(test validates-bracketed-ipv6-literals-after-checking-for-an-active-dns64-prefix
  (reset-requests)
  (let ((resolver (lambda (hostname signal)
                    (declare (ignore signal))
                    (push hostname *resolved-hosts*)
                    (list (make-public-address :address "192.0.0.170" :family 4)))))
    (let ((result (resolve-public-addresses "[2001:4860:4860::8888]" nil resolver)))
      (is (= 1 (length result)))
      (is (equal "2001:4860:4860::8888" (public-address-address (first result)))))
    (is (equal '("ipv4only.arpa") *resolved-hosts*))))

(test rejects-a-network-specific-nat64-address-that-translates-to-private-ipv4
  (let ((resolver (lambda (hostname signal)
                    (declare (ignore signal))
                    (if (string= hostname "ipv4only.arpa")
                        (list (make-public-address :address "2001:4860:64:64::c000:aa" :family 6))
                        (list (make-public-address :address "2001:4860:64:64::7f00:1" :family 6))))))
    (is (signals-code "WEB_BLOCKED_URL"
                      (lambda () (resolve-public-addresses "nat64.test" nil resolver))))))

(test accepts-a-network-specific-nat64-address-that-translates-to-public-ipv4
  (let ((resolver (lambda (hostname signal)
                    (declare (ignore signal))
                    (if (string= hostname "ipv4only.arpa")
                        (list (make-public-address :address "2001:4860:64:64::c000:aa" :family 6))
                        (list (make-public-address :address "2001:4860:64:64::808:808" :family 6))))))
    (let ((result (resolve-public-addresses "nat64.test" nil resolver)))
      (is (= 1 (length result)))
      (is (equal "2001:4860:64:64::808:808" (public-address-address (first result)))))))

(test deduplicates-discovered-prefixes-and-ignores-addresses-outside-their-layout
  (let ((resolver (lambda (hostname signal)
                    (declare (ignore signal))
                    (if (string= hostname "ipv4only.arpa")
                        (list (make-public-address :address "2001:4860:64:64::c000:aa" :family 6)
                              (make-public-address :address "2001:4860:64:64::c000:ab" :family 6)
                              (make-public-address :address "2001:4860:64:64:c0:0:aa00:0" :family 6))
                        (list (make-public-address :address "2001:4860:65:64::808:808" :family 6)
                              (make-public-address :address "2001:4860:64:64:100::1" :family 6))))))
    (let ((result (resolve-public-addresses "native-v6.test" nil resolver)))
      (is (= 2 (length result)))
      (is (equal "2001:4860:65:64::808:808" (public-address-address (first result))))
      (is (equal "2001:4860:64:64:100::1" (public-address-address (second result)))))))

(test stops-waiting-for-dns-when-the-request-is-aborted
  (let ((signal (make-abort-signal)))
    (abort-signal-abort signal (make-condition 'simple-error :format-control "already stopped"))
    (is (signals-code "WEB_ABORTED"
                      (lambda () (resolve-public-addresses "slow.test" signal
                                                           (public-resolver))))))
  (let* ((signal (make-abort-signal))
         (resolver (lambda (hostname signal)
                     (declare (ignore hostname))
                     (abort-signal-abort signal (make-condition 'simple-error
                                                                :format-control "stop"))
                     '())))
    (is (signals-code "WEB_ABORTED"
                      (lambda () (resolve-public-addresses "slow.test" signal resolver))))))

(test propagates-resolver-failures
  (let ((condition (signalled-error
                    (lambda ()
                      (resolve-public-addresses
                       "broken.test" nil
                       (lambda (hostname signal)
                         (declare (ignore hostname signal))
                         (error "dns failed")))))))
    (is (search "dns failed" (princ-to-string condition)))))

(test reads-an-ipv4-mapped-literal-as-non-public-without-asking-the-network
  (is (is-non-public-ip-literal "[::ffff:7f00:1]"))
  (is (is-non-public-ip-literal "[::1]"))
  (is (not (is-non-public-ip-literal "[::ffff:808:808]")))
  (is (not (is-non-public-ip-literal "example.com"))))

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

(test uses-an-explicitly-injected-validated-address-resolver
  (reset-requests)
  (let ((p (provider :fetch (recording-transport (response :body "ok")))))
    (let ((result (run-fetch p "http://example.test/page")))
      (is (= 200 (web-fetch-result-status-code result))))
    (is (equal '("example.test") *resolved-hosts*))))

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

(test blocks-a-loopback-destination-before-opening-a-connection
  (reset-requests)
  (let ((p (provider :resolve-addresses #'resolve-public-addresses
                     :fetch (recording-transport (response :body "x")))))
    (is (signals-code "WEB_BLOCKED_URL" (lambda () (run-fetch p "http://127.0.0.1/"))))
    (is (null *requests*))))

(test rejects-a-non-http-scheme-before-any-network-access
  (reset-requests)
  (let ((p (provider :fetch (recording-transport (response :body "x")))))
    (is (signals-code "WEB_INVALID_URL" (lambda () (run-fetch p "ftp://example.com"))))
    (is (null *requests*))))

(test rejects-credentials-in-the-url
  (let ((p (provider :fetch (recording-transport (response :body "x")))))
    (is (signals-code "WEB_BLOCKED_URL"
                      (lambda () (run-fetch p "http://user:pass@127.0.0.1/"))))))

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
      (is (equal "WEB_PROVIDER_ERROR" (harness-error-code condition)))
      (is (search "web fetch failed: connection refused"
                  (harness-error-message condition))))))

;;; ---------------------------------------------------------------------------
;;; Plugin registration
;;; ---------------------------------------------------------------------------

(defun mount-web (ctx)
  "Mount the web seam with the HTTP fetch provider configured."
  (context-plugin ctx 'web-runtime (list :fetch-provider +local-fetch-provider-id+))
  (context-get ctx +web-service-name+))

(test registers-the-provider-into-the-web-seam-hmr-safe
  (reset-requests)
  (let* ((ctx (make-context))
         (web (mount-web ctx))
         (fiber (context-plugin ctx 'web-fetch-http
                                (list :fetch (recording-transport (response :body "hello"))))))
    (is (eq :active (fiber-state fiber)))
    (let ((result (web-runtime-fetch web (make-web-fetch-request :url "http://8.8.8.8/"))))
      (is (= 200 (web-fetch-result-status-code result)))
      (is (equal "hello" (web-fetch-body-content (web-fetch-result-body result)))))
    (fiber-dispose fiber)
    (is (signals-code "WEB_PROVIDER_CONFIGURED_MISSING"
                      (lambda () (web-runtime-fetch web (make-web-fetch-request :url "http://8.8.8.8/")))))))

(test rejects-a-non-positive-resource-limit-at-plugin-construction
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (context-plugin ctx 'web-fetch-http (list :max-response-bytes -1))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "maxResponseBytes must be a positive finite number"
                  (princ-to-string (fiber-error fiber)))))))

(test rejects-a-zero-timeout-at-plugin-construction
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (context-plugin ctx 'web-fetch-http (list :timeout-ms 0))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "timeoutMs must be a positive finite number"
                  (princ-to-string (fiber-error fiber)))))))

(test rejects-a-timeout-beyond-the-timer-range-at-plugin-construction
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (context-plugin ctx 'web-fetch-http (list :timeout-ms 2147483648))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "timeoutMs must be no greater than 2147483647"
                  (princ-to-string (fiber-error fiber)))))))

(test rejects-a-fractional-redirect-cap-at-plugin-construction
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (context-plugin ctx 'web-fetch-http (list :max-redirects 1.5))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "maxRedirects must be a non-negative integer"
                  (princ-to-string (fiber-error fiber)))))))

(test rejects-a-negative-redirect-cap-at-plugin-construction
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (context-plugin ctx 'web-fetch-http (list :max-redirects -1))))
      (is (eq :failed (fiber-state fiber)))
      (is (search "maxRedirects must be a non-negative integer"
                  (princ-to-string (fiber-error fiber)))))))

(test accepts-a-zero-redirect-cap-as-valid-config
  (let* ((ctx (make-context)))
    (mount-web ctx)
    (let ((fiber (context-plugin ctx 'web-fetch-http
                                 (list :max-redirects 0
                                       :fetch (recording-transport (response :body "ok"))))))
      (is (eq :active (fiber-state fiber)))
      (fiber-dispose fiber))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let ((*warnings* '()))
    (let* ((results (run 'web-fetch-http-suite))
           (passed (results-status results)))
      (explain! results)
      (format t "~&~:[FAILED~;PASSED~]: Harness public HTTP(S) fetch provider Common Lisp port~%"
              passed)
      (unless passed
        (error "The harness public HTTP(S) fetch provider test suite failed."))
      passed)))