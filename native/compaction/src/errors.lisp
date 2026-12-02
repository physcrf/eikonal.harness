;;;; errors.lisp --- the refusals the compaction seam authors itself
;;;;
;;;; Port of the refusal sites of `compaction/src' (index.ts and tool-pairing.ts).
;;;; Upstream writes five: the abstract-erasure guard is implicit in `abstract',
;;;; `ManualCompactionError' is a declared class, and `tool-pairing.ts' throws three
;;;; bare `Error's.  Three differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the tool-pairing classes are
;;;;     new information rather than a ported shape.  COMPACTION-ERROR-CODE is the
;;;;     programmatic tag and no caller parses a report.
;;;;   MANUAL-COMPACTION-ERROR keeps the original's own two fields
;;;;     Upstream it is a declared class, not a bare `Error': it carries the stable
;;;;     failure class in `code' and the backend diagnostic in `message'.  Those
;;;;     stay two slots with two readers, and its report is the message, which is
;;;;     what a `search' over `princ-to-string' matches.
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it: one place a message can be wrong.
;;;;
;;;; The family is re-homed here from the retired legacy package.  Every provider
;;;; and consumer now names one class, so a handler around COMPACTION-ERROR catches
;;;; every refusal whichever side signals it.

(in-package #:eikonal.harness.native.compaction)

;;; ---------------------------------------------------------------------------
;;; The base conditions
;;; ---------------------------------------------------------------------------

(define-condition compaction-error (error)
  ((code :initarg :code :reader compaction-error-code))
  (:documentation
   "Base for every refusal the compaction seam authors itself.

CODE is the stable machine-readable tag — `:UNIMPLEMENTED-OPERATION',
`:ABSTRACT-COMPACTION-ENGINE', `:TOOL-PAIRING' — and is what a caller routes on.
Every subclass that states its own report prints the wording the original threw,
so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (compaction-error-code condition)))))

(define-condition manual-compaction-error (error)
  ((code :initarg :code :reader manual-compaction-error-code)
   (message :initarg :message :reader manual-compaction-error-message))
  (:documentation
   "One classified manual-compaction failure, suitable for a direct result.

CODE is the stable failure class — `:BUSY', `:CANCELLED', `:CHANGED', `:SUMMARY',
`:COMMIT', or `:PERSISTENCE' — and MESSAGE is the backend diagnostic.  The
`:BUSY' class may also originate from any compaction entry path, because the
shared durable-lock assertions throw it from automatic compaction too.

Not a COMPACTION-ERROR: upstream this is a declared class of its own, and its
`code' names a failure class rather than one of the seam's own refusal sites.")
  (:report (lambda (condition stream)
             (format stream "~a" (manual-compaction-error-message condition)))))

;;; ---------------------------------------------------------------------------
;;; The seam's own refusals
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-error (compaction-error)
  ((object-class :initarg :object-class :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "One abstract engine member was called and the implementation owes nothing.

The original's `abstract' erases at runtime, so a concrete engine that omits a
member fails at the call; nothing is abstract here, so the base method signals
this instead, naming the class and the operation.  A second implementation
registering under the same context is cordis' own duplicate-service refusal and
not this one.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~(~a~)"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))

(define-condition abstract-compaction-engine-error (compaction-error)
  ()
  (:default-initargs :code :abstract-compaction-engine)
  (:documentation
   "The abstract seam itself was mounted as a composition row.

`abstract' erases at runtime upstream, so a composition row naming this package
would register a `compaction' service with no method implementations and fail far
from the misconfiguration.  The constructor refuses instead, which is the loud
failure a build-time `abstract' buys.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream
                     "@deepseek-ai/dsh-compaction is the abstract compaction engine ~
                      seam; load an implementation such as ~
                      @deepseek-ai/dsh-compaction-basic instead"))))

(define-condition tool-pairing-error (compaction-error)
  ((message :initarg :message :reader tool-pairing-error-message))
  (:default-initargs :code :tool-pairing)
  (:documentation
   "One surface the tool-pairing fold refuses to read.

Upstream this is a bare `Error' thrown at three sites — a surface seq with no
matching session event, a result with no preceding open call, and a seq outside
current membership.  MESSAGE is the exact text the original threw, because that
is what a caller matches with `search'.")
  (:report (lambda (condition stream)
             (format stream "~a" (tool-pairing-error-message condition)))))
