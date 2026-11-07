;;;; errors.lisp --- the refusals the settings service authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites across
;;;; packages/settings/settings/src.  The original throws an undifferentiated
;;;; `Error' at every one of them, so the only thing a caller can match is the
;;;; wording.  Each refusal therefore gets a condition class here, the collection
;;;; CORE/SESSION, CORE/AGENT-LOOP, CORE/SYSTEM-PROMPT, CORE/TOOLS,
;;;; LLM/DEEPSEEK, LLM/LLM, and the two boot modules already performed for their
;;;; own modules, and the reports reproduce that wording exactly: the text is what
;;;; a surface renders and what every test in this module matches with `search'.
;;;;
;;;; This file does not touch the class that predates it —
;;;; SETTINGS-CONFLICT-ERROR.  It is already a typed refusal a caller matches by
;;;; type and a wire layer maps by its SETTINGS_CONFLICT code, so it answers
;;;; "what kind of refusal is this" on its own; what is here is the refusals that
;;;; had no type at all.  A conflicted write is not one of them.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  SETTINGS-ERROR-CODE is the
;;;;     programmatic tag, on the pattern SESSION-ERROR-CODE already set; no
;;;;     caller parses a report.  The base inherits the bare `error' rather than
;;;;     SETTINGS-CONFLICT-ERROR, because the pre-existing class is a separate
;;;;     root and a refusal is not a conflicted write; it is named for the module,
;;;;     as every sibling module's base is.
;;;;   A report is derived from the condition's own slots
;;;;     Every refusal names a value the caller needs — the namespace whose write
;;;;     was refused, the provider class that implements nothing, the offending
;;;;     path a value sits at — so that value is a slot and the report is computed
;;;;     from it, which is SESSION-PERSISTENCE's reading: one place a message can
;;;;     be wrong instead of two.
;;;;   Every sentence stays its own class
;;;;     The sentences here are each their own wording — "is not registered"
;;;;     against "is already registered", the three shape refusals of a mutate op
;;;;     against one another — and a sentence that changes a fixed word is a
;;;;     different thing a caller reads, not the same template with another name.
;;;;     So no two sites merge, unlike the sibling modules where one template
;;;;     carried several labels.

(in-package #:eikonal.harness.settings.settings)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition settings-error (error)
  ((code :initarg :code :reader settings-error-code))
  (:documentation
   "Base for every refusal the settings service authors itself, other than the
typed refusal SETTINGS-CONFLICT-ERROR already carries.

CODE is the stable machine-readable tag — `:namespace-unregistered',
`:write-shape' — and is what a caller routes on.  Every subclass reports the
wording the original threw, so a surface that renders this family renders what it
rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (settings-error-code condition)))))

(define-condition defconfig-error (settings-error)
  ((message :initarg :message :reader defconfig-error-message))
  (:default-initargs :code :defconfig)
  (:documentation
   "A DEFCONFIG form that cannot be expanded into a view and its schema.

This is a programming error in a definition, not a runtime refusal, but it is
still a condition with a code and a message so the macro's diagnostics read like
the rest of this package.")
  (:report (lambda (condition stream)
             (write-string (defconfig-error-message condition) stream))))

(define-condition settings-document-error (settings-error)
  ((filename :initarg :filename :reader settings-document-error-filename)
   (tail :initarg :tail :reader settings-document-error-tail))
  (:default-initargs :code :document-not-json)
  (:documentation
   "A provider document that is not the JSON object this port can read.

The original accepted YAML too; the tail keeps the sentence the provider wrote,
so a caller sees the same wording while routing on the code.")
  (:report (lambda (condition stream)
             (format stream "settings: document ~a ~a"
                     (settings-document-error-filename condition)
                     (settings-document-error-tail condition)))))

;;; ---------------------------------------------------------------------------
;;; The provider hooks
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-error (settings-error)
  ((provider-class :initarg :provider-class
                   :reader unimplemented-operation-error-provider-class)
   (operation :initarg :operation
              :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "A provider hook was called on a provider that implements nothing for it.

PROVIDER-CLASS is the class the call reached and OPERATION is the hook's name,
each interpolated exactly as the original interpolated it.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-provider-class condition)
                     (unimplemented-operation-error-operation condition)))))

;;; ---------------------------------------------------------------------------
;;; Reading the stored document
;;; ---------------------------------------------------------------------------

(define-condition stored-section-shape-error (settings-error)
  ((namespace :initarg :namespace
              :reader stored-section-shape-error-namespace))
  (:default-initargs :code :stored-section-shape)
  (:documentation
   "A stored section is present but is not an object of keys.

NAMESPACE is the namespace whose section is malformed.  Only a hand-edited or
otherwise malformed document can produce one, and every caller has a policy for
it: a reload keeps the last good value, a descriptor reports no user layer, and a
write fails loud.")
  (:report (lambda (condition stream)
             (format stream "settings section ~s must be an object of keys"
                     (stored-section-shape-error-namespace condition)))))

;;; ---------------------------------------------------------------------------
;;; Refused writes
;;; ---------------------------------------------------------------------------

(define-condition namespace-unregistered-error (settings-error)
  ((namespace :initarg :namespace
              :reader namespace-unregistered-error-namespace))
  (:default-initargs :code :namespace-unregistered)
  (:documentation
   "A write named a namespace no registration owns.

NAMESPACE is that name.  The refusal comes before any other judgement, because
there is no schema to validate against.")
  (:report (lambda (condition stream)
             (format stream "settings namespace ~s is not registered"
                     (namespace-unregistered-error-namespace condition)))))

(define-condition service-disposed-error (settings-error)
  ((namespace :initarg :namespace :reader service-disposed-error-namespace))
  (:default-initargs :code :service-disposed)
  (:documentation
   "A write arrived after the service's fiber was gone.

NAMESPACE is the namespace it named.  A disposed service is reported as disposed
rather than as unregistered, so an editor can tell a torn-down seam from a
namespace it never registered.")
  (:report (lambda (condition stream)
             (format stream "settings service is disposed: ~s cannot be written"
                     (service-disposed-error-namespace condition)))))

(define-condition provider-read-only-error (settings-error)
  ((namespace :initarg :namespace
              :reader provider-read-only-error-namespace))
  (:default-initargs :code :provider-read-only)
  (:documentation
   "A write reached a provider that refuses every write.

NAMESPACE is the namespace it named.  The same check a configuration surface
disables its write controls by, so a save is refused here rather than at PERSIST.")
  (:report (lambda (condition stream)
             (format stream "settings provider is read-only: ~s cannot be updated in-process"
                     (provider-read-only-error-namespace condition)))))

(define-condition write-shape-error (settings-error)
  ((verb :initarg :verb :reader write-shape-error-verb)
   (namespace :initarg :namespace :reader write-shape-error-namespace))
  (:default-initargs :code :write-shape)
  (:documentation
   "A write's patch is neither an object nor, for a mutate, an op list.

VERB is the write mode's own word, `update', `replace', or `mutate', and
NAMESPACE the namespace the write named.")
  (:report (lambda (condition stream)
             (format stream "settings ~a for ~s must be a plain object"
                     (write-shape-error-verb condition)
                     (write-shape-error-namespace condition)))))

(define-condition write-data-error (settings-error)
  ((verb :initarg :verb :reader write-data-error-verb)
   (namespace :initarg :namespace :reader write-data-error-namespace)
   (label :initarg :label :reader write-data-error-label)
   (path :initarg :path :reader write-data-error-path))
  (:default-initargs :code :write-data)
  (:documentation
   "A write's patch holds a value lossless JSON cannot represent.

VERB and NAMESPACE are as in WRITE-SHAPE-ERROR, LABEL names what was found — \"a
ratio\", \"a circular reference\" — and PATH is the `$'-rooted position it sits
at, so a caller can point the user at the field.")
  (:report (lambda (condition stream)
             (format stream "settings ~a for ~s must contain only JSON-compatible data (found ~a at ~a)"
                     (write-data-error-verb condition)
                     (write-data-error-namespace condition)
                     (write-data-error-label condition)
                     (write-data-error-path condition)))))

