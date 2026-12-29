;;;; index.lisp --- the first-human-message model provider
;;;;
;;;; Port of `session-title-first-prompt-llm/src/index.ts'.  The plugin owns one
;;;; decision — a title is proposed from the first eligible human message — and
;;;; hands everything else to the shared policy in LLM-POLICY.LISP:
;;;; `register-session-title-llm-provider' resolves the configuration, frames the
;;;; selected messages, runs the auxiliary call under its deadline, and validates
;;;; the answer.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The selector is a named function
;;;;     `apply' passes an inline arrow function upstream.  It is named and
;;;;     exported here so the empty-request refusal is reachable from a test
;;;;     without a spy, which is the one structural deviation.

(in-package #:eikonal.harness.native.session-title-first-prompt-llm)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +first-prompt-plugin-name+ "session-title-first-prompt-llm"
  :test #'equalp
  :documentation "The plugin name recorded with generated titles and read back by a Loader row.")

(alexandria:define-constant +first-prompt-inject+ (list +session-title-service-name+ 'llm +sessions-service-name+)
  :test #'equalp
  :documentation "The services whose presence gates activation, in the original's own order.

The title service is where the provider registers, and the model runtime and the
session store are what the shared policy's call and the request it runs over
need; naming all three is what makes the plugin activate only in a composition
that can actually generate a title.")

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defconfig first-prompt-config
  ((target-words
    :type :positive-integer
    :required t
    :documentation "The fallback title length in words.")
   (target-cjk-characters
    :type :positive-integer
    :required t
    :documentation "The fallback title length in CJK characters.")
   (max-input-bytes
    :type :positive-integer
    :required t
    :documentation "The input byte budget for the title call.")
   (max-output-tokens
    :type :positive-integer
    :required t
    :documentation "The output token budget for the title call.")
   (timeout-ms
    :type :positive-integer
    :required t
    :documentation "The title call deadline in milliseconds.")
   (provider
    :type :string
    :documentation "The model route provider, or NIL for the configured default.")
   (model
    :type :string
    :documentation "The model id, or NIL for the configured default.")))

(defun %config-plist (configuration)
  "Answer the plist the shared title policy reads from CONFIGURATION.

CONFIGURATION is a FIRST-PROMPT-CONFIG built by the composition entry; a raw
plist passes through for a direct caller."
  (if (not (typep configuration 'first-prompt-config))
      configuration
      (let ((provider (first-prompt-config-provider configuration))
            (model (first-prompt-config-model configuration)))
        (append
         (list :target-words (first-prompt-config-target-words configuration)
               :target-cjk-characters
               (first-prompt-config-target-cjk-characters configuration)
               :max-input-bytes (first-prompt-config-max-input-bytes configuration)
               :max-output-tokens (first-prompt-config-max-output-tokens configuration)
               :timeout-ms (first-prompt-config-timeout-ms configuration))
         (when provider (list :provider provider))
         (when model (list :model model))))))

;;; ---------------------------------------------------------------------------
;;; The selector
;;; ---------------------------------------------------------------------------

(defun session-title-first-prompt-select-messages (messages)
  "The exact source subset one first-prompt revision proposes a title from.

MESSAGES is the eligible human-message vector; the answer is its first element.
An empty request is impossible through the service, which schedules no revision
before an eligible message, so it is refused here at the provider's own boundary
rather than by the shared call policy."
  (if (plusp (length messages))
      (vector (aref messages 0))
      (error 'session-title-llm-error
             :message "first-prompt title provider requires one human message")))

;;; ---------------------------------------------------------------------------
;;; The installer and the plugin
;;; ---------------------------------------------------------------------------

(defun apply-session-title-first-prompt-llm (ctx config)
  "Register the first-prompt model provider through CTX and answer NIL."
  (register-session-title-llm-provider
   ctx (%config-plist config) +first-prompt-plugin-name+ :first-prompt
   #'session-title-first-prompt-select-messages))

(define-service first-prompt-service
    (:requires
     (list eikonal.harness.native.session-title:+session-title-service-name+
           'eikonal.harness.native.llm:llm
           eikonal.harness.native.session:+sessions-service-name+)
     :mixins disposable-service-mixin
     :documentation
     "The first-human-message model-backed session-title provider.

CONTEXT is the composition context (the provider's call closures resolve the LLM
and title services through it) and CONFIGURATION the deployment policy.")
  ((context :initarg :context :reader first-prompt-service-context)
   (configuration :initarg :configuration :reader first-prompt-service-configuration)))

(defmethod activate ((service first-prompt-service))
  (service-add-disposers
   service
   (list (apply-session-title-first-prompt-llm
          (first-prompt-service-context service)
          (first-prompt-service-configuration service))))
  service)
