;;;; index.lisp --- the user-questions capability seam
;;;;
;;;; Port of @deepseek-ai/dsh-user-questions (src/index.ts).
;;;;
;;;; The service (`ctx.userQuestions', registered here as the `user-questions'
;;;; symbol) validates one human-interaction request and dispatches it through
;;;; the Agent-scoped answerer waterfall.  The model-facing tool lives in
;;;; `@deepseek-ai/dsh-tool-ask-user', ported as `eikonal.harness.interaction.tool-ask-user';
;;;; UI packages compose answerers on the waterfall.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `types.ts' has no runtime content
;;;;
;;;;     It declares the option, item, intent, answer, and request-event
;;;;     shapes.  A Common Lisp package has no type-only module, so the shapes
;;;;     live in the docstring of USER-QUESTION-SERVICE-ASK instead:
;;;;     a request is `(:questions <vector> [:agent <agent>] [:signal
;;;;     <abort-signal>])', each question is a keyword-keyed plist
;;;;     `(:id :question [:detail] [:header] [:options] [:multi-select]
;;;;     [:intent])' whose options are a vector of `(:label [:description])',
;;;;     and an answer is `(:answers <vector>)' whose entries are
;;;;     `(:id :selected [:custom])'.
;;;;
;;;;   The context key is a symbol
;;;;
;;;;     Upstream registers under the string `"userQuestions"'.  See
;;;;     EIKONAL.HARNESS.CORE.AGENT's +AGENTS-SERVICE-NAME+ for why this port uses one
;;;;     exported symbol instead, so a consumer imports the name rather than
;;;;     each spelling the same string.
;;;;
;;;;   `AskUserQuestionRequest extends AskUserQuestionRequestEvent {}' is an alias
;;;;     A brand-style statement of the two names for one shape.  A Common Lisp
;;;;     package has no type aliases, so the one shape is stated once in the ask
;;;;     docstring and both names are documented as naming it.
;;;;
;;;;   `ask' is synchronous
;;;;     The original is `async' and awaits the answerer phase, racing it against
;;;;     the request signal so an abort that lands while an answerer is pending
;;;;     wins and the late answer is discarded.  There is no event loop here: the
;;;;     answerer phase completes inside the call, so an abort can only be
;;;;     observed before the dispatch or during it, and the `handler-case' after
;;;;     the dispatch is what decides the race.  An abort after the call returns
;;;;     is, by construction, too late to matter — which is what the original's
;;;;     settled-promise no-op does.
;;;;
;;;;   The waterfall's `next' has no arguments upstream
;;;;     A Common Lisp listener has no `this', and CORDIS:CONTEXT-WATERFALL hands
;;;;     its listener the request arguments plus the continuation, so the request
;;;;     is not re-spread here: for an agent the dispatch goes through
;;;;     `(SCOPE-TARGET ctx agent agent)'.  The innermost continuation is the
;;;;     no-answerer refusal either way.
;;;;
;;;;   An absent optional member is NIL, and a keyword kind
;;;;     The original spreads `agent' and `signal' in only when present; here an
;;;;     absent member is simply NIL and GETF reads it as such, so nothing drops a
;;;;     `false'.  The intent `kind' is `:PLAN-REVIEW' here, rendered back to the
;;;;     `plan-review' text only when a refusal names it.
;;;;
;;;;   `restoreUserQuestionError' has no transported object to restore
;;;;     The original detects an error-like object that crossed a boundary and
;;;;     re-wraps it into a fresh `UserQuestionError' so the class identity
;;;;     survives serialization.  There is no such serialization boundary in this
;;;;     port: a condition object is the value a provider refuses with, so a
;;;;     `user-question-error' is re-signalled unchanged and anything else is
;;;;     left for the abort check.  The spec cases that pinned the restore
;;;;     (`restores a transported …' and the `preserves %s from the provider'
;;;;     table) are rewritten as pass-through cases; see the test file header.
;;;;
;;;;   `JSON.stringify' is a quote-wrapper
;;;;     The BAD_INTENT sentence interpolates `JSON.stringify(intent.approve)'.
;;;;     For the plain label strings this seam accepts that is the value in double
;;;;     quotes, which %JSON-STRING writes; no structured value is ever a label.
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' with `:provide' becomes USER-QUESTION-SERVICE.
;;;;     The registration context and the live agent registry are constructor
;;;;     arguments, so no body resolves a service through `cordis:context-get'.
;;;;     The service owns no registration of its own — answerers are registered
;;;;     by consumers on `user-questions/request' — so ACTIVATE stores the empty
;;;;     disposer list that DEACTIVATE runs in reverse, the same contract every
;;;;     native service keeps for the effects it does own.
;;;;
;;;;   The legacy protocol keeps working on this class
;;;;     The legacy package's `user-question-service-waits' accessor and the
;;;;     framework's `service-ctx' are specialized on this class at the end of
;;;;     this file, so a consumer that still imports the legacy ask functions can
;;;;     call them with the object the tree provides under
;;;;     +USER-QUESTIONS-SERVICE-NAME+ and see no difference.  Native consumers
;;;;     call the functions defined here; both spellings see the same state.  The
;;;;     bridge goes away with the legacy package.

