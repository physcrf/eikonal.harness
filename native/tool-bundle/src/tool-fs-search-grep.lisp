;;;; grep.lisp --- the model-facing `grep' tool
;;;;
;;;; Port of `fs/tool-fs-search/src/grep.ts'.  Search file contents with a ripgrep
;;;; regular expression, using a fixed line-oriented `rg --json' command so file
;;;; path, line number, and line text parse without colon-splitting ambiguity.
;;;; This module owns the model-facing schema, argument validation, argv
;;;; construction, `--json' record parsing, per-line preview retention, match
;;;; retention, grouping, and formatting; process concerns stay behind
;;;; `ctx.subprocess'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The canonical value is a plist of match objects
;;;;     `{ matches: GrepMatch[] }' is `(\"matches\" #((\"path\" … \"lineNumber\" …
;;;;     \"line\" …)))', the shape the declared output schema validates.
;;;;   `Object.hasOwn' and `!== undefined' are presence tests
;;;;     `data.lines.text' is read by key presence, because a stated JSON null and
;;;;     an absent key both read as NIL otherwise.
;;;;   `apply' is APPLY-GREP-TOOL
;;;;     `applyGrepTool' is APPLY-GREP-TOOL; the service's registration entry
;;;;     point is REGISTER-TOOL-FS-SEARCH (see index.lisp).

(in-package #:eikonal.harness.native.tool-fs-search)

(alexandria:define-constant +grep-max-matches+ 250
  :test #'equalp
  :documentation "Default cap on flat matches retained inline by one `grep' call.")

(alexandria:define-constant +grep-max-line-bytes+ 2000
  :test #'equalp
  :documentation "Default cap in bytes on one matched-line preview.")

(alexandria:define-constant +grep-section-name+ "tool:grep"
  :test #'equalp
  :documentation "The prompt section the `grep' tool contributes.")

(alexandria:define-constant +grep-pattern-description+ "Regular expression to search for (ripgrep syntax)."
  :test #'equalp
  :documentation "What the `pattern' parameter is described as, verbatim.")

(alexandria:define-constant +grep-path-description+ "File or directory to search. Defaults to the session workspace; a relative path resolves against it."
  :test #'equalp
  :documentation "What the `path' parameter is described as, verbatim.")

(alexandria:define-constant +grep-include-description+ "One glob filter for which files to search (e.g. \"*.ts\", \"*.{js,jsx}\"). Not a list; negation is not supported."
  :test #'equalp
  :documentation "What the `include' parameter is described as, verbatim.")

;;; ---------------------------------------------------------------------------
;;; Reading the model's arguments
;;; ---------------------------------------------------------------------------

