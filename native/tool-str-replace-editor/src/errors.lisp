;;;; errors.lisp --- the refusals the str_replace_editor tool authors itself
;;;;
;;;; Port of the `throw new Error(…)` sites in
;;;; `fs/tool-str-replace-editor/src/index.ts'.  Upstream writes these as bare
;;;; `Error's; the typed failures it raises through `FsError' stay that seam's
;;;; (`MAKE-FS-ERROR' and the shared code set), so only the untagged refusals are
;;;; classes here.  Three fail the plugin load (the composition guard and the two
;;;; configuration checks) and the rest reach the model as a tool error.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     Every refusal here is a bare `Error' upstream, so the classes are new
;;;;     information rather than a ported shape.
;;;;     TOOL-STR-REPLACE-EDITOR-ERROR-CODE is the programmatic tag and no caller
;;;;     parses a report.
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it: one place a message can be wrong.
;;;;   The three families that share a template share a class
;;;;     `requiredForCommand' produces one sentence for two parameters, its empty
;;;;     branch a second, and the two `view_range' bounds a third pair; each is
;;;;     one class parameterized by its slots rather than one class per call site.

(in-package #:eikonal.harness.native.tool-str-replace-editor)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition tool-str-replace-editor-error (error)
  ((code :initarg :code :reader tool-str-replace-editor-error-code))
  (:documentation
   "Base for every refusal the str_replace_editor tool authors itself.

CODE is the stable machine-readable tag and is what a caller routes on; the
tool-result channel reports the class name through the shared error vocabulary.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (tool-str-replace-editor-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Path resolution
;;; ---------------------------------------------------------------------------

(define-condition invalid-path-error (tool-str-replace-editor-error)
  ()
  (:default-initargs :code :invalid-path)
  (:documentation "The model asked to view or edit a blank path.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "path must be a non-empty string"))))

(define-condition relative-path-error (tool-str-replace-editor-error)
  ((path :initarg :path :reader relative-path-error-path))
  (:default-initargs :code :relative-path)
  (:documentation "The model asked to view or edit a path that is not absolute.")
  (:report (lambda (condition stream)
             (format stream "The path ~a is not an absolute path, it should start with `/`. Maybe you meant /~a?"
                     (relative-path-error-path condition)
                     (relative-path-error-path condition)))))

;;; ---------------------------------------------------------------------------
;;; Required and non-empty parameters
;;; ---------------------------------------------------------------------------

(define-condition required-parameter-error (tool-str-replace-editor-error)
  ((parameter :initarg :parameter :reader required-parameter-error-parameter)
   (command :initarg :command :reader required-parameter-error-command))
  (:default-initargs :code :required-parameter)
  (:documentation "A parameter the selected command needs was omitted or null.")
  (:report (lambda (condition stream)
             (format stream "Parameter `~a` is required for command: ~a"
                     (required-parameter-error-parameter condition)
                     (required-parameter-error-command condition)))))

(define-condition empty-parameter-error (tool-str-replace-editor-error)
  ((parameter :initarg :parameter :reader empty-parameter-error-parameter)
   (command :initarg :command :reader empty-parameter-error-command))
  (:default-initargs :code :empty-parameter)
  (:documentation "A parameter the selected command requires to be non-empty was empty.")
  (:report (lambda (condition stream)
             (format stream "Parameter `~a` is empty for command: ~a"
                     (empty-parameter-error-parameter condition)
                     (empty-parameter-error-command condition)))))

;;; ---------------------------------------------------------------------------
;;; The view range
;;; ---------------------------------------------------------------------------

(define-condition invalid-view-range-shape-error (tool-str-replace-editor-error)
  ()
  (:default-initargs :code :invalid-view-range-shape)
  (:documentation "`view_range' was not a pair of integers.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "Invalid `view_range`. It should be a list of two integers."))))

(define-condition view-range-first-out-of-bounds-error (tool-str-replace-editor-error)
  ((range-text :initarg :range-text :reader view-range-first-out-of-bounds-error-range-text)
   (element :initarg :element :reader view-range-first-out-of-bounds-error-element)
   (lines :initarg :lines :reader view-range-first-out-of-bounds-error-lines))
  (:default-initargs :code :view-range-first-out-of-bounds)
  (:documentation "`view_range`'s first element is outside the file's line range.")
  (:report (lambda (condition stream)
             (format stream "Invalid `view_range`: [~a]. Its first element `~a` should be within the range of lines of the file: [1, ~a]"
                     (view-range-first-out-of-bounds-error-range-text condition)
                     (view-range-first-out-of-bounds-error-element condition)
                     (view-range-first-out-of-bounds-error-lines condition)))))

(define-condition view-range-second-out-of-bounds-error (tool-str-replace-editor-error)
  ((range-text :initarg :range-text :reader view-range-second-out-of-bounds-error-range-text)
   (element :initarg :element :reader view-range-second-out-of-bounds-error-element)
   (lines :initarg :lines :reader view-range-second-out-of-bounds-error-lines))
  (:default-initargs :code :view-range-second-out-of-bounds)
  (:documentation "`view_range`'s second element is past the file's last line.")
  (:report (lambda (condition stream)
             (format stream "Invalid `view_range`: [~a]. Its second element `~a` should be smaller than the number of lines in the file: `~a`"
                     (view-range-second-out-of-bounds-error-range-text condition)
                     (view-range-second-out-of-bounds-error-element condition)
                     (view-range-second-out-of-bounds-error-lines condition)))))

(define-condition view-range-reversed-error (tool-str-replace-editor-error)
  ((range-text :initarg :range-text :reader view-range-reversed-error-range-text)
   (second :initarg :second :reader view-range-reversed-error-second)
   (first :initarg :first :reader view-range-reversed-error-first))
  (:default-initargs :code :view-range-reversed)
  (:documentation "`view_range`'s second element is below its first.")
  (:report (lambda (condition stream)
             (format stream "Invalid `view_range`: [~a]. Its second element `~a` should be larger or equal than its first `~a`"
                     (view-range-reversed-error-range-text condition)
                     (view-range-reversed-error-second condition)
                     (view-range-reversed-error-first condition)))))

(define-condition view-range-for-directory-error (tool-str-replace-editor-error)
  ()
  (:default-initargs :code :view-range-for-directory)
  (:documentation "`view_range' was supplied while `path' names a directory.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "The `view_range` parameter is not allowed when `path` points to a directory."))))

;;; ---------------------------------------------------------------------------
;;; Mutations
;;; ---------------------------------------------------------------------------

(define-condition file-already-exists-error (tool-str-replace-editor-error)
  ((path :initarg :path :reader file-already-exists-error-path))
  (:default-initargs :code :file-already-exists)
  (:documentation "`create' was asked to overwrite a file that already exists.")
  (:report (lambda (condition stream)
             (format stream "File already exists at: ~a. Cannot overwrite files using command `create`."
                     (file-already-exists-error-path condition)))))

(define-condition replace-new-str-null-error (tool-str-replace-editor-error)
  ()
  (:default-initargs :code :replace-new-str-null)
  (:documentation "`str_replace' was handed a null `new_str'; deletion requires omission.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "Parameter `new_str` must be omitted or contain a string for command: str_replace"))))

(define-condition invalid-insert-line-error (tool-str-replace-editor-error)
  ((value :initarg :value :reader invalid-insert-line-error-value)
   (lines :initarg :lines :reader invalid-insert-line-error-lines))
  (:default-initargs :code :invalid-insert-line)
  (:documentation "`insert_line' is not an integer boundary inside the file's lines.")
  (:report (lambda (condition stream)
             (format stream "Invalid `insert_line` parameter: ~a. It should be within the range of lines of the file: [0, ~a]"
                     (invalid-insert-line-error-value condition)
                     (invalid-insert-line-error-lines condition)))))

;;; ---------------------------------------------------------------------------
;;; Configuration and composition
;;; ---------------------------------------------------------------------------

(define-condition sandbox-policy-missing-composition-error (tool-str-replace-editor-error)
  ()
  (:default-initargs :code :sandbox-policy-missing-composition)
  (:documentation
   "A confining filesystem is mounted but no shared sandbox-policy resolver is, so
the tool cannot resolve the per-call policy the backend advertises.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "tool-str-replace-editor: the mounted filesystem confines but ctx.sandboxPolicy is missing"))))

(define-condition invalid-max-output-chars-error (tool-str-replace-editor-error)
  ()
  (:default-initargs :code :invalid-max-output-chars)
  (:documentation "`maxOutputChars' is not a positive safe integer.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "tool-str-replace-editor: maxOutputChars must be a positive safe integer"))))

(define-condition empty-description-error (tool-str-replace-editor-error)
  ()
  (:default-initargs :code :empty-description)
  (:documentation "`description' holds no printable text, so the schema has no model-facing prose.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "tool-str-replace-editor: description must be non-empty"))))
