;;;; errors.lisp --- the refusals the skill tool and catalog author themselves
;;;;
;;;; Port of the plain throws in `packages/skill/tool-skill/src/index.ts'.
;;;; The original reaches for a bare `Error' at five sites: a failed configuration
;;;; bound, an invalid tool argument, a skill that never resolved, a skill whose
;;;; policy forbids model invocation, and a session log whose sequence number
;;;; cannot be read.  Here each gets a condition class on one module root, so a
;;;; caller routes on a code instead of on wording a report happens to carry.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per family, on a root of its own
;;;;     A bare `Error' carries no domain type, so the classes are new
;;;;     information rather than a ported shape.  TOOL-SKILL-ERROR-CODE is the
;;;;     programmatic tag, on the pattern the sibling modules set; no caller
;;;;     parses a report.  The base inherits the bare `error' and is named for
;;;;     the module.
;;;;   The sentence is reproduced verbatim, carried in slots
;;;;     The original interpolates the skill name and the sequence number into
;;;;     its diagnostics — `skill "x" is unknown or no longer available' and
;;;;     friends — and the ported tests assert those substrings, so each class
;;;;     reads its slots rather than carrying one rendered sentence.

(in-package #:eikonal.harness.native.tool-skill)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition tool-skill-error (error)
  ((code :initarg :code :reader tool-skill-error-code))
  (:documentation
   "Base for every refusal the skill tool and its catalog author themselves.

CODE is the stable machine-readable tag — `:invalid-config',
`:invalid-skill-argument', `:unknown-skill', `:not-model-invocable',
`:unreadable-catalog-seq' — and is what a caller routes on.  Every subclass
reports the wording the original threw, so a surface that renders this family
renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (tool-skill-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(define-condition tool-skill-config-error (tool-skill-error)
  ((name :initarg :name :reader tool-skill-config-error-name)
   (minimum :initarg :minimum :reader tool-skill-config-error-minimum)
   (value :initarg :value :reader tool-skill-config-error-value))
  (:default-initargs :code :invalid-config)
  (:documentation
   "One bounded configuration member was not an integer at or above its floor.

The original's `assertPositiveInteger' names the member and the floor, so the
class reads all three rather than carrying a rendered sentence.")
  (:report (lambda (condition stream)
             (format stream "tool-skill: ~a must be an integer greater than or equal to ~d"
                     (tool-skill-config-error-name condition)
                     (tool-skill-config-error-minimum condition)))))

;;; ---------------------------------------------------------------------------
;;; The skill tool's refusals
;;; ---------------------------------------------------------------------------

(define-condition invalid-skill-argument-error (tool-skill-error)
  ((name :initarg :name :reader invalid-skill-argument-error-name))
  (:default-initargs :code :invalid-skill-argument)
  (:documentation
   "The tool was called with a name the public skill grammar does not admit.

The registry would answer NIL for such a name anyway; refusing it here is what
tells the model it spelled an argument wrong rather than named a skill that is
not there.")
  (:report (lambda (condition stream)
             (format stream "invalid skill name \"~a\""
                     (invalid-skill-argument-error-name condition)))))

(define-condition unknown-skill-error (tool-skill-error)
  ((name :initarg :name :reader unknown-skill-error-name))
  (:default-initargs :code :unknown-skill)
  (:documentation
   "The named skill neither resolved nor survived being loaded.

One class for both arms, because the original spells the same sentence at each:
what the caller learns is that the name is not usable now, not which of the two
lookups said so.")
  (:report (lambda (condition stream)
             (format stream "skill \"~a\" is unknown or no longer available"
                     (unknown-skill-error-name condition)))))

(define-condition skill-not-model-invocable-error (tool-skill-error)
  ((name :initarg :name :reader skill-not-model-invocable-error-name))
  (:default-initargs :code :not-model-invocable)
  (:documentation
   "The named skill exists but its policy keeps it off the model's surface.

Checked twice — on the summary and again on the loaded definition — because the
two lookups resolve independently and a provider may have changed its answer
between them.")
  (:report (lambda (condition stream)
             (format stream "skill \"~a\" is not available for model invocation"
                     (skill-not-model-invocable-error-name condition)))))

;;; ---------------------------------------------------------------------------
;;; The catalog's refusal
;;; ---------------------------------------------------------------------------

(define-condition tool-skill-aborted-error (tool-skill-error)
  ((reason :initarg :reason :reader tool-skill-aborted-error-reason))
  (:default-initargs :code :aborted)
  (:documentation
   "A step listener found the caller's signal already aborted.

REASON is the signal's reason rendered to a string — a condition reason is
re-signalled whole before this class is reached, so the slot is always a string
and the report prints it as the original's `throwIfAborted' would have thrown
the reason itself.")
  (:report (lambda (condition stream)
             (write-string (tool-skill-aborted-error-reason condition) stream))))

(define-condition catalog-seq-error (tool-skill-error)
  ((seq :initarg :seq :reader catalog-seq-error-seq))
  (:default-initargs :code :unreadable-catalog-seq)
  (:documentation
   "A sequence number below the session's current length could not be read.

The catalog walks the log backwards to find its own last publication, so a gap
means the log moved under the read rather than that the catalog is absent, and
answering `nothing published' would republish a catalog the model already has.")
  (:report (lambda (condition stream)
             (format stream "skill catalog cannot read seq ~d below the current Session length"
                     (catalog-seq-error-seq condition)))))