(in-package #:eikonal.harness.native.user-questions)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------
;;; +USER-QUESTIONS-SERVICE-NAME+ is imported from the legacy package: the row's
;;; `:provide' alist maps this service onto that exact symbol, so both sides
;;; must name one symbol.  The native package re-exports it.

;;; ---------------------------------------------------------------------------
;;; The refusal constructors
;;; ---------------------------------------------------------------------------

(defun aborted-question (&optional cause)
  "The ASK_ABORTED failure for a request whose signal was or became aborted.

CAUSE, when supplied, is the answerer's own refusal the abort raced — the
original's `abortedQuestion(cause)'."
  (make-condition 'user-question-error
                  :code "ASK_ABORTED"
                  :message "ask_user_question was aborted before the user answered"
                  :cause cause))

(defun no-answerer-question ()
  "The NO_PROVIDER failure the waterfall's innermost continuation raises."
  (make-condition 'user-question-error
                  :code "NO_PROVIDER"
                  :message "no user-questions answerer accepted the request"))

;;; ---------------------------------------------------------------------------
;;; Validation
;;; ---------------------------------------------------------------------------

(defun %no-questions-p (questions)
  "Whether QUESTIONS carries no question at all."
  (or (null questions) (zerop (length questions))))

(defun %kind-name (kind)
  "KIND rendered the way the original interpolates `intent.kind'."
  (string-downcase (symbol-name kind)))

(defun %json-string (value)
  "VALUE as `JSON.stringify' writes a plain string: the text in double quotes."
  (format nil "\"~a\"" value))