(defun %validate-include (include)
  "Reject an `include' that is not ONE positive glob filter.

Blank strings, negated patterns, and comma-separated lists are refused; a comma
inside a brace group is fine."
  (when (zerop (length (string-trim +whitespace+ include)))
    (error 'invalid-search-argument-error
           :message "include must be a non-empty glob when given"))
  (when (char= (char include 0) #\!)
    (error 'invalid-search-argument-error
           :message "include must be a positive glob filter; negated patterns (\"!…\") are not supported"))
  (let ((brace-depth 0))
    (loop for char across include
          do (cond ((char= char #\{) (incf brace-depth))
                   ((char= char #\}) (setf brace-depth (max 0 (1- brace-depth))))
                   ((and (char= char #\,) (zerop brace-depth))
                    (error 'invalid-search-argument-error
                           :message "include must be one glob, not a comma-separated list (use {a,b} alternation instead)"))))))

(defun parse-grep-args (args)
  "Validate the value constraints the parameter schema cannot express.

A non-EMPTY pattern (whitespace is a legitimate regex), a non-blank stated path,
and a single positive `include' glob."
  (when (zerop (length (%wire args "pattern")))
    (error 'invalid-search-argument-error
           :message "pattern must be a non-empty string"))
  (when (and (%stated-p args "path") (%blank-p (%wire args "path")))
    (error 'invalid-search-argument-error
           :message "path must be a non-empty string when given"))
  (when (%stated-p args "include")
    (%validate-include (%wire args "include")))
  (append (list :pattern (%wire args "pattern"))
          (when (%stated-p args "path") (list :path (%wire args "path")))
          (when (%stated-p args "include") (list :include (%wire args "include")))))

;;; ---------------------------------------------------------------------------
;;; The argv vector
;;; ---------------------------------------------------------------------------

(defun build-grep-command (input)
  "Build the fixed line-oriented `rg --json' argv for one `grep' call.

Every model-controlled value is a plain argv element; the pattern and include ride
in `--flag=value' form and the target behind `--', so a leading-dash value can never
be parsed as a flag."
  (append (list "--json" (format nil "--regexp=~a" (getf input :pattern)))
          (when (member :include input)
            (list (format nil "--glob=~a" (getf input :include))))
          (when (member :path input)
            (list "--" (getf input :path)))))

;;; ---------------------------------------------------------------------------
;;; Parsing the `--json' transport
;;; ---------------------------------------------------------------------------

(defun %malformed-record (detail &optional cause)
  "Signal the uniform malformed-output failure for one transport DETAIL."
  (error 'search-error :code +search-failed+
                       :message (format nil "grep received malformed ripgrep --json output (~a)" detail)
                       :cause cause))

(defun %strip-line-terminator (text)
  "TEXT without one trailing `\\r?\\n', the original's `replace(/\\r?\\n$/, '')'."
  (let ((length (length text)))
    (if (and (plusp length) (char= (char text (1- length)) #\Newline))
        (if (and (> length 1) (char= (char text (- length 2)) #\Return))
            (subseq text 0 (- length 2))
            (subseq text 0 (1- length)))
        text)))

(defun parse-record (line)
  "Parse one `rg --json' NDJSON LINE into a match, or NIL for a non-match record.

A line that is not JSON, or a `match' record missing its path / line number / line
content, signals SEARCH_FAILED.  A match whose line is not valid UTF-8 yields a
placeholder preview rather than failing the whole search."
  (let ((parsed (handler-case (json-parse line)
                  (json-error (cause)
                    (%malformed-record "a line is not JSON" cause)))))
    (unless (json-object-p parsed)
      (%malformed-record "a record is not an object"))
    (if (not (equal (%wire parsed "type") "match"))
        nil
        (let ((data (%wire parsed "data")))
          (unless (json-object-p data)
            (%malformed-record "a match record has no data"))
          (let ((path-object (%wire data "path")))
            (unless (json-object-p path-object)
              (%malformed-record "a match record has no path text"))
            (let ((path-text (%wire path-object "text")))
              (unless (stringp path-text)
                (%malformed-record "a match record has no path text"))
              (let ((line-number (%wire data "line_number")))
                (unless (numberp line-number)
                  (%malformed-record "a match record has no line number"))
                (let ((lines (%wire data "lines")))
                  (unless (json-object-p lines)
                    (%malformed-record "a match record has no line content"))
                  (multiple-value-bind (text text-present) (%wire2 lines "text")
                    (multiple-value-bind (bytes bytes-present) (%wire2 lines "bytes")
                      (cond ((and text-present (stringp text))
                             (make-grep-match path-text line-number
                                              (%strip-line-terminator text)))
                            ((and bytes-present (stringp bytes))
                             (make-grep-match path-text line-number
                                              "(line is not valid UTF-8)"))
                            (t
                             (%malformed-record "a match record has neither line text nor bytes")))))))))))))

(defun parse-grep-matches (stdout)
  "Parse complete `rg --json' STDOUT into flat matches, in output order."
  (let ((matches '()))
    (dolist (line (%split-lines stdout))
      (unless (zerop (length line))
        (let ((match (parse-record line)))
          (when match (push match matches)))))
    (nreverse matches)))

;;; ---------------------------------------------------------------------------
;;; Formatting
;;; ---------------------------------------------------------------------------

(defun %match-noun (count)
  "`match' for a count of one, `matches' otherwise."
  (if (= count 1) "match" "matches"))

(defun format-grep-matches (matches)
  "Group flat MATCHES by file (first-seen order) into the model-facing body."
  (let ((by-file (make-hash-table :test #'equal))
        (order '()))
    (loop for match across (coerce matches 'vector)
          for path = (grep-match-path match)
          do (let ((cell (gethash path by-file)))
               (if cell
                   (setf (cdr cell) (append (cdr cell) (list match)))
                   (progn
                     (setf (gethash path by-file) (cons path (list match)))
                     (push path order)))))
    (let ((sections '()))
      (dolist (path (nreverse order))
        (let* ((group (cdr (gethash path by-file)))
               (rows (format nil "~{~a~^~%~}"
                             (mapcar (lambda (match)
                                       (format nil "Line ~d: ~a"
                                               (grep-match-line-number match)
                                               (grep-match-line match)))
                                     group))))
          (push (format nil "~a~%~a" path rows) sections)))
      (format nil "~{~a~^~%~%~}" (nreverse sections)))))

(defun format-grep-output (retained spill-ref)
  "Format the model-facing `grep' result: a found-count header, the matches grouped
by file, then — when the result was capped — a footer with the recovery path."
  (let* ((header (if (retained-items-truncated retained)
                     (format nil "Found ~d of ~d matches"
                             (retained-items-kept retained)
                             (retained-items-seen retained))
                     (format nil "Found ~d ~a"
                             (retained-items-seen retained)
                             (%match-noun (retained-items-seen retained)))))
         (body (format-grep-matches (retained-items-items retained))))
    (if (not (retained-items-truncated retained))
        (format nil "~a~%~%~a" header body)
        (let ((recovery (if spill-ref
                            (format nil "Full grep result stored at: ~a. ~a"
                                    (spill-ref-locator spill-ref)
                                    (spill-ref-retrieval-hint spill-ref))
                            "The complete result could not be saved; narrow pattern, path, or include to see more.")))
          (format nil "~a~%~%~a~%~%(~a)" header body recovery)))))

(defun format-retained-grep (retained &optional spill-ref)
  "Format one already-retained match list for the model-facing surface."
  (if (zerop (retained-items-seen retained))
      "No matches found"
      (format-grep-output retained spill-ref)))

;;; ---------------------------------------------------------------------------
;;; UI presentation
;;; ---------------------------------------------------------------------------

(defun present-grep-call (args)
  "Present one pending call: a search card titled by the pattern, target, and include."
  (let ((pattern (%wire args "pattern"))
        (path (%wire args "path"))
        (path-present (%stated-p args "path"))
        (include (%wire args "include"))
        (include-present (%stated-p args "include")))
    (list :card :generic
          :title (format nil "Grep ~a~@[ in ~a~]~@[ (~a)~]"
                         pattern
                         (if path-present path nil)
                         (if include-present include nil))
          :kind :search
          :raw-input pattern)))

(defun present-grep-result (args result)
  "Present one completed call from the result's projected metadata, or NIL."
  (declare (ignore args))
  (unless (getf result :is-error)
    (let ((view (search-view-from-meta (getf result :meta))))
      (when (and view (eq (getf view :shape) :matches))
        view))))

;;; ---------------------------------------------------------------------------
;;; The body and the definition
;;; ---------------------------------------------------------------------------

(defun %grep-execute (subprocess caps args exec)
  "The `grep' body: validate, spawn ripgrep through SUBPROCESS, and return matches."
  (let* ((input (parse-grep-args args))
         (run (run-ripgrep subprocess exec "grep" (build-grep-command input)
                           (getf caps :raw-output-max-bytes)
                           (getf caps :grace-ms)
                           (getf caps :stderr-max-bytes))))
    (if (getf run :no-matches)
        (list "matches" (vector))
        (let ((all '()))
          (dolist (raw (parse-grep-matches (getf run :stdout)))
            (push (make-grep-match
                   (to-workdir-relative (grep-match-path raw) (getf run :workdir))
                   (grep-match-line-number raw)
                   (grep-match-line raw))
                  all))
          (list "matches" (coerce (nreverse all) 'vector))))))

(defun grep-description (caps)
  "The `grep' tool description the model reads, as CAPS shape it."
  (concatenate
   'string
   "Search file contents with a ripgrep regular expression. Returns matching lines with line numbers, grouped by file. "
   (format nil "Returns the first ~d matches inline; a capped result reports where the complete match list was saved. "
           (getf caps :max-matches))
   "Use read on a matched file for surrounding context."))

(defun %grep-parameters ()
  "The `grep' parameter map, as the author value-schema DSL spells it."
  (list "pattern" (list "type" "string" "required" t
                        "description" +grep-pattern-description+)
        "path" (list "type" "string"
                     "description" +grep-path-description+)
        "include" (list "type" "string"
                        "description" +grep-include-description+)))

(defun %grep-output-schema ()
  "The `grep' output contract, as the author value-schema DSL spells it."
  (list "type" "object" "additionalProperties" nil
        "properties"
        (list "matches"
              (list "type" "array" "required" t
                    "items" (list "type" "object" "additionalProperties" nil
                                  "properties"
                                  (list "path" (list "type" "string" "required" t)
                                        "lineNumber" (list "type" "integer" "required" t)
                                        "line" (list "type" "string" "required" t)))))))

(defun %previewed-matches (matches max-line-bytes)
  "MATCHES with every line previewed to MAX-LINE-BYTES, keeping every match.

The spill artifact holds the COMPLETE result, so no inline cap applies here."
  (coerce (loop for match across (coerce matches 'vector)
                collect (make-grep-match (grep-match-path match)
                                         (grep-match-line-number match)
                                         (preview-line (grep-match-line match)
                                                       max-line-bytes)))
          'vector))

(define-tool grep
    (:name "grep" :safety :read
     :slots ((ctx) (caps) (subprocess)))
  ((pattern string :required t
            :description +grep-pattern-description+)
   (path string
         :description +grep-path-description+)
   (include string
            :description +grep-include-description+))
  (let ((wire (append
               (list "pattern" (grep-args-pattern args))
               (when (grep-args-path-present-p args)
                 (list "path" (grep-args-path args)))
               (when (grep-args-include-present-p args)
                 (list "include" (grep-args-include args))))))
    (%grep-execute (grep-tool-subprocess tool) (grep-tool-caps tool) wire exec)))

(defun apply-grep-tool (ctx services caps)
  "Register the `grep' tool and its scope-aware system-prompt guidance.

CTX is the registration context; SERVICES is the plist of the tool registry, the
prompt registry, the subprocess provider, and the optional spill store the
composition supplies.  Answers the disposers, in registration order, that withdraw
the section, the tool definition, and the post-execute listener."
  (let* ((registry (getf services :tools))
         (prompts (getf services :prompts))
         (subprocess (getf services :subprocess))
         (spill (getf services :spill))
         (section
           (system-prompt-section
            prompts ctx
            (list :name +grep-section-name+
                  :order (system-prompt-get-section-order prompts :tool-grep)
                  :text (lambda (context)
                          (let ((scope (getf context :scope)))
                            (if (null (tool-runtime-get registry "grep" scope))
                                ""
                                (concatenate
                                 'string
                                 "Use the grep tool — not shell grep or rg — to search file contents."
                                 (if (null (tool-runtime-get registry "read" scope))
                                     ""
                                     " Use read on a matched file when you need surrounding context."))))))))
         (tool
           (make-grep-tool
            :ctx ctx
            :caps caps
            :subprocess subprocess
            :description (grep-description caps)
            :parameters (%grep-parameters)
            :timeout-ms (getf caps :timeout-ms)
            :output
            (list
             :schema (%grep-output-schema)
             :render
             (lambda (args value)
               (declare (ignore args))
               (vector (list :type :text
                             :text (format-retained-grep
                                    (retain-grep-matches (%wire value "matches")
                                                         (getf caps :max-matches)
                                                         (getf caps :max-line-bytes))))))
             :presentation-meta
             (lambda (args value)
               (declare (ignore args))
               (grep-search-meta
                (retain-grep-matches (%wire value "matches")
                                     (getf caps :max-matches)
                                     (getf caps :max-line-bytes))
                (getf caps :max-meta-bytes))))
            :present-call #'present-grep-call
            :present-result #'present-grep-result))
         (definition (tool-definition-plist tool))
         (registration (tool-runtime-register registry ctx definition))
         (listener
           (host:context-on
            ctx 'tools/post-execute
            (lambda (exec result next)
              (let* ((decision (funcall next))
                     (value (accepted-direct-call-value
                             registry definition exec result decision)))
                (if (null value)
                    decision
                    (let ((matches (%wire value "matches")))
                      (if (<= (length matches) (getf caps :max-matches))
                          decision
                          (let* ((previewed (%previewed-matches
                                             matches (getf caps :max-line-bytes)))
                                 (spill-ref (try-save-formatted-result
                                             ctx spill exec "grep-results.txt"
                                             (format nil "Found ~d ~a~%~%~a"
                                                     (length matches)
                                                     (%match-noun (length matches))
                                                     (format-grep-matches previewed)))))
                            (list* :kind :accept
                                   :content (vector
                                             (list :type :text
                                                   :text (format-retained-grep
                                                          (retain-grep-matches
                                                           matches
                                                           (getf caps :max-matches)
                                                           (getf caps :max-line-bytes))
                                                          spill-ref)))
                                   (when (member :additional-contexts decision)
                                     (list :additional-contexts
                                           (getf decision :additional-contexts))))))))))))
    )
    (list section registration listener)))
