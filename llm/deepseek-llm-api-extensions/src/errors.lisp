;;;; errors.lisp --- the refusals the DeepSeek API extension registry authors on
;;;; its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; packages/llm/deepseek-llm-api-extensions/src.  The original throws an
;;;; undifferentiated `Error' at every one of them, so the only thing a caller
;;;; can match is the wording.  Each refusal therefore gets a condition class
;;;; here, the collection CORE/SESSION, CORE/AGENT-LOOP, CORE/SYSTEM-PROMPT,
;;;; CORE/TOOLS, LLM/DEEPSEEK, LLM/LLM, the two boot modules, SETTINGS, CORDIS,
;;;; CORE/SCOPE, CORE/AGENT, SESSION, UTIL, and the two SANDBOX modules already
;;;; performed for their own modules, and the reports reproduce that wording
;;;; exactly: the text is what a surface renders and what this module's suite
;;;; matches with `search'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.
;;;;     DEEPSEEK-LLM-API-EXTENSIONS-ERROR-CODE is the programmatic tag, on the
;;;;     pattern SANDBOX-POLICY-ERROR-CODE already set; no caller parses a report.
;;;;     The base inherits the bare `error' for the reason the sibling modules'
;;;;     files give, and is named for the module rather than for the
;;;;     `api-extension-' prefix that API-EXTENSION-ACCEPTANCE-ERROR carries, so
;;;;     that neither name reads as the other's subclass.
;;;;
;;;;   A report is derived from the condition's own slots
;;;;     The two refusals that name the offending field — and, for the JSON
;;;;     refusal, the value that cannot be spelled — keep those as slots and
;;;;     compute the report from them, which is CORE/AGENT-LOOP's reading: one
;;;;     place a message can be wrong instead of two.  The non-blank-field
;;;;     refusal names no value, so it has none.
;;;;
;;;;   API-EXTENSION-ACCEPTANCE-ERROR is another layer and is not touched
;;;;     It is defined beside the service in API-EXTENSIONS.LISP as the port's
;;;;     stand-in for the platform's `AggregateError' — several field-acceptance
;;;;     commits failing at once — and the file header there explains why it is
;;;;     not CORDIS:AGGREGATE-ERROR.  It answers a different question from the
;;;;     parameter refusals here, so it stays where it is and keeps its own root
;;;;     in `error' rather than being collected under this one.
;;;;
;;;;   One re-signal is deliberately outside the family
;;;;     `%THROW-IF-ABORTED' re-signals the abort reason a caller supplied,
;;;;     wrapping a non-condition in a bare error and falling back to the fixed
;;;;     `"the request was cancelled"' only when the signal carries no reason at
;;;;     all.  The registry did not author that failure, so filing it under this
;;;;     family would classify a foreign error by where it happened to pass,
;;;;     exactly as CORE/AGENT-LOOP's file records for its own `%THROW-IF-ABORTED'.
;;;;
;;;;   Every sentence stays its own class
;;;;     The three sentences share no template — one says the name is blank, one
;;;;     that it is already taken, one that its value cannot be spelled as JSON —
;;;;     so none is the same template with another name, and they do not merge.

(in-package #:eikonal.harness.llm.deepseek-llm-api-extensions)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition deepseek-llm-api-extensions-error (error)
  ((code :initarg :code :reader deepseek-llm-api-extensions-error-code))
  (:documentation
   "Base for every refusal the DeepSeek API extension registry authors itself.

CODE is the stable machine-readable tag — `:invalid-field-name',
`:field-already-registered', `:field-not-lossless-json' — and is what a caller
routes on.  Every subclass reports the wording the original threw, so a surface
that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (deepseek-llm-api-extensions-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(define-condition invalid-field-name-error (deepseek-llm-api-extensions-error)
  ()
  (:default-initargs :code :invalid-field-name)
  (:documentation
   "A field name is not a non-empty string with no surrounding whitespace.

The original asks `fieldName.length === 0 || fieldName.trim() !== fieldName', and
`trim' strips the JavaScript whitespace set, which is wider than this port's: a
name padded with a non-breaking space is refused there and admitted here.  A
field name is a declaration-merged interface key, so the difference is
unobservable.  Nothing is registered before this is checked, so a refusal leaves
no half-taken field behind.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "deepseek-llm-api-extensions: field must be a non-blank trimmed string"))))

(define-condition field-already-registered-error (deepseek-llm-api-extensions-error)
  ((field :initarg :field :reader field-already-registered-error-field))
  (:default-initargs :code :field-already-registered)
  (:documentation
   "Another registration already owns the top-level request FIELD.

Raised inside the registering fiber's effect, so the field the failing
registration would have taken is not left behind.  FIELD is the wire key that
arrived, printed with `~s' as the original printed it.")
  (:report (lambda (condition stream)
             (format stream "deepseek-llm-api-extensions: field ~s is already registered"
                     (field-already-registered-error-field condition)))))

;;; ---------------------------------------------------------------------------
;;; Preparation
;;; ---------------------------------------------------------------------------

(define-condition field-not-lossless-json-error (deepseek-llm-api-extensions-error)
  ((field :initarg :field :reader field-not-lossless-json-error-field)
   (value :initarg :value :reader field-not-lossless-json-error-value))
  (:default-initargs :code :field-not-lossless-json)
  (:documentation
   "FIELD's prepared VALUE has no lossless JSON spelling.

The original's `freezeJson(structuredClone(value))' would drop whatever a
`structuredClone' cannot carry, and its compile-time type already excluded those
values.  Here the snapshot refuses them instead, so preparation fails rather than
half-copying a provider's value.  Both FIELD and VALUE are printed with `~s' as
the original printed them.")
  (:report (lambda (condition stream)
             (format stream "deepseek-llm-api-extensions: field ~s is not a lossless JSON value: ~s"
                     (field-not-lossless-json-error-field condition)
                     (field-not-lossless-json-error-value condition)))))
