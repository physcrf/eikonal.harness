;;;; server.lisp --- a minimal JSON-RPC 2.0 server over a real TCP socket
;;;;
;;;; The public face of the minimal driver: one request per line, one response
;;;; per line, newline-delimited JSON.  It exists so a host outside this image can
;;;; ask for one agent turn and read its final text back.
;;;;
;;;; There is no upstream file with this shape.  The nearest is the Node
;;;; `@deepseek-ai/dsh-sdk-jsonrpc-server', which is a Cordis plugin over a
;;;; transport this port does not have.  Three differences from it:
;;;;
;;;;   The socket is SBCL's own `sb-bsd-sockets'
;;;;     The upstream server rides a Node stream; this port opens a listening
;;;;     socket directly.  The accept loop polls a non-blocking listener rather
;;;;     than parking in `accept', because closing a listener does not wake a
;;;;     thread already inside `accept' on Linux, and a stop that cannot wake the
;;;;     loop would hang teardown.
;;;;   Each request is answered synchronously on the accept thread
;;;;     The driver's one turn is itself synchronous (`agent-followup' runs on
;;;;     the calling thread), so there is nothing to await and no event loop to
;;;;     feed.  Connections are served one at a time.
;;;;   The methods are the two a one-turn driver needs
;;;;     `session/run' and `server/shutdown'.  The upstream surface has many
;;;;     more, because it serves a whole SDK; nothing here does.
;;;;
;;;; The condition-to-wire mapping lives here: JSON-RPC 2.0 gives a failed
;;;; request a numeric code (-32601 unknown method, -32602 invalid params,
;;;; -32603 internal error), and that is a fact about the wire rather than about
;;;; the conditions, which stayed wire-agnostic in ERRORS.LISP.

