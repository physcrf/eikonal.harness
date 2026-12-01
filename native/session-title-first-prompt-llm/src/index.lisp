;;;; index.lisp --- the first-human-message model provider
;;;;
;;;; Port of `session-title-first-prompt-llm/src/index.ts'.  The plugin owns one
;;;; decision — a title is proposed from the first eligible human message — and
;;;; hands everything else to the shared policy in
;;;; EIKONAL.HARNESS.SESSION.SESSION-TITLE-LLM: `register-session-title-llm-provider' resolves
;;;; the configuration, frames the selected messages, runs the auxiliary call
;;;; under its deadline, and validates the answer.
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

(defparameter +first-prompt-config-schema+
  (schemastery:schema-object (session-title-llm-config-fields))
  "This plugin's own Loader schema over the shared fields.

The original repeats the field object per plugin because the Loader walks each
plugin's schema statically; sharing the object would make one plugin's schema the
other's.")

(defun validate-first-prompt-config (config)
  "Validate CONFIG against this plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +first-prompt-config-schema+ config))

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
   ctx config +first-prompt-plugin-name+ :first-prompt
   #'session-title-first-prompt-select-messages))

(define-service first-prompt-service
    (:documentation
     "The first-human-message model-backed session-title provider.

CONTEXT is the composition context (the provider's call closures resolve the LLM
and title services through it) and CONFIGURATION the deployment policy.")
  ((context :initarg :context :reader first-prompt-service-context)
   (configuration :initarg :configuration :reader first-prompt-service-configuration)
   (disposers :initform '() :accessor first-prompt-service-disposers)))

(defmethod activate ((service first-prompt-service))
  (setf (first-prompt-service-disposers service)
        (list (apply-session-title-first-prompt-llm
               (first-prompt-service-context service)
               (first-prompt-service-configuration service))))
  service)

(defmethod deactivate ((service first-prompt-service))
  (dolist (dispose (reverse (first-prompt-service-disposers service)))
    (funcall dispose))
  (setf (first-prompt-service-disposers service) '())
  (values))
