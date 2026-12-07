;;;; read.lisp --- the model-facing `read' tool
;;;;
;;;; Port of `fs/tool-fs/src/read.ts'.  One provider stat for type, routing, and
;;;; observed version; large or size-unknown files stream; a bounded window is
;;;; rendered; the observation is emitted last.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `AsyncIterable' is a general vector
;;;;     The filesystem seam's STREAM-TEXT answers the vector of decoded chunks
;;;;     directly, so the streamed and whole-file branches differ only in which
;;;;     primitive produced those chunks.
;;;;   The window and the value are string-keyed plists
;;;;     The canonical value is persisted and validated as JSON, so its keys stay
;;;;     the wire spellings; the read window's result is a keyword-keyed plist
;;;;     internal to this package.
;;;;   `presentResult''s envelope regular expression is a string search
;;;;     JavaScript's `^<path>[^\n]*</path>\n<type>file</type>\n<content>\n([\s\S]*)\n</content>$'
;;;;     is expressed as the header search plus the last `\n</content>', with the
;;;;     same acceptance and the same decline.
;;;;   A stated JSON null is folded where the original uses `??'
;;;;     `args.offset ?? 1' treats `null' and an absent key alike, which `%NULLISH'
;;;;     reproduces for the pure presenter that runs on replayed arguments.

