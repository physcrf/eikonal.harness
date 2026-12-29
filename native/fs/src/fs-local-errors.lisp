;;;; errors.lisp --- the refusals the local backend authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in fs/fs-local/src.  The
;;;; original throws an undifferentiated `Error' at the one site here, so the only
;;;; thing a caller can match is the wording.  It therefore gets a condition class
;;;; here, the collection CORE/SESSION, CORE/AGENT-LOOP, CORE/SYSTEM-PROMPT,
;;;; CORE/TOOLS, LLM/DEEPSEEK, LLM/LLM, the two boot modules, SETTINGS, CORDIS,
;;;; CORE/SCOPE, CORE/AGENT, SESSION, UTIL, SANDBOX, LLM/DEEPSEEK-LLM-API-
;;;; EXTENSIONS, and the native filesystem seam already performed for their own modules, and the report
;;;; reproduces that wording exactly — with the member spelled the port's way,
;;;; `diff-basis-max-bytes`, where the original writes `diffBasisMaxBytes`: the text
;;;; is what a surface renders and what this backend's own test matches with
;;;; `search'.
;;;;
;;;; One family this file does not touch.  FS-ERROR is the typed failure every
;;;; site in this backend builds through MAKE-FS-ERROR, and the refusal here is not
;;;; that: it is the plugin's own constructor check, run before a service exists,
;;;; where a bad configuration is a deployment mistake rather than a filesystem
;;;; operation that failed.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the class is new information
;;;;     rather than a ported shape.  FS-LOCAL-ERROR-CODE is the programmatic tag,
;;;;     on the pattern SANDBOX-POLICY-ERROR-CODE and SETTINGS-ERROR-CODE already
;;;;     set; no caller parses a report.  The base inherits the bare `error' for the
;;;;     reason EIKONAL.HARNESS.NATIVE.FS's file header gives, and is named for the module.
;;;;
;;;;   A report is derived from the condition's own slot
;;;;     The refusal names the ceiling it compares against, so that ceiling is a
;;;;     slot, set at the call site from the constant the check consulted: one
;;;;     place a message can be wrong instead of two.  It is read there because the
;;;;     offending value is not in the message and the ceiling is.
;;;;
;;;;   The class is named for the option it refuses
;;;;     The original's one `if' folds four readings of one member into one
;;;;     refusal — not a safe integer, not positive, past the ceiling, and (through
;;;;     the configuration's default) absent.  It is still one member under one
;;;;     check, so the class names that member rather than any one of the four
;;;;     readings.

(in-package #:eikonal.harness.native.fs-local)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition fs-local-error (error)
  ((code :initarg :code :reader fs-local-error-code))
  (:documentation
   "Base for every refusal the local backend authors itself.

CODE is the stable machine-readable tag — `:INVALID-DIFF-BASIS-MAX-BYTES' — and
is what a caller routes on.  Every subclass reports the wording the original
threw, so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (fs-local-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The plugin's configuration
;;; ---------------------------------------------------------------------------

(define-condition invalid-diff-basis-max-bytes-error (fs-local-error)
  ((max-bytes :initarg :max-bytes
              :reader invalid-diff-basis-max-bytes-error-max-bytes))
  (:default-initargs :code :invalid-diff-basis-max-bytes)
  (:documentation
   "The configured diff-basis byte limit is not a positive safe integer the
backend accepts.

A non-integer, non-positive, or oversized limit all reach here, which is the
original's `Number.isSafeInteger(x) || x <= 0 || x > MAX_DIFF_BASIS_BYTES'.  The
defconfig declares the member as a bare number on purpose, so this resolution
check is what refuses a value the defconfig admitted; MAX-BYTES is the ceiling it
was compared against.")
  (:report (lambda (condition stream)
             (format stream "fs-local: diff-basis-max-bytes must be a positive safe integer no greater than ~d"
                     (invalid-diff-basis-max-bytes-error-max-bytes condition)))))
