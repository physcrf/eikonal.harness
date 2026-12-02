;;;; errors.lisp --- the refusals this module authors itself.
;;;;
;;;; Port of the plain `throw new Error("…")' sites across
;;;; packages/core/system-prompt/src.  The original throws an undifferentiated
;;;; `Error' at every one of them — the typed companion that would have caught
;;;; some of them earlier belongs to `dsh-invariants', which this port does not
;;;; have — so the only thing a caller can match there is the wording.  Each
;;;; refusal therefore gets a condition class here, the collection CORDIS already
;;;; performed for property access and CORE/SESSION and CORE/AGENT-LOOP for their
;;;; own modules, and the reports reproduce that wording exactly: the text is what
;;;; a surface renders and what every test in this module matches with `search'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  SYSTEM-PROMPT-ERROR-CODE is the
;;;;     programmatic tag, on the pattern SESSION-ERROR-CODE and
;;;;     AGENT-LOOP-ERROR-CODE already set; no caller parses a report.
;;;;
;;;;   A report is derived from the condition's own slots
;;;;     Most refusals name a value the caller needs — the input's kind and name,
;;;;     the offending reference or tool name, the registered names a diagnostic
;;;;     lists — so that value is a slot and the report is computed from it, which
;;;;     is SESSION-PERSISTENCE's reading: one place a message can be wrong
;;;;     instead of two.  A refusal whose wording is fixed states the text in the
;;;;     report and takes no slots.
;;;;
;;;;   The section and context order refusals are one class
;;;;     `systemPrompt.section()' and `systemPrompt.context()' refuse the same
;;;;     value the same way; the only thing that tells them apart is the role
;;;;     named in the message, so it is a slot.

