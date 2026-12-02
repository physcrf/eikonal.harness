;;;; errors.lisp --- the refusals the skill registry authors itself
;;;;
;;;; Port of the plain throws in `packages/skill/skill/src/index.ts'.
;;;; The original reaches for `TypeError' at the candidate and definition
;;;; boundaries, a bare `Error' for a reserved or duplicate provider name, for a
;;;; failed configuration bound, for a disposed registration's abort reason, and
;;;; for the winning definition's name mismatch; here each family gets a
;;;; condition class on one module root, so a caller routes on a code instead of
;;;; on wording a report happens to carry.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per family, on a root of its own
;;;;     `TypeError' and `Error' carry no domain type, so the classes are new
;;;;     information rather than a ported shape.  SKILL-ERROR-CODE is the
;;;;     programmatic tag, on the pattern the sibling modules set; no caller
;;;;     parses a report.  The base inherits the bare `error' and is named for
;;;;     the module.
;;;;   The sentence is reproduced verbatim, carried in a slot
;;;;     The original interpolates the provider and skill names into its
;;;;     diagnostics — `skill provider "x" returned invalid skill name "y"' and
;;;;     friends — and a ported test asserts those substrings, so the boundary
;;;;     families keep the rendered sentence in a MESSAGE slot rather than
;;;;     rebuilding it from parts.  The three families that spell one fixed
;;;;     sentence read their slots instead.
;;;;   The abort reason is re-signalled, not wrapped, only when it is one
;;;;     The original's `toError' answers an `Error' reason as it stands and
;;;;     wraps any other value.  Here a condition reason is re-signalled by the
;;;;     caller of ABORT-SIGNAL-REASON, so only a non-condition reason reaches
;;;;     SKILL-THROWN-ERROR, whose slot is always a string.

(in-package #:eikonal.harness.native.skill)


;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition skill-error (error)
  ((code :initarg :code :reader skill-error-code))
  (:documentation
   "Base for every refusal the skill registry authors itself.

CODE is the stable machine-readable tag — `:already-registered',
`:provider-name-reserved', `:provider-disposed', `:invalid-config',
`:invalid-provider-output', `:invalid-candidate', `:invalid-registration',
`:invalid-definition', `:thrown-value' — and is what a caller routes on.  Every
subclass reports the wording the original threw, so a surface that renders this
family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (skill-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The three fixed sentences
;;; ---------------------------------------------------------------------------

(define-condition skill-provider-already-registered-error (skill-error)
  ((name :initarg :name
         :reader skill-provider-already-registered-error-name)
   (scoped :initarg :scoped
           :reader skill-provider-already-registered-error-scoped-p))
  (:default-initargs :code :already-registered)
  (:documentation
   "One layer already owns a provider under the name being registered.

The two sentences differ by ownership, so the class reads SCOPED rather than
carrying one fixed report: the global sentence says nothing about scopes, and the
scoped one names the collision as belonging to one scope.")
  (:report (lambda (condition stream)
             (format stream "a skill provider named \"~a\" is already registered~a"
                     (skill-provider-already-registered-error-name condition)
                     (if (skill-provider-already-registered-error-scoped-p condition)
                         " in this scope"
                         "")))))

(define-condition skill-provider-name-reserved-error (skill-error)
  ((name :initarg :name :reader skill-provider-name-reserved-error-name))
  (:default-initargs :code :provider-name-reserved)
  (:documentation
   "A provider tried to claim the name the registry reserves for runtime skills.")
  (:report (lambda (condition stream)
             (format stream "\"~a\" is reserved for runtime skill registrations"
                     (skill-provider-name-reserved-error-name condition)))))

(define-condition skill-provider-disposed-error (skill-error)
  ((name :initarg :name :reader skill-provider-disposed-error-name))
  (:default-initargs :code :provider-disposed)
  (:documentation
   "The abort reason a provider registration's lifetime signal fires with.

The registration's own disposer aborts the signal, so an in-flight `list' the
provider settled on that lifetime observes exactly this sentence.")
  (:report (lambda (condition stream)
             (format stream "skill provider \"~a\" disposed"
                     (skill-provider-disposed-error-name condition)))))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(define-condition skill-config-error (skill-error)
  ((name :initarg :name :reader skill-config-error-name)
   (minimum :initarg :minimum :reader skill-config-error-minimum)
   (value :initarg :value :reader skill-config-error-value))
  (:default-initargs :code :invalid-config)
  (:documentation
   "One bounded configuration member was not an integer at or above its floor.

The original's `assertPositiveInteger' names the member and the floor, so the
class reads all three rather than carrying a rendered sentence.")
  (:report (lambda (condition stream)
             (format stream "skill: ~a must be an integer greater than or equal to ~d"
                     (skill-config-error-name condition)
                     (skill-config-error-minimum condition)))))

;;; ---------------------------------------------------------------------------
;;; The provider and definition boundaries
;;; ---------------------------------------------------------------------------

(define-condition skill-provider-output-error (skill-error)
  ((message :initarg :message :reader skill-provider-output-error-message))
  (:default-initargs :code :invalid-provider-output)
  (:documentation
   "A provider's `list' answered something that is neither an array nor an
observation.

The original throws a `TypeError' naming the provider, and that sentence is the
identity a caller matches, so it is kept whole in MESSAGE.")
  (:report (lambda (condition stream)
             (write-string (skill-provider-output-error-message condition) stream))))

(define-condition skill-provider-candidate-error (skill-error)
  ((message :initarg :message :reader skill-provider-candidate-error-message))
  (:default-initargs :code :invalid-candidate)
  (:documentation
   "A provider returned a candidate that failed admission.

The original throws a `TypeError' or an `Error' at each of the eleven checks,
naming the provider and the candidate and the violated member; that sentence is
kept whole in MESSAGE.")
  (:report (lambda (condition stream)
             (write-string (skill-provider-candidate-error-message condition) stream))))

(define-condition skill-registration-error (skill-error)
  ((message :initarg :message :reader skill-registration-error-message))
  (:default-initargs :code :invalid-registration)
  (:documentation
   "A runtime skill registration failed its own admission.

The original checks three things before a runtime contribution enters a layer —
the name grammar, a non-empty description, and the invocation policy — and each
refusal names the skill, so the sentence is kept whole in MESSAGE.")
  (:report (lambda (condition stream)
             (write-string (skill-registration-error-message condition) stream))))

(define-condition skill-definition-error (skill-error)
  ((message :initarg :message :reader skill-definition-error-message))
  (:default-initargs :code :invalid-definition)
  (:documentation
   "A definition loaded from a provider failed validation.

The original validates the loaded body, not just the candidate that addressed it,
because a provider's parser or remote source is untrusted; each refusal names the
skill and the violated member, so the sentence is kept whole in MESSAGE.")
  (:report (lambda (condition stream)
             (write-string (skill-definition-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(define-condition skill-thrown-error (skill-error)
  ((message :initarg :message :reader skill-thrown-error-message))
  (:default-initargs :code :thrown-value)
  (:documentation
   "A caller aborted a lookup with a reason that is not a condition.

The original's `toError' passes an `Error' reason through and wraps any other
value; here a condition reason is re-signalled whole before this class is
reached, so MESSAGE is always the rendered remainder.")
  (:report (lambda (condition stream)
             (write-string (skill-thrown-error-message condition) stream))))
