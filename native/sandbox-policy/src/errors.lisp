;;;; errors.lisp --- the refusals the sandbox policy home authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; packages/sandbox/sandbox-policy/src.  The original throws an undifferentiated
;;;; `Error' at every one of them, so the only thing a caller can match is the
;;;; wording.  Each refusal therefore gets a condition class here, the collection
;;;; CORE/SESSION, CORE/AGENT-LOOP, CORE/SYSTEM-PROMPT, CORE/TOOLS, LLM/DEEPSEEK,
;;;; LLM/LLM, the two boot modules, SETTINGS, CORDIS, CORE/SCOPE, CORE/AGENT,
;;;; SESSION, and UTIL already performed for their own modules, and the reports
;;;; reproduce that wording exactly: the text is what a surface renders and what
;;;; every test in this module matches with `search'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  SANDBOX-POLICY-ERROR-CODE is the
;;;;     programmatic tag, on the pattern SETTINGS-ERROR-CODE already set; no
;;;;     caller parses a report.  The base inherits the bare `error' for the
;;;;     reason the sibling modules' files give, and is named for the module.
;;;;
;;;;   A report is derived from the condition's own slots
;;;;     The unreachable-mode refusal names the mode that arrived, so that mode is
;;;;     a slot and the report is computed from it — one place a message can be
;;;;     wrong instead of two.  The root refusal names no value, so it has none.
;;;;
;;;;   Every sentence stays its own class
;;;;     The two sentences share no template — one names the offending path
;;;;     spelling, the other the mode outside the closed vocabulary — so neither
;;;;     is the same template with another name, and they do not merge.

(in-package #:eikonal.harness.native.sandbox-policy)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition sandbox-policy-error (error)
  ((code :initarg :code :reader sandbox-policy-error-code))
  (:documentation
   "Base for every refusal the sandbox policy home authors itself.

CODE is the stable machine-readable tag — `:workspace-root-not-absolute',
`:unreachable-mode' — and is what a caller routes on.  Every subclass reports the
wording the original threw, so a surface that renders this family renders what it
rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (sandbox-policy-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Building and resolving the policy
;;; ---------------------------------------------------------------------------

(define-condition workspace-root-not-absolute-error (sandbox-policy-error)
  ()
  (:default-initargs :code :workspace-root-not-absolute)
  (:documentation
   "A configured workspace root is not spelled as an absolute execution-world path.

`isAbsolute' is a leading separator and nothing more, so a root holding `..' or a
symlink passes; what fails here is a RELATIVE spelling.  Nothing is registered
before this is checked, so a refusal leaves no half-mounted service behind.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "sandbox-policy: workspace root must be an absolute execution-world path"))))

(define-condition unreachable-mode-error (sandbox-policy-error)
  ((mode :initarg :mode :reader unreachable-mode-error-mode))
  (:default-initargs :code :unreachable-mode)
  (:documentation
   "RESOLVE was handed a mode outside the closed vocabulary.

The original's `default' arm exists only as a static exhaustiveness guard, marked
with a v8 ignore, because its union makes the arm unreachable.  Nothing type-level
stops a caller here from handing RESOLVE a fifth mode, so the arm is kept and
signals instead of answering.  MODE is whatever arrived, printed with `~a' as the
original printed it.")
  (:report (lambda (condition stream)
             (format stream "unreachable sandbox mode: ~a"
                     (unreachable-mode-error-mode condition)))))
