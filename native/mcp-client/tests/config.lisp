;;;; config.lisp --- one server's configuration resolved

(in-package #:eikonal.harness.native.mcp-client/tests)

(in-suite mcp-client-suite)

(defun stdio-config (&rest overrides)
  (append overrides
          (unless (member :transport overrides)
            (list :transport :stdio))
          (unless (member :server-name overrides)
            (list :server-name "files"))
          (unless (member :command overrides)
            (list :command "mcp-files"))))

(defun refusal-of (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (error (condition) (setf caught (princ-to-string condition))))
    caught))

;;; ---------------------------------------------------------------------------
;;; The transports and their defaults
;;;

(test a-stdio-config-carries-its-defaults
  (let ((resolved (resolve-mcp-config (stdio-config))))
    (is (eq :stdio (getf resolved :transport)))
    (is (equal "files" (getf resolved :server-name)))
    (is (equal "mcp-files" (getf resolved :command)))
    ;; Defaults: no args, no env, the working directory is the host's, the timeout is a
    ;; minute, and a startup failure is logged rather than fatal.
    (is (null (getf resolved :args)))
    (is (null (getf resolved :env)))
    (is (equal "" (getf resolved :cwd)))
    (is (= +default-tool-call-timeout-ms+ (getf resolved :tool-call-timeout-ms)))
    (is (null (getf resolved :fail-on-startup-error)))
    (is (= +default-max-instruction-bytes+ (getf resolved :max-instruction-bytes)))
    ;; The reconnect policy travels with the resolved config.
    (is (= 5 (getf (getf resolved :reconnect) :max-attempts)))))

(test an-http-config-carries-a-url-and-headers
  (let ((resolved (resolve-mcp-config (list :transport :streamable-http
                                            :server-name "web"
                                            :url "https://mcp.example/rpc"
                                            :headers '(("Authorization" . "Bearer x"))))))
    (is (eq :streamable-http (getf resolved :transport)))
    (is (equal "https://mcp.example/rpc" (getf resolved :url)))
    (is (equal '(("Authorization" . "Bearer x")) (getf resolved :headers)))
    ;; It has no command: the transport does not spawn anything.
    (is (null (getf resolved :command)))))

(test a-stated-config-overrides-each-default
  (let ((resolved (resolve-mcp-config (stdio-config :args '("--stdio")
                                                    :cwd "/work"
                                                    :tool-call-timeout-ms 5000
                                                    :fail-on-startup-error t
                                                    :max-instruction-bytes 1024))))
    (is (equal '("--stdio") (getf resolved :args)))
    (is (equal "/work" (getf resolved :cwd)))
    (is (= 5000 (getf resolved :tool-call-timeout-ms)))
    (is (getf resolved :fail-on-startup-error))
    (is (= 1024 (getf resolved :max-instruction-bytes)))))

;;; ---------------------------------------------------------------------------
;;; Refusals
;;;

(test the-server-name-is-the-strictest-member
  ;; The namespace is what the model addresses, so a violation is refused at load.
  (dolist (name '("" "has space" "a/b" "x" "this-name-is-way-too-long-for-the-namespace"))
    ;; `x' is legal; skip it and keep the rest.
    (unless (equal name "x")
      (is (refusal-of (lambda () (resolve-mcp-config (stdio-config :server-name name)))))))
  (is (equal "files" (getf (resolve-mcp-config (stdio-config)) :server-name))))

(test an-unknown-transport-and-missing-required-members-are-refused
  (is (refusal-of (lambda () (resolve-mcp-config (list :transport :sse :server-name "a")))))
  (is (refusal-of (lambda () (resolve-mcp-config (list :transport :stdio :server-name "a")))))
  (is (refusal-of (lambda () (resolve-mcp-config (list :transport :streamable-http
                                                       :server-name "a")))))
  ;; A timeout or instruction budget that cannot be honoured is refused too.
  (is (refusal-of (lambda () (resolve-mcp-config (stdio-config :tool-call-timeout-ms 0)))))
  (is (refusal-of (lambda () (resolve-mcp-config (stdio-config :max-instruction-bytes 0))))))

(test a-duplicate-namespace-is-refused-by-name
  (assert-server-name-free '() "files")
  (let ((message (refusal-of (lambda () (assert-server-name-free '("files") "files")))))
    (is (search "already in use" message))
    (is (search "cordis.yml" message))))

(test a-startup-failure-names-the-server
  (is (equal "mcp-client(files): initial connection or tool synchronization failed"
             (startup-failure-message "files"))))

;;; ---------------------------------------------------------------------------
;;; Call arguments
;;;

(test non-object-call-arguments-become-the-empty-object
  ;; A well-formed object passes through.
  (is (equal '("path" "a.txt") (mcp-call-arguments '("path" "a.txt"))))
  ;; A bare string, number, or null becomes the empty object so the server can answer with
  ;; its own missing-parameter error.
  (is (equal '(:empty-object) (mcp-call-arguments "just a string")))
  (is (equal '(:empty-object) (mcp-call-arguments 42)))
  (is (equal '(:empty-object) (mcp-call-arguments nil))))
