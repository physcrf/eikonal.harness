;;;; edit.lisp --- the model-facing `edit' tool
;;;;
;;;; Port of `fs/tool-fs/src/edit.ts'.  Literal replacement, unique-match by
;;;; default.  One optional guard from the single intent slot, then
;;;; `ctx.fs.editText' with no separate stat, then the observed version is
;;;; recorded; no policy means an unconditional atomic edit.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A card's diffs are keyword-keyed
;;;;     As in WRITE.LISP: the settled card re-keys the narrowed hunks onto the
;;;;     card's vocabulary so the pending and completed cards carry one shape.
;;;;   `args.old_string || null' is a blank check
;;;;     An empty or absent `old_string' is the whole-file replacement the
;;;;     original's falsy test produces; a common-lisp empty string is true, so
;;;;     the check is spelled out.

(in-package #:dsh.fs.tool-fs)

(defparameter +edit-section-name+ "tool:edit"
  "The prompt section the `edit' tool contributes.")

(defun parse-edit-args (args)
  "Validate the value constraints the parameter schema cannot express.

A non-blank `file_path', a non-empty `old_string', and differing strings — an
equal pair would be a guaranteed no-op edit.  Answers `(:file-path P :old-string
O :new-string N :replace-all BOOL)'."
  (when (%blank-p (%wire args "file_path"))
    (refusal "file_path must be a non-empty string"))
  (let ((old (%wire args "old_string"))
        (new (%wire args "new_string")))
    (when (or (not (stringp old)) (zerop (length old)))
      (refusal "old_string must be a non-empty string"))
    (when (equal old new)
      (refusal "old_string and new_string must differ"))
    (list :file-path (%wire args "file_path")
          :old-string old
          :new-string new
          :replace-all (and (%wire args "replace_all") t))))

(defun format-edit-output (display-path replace-all)
  "Format an edit success as a Claude-style model-facing message.

REPLACE-ALL selects the all-occurrences wording over the single-replacement one."
  (if replace-all
      (format nil "The file ~a has been updated. All occurrences were successfully replaced."
              display-path)
      (format nil "The file ~a has been updated successfully." display-path)))

(defun %present-edit-result (args result)
  "Present one completed edit from the result's persisted hunks, or NIL.

An error result or malformed replay metadata answers NIL — edit has no whole-file
fallback, only a literal replacement — so a UI falls back to the generic card."
  (unless (getf result :is-error)
    (let ((narrowed (diffs-from-meta (getf result :meta))))
      (when narrowed
        (list :card :diff
              :title (format nil "Edit ~a" (%wire args "file_path"))
              :diffs (%card-diffs narrowed))))))

(defparameter +edit-guidance+
  (concatenate
   'string
   "Use the edit tool for targeted changes to existing UTF-8 text files. It "
   "replaces literal old_string with new_string; by default old_string must appear "
   "exactly once. If old_string appears multiple times, provide a more specific "
   "old_string or set replace_all to true. Read the file first (the default "
   "fs-observation-policy requires it), unless you just created or edited it in "
   "this session.")
  "What the `edit' tool's prompt section says, verbatim.")

(defun %edit-parameters (sandbox)
  "The `edit' parameter map, with the escalation fields under a confining backend."
  (append
   (list "file_path" (list "type" "string" "required" t
                           "description" "Path to edit, resolved by the filesystem backend.")
         "old_string" (list "type" "string" "required" t
                            "description" "Literal text to replace. Must match exactly.")
         "new_string" (list "type" "string" "required" t
                            "description" "Literal replacement text. Use an empty string to delete the match.")
         "replace_all" (list "type" "boolean"
                             "description"
                             (concatenate
                              'string
                              "Replace all matches. Defaults to false; when false, "
                              "old_string must appear exactly once.")))
   (when (fs-sandbox-controller-escalation-modes sandbox)
     (fs-sandbox-controller-schema-fields sandbox))))

(defparameter +edit-output-schema+
  (list "type" "object" "additionalProperties" nil
        "properties"
        (list "path" (list "type" "string" "required" t)
              "before" (list "type" "string" "required" t)
              "after" (list "type" "string" "required" t)))
  "The `edit' output contract, as the author value-schema DSL spells it.")

(defun register-edit-tool (ctx sandbox)
  "Register the `edit' tool and its scope-aware system-prompt guidance."
  (let ((registry (cordis:context-get ctx +tool-runtime-service-name+))
        (prompts (cordis:context-get ctx +system-prompt-service-name+)))
    (system-prompt-section
     prompts ctx
     (list :name +edit-section-name+
           :order (system-prompt-get-section-order prompts :tool-edit)
           :text (lambda (context)
                   (let ((scope (getf context :scope)))
                     (if (null (tool-runtime-get registry "edit" scope))
                         ""
                         +edit-guidance+)))))
    (let ((tool
            (define-tool
             (list
              :name "edit"
              :description "Edit an existing UTF-8 text file by replacing literal text."
              :parameters (%edit-parameters sandbox)
              :output
              (list
               :schema +edit-output-schema+
               :render (lambda (args value)
                         (vector
                          (list :type :text
                                :text (format-edit-output
                                       (json-object-field value "path")
                                       (and (%wire args "replace_all") t)))))
               :presentation-meta
               (lambda (args value)
                 (list "diffs" (compute-hunk-diffs
                                (%wire args "file_path")
                                (json-object-field value "before")
                                (json-object-field value "after")))))
              :execute (lambda (args exec)
                         (let* ((input (parse-edit-args args))
                                (sandbox-policy
                                  (fs-sandbox-controller-resolve-policy
                                   sandbox "edit" args exec))
                                (fs (cordis:context-get (cordis:context-root ctx) +fs-service-name+))
                                (target (file-system-resolve
                                         fs (getf input :file-path)
                                         :cwd (or (getf sandbox-policy :workspace-root)
                                                  (session-cwd exec))
                                         :signal (getf exec :signal))))
                           ;; The intent slot can itself signal FS_NOT_OBSERVED for
                           ;; an unread target, so it sits inside the handler: both
                           ;; that refusal and the provider's guarded-mutation
                           ;; failure get the model-facing remedy below.
                           (let ((outcome
                                   (handler-case
                                       (let ((intent
                                               (cordis:context-waterfall
                                                ctx 'fs/edit-intent target (%actor exec)
                                                (lambda (&rest ignored)
                                                  (declare (ignore ignored))
                                                  nil))))
                                         (file-system-edit-text
                                          fs target
                                          (list :old-string (getf input :old-string)
                                                :new-string (getf input :new-string)
                                                :replace-all (getf input :replace-all))
                                          intent (getf exec :signal) sandbox-policy))
                                     (fs-error (condition)
                                       (error (remediate-fs-error
                                               (fs-sandbox-controller-map-error
                                                sandbox condition sandbox-policy)
                                               (fs-target-display-path target)))))))
                             (cordis:context-emit
                              ctx 'fs/observed target
                              (list :kind :present
                                    :version (fs-edit-outcome-version outcome))
                              (%actor exec))
                             (list "path" (fs-target-display-path target)
                                   "before" (fs-edit-outcome-before outcome)
                                   "after" (fs-edit-outcome-after outcome)))))
              :present-call (lambda (args)
                              (let ((old (%wire args "old_string")))
                                (list :card :diff
                                      :title (format nil "Edit ~a" (%wire args "file_path"))
                                      :diffs (vector
                                              (list :path (%wire args "file_path")
                                                    :old-text (if (and (stringp old)
                                                                       (plusp (length old)))
                                                                  old
                                                                  'null)
                                                    :new-text (%wire args "new_string")))
                                      :locations (vector (list :path (%wire args "file_path"))))))
              :present-result #'%present-edit-result))))
      (tool-runtime-register registry ctx tool)
      tool)))