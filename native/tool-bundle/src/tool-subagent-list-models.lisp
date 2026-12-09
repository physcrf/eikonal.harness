;;;; list-models.lisp --- model-facing discovery of child LLM routes
;;;;
;;;; Port of `tool-subagent/src/list-models.ts'.
;;;;
;;;; One discovery tool per model-selectable delegation definition: it lists the
;;;; providers the Session's captured policy allows, their advertised models, and
;;;; one exact model's reasoning efforts.  Catalog membership stays advisory — an
;;;; adapter may accept a model it does not advertise — so this only tells the
;;;; model what it may name, not what will be accepted.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The discovery is synchronous
;;;;     `await llm.listModels(...)' and `await llm.resolveModelInfo(...)' are
;;;;     LLM-LIST-MODELS and LLM-RESOLVE-MODEL-INFO, which answer synchronously:
;;;;     this port's adapters declare their catalog and model metadata without
;;;;     provider I/O.
;;;;
;;;;   The request is read by presence
;;;;     The compiled parameter schema admits `provider' and `model' as optional
;;;;     strings, so an absent one is an absent key; the refusals below are the
;;;;     original's own ("`model' requires `provider'", "`provider' must be
;;;;     non-empty").  Every route the tool answers with was checked against the
;;;;     policy captured for this Session.

