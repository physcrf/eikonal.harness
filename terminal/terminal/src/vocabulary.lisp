;;;; vocabulary.lisp --- the shapes crossing the PTY session seam
;;;;
;;;; Port of `packages/terminal/terminal/src/types.ts'.  The original is types
;;;; only, and most of what it declares is a shape of a plain object rather than a
;;;; thing with behavior.  Those members are recorded on the readers below and on
;;;; the generic functions the classes carry, and a member nothing reads yet has
;;;; no reader.
;;;;
;;;; The shapes, spelled once:
;;;;
;;;;   one spawn request          (:type "bash" [:name "main"] [:cwd "/abs/dir"])
;;;;   the backend's spawn spec   the request plus :SESSION-ID, :OWNER, [:SIGNAL]
;;;;   one send                   (:text "ls" :submit t [:signal ABORT-SIGNAL])
;;;;   a send read                (:delta "…" :truncated NIL)
;;;;   a settled send             (:viewport "…" :wait-reason :stdin-read
;;;;                               :session-status STATUS :truncated NIL)
;;;;   a read request             ([:offset N] [:count N])
;;;;   a read page                (:text "…" :total-lines N :line-begin N
;;;;                               :line-end N :truncated NIL)
;;;;   a signal result            (:delivered t :target-pgid N)
;;;;   a status                   (:kind :running)
;;;;                              | (:kind :exited :exit-code N :signal KEYWORD)
;;;;   a snapshot                 (:session-id "pty-1" [:name "main"] :type "bash"
;;;;                               [:pid N] :status STATUS)
;;;;   a spawn result             the snapshot plus :motd
;;;;
;;;; Six differences from the original:
;;;;
;;;;   The shapes are plists, and the readers name their members
;;;;     `TerminalSpawnRequest', `TerminalSendRequest', `TerminalSendRead',
;;;;     `TerminalSendResult', `TerminalReadRequest', `TerminalReadResult',
;;;;     `TerminalSignalResult', `TerminalSessionStatus',
;;;;     `TerminalSessionSnapshot', `TerminalSpawnResult', and the backend spawn
;;;;     spec are shapes of plain data.  A plist carries the same shape, so each
;;;;     has a reader here in place of the original's property read.
;;;;   The interfaces are classes, and their members are generic functions
;;;;     `TerminalBackend', `TerminalBackendSession', and
;;;;     `TerminalSendOperation' are interfaces: a provider's own object satisfies
;;;;     one.  A Common Lisp object that satisfies a shape is an instance of a
;;;;     class, so all three are classes here whose members are generic functions
;;;;     whose method on the class refuses — the reading SUBPROCESS-HANDLE and
;;;;     its siblings settled on.  A provider subclasses them.
;;;;   A promise is its value, and waiting is a call
;;;;     `done' is a promise of `TerminalSendResult', `signal' a promise of
;;;;     `TerminalSignalResult', and `close' a promise of nothing.  This port has
;;;;     no promise, so DONE blocks until the operation has settled and answers
;;;;     the result, while SIGNAL and CLOSE are calls that have already waited
;;;;     when they answer.  Neither ever blocks here: a backend's session answers
;;;;     synchronously and a wait is the operation's own.
;;;;   SETTLED-P stands in for the settlement continuation
;;;;     The registry clears a session's active send from `operation.done.then(…)',
;;;;     because a promise is the only way the backend could tell it the operation
;;;;     had ended.  A call cannot carry a continuation unless the backend is
;;;;     changed to take one, so the registry asks instead: SETTLED-P is whether
;;;;     DONE would answer now, and an operation that answers T no longer owns the
;;;;     session against a new send.
;;;;   A status is a plist and a signal is a keyword
;;;;     `{ kind: 'running' }' and `{ kind: 'exited', exitCode, signal }' are
;;;;     `(:kind :RUNNING)' and `(:kind :EXITED :exit-code N :signal KEYWORD)',
;;;;     where the exit code is NIL when the process died from a signal and the
;;;;     signal is one of +TERMINAL-SIGNALS+ or NIL.  `null' has a spelling here,
;;;;     so the two members keep the distinction the original draws.
;;;;   `AbortSignal' is EIKONAL.HARNESS.UTIL.TIMEOUT's signal, named in docstrings only
;;;;     Nothing here reads a signal; a backend does, and this file names the type
;;;;     rather than the reader's own.  See the package header for why the
;;;;     dependency is real anyway.

