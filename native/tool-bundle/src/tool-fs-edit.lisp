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
;;;;   An anchored edit is allowed without a prior read
;;;;     The default fs-observation-policy refuses an edit to a target this
;;;;     session has not read, and looking at a file through the shell
;;;;     (`sed`/`cat`/`grep`) does not count as a read — so a model which
;;;;     inspected a region with the shell and then quoted it verbatim was
;;;;     refused anyway.  When the `old_string' really is in the file, the tool
;;;;     now reads the target itself (that read is what records the observation)
;;;;     and retries once — see %OBSERVE-ANCHORED-EDIT-TARGET.  An `old_string'
;;;;     that is not in the file still gets the refusal: that is the blind edit
;;;;     the guard exists to stop.  `write' quotes nothing and keeps its own
;;;;     read requirement.

(in-package #:eikonal.harness.native.tool-fs)

(alexandria:define-constant +edit-section-name+ "tool:edit"
  :test #'equalp
  :documentation "The prompt section the `edit' tool contributes.")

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

(alexandria:define-constant +edit-output-schema+ (list "type" "object" "additionalProperties" nil
        "properties"
        (list "path" (list "type" "string" "required" t)
              "before" (list "type" "string" "required" t)
              "after" (list "type" "string" "required" t)))
  :test #'equalp
  :documentation "The `edit' output contract, as the author value-schema DSL spells it.")