(in-package #:eikonal.harness.native.tool-subagent)

(alexandria:define-constant +list-subagent-models-name+ "list_subagent_models"
  :test #'equalp
  :documentation "The model-facing name of the child-route discovery tool.")

(defparameter +list-subagent-models-description+
  (concatenate
   'string
   "Discover LLM routes for subagents without changing the current Agent. Call with no arguments to list "
   "registered providers, with `provider` to list its advertised models, or with `provider` and `model` "
   "to inspect that exact model and its reasoning efforts. Catalog membership is advisory: an adapter may "
   "accept an unlisted model id. Use the returned ids with a delegation tool's `provider`, `model`, and "
   "`reasoning_effort` fields.")
  "The tool's own description, which also says what a catalog is worth.")

(defun %registered-provider (ctx policy provider-id)
  "One registered provider described by the LLM service, or a correctable refusal.

A missing provider is refused with the policy-allowed provider ids, because a
Session may select only those: the model can correct its own request from the
answer."
  (let ((providers (llm-list-providers ctx)))
    (or (find provider-id providers :key (lambda (provider) (getf provider :id))
                                   :test #'equal)
        (error "LLM provider \"~a\" is not registered; available providers: ~a"
               provider-id
               (let ((available
                       (loop for provider across providers
                             when (some (lambda (route)
                                          (equal (allowed-model-route-provider route)
                                                 (getf provider :id)))
                                        (getf policy :routes))
                               collect (getf provider :id))))
                 (if available
                     (format nil "~{~a~^, ~}" available)
                     "(none)"))))))

(defun %description-suffix (value)
  "VALUE as `: text', or the empty string when nothing stated one."
  (if value (format nil ": ~a" value) ""))

(defun %model-line (provider-id model)
  "One advertised or resolved MODEL as the model reads it."
  (format nil "~a/~a — ~a~a"
          provider-id (getf model :id) (getf model :name)
          (%description-suffix (getf model :description))))

(defun %provider-lines (providers)
  "The policy-allowed PROVIDERS as one line each, or the empty catalog's marker."
  (if (zerop (length providers))
      "(no LLM providers)"
      (format nil "~{~a~^~%~}"
              (loop for provider across providers
                    collect (format nil "~a — ~a" (getf provider :id) (getf provider :name))))))

(defun %effort-lines (reasoning)
  "One exact model's REASONING efforts as the model reads them."
  (let ((efforts (and reasoning (getf reasoning :efforts))))
    (if (or (null efforts) (zerop (length efforts)))
        "(no advertised reasoning efforts)"
        (format nil "~{~a~^~%~}"
                (loop for effort across efforts
                      for default = (and (equal (getf reasoning :default-effort)
                                                (getf effort :id))
                                         " (default)")
                      collect (format nil "~a~a — ~a~a"
                                      (getf effort :id) (or default "")
                                      (getf effort :name)
                                      (%description-suffix
                                       (getf effort :description))))))))

(defun %list-subagent-models (ctx llm policy request signal)
  "The discovery answer for one validated REQUEST under POLICY.

Answers the text the model reads; refuses an unknown provider, a provider or
model the Session's policy does not carry, and a `model' without its `provider'."
  (unless llm
    (error "cannot discover child LLM routes because the `llm` service is unavailable"))
  (let ((provider-id (getf request :provider))
        (model-id (getf request :model)))
    (when (and model-id (null provider-id))
      (error "`model` requires `provider`"))
    (when (null provider-id)
      (return-from %list-subagent-models
        (%provider-lines
         (remove-if-not (lambda (provider)
                          (some (lambda (route)
                                  (equal (allowed-model-route-provider route)
                                         (getf provider :id)))
                                (getf policy :routes)))
                        (llm-list-providers ctx)))))
    (when (zerop (length provider-id))
      (error "`provider` must be non-empty"))
    (let ((allowed-routes (remove-if-not (lambda (route)
                                           (equal (allowed-model-route-provider route)
                                                  provider-id))
                                         (getf policy :routes))))
      (when (null allowed-routes)
        (error "LLM provider \"~a\" is not allowed for this Session" provider-id))
      (let ((provider (%registered-provider ctx policy provider-id)))
        (when (null model-id)
          (return-from %list-subagent-models
            (let ((models (remove-if-not
                           (lambda (model)
                             (some (lambda (route)
                                     (equal (allowed-model-route-model route)
                                            (getf model :id)))
                                   allowed-routes))
                           (llm-list-models ctx (getf provider :id)))))
              (if (zerop (length models))
                  (format nil "(no advertised models for ~a)" (getf provider :id))
                  (format nil "~{~a~^~%~}"
                          (loop for model across models
                                collect (%model-line (getf provider :id) model)))))))
        (when (zerop (length model-id))
          (error "`model` must be non-empty"))
        (unless (some (lambda (route) (equal (allowed-model-route-model route) model-id))
                      allowed-routes)
          (error "child LLM route \"~a/~a\" is not allowed for this Session"
                 (getf provider :id) model-id))
        (let ((model (llm-resolve-model-info ctx (getf provider :id) model-id signal)))
          (format nil "~a~%Reasoning efforts:~%~a"
                  (%model-line (getf provider :id) model)
                  (%effort-lines (getf model :reasoning))))))))

(define-tool list-subagent-models
    (:name +list-subagent-models-name+
     :safety :read
     :slots ((ctx) (llm) (policy)))
  ((provider string
             :description "Registered LLM provider id. Omit to list providers.")
   (model string
          :description "Exact model id to inspect. Requires provider; omit to list that provider's advertised models."))
  (%list-subagent-models
   (list-subagent-models-tool-ctx tool)
   (list-subagent-models-tool-llm tool)
   (list-subagent-models-tool-policy tool)
   (delegation-model-request (tool-argument-raw args))
   (execution-signal exec)))

(defun register-list-subagent-models (ctx tools llm policy)
  "Register `list_subagent_models' for the definition POLICY belongs to.

CTX owns the registration; POLICY is the exact-route authority captured for the
Session this definition serves, which is what every answer is filtered through."
  (tool-runtime-register
   tools ctx
   (tool-definition-plist
    (make-list-subagent-models-tool
     :ctx ctx
     :llm llm
     :policy policy
     :description +list-subagent-models-description+
     :parameters
     (list "provider"
           (list "type" "string"
                 "description" "Registered LLM provider id. Omit to list providers.")
           "model"
           (list "type" "string"
                 "description"
                 (concatenate
                  'string
                  "Exact model id to inspect. Requires provider; omit to list that provider's "
                  "advertised models.")))
     :output (list :schema (list "type" "string")
                   :render (lambda (arguments result)
                             (declare (ignore arguments))
                             (vector (list :type :text :text result))))))))
