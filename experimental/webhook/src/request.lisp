;;;; request.lisp --- validating one webhook rule's Session request
;;;;
;;;; Port of the request half of `packages/experimental/webhook/src/session.ts':
;;;; a rule runs trusted code and answers `null' or one Session request, and the
;;;; runtime snapshots and validates that answer before crossing any await.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The request is a string-keyed plist, and the answer is a plist
;;;;     A rule's result is untyped data; the wire names are strings, so the
;;;;     readers are JSON-object reads.  The resolved answer is a keyword-keyed
;;;;     plist of the values the creation transaction carries.
;;;;   The default model selection is passed in
;;;;     `ctx.agentDefaultModel.currentSelection()' is a service read; the caller
;;;;     supplies the same plist, so this module stays pure.
;;;;   An absolute path is UIOP's
;;;;     `isAbsolute' answers whether the host considers the path absolute;
;;;;     UIOP's absolute-pathname-p does the same for the port's hosts.

(in-package #:eikonal.harness.experimental.webhook)

(defparameter +max-safe-integer+ 9007199254740991
  "The largest integer JSON numbers can carry exactly (2^53 − 1).")

(defun %field (object name)
  (nth-value 0 (json-object-field object name)))

(defun %present-p (object name)
  (nth-value 1 (json-object-field object name)))

(defun required-string (record field)
  "RECORD's FIELD as a non-empty string, or a refusal naming it.

A field that is not a string, or is only whitespace, is refused with the
original's wording."
  (let ((value (%field record field)))
    (unless (and (stringp value) (plusp (length (string-trim '(#\Space #\Tab #\Newline #\Return) value))))
      (error 'simple-error
             :format-control "webhook Session request ~a must be a non-empty string"
             :format-arguments (list field)))
    value))

(defun absolute-path-p (path)
  "Whether PATH names an absolute filesystem location."
  (ignore-errors
    (uiop:absolute-pathname-p (uiop:parse-unix-namestring path))))

(defun %model-object-p (value)
  (json-object-p value))

(defun %positive-safe-integer-p (value)
  (and (integerp value) (plusp value) (<= value +max-safe-integer+)))

(defun resolve-webhook-session-request (input &key default-model)
  "Validate one rule result for a Session creation, and answer the snapshot.

INPUT is the rule's answer: a string-keyed plist, or NIL for no action.  The
answer is `(:WORKSPACE-PATH … :TITLE … :PROMPT … :AGENT-PRESET …
:PERMISSION-PRESET … :MODEL-SELECTION … :AGENT-OPTIONS …)'; DEFAULT-MODEL is the
plist a request without `model' inherits from."
  (when (or (null input) (not (json-object-p input)))
    (error "webhook rule result must be null or a Session request object"))
  (let* ((workspace-path (required-string input "workspacePath"))
         (title (required-string input "title"))
         (prompt (required-string input "prompt"))
         (agent-preset (required-string input "agentPreset"))
         (permission-preset (required-string input "permissionPreset"))
         (model (%field input "model")))
    (unless (absolute-path-p workspace-path)
      (error 'simple-error
             :format-control "webhook Session request workspacePath must be absolute, got ~a"
             :format-arguments (list (json-stringify workspace-path))))
    (when (and (%present-p input "model")
               (not (null model))
               (not (%model-object-p model)))
      (error "webhook Session request model must be an object"))
    (multiple-value-bind (model-selection agent-options)
        (if (null model)
            (let ((selected (or default-model
                                (list "provider" "" "model" ""))))
              (values selected
                      (list :provider (%field selected "provider")
                            :model (%field selected "model"))))
            (let* ((provider (required-string model "provider"))
                   (model-id (required-string model "model"))
                   (max-tokens (%field model "maxTokens")))
              (when (and (%present-p model "maxTokens")
                         (not (%positive-safe-integer-p max-tokens)))
                (error "webhook Session request model.maxTokens must be a positive safe integer"))
              (values (append (list :provider provider :model model-id)
                              (when max-tokens (list :max-tokens max-tokens)))
                      (append (list :provider provider :model model-id)
                              (when max-tokens (list :max-tokens max-tokens))))))
      (list :workspace-path workspace-path
            :title title
            :prompt prompt
            :agent-preset agent-preset
            :permission-preset permission-preset
            :model-selection model-selection
            :agent-options agent-options))))

(defun webhook-agent-options (resolved)
  "RESOLVED's provider route, which is what a webhook-created agent receives."
  (getf resolved :agent-options))

(defun webhook-model-selection (resolved)
  "RESOLVED's model selection, which the Session records."
  (getf resolved :model-selection))