(defun %validate-intents (questions)
  "Refuse a presentation intent the types cannot check.

A plan-review intent asserts two things the types leave open: that the named
approve label is one of the question's own options, and that the question carries
the detail (the plan) it reviews.  A UI honouring the intent answers with that
label and shows that detail, so either gap would put a choice the asker never
offered, or an approval of something invisible, in front of the user.  Caught at
the asker, where the mistake is, rather than in each UI.

The checks run even without an agent, exactly as the original's loop sits outside
its agent guard."
  (loop for question across questions
        for intent = (getf question :intent)
        when intent
          do (let ((options (or (getf question :options) #())))
               (unless (some (lambda (option)
                               (equal (getf option :label) (getf intent :approve)))
                             options)
                 (error (make-condition
                         'user-question-error
                         :code "BAD_INTENT"
                         :message (format nil
                                          "question ~a declares intent ~a whose approve label ~a names none of its options"
                                          (getf question :id)
                                          (%kind-name (getf intent :kind))
                                          (%json-string (getf intent :approve))))))
               (when (null (getf question :detail))
                 (error (make-condition
                         'user-question-error
                         :code "BAD_INTENT"
                         :message (format nil
                                          "question ~a declares intent ~a without the detail it reviews"
                                          (getf question :id)
                                          (%kind-name (getf intent :kind)))))))))

(defun %live-registry (service)
  "The live agent registry SERVICE was constructed with, or NIL.

The original's `this.ctx.get('agents')', which answers `undefined' when nothing
provides the service.  The native service takes the instance as a constructor
argument, so an agentless deployment passes NIL and no body has to look a
service up; the row resolves it with the compat bridge's HOST-SERVICE."
  (user-question-service-agents service))

(defun %assert-live-caller (service agent)
  "Refuse a supplied AGENT that is not the exact live runtime root.

Runtime ownership, not durable session lineage, decides the boundary: an owned
child has no human answerer and would block forever, while a lineage-bearing
session resumed as a new runtime root may ask normally."
  (let ((registry (%live-registry service)))
    (when (or (null registry)
              (not (eq agent (agent-registry-get registry (agent-id agent)))))
      (error (make-condition
              'user-question-error
              :code "CALLER_NOT_LIVE"
              :message "human interaction requires the exact live calling agent when an agent is supplied")))
    (unless (member agent (agent-registry-roots registry) :test #'eq)
      (error (make-condition
              'user-question-error
              :code "DELEGATED_CALLER"
              :message (concatenate
                        'string
                        "human interaction is unavailable while the calling agent is owned by another live agent; "
                        "include the unresolved question or decision in the child agent's final result"))))))

;;; ---------------------------------------------------------------------------
;;; The scoped waterfall
;;; ---------------------------------------------------------------------------

(defun %dispatch-answerers (service request)
  "Dispatch REQUEST's answerer waterfall, failing closed with NO_PROVIDER.

With an agent the dispatch is routed through the agent's own carrier so a
listener tagged with that agent hears only it; without one it is dispatched from
the service's context.  The innermost continuation is the no-answerer refusal."
  (let ((agent (getf request :agent)))
    (flet ((no-answerer (req next)
             (declare (ignore req next))
             (error (no-answerer-question))))
      (if agent
          (cordis:context-waterfall
           (scope-target (user-question-service-context service) agent agent)
           'user-questions/request request #'no-answerer)
          (cordis:context-waterfall
           (user-question-service-context service)
           'user-questions/request request #'no-answerer)))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service user-question-service
    (:documentation
     "The user-questions service, registered as the `user-questions' service.

Validation plus the scoped answerer waterfall.  It composes no answerer itself:
the UI packages do, on `user-questions/request', and a request with none fails
closed.

CONTEXT is the registration context the answerer waterfall is dispatched from;
AGENTS is the live agent registry a supplied caller is validated against, or NIL
in a deployment that composes none.  Both are constructor arguments the row
resolves, so no body reads a service from a context key.")
  ((waits :initform (make-hash-table :test #'eq)
          :accessor user-question-service-waits)
   (context :initarg :context :reader user-question-service-context)
   (agents :initarg :agents :initform nil
           :reader user-question-service-agents)
   (disposers :initform '()
              :accessor user-question-service-disposers)))

(defmethod activate ((service user-question-service))
  "Start the service.

The seam owns no registration of its own: answerers are registered by consumers
on `user-questions/request', and each registration's disposer belongs to the
registering context.  The slot is therefore set to the empty list here, which is
the same contract every native service keeps for the effects it does own."
  (setf (user-question-service-disposers service) '())
  service)

(defmethod deactivate ((service user-question-service))
  "Run every disposer this service owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, so this is a
no-op for the effects consumers own."
  (dolist (dispose (reverse (user-question-service-disposers service)))
    (funcall dispose))
  (setf (user-question-service-disposers service) '())
  (values))

(defun user-question-service-ask (service request)
  "Ask the scoped answerer waterfall for one human answer and answer it.

REQUEST is a plist `(:QUESTIONS <vector> [:AGENT <agent>] [:SIGNAL
<abort-signal>])'.  Each question is a keyword-keyed plist `(:id <string>
:question <string> [:detail <string>] [:header <string>] [:options <vector>]
[:multi-select <generalized-boolean>] [:intent <plist>])', where each option is
`(:label <string> [:description <string>])' and an intent is `(:kind :plan-review
:approve <string> [:call-id <string>])'.  The answer is `(:answers <vector>)',
each entry `(:id <string> :selected <vector> [:custom <string>])'.

When a caller supplies an agent, human interaction is valid only for the exact
live runtime root; an agent that is not the registry's exact live instance is a
CALLER_NOT_LIVE refusal, and one owned by another live agent is DELEGATED_CALLER.

Signals a USER-QUESTION-ERROR: code ASK_ABORTED when the supplied signal is
already or becomes aborted, EMPTY_QUESTIONS for an empty batch, NO_PROVIDER when
no answerer claimed the request, and BAD_INTENT when a presentation intent names
an approve label outside its own options or a plan-review carries no detail.
Anything else a provider refused with is re-signalled unchanged."
  (let ((signal (getf request :signal)))
    ;; An abort that was already set never reaches an answerer.
    (when (and signal (abort-signal-aborted-p signal))
      (error (aborted-question)))
    (let ((questions (getf request :questions)))
      (when (%no-questions-p questions)
        (error (make-condition
                'user-question-error
                :code "EMPTY_QUESTIONS"
                :message "ask_user_question requires at least one question")))
      (let ((agent (getf request :agent)))
        (when agent (%assert-live-caller service agent))
        (%validate-intents questions)
        ;; A `user-question-error' the waterfall raised is authoritative and
        ;; passes through; any other refusal becomes ASK_ABORTED only when the
        ;; signal aborted during it, otherwise it is re-signalled as it was.
        (handler-case (%dispatch-answerers service request)
          (user-question-error (condition) (error condition))
          (error (condition)
            (if (and signal (abort-signal-aborted-p signal))
                (error (aborted-question condition))
                (error condition))))))))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge
;;; ---------------------------------------------------------------------------
;;; The legacy package's `user-question-service-waits' accessor is generic, and
;;; its `user-question-service-ask'/`ask-timed' functions read the registration
;;; context through CORDIS:SERVICE-CTX.  Specializing both on this class makes
;;; the legacy operations work on the object the tree provides under the shared
;;; service name, so consumers keep working unchanged while the row is swapped.
;;; Native consumers call the functions above instead; both spellings see the
;;; same state.  The bridge goes away with the legacy package.
;;;
;;; The legacy spelling's `%LIVE-REGISTRY' still reads the agent registry with
;;; CORDIS:REFLECT-GET from the bridged context, which is the tree read the
;;; source plugin made at call time; the native spelling reads the instance the
;;; constructor was given.  In a deployed tree both resolve the same object.

(defmethod eikonal.harness.interaction.user-questions:user-question-service-waits
    ((service user-question-service))
  (user-question-service-waits service))

(defmethod (setf eikonal.harness.interaction.user-questions:user-question-service-waits)
    (value (service user-question-service))
  (setf (user-question-service-waits service) value))

(defmethod cordis:service-ctx ((service user-question-service))
  "The registration context, so the legacy ask path dispatches through it.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot."
  (user-question-service-context service))
