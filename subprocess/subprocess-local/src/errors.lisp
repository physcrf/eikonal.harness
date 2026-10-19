;;;; errors.lisp --- the refusals the local backend authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; `subprocess/subprocess-local/src'.  Every one of them is a bare `Error'
;;;; upstream, so a caller can match only the wording; each gets a condition class
;;;; here, the collection CORE/SESSION, CORE/AGENT-LOOP, CORE/SYSTEM-PROMPT,
;;;; CORE/TOOLS, LLM/DEEPSEEK, LLM/LLM, the two boot modules, SETTINGS, CORDIS,
;;;; CORE/SCOPE, CORE/AGENT, SESSION, UTIL, SANDBOX, FS/FS, FS/FS-LOCAL,
;;;; SPILL/SPILL-LOCAL, and SUBPROCESS/SUBPROCESS already performed for their own
;;;; modules, and each report reproduces that wording exactly -- with the member
;;;; spelled the port's way, `graceMs', where the original writes `graceMs' for
;;;; the same reason.
;;;;
;;;; One family this file does not touch.  SUBPROCESS-ERROR is the seam's own base
;;;; and its `SUBPROCESS-EXECUTABLE-NOT-FOUND-ERROR' is the one typed refusal the
;;;; lookup already has; that class is thrown from the backend and declared by the
;;;; seam, so it stays there and this file signals it rather than restating it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the class is new information
;;;;     rather than a ported shape.  SUBPROCESS-LOCAL-ERROR-CODE is the
;;;;     programmatic tag, on the pattern FS-LOCAL-ERROR-CODE and
;;;;     SPILL-LOCAL-ERROR-CODE already set; no caller parses a report.  The base
;;;;     inherits the bare `error' for the reason SUBPROCESS/SUBPROCESS's file
;;;;     header gives, and is named for the module.
;;;;
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it, which is the reading FS-LOCAL-ERROR and
;;;;     SUBPROCESS-EXECUTABLE-NOT-FOUND-ERROR settled on: one place a message can
;;;;     be wrong instead of two.
;;;;
;;;;   The grace ceiling is not named, because there is none
;;;;     The original refuses a `graceMs' above `MAX_TIMER_DELAY_MS' and names that
;;;;     ceiling in the sentence.  EIKONAL.HARNESS.UTIL.TIMEOUT records why this port has no
;;;;     such ceiling -- Node clamps a larger `setTimeout' to one millisecond and
;;;;     SBCL neither clamps nor has a bound a caller could reach -- so the check
;;;;     here is positivity and finiteness and the sentence stops there.
;;;;
;;;;   The null-byte refusals are not ported
;;;;     `targetEnvironment' rejects a NUL in argv, in the directory, and in an
;;;;     environment name or value, and its two sentences interpolate
;;;;     `util.inspect'.  It is called only by the two launches this port does not
;;;;     have; see SPAWN.LISP's header.

(in-package #:eikonal.harness.subprocess.subprocess-local)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition subprocess-local-error (error)
  ((code :initarg :code :reader subprocess-local-error-code))
  (:documentation
   "Base for every refusal the local backend authors itself.

CODE is the stable machine-readable tag — `:INVALID-GRACE',
`:RELATIVE-EXECUTABLE-COMMAND' — and is what a caller routes on.  Every subclass
reports the wording the original threw, so a surface that renders this family
renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (subprocess-local-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Executable resolution
;;; ---------------------------------------------------------------------------

(define-condition empty-executable-command-error (subprocess-local-error)
  ()
  (:default-initargs :code :empty-executable-command)
  (:documentation
   "SUBPROCESS-RESOLVE-EXECUTABLE was asked for the empty command.

The original refuses before it looks at the environment, so an empty name is
never searched for on PATH.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "subprocess-local: executable must be non-empty"))))

(define-condition relative-executable-command-error (subprocess-local-error)
  ((command :initarg :command
            :reader relative-executable-command-error-command))
  (:default-initargs :code :relative-executable-command)
  (:documentation
   "SUBPROCESS-RESOLVE-EXECUTABLE was given a relative path rather than a bare
name or an absolute one.

A relative path containing a separator is refused rather than guessed at, because
the resolution base would be undefined: COMMAND is kept so the sentence can name
it.")
  (:report (lambda (condition stream)
             (format stream "subprocess-local: command \"~a\" is a relative path; use an absolute path or a bare PATH name"
                     (relative-executable-command-error-command condition)))))

;;; ---------------------------------------------------------------------------
;;; Synchronous spawn validation
;;; ---------------------------------------------------------------------------

(define-condition invalid-grace-error (subprocess-local-error)
  ()
  (:default-initargs :code :invalid-grace)
  (:documentation
   "The spec's grace period is not a positive finite number.

The original also refuses a grace above the platform's timer ceiling; see this
file's header for why that half is dropped rather than restated.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "subprocess graceMs must be a positive finite number"))))

(define-condition spawn-aborted-error (subprocess-local-error)
  ((reason :initarg :reason :initform nil
           :reader spawn-aborted-error-reason))
  (:default-initargs :code :spawn-aborted)
  (:documentation
   "The spec's abort signal had already fired before any process was started.

REASON is the signal's own reason, or NIL when it carried none, in which case the
sentence falls back to the original's `aborted'.")
  (:report (lambda (condition stream)
             (format stream "aborted before spawn: ~a"
                     (or (spawn-aborted-error-reason condition) "aborted")))))