(in-package #:eikonal.harness.native.tool-fs)

(alexandria:define-constant +read-limit+ 2000
  :test #'equalp
  :documentation "Default and maximum number of lines returned by one `read' call.")

(defparameter +stream-min-size+ (* 10 1024 1024)
  "Default streaming threshold: files at or above this size stream, smaller files
read whole into memory.")

;;; ---------------------------------------------------------------------------
;;; Reading the model's arguments
;;; ---------------------------------------------------------------------------

(defun read-request (file-path offset offset-p limit limit-p max-limit)
  "Validate the typed arguments the parameter schema cannot express.

MAX-LIMIT is the deployment's line cap: both the default `limit' and the largest
one accepted.  Answers three values -- the path, the 1-based first line, and the
line count -- with `offset' defaulted to 1 and `limit' to MAX-LIMIT."
  (when (%blank-p file-path)
    (refusal "file_path must be a non-empty string"))
  (let ((offset (if offset-p (%positive-integer offset "offset") 1))
        (limit (if limit-p (%positive-integer limit "limit") max-limit)))
    (when (> limit max-limit)
      (refusal "limit must be less than or equal to ~d" max-limit))
    (values file-path offset limit)))

(defun wire-read-limit (args max-limit)
  "The effective line count of the wire ARGS, for the output projection.

The execute path already validated the same value; this reader exists because the
registry hands the RENDER projection the args plist, not the typed instance, and
a replay may carry an older shape."
  (let ((limit (if (%stated-p args "limit")
                   (%positive-integer (%wire args "limit") "limit")
                   max-limit)))
    (when (> limit max-limit)
      (refusal "limit must be less than or equal to ~d" max-limit))
    limit))

;;; ---------------------------------------------------------------------------
;;; Presentation
;;; ---------------------------------------------------------------------------

(defparameter +read-envelope-head+
  (format nil "</path>~%<type>file</type>~%<content>~%")
  "The read envelope's header suffix, from the closing path element on.

Built with FORMAT rather than a literal: a Common Lisp string has no backslash
escapes, so the original's `\\n' has to be spelled as the character it names.")

(alexandria:define-constant +read-envelope-tail+ "</content>"
  :test #'equalp
  :documentation "The read envelope's closing element.")

(defun %strip-read-envelope (text)
  "TEXT's body when it is a read envelope, else NIL.

Accepts exactly the original's anchored shape: a `<path>' element with no newline,
the file-type and content opening, the body, and one closing `</content>' at the
end."
  (let* ((head (search +read-envelope-head+ text))
         (head-end (and head (+ head (length +read-envelope-head+))))
         (tail-start (and (>= (length text) (length +read-envelope-tail+))
                          (- (length text) (length +read-envelope-tail+)))))
    (when (and head
               (eql 0 (search "<path>" text))
               (not (find #\Newline (subseq text 0 head)))
               tail-start
               (plusp tail-start)
               (string= +read-envelope-tail+ text :start2 tail-start)
               ;; The closing element must itself be preceded by the newline the
               ;; original's `([\s\S]*)\n</content>$' requires: merely finding a
               ;; `\n</content>' anywhere accepted malformed text and answered a
               ;; body that carried the previous closing element along.
               (char= (char text (1- tail-start)) #\Newline)
               (>= tail-start head-end))
      ;; The body stops before the newline the closing element is preceded by,
      ;; which is the capturing group's own boundary.
      (subseq text head-end (1- tail-start)))))

(defun %read-truncated-by-bytes-p (value limit)
  "Whether VALUE's returned window was cut by the byte cap.

True when fewer lines came back than LIMIT allowed and the window does not reach
EOF."
  (let* ((lines (json-object-field value "lines"))
         (offset (json-object-field value "offset"))
         (total (json-object-field value "totalLines"))
         (end-line (if (plusp (length lines))
                       (json-object-field (aref lines (1- (length lines))) "number")
                       (max 0 (1- offset)))))
    (and (< (length lines) limit)
         (< end-line total))))

(defun %present-read-result (args result)
  "Present one completed read from the result's persisted metadata, or NIL.

A failed result, absent or malformed metadata, non-single-text content, or text
that is not the read envelope answers NIL so a UI falls back to the generic card."
  (declare (ignore args))
  (unless (getf result :is-error)
    (let ((meta (read-meta-from-meta (getf result :meta))))
      (when meta
        (let* ((content (getf result :content))
               (only (and (= (length content) 1) (aref content 0)))
               (text (and only (eq (getf only :type) :text) (getf only :text))))
          (when text
            (let ((body (%strip-read-envelope text)))
              (when body
                (append (list :card :read
                              :path (json-object-field meta "path")
                              :offset (json-object-field meta "offset")
                              :lines (json-object-field meta "lines")
                              :total-lines (json-object-field meta "totalLines"))
                        (let ((lang (json-object-field meta "lang")))
                          (when (stringp lang) (list :lang lang)))
                        (list :content (vector (list :type :text :text body))))))))))))

(defun %present-read-call (args)
  "Present one pending call: a generic card titled by the file with the window.

The window reflects the raw arguments, so an omitted limit keeps the title bare."
  (let* ((offset (%wire args "offset"))
         (limit (%wire args "limit"))
         (offset (%nullish offset))
         (window (cond ((and limit (integerp limit) (plusp limit))
                        (format nil " (~d - ~d)" (or offset 1)
                                (1- (+ (or offset 1) limit))))
                       ((and offset (%stated-p args "offset"))
                        (format nil " (from line ~d)" offset))
                       (t ""))))
    (list :card :generic
          :title (format nil "Read ~a~a" (%wire args "file_path") window)
          :kind :read
          :locations (vector (list :path (%wire args "file_path")
                                   :line (or offset 1))))))

;;; ---------------------------------------------------------------------------
;;; The definition
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +read-section-name+ "tool:read"
  :test #'equalp
  :documentation "The prompt section the `read' tool contributes.")

(defparameter +read-guidance+
  (concatenate
   'string
   "Use the read tool — not shell commands like cat — to inspect text files. "
   "Results include line numbers. Use offset and limit to continue reading large "
   "files.")
  "What the `read' tool's prompt section says, verbatim.")

(alexandria:define-constant +read-output-schema+ (list "type" "object" "additionalProperties" nil
        "properties"
        (list "path" (list "type" "string" "required" t)
              "offset" (list "type" "integer" "required" t)
              "lines" (list "type" "array" "required" t
                            "items" (list "type" "object" "additionalProperties" nil
                                          "properties"
                                          (list "number" (list "type" "integer" "required" t)
                                                "text" (list "type" "string" "required" t))))
              "totalLines" (list "type" "integer" "required" t)))
  :test #'equalp
  :documentation "The `read' output contract, as the author value-schema DSL spells it.")

(define-tool read
    (:name "read" :safety :read
     :description "Read a UTF-8 text file and return line-numbered content."
     :slots ((ctx) (filesystem) (max-limit) (max-line-length) (max-bytes)
             (stream-min-size)))
  ((file-path string :required t :wire "file_path"
              :description "Path to read, resolved by the filesystem backend.")
   (offset number
           :description "1-based first line to return. Defaults to 1.")
   (limit number
          :description "Maximum number of lines to return. Defaults to the configured read limit."))
  (let ((ctx (read-tool-ctx tool)))
    (multiple-value-bind (file-path offset limit)
        (read-request (read-args-file-path args)
                      (read-args-offset args)
                      (read-args-offset-present-p args)
                      (read-args-limit args)
                      (read-args-limit-present-p args)
                      (read-tool-max-limit tool))
      (let ((fs (read-tool-filesystem tool)))
        (multiple-value-bind (target info)
            (resolve-regular-read-target ctx fs exec file-path)
          (let* ((size (fs-info-size info))
                 (chunks (if (or (null size)
                                 (>= size (read-tool-stream-min-size tool)))
                             (file-system-stream-text fs target (execution-signal exec))
                             (vector (file-system-read-text
                                      fs target (execution-signal exec)))))
                 (window (build-window
                          chunks
                          (list :offset offset
                                :limit limit
                                :max-line-length (read-tool-max-line-length tool)
                                :max-bytes (read-tool-max-bytes tool))
                          (fs-target-display-path target))))
            (host:context-emit ctx 'fs/observed target
                                 (list :kind :present
                                       :version (fs-info-version info))
                                 (%actor exec))
            (list "path" (fs-target-display-path target)
                  "offset" offset
                  "lines" (getf window :lines)
                  "totalLines" (getf window :total-lines))))))))

(defun register-read-tool (ctx services caps)
  "Register the `read' tool and its scope-aware system-prompt guidance.

CTX is the registration context; SERVICES is the plist of the tool registry, the
prompt registry, and the filesystem instance the tool reads through.  CAPS is the
deployment's resolved read caps, a plist of `:limit', `:max-line-length',
`:max-bytes', and `:stream-min-size'.  Answers the disposers, in registration
order."
  (destructuring-bind (&key limit max-line-length max-bytes stream-min-size) caps
    (let ((registry (getf services :tools))
          (prompts (getf services :prompts))
          (fs (getf services :fs))
          (disposers '()))
      (push (system-prompt-section
             prompts ctx
             (list :name +read-section-name+
                   :order (system-prompt-get-section-order prompts :tool-read)
                   :text (lambda (context)
                           (if (null (tool-runtime-get registry "read"
                                                       (getf context :scope)))
                               ""
                               +read-guidance+))))
            disposers)
      (let ((tool (make-read-tool
                   :ctx ctx
                   :filesystem fs
                   :max-limit limit
                   :max-line-length max-line-length
                   :max-bytes max-bytes
                   :stream-min-size stream-min-size
                   :parameter-descriptions
                   (list "limit"
                         (format nil "Maximum number of lines to return. Defaults to ~d."
                                 limit))
                   :output
                   (list
                    :schema +read-output-schema+
                    :render
                    (lambda (args value)
                      (let* ((lines (json-object-field value "lines"))
                             (offset (json-object-field value "offset"))
                             (total (json-object-field value "totalLines"))
                             (outcome (list :offset offset :lines lines
                                            :total-lines total))
                             (truncated (%read-truncated-by-bytes-p
                                         value (wire-read-limit args limit))))
                        (when truncated (setf (getf outcome :truncated-by-bytes) t))
                        (vector (list :type :text
                                      :text (format-read-output
                                             (json-object-field value "path")
                                             outcome)))))
                    :presentation-meta
                    (lambda (args value)
                      (declare (ignore args))
                      (let ((lang (lang-from-path (json-object-field value "path"))))
                        (append (list "path" (json-object-field value "path")
                                      "offset" (json-object-field value "offset")
                                      "lines" (json-object-field value "lines")
                                      "totalLines" (json-object-field value "totalLines"))
                                (when lang (list "lang" lang))))))
                   :is-concurrency-safe (lambda (args) (declare (ignore args)) t)
                   :present-result #'%present-read-result
                   :present-call #'%present-read-call)))
        (push (tool-runtime-register registry ctx (tool-definition-plist tool))
              disposers)
        (nreverse disposers)))))
