;;;; protocol.lisp --- the handshake and the paged tool listing
;;;;
;;;; Port of the decisions the MCP SDK's client performs around two protocol exchanges, as
;;;; `packages/mcp/mcp-client/src/connection.ts' drives them: what an `initialize' request
;;;; states, which answered versions this bridge accepts, whether a server advertises the
;;;; `tools' capability at all, and how a paged `tools/list' is accumulated without trusting
;;;; the server's cursors.
;;;;
;;;; Differences from the original:
;;;;   The exchanges are values
;;;;     The original awaits an SDK client.  Here the request body, the acceptance test, and
;;;;     the page fold are functions, so a test drives the same decisions without a server.
;;;;   Cursors are untrusted
;;;;     A server that repeats a cursor or cycles through them would otherwise hang the
;;;;     sync forever; the accumulator refuses both, naming the cursor.

(in-package #:eikonal.harness.native.mcp-client)

(alexandria:define-constant +mcp-protocol-versions+ '("2025-06-18" "2025-03-26" "2024-11-05")
  :test #'equalp
  :documentation "The protocol versions this bridge accepts, newest first.

The SDK's latest is offered; the older ones stay acceptable because a server choosing one is
speaking a protocol this bridge still understands, and refusing it would drop a working
server for a cosmetic reason.")

(alexandria:define-constant +mcp-client-name+ "dsh"
  :test #'equalp
  :documentation "The client name reported in the handshake.")

(defun initialize-request (client-version &key (protocol-version (first +mcp-protocol-versions+))
                                        (capabilities '()))
  "The `initialize' request's params.

CAPABILITIES are the client capabilities this bridge implements (`:roots', `:sampling', …);
an empty list says the bridge implements none, which is honest and lets the server decide
what to send."
  (unless (member protocol-version +mcp-protocol-versions+ :test #'equal)
    (error "mcp-client: ~s is not a protocol version this bridge speaks" protocol-version))
  (list :protocol-version protocol-version
        :capabilities (append (list :empty-object) capabilities)
        :client-info (list :name +mcp-client-name+ :version client-version)))

(defun supported-protocol-version-p (version)
  "Whether VERSION is one this bridge accepts."
  (and (stringp version) (member version +mcp-protocol-versions+ :test #'equal) t))

(defun server-advertises-tools-p (capabilities)
  "Whether the server's answered CAPABILITIES include `tools'.

A server without it is not asked for its tool list: `tools/list' would fail, and the bridge
would report a broken server instead of one with no tools."
  (and (consp capabilities)
       (member "tools" capabilities :test #'equal)
       t))

;;; ---------------------------------------------------------------------------
;;; The paged listing
;;; ---------------------------------------------------------------------------

(defstruct (tools-page-state (:constructor make-tools-page-state))
  "The tools accumulated so far and the cursors already followed."
  (tools '())
  (cursors '())
  (next nil))

(defun accumulate-tools-page (state page)
  "STATE with PAGE's tools appended and its next cursor recorded.

PAGE is `(:tools (RAW-NAME …) [:next-cursor C])'.  A cursor already followed is refused: a
server that repeats or cycles its cursors would make the sync loop forever, and the refusal
names the cursor so the server's bug is visible."
  (let ((cursor (getf page :next-cursor)))
    (when (and cursor (member cursor (tools-page-state-cursors state) :test #'equal))
      (error "mcp-client: server repeated pagination cursor ~s" cursor))
    (let ((state (copy-tools-page-state state)))
      (setf (tools-page-state-tools state)
            (append (tools-page-state-tools state) (getf page :tools)))
      (setf (tools-page-state-next state) cursor)
      (when cursor
        (setf (tools-page-state-cursors state)
              (append (tools-page-state-cursors state) (list cursor))))
      state)))

(defun accumulate-tools-pages (pages &key (max-pages 100))
  "Every tool in PAGES, in order, following the cursors PAGES supplies.

Answers the accumulated tool names.  A listing longer than MAX-PAGES is refused: a server
with that many pages is either broken or hostile, and either way the sync must stop rather
than allocate without bound."
  (let ((state (make-tools-page-state))
        (count 0)
        (remaining pages))
    (loop while remaining
          do (incf count)
             (when (> count max-pages)
               (error "mcp-client: server listed more than ~a tool pages" max-pages))
             (setf state (accumulate-tools-page state (pop remaining))))
    (tools-page-state-tools state)))
