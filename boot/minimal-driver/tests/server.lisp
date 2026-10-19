;;;; server.lisp --- the socket: a request in, a response out
;;;;
;;;; The cases drive a real listener over `sb-bsd-sockets': start on port 0,
;;;; connect, write one JSON line, read one line back.  Two of them need no pty
;;;; and pin the wire (an unknown method and missing params); the third runs a
;;;; turn whose scripted model asks for one `bash' tool call and then answers, so
;;;; it proves the tool ran through the persistent shell and that its result was
;;;; fed back into the next request.  That one is guarded on `/dev/ptmx': a host
;;;; that cannot open a pty master cannot run the tool, which is a known sandbox
;;;; condition rather than a defect, so the case skips instead of failing.

(in-package #:eikonal.harness.boot.minimal-driver/tests)

(in-suite minimal-driver-suite)

;;; ---------------------------------------------------------------------------
;;; The client
;;; ---------------------------------------------------------------------------

(defmacro with-client ((stream port) &body body)
  "Run BODY with STREAM connected to PORT, closing the socket afterwards."
  `(let ((socket (make-instance 'sb-bsd-sockets:inet-socket
                                :type :stream :protocol :tcp)))
     (unwind-protect
          (progn
            (sb-bsd-sockets:socket-connect
             socket (sb-bsd-sockets:make-inet-address "127.0.0.1") ,port)
            (let ((,stream (sb-bsd-sockets:socket-make-stream
                            socket :input t :output t
                            :element-type 'character :buffering :full)))
              ,@body))
       (ignore-errors (sb-bsd-sockets:socket-close socket)))))

(defun call-rpc (stream line)
  "Write LINE to STREAM and answer the one line read back."
  (write-string line stream)
  (write-char #\Newline stream)
  (finish-output stream)
  (read-line stream nil nil))

(defun request (id method &optional params)
  "A JSON-RPC request text for ID and METHOD, with PARAMS when stated."
  (json-stringify (append (list "jsonrpc" "2.0" "id" id "method" method)
                          (when params (list "params" params)))))

;;; ---------------------------------------------------------------------------
;;; The wire
;;; ---------------------------------------------------------------------------

(test refuses-an-unknown-method
  (let ((driver (start (list :workspace (make-scratch-dir) :port 0))))
    (unwind-protect
         (with-client (stream (getf driver :port))
           (let* ((response (json-parse (call-rpc stream (request 1 "no/such"))))
                  (error (nth-value 0 (field response "error"))))
             (is (eql -32601 (nth-value 0 (field error "code"))))
             (is (search "no/such" (nth-value 0 (field error "message"))))))
      (funcall (getf driver :stop)))))

(test refuses-a-session-run-without-a-prompt
  (let ((driver (start (list :workspace (make-scratch-dir) :port 0))))
    (unwind-protect
         (with-client (stream (getf driver :port))
           (let* ((response (json-parse (call-rpc stream (request 2 "session/run"))))
                  (error (nth-value 0 (field response "error"))))
             (is (eql -32602 (nth-value 0 (field error "code"))))))
      (funcall (getf driver :stop)))))

(test a-listener-that-cannot-bind-disposes-the-tree-it-booted
  ;; The port is already taken, so the bind refuses after the tree is booted;
  ;; the boot must be undone rather than stranding the generated tree file.
  (let ((driver (start (list :workspace (make-scratch-dir) :port 0)))
        (pattern (merge-pathnames "dsh-minimal-driver-*.lisp"
                                  (uiop:temporary-directory))))
    (unwind-protect
         (let ((before (length (directory pattern)))
               (refused nil))
           (handler-case (start (list :workspace (make-scratch-dir)
                                      :port (getf driver :port)))
             (error () (setf refused t)))
           (is (not (null refused)))
           (is (= before (length (directory pattern)))))
      (funcall (getf driver :stop)))))

(test shuts-down-on-request
  (let ((driver (start (list :workspace (make-scratch-dir) :port 0))))
    (unwind-protect
         (with-client (stream (getf driver :port))
           (let* ((response (json-parse (call-rpc stream (request 3 "server/shutdown")))))
             (is (eq t (nth-value 0 (field response "result"))))))
      (funcall (getf driver :stop)))))

;;; ---------------------------------------------------------------------------
;;; One turn
;;; ---------------------------------------------------------------------------

(test runs-a-bash-tool-call-and-feeds-its-result-back
  ;; A host without /dev/ptmx cannot spawn the persistent shell, so the tool part
  ;; of this case is skipped there; see the file header.
  (if (not (pty-available-p))
      (skip "this host cannot open /dev/ptmx, so the bash tool cannot run")
      (let* ((workspace (make-scratch-dir))
             (driver (start (list :workspace workspace :port 0
                                  :config-overrides (list :provider "mock"
                                                          :model "mock"))))
             (ctx (getf driver :ctx))
             (adapter (make-instance
                       'mock-adapter
                       :script (list (tool-call-response "call-1" "bash"
                                                         (list "command"
                                                               "echo dsh-minimal-ok"))
                                     (text-response "final-answer")))))
        (unwind-protect
             (progn
               (llm-register-adapter ctx (list "mock") adapter)
               (with-client (stream (getf driver :port))
                 (let* ((response
                          (json-parse
                           (call-rpc stream
                                     (request 4 "session/run"
                                              (list "prompt" "echo something"
                                                    "cwd" workspace)))))
                        (result (nth-value 0 (field response "result"))))
                   (is (stringp (nth-value 0 (field result "sessionId"))))
                   (is (search "final-answer"
                               (nth-value 0 (field result "text"))))))
               ;; The model asked for the tool, the shell ran it, and the result
               ;; arrived in the second request as a tool-result block.
               (let* ((requests (served-requests adapter))
                      (second (second requests)))
                 (is (= 2 (length requests)))
                 (is (search "dsh-minimal-ok" (tool-result-text second)))))
          (funcall (getf driver :stop))))))

(test retries-a-degenerate-completion-instead-of-failing-the-turn
  ;; The minimal tree mounts the ported llm-retry plugin, so the failed attempt's
  ;; EMPTY_RESPONSE meets the default retry policy and the turn recovers.  Without
  ;; the plugin the failure re-signals and the turn ends with no output.
  (let* ((workspace (make-scratch-dir))
         (driver (start (list :workspace workspace :port 0
                              :config-overrides (list :provider "mock"
                                                      :model "mock"))))
         (ctx (getf driver :ctx))
         (adapter (make-instance
                   'mock-adapter
                   :script (list (empty-completion-response)
                                 (text-response "recovered-from-empty")))))
    (unwind-protect
         (progn
           (llm-register-adapter ctx (list "mock") adapter)
           (with-client (stream (getf driver :port))
             (let* ((response
                      (json-parse
                       (call-rpc stream
                                 (request 5 "session/run"
                                          (list "prompt" "go"
                                                "cwd" workspace)))))
                    (result (nth-value 0 (field response "result"))))
               (is (stringp (nth-value 0 (field result "sessionId"))))
               (is (search "recovered-from-empty"
                           (nth-value 0 (field result "text"))))))
           ;; The failed attempt plus the retried one: a turn that dies without the
           ;; plugin makes exactly one model call.
           (is (= 2 (length (served-requests adapter)))))
      (funcall (getf driver :stop)))))

(test the-command-line-options-name-the-workspace-and-the-port
  ;; The executable entry's only inputs.  A refused option must be refused rather
  ;; than ignored: a typo that silently starts on the wrong workspace is worse than
  ;; a failure to start.
  (let ((directory (make-scratch-dir "dsh-minimal-driver-argv-")))
    (unwind-protect
         (progn
           (is (equal (list :workspace (namestring (truename directory)) :port 7717)
                      (parse-options (list "--workspace" directory "--port" "7717"))))
           (is (equal '() (parse-options '())))
           ;; `--stdio' takes no value, so it must not consume the flag after it.
           (is (equal (list :port 7717 :stdio t)
                      (parse-options (list "--stdio" "--port" "7717"))))
           (is (null (getf (parse-options (list "--workspace" directory)) :stdio)))
           (is (signalled-with "port"
                               (lambda () (parse-options (list "--port" "70000")))))
           (is (signalled-with "port"
                               (lambda () (parse-options (list "--port" "abc")))))
           ;; A number with trailing junk is a typo, not a port: `0x10' would
           ;; otherwise parse as 0, an ephemeral port.
           (is (signalled-with "port"
                               (lambda () (parse-options (list "--port" "12abc")))))
           (is (signalled-with "port"
                               (lambda () (parse-options (list "--port" "0x10")))))
           (is (signalled-with "workspace"
                               (lambda () (parse-options (list "--workspace")))))
           (is (signals-p (lambda () (parse-options (list "--nope" "x"))))))
      (remove-scratch directory))))
