;;;; errors.lisp --- the refusals this tool family authors itself
;;;;
;;;; Port of the `SearchError' class in `fs/tool-fs-search/src/search-core.ts' and
;;;; the bare `throw new Error(…)' sites in `glob.ts' and `grep.ts'.  Upstream's
;;;; `SearchError extends HarnessError' with a stable `SearchErrorCode', and the
;;;; tool argument checks throw ordinary `Error's.  Those two families are kept
;;;; apart here exactly as upstream keeps them: the search failure carries a code,
;;;; the argument refusals do not.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The refusal families are conditions on two bases
;;;;     `SearchError' is one class whose `code' varies, so SEARCH-ERROR is one
;;;;     condition carrying a string code; the validators' bare errors and the
;;;;     load-time config checks are their own classes, since a caller must be able
;;;;     to tell a search failure from a rejected argument.  A bare `(error "…")'
;;;;     is not written anywhere in this package.
;;;;   The code slot and reader come from the shared harness-error base
;;;;     `SearchError extends HarnessError' and overrides `readonly code'.  Here
;;;;     SEARCH-ERROR subclasses EIKONAL.HARNESS.LLM.LLM:HARNESS-ERROR, which already owns a
;;;;     stable CODE slot and its reader, so SEARCH-ERROR-CODE forwards to it — the
;;;;     port's shape for "extends HarnessError and re-declares code".  The tool
;;;;     result's `{ name, code }' info is produced by the registry from a
;;;;     HARNESS-ERROR, so the subclassing is what makes those codes visible at all.
;;;;   The class name is the port's hyphenated spelling
;;;;     The result's `info.name' is the condition's class name lowercased, so
;;;;     upstream's `"SearchError"' reads `"search-error"' here.  The code set is
;;;;     unchanged; a caller routes on the code, as upstream tells it to.
;;;;   The missing-binary refusal is its own class
;;;;     Upstream never resolves a system binary, so no condition names one.  This
;;;;     port signals RG-NOT-FOUND-ERROR when `rg' is absent from PATH, naming the
;;;;     binary in the report; that is the one refusal with no upstream counterpart.

(in-package #:eikonal.harness.fs.tool-fs-search)

;;; ---------------------------------------------------------------------------
;;; The search failure family
;;; ---------------------------------------------------------------------------

(defparameter +search-invalid-pattern+ "SEARCH_INVALID_PATTERN"
  "ripgrep rejected the regex or the glob.")

(defparameter +search-failed+ "SEARCH_FAILED"
  "The search could not run, or its output could not be parsed.")

(defparameter +search-raw-output-overflow+ "SEARCH_RAW_OUTPUT_OVERFLOW"
  "Raw ripgrep output exceeded the parse cap or stayed truncated.")

(defparameter +search-aborted+ "SEARCH_ABORTED"
  "The cooperative tool timeout or caller cancellation cut the search short.")

(define-condition search-error (harness-error)
  ()
  (:documentation
   "A typed search failure carrying one of the four stable SEARCH_* codes.

The message and the code live in the inherited slots; SEARCH-ERROR-CODE is the
package's own reader over that slot, so a caller keeps one name for the family."))

(defun search-error-code (condition)
  "CONDITION's stable machine-readable search code."
  (harness-error-code condition))

(define-condition rg-not-found-error (search-error)
  ()
  (:documentation
   "The ripgrep binary this port drives was not found on PATH.

Upstream spawns a binary bundled inside `@vscode/ripgrep', so this failure cannot
arise there.  The report names the binary so a deployment learns what to install
rather than reading a spawn error."))

(defun make-rg-not-found-error ()
  "The RG-NOT-FOUND-ERROR for the `rg' binary, with the text its report renders."
  (make-condition 'rg-not-found-error
                  :code +search-failed+
                  :message (format nil
                                   "tool-fs-search: the ripgrep binary \"rg\" ~
                                    was not found on PATH; install ripgrep or put ~
                                    its directory on PATH")))

;;; ---------------------------------------------------------------------------
;;; The tool body's argument checks
;;; ---------------------------------------------------------------------------

(define-condition invalid-search-argument-error (error)
  ((message :initarg :message :reader invalid-search-argument-error-message))
  (:documentation
   "A `glob' or `grep' argument that fails a value constraint the schema cannot
express: a blank pattern or path, or an `include' that is not one positive glob.

Upstream throws a bare `Error' per message; one parameterized class carries them
here, with the report derived from the message slot.")
  (:report (lambda (condition stream)
             (write-string (invalid-search-argument-error-message condition)
                           stream))))

;;; ---------------------------------------------------------------------------
;;; The composition guards
;;; ---------------------------------------------------------------------------

(define-condition invalid-config-value-error (error)
  ((name :initarg :name :reader invalid-config-value-error-name)
   (code :initarg :code :reader invalid-config-value-error-code))
  (:documentation
   "A search cap in the plugin configuration is not a positive integer.

Upstream's `assertPositiveInteger' throws a bare `Error' at load; this is the
class the plugin's body signals instead.")
  (:report (lambda (condition stream)
             (format stream "tool-fs-search: ~a must be a positive integer"
                     (invalid-config-value-error-name condition)))))
