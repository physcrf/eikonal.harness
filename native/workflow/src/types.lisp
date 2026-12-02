;;;; types.lisp --- the workflow seam's vocabulary
;;;;
;;;; Port of `packages/workflow/workflow/src/types.ts' plus the identity block and
;;;; the typed failure.  The types are data here: a meta block and a plan are JSON
;;;; plists, and the error is a condition carrying the same stable codes.

(in-package #:eikonal.harness.native.workflow)

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(defconstant +workflow-engine-service-name+ 'workflow-engine
  "The service name an engine implementation provides, the original's
`workflowEngine'.

The native package's own WORKFLOW-ENGINE symbol, authored here rather than by an
implementation, because a context resolves a service by identity: a spelling
interned in another package would never reach the registration.  The compat
adapter's `:provide' entry maps an engine's native name onto this object.")

(alexandria:define-constant +workflow-error-codes+ '("SCRIPT_PARSE" "META_INVALID" "INVALID_ARGUMENT" "UNSUPPORTED_OPTION"
    "UNSUPPORTED_SCHEMA" "AGENT_CAP" "ITEM_CAP" "AGENT_START" "AGENT_RESULT"
    "RESULT_UNSERIALIZABLE" "CANCELLED")
  :test #'equalp
  :documentation "Every machine-routable fatal code a workflow failure may carry.

An ordinary child failure is not one of these: it resolves its plan item to null and lets the
run continue.  Every code here is fatal, so a combinator propagates it instead of nulling the
item; the flag exists so that distinction is explicit at every catch site rather than implied.")

(define-condition workflow-error (error)
  ((code :initarg :code :reader workflow-error-code
         :documentation "One of +WORKFLOW-ERROR-CODES+.")
   (message-text :initarg :message-text :reader workflow-error-message)
   (fatal :initarg :fatal :initform t :reader workflow-error-fatal-p))
  (:report (lambda (condition stream)
             (format stream "~a: ~a"
                     (workflow-error-code condition)
                     (workflow-error-message condition))))
  (:documentation
   "A workflow-seam failure with a machine-routable code.

FATAL drives the combinator discipline: a fatal failure aborts the run loudly, while an
ordinary child failure nulls its item."))

(defun fatal-workflow-error-p (condition)
  "Whether CONDITION is a workflow failure a combinator must propagate."
  (and (typep condition 'workflow-error) (workflow-error-fatal-p condition)))

(defun workflow-fail (code control &rest arguments)
  "Signal a fatal WORKFLOW-ERROR carrying CODE."
  (error 'workflow-error :code code :message-text (apply #'format nil control arguments)))

;;; ---------------------------------------------------------------------------
;;; The identity block
;;; ---------------------------------------------------------------------------

(defparameter +workflow-name-scanner+
  (ppcre:create-scanner "^[a-z0-9]+(?:-[a-z0-9]+)*$")
  "A kebab-case workflow name: the display and persistence key.")

(defstruct (workflow-phase (:constructor make-workflow-phase
                                (&key title detail provider model)))
  "One phase a plan may declare; phases are progress vocabulary, not structure."
  (title nil)
  (detail nil)
  (provider nil)
  (model nil))

(defstruct (workflow-meta (:constructor make-workflow-meta
                                (&key name description when-to-use phases)))
  "A run's validated identity block."
  (name nil)
  (description nil)
  (when-to-use nil)
  (phases '()))

(defun workflow-meta-from-json (value)
  "VALUE validated as a meta block, answering a WORKFLOW-META.

A name that is not kebab-case, a description that is not one non-empty line, or a phase that
is not an object is META_INVALID.  The model writes this block, so the refusal names the field
it has to fix."
  (unless (consp value)
    (workflow-fail "META_INVALID" "meta must be an object"))
  (let ((name (json-object-field value "name"))
        (description (json-object-field value "description"))
        (when-to-use (json-object-field value "whenToUse"))
        (phases (json-object-field value "phases")))
    (unless (and (stringp name) (ppcre:scan +workflow-name-scanner+ name))
      (workflow-fail "META_INVALID" "meta.name must be a kebab-case identifier"))
    (unless (and (stringp description)
                 (plusp (length (string-trim '(#\Space #\Tab) description)))
                 (null (position #\Newline description)))
      (workflow-fail "META_INVALID" "meta.description must be one non-empty line"))
    (when (and when-to-use (not (stringp when-to-use)))
      (workflow-fail "META_INVALID" "meta.whenToUse must be a string when present"))
    (let ((parsed '()))
      (when phases
        (unless (vectorp phases)
          (workflow-fail "META_INVALID" "meta.phases must be an array"))
        (loop for entry across phases
              do (unless (consp entry)
                   (workflow-fail "META_INVALID" "every meta.phases entry must be an object"))
                 (let ((title (json-object-field entry "title")))
                   (unless (and (stringp title) (plusp (length title)))
                     (workflow-fail "META_INVALID" "every meta.phases entry needs a non-empty title"))
                   (dolist (key '("detail" "provider" "model"))
                     (let ((member (json-object-field entry key)))
                       (when (and member (not (stringp member)))
                         (workflow-fail "META_INVALID" "meta.phases.~a must be a string when present" key))))
                   (push (make-workflow-phase
                          :title title
                          :detail (json-object-field entry "detail")
                          :provider (json-object-field entry "provider")
                          :model (json-object-field entry "model"))
                         parsed))))
      (make-workflow-meta :name name
                          :description description
                          :when-to-use when-to-use
                          :phases (nreverse parsed)))))

(defun workflow-meta-to-json (meta)
  "META projected onto its wire member names, for an event payload."
  (append (list "name" (workflow-meta-name meta)
                "description" (workflow-meta-description meta))
          (when (workflow-meta-when-to-use meta)
            (list "whenToUse" (workflow-meta-when-to-use meta)))
          (when (workflow-meta-phases meta)
            (list "phases"
                  (coerce (loop for phase in (workflow-meta-phases meta)
                                collect (append
                                         (list "title" (workflow-phase-title phase))
                                         (when (workflow-phase-detail phase)
                                           (list "detail" (workflow-phase-detail phase)))
                                         (when (workflow-phase-provider phase)
                                           (list "provider" (workflow-phase-provider phase)))
                                         (when (workflow-phase-model phase)
                                           (list "model" (workflow-phase-model phase)))))
                          'vector)))))
