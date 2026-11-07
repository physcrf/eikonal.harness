;;;; control.lisp --- the browser-facing control assembly
;;;;
;;;; Port of `packages/subagent/subagent/src/control.ts'.
;;;;
;;;; Three pieces: the payload checks a control method applies before it is
;;;; admitted, the catalog view sampled against the live Agent registry, and the
;;;; two refusal funnels that turn an arbitrary thrown value into the stable
;;;; failure code the Remote surface answers with.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `RemoteError' is CONTROL-REFUSAL-ERROR
;;;;     The original throws `RemoteError(code, message, details, { cause })',
;;;;     which the RPC layer serializes.  This port has no RPC layer, so the value
;;;;     is the CONTROL-REFUSAL-ERROR condition carrying the same four members.
;;;;   The payload's keys are the wire's own strings
;;;;     `validateControlRequest' is reached from the Remote boundary with a
;;;;     decoded JSON object, so the members are read by their wire names
;;;;     (`"parentSessionId"' and friends) rather than by keywords, the way
;;;;     EIKONAL.HARNESS.INTERACTION.COMMANDS reads a command descriptor.
;;;;   The closed-union members are checked against either spelling
;;;;     A payload decoded from JSON spells a union tag as its wire string, while
;;;;     an in-process caller may spell it as the keyword the port uses; the
;;;;     checks accept both.
;;;;   The Zod issues become small issue plists
;;;;     The original carries `parsed.error.issues'; the port reports one
;;;;     `(:key … :message …)' plist per failing member, which is what a caller
;;;;     can route on without the Zod issue vocabulary.
;;;;   The AttachmentError arm is live
;;;;     `EIKONAL.HARNESS.ATTACHMENT.ATTACHMENT' is ported, so its own condition class is
;;;;     read here by class rather than by name.
;;;;   The failure code keywords are the port's
;;;;     A `subagent-error' code is a keyword here, where the original used an
;;;;     upper-case snake string.  The code in a refusal's details is therefore
;;;;     the keyword, spelled on the wire the way every other closed tag in this
;;;;     port is.

(in-package #:eikonal.harness.subagent.subagent)

;;; ---------------------------------------------------------------------------
;;; Reading a decoded payload
;;; ---------------------------------------------------------------------------

(defun %control-token (value name)
  "Whether VALUE names the closed union token NAME, however it is spelled.

A payload decoded from JSON spells a tag as its wire string; an in-process
caller spells it as the keyword this port uses."
  (cond ((stringp value) (string-equal value name))
        ((symbolp value) (string-equal (symbol-name value) name))
        (t nil)))

(defun %control-field (payload key)
  "The decoded PAYLOAD's member KEY, which is the wire's own string name."
  (json-object-field payload key))

(defun validate-control-request (method payload)
  "Apply the subagent payload checks that are stricter than branded-string codecs.

METHOD names the control method and PAYLOAD the decoded control fields.  Signals
CONTROL-REQUEST-ERROR carrying METHOD and one issue per failing member."
  (unless (json-object-p payload)
    (error 'control-request-error
           :method method
           :issues (list (list :key "payload" :message "must be an object"))))
  (let ((issues '()))
    (labels ((require-id (key)
               (let ((value (%control-field payload key)))
                 (unless (and (stringp value) (plusp (length value)))
                   (push (list :key key :message "must be a nonempty string") issues))))
             (require-token (key name)
               (unless (%control-token (%control-field payload key) name)
                 (push (list :key key :message (format nil "must be ~s" name)) issues))))
      (case method
        (:subagent.list
         (require-id "parentSessionId"))
        (:subagent.prompt
         (require-id "parentSessionId")
         (require-id "childSessionId")
         (require-token "mode" "continuable")
         (unless (or (%control-token (%control-field payload "delivery") "queue")
                     (%control-token (%control-field payload "delivery") "steer"))
           (push (list :key "delivery" :message "must be \"queue\" or \"steer\"") issues)))
        (:subagent.interrupt
         (require-id "parentSessionId")
         (require-id "childSessionId")
         (require-token "mode" "continuable"))
        (t
         (push (list :key "method" :message "unknown control method") issues))))
    (when issues
      (error 'control-request-error :method method :issues (nreverse issues))))
  (values))

;;; ---------------------------------------------------------------------------
;;; The catalog view
;;; ---------------------------------------------------------------------------

(defun catalog-view (ctx parent-session-id entries)
  "Project a durable listing onto the catalog view ENTRIES, sampled live.

Each child row's store-derived activity is replaced with the live Agent driver's
status, and whether the exact parent Agent is live is reported.  Without an
Agent registry no driver runs at all, so every row is inactive and the parent is
unavailable.

The registry is read through the root context, never CTX's own scope: the
original asks `ctx.get('agents')', which answers absent rather than refusing, and
an absent registry is exactly the case this view must report."
  (let* ((agents (cordis:context-get (cordis:context-root ctx)
                                     +agents-service-name+ :strict nil))
         (live (lambda (id) (and agents (agent-registry-get agents id)))))
    (list :entries (map 'vector
                        (lambda (entry)
                          (if (eq (getf entry :kind) :child)
                              (let ((agent (funcall live (getf entry :id))))
                                (list* :activity
                                       (if (and agent (eq (agent-status agent) :running))
                                           :running
                                           :inactive)
                                       (remove-from-plist entry :activity)))
                              entry))
                        entries)
          :parent-available (if (funcall live parent-session-id) t nil))))

