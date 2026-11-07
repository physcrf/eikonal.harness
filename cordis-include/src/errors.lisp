;;;; errors.lisp --- the refusals the file-backed include authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; @deepseek-ai/cordis-plugin-include's src.  The original throws an
;;;; undifferentiated `Error' at every one of them, so the only thing a caller can
;;;; match is the wording.  Each refusal therefore gets a condition class here,
;;;; the collection CORDIS already performed for property access and CORE/SESSION,
;;;; CORE/AGENT-LOOP, CORE/SYSTEM-PROMPT, CORE/TOOLS, LLM/DEEPSEEK, LLM/LLM, and
;;;; the other modules for their own, and the reports reproduce that wording
;;;; exactly: the text is what a surface renders and what every test in this
;;;; module matches with `search'.
;;;;
;;;; The loader's own refusals live in CORDIS-LOADER's family, not here: an include
;;;; is its own module with its own sentences, prefixed by nothing but the words
;;;; they use.  A shared base with five subclasses is still the shape every sibling
;;;; module uses, so it is kept.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  INCLUDE-ERROR-CODE is the
;;;;     programmatic tag, on the pattern SESSION-ERROR-CODE already set; no caller
;;;;     parses a report.  The base inherits the bare `error' rather than any
;;;;     CORDIS condition, because the refusal is this module's own and the base is
;;;;     named for the module, as every sibling module's base is.
;;;;   A report is derived from the condition's own slots
;;;;     Every refusal that names something — the extension that was refused, the
;;;;     config path a write could not reach — names a value the caller needs, so
;;;;     that value is a slot and the report is computed from it, which SESSION-
;;;;     PERSISTENCE's reading: one place a message can be wrong instead of two.
;;;;     The one refusal that names nothing, "an include needs a :path", holds no
;;;;     slot for the reason its sentence gives.
;;;;   The extension refusal is its own sentence, not the sibling modules' template
;;;;     SETTINGS-FILE refuses an unsupported extension with "extension ~s is not
;;;;     supported (this port reads .json only)"; this one says the same thing a
;;;;     different way and names a second value, so it is a sentence in the text a
;;;;     caller reads rather than the same template with another name.  The classes
;;;;     are not shared across modules in any case, each being named in its own
;;;;     package.

(in-package #:cordis-include)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition include-error (error)
  ((code :initarg :code :reader include-error-code))
  (:documentation
   "Base for every refusal this file-backed include authors itself.

CODE is the stable machine-readable tag — `:path-missing', `:extension-
unsupported', `:entry-list', `:readonly', `:missing' — and is what a caller
routes on.  Every subclass reports the wording the original threw, so a surface
that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (include-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Resolving the include
;;; ---------------------------------------------------------------------------

(define-condition include-path-error (include-error)
  ()
  (:default-initargs :code :path-missing)
  (:documentation
   "An include names no file.

The original reads `options.path' as a URL and refuses when it is absent; there
is nothing to resolve against, so the refusal comes before any directory is
consulted.  The sentence names no value, so the class holds none.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "an include needs a :path"))))

(define-condition include-extension-error (include-error)
  ((type :initarg :type :reader include-extension-error-type)
   (supported :initarg :supported :reader include-extension-error-supported))
  (:default-initargs :code :extension-unsupported)
  (:documentation
   "A file's extension is not one this port reads and writes.

TYPE is the pathname type that was refused, which is NIL for a file with no
extension as well as for one whose type is empty, and SUPPORTED is the single
extension this port accepts.  Both are interpolated with `~s', exactly as the
original interpolated them, so a refused extension prints the same way it did.")
  (:report (lambda (condition stream)
             (format stream "extension ~s is not supported; a configuration file is Lisp data (~s)"
                     (include-extension-error-type condition)
                     (include-extension-error-supported condition)))))

;;; ---------------------------------------------------------------------------
;;; Reading and writing the file
;;; ---------------------------------------------------------------------------

(define-condition config-entry-list-error (include-error)
  ((file :initarg :file :reader config-entry-list-error-file))
  (:default-initargs :code :entry-list)
  (:documentation
   "A config file parsed to something other than a top-level list of entries.

FILE is the config's path.  A root that is a scalar or a list of rows that are
not rows names no entry, so it is a malformed config rather than an empty one,
and an empty file fails the same way because the read returns EOF.")
  (:report (lambda (condition stream)
             (format stream "config file must be a top-level list of entries: ~a"
                     (config-entry-list-error-file condition)))))

(define-condition config-readonly-error (include-error)
  ((file :initarg :file :reader config-readonly-error-file))
  (:default-initargs :code :readonly)
  (:documentation
   "A write reached a config file this port cannot overwrite.

FILE is the config's path.  An include is marked readonly when its file cannot be
opened for append, so a write is refused here rather than at the rename.")
  (:report (lambda (condition stream)
             (format stream "cannot overwrite readonly config: ~a"
                     (config-readonly-error-file condition)))))

(define-condition config-missing-error (include-error)
  ((file :initarg :file :reader config-missing-error-file))
  (:default-initargs :code :missing)
  (:documentation
   "An include names a config file that does not exist and carries no :initial list.

FILE is the path that was looked for.  A missing file with an :initial list is
written from it instead; without one there is no config to mount, and the failure
is loud rather than taken for an empty config.")
  (:report (lambda (condition stream)
             (format stream "config file not found: ~a"
                     (config-missing-error-file condition)))))