(in-package #:eikonal.harness.terminal.terminal)

;;; ---------------------------------------------------------------------------
;;; One spawn request, and the spec a backend receives
;;; ---------------------------------------------------------------------------

(defun terminal-spawn-request-type (request)
  "The registered backend type REQUEST selects."
  (getf request :type))

(defun terminal-spawn-request-name (request)
  "REQUEST's optional owner-local display name, or NIL for the anonymous session."
  (getf request :name))

(defun terminal-spawn-request-cwd (request)
  "REQUEST's optional initial working directory, interpreted by the backend."
  (getf request :cwd))

(defun terminal-backend-spawn-spec-session-id (spec)
  "The identity SPEC's caller minted for the session being started."
  (getf spec :session-id))

(defun terminal-backend-spawn-spec-owner (spec)
  "The exact live agent SPEC's session will belong to.

A backend may read it for authority-aware setup; the registry re-checks liveness
after the spawn returns, so this is information and not the authorization."
  (getf spec :owner))

(defun terminal-backend-spawn-spec-type (spec)
  "The registered backend type SPEC was selected by, echoed back to the backend."
  (getf spec :type))

(defun terminal-backend-spawn-spec-name (spec)
  "SPEC's optional owner-local display name, or NIL when the request stated none."
  (getf spec :name))

(defun terminal-backend-spawn-spec-cwd (spec)
  "SPEC's optional initial working directory, or NIL when the request stated none."
  (getf spec :cwd))

(defun terminal-backend-spawn-spec-signal (spec)
  "The EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL that cancels SPEC's setup, or NIL.

This is the caller's own signal.  The original fuses it with the reservation's
own controller, because a disposal that lands while the backend is starting has
to reach it; a synchronous spawn has no such window, so there is nothing to
fuse it with.  See INDEX.LISP's header."
  (getf spec :signal))

;;; ---------------------------------------------------------------------------
;;; A replaceable provider
;;; ---------------------------------------------------------------------------

(defclass terminal-backend ()
  ((type :initarg :type :reader terminal-backend-type))
  (:documentation
   "One replaceable provider for a PTY session type.

TYPE is the stable name a spawn request selects.  A provider subclasses this and
implements TERMINAL-BACKEND-SPAWN; the registry calls nothing else on it."))

(defgeneric terminal-backend-spawn (backend spec)
  (:documentation
   "Start one unpublished session from SPEC and answer the live session.

The backend must either answer a session the registry can publish or clean up
whatever it acquired and signal.  A cleanup that itself fails is reported through
TERMINAL-BACKEND-CLEANUP-ERROR, because only the backend knows what is still
alive; the registry keeps that failure against the owner and reports it at
disposal.  Nothing is published by this call.")

  (:method ((backend terminal-backend) spec)
    (declare (ignore spec))
    (%unimplemented backend 'spawn)))

;;; ---------------------------------------------------------------------------
;;; One line-oriented interaction
;;; ---------------------------------------------------------------------------

(defun terminal-send-request-text (request)
  "The UTF-8 text REQUEST writes to the terminal."
  (getf request :text))

(defun terminal-send-request-submit (request)
  "Whether REQUEST writes the backend's Enter sequence after its text."
  (getf request :submit))

(defun terminal-send-request-signal (request)
  "The signal that cancels REQUEST's wait, or NIL.

A backend also interrupts the foreground command it is waiting on, because the
caller's cancellation means the interaction is over."
  (getf request :signal))

(defclass terminal-send-operation ()
  ()
  (:documentation
   "One live backend-owned send, and the only one a session may have in flight.

The operation settles when the backend's readiness observation completes, the
caller cancels it, or the top-level process exits; after that DONE answers the
result, READ-OUTPUT has nothing left to consume, and CANCEL refuses."))

(defgeneric terminal-send-operation-done (operation)
  (:documentation
   "Block until OPERATION has settled, and answer its TERMINAL-SEND-RESULT.

The original's `done' is a promise that rejects when the backend itself failed to
run the send; here that failure is signalled, which is what a caller's
handler-case reads."))

(defmethod terminal-send-operation-done ((operation terminal-send-operation))
  (%unimplemented operation 'done))

(defgeneric terminal-send-operation-read-output (operation)
  (:documentation
   "Consume the output OPERATION has produced since the previous read.

Answers `(:DELTA TEXT :TRUNCATED BOOLEAN)', where the delta belongs to this
operation and not to the retained scrollback."))

(defmethod terminal-send-operation-read-output ((operation terminal-send-operation))
  (%unimplemented operation 'read-output))

(defgeneric terminal-send-operation-cancel (operation)
  (:documentation
   "Ask OPERATION for SIGINT, and answer whether the request was delivered.

Answers NIL once the operation has settled, which is what makes a second cancel
a no-op and a settled operation safe to cancel speculatively."))

(defmethod terminal-send-operation-cancel ((operation terminal-send-operation))
  (%unimplemented operation 'cancel))

(defgeneric terminal-send-operation-settled-p (operation)
  (:documentation
   "Whether OPERATION has settled, so DONE would answer now.

The port's stand-in for the `done.then(…)' continuation the registry uses
upstream to clear a session's active send.  It need not mean the operation
succeeded: a send the backend could not run has settled too, and its DONE
signals."))

(defmethod terminal-send-operation-settled-p ((operation terminal-send-operation))
  (%unimplemented operation 'settled-p))

(defun terminal-send-read-delta (read)
  "The output READ consumed since the previous read of the same operation."
  (getf read :delta))

(defun terminal-send-read-truncated (read)
  "Whether READ dropped unread operation output at the backend's bound."
  (getf read :truncated))

(alexandria:define-constant +terminal-wait-reasons+ '(:stdin-read :inferred-idle :timeout :session-exit)
  :test #'equalp
  :documentation "Why one interactive send returned control to its caller.

Kept member-identical to the original's `TerminalWaitReason'.  A wait reason says
nothing about arbitrary child processes: only that the backend could no longer
justify waiting.")

(defun terminal-wait-reason-p (reason)
  "Whether REASON is one of +TERMINAL-WAIT-REASONS+."
  (and (member reason +terminal-wait-reasons+) t))

(defun terminal-send-result-viewport (result)
  "The bounded rendered terminal delta RESULT retained at settlement."
  (getf result :viewport))

(defun terminal-send-result-wait-reason (result)
  "Why RESULT's wait returned, as one of +TERMINAL-WAIT-REASONS+."
  (getf result :wait-reason))

(defun terminal-send-result-session-status (result)
  "The top-level session status RESULT observed at settlement."
  (getf result :session-status))

(defun terminal-send-result-truncated (result)
  "Whether RESULT dropped output from the operation or from retained scrollback."
  (getf result :truncated))

;;; ---------------------------------------------------------------------------
;;; One backward scrollback page
;;; ---------------------------------------------------------------------------

(defun terminal-read-request-offset (request)
  "REQUEST's newest-relative offset, or NIL to let the backend choose."
  (getf request :offset))

(defun terminal-read-request-count (request)
  "REQUEST's requested line count, or NIL to let the backend choose."
  (getf request :count))

(defun terminal-read-result-text (result)
  "RESULT's retained text, in chronological order."
  (getf result :text))

(defun terminal-read-result-total-lines (result)
  "How many lines RESULT's session currently retains."
  (getf result :total-lines))

(defun terminal-read-result-line-begin (result)
  "RESULT's inclusive newest-relative offset of its first returned line."
  (getf result :line-begin))

(defun terminal-read-result-line-end (result)
  "RESULT's exclusive newest-relative offset after its returned page."
  (getf result :line-end))

(defun terminal-read-result-truncated (result)
  "Whether RESULT hit a bound, on the retained output or on the request."
  (getf result :truncated))

;;; ---------------------------------------------------------------------------
;;; A backend-owned live session
;;; ---------------------------------------------------------------------------

(defclass terminal-backend-session ()
  ((motd :initarg :motd :reader terminal-backend-session-motd)
   (pid :initarg :pid :initform nil :reader terminal-backend-session-pid))
  (:documentation
   "One live PTY session as its backend owns it.

MOTD is the bounded initial output captured before publication, and PID is the
top-level process id when the backend has one — a virtual or remote session may
not, and the snapshot then omits the member rather than reporting NIL.  A
provider subclasses this and implements the five members below."))

(defgeneric terminal-backend-session-start-send (session request)
  (:documentation
   "Start one exclusive send on SESSION from REQUEST, and answer the operation.

The registry refuses a second send while the first is unsettled, so a backend may
treat the call as the only one in flight."))

(defmethod terminal-backend-session-start-send ((session terminal-backend-session)
                                               request)
  (declare (ignore request))
  (%unimplemented session 'start-send))

(defgeneric terminal-backend-session-read (session request)
  (:documentation
   "Answer one bounded TERMINAL-READ-RESULT from SESSION's retained scrollback.

READ is a page and not a cursor: offsets are the caller's, so two consumers read
the same session without consuming each other's output."))

(defmethod terminal-backend-session-read ((session terminal-backend-session) request)
  (declare (ignore request))
  (%unimplemented session 'read))

(defgeneric terminal-backend-session-signal (session signal)
  (:documentation
   "Deliver SIGNAL to SESSION's verified foreground process group.

SIGNAL is one of +TERMINAL-SIGNALS+, and the answer is a
TERMINAL-SIGNAL-RESULT naming the group that received it.  The original answers a
promise because delivery may fail; here delivery has finished when this answers."))

(defmethod terminal-backend-session-signal ((session terminal-backend-session) signal)
  (declare (ignore signal))
  (%unimplemented session 'signal))

(defgeneric terminal-backend-session-status (session)
  (:documentation
   "Answer SESSION's top-level process status, as the file header spells it.

This is the process and not the interaction: a running session may be between
sends, and an exited one still has readable scrollback."))

(defmethod terminal-backend-session-status ((session terminal-backend-session))
  (%unimplemented session 'status))

(defgeneric terminal-backend-session-close (session reason)
  (:documentation
   "Idempotently close SESSION's captured process tree and wait for quiescence.

REASON is the diagnostic the backend records, and it is the whole vocabulary of
why a session ends here: `model request', `PTY spawn rolled back', `PTY owner
disposed', `PTY service disposed'.  The original answers a promise the registry
awaits, so a failure reaches the caller's disposal; the call is synchronous here
and a failure is signalled."))

(defmethod terminal-backend-session-close ((session terminal-backend-session) reason)
  (declare (ignore reason))
  (%unimplemented session 'close))

;;; ---------------------------------------------------------------------------
;;; The allowed signals
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +terminal-signals+ '(:sigint :sigterm :sigkill :sigtstp :sighup)
  :test #'equalp
  :documentation "The signals the model-facing PTY surface permits.

Kept member-identical to `SubprocessTerminalSignal' in
EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS without a cross-seam dependency, as upstream keeps it
identical to its own subprocess vocabulary; change both together.  The original
spells them `'SIGINT'' … `'SIGHUP'' and the port spells them keywords.")

(defun terminal-signal-p (signal)
  "Whether SIGNAL is one of +TERMINAL-SIGNALS+."
  (and (member signal +terminal-signals+) t))

(defun terminal-signal-result-delivered (result)
  "Whether RESULT's signal reached the foreground process group.

Always T: a delivery that did not happen is a failure and not a result, which is
what the original's literal `delivered: true' says."
  (getf result :delivered))

(defun terminal-signal-result-target-pgid (result)
  "The process group RESULT's signal was delivered to."
  (getf result :target-pgid))

;;; ---------------------------------------------------------------------------
;;; Owner-visible summaries
;;; ---------------------------------------------------------------------------

(defun terminal-session-snapshot-session-id (snapshot)
  "The registry-minted identity every operation on SNAPSHOT's session uses."
  (getf snapshot :session-id))

(defun terminal-session-snapshot-name (snapshot)
  "SNAPSHOT's owner-local display name, present only when one was requested."
  (getf snapshot :name))

(defun terminal-session-snapshot-type (snapshot)
  "The backend type that created SNAPSHOT's session."
  (getf snapshot :type))

(defun terminal-session-snapshot-pid (snapshot)
  "SNAPSHOT's top-level process id, present only when the backend has one."
  (getf snapshot :pid))

(defun terminal-session-snapshot-status (snapshot)
  "SNAPSHOT's current top-level process status."
  (getf snapshot :status))

(defun terminal-spawn-result-motd (result)
  "The bounded initial output RESULT captured before publication."
  (getf result :motd))
