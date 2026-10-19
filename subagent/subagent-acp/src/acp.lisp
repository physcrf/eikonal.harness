;;;; acp.lisp --- the thin ACP vocabulary and the peer seam
;;;;
;;;; Upstream speaks ACP through `@agentclientprotocol/sdk'.  That package
;;;; provides exactly three things this module needs: the method-name table, a
;;;; newline-delimited JSON stream wrapper, and a bidirectional dispatch shell.
;;;; `eikonal.harness.sdk.protocol' is already the last two — a line-delimited JSON-RPC
;;;; endpoint whose request and notification faces are both installable — so the
;;;; port states the method names here and lets the transport carry the frames.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A peer is a plist of transport verbs
;;;;     The original hands the SDK two Web streams and receives a connection
;;;;     object with `agent.request' / `.notify'.  Here a peer is a plist of
;;;;     functions — `:START', `:REQUEST', `:NOTIFY', `:ON-REQUEST',
;;;;     `:ON-NOTIFICATION', `:CLOSE', `:JOIN' — which is the seam a test drives
;;;;     synchronously without a child process, the lesson the codex backend's
;;;;     pipe-and-thread fake taught: a protocol test should never depend on
;;;;     descriptor lifetimes or reader threads.
;;;;   The dispatch is the transport's own request handler
;;;;     `clientApp.connect(ndJsonStream(...))' installs two handlers and returns
;;;;     an `agent' facade.  The port installs the same two handlers on its peer
;;;;     and exposes the connection's request/notify verbs directly.
;;;;   The two sides' method names are plain strings
;;;;     `methods.client.session.update' is the string `"session/update"' here,
;;;;     which is what the wire carries.

