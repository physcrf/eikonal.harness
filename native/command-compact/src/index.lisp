;;;; index.lisp --- the human-facing /compact command
;;;;
;;;; Port of `command-compact/src/index.ts'.  The command is argument-free: it
;;;; asks the registered compaction engine for one explicit manual compaction of
;;;; the invoking agent, reports the shadowed-item and token accounting, and maps
;;;; the seam's expected manual failures to concise human-only results.  A
;;;; cancellation is not an expected failure: an aborted dispatching request
;;;; answers its own stable "Compaction cancelled." whether or not the backend
;;;; also classified the failure.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   The plugin is a DEFPLUGIN and the injected names are symbols
;;;;     `export const name = \'command-compact\'' and
;;;;     `inject = [\'commands\', \'compaction\']' name the plugin and its mandatory
;;;;     services.  A `defplugin' names it by the symbol it is defined with, and
;;;;     `:inject' lists the service names this port resolves by.
;;;;   Registration is a plain call, and the lifecycle drain has no counterpart
;;;;     The original registers inside a generator effect whose teardown awaits the
;;;;     in-flight handler promises.  A Common Lisp handler is synchronous and
;;;;     COMMAND-RUNTIME-REGISTER already files the registration as an effect on
;;;;     the registering fiber, so disposing the plugin unregisters the command
;;;;     with nothing left to drain.
;;;;   The failure text table is a value
;;;;     `switch (error.code)' with a `default: assertNever' becomes one alist
;;;;     lookup plus ASSERT-NEVER, so the closed union and the texts cannot drift.
;;;;   `error instanceof ManualCompactionError' is a TYPEP test
;;;;     Every other throw is re-signalled untouched, as the original's bare
;;;;     `throw error' does — which is why the whole handler is guarded rather
;;;;     than only the seam.
;;;;   The abort check reads the invocation's signal
;;;;     `invocation.signal.aborted' is ABORT-SIGNAL-ABORTED-P over
;;;;     EIKONAL.HARNESS.UTIL.TIMEOUT's abort signal; it runs BEFORE the classification, so a
;;;;     cancellation wins over a backend's own `:CANCELLED' result.
;;;;   `CommandDefinitionId' is a string and its brand is not ported
;;;;     An identity is the plain string COMMAND-DEFINITION-ID answers unchanged.

(in-package #:eikonal.harness.native.command-compact)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +command-compact-name+ 'command-compact
  "The plugin's name, as the symbol it is defined with.")

(defparameter +command-compact-inject+
  (list +commands-service-name+ +compaction-service-name+)
  "The services the plugin's activation waits for: the command registry it
registers into and the compaction engine it drives.")

(alexandria:define-constant +compact-usage+ "Usage: /compact (no arguments)"
  :test #'equalp
  :documentation "The one-line rejection of any argument, which the command takes none of.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +manual-failure-texts+ '((:busy . "Compaction is unavailable because this process has an active compaction, or the agent is not idle.")
    (:cancelled . "Compaction cancelled.")
    (:changed . "The history selected for compaction changed before it could be replaced. The attempt is recorded in the session log.")
    (:summary . "Compaction could not produce a useful summary. The attempt is recorded in the session log.")
    (:commit . "Compaction did not finish cleanly; some session history may have changed. Inspect the current session state before retrying.")
    (:persistence . "Compaction finished, but the session could not be saved."))
  :test #'equalp
  :documentation "One human-only result text per expected manual-compaction failure class.

The keys are exactly +EIKONAL.HARNESS.COMPACTION.COMPACTION:+MANUAL-COMPACTION-ERROR-CODES+;
ASSERT-NEVER in EXPECTED-FAILURE is what keeps the two in step if the union ever
grows.")

;;; ---------------------------------------------------------------------------
;;; The failure mapping
;;; ---------------------------------------------------------------------------

(defun expected-failure (error)
  "Convert one expected manual-compaction ERROR into a concise human-only result.

ERROR is a EIKONAL.HARNESS.COMPACTION.COMPACTION:MANUAL-COMPACTION-ERROR whose `:CODE' names
the failure class.  A class outside the closed union is a programming error, not a
result, which is what the original's `assertNever' backstop buys."
  (let ((code (manual-compaction-error-code error)))
    (list :kind :error
          :text (or (cdr (assoc code +manual-failure-texts+))
                    (assert-never code "manual compaction error code")))))

;;; ---------------------------------------------------------------------------
;;; The executor
;;; ---------------------------------------------------------------------------

(defun execute-compact (ctx compaction invocation)
  "Execute one argument-free manual compaction request.

CTX carries the compaction engine; INVOCATION is the command registry's own
invocation plist, whose `:AGENT', `:SIGNAL', `:COMMAND-ID', and `:RAW-INPUT' this
reads.  Answers a `CommandResult' plist.

An argument is rejected before the engine is asked anything, so a rejected
request reaches no backend.  A NIL result is a successful no-op, because no safe
useful range existed.  Any failure is settled here: an aborted dispatching request
answers its own cancellation text, an expected manual failure is mapped, and every
other condition is re-signalled."
  (if (plusp (length (string-trim '(#\Space #\Tab #\Newline #\Return)
                                  (getf invocation :raw-input))))
      (list :kind :error :text +compact-usage+)
      (handler-case
          (let ((result (compaction-engine-compact-now
                         compaction
                         (getf invocation :agent)
                         (getf invocation :signal)
                         (getf invocation :command-id))))
            (if (null result)
                (list :kind :success :text "No compactable history yet.")
                (list :kind :success
                      :text (format nil "Compacted ~d history items (~~~d tokens)."
                                    (length (compaction-result-shadowed-seqs result))
                                    (compaction-result-shadowed-token-count result))
                      :source-event-seq (compaction-result-summary-seq result))))
        (error (condition)
          (let ((signal (getf invocation :signal)))
            (cond
              ((and signal (abort-signal-aborted-p signal))
               (list :kind :error :text "Compaction cancelled."))
              ((typep condition 'manual-compaction-error)
               (expected-failure condition))
              (t (error condition))))))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun register-command-compact (ctx runtime compaction)
  "Register the argument-free `/compact' command for every composed adapter.

CTX is the registering context, which decides the command's layer and owns the
registration: disposing that fiber unregisters the command.  The definition
declares no `input', so a request that submits attachments is refused by the
registry before this command runs — the original's shape, which takes no
arguments at all."
  (command-runtime-register
   runtime
   ctx
   (list "definitionId" (command-definition-id "@deepseek-ai/dsh-command-compact")
         "name" "compact"
         "description" "Compact older conversation history"
         "handler" (lambda (invocation) (execute-compact ctx compaction invocation)))))

(define-service command-compact-service
    (:documentation
     "The `/compact` command: the registry it registers into and the engine it drives.

CONTEXT is the registration context (it decides the command's layer).")
  ((context :initarg :context :reader command-compact-service-context)
   (runtime :initarg :runtime :reader command-compact-service-runtime)
   (compaction :initarg :compaction :reader command-compact-service-compaction)
   (disposers :initform '() :accessor command-compact-service-disposers)))

(defmethod activate ((service command-compact-service))
  (setf (command-compact-service-disposers service)
        (list (register-command-compact (command-compact-service-context service)
                                        (command-compact-service-runtime service)
                                        (command-compact-service-compaction service))))
  service)

(defmethod deactivate ((service command-compact-service))
  (dolist (dispose (command-compact-service-disposers service))
    (funcall dispose))
  (setf (command-compact-service-disposers service) '())
  (values))
