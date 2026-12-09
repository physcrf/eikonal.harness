;;;; apply-patch-tool.lisp --- the model-facing apply_patch tool
;;;;
;;;; Port of `fs/tool-fs/src/apply-patch.ts' plus the value/render part of
;;;; `apply-patch-output.ts', for the operations this port's commit stage supports
;;;; (add, update, delete).  Registration is opt-in through `applyPatch', matching
;;;; the shipped compositions' `applyPatch: false'.
;;;;
;;;; Differences from the original:
;;;;   A stopped commit is a value, a refused plan is an error
;;;;     Syntax and preflight refusals signal PATCH-TOOL-ERROR, which the tool
;;;;     executor turns into a failed result carrying the code; a commit that
;;;;     stopped part-way answers the operations it completed and skipped.
;;;;   No presentation metadata yet
;;;;     The original also derives diff hints for the client; this port's value
;;;;     omits them, so a stopped commit renders its text summary only.

(in-package #:eikonal.harness.native.tool-fs)

(defparameter +apply-patch-description+
  (concatenate 'string
               "Create, update, or delete UTF-8 text files with one Codex-style patch; "
               "prefer it over multiple edit calls when a change spans several files or "
               "separated regions.")
  "The tool's description, as the original states it.")

(defparameter +apply-patch-parameter-description+
  (concatenate 'string
               "Codex patch text: start with *** Begin Patch and end with *** End Patch. "
               "Use *** Add File: path with + lines; *** Update File: path with @@ or "
               "@@ context and space-prefixed context, + added, or - removed lines; "
               "*** End of File anchors the last hunk to the file end. Use "
               "*** Delete File: path to delete. Paths are relative to the Session "
               "working directory. Read existing files before updating or deleting them.")
  "The `input' parameter's description.")

(alexandria:define-constant +apply-patch-output-schema+ (list "type" "object" "additionalProperties" nil
        "properties"
        (list "phase" (list "type" "string" "enum" (vector "commit") "required" t)
              "cancelled" (list "type" "boolean" "required" t)
              "affectedPaths" (list "type" "array" "required" t
                                    "items" (list "type" "string"))
              "operations"
              (list "type" "array" "required" t
                    "items"
                    (list "type" "object" "additionalProperties" nil
                          "properties"
                          (list "index" (list "type" "integer" "required" t)
                                "kind" (list "type" "string" "required" t
                                             "enum" (vector "add" "update" "delete" "move"))
                                "path" (list "type" "string" "required" t)
                                "destination" (list "type" "string")
                                "patchLine" (list "type" "integer" "required" t)
                                "status" (list "type" "string" "required" t
                                               "enum" (vector "completed" "failed" "skipped"))
                                "message" (list "type" "string"))))))
  :test #'equalp
  :documentation "The commit value's contract, narrowed to the operations this port commits.")

(defun %patch-kind-name (kind)
  (string-downcase (symbol-name kind)))

(defun %patch-status-name (status)
  (string-downcase (symbol-name status)))

(defun %apply-patch-value (plan report)
  "PLAN and REPORT as the tool's canonical commit value."
  (let* ((operations (getf report :operations))
         (plan-operations (getf plan :operations))
         (paths (loop for outcome in operations
                      when (eq (getf outcome :status) :completed)
                        collect (getf outcome :path))))
    (list "phase" "commit"
          "cancelled" (and (getf report :stopped)
                           (not (some (lambda (outcome)
                                        (eq :failed (getf outcome :status)))
                                      operations)))
          "affectedPaths" (coerce paths 'vector)
          "operations"
          (coerce
           (loop for outcome in operations
                 for operation = (find (getf outcome :index) plan-operations
                                       :key (lambda (op) (getf op :index)))
                 collect
                 (append (list "index" (getf outcome :index)
                               "kind" (%patch-kind-name (getf outcome :kind))
                               "path" (getf outcome :path)
                               "patchLine" (getf operation :patch-line)
                               "status" (%patch-status-name (getf outcome :status)))
                         (when (getf outcome :destination)
                           (list "destination" (getf outcome :destination)))
                         (when (getf outcome :message)
                           (list "message" (getf outcome :message)))))
           'vector))))

(defun %render-apply-patch (value)
  "The model-facing summary of VALUE, as the original renders it."
  (let* ((operations (coerce (json-object-field value "operations") 'list))
         (completed (remove-if-not (lambda (operation)
                                     (equal "completed" (json-object-field operation "status")))
                                   operations))
         (stopped (or (json-object-field value "cancelled")
                      (find-if-not (lambda (operation)
                                     (equal "completed" (json-object-field operation "status")))
                                   operations))))
    (if (null operations)
        "Success. No operations in patch."
        (if (null stopped)
            (format nil "Success. Updated the following files:~%~{M ~a~^~%~}"
                    (mapcar (lambda (operation) (json-object-field operation "path"))
                            completed))
            (let ((lines (list (format nil "Patch stopped after ~d of ~d operations."
                                       (length completed) (length operations)))))
              (when completed
                (push (format nil "~{M ~a~^~%~}"
                              (mapcar (lambda (operation)
                                        (json-object-field operation "path"))
                                      completed))
                      lines))
              (dolist (status '("failed" "skipped"))
                (let ((matching (remove-if-not
                                 (lambda (operation)
                                   (equal status (json-object-field operation "status")))
                                 operations)))
                  (when matching
                    (push (format nil "~@[~a~]~%~{~a~^~%~}"
                                  (if (equal status "failed") "Failed:" "Not executed:")
                                  (mapcar (lambda (operation)
                                            (format nil "- ~a ~a~@[: ~a~]"
                                                    (json-object-field operation "kind")
                                                    (json-object-field operation "path")
                                                    (json-object-field operation "message")))
                                          matching))
                          lines))))
              (format nil "~{~a~^~%~}" (nreverse lines)))))))

(alexandria:define-constant +apply-patch-section-name+ "tool:apply_patch"
  :test #'equalp
  :documentation "The prompt section naming when to prefer a patch over separate edits.")

(defparameter +apply-patch-guidance+
  (concatenate 'string
               "Prefer apply_patch over separate edit calls for changes across files or "
               "separated regions. Read a file before updating, deleting, or moving it "
               "(the default fs-observation-policy requires it), unless you just created "
               "or edited it in this session. The whole patch is checked first (syntax, "
               "hunk matching, missing files) and a rejected patch changes nothing; once "
               "applying starts, operations run in order, stop at the first failure, and "
               "are not rolled back, so re-read affected files before retrying when needed.")
  "The guidance the original registers beside the tool.")

(define-tool apply-patch
    (:name "apply_patch"
     :safety :write
     :slots ((ctx) (sandbox) (filesystem)))
  ((input string :required t
          :description +apply-patch-parameter-description+))
  (let* ((wire (list "input" (apply-patch-args-input args)))
         (patch (json-object-field wire "input"))
         (ctx (apply-patch-tool-ctx tool))
         (sandbox (apply-patch-tool-sandbox tool))
         (sandbox-policy
           (fs-sandbox-controller-resolve-policy sandbox "apply_patch" wire exec))
         (fs (apply-patch-tool-filesystem tool))
         (cwd (session-cwd exec))
         (plan (plan-patch fs (or (getf sandbox-policy :workspace-root) cwd)
                           patch
                           :signal (execution-signal exec)))
         (report (commit-patch ctx fs exec plan
                               :sandbox-policy sandbox-policy)))
    (%apply-patch-value plan report)))

(defun register-apply-patch-tool (ctx services sandbox)
  "Register `apply_patch' over the injected filesystem, gated by the observation policy.

CTX is the registration context; SERVICES is the plist of the tool registry, the
prompt registry, and the filesystem instance the patch commits through; SANDBOX
is the shared mutation controller the write and edit tools use.  Answers the
disposers, in registration order."
  (let ((registry (getf services :tools))
        (prompts (getf services :prompts))
        (fs (getf services :fs))
        (disposers '()))
    ;; The guidance follows the tool's visibility: a scope that cannot see
    ;; `apply_patch' renders an empty section, exactly as the write tool's does.
    (push (system-prompt-section
           prompts ctx
           (list :name +apply-patch-section-name+
                 :order (system-prompt-get-section-order prompts :tool-apply-patch)
                 :text (lambda (context)
                         (if (null (tool-runtime-get registry "apply_patch"
                                                     (getf context :scope)))
                             ""
                             +apply-patch-guidance+))))
          disposers)
    (let ((tool
            (make-apply-patch-tool
             :ctx ctx
             :sandbox sandbox
             :filesystem fs
             :description +apply-patch-description+
             :parameters
             (list "input" (list "type" "string" "required" t
                                 "description" +apply-patch-parameter-description+))
             :output
             (list
              :schema +apply-patch-output-schema+
              :render (lambda (args value)
                        (declare (ignore args))
                        (vector (list :type :text
                                      :text (%render-apply-patch value)))))
             :present-call
             (lambda (args)
               (list :card "generic" :title "Apply patch"
                     :raw-input args)))))
      (push (tool-runtime-register registry ctx (tool-definition-plist tool))
            disposers)
      (nreverse disposers))))