(in-package #:eikonal.harness.native.system-prompt)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition system-prompt-error (error)
  ((code :initarg :code :reader system-prompt-error-code))
  (:documentation
   "Base for every refusal this module authors itself.

CODE is the stable machine-readable tag — `:prompt-text-not-string',
`:tool-order-duplicate' — and is what a caller routes on.  Every subclass reports
the wording the original threw, so a surface that renders this family renders what
it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (system-prompt-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The prompt inputs
;;; ---------------------------------------------------------------------------

(define-condition prompt-text-not-string-error (system-prompt-error)
  ((kind :initarg :kind :reader prompt-text-not-string-error-kind)
   (name :initarg :name :reader prompt-text-not-string-error-name)
   (text :initarg :text :reader prompt-text-not-string-error-text))
  (:default-initargs :code :prompt-text-not-string)
  (:documentation
   "A section or context carries a text that is not a string.

The original's invariant companion checks this on every assembly; this port has
no such companion, so the check lives where the text is used.")
  (:report (lambda (condition stream)
             (format stream "prompt ~a ~s text must be a string, got ~s"
                     (prompt-text-not-string-error-kind condition)
                     (prompt-text-not-string-error-name condition)
                     (prompt-text-not-string-error-text condition)))))

;;; ---------------------------------------------------------------------------
;;; Prompt variable references
;;; ---------------------------------------------------------------------------

(define-condition prompt-reference-not-complete-error (system-prompt-error)
  ((preview :initarg :preview :reader prompt-reference-not-complete-error-preview)
   (kind :initarg :kind :reader prompt-reference-not-complete-error-kind)
   (name :initarg :name :reader prompt-reference-not-complete-error-name))
  (:default-initargs :code :prompt-reference-not-complete)
  (:documentation
   "A `{{` has a closing brace after it that does not complete a simple group.

PREVIEW is the text from the opening braces onward, truncated the way the
original truncates it for the diagnostic.")
  (:report (lambda (condition stream)
             (format stream
                     "malformed prompt variable reference at \"~a…\" in ~a ~s (references are complete simple {{name}} groups)"
                     (prompt-reference-not-complete-error-preview condition)
                     (prompt-reference-not-complete-error-kind condition)
                     (prompt-reference-not-complete-error-name condition)))))

(define-condition prompt-reference-name-invalid-error (system-prompt-error)
  ((reference :initarg :reference :reader prompt-reference-name-invalid-error-reference)
   (kind :initarg :kind :reader prompt-reference-name-invalid-error-kind)
   (name :initarg :name :reader prompt-reference-name-invalid-error-name))
  (:default-initargs :code :prompt-reference-name-invalid)
  (:documentation
   "A complete `{{name}}` group names a variable the grammar does not admit.

A name is a lowercase identifier; the reference is kept as the text between the
braces, which is what the original interpolates back.")
  (:report (lambda (condition stream)
             (format stream
                     "malformed prompt variable reference \"{{~a}}\" in ~a ~s (variable names match /^[a-z][a-z0-9_]*$/)"
                     (prompt-reference-name-invalid-error-reference condition)
                     (prompt-reference-name-invalid-error-kind condition)
                     (prompt-reference-name-invalid-error-name condition)))))

(define-condition unknown-prompt-variable-error (system-prompt-error)
  ((reference :initarg :reference :reader unknown-prompt-variable-error-reference)
   (kind :initarg :kind :reader unknown-prompt-variable-error-kind)
   (name :initarg :name :reader unknown-prompt-variable-error-name)
   (registered :initarg :registered :reader unknown-prompt-variable-error-registered))
  (:default-initargs :code :unknown-prompt-variable)
  (:documentation
   "A reference names a variable no layer registered.

REGISTERED is the comma-joined list of names that are registered, or `(none)',
which the original states so the diagnostic names what to spell instead.")
  (:report (lambda (condition stream)
             (format stream "unknown prompt variable \"{{~a}}\" in ~a ~s; registered variables: ~a"
                     (unknown-prompt-variable-error-reference condition)
                     (unknown-prompt-variable-error-kind condition)
                     (unknown-prompt-variable-error-name condition)
                     (unknown-prompt-variable-error-registered condition)))))

(define-condition prompt-variable-without-value-error (system-prompt-error)
  ((reference :initarg :reference :reader prompt-variable-without-value-error-reference)
   (kind :initarg :kind :reader prompt-variable-without-value-error-kind)
   (name :initarg :name :reader prompt-variable-without-value-error-name))
  (:default-initargs :code :prompt-variable-without-value)
  (:documentation
   "A reference names a registered variable whose provider answered NIL here.

Registration without a value is legal — a provider may answer NIL for one
assembly — and rendering a section that references it is what fails.")
  (:report (lambda (condition stream)
             (format stream "prompt variable \"{{~a}}\" has no value for this assembly (~a ~s)"
                     (prompt-variable-without-value-error-reference condition)
                     (prompt-variable-without-value-error-kind condition)
                     (prompt-variable-without-value-error-name condition)))))

;;; ---------------------------------------------------------------------------
;;; Prompt variables
;;; ---------------------------------------------------------------------------

(define-condition invalid-prompt-variable-name-error (system-prompt-error)
  ((name :initarg :name :reader invalid-prompt-variable-name-error-name))
  (:default-initargs :code :invalid-prompt-variable-name)
  (:documentation
   "A variable registration names something the identifier grammar refuses.")
  (:report (lambda (condition stream)
             (format stream "invalid prompt variable name ~s (must match /^[a-z][a-z0-9_]*$/)"
                     (invalid-prompt-variable-name-error-name condition)))))

;;; ---------------------------------------------------------------------------
;;; Prompt entries
;;; ---------------------------------------------------------------------------

(define-condition prompt-entry-order-not-finite-error (system-prompt-error)
  ((role :initarg :role :reader prompt-entry-order-not-finite-error-role)
   (name :initarg :name :reader prompt-entry-order-not-finite-error-name))
  (:default-initargs :code :prompt-entry-order-not-finite)
  (:documentation
   "A section or context states an order that is not a finite number.

One class for both spellings because it is one admission: `systemPrompt.section()'
and `systemPrompt.context()' enforce the same rule over the same value, and ROLE
names which entry kind refused.")
  (:report (lambda (condition stream)
             (format stream "prompt ~a ~s order must be a finite number"
                     (prompt-entry-order-not-finite-error-role condition)
                     (prompt-entry-order-not-finite-error-name condition)))))

(define-condition multiple-complete-sections-error (system-prompt-error)
  ((names :initarg :names :reader multiple-complete-sections-error-names))
  (:default-initargs :code :multiple-complete-sections)
  (:documentation
   "More than one assembled section is marked complete, so there is no one prompt.

NAMES is the ordered list of the complete sections' names.")
  (:report (lambda (condition stream)
             (format stream "multiple complete prompt sections are active: ~{~s~^, ~}"
                     (multiple-complete-sections-error-names condition)))))

;;; ---------------------------------------------------------------------------
;;; Tool order
;;; ---------------------------------------------------------------------------

(define-condition tool-order-duplicate-error (system-prompt-error)
  ((name :initarg :name :reader tool-order-duplicate-error-name))
  (:default-initargs :code :tool-order-duplicate)
  (:documentation
   "The configured tool order lists one name twice.")
  (:report (lambda (condition stream)
             (format stream "toolOrder lists ~s more than once"
                     (tool-order-duplicate-error-name condition)))))

(define-condition tool-order-missing-rest-error (system-prompt-error)
  ((rest :initarg :rest :reader tool-order-missing-rest-error-rest))
  (:default-initargs :code :tool-order-missing-rest)
  (:documentation
   "The configured tool order omits the rest entry, where unlisted tools go.

REST is that marker's name, which is the thing that has to be spelled.")
  (:report (lambda (condition stream)
             (format stream "toolOrder must contain the ~s rest entry (where unlisted tools are inserted)"
                     (tool-order-missing-rest-error-rest condition)))))

(define-condition reserved-tool-name-error (system-prompt-error)
  ((name :initarg :name :reader reserved-tool-name-error-name))
  (:default-initargs :code :reserved-tool-name)
  (:documentation
   "A tool provider returned a tool named after the order's rest entry.

The name is reserved for the marker, so a tool wearing it could never be
addressed by the order.")
  (:report (lambda (condition stream)
             (format stream "tool provider returned reserved tool name ~s (reserved for toolOrder's rest entry)"
                     (reserved-tool-name-error-name condition)))))

(define-condition tool-order-unregistered-tools-error (system-prompt-error)
  ((unknown :initarg :unknown :reader tool-order-unregistered-tools-error-unknown)
   (known :initarg :known :reader tool-order-unregistered-tools-error-known))
  (:default-initargs :code :tool-order-unregistered-tools)
  (:documentation
   "The configured tool order names tools no provider registered.

UNKNOWN is the ordered list of those names and KNOWN the comma-joined list of the
names that are registered, or `(none)'; the count the report states is UNKNOWN's
own length, so the two can never disagree.")
  (:report (lambda (condition stream)
             (format stream "toolOrder lists unregistered tool~p ~{~s~^, ~}; known tools: ~a"
                     (length (tool-order-unregistered-tools-error-unknown condition))
                     (tool-order-unregistered-tools-error-unknown condition)
                     (tool-order-unregistered-tools-error-known condition)))))

(define-condition tool-parameters-not-lossless-error (system-prompt-error)
  ((tool-name :initarg :tool-name :reader tool-parameters-not-lossless-error-tool-name))
  (:default-initargs :code :tool-parameters-not-lossless)
  (:documentation
   "A tool's declared parameters cannot be represented losslessly as JSON.

The original's `structuredClone' throws at this point; this port's snapshot answers
a second value instead, so the assembly reports it here rather than detaching the
parameters as NIL — which the model would then receive as `\"parameters\": false'.")
  (:report (lambda (condition stream)
             (format stream "tool ~s declares parameters that cannot be represented as JSON"
                     (tool-parameters-not-lossless-error-tool-name condition)))))
