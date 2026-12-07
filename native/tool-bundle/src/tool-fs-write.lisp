;;;; write.lisp --- the model-facing `write' tool
;;;;
;;;; Port of `fs/tool-fs/src/write.ts'.  One optional intent from the single
;;;; policy slot, then `ctx.fs.writeText' with no stat, then the resulting version
;;;; is recorded; no policy means an unconditional atomic create-or-overwrite.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A card's diffs are keyword-keyed
;;;;     `FileDiff' is persisted JSON, but the pending and completed cards are UI
;;;;     values, so PRESENT-RESULT re-keys the narrowed hunks onto the card's
;;;;     vocabulary (`:PATH', `:OLD-TEXT', `:NEW-TEXT') — the reading
;;;;     EIKONAL.HARNESS.FS.TOOL-STR-REPLACE-EDITOR settled on.  Both cards then carry one
;;;;     shape rather than the pending one keyword-keyed and the settled one not.
;;;;   `value.before === null' is EQ to the symbol NULL
;;;;     The canonical value is JSON, where null is `CL:NULL'; a create therefore
;;;;     projects an empty hunk list, which the `operation' member distinguishes
;;;;     from an unchanged overwrite.

(in-package #:eikonal.harness.native.tool-fs)

(alexandria:define-constant +write-section-name+ "tool:write"
  :test #'equalp
  :documentation "The prompt section the `write' tool contributes.")

(defun parse-write-args (args)
  "Validate the value constraints the parameter schema cannot express.

Only a non-blank `file_path' — an empty `content' is legitimate (it writes an
empty file).  Answers `(:file-path P :content C)'."
  (when (%blank-p (%wire args "file_path"))
    (refusal "file_path must be a non-empty string"))
  (list :file-path (%wire args "file_path") :content (%wire args "content")))

(defun format-write-output (display-path outcome)
  "Format OUTCOME as one model-facing confirmation envelope.

OUTCOME's `operation' selects the Created/Updated wording; no file content is
echoed back."
  (format nil "<path>~a</path>~%<type>file</type>~%<content>~%~a file~%</content>"
          display-path
          (if (eq (getf outcome :operation) :create) "Created" "Updated")))

(defun %card-diffs (diffs)
  "Diffs D present as card hunks, with the card's keyword keys."
  (map 'vector (lambda (diff)
                 (list :path (json-object-field diff "path")
                       :old-text (json-object-field diff "oldText")
                       :new-text (json-object-field diff "newText")))
       diffs))

(defun %present-write-result (args result)
  "Present one completed write as a diff card, or NIL for a failed result.

The diffs repeat because completed views replace the pending view; they come from
the applied metadata, falling back to the whole-file diff the call args describe
for a create, an unchanged overwrite, or malformed replay metadata."
  (unless (getf result :is-error)
    (let* ((meta (getf result :meta))
           (narrowed (diffs-from-meta meta))
           (path (%wire args "file_path"))
           (diffs (if narrowed
                      (%card-diffs narrowed)
                      (vector (list :path path
                                    :old-text 'null
                                    :new-text (%wire args "content"))))))
      (list :card :diff :title (format nil "Write ~a" path) :diffs diffs))))

(defun %write-guidance (registry scope)
  "The `write' prompt text for SCOPE, as the visible tools shape it."
  (concatenate
   'string
   "Use the write tool to create files or completely replace file contents. "
   "Existing files are overwritten, so read an existing file first (the default "
   "fs-observation-policy requires it)"
   (if (null (tool-runtime-get registry "edit" scope))
       ""
       " and prefer edit for targeted changes")
   "."))

(defun %write-parameters (sandbox)
  "The `write' parameter map, with the escalation fields under a confining backend."
  (append
   (list "file_path" (list "type" "string" "required" t
                           "description" "Path to write, resolved by the filesystem backend.")
         "content" (list "type" "string" "required" t
                         "description" "Full UTF-8 text content to write."))
   (when (fs-sandbox-controller-escalation-modes sandbox)
     (fs-sandbox-controller-schema-fields sandbox))))

(alexandria:define-constant +write-output-schema+ (list "type" "object" "additionalProperties" nil
        "properties"
        (list "path" (list "type" "string" "required" t)
              "operation" (list "type" "string" "required" t
                                "enum" (vector "create" "update"))
              "before" (list "required" t
                             "oneOf" (vector (list "type" "string")
                                             (list "type" "null")))
              "after" (list "type" "string" "required" t)))
  :test #'equalp
  :documentation "The `write' output contract, as the author value-schema DSL spells it.")

