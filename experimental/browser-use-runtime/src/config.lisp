;;;; config.lisp --- the MCP browser provider's configuration
;;;;
;;;; Port of `BrowserMcpConfig' and `validateBrowserMcpConfig' in
;;;; `packages/experimental/browser-use-runtime/src/mcp.ts'.
;;;;
;;;; Differences from the original:
;;;;   Resolution is one function
;;;;     The original has a schemastery union for shape and a separate validator for
;;;;     the endpoint.  `RESOLVE-BROWSER-MCP-CONFIG' answers both: the defaults the
;;;;     schema fills (`headless` true), the shape rules, and the endpoint judgment,
;;;;     refusing before a provider reserves browser resources.
;;;;   The endpoint parser is shared
;;;;     The scheme and whitespace checks read the same parsed parts the account
;;;;     platform's validator reads, written here so this system stands alone.

(in-package #:eikonal.harness.experimental.browser-use-runtime)

(defparameter +browser-mcp-modes+ '(:launch :attach)
  "The two fixed browser selections.")

(defparameter +browser-endpoint-schemes+ '("http" "https" "ws" "wss")
  "The schemes a debugging endpoint may use.")

(defparameter +browser-endpoint-message+
  "browser endpoint must be a valid HTTP(S) or WS(S) URL"
  "The refusal a malformed endpoint answers.")

(defparameter +browser-endpoint-whitespace-message+
  "browser endpoint must be a valid HTTP(S) or WS(S) URL without whitespace"
  "The refusal an endpoint containing whitespace answers.")

(defun %endpoint-parts (endpoint)
  "ENDPOINT's scheme and authority, or NIL when it is not an absolute URL."
  (when (stringp endpoint)
    (let ((scheme-end (search "://" endpoint)))
      (when scheme-end
        (let ((scheme (string-downcase (subseq endpoint 0 scheme-end)))
              (rest (subseq endpoint (+ scheme-end 3))))
          (when (plusp (length rest))
            (values scheme rest)))))))

(defun validate-browser-endpoint (endpoint)
  "ENDPOINT validated as an HTTP(S) or WS(S) debugging URL, answering it."
  (multiple-value-bind (scheme rest) (%endpoint-parts endpoint)
    (declare (ignore rest))
    (unless (and scheme (member scheme +browser-endpoint-schemes+ :test #'equal))
      (error +browser-endpoint-message+))
    (when (find-if (lambda (character)
                     (member character '(#\Space #\Tab #\Newline #\Return)))
                   endpoint)
      (error +browser-endpoint-whitespace-message+))
    endpoint))

(defun resolve-browser-mcp-config (config)
  "CONFIG resolved to the provider's fixed browser selection.

A launch selection defaults `headless` to true and may name an executable and a
per-call timeout; an attach selection must name an endpoint.  A per-call timeout, when
stated, is a positive number."
  (let ((mode (getf config :mode))
        (timeout (getf config :tool-call-timeout-ms)))
    (unless (member mode +browser-mcp-modes+ :test #'eq)
      (error "browser: mode must be launch or attach"))
    (when (and timeout (not (and (realp timeout) (plusp timeout))))
      (error "browser: toolCallTimeoutMs must be positive"))
    (case mode
      (:launch
       (let ((executable (getf config :executable-path)))
         (when (and executable (not (some (lambda (character)
                                             (not (member character '(#\Space #\Tab))))
                                           executable)))
           (error "browser: executablePath must not be blank"))
         (append (list :mode :launch
                       :headless (if (member :headless config :test #'eq)
                                     (and (getf config :headless) t)
                                     t))
                 (when executable (list :executable-path executable))
                 (when timeout (list :tool-call-timeout-ms timeout)))))
      (:attach
       (let ((endpoint (getf config :endpoint)))
         (unless endpoint
           (error +browser-endpoint-message+))
         (append (list :mode :attach
                       :endpoint (validate-browser-endpoint endpoint))
                 (when timeout (list :tool-call-timeout-ms timeout))))))))

(defun browser-tools-available-p (state)
  "Whether a Session in STATE receives the browser tools.

A busy attachment leaves that activation without browser tools — its other turns
continue — which is what `:blocked' states: the provider is mounted and healthy, but
this Session cannot have the browser right now."
  (eq state :ready))