(in-package #:eikonal.harness.boot.minimal-driver)

(defparameter +listen-backlog+ 16
  "How many pending connections the listener queues before refusing new ones.")

(defparameter +accept-poll-seconds+ 0.01
  "How long the accept loop sleeps when the non-blocking listener has nothing.")

(defstruct (jsonrpc-server (:conc-name server-) (:constructor %make-jsonrpc-server))
  "A listening socket, the thread that serves it, and the tree it drives.

CTX is the booted root context and CONFIG the resolved driver configuration.
STOPPING is the flag the accept loop checks and SERVER-STOP sets; FAILURE holds
the condition that killed the loop, if one did."
  ctx
  config
  socket
  port
  thread
  (stopping nil)
  (failure nil))

;;; ---------------------------------------------------------------------------
;;; The listener
;;; ---------------------------------------------------------------------------

(defun %set-non-blocking (socket)
  "Put SOCKET's descriptor in non-blocking mode.

An `accept' on a non-blocking listener answers NIL at once when no connection is
pending, which is what lets the loop poll its stop flag."
  (let ((fd (sb-bsd-sockets:socket-file-descriptor socket)))
    (sb-posix:fcntl fd sb-posix:f-setfl
                    (logior (sb-posix:fcntl fd sb-posix:f-getfl)
                            sb-posix:o-nonblock)))
  nil)

(defun make-jsonrpc-server (ctx config)
  "Bind a listener for CONFIG's port, start its accept thread, and answer it.

CONFIG's :PORT of 0 asks the host for an ephemeral port, which the server reports
back through SERVER-PORT."
  (let* ((socket (make-instance 'sb-bsd-sockets:inet-socket
                                :type :stream :protocol :tcp))
         (port (minimal-config-port (ensure-minimal-config config))))
    ;; No SO_REUSEADDR: the default port is 0, so every bind picks a fresh
    ;; ephemeral port and there is no TIME_WAIT address to reclaim.
    (sb-bsd-sockets:socket-bind socket (sb-bsd-sockets:make-inet-address "127.0.0.1")
                                port)
    (sb-bsd-sockets:socket-listen socket +listen-backlog+)
    (%set-non-blocking socket)
    (let ((server (%make-jsonrpc-server
                   :ctx ctx
                   :config config
                   :socket socket
                   :port (nth-value 1 (sb-bsd-sockets:socket-name socket)))))
      (setf (server-thread server)
            (eikonal.harness.threads:make-thread (lambda () (%accept-loop server))
                                   :name "dsh minimal driver server"))
      server)))

(defun server-stop (server)
  "Stop SERVER: close the listener, wait out the accept thread, and answer NIL.

Closing the listener is enough because the loop polls a non-blocking `accept'; the
join is bounded anyway, so a loop that somehow will not finish cannot hang a
caller.  The wait happens however the stop began — a second caller joins the same
thread rather than answering at once — so a caller that disposes the tree after
SERVER-STOP knows the accept thread has left it."
  (setf (server-stopping server) t)
  (handler-case (sb-bsd-sockets:socket-close (server-socket server))
    (error () nil))
  (let ((thread (server-thread server)))
    (when thread
      (eikonal.harness.threads:join-thread thread :timeout 5 :default nil)))
  nil)

;;; ---------------------------------------------------------------------------
;;; The accept loop
;;; ---------------------------------------------------------------------------

(defun %accept-loop (server)
  "Accept connections until SERVER stops, serving each synchronously."
  (loop until (server-stopping server)
        do (handler-case
               (let ((connection (sb-bsd-sockets:socket-accept
                                  (server-socket server))))
                 (if connection
                     (when (eq :stop (%serve-connection server connection))
                       (setf (server-stopping server) t))
                     ;; A non-blocking listener with nothing pending.
                     (sleep +accept-poll-seconds+)))
             (error (condition)
               (unless (server-stopping server)
                 (setf (server-failure server) condition
                       (server-stopping server) t)))))
  nil)

(defun %serve-connection (server connection)
  "Serve CONNECTION line by line, answering :stop when a request asked to shut down.

Answers NIL when the connection ends on its own."
  (let ((stream (sb-bsd-sockets:socket-make-stream
                 connection :input t :output t
                 :element-type 'character :buffering :full)))
    (unwind-protect
         (handler-case
             (loop for line = (read-line stream nil nil)
                   while line
                   do (let ((response (%handle-line server line)))
                        (when response
                          (write-string response stream)
                          (write-char #\Newline stream)
                          (finish-output stream)))
                      (when (server-stopping server)
                        (return :stop)))
           ;; A malformed line, a decoding error, or a client that vanished ends
           ;; this connection alone: the listener must keep accepting.
           (error () nil))
      (handler-case (sb-bsd-sockets:socket-close connection)
        (error () nil)))))

;;; ---------------------------------------------------------------------------
;;; Requests
;;; ---------------------------------------------------------------------------

(defun %rpc-result (id result)
  "A JSON-RPC success response carrying RESULT for request ID."
  (list "jsonrpc" "2.0" "id" id "result" result))

(defun %rpc-error (id code message)
  "A JSON-RPC error response for request ID."
  (list "jsonrpc" "2.0" "id" id "error" (list "code" code "message" message)))

(defun %rpc-error-code (condition)
  "The JSON-RPC numeric code for the condition CONDITION."
  (typecase condition
    (unknown-method-error -32601)
    (invalid-params-error -32602)
    (t -32603)))

(defun %handle-line (server line)
  "Answer the response text for one request LINE, or NIL for a blank line.

The request's id is read before the method is dispatched, so an error names the
request it belongs to rather than being unattributable."
  (let ((text (string-trim '(#\Space #\Tab #\Return) line)))
    (when (zerop (length text))
      (return-from %handle-line nil))
    (let ((id nil))
      (handler-case
          (let ((request (eikonal.harness.util.json:json-parse text)))
            (unless (eikonal.harness.util.json:json-object-p request)
              (error 'invalid-params-error
                     :method nil
                     :detail "a request must be a JSON object"))
            (setf id (nth-value 0 (eikonal.harness.util.json:json-object-field request "id")))
            (eikonal.harness.util.json:json-stringify (%handle-request server id request)))
        (error (condition)
          (eikonal.harness.util.json:json-stringify
           (%rpc-error id (%rpc-error-code condition) (princ-to-string condition))))))))

(defun %handle-request (server id request)
  "The full JSON-RPC response plist for REQUEST."
  (let ((method (nth-value 0 (eikonal.harness.util.json:json-object-field request "method"))))
    (unless (and (stringp method) (plusp (length method)))
      (error 'invalid-params-error
             :method nil
             :detail "a request must state a method"))
    (cond ((string= method "session/run")
           (%rpc-result id (%run-session server request)))
          ((string= method "server/shutdown")
           (setf (server-stopping server) t)
           (%rpc-result id t))
          (t (error 'unknown-method-error :method method)))))

(defun %run-session (server request)
  "Run one agent turn for REQUEST's params and answer its session id and text."
  (let* ((params (nth-value 0 (eikonal.harness.util.json:json-object-field request "params")))
         (prompt (nth-value 0 (eikonal.harness.util.json:json-object-field params "prompt")))
         (cwd (nth-value 0 (eikonal.harness.util.json:json-object-field params "cwd"))))
    (unless (and (stringp prompt) (plusp (length prompt)))
      (error 'invalid-params-error
             :method "session/run"
             :detail "prompt must be a non-empty string"))
    (when (and cwd (not (stringp cwd)))
      (error 'invalid-params-error
             :method "session/run"
             :detail "cwd must be a string when stated"))
    (%start-turn server prompt cwd)))

(defun %start-turn (server prompt cwd)
  "Create an agent under SERVER's tree, run one turn, and answer its final text.

Every request gets its own agent, because this surface is one request per turn
with no follow-up; the interactive entry in TERMINAL.LISP is the one that keeps
its agent."
  (multiple-value-bind (agent id)
      (create-agent (server-ctx server) (server-config server) cwd)
    (run-turn agent prompt)
    (list "sessionId" id "text" (session-answer (agent-session agent)))))