(define-tool write
    (:name "write" :safety :write
     :slots ((ctx) (sandbox) (filesystem)))
  ((file-path string :required t :wire "file_path"
              :description "Path to write, resolved by the filesystem backend.")
   (content string :required t
            :description "Full UTF-8 text content to write.")
   (sandbox-permissions string :wire "sandbox_permissions"
                        :description "The wider sandbox mode this write needs. Only valid as a one-shot retry of a denied operation; requires justification and user approval.")
   (justification string
                  :description "Required with sandbox_permissions."))
  (let* ((file-path (write-args-file-path args))
         (content (write-args-content args))
         ;; The policy resolver and the observation waterfall take the wire
         ;; shape, because the escalation fields are conditional and the
         ;; controller reads their presence.  Rebuild it from the typed slots.
         (wire (append
                (list "file_path" file-path "content" content)
                (when (write-args-sandbox-permissions-present-p args)
                  (list "sandbox_permissions"
                        (write-args-sandbox-permissions args)))
                (when (write-args-justification-present-p args)
                  (list "justification" (write-args-justification args)))))
         (input (parse-write-args wire))
         (sandbox (write-tool-sandbox tool))
         (ctx (write-tool-ctx tool))
         (sandbox-policy
           (fs-sandbox-controller-resolve-policy sandbox "write" wire exec))
         (fs (write-tool-filesystem tool))
         (target (file-system-resolve
                  fs (getf input :file-path)
                  :cwd (or (getf sandbox-policy :workspace-root)
                           (session-cwd exec))
                  :signal (execution-signal exec)))
         (intent (host:context-waterfall
                  ctx 'fs/write-intent target (%actor exec)
                  (lambda (&rest ignored)
                    (declare (ignore ignored))
                    nil))))
    (let ((outcome
            (handler-case
                (file-system-write-text
                 fs target (getf input :content)
                 intent (execution-signal exec) sandbox-policy)
              (fs-error (condition)
                (error (remediate-fs-error
                        (fs-sandbox-controller-map-error
                         sandbox condition sandbox-policy)
                        (fs-target-display-path target)))))))
      (host:context-emit
       ctx 'fs/observed target
       (list :kind :present
             :version (fs-write-outcome-version outcome))
       (%actor exec))
      (list "path" (fs-target-display-path target)
            "operation" (string-downcase
                         (symbol-name (fs-write-outcome-operation outcome)))
            "before" (or (fs-write-outcome-before outcome) 'null)
            "after" (fs-write-outcome-after outcome)))))

(defun register-write-tool (ctx services sandbox)
  "Register the `write' tool and its scope-aware system-prompt guidance.

CTX is the registration context; SERVICES is the plist of the tool registry, the
prompt registry, and the filesystem instance the tool writes through; SANDBOX is
the shared mutation controller.  Answers the disposers, in registration order."
  (let ((registry (getf services :tools))
        (prompts (getf services :prompts))
        (fs (getf services :fs))
        (disposers '()))
    (push (system-prompt-section
           prompts ctx
           (list :name +write-section-name+
                 :order (system-prompt-get-section-order prompts :tool-write)
                 :text (lambda (context)
                         (let ((scope (getf context :scope)))
                           (if (null (tool-runtime-get registry "write" scope))
                               ""
                               (%write-guidance registry scope))))))
          disposers)
    (let ((tool
            (make-write-tool
             :ctx ctx
             :sandbox sandbox
             :filesystem fs
             :description "Create or fully replace a UTF-8 text file."
             :parameters (%write-parameters sandbox)
             :output
             (list
              :schema +write-output-schema+
              :render (lambda (args value)
                        (declare (ignore args))
                        (vector (list :type :text
                                      :text (format-write-output
                                             (json-object-field value "path")
                                             (list :operation
                                                   (intern (string-upcase
                                                            (json-object-field value "operation"))
                                                           :keyword))))))
              :presentation-meta
              (lambda (args value)
                (let ((before (json-object-field value "before")))
                  (list "operation" (json-object-field value "operation")
                        "diffs" (if (json-null-p before)
                                    (vector)
                                    (compute-hunk-diffs (%wire args "file_path")
                                                        before
                                                        (json-object-field value "after")))))))
             :present-call (lambda (args)
                             (list :card :diff
                                   :title (format nil "Write ~a" (%wire args "file_path"))
                                   :diffs (vector (list :path (%wire args "file_path")
                                                        :old-text 'null
                                                        :new-text (%wire args "content")))
                                   :locations (vector (list :path (%wire args "file_path")))))
             :present-result #'%present-write-result)))
      (push (tool-runtime-register registry ctx (tool-definition-plist tool))
            disposers)
      (nreverse disposers))))
