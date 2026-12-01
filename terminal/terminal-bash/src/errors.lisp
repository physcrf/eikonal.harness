;;;; errors.lisp --- the refusals the shell backend authors on its own behalf
;;;;
;;;; Port of the `throw new Error(…)` sites in `config.ts', `session.ts', and
;;;; `index.ts', plus the two refusals the original routes through the terminal
;;;; seam's own `TerminalError'.  The original's bare `Error's carry no type at
;;;; all, and the two `TerminalError('…', 'SEND_ACTIVE')' / closing refusals carry
;;;; codes whose classes belong to the seam and not to this provider.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     Every refusal here is a bare `Error' upstream except the two
;;;;     `TerminalError's, whose classes the seam owns and whose shape (a code and
;;;;     no other member) this family repeats.  TERMINAL-BASH-ERROR-CODE is the
;;;;     programmatic tag, on the pattern TERMINAL-ERROR-CODE and
;;;;     SUBPROCESS-ERROR-CODE set, and no caller parses a report.
;;;;
;;;;   The two seam-routed refusals are classes here
;;;;     `new TerminalError(…, 'SEND_ACTIVE')' and the closing refusals reuse the
;;;;     seam's error type because the seam declares the codes; what the provider
;;;;     actually refuses is its own session's state, and the two codes are kept
;;;;     so a caller that routed on them still can.
;;;;
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it, the reading TERMINAL-ERROR and
;;;;     SETTINGS-ERROR settled on: one place a message can be wrong.
;;;;
;;;;   `PTY cleanup failed' keeps its cause in a slot
;;;;     The original builds `new Error('PTY cleanup failed (reason)', { cause })'
;;;;     and the cause is the terminal's own cleanup failure.  A Common Lisp
;;;;     condition has no platform cause, so the slot holds it and a case reads it
;;;;     by name.

(in-package #:eikonal.harness.terminal.terminal-bash)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition terminal-bash-error (error)
  ((code :initarg :code :reader terminal-bash-error-code))
  (:documentation
   "Base for every refusal the persistent shell backend authors itself.

CODE is the stable machine-readable tag — `:EMPTY-BACKEND-TYPE',
`:SEND-ACTIVE', `:STARTUP-TIMEOUT' — and is what a caller routes on.  Every
subclass reports the wording the original threw, so a surface that renders this
family renders what it rendered before.