(define-condition invalid-argv-error (subprocess-local-error)
  ()
  (:default-initargs :code :invalid-argv)
  (:documentation
   "The spec's argv holds no usable program name at position zero.

An absent argv, an empty vector, and an empty first element all reach here, which
is the original's `program === undefined || program.length === 0'.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "invalid argv: expected a non-empty program name at argv[0]"))))

(define-condition nul-in-spawn-input-error (subprocess-local-error)
  ((field :initarg :field :reader nul-in-spawn-input-error-field))
  (:default-initargs :code :nul-in-spawn-input)
  (:documentation
   "A spawn input carries a null character.

The original's `validateNoNullByte' refuses one in any argv element, in the working
directory, and in an environment name or value: the platform hands each to the
kernel as a C string, so a null would silently truncate it at that boundary instead
of failing.")
  (:report (lambda (condition stream)
             (format stream "~a carries a null character, which the platform would read as its end"
                     (nul-in-spawn-input-error-field condition)))))

;;; ---------------------------------------------------------------------------
;;; The output dispositions
;;; ---------------------------------------------------------------------------

(define-condition invalid-output-mode-error (subprocess-local-error)
  ((mode :initarg :mode :reader invalid-output-mode-error-mode))
  (:default-initargs :code :invalid-output-mode)
  (:documentation
   "A spec's stdout or stderr disposition is outside the vocabulary.

An output mode is `:PIPE', `:INHERIT', or a collect plist, and this seam applies
no defaults, so a fourth shape is a malformed request rather than something to
guess at.  MODE is kept so the report can name what arrived.")
  (:report (lambda (condition stream)
             (format stream "subprocess output mode ~s is not :pipe, :inherit, or a collect plist"
                     (invalid-output-mode-error-mode condition)))))

;;; ---------------------------------------------------------------------------
;;; The control channel
;;; ---------------------------------------------------------------------------

(define-condition reserved-control-marker-error (subprocess-local-error)
  ((name :initarg :name :reader reserved-control-marker-error-name))
  (:default-initargs :code :reserved-control-marker)
  (:documentation
   "A caller tried to set the launch marker for the subprocess control channel.

The marker is the provider's to stamp, so a caller that supplies one is refused
rather than silently overridden; NAME is the reserved name exactly as the caller
spelled it, which is what the original interpolates.")
  (:report (lambda (condition stream)
             (format stream "~a is reserved for subprocess control-channel setup"
                     (reserved-control-marker-error-name condition)))))

(define-condition control-channel-unavailable-error (subprocess-local-error)
  ()
  (:default-initargs :code :control-channel-unavailable)
  (:documentation
   "A spec asked for the inherited control channel, which this port cannot open.

The original pushes the reserved descriptor into Node's stdio tuple and the child
opens it as descriptor seven.  A Common Lisp parent cannot reserve a numbered
descriptor for its child: SBCL's runner allocates the child's descriptors itself,
`sb-posix' has no `socketpair', and replacing a descriptor in the parent would
have to race every other thread in the image.  Its only consumer upstream is the
Linux-scope runner, which is not ported; see SPAWN.LISP.  A caller that asks for
the channel is refused here rather than handed a channel that never carries a
byte.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "subprocess-local: the inherited control channel cannot be reserved by this port"))))

;;; ---------------------------------------------------------------------------
;;; Teardown
;;; ---------------------------------------------------------------------------

(define-condition subprocess-teardown-error (subprocess-local-error)
  ((failures :initarg :failures :reader subprocess-teardown-error-failures))
  (:default-initargs :code :teardown-failed)
  (:documentation
   "Disposing the service failed to reach quiescence for more than one target.

The original answers the single failure as itself and the rest as an
`AggregateError'; here the single case signals that failure unchanged and this
class carries the plural case, so a caller that handles one still handles the
other.")
  (:report (lambda (condition stream)
             (format stream "local subprocess teardown failed: ~{~a~^; ~}"
                     (subprocess-teardown-error-failures condition)))))

;;; ---------------------------------------------------------------------------
;;; The terminal primitive
;;; ---------------------------------------------------------------------------

(define-condition terminal-argv-error (subprocess-local-error)
  ()
  (:default-initargs :code :terminal-argv)
  (:documentation
   "A terminal launch was asked for with no program to run.

The original refuses an absent or empty `argv[0]' before it resolves anything,
because a terminal with nothing to exec is a pty allocated for nobody.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "subprocess-local: terminal argv must contain a program"))))

