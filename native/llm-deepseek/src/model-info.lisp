;;;; model-info.lisp --- protocol-independent model capabilities
;;;;
;;;; Port of `common/model-info.ts`.  Two answers: the advisory catalog entry a
;;;; discovery consumer sees, and the exact capability set one operation runs
;;;; against, which is what `LlmAdapter.resolveModel` returns and what the call
;;;; config is validated against.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A reasoning effort id is a string
;;;;     `ReasoningEffortId('off')` is a branded string, and EIKONAL.HARNESS.LLM.LLM kept it
;;;;     a string: its exact-model validator requires one and its call-config
;;;;     resolver compares a request's effort against these ids with EQUAL.  A
;;;;     keyword here would be refused there, so the four ids, the four names,
;;;;     and the four descriptions are strings, while everything else this
;;;;     package owns is a keyword.
;;;;
;;;;   An uncatalogued model is text only
;;;;     This is the original's own choice, and it is kept deliberately:
;;;;     declaring an unverified image capability would let the host persist
;;;;     input the endpoint may reject on every later turn.

(in-package #:eikonal.harness.native.llm-deepseek)

(alexandria:define-constant +reasoning-effort-choices+ (vector (list :id "off" :name "Off"
                :description "Use for simple tasks that do not need reasoning.")
          (list :id "low" :name "Low"
                :description "Prefer for routine or latency-sensitive tasks.")
          (list :id "high" :name "High"
                :description "The default balance for most tasks.")
          (list :id "max" :name "Max"
                :description "Reserve for the hardest quality-first tasks."))
  :test #'equalp
  :documentation "The reasoning choices a thinking-enabled deployment advertises.")

(defparameter +off-only-reasoning-efforts+
  (subseq +reasoning-effort-choices+ 0 1)
  "The single choice a deployment with thinking disabled advertises.")

(defun catalog-model-info (provider model)
  "Advertise one catalog entry MODEL under the registered route PROVIDER."
  (append (list :provider provider
                :id (catalog-model-id model)
                :name (or (catalog-model-name model) (catalog-model-id model)))
          (when (catalog-model-description model)
            (list :description (catalog-model-description model)))
          (list :input-modalities
                (or (catalog-model-input-modalities model) #(:text)))
          (when (catalog-model-badge model)
            (list :badge (catalog-model-badge model)))))

(defun model-info (connection provider model)
  "Resolve MODEL's effective capabilities against one configuration generation.

CONNECTION is the validated connection facts, PROVIDER the registered route, and
MODEL the requested wire model id."
  (let* ((configured (find model (connection-models connection)
                           :key #'catalog-model-id :test #'equal))
         (context-window (or (and configured (catalog-model-context-window configured))
                             (connection-default-context-window connection)))
         (defaults (connection-defaults connection))
         (effort (request-defaults-reasoning-effort defaults))
         (off-p (equal effort "off"))
         (low-p (equal effort "low"))
         (max-p (equal effort "max")))
    (append (if configured
                (catalog-model-info provider configured)
                (list :provider provider :id model :name model
                      :input-modalities #(:text)))
            (list :context (list :context-window context-window)
                  :default-max-tokens (or (and configured (catalog-model-max-tokens configured))
                                          (connection-max-tokens connection)))
            (when (and configured (catalog-model-system-prompt-update configured))
              (list :system-prompt-update (catalog-model-system-prompt-update configured)))
            (list :reasoning
                  (if (eq (request-defaults-thinking defaults) :disabled)
                      (list :efforts +off-only-reasoning-efforts+
                            :default-effort "off")
                      (list :efforts +reasoning-effort-choices+
                            :default-effort (cond (off-p "off")
                                                  (low-p "low")
                                                  (max-p "max")
                                                  (t "high"))))))))
