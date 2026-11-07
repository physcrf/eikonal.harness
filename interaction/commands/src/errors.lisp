;;;; errors.lisp --- the refusals the command registry authors itself
;;;;
;;;; Port of the plain throws in `packages/interaction/commands/src/index.ts'.
;;;; The original reaches for `TypeError' at every definition and result
;;;; boundary, a bare `Error' for a duplicate file-receipt resolver, and an
;;;; `Error' for an abort reason; here each family gets a condition class on one
;;;; module root, so a caller routes on a code instead of on wording a report
;;;; happens to carry.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per family, on a root of its own
;;;;     `TypeError' and `Error' carry no domain type, so the classes are new
;;;;     information rather than a ported shape.  COMMANDS-ERROR-CODE is the
;;;;     programmatic tag, on the pattern the sibling modules set; no caller
;;;;     parses a report.  The base inherits the bare `error' and is named for
;;;;     the module, as every sibling module's base is.
;;;;   The sentence is reproduced verbatim, carried in a slot
;;;;     The original interpolates the offending command name into its
;;;;     diagnostics — `command "x" description must be a string' and friends —
;;;;     and the ported tests assert those substrings, so the two boundary
;;;;     families keep the rendered sentence in a MESSAGE slot rather than
;;;;     rebuilding it from parts.  The duplicate-registration family is the one
;;;;     that reads its slots, because it spells two different sentences.
;;;;   The abort reason is re-signalled, not wrapped, only when it is one
;;;;     `abortError' returns an `Error' reason as it stands and wraps any other
;;;;     value.  Here a condition reason is re-signalled by the caller of
;;;;     ABORT-SIGNAL-REASON, so only a non-condition reason reaches
;;;;     COMMAND-ABORTED-ERROR, whose slot is always a string.

(in-package #:eikonal.harness.interaction.commands)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition commands-error (error)
  ((code :initarg :code :reader commands-error-code))
  (:documentation
   "Base for every refusal the command registry authors itself.

CODE is the stable machine-readable tag — `:invalid-command-definition',
`:invalid-command-result', `:already-registered', `:receipt-resolver-registered',
`:aborted' — and is what a caller routes on.  Every subclass reports the wording
the original threw, so a surface that renders this family renders what it
rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (commands-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The definition and result boundaries
;;; ---------------------------------------------------------------------------

(define-condition invalid-command-definition-error (commands-error)
  ((message :initarg :message :reader invalid-command-definition-error-message))
  (:default-initargs :code :invalid-command-definition)
  (:documentation
   "A command definition failed metadata validation before it reached a UI.

The original throws a `TypeError' at each of the eight checks; the rendered
sentence is the identity a caller matches, so it is kept whole in MESSAGE.")
  (:report (lambda (condition stream)
             (write-string (invalid-command-definition-error-message condition)
                           stream))))

(define-condition invalid-command-result-error (commands-error)
  ((message :initarg :message :reader invalid-command-result-error-message))
  (:default-initargs :code :invalid-command-result)
  (:documentation
   "A handler returned a value that is not a well-formed CommandResult.

The registry detaches an untrusted handler result at its boundary, so the
`TypeError' the original throws names the command and the violated member; that
sentence is kept whole in MESSAGE.")
  (:report (lambda (condition stream)
             (write-string (invalid-command-result-error-message condition)
                           stream))))

;;; ---------------------------------------------------------------------------
;;; Duplicate registration
;;; ---------------------------------------------------------------------------

(define-condition command-already-registered-error (commands-error)
  ((name :initarg :name :reader command-already-registered-error-name)
   (scoped :initarg :scoped :reader command-already-registered-error-scoped-p))
  (:default-initargs :code :already-registered)
  (:documentation
   "One layer already owns a command under the name being registered.

The two sentences differ by ownership, so the class reads SCOPED rather than
carrying one fixed report: a global collision points the caller at the per-agent
plugin seam, and a scoped one names its own scope.")
  (:report (lambda (condition stream)
             (if (command-already-registered-error-scoped-p condition)
                 (format stream "command \"~a\" is already registered in this scope"
                         (command-already-registered-error-name condition))
                 (format stream
                         "command \"~a\" is already registered (for a per-agent variant, mount a command-injected plugin under that agent's `agent.ctx`)"
                         (command-already-registered-error-name condition))))))

;;; ---------------------------------------------------------------------------
;;; The file-receipt resolver
;;; ---------------------------------------------------------------------------

(define-condition command-receipt-resolver-error (commands-error)
  ()
  (:default-initargs :code :receipt-resolver-registered)
  (:documentation
   "A second file-receipt resolver was registered on one runtime.

The resolver is the sole authority for staged uploads, so the refusal is fixed
wording that names no value.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "commands: a file receipt resolver is already registered"
                           stream))))

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(define-condition command-aborted-error (commands-error)
  ((reason :initarg :reason :reader command-aborted-error-reason))
  (:default-initargs :code :aborted)
  (:documentation
   "The dispatching UI request's signal was already aborted.

REASON is the signal's reason rendered to a string — a condition reason is
re-signalled whole before this class is reached — and the report prints it, as
the original's `command aborted' default covers a reason it cannot name.")
  (:report (lambda (condition stream)
             (write-string (command-aborted-error-reason condition) stream))))