;;; ---------------------------------------------------------------------------
;;; Path-addressed edits
;;; ---------------------------------------------------------------------------

(define-condition mutate-ops-shape-error (settings-error)
  ((namespace :initarg :namespace :reader mutate-ops-shape-error-namespace))
  (:default-initargs :code :mutate-ops-shape)
  (:documentation
   "A mutate's op list is not a vector of ops.  NAMESPACE is the namespace it named.")
  (:report (lambda (condition stream)
             (format stream "settings mutate for ~s must be an array of path ops"
                     (mutate-ops-shape-error-namespace condition)))))

(define-condition mutate-op-shape-error (settings-error)
  ((namespace :initarg :namespace :reader mutate-op-shape-error-namespace))
  (:default-initargs :code :mutate-op-shape)
  (:documentation
   "One mutate op is not a path op of kind :SET or :UNSET.  NAMESPACE is the
namespace it named.")
  (:report (lambda (condition stream)
             (format stream "settings mutate for ~s ops must be {:op :set|:unset, :path}"
                     (mutate-op-shape-error-namespace condition)))))

(define-condition mutate-path-shape-error (settings-error)
  ((namespace :initarg :namespace :reader mutate-path-shape-error-namespace))
  (:default-initargs :code :mutate-path-shape)
  (:documentation
   "One mutate op's path is not a vector of property keys.  NAMESPACE is the
namespace it named.")
  (:report (lambda (condition stream)
             (format stream "settings mutate for ~s op paths must be arrays of property keys"
                     (mutate-path-shape-error-namespace condition)))))

(define-condition section-root-shape-error (settings-error)
  ()
  (:default-initargs :code :section-root-shape)
  (:documentation
   "A mutate op with the empty path set the section root to a non-object.

The empty path addresses the section itself, and only an object can be a section,
so the value is refused there.  The sentence names no namespace because the site
that detects it — the path walk — no longer has one.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "settings mutate: setting the section root requires a plain object"))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(define-condition namespace-duplicate-error (settings-error)
  ((namespace :initarg :namespace
              :reader namespace-duplicate-error-namespace))
  (:default-initargs :code :namespace-duplicate)
  (:documentation
   "A namespace already has a registration.

NAMESPACE is that name.  Failing loud is the point: the second registrant would
otherwise silently take the first one's place.")
  (:report (lambda (condition stream)
             (format stream "settings namespace ~s is already registered"
                     (namespace-duplicate-error-namespace condition)))))