(define-condition terminal-exited-error (subprocess-local-error)
  ()
  (:default-initargs :code :terminal-exited)
  (:documentation
   "A caller wrote to, or resized, a terminal whose process has already exited.

The original throws a bare `Error' for both, with the same sentence; a terminal that
has ended is not one a caller may still write to, and the distinction the two call
sites make is which member reported it, not what happened.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "terminal process has exited"))))

(define-condition terminal-foreground-error (subprocess-local-error)
  ((pid :initarg :pid :reader terminal-foreground-error-pid))
  (:default-initargs :code :terminal-foreground)
  (:documentation
   "No foreground process group could be resolved for a terminal.

Nothing to signal and nothing to interpret: the terminal may have no controlling
terminal at all — see TERMINAL.LISP on a launch without `setsid' — or its session
may not be in the process table any more.")
  (:report (lambda (condition stream)
             (format stream "cannot resolve foreground process group for terminal ~a"
                     (terminal-foreground-error-pid condition)))))

(define-condition terminal-kill-shell-error (subprocess-local-error)
  ()
  (:default-initargs :code :terminal-kill-shell)
  (:documentation
   "A caller asked for SIGKILL at the terminal's own shell.

Delivering it would end the shell without ending the session the handle owns, so the
caller is pointed at termination instead — which is a whole-session verb and the only
one that can answer for the descendants a SIGKILLed shell leaves behind.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "refusing to SIGKILL the terminal shell; terminate the terminal session instead"))))

(define-condition terminal-cleanup-error (subprocess-local-error)
  ((pids :initarg :pids :reader terminal-cleanup-error-pids))
  (:default-initargs :code :terminal-cleanup)
  (:documentation
   "Terminating a terminal left members of its session alive.

PIDS is what survived both tiers.  The original reports a single survivor as
`surviving pid: N' and several as `surviving pids: …'; one slot and one sentence
carry both readings here, because the count is not what a caller acts on.")
  (:report (lambda (condition stream)
             (format stream "terminal cleanup failed; surviving pid~p: ~{~a~^, ~}"
                     (length (terminal-cleanup-error-pids condition))
                     (terminal-cleanup-error-pids condition)))))

(define-condition unknown-terminal-signal-error (subprocess-local-error)
  ((signal :initarg :signal :reader unknown-terminal-signal-error-signal))
  (:default-initargs :code :unknown-terminal-signal)
  (:documentation
   "A terminal was asked to deliver a signal outside the seam's vocabulary.

The original's member is typed with the five-member `SubprocessTerminalSignal' union,
so a sixth spelling cannot reach the provider at all.  Nothing is typed here, so the
table that translates a keyword to a number is also where the vocabulary is checked,
and a signal it does not hold is refused rather than delivered as something else.")
  (:report (lambda (condition stream)
             (format stream "terminal signal ~s is not one of the five the seam permits"
                     (unknown-terminal-signal-error-signal condition)))))

(define-condition shell-activity-directory-error (subprocess-local-error)
  ()
  (:default-initargs :code :shell-activity-directory)
  (:documentation
   "A private shell-activity directory could not be created.

The original lets `mkdtempSync' throw; the retry loop that stands in for it has to
stop somewhere, and this is where.  The state file the integration writes records
the shell's pid, so a directory that cannot be made private is not used rather than
shared.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "subprocess-local: cannot create a private shell-activity directory"))))
