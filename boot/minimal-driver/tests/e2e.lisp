;;;; e2e.lisp --- one complete turn over real sockets, with the real model client
;;;;
;;;; Every other case in this suite drives a scripted adapter registered through
;;;; LLM-REGISTER-ADAPTER, which is the tree and the socket and not the model.
;;;; This one drives the acceptance path end to end: a fake model speaking real
;;;; HTTP on a loopback socket, llm-deepseek's own chat-completions client
;;;; reaching it through the EIKONAL.HARNESS.UTIL.HTTP transport, the persistent bash tool
;;;; running a command in the workspace, and the model reading the result back.
;;;;
;;;; What only a real socket can prove, and what each part is for:
;;;;
;;;;   A turn crosses the JSON-RPC boundary
;;;;     The request arrives on the driver's listener as one newline-delimited
;;;;     JSON line and its final text is answered on the same connection, so the
;;;;     wire the previous socket cases pin is exercised by a turn that really
;;;;     ran.
;;;;
;;;;   The model client speaks real HTTP
;;;;     llm-deepseek's chat-completions adapter builds the request, the
;;;;     EIKONAL.HARNESS.UTIL.HTTP transport puts it on a socket, and the adapter frames the
;;;;     SSE reply it reads back.  A scripted adapter would prove none of that.
;;;;
;;;;   The persistent shell really executes in the workspace
;;;;     The command copies a file the case wrote into the workspace and cats it,
;;;;     so the string the model is handed can only have come from the shell
;;;;     reading the workspace — it is not in the command text — and the created
;;;;     file is read back from disk afterwards.
;;;;
;;;; Two deliberate choices about the fake model:
;;;;
;;;;   It is written here, over SB-BSD-SOCKETS, not taken from EIKONAL.HARNESS.UTIL.HTTP/TESTS
;;;;     That system's mock server speaks generic HTTP; this one has to answer the
;;;;     DeepSeek chunk shape (SSE `data:' payloads ending in `[DONE]'), and a
;;;;     system's tests are not a dependency of another system's tests in this
;;;;     checkout.  The request path, the two payload shapes, and the terminator
;;;;     match what CHAT-ADAPTER.LISP and CHAT-TRANSLATE.LISP parse.
;;;;
;;;;   It keys its reply on the request ordinal, not on the request content
;;;;     The first request is answered with one `bash' tool call, every later one
;;;;     with a final text, and every request body is recorded so the case can
;;;;     assert what the model was actually sent.

(in-package #:eikonal.harness.boot.minimal-driver/tests)

(in-suite minimal-driver-suite)

;;; ---------------------------------------------------------------------------
;;; The fake model's SSE payloads
;;; ---------------------------------------------------------------------------
;; A chat-completions stream is `data:' lines, each a JSON chunk, ended by the
;; `[DONE]' sentinel.  A tool call is a delta carrying `tool_calls'; a terminal
;; chunk carries `finish_reason' and `usage'.  See CHAT-TYPES.LISP.

(defun sse (&rest payloads)
  "PAYLOADS framed as one SSE response body."
  (with-output-to-string (out)
    (dolist (payload payloads)
      (format out "data: ~a~c~c" payload #\Newline #\Newline))))

(defun tool-call-sse (command)
  "An SSE body asking for one `bash' tool call running COMMAND."
  (let* ((arguments (json-stringify (list "command" command)))
         (call (json-stringify
                (list "choices"
                      (vector (list "delta"
                                    (list "role" "assistant"
                                          "tool_calls"
                                          (vector (list "index" 0
                                                        "id" "call_1"
                                                        "type" "function"
                                                        "function"
                                                        (list "name" "bash"
                                                              "arguments" arguments)))))))))
         (finish (json-stringify
                  (list "choices" (vector (list "delta" eikonal.harness.util.json:+empty-object+
                                                "finish_reason" "tool_calls"))
                        "usage" (list "prompt_tokens" 10 "completion_tokens" 5)))))
    (sse call finish "[DONE]")))

(defun final-text-sse (text)
  "An SSE body answering with TEXT as the model's final message."
  (sse (json-stringify
        (list "choices" (vector (list "delta" (list "role" "assistant"
                                                    "content" text)))))
       (json-stringify
        (list "choices" (vector (list "delta" eikonal.harness.util.json:+empty-object+
                                      "finish_reason" "stop"))
              "usage" (list "prompt_tokens" 20 "completion_tokens" 2)))
       "[DONE]"))

;;; ---------------------------------------------------------------------------
;;; The fake model: HTTP over a real socket
;;; ---------------------------------------------------------------------------

(defstruct (fake-model (:constructor %make-fake-model))
  "A loopback HTTP/1.1 server answering one chat-completions request per connection.

RESPOND is a function of the request body and its one-based ordinal answering the
SSE body to send.  REQUESTS records every body received, newest first, and LOCK
guards the recording because the accept thread writes it and the case reads it."
  socket
  port
  thread
  respond
  (stopping nil)
  (requests '())
  (lock (sb-thread:make-mutex :name "dsh e2e fake model")))

(defun fake-model-url (model)
  "The base URL the driver is pointed at for MODEL."
  (format nil "http://127.0.0.1:~d" (fake-model-port model)))

(defun fake-model-request-bodies (model)
  "The request bodies MODEL received, oldest first."
  (sb-thread:with-mutex ((fake-model-lock model))
    (reverse (fake-model-requests model))))

(defun %fake-model-record (model body)
  "Record BODY and answer its one-based ordinal."
  (sb-thread:with-mutex ((fake-model-lock model))
    (let ((index (1+ (length (fake-model-requests model)))))
      (push body (fake-model-requests model))
      index)))

(defun %set-non-blocking (socket)
  "Put SOCKET's descriptor in non-blocking mode, so `accept' polls."
  (let ((fd (sb-bsd-sockets:socket-file-descriptor socket)))
    (sb-posix:fcntl fd sb-posix:f-setfl
                    (logior (sb-posix:fcntl fd sb-posix:f-getfl)
                            sb-posix:o-nonblock)))
  nil)

(defun %strip-cr (line)
  "LINE without a trailing carriage return, or NIL for NIL.

A character stream's READ-LINE splits on a line feed and keeps a carriage return
before it, so the blank line that ends the headers arrives as a lone CR rather
than as the empty string the header loop tests for."
  (when line
    (if (and (plusp (length line))
             (char= (char line (1- (length line))) #\Return))
        (subseq line 0 (1- (length line)))
        line)))

(defun %http-header-name (line)
  "The header name LINE states, lowercased."
  (string-downcase (string-trim '(#\Space #\Tab) (subseq line 0 (position #\: line)))))

(defun %http-header-value (line)
  "The header value LINE states, trimmed."
  (string-trim '(#\Space #\Tab #\Return)
               (subseq line (1+ (position #\: line)))))

(defun %write-http-response (stream payload)
  "Write PAYLOAD as one HTTP/1.1 200 response and close."
  (let ((head (format nil
                      "HTTP/1.1 200 OK~c~ccontent-type: text/event-stream~c~ccontent-length: ~d~c~cconnection: close~c~c~c~c"
                      #\Return #\Newline #\Return #\Newline (length payload)
                      #\Return #\Newline #\Return #\Newline #\Return #\Newline)))
    (write-string head stream)
    (write-string payload stream)
    (finish-output stream)))

(defun %serve-http (model connection)
  "Read one request on CONNECTION, record it, and answer MODEL's reply for it."
  (let ((stream (sb-bsd-sockets:socket-make-stream
                 connection :input t :output t
                 :element-type 'character :buffering :full)))
    (unwind-protect
         (handler-case
             (let ((request-line (%strip-cr (read-line stream nil nil))))
               (when request-line
                 (let* ((headers (loop for line = (%strip-cr (read-line stream nil nil))
                                       until (or (null line) (string= line ""))
                                       collect line))
                        (length (let ((header (find "content-length" headers
                                                    :test #'string=
                                                    :key #'%http-header-name)))
                                  (if header (parse-integer (%http-header-value header)) 0)))
                        (body (make-string length)))
                   (loop with position = 0
                         while (< position length)
                         do (let ((read (read-sequence body stream :start position)))
                              (if (= read position) (return) (setf position read))))
                   (let ((ordinal (%fake-model-record model body)))
                     (%write-http-response
                      stream (funcall (fake-model-respond model) body ordinal))))))
           (error () nil))
      (handler-case (sb-bsd-sockets:socket-close connection)
        (error () nil)))))

(defun %fake-model-loop (model)
  "Accept connections until MODEL stops, serving each request synchronously."
  (loop until (fake-model-stopping model)
        do (handler-case
               (let ((connection (sb-bsd-sockets:socket-accept (fake-model-socket model))))
                 (if connection
                     (%serve-http model connection)
                     (sleep 0.01)))
             (error () (unless (fake-model-stopping model)
                         (setf (fake-model-stopping model) t)))))
  nil)

(defun start-fake-model (respond)
  "Start the fake model answering requests through RESPOND, and answer it."
  (let ((socket (make-instance 'sb-bsd-sockets:inet-socket :type :stream :protocol :tcp)))
    (sb-bsd-sockets:socket-bind socket (sb-bsd-sockets:make-inet-address "127.0.0.1") 0)
    (sb-bsd-sockets:socket-listen socket 8)
    (%set-non-blocking socket)
    (let ((model (%make-fake-model
                  :socket socket
                  :respond respond
                  :port (nth-value 1 (sb-bsd-sockets:socket-name socket)))))
      (setf (fake-model-thread model)
            (sb-thread:make-thread (lambda () (%fake-model-loop model))
                                   :name "dsh e2e fake model"))
      model)))

(defun stop-fake-model (model)
  "Stop MODEL and answer NIL."
  (when model
    (setf (fake-model-stopping model) t)
    (handler-case (sb-bsd-sockets:socket-close (fake-model-socket model))
      (error () nil))
    (let ((thread (fake-model-thread model)))
      (when thread
        (ignore-errors (sb-thread:join-thread thread :timeout 5 :default nil)))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The acceptance case
;;; ---------------------------------------------------------------------------

(defparameter +e2e-api-key-env+ "DSH_MINIMAL_DRIVER_E2E_KEY"
  "The credential reference the acceptance case points llm-deepseek at.")

(test runs-a-real-turn-through-the-real-model-client-over-http
  ;; A host without /dev/ptmx cannot spawn the persistent shell, so there is no
  ;; tool for the model to call; see SUITE.LISP's PTY-AVAILABLE-P.
  (if (not (pty-available-p))
      (skip "this host cannot open /dev/ptmx, so the bash tool cannot run")
      ;; The ambient proxy is pinned off for the turn, which leaves from the
      ;; driver's accept thread; see SUITE.LISP's WITH-NO-PROXY.
      (with-no-proxy
        (let* ((workspace (make-scratch-dir))
               (marker (format nil "dsh-e2e-~a" (eikonal.harness.util.crypto:random-uuid)))
               ;; The command copies a file the case wrote, so the string the model
               ;; reads back comes from the shell reading the workspace rather than
               ;; from the command text.
               (command "cp seed.txt probe.txt && cat probe.txt")
               (model (start-fake-model
                       (lambda (body ordinal)
                         (declare (ignore body))
                         (if (= ordinal 1)
                             (tool-call-sse command)
                             (final-text-sse "final answer")))))
               (had-key (uiop:getenv +e2e-api-key-env+))
               (driver nil))
          (unwind-protect
               (progn
                 (sb-posix:setenv +e2e-api-key-env+ "test-key" 1)
                 (with-open-file (out (merge-pathnames
                                       "seed.txt"
                                       (uiop:ensure-directory-pathname workspace))
                                      :direction :output :if-exists :supersede
                                      :if-does-not-exist :create)
                   (write-string marker out))
                 (setf driver
                       (start (list :workspace workspace :port 0
                                    :config-overrides
                                    (list :base-url (fake-model-url model)
                                          :api-key-env +e2e-api-key-env+
                                          :protocol :chat-completions))))
                 (with-client (stream (getf driver :port))
                   (let* ((response
                            (json-parse
                             (call-rpc stream
                                       (request 1 "session/run"
                                                (list "prompt"
                                                      "create probe.txt from seed.txt and report what it says"
                                                      "cwd" workspace)))))
                          (result (nth-value 0 (field response "result"))))
                     (is (stringp (nth-value 0 (field result "sessionId"))))
                     (is (search "final answer" (nth-value 0 (field result "text"))))))
                 ;; The model's second request holds the bash tool's output: the
                 ;; marker only exists in the file the shell read, and the tool's
                 ;; own status trailer reports the exit code.
                 (let* ((bodies (fake-model-request-bodies model))
                        (second-request (second bodies)))
                   (is (= 2 (length bodies)))
                   (is (search marker second-request))
                   (is (search "[Command finished with exit code 0]" second-request)))
                 ;; The command really ran in the workspace and created the file.
                 (let ((probe (merge-pathnames "probe.txt"
                                               (uiop:ensure-directory-pathname workspace))))
                   (is (uiop:file-exists-p probe))
                   (is (search marker (uiop:read-file-string probe)))))
            (when driver (funcall (getf driver :stop)))
            (stop-fake-model model)
            (if had-key
                (sb-posix:setenv +e2e-api-key-env+ had-key 1)
                (sb-posix:unsetenv +e2e-api-key-env+)))))))