(defun %observe-anchored-edit-target (ctx exec fs target old-string)
  "Record an observation for TARGET when OLD-STRING really is in its current text.
Answers whether the observation was recorded.

The default fs-observation-policy refuses an edit to a target this session has not
read (`FS_NOT_OBSERVED'), and a shell look at the file (`sed`, `cat`, `grep`) does
not count as a read — the model has plainly seen those bytes, yet the edit is
refused.  `FS_STALE_VERSION' is the same story one step later: the file moved on
after the read, and the region the model quoted is often untouched.  An
`old_string' that is in the file is itself evidence that the region was seen, and
reading TARGET here records the observation at the version it has NOW — which is
what both guards ask for.  So this reads TARGET through the fs layer (the same read
the `read' tool makes) and answers T when the anchor is there.  Answers NIL when it
is not: then the refusal stands, because the model's picture of the file is wrong
and a blind edit is exactly what the guard stops.

Nothing is weakened for `write': a full overwrite quotes nothing, has no anchor to
check, and still needs its own read."
  (flet ((observing (thunk)
           ;; A cancellation is not a failed observation: it must reach the caller,
           ;; while any other failure means there is nothing to anchor against.
           (handler-case (funcall thunk)
             (error (condition)
               (if (and (execution-signal exec)
                        (eikonal.harness.util.timeout:abort-signal-aborted-p (execution-signal exec)))
                   (error condition)
                   nil)))))
    (let* ((info (observing (lambda () (file-system-stat fs target (execution-signal exec)))))
           (text (and info
                      (eq (fs-info-type info) :file)
                      (observing (lambda ()
                                   (file-system-read-text fs target
                                                          (execution-signal exec)))))))
      (when (and text (search old-string text))
        (host:context-emit ctx 'fs/observed target
                             (list :kind :present
                                   :version (fs-info-version info))
                             (%actor exec))
        t))))

(define-tool edit
    (:name "edit" :safety :write
     :slots ((ctx) (sandbox) (filesystem)))
  ((file-path string :required t :wire "file_path"
              :description "Path to edit, resolved by the filesystem backend.")
   (old-string string :required t :wire "old_string"
               :description "Literal text to replace. Must match exactly.")
   (new-string string :required t :wire "new_string"
               :description "Literal replacement text. Use an empty string to delete the match.")
   (replace-all boolean :wire "replace_all"
                :description "Replace all matches. Defaults to false; when false, old_string must appear exactly once.")
   (sandbox-permissions string :wire "sandbox_permissions"
                        :description "The wider sandbox mode this edit needs. Only valid as a one-shot retry of a denied operation; requires justification and user approval.")
   (justification string
                  :description "Required with sandbox_permissions."))
  (let* ((file-path (edit-args-file-path args))
         (old-string (edit-args-old-string args))
         (new-string (edit-args-new-string args))
         ;; The policy resolver and the waterfall take the wire shape; rebuild it
         ;; from the typed slots so the conditional escalation fields keep their
         ;; presence semantics.
         (wire (append
                (list "file_path" file-path
                      "old_string" old-string
                      "new_string" new-string)
                (when (edit-args-replace-all-present-p args)
                  (list "replace_all" (edit-args-replace-all args)))
                (when (edit-args-sandbox-permissions-present-p args)
                  (list "sandbox_permissions"
                        (edit-args-sandbox-permissions args)))
                (when (edit-args-justification-present-p args)
                  (list "justification" (edit-args-justification args)))))
         (input (parse-edit-args wire))
         (sandbox (edit-tool-sandbox tool))
         (ctx (edit-tool-ctx tool))
         (sandbox-policy
           (fs-sandbox-controller-resolve-policy sandbox "edit" wire exec))
         (fs (edit-tool-filesystem tool))
         (target (file-system-resolve
                  fs (getf input :file-path)
                  :cwd (or (getf sandbox-policy :workspace-root)
                           (session-cwd exec))
                  :signal (execution-signal exec))))
    ;; The intent slot can itself signal FS_NOT_OBSERVED for an unread target, so
    ;; it sits inside the handler: both that refusal and the provider's
    ;; guarded-mutation failure get the model-facing remedy below — except for the
    ;; one refusal whose anchor really is in the file, which becomes a read plus a
    ;; single retry (see %OBSERVE-ANCHORED-EDIT-TARGET).
    (flet ((attempt ()
             (let ((intent
                     (host:context-waterfall
                      ctx 'fs/edit-intent target (%actor exec)
                      (lambda (&rest ignored)
                        (declare (ignore ignored))
                        nil))))
               (file-system-edit-text
                fs target
                (list :old-string (getf input :old-string)
                      :new-string (getf input :new-string)
                      :replace-all (getf input :replace-all))
                intent (execution-signal exec) sandbox-policy)))
           (refuse (condition)
             (error (remediate-fs-error
                     (fs-sandbox-controller-map-error
                      sandbox condition sandbox-policy)
                     (fs-target-display-path target)))))
      (let ((outcome
              (handler-case
                  (attempt)
                (fs-error (condition)
                  (let ((mapped
                          (fs-sandbox-controller-map-error
                           sandbox condition sandbox-policy)))
                    ;; Two refusals have an anchor worth trusting: not-observed (a
                    ;; shell look does not count as a read) and stale (the file
                    ;; moved on since the read).  Either becomes a re-read plus one
                    ;; retry when OLD-STRING is really in the current text;
                    ;; otherwise the refusal stands.
                    (if (and (member (harness.error.code mapped)
                                     (list +fs-not-observed-code+
                                           +fs-stale-version-code+)
                                     :test #'string=)
                             (%observe-anchored-edit-target
                              ctx exec fs target (getf input :old-string)))
                        ;; The observation is recorded now: one retry, with its own
                        ;; refusal still remediated for the model.
                        (handler-case (attempt)
                          (fs-error (retry) (refuse retry)))
                        (refuse condition)))))))
        (host:context-emit
         ctx 'fs/observed target
         (list :kind :present
               :version (fs-edit-outcome-version outcome))
         (%actor exec))
        (list "path" (fs-target-display-path target)
              "before" (fs-edit-outcome-before outcome)
              "after" (fs-edit-outcome-after outcome))))))

(defun register-edit-tool (ctx services sandbox)
  "Register the `edit' tool and its scope-aware system-prompt guidance.

CTX is the registration context; SERVICES is the plist of the tool registry, the
prompt registry, and the filesystem instance the tool edits through; SANDBOX is
the shared mutation controller.  Answers the disposers, in registration order."
  (let ((registry (getf services :tools))
        (prompts (getf services :prompts))
        (fs (getf services :fs))
        (disposers '()))
    (push (system-prompt-section
           prompts ctx
           (list :name +edit-section-name+
                 :order (system-prompt-get-section-order prompts :tool-edit)
                 :text (lambda (context)
                         (let ((scope (getf context :scope)))
                           (if (null (tool-runtime-get registry "edit" scope))
                               ""
                               +edit-guidance+)))))
          disposers)
    (let ((tool
            (make-edit-tool
             :ctx ctx
             :sandbox sandbox
             :filesystem fs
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
             :present-result #'%present-edit-result)))
      (push (tool-runtime-register registry ctx (tool-definition-plist tool))
            disposers)
      (nreverse disposers))))
