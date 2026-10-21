;;;; errors.lisp --- the refusals the local sandbox provider authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; `packages/sandbox/sandbox-local/src/index.ts'.  The original throws an
;;;; undifferentiated `Error' at every one of them, so the only thing a caller can
;;;; match is the wording.  Each refusal therefore gets a condition class here, and
;;;; the reports reproduce that wording exactly: the text is what a surface renders
;;;; and what the module's cases match with `search'.
;;;;
;;;; The class the pre-existing fail-closed refusal uses — SANDBOX-UNAVAILABLE-ERROR
;;;; in EIKONAL.HARNESS.SANDBOX.SANDBOX — is not touched here: it is already a typed refusal
;;;; that travels with its code, and the provider signals it through its own
;;;; constructor.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new information
;;;;     rather than a ported shape.  SANDBOX-LOCAL-ERROR-CODE is the programmatic
;;;;     tag, on the pattern SANDBOX-ERROR-CODE already set; no caller parses a
;;;;     report.  The base inherits the bare `error' rather than
;;;;     SANDBOX-UNAVAILABLE-ERROR, because a malformed configuration is not a
;;;;     missing backend — the sibling module's reading, for the same reason.
;;;;
;;;;   Every sentence stays its own class
;;;;     The four sentences here are each their own wording, and none of them
;;;;     interpolates a value the caller needs, so no class carries a slot: the
;;;;     report is the whole of what a caller can match, exactly as upstream.

(in-package #:eikonal.harness.sandbox.sandbox-local)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition sandbox-local-error (error)
  ((code :initarg :code :reader sandbox-local-error-code))
  (:documentation
   "Base for every refusal the local sandbox provider authors itself.

CODE is the stable machine-readable tag — `:invalid-probe-timeout',
`:runner-without-signatures' — and is what a caller routes on.  Every subclass
reports the wording the original threw, so a surface that renders this family
renders what it rendered before.")
  (:report (lambda (condition stream)
             ;; The code is a keyword; STRING strips the leading colon so the
             ;; report reads as a tag rather than as reader syntax.
             (format stream "~(~a~)" (string (sandbox-local-error-code condition))))))

;;; ---------------------------------------------------------------------------
;;; The runner-override pairing
;;; ---------------------------------------------------------------------------
;;; The custom runner is an operator assertion: it speaks a bwrap-compatible
;;; profile and reports its own failures.  Both halves are therefore required
;;; together, and each missing half is its own sentence.

(define-condition runner-signatures-without-runner-error (sandbox-local-error)
  ()
  (:default-initargs :code :runner-signatures-without-runner)
  (:documentation
   "Failure signatures arrived without the runner they describe.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "sandbox-local: runnerFailureSignatures requires runnerCommand"))))

(define-condition runner-without-signatures-error (sandbox-local-error)
  ()
  (:default-initargs :code :runner-without-signatures)
  (:documentation
   "A custom runner arrived without the failure signatures a runner failure is
recognised by, which would make a broken runner indistinguishable from a denied
command.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "sandbox-local: runnerCommand requires at least one runnerFailureSignatures entry"))))

(define-condition invalid-runner-signature-error (sandbox-local-error)
  ()
  (:default-initargs :code :invalid-runner-signature)
  (:documentation
   "One of the configured failure signatures is blank or spans more than one line,
so it could never match a single stderr line.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "sandbox-local: runnerFailureSignatures entries must be non-empty single-line strings"))))

;;; ---------------------------------------------------------------------------
;;; The numeric bound
;;; ---------------------------------------------------------------------------

(define-condition invalid-probe-timeout-error (sandbox-local-error)
  ()
  (:default-initargs :code :invalid-probe-timeout)
  (:documentation
   "The probe timeout is not a positive finite number.  Node reads a zero timeout
as NO timeout, so an unvalidated zero would silently mean the opposite of what the
field promises; the sentence names the caller-facing field spelling.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "sandbox-local: probeTimeoutMs must be a positive finite number"))))