(in-package #:eikonal.harness.subagent.subagent-acp)

;;; ---------------------------------------------------------------------------
;;; The vocabulary
;;; ---------------------------------------------------------------------------

(defparameter +acp-protocol-version+ 1
  "The ACP protocol version this client announces.

Upstream reads it from the SDK's generated schema, whose v1 table is the one the
package imports.")

(defparameter +acp-method-initialize+ "initialize"
  "The handshake every ACP connection opens with.")

(defparameter +acp-method-session-new+ "session/new"
  "Create the child session and answer its id.")

(defparameter +acp-method-session-prompt+ "session/prompt"
  "Submit one turn and answer its stop reason.")

(defparameter +acp-method-session-cancel+ "session/cancel"
  "Best-effort cancellation of a running turn, sent as a notification.")

(defparameter +acp-method-session-update+ "session/update"
  "The agent's streamed updates, where the child's answer arrives.")

(defparameter +acp-method-request-permission+ "session/request_permission"
  "The agent asking the client to approve a side effect.")

(defparameter +acp-stop-reasons+
  '("end_turn" "max_tokens" "refusal" "cancelled" "max_turn_requests")
  "The terminal reasons an ACP prompt answers with.

A future variant is possible — the wire union is the SDK's — so a reader treats an
unlisted value as a failure rather than as a clean finish.")

(defparameter +acp-tool-kinds+
  '("read" "edit" "delete" "move" "search"
    "execute" "think" "fetch" "switch_mode" "other")
  "The closed tool-kind vocabulary a permission request may name.")

(defparameter +acp-allow-option-kinds+ '("allow_once" "allow_always")
  "The permission option kinds an `allow' policy may select.")

(defun acp-tool-kind (kind)
  "KIND when it is one of the closed tool kinds, else `unknown'.

A permission request's tool kind is advisory detail: an unrecognized value is
reported as `unknown' rather than refused, because the decision is answerable
either way."
  (let ((candidate (or kind "unknown")))
    (if (and (stringp candidate) (member candidate +acp-tool-kinds+ :test #'equal))
        candidate
        "unknown")))

(defun acp-content-text (content)
  "The text CONTENT carries, or the empty string for a non-text block."
  (if (equal "text" (json-object-field content "type"))
      (or (json-object-field content "text") "")
      ""))

(defun to-acp-prompt (prompt)
  "The harness prompt blocks as ACP prompt blocks, keeping only text.

UPSTREAM drops non-text blocks the same way: an ACP prompt has no image member
this client advertises, so the child is told only what it can read."
  (let ((blocks '()))
    (loop for block across prompt
          when (eq :text (content-block-type block))
            do (push (list "type" "text" "text" (content-block-text block)) blocks))
    (coerce (nreverse blocks) 'vector)))

;;; ---------------------------------------------------------------------------
;;; The peer seam
;;; ---------------------------------------------------------------------------

(defun json-rpc-acp-peer (input output)
  "The production peer: a line-delimited JSON-RPC endpoint over INPUT and OUTPUT.

INPUT is a binary stream of octets and OUTPUT a character stream, which is what
the subprocess seam's handle holds."
  (let ((transport (make-json-rpc-line-transport input output)))
    (list :start (lambda () (json-rpc-line-transport-start transport))
          :request (lambda (method params &optional signal)
                     (json-rpc-line-transport-request transport method params signal))
          :notify (lambda (method &optional params)
                    (json-rpc-line-transport-notify transport method params))
          :on-request (lambda (handler)
                        (json-rpc-line-transport-on-request transport handler))
          :on-notification (lambda (handler)
                             (json-rpc-line-transport-on-notification transport handler))
          :close (lambda () (json-rpc-line-transport-close transport))
          :join (lambda (&optional (seconds 5))
                  (json-rpc-line-transport-join transport seconds)))))

(defstruct (acp-connection (:constructor %make-acp-connection (peer)))
  "One ACP connection over a peer, with its two dispatch handlers installed.

The handlers are the original's `onNotification(session.update)' and
`onRequest(session.requestPermission)': the first folds the child's answer as it
streams, and the second decides an unattended permission request."
  (peer nil)
  (update-handler nil)
  (permission-handler nil))

(defun make-acp-connection (peer)
  "One connection over PEER, with the ACP dispatch installed."
  (let ((connection (%make-acp-connection peer)))
    (funcall (getf peer :on-notification)
             (lambda (method params)
               (when (equal method +acp-method-session-update+)
                 (let ((handler (acp-connection-update-handler connection)))
                   (when handler
                     (funcall handler (json-object-field params "update")))))))
    (funcall (getf peer :on-request)
             (lambda (method params)
               (if (equal method +acp-method-request-permission+)
                   (let ((handler (acp-connection-permission-handler connection)))
                     (if handler
                         (funcall handler params)
                         (list "outcome" (list "outcome" "cancelled"))))
                   (error "subagent-acp: child requested an unsupported method ~s" method))))
    connection))

(defun acp-connection-start (connection)
  "Let the peer begin reading frames."
  (funcall (getf (acp-connection-peer connection) :start))
  connection)

(defun acp-request (connection method params &optional signal)
  "Send METHOD and block for its answer."
  (funcall (getf (acp-connection-peer connection) :request) method params signal))

(defun acp-notify (connection method &optional params)
  "Send METHOD as a notification."
  (funcall (getf (acp-connection-peer connection) :notify) method params)
  connection)

(defun acp-on-update (connection handler)
  "Install HANDLER for the child's `session/update' payloads."
  (setf (acp-connection-update-handler connection) handler)
  connection)

(defun acp-on-permission (connection handler)
  "Install HANDLER for the child's permission requests, replacing any prior one."
  (setf (acp-connection-permission-handler connection) handler)
  connection)

(defun acp-connection-close (connection)
  "Stop dispatching and fail outstanding requests."
  (funcall (getf (acp-connection-peer connection) :close))
  connection)

(defun acp-connection-join (connection &optional (seconds 5))
  "Wait for the peer's reader to end, answering whether it did."
  (funcall (getf (acp-connection-peer connection) :join) seconds))