The original spells its two seam codes `'SEND_ACTIVE'' and `'SESSION_CLOSING''
and this port spells them keywords, the reading TERMINAL-ERROR-CODE and
SUBPROCESS-ERROR-CODE settled on.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (terminal-bash-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(define-condition empty-backend-type-error (terminal-bash-error)
  ()
  (:default-initargs :code :empty-backend-type)
  (:documentation
   "The configured backend type is empty, so no spawn request could select it.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "terminal-bash: backendType must be non-empty"))))

(define-condition empty-shell-path-error (terminal-bash-error)
  ()
  (:default-initargs :code :empty-shell-path)
  (:documentation
   "The effective shell executable is empty after dialect resolution.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "terminal-bash: shellPath must be non-empty"))))

(define-condition invalid-config-number-error (terminal-bash-error)
  ((name :initarg :name :reader invalid-config-number-error-name))
  (:default-initargs :code :invalid-config-number)
  (:documentation
   "One effective numeric configuration field is not a positive safe integer.

NAME is the field's own spelling, which the original interpolates from the
enumerated key.")
  (:report (lambda (condition stream)
             (format stream "terminal-bash: ~(~a~) must be a positive safe integer"
                     (invalid-config-number-error-name condition)))))

(define-condition read-cap-exceeds-retention-error (terminal-bash-error)
  ()
  (:default-initargs :code :read-cap-exceeds-retention)
  (:documentation
   "The one-read byte cap is larger than the whole scrollback cap, so no read
could ever be the bound that dropped anything.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "terminal-bash: maxReadBytes must not exceed scrollbackMaxBytes"))))

(define-condition handoff-grace-below-poll-error (terminal-bash-error)
  ()
  (:default-initargs :code :handoff-grace-below-poll)
  (:documentation
   "The foreground-handoff grace is shorter than one readiness poll, so no poll
could run inside the window it exists to widen.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "terminal-bash: handoffGraceMs must be at least pollIntervalMs so one readiness poll runs inside the grace window"))))

;;; ---------------------------------------------------------------------------
;;; Spawning
;;; ---------------------------------------------------------------------------

(define-condition sandbox-mode-fenced-error (terminal-bash-error)
  ((from-mode :initarg :from-mode :reader sandbox-mode-fenced-error-from-mode)
   (to-mode :initarg :to-mode :reader sandbox-mode-fenced-error-to-mode))
  (:default-initargs :code :sandbox-mode-fenced)
  (:documentation
   "A session's sandbox mode was changed while persistent terminals are open.

FROM-MODE is the effective mode at the change and TO-MODE the one it asked for.
The fence belongs to the owner, not to a plugin load, so it stays armed after the
provider's own fiber unloads.")
  (:report (lambda (condition stream)
             (format stream "cannot change sandbox mode from \"~(~a~)\" to \"~(~a~)\" while persistent terminal sessions are open or being created; wait for creation to settle and close them first"
                     (sandbox-mode-fenced-error-from-mode condition)
                     (sandbox-mode-fenced-error-to-mode condition)))))

(define-condition pty-sandbox-required-error (terminal-bash-error)
  ((mode :initarg :mode :reader pty-sandbox-required-error-mode))
  (:default-initargs :code :sandbox-required)
  (:documentation
   "A confined spawn ran in an execution world with no `sandbox' provider.

MODE is the resolved policy mode that required confinement.")
  (:report (lambda (condition stream)
             (format stream "terminal-bash: sandbox mode \"~(~a~)\" requires a ctx.sandbox provider in the execution world"
                     (pty-sandbox-required-error-mode condition)))))

(define-condition pty-empty-argv-error (terminal-bash-error)
  ()
  (:default-initargs :code :empty-argv)
  (:documentation
   "The sandbox returned an argv with no program in it, which cannot be spawned.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "terminal-bash: sandbox returned empty argv"))))

;;; ---------------------------------------------------------------------------
;;; Session state
;;; ---------------------------------------------------------------------------

(define-condition pty-session-closing-error (terminal-bash-error)
  ()
  (:default-initargs :code :session-closing)
  (:documentation
   "A send or signal reached a session whose close has begun.

The original routes this through the seam's `TerminalError' with the
`SESSION_CLOSING' code; the state it refuses is this provider's own.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "PTY session is closing"))))

(define-condition pty-session-exited-error (terminal-bash-error)
  ()
  (:default-initargs :code :session-exited)
  (:documentation
   "A send reached a session whose top-level process has exited.

Readable scrollback survives an exit, so only the interactive send is refused.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "PTY session has exited"))))

(define-condition pty-send-active-error (terminal-bash-error)
  ((draining :initarg :draining :initform nil
             :reader pty-send-active-error-draining))
  (:default-initargs :code :send-active)
  (:documentation
   "The session already has an unsettled send operation.

Exactly one interactive send may be in flight per session.  DRAINING names what
the retired operation is still doing when it is not simply unsettled — `or
draining provider write', `or draining foreground interrupt' — which the original
appends to the sentence.")
  (:report (lambda (condition stream)
             (format stream "PTY session already has an active send~a"
                     (or (pty-send-active-error-draining condition) "")))))

(define-condition pty-send-aborted-error (terminal-bash-error)
  ()
  (:default-initargs :code :send-aborted)
  (:documentation
   "The caller's signal had already fired when the send was started, so nothing
was written.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "PTY send aborted before write"))))

(define-condition pty-read-offset-error (terminal-bash-error)
  ()
  (:default-initargs :code :read-offset)
  (:documentation
   "A scrollback read named an offset that is not a non-negative safe integer.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "PTY read offset must be a non-negative safe integer"))))

(define-condition pty-read-count-error (terminal-bash-error)
  ()
  (:default-initargs :code :read-count)
  (:documentation
   "A scrollback read named a line count that is not a positive safe integer.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "PTY read count must be a positive safe integer"))))

;;; ---------------------------------------------------------------------------
;;; Startup and teardown
;;; ---------------------------------------------------------------------------

(define-condition pty-startup-exit-error (terminal-bash-error)
  ()
  (:default-initargs :code :startup-exit)
  (:documentation
   "The shell exited before it ever reached its first prompt.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "PTY shell exited during startup"))))

(define-condition pty-startup-timeout-error (terminal-bash-error)
  ((text :initarg :text :initform nil :reader pty-startup-timeout-error-text))
  (:default-initargs :code :startup-timeout)
  (:documentation
   "The shell did not reach readiness inside the absolute startup bound.

TEXT is what the session captured before the deadline: an empty string means the
shell printed nothing at all, which points at the spawn rather than the
readiness contract, and an error line here is the shell's own complaint.")
  (:report (lambda (condition stream)
             (format stream "PTY shell did not reach readiness before startup timeout")
             (let ((text (pty-startup-timeout-error-text condition)))
               (when (and text (plusp (length text)))
                 (format stream "~%captured: ~s"
                         (subseq text (max 0 (- (length text) 400)))))))))

(define-condition pty-cleanup-error (terminal-bash-error)
  ((reason :initarg :reason :reader pty-cleanup-error-reason)
   (cause :initarg :cause :reader pty-cleanup-error-cause))
  (:default-initargs :code :cleanup-failed)
  (:documentation
   "The terminal's own teardown failed while the session was closing.

REASON is the diagnostic the caller closed with and CAUSE is the terminal's
cleanup failure.  The session stays published so the caller may retry, and the
failure is signalled rather than reported as a closed session.")
  (:report (lambda (condition stream)
             (format stream "PTY cleanup failed (~a)"
                     (pty-cleanup-error-reason condition)))))
