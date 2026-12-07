;;;; glob.lisp --- the model-facing `glob' tool
;;;;
;;;; Port of `fs/tool-fs-search/src/glob.ts'.  Discover files whose paths match a
;;;; glob pattern, sorted by modification time.  Execution spawns the ripgrep
;;;; binary through the subprocess seam with a plain argv vector; this module owns
;;;; the model-facing schema, argument validation, argv construction, result
;;;; parsing, inline sampling, and formatting.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The canonical value and the caps are plists
;;;;     `{ root, paths }' is `(\"root\" ROOT \"paths\" #(…))', and `GlobToolCaps'
;;;;     is a keyword-keyed plist.
;;;;   `sep' is the POSIX separator
;;;;     Only the POSIX branch is ported, as everywhere in this repository, so
;;;;     `node:path.sep' is always `/' here and the grouping reads that.
;;;;   The `over-cap result' description is built from the caps
;;;;     The original interpolates the resolved caps into both the prompt guidance
;;;;     and the tool description; here one function renders each.
;;;;   `apply' is APPLY-GLOB-TOOL
;;;;     `applyGlobTool' is APPLY-GLOB-TOOL; the service's registration entry
;;;;     point is REGISTER-TOOL-FS-SEARCH (see index.lisp).

(in-package #:eikonal.harness.native.tool-fs-search)

(alexandria:define-constant +glob-max-results+ 100
  :test #'equalp
  :documentation "Default cap on paths retained inline by one `glob' call.")

(alexandria:define-constant +glob-vcs-excludes+ '(".git" ".svn" ".hg" ".bzr" ".jj" ".sl")
  :test #'equalp
  :documentation "Directory names ripgrep must never descend into for a discovery listing.

Each name is excluded with TWO negated globs: an any-depth directory glob that
prunes the directory during traversal, and a contents glob that still excludes the
internals when the search root itself is at or inside the directory.")

(defparameter +glob-pattern-description+
  (concatenate 'string
               "Glob pattern to match file paths against (e.g. \"**/*.ts\", "
               "\"src/**/*.test.js\"). A pattern with no \"/\" matches the basename "
               "at any depth, so \"*\" and \"*.ts\" both search the whole tree; include "
               "a separator to anchor the depth.")
  "What the `pattern' parameter is described as, verbatim.")

(alexandria:define-constant +glob-path-description+ "Directory to search in. Defaults to the session workspace; a relative path resolves against it."
  :test #'equalp
  :documentation "What the `path' parameter is described as, verbatim.")

(alexandria:define-constant +glob-section-name+ "tool:glob"
  :test #'equalp
  :documentation "The prompt section the `glob' tool contributes.")

;;; ---------------------------------------------------------------------------
;;; Reading the model's arguments
;;; ---------------------------------------------------------------------------

(defun %wire (object key)
  "KEY's value in the wire object OBJECT, or NIL when it is absent."
  (json-object-field object key))

(defun %wire2 (object key)
  "Two values: KEY's value in OBJECT, and whether OBJECT states KEY."
  (json-object-field object key))

(defun %stated-p (object key)
  "Whether OBJECT states KEY, whether or not its value is NIL."
  (nth-value 1 (json-object-field object key)))

(defun %blank-p (value)
  "Whether VALUE is not a string, or a string holding only whitespace."
  (or (not (stringp value))
      (zerop (length (string-trim +whitespace+ value)))))

(defun parse-glob-args (args)
  "Validate the value constraints the parameter schema cannot express.

Signals INVALID-SEARCH-ARGUMENT-ERROR for a blank pattern or a blank stated path."
  (when (%blank-p (%wire args "pattern"))
    (error 'invalid-search-argument-error
           :message "pattern must be a non-empty string"))
  (when (and (%stated-p args "path") (%blank-p (%wire args "path")))
    (error 'invalid-search-argument-error
           :message "path must be a non-empty string when given"))
  (append (list :pattern (%wire args "pattern"))
          (when (%stated-p args "path") (list :path (%wire args "path")))))

;;; ---------------------------------------------------------------------------
;;; The argv vector
;;; ---------------------------------------------------------------------------

(defun build-glob-command (input)
  "Build the fixed `rg --files' argv for one `glob' call.

Every model-controlled value is a plain argv element — no shell layer exists, so no
quoting applies — and the search root rides behind `--' so a leading-dash path can
never be parsed as a flag."
  (append (list "--files"
                (format nil "--glob=~a" (getf input :pattern))
                "--sort=modified"
                "--no-ignore"
                "--hidden")
          (loop for name in +glob-vcs-excludes+
                append (list (format nil "--glob=!**/~a" name)
                             (format nil "--glob=!**/~a/**" name)))
          (when (member :path input)
            (list "--" (getf input :path)))))

;;; ---------------------------------------------------------------------------
;;; Sampling an over-cap result
;;; ---------------------------------------------------------------------------

(defun %strip-leading-separators (path)
  "PATH with every leading `/` removed."
  (let ((start 0)
        (length (length path)))
    (loop while (and (< start length) (char= (char path start) #\/))
          do (incf start))
    (subseq path start)))

(defun %relative-to-search-root (path root)
  "Remove the displayed search-root prefix before choosing a top-level group."
  (if (string= root ".")
      (if (uiop:string-prefix-p "./" path) (subseq path 2) path)
      (let ((root-end (length root)))
        (loop while (and (> root-end 0) (char= (char root (1- root-end)) #\/))
              do (decf root-end))
        (let ((trimmed-root (subseq root 0 root-end)))
          (cond ((zerop (length trimmed-root)) (%strip-leading-separators path))
                ((string= path trimmed-root) "")
                ((uiop:string-prefix-p (concatenate 'string trimmed-root "/") path)
                 (subseq path (1+ (length trimmed-root))))
                (t path))))))

(defun %top-level-segment (path)
  "PATH's leading segment, the top-level entry the path sits under.

Leading separators are stripped first so an absolute path groups by its first real
name instead of collapsing into an empty group."
  (let* ((trimmed (%strip-leading-separators path))
         (cut (position #\/ trimmed)))
    (if cut (subseq trimmed 0 cut) trimmed)))

(defun sample-across-top-level (paths max-items &optional (root "."))
  "Choose the inline page of an over-cap result by round-robin across top-level entries.

Answers `(:items LIST :shown N :total N)'.  Group order and order within each group
follow PATHS, so a flat result reproduces the modification-time head."
  (let ((groups (make-hash-table :test #'equal))
        (new-groups '()))
    (dolist (path (coerce paths 'list))
      (let* ((key (%top-level-segment (%relative-to-search-root path root)))
             (cell (gethash key groups)))
        (if cell
            (vector-push-extend path (car cell))
            (let ((items (make-array 1 :adjustable t :fill-pointer 1
                                     :initial-element path)))
              (setf (gethash key groups) (list items))
              (push key new-groups)))))
    (let ((active (loop for key in (nreverse new-groups)
                        collect (list key (car (gethash key groups)) 0)))
          (taken (make-hash-table :test #'equal))
          (taken-order '())
          (count 0))
      (loop while (and active (< count max-items))
            do (let ((next '()))
                 (dolist (record active)
                   (when (>= count max-items) (return))
                   (incf count)
                   (destructuring-bind (key items index) record
                     (let ((bucket-cell (gethash key taken)))
                       (if bucket-cell
                           (vector-push-extend (aref items index) (car bucket-cell))
                           (let ((bucket (make-array 1 :adjustable t :fill-pointer 1
                                                     :initial-element (aref items index))))
                             (setf (gethash key taken) (list bucket))
                             (push key taken-order))))
                     (when (< (1+ index) (length items))
                       (push (list key items (1+ index)) next))))
                 (setf active (nreverse next))))
      (let ((ordered (reverse taken-order))
            (items '()))
        (dolist (key ordered)
          (dolist (item (coerce (car (gethash key taken)) 'list))
            (push item items)))
        (list :items (nreverse items)
              :shown (length ordered)
              :total (hash-table-count groups))))))

;;; ---------------------------------------------------------------------------
;;; Formatting
;;; ---------------------------------------------------------------------------

(defun %format-glob-page (items seen spill-ref basis)
  "Format one bounded page and the recovery path for its complete sorted result."
  (let ((body (format nil "~{~a~^~%~}" items))
        (recovery (if spill-ref
                      (format nil "Full sorted result stored at: ~a. ~a"
                              (spill-ref-locator spill-ref)
                              (spill-ref-retrieval-hint spill-ref))
                      "The complete result could not be saved; narrow pattern or path to see more.")))
    (format nil "~a~%~%(Showing ~d of ~d paths~a ~a)"
            body (length items) seen basis recovery)))

(defun format-glob-output (sample seen spill-ref)
  "Format a capped sampled page and its complete-result recovery path.

A flat result keeps the plain footer because its sample is the modification-time
head."
  (let ((basis (if (= (getf sample :total) seen)
                   "."
                   (concatenate
                    'string
                    (format nil ", sampled across ~d of the ~d top-level entries this pattern matched instead of taken in modification-time order."
                            (getf sample :shown) (getf sample :total))
                    (if (< (getf sample :shown) (getf sample :total))
                        " Narrow path to inspect a specific subtree."
                        "")))))
    (%format-glob-page (getf sample :items) seen spill-ref basis)))

(defun render-glob-paths (paths caps root &optional spill-ref)
  "Bound and format one canonical path list relative to its search root."
  (let ((paths (coerce paths 'list))
        (max-results (getf caps :max-results)))
    (cond ((null paths) "No files found")
          ((<= (length paths) max-results)
           (format nil "~{~a~^~%~}" paths))
          ((not (getf caps :sample-over-cap-glob-results))
           (%format-glob-page (subseq paths 0 max-results) (length paths) spill-ref "."))
          (t
           (format-glob-output (sample-across-top-level paths max-results root)
                               (length paths) spill-ref)))))

(defun glob-card-page (paths caps root)
  "The inline page of paths a completed `glob' card shows.

Computed the same way RENDER-GLOB-PATHS computes its model-facing page, so card and
text agree on which paths survived the cap.  Answers `(:items VECTOR :truncated BOOL)'."
  (let ((paths (coerce paths 'list))
        (max-results (getf caps :max-results)))
    (cond ((<= (length paths) max-results)
           (list :items (coerce paths 'vector) :truncated nil))
          ((not (getf caps :sample-over-cap-glob-results))
           (list :items (coerce (subseq paths 0 max-results) 'vector) :truncated t))
          (t
           (list :items (coerce (getf (sample-across-top-level paths max-results root)
                                      :items)
                                'vector)
                 :truncated t)))))

;;; ---------------------------------------------------------------------------
;;; UI presentation
;;; ---------------------------------------------------------------------------

(defun present-glob-call (args)
  "Present one pending call: a search card titled by the pattern (and root)."
  (let ((pattern (%wire args "pattern"))
        (path (%wire args "path"))
        (path-present (%stated-p args "path")))
    (list :card :generic
          :title (format nil "Glob ~a~@[ in ~a~]" pattern (if path-present path nil))
          :kind :search
          :raw-input pattern)))

(defun present-glob-result (args result)
  "Present one completed call from the result's projected metadata, or NIL.

A failed result, absent or malformed metadata, or the other tool's shape answers
NIL so a UI falls back to the generic card."
  (declare (ignore args))
  (unless (getf result :is-error)
    (let ((view (search-view-from-meta (getf result :meta))))
      (when (and view (eq (getf view :shape) :paths))
        view))))

;;; ---------------------------------------------------------------------------
;;; The body and the definition
;;; ---------------------------------------------------------------------------

(defun %glob-execute (subprocess caps args exec)
  "The `glob' body: validate, spawn ripgrep through SUBPROCESS, and return the path list."
  (let* ((input (parse-glob-args args))
         (run (run-ripgrep subprocess exec "glob" (build-glob-command input)
                           (getf caps :raw-output-max-bytes)
                           (getf caps :grace-ms)
                           (getf caps :stderr-max-bytes)))
         (root (if (member :path input)
                   (to-workdir-relative (getf input :path) (getf run :workdir))
                   ".")))
    (if (getf run :no-matches)
        (list "root" root "paths" (vector))
        (let ((all '()))
          (dolist (line (%split-lines (getf run :stdout)))
            (unless (zerop (length line))
              (push (to-workdir-relative line (getf run :workdir)) all)))
          (list "root" root "paths" (coerce (nreverse all) 'vector))))))

(defun glob-description (caps)
  "The `glob' tool description the model reads, as CAPS shape it."
  (let ((over-cap (if (getf caps :sample-over-cap-glob-results)
                      (format nil "a larger result instead returns ~d paths sampled across top-level entries"
                              (getf caps :max-results))
                      (format nil "a larger result returns the first ~d paths in modification-time order"
                              (getf caps :max-results)))))
    (concatenate
     'string
     "Find files whose paths match a glob pattern. Returns matching file paths — never directories — "
     "including hidden and ignored files (VCS metadata directories are excluded). "
     (format nil "Up to ~d paths come back in modification-time order; ~a, "
             (getf caps :max-results) over-cap)
     "says so, and reports where the complete sorted list was saved. This tool does not enumerate directory entries.")))

(defun %glob-parameters ()
  "The `glob' parameter map, as the author value-schema DSL spells it."
  (list "pattern" (list "type" "string" "required" t
                        "description" +glob-pattern-description+)
        "path" (list "type" "string"
                     "description" +glob-path-description+)))

(defun %glob-output-schema ()
  "The `glob' output contract, as the author value-schema DSL spells it."
  (list "type" "object" "additionalProperties" nil
        "properties" (list "root" (list "type" "string" "required" t)
                           "paths" (list "type" "array" "required" t
                                         "items" (list "type" "string")))))

(defun %glob-guidance (caps)
  "The `glob' prompt guidance, as CAPS shape it."
  (let ((over-cap (if (getf caps :sample-over-cap-glob-results)
                      "while a larger one is sampled across top-level entries, so it spans the tree instead of one subtree."
                      "while a larger one keeps the modification-time-ordered head.")))
    (concatenate
     'string
     "Use the glob tool — not shell find — to discover files by path pattern. A pattern with no \"/\" matches basenames at any depth, so \"*\" matches every file in the tree rather than its top level. "
     "Results are files only, never directories, and include hidden and ignored files: a result that fits comes back in modification-time order, "
     over-cap)))

(define-tool glob
    (:name "glob" :safety :read
     :slots ((ctx) (caps) (subprocess)))
  ((pattern string :required t
            :description +glob-pattern-description+)
   (path string
         :description +glob-path-description+))
  (let ((wire (append
               (list "pattern" (glob-args-pattern args))
               (when (glob-args-path-present-p args)
                 (list "path" (glob-args-path args))))))
    (%glob-execute (glob-tool-subprocess tool) (glob-tool-caps tool) wire exec)))

(defun apply-glob-tool (ctx services caps)
  "Register the `glob' tool and its scope-aware system-prompt guidance.

CTX is the registration context; SERVICES is the plist of the tool registry, the
prompt registry, the subprocess provider, and the optional spill store the
composition supplies.  Answers the disposers, in registration order, that withdraw
the section, the tool definition, and the post-execute listener."
  (let* ((registry (getf services :tools))
         (prompts (getf services :prompts))
         (subprocess (getf services :subprocess))
         (spill (getf services :spill))
         (over-cap-guidance (if (getf caps :sample-over-cap-glob-results)
                                "while a larger one is sampled across top-level entries, so it spans the tree instead of one subtree."
                                "while a larger one keeps the modification-time-ordered head."))
         (section
           (system-prompt-section
            prompts ctx
            (list :name +glob-section-name+
                  :order (system-prompt-get-section-order prompts :tool-glob)
                  :text (lambda (context)
                          (if (null (tool-runtime-get registry "glob" (getf context :scope)))
                              ""
                              (concatenate
                               'string
                               "Use the glob tool — not shell find — to discover files by path pattern. A pattern with no \"/\" matches basenames at any depth, so \"*\" matches every file in the tree rather than its top level. "
                               "Results are files only, never directories, and include hidden and ignored files: a result that fits comes back in modification-time order, "
                               over-cap-guidance))))))
         (tool
           (make-glob-tool
            :ctx ctx
            :caps caps
            :subprocess subprocess
            :description (glob-description caps)
            :parameters (%glob-parameters)
            :timeout-ms (getf caps :timeout-ms)
            :output
            (list
             :schema (%glob-output-schema)
             :render
             (lambda (args value)
               (declare (ignore args))
               (vector (list :type :text
                             :text (render-glob-paths (%wire value "paths")
                                                      caps
                                                      (%wire value "root")))))
             :presentation-meta
             (lambda (args value)
               (declare (ignore args))
               (let* ((paths (%wire value "paths"))
                      (page (glob-card-page paths caps (%wire value "root"))))
                 (glob-search-meta
                  (list :items (getf page :items)
                        :truncated (getf page :truncated)
                        :seen (length paths))
                  (getf caps :max-meta-bytes)))))
            :present-call #'present-glob-call
            :present-result #'present-glob-result))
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
                    (let ((paths (%wire value "paths")))
                      (if (<= (length paths) (getf caps :max-results))
                          decision
                          (let ((spill-ref (try-save-formatted-result
                                            ctx spill exec "glob-results.txt"
                                            (format nil "~{~a~^~%~}"
                                                    (coerce paths 'list)))))
                            (list* :kind :accept
                                   :content (vector
                                             (list :type :text
                                                   :text (render-glob-paths
                                                          paths caps
                                                          (%wire value "root")
                                                          spill-ref)))
                                   (when (member :additional-contexts decision)
                                     (list :additional-contexts
                                           (getf decision :additional-contexts))))))))))))
    )
    (list section registration listener)))