;;; ---------------------------------------------------------------------------
;;; The refusal funnels
;;; ---------------------------------------------------------------------------

(defun %cancellation-p (error signal)
  "Whether ERROR names the caller's cancellation of SIGNAL."
  (or (and signal (abort-signal-aborted-p signal))
      (and (typep error 'subagent-error) (eq (subagent-error-code error) :cancelled))))

(defun reject-catalog-read (error signal)
  "Refuse one catalog read, preserving cancellation and a missing registry.

Signals CONTROL-REFUSAL-ERROR always."
  (cond
    ((%cancellation-p error signal)
     (error 'control-refusal-error
            :code "gateway/cancelled"
            :message "subagent catalog read was cancelled"
            :details +empty-object+
            :cause error))
    ((typep error 'projections-unavailable-error)
     (error 'control-refusal-error
            :code "subagent/projections-unavailable"
            :message (concatenate
                      'string
                      "subagent catalog is unavailable: this deployment does not "
                      "mount the sessionProjections registry "
                      "(load @deepseek-ai/dsh-session-projection)")
            :details +empty-object+
            :cause error))
    (t
     (error 'control-refusal-error
            :code "gateway/internal"
            :message "subagent catalog read failed"
            :details +empty-object+
            :cause error))))

(defun reject-prompt (error child-session-id signal)
  "Refuse one continuation prompt without exposing provider detail.

Admission failures the caller can act on keep their own code; everything else is
internal.  Signals CONTROL-REFUSAL-ERROR always."
  (cond
    ((%cancellation-p error signal)
     (error 'control-refusal-error
            :code "gateway/cancelled"
            :message "subagent prompt was cancelled"
            :details +empty-object+
            :cause error))
    ((is-attachment-error error)
     (error 'control-refusal-error
            :code "subagent/attachment-invalid"
            :message (attachment-error-message error)
            :details (list :reason (attachment-error-code error))
            :cause error))
    ;; A code outside the admission vocabulary is not the caller's move to make,
    ;; so an unrecognized SUBAGENT-ERROR falls through to the internal refusal.
    ((typep error 'subagent-error)
     (let ((code (subagent-error-code error)))
       (cond
         ((eq code :model-does-not-support-images)
          (error 'control-refusal-error
                 :code "subagent/attachment-invalid"
                 :message (subagent-error-message error)
                 :details (list :reason code)
                 :cause error))
         ((eq code :not-resumable)
          (error 'control-refusal-error
                 :code "subagent/not-resumable"
                 :message "subagent cannot be resumed"
                 :details (list :child-session-id child-session-id)
                 :cause error))
         ((eq code :unauthorized)
          (error 'control-refusal-error
                 :code "subagent/unauthorized"
                 :message "subagent does not belong to this parent"
                 :details (list :child-session-id child-session-id)
                 :cause error))
         ((member code '(:draining :activation-closing :activation-limit-reached
                         :continuation-unavailable :persistence-unavailable))
          (error 'control-refusal-error
                 :code "subagent/delivery-unavailable"
                 :message "subagent follow-up is temporarily unavailable"
                 :details (list :child-session-id child-session-id)
                 :cause error))
         (t nil)))))
  (error 'control-refusal-error
         :code "gateway/internal"
         :message "subagent prompt failed"
         :details +empty-object+
         :cause error))
