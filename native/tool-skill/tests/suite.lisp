;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the original:
;;;;
;;;;   The step boundary is dispatched through the agent's own dispatcher
;;;;     The original's fake agent is an object literal whose `session' is a
;;;;     stub, and it calls the plugin's two listeners by invoking the composed
;;;;     waterfall itself.  Here a real `agent' over a real detached session is
;;;;     driven through AGENT-DISPATCH-WATERFALL, which is the same composition
;;;;     the loop performs — the pattern EIKONAL.HARNESS.PLAN.PLAN-MODE's suite set.
;;;;   A provider is a class, and its catalog is replaced in place
;;;;     The original's `MemoryProvider' is a class too; the port's is the same
;;;;     shape, with `replace' spelled as a plain function over the slot.
;;;;   The module is mounted as a native service
;;;;     The original loads the Cordis plugin `tool-skill'.  Here MOUNT-TOOL-SKILL
;;;;     constructs TOOL-SKILL-SERVICE from the instances the mount resolves with
;;;;     the compat bridge's HOST-SERVICE and provides nothing back to the tree:
;;;;     the tool registers itself into the tool registry and the two listeners
;;;;     into the context, so a scoped mount behaves like the plugin's.

(in-package #:eikonal.harness.native.tool-skill/tests)

(def-suite tool-skill-suite
  :description "The model-facing skill loader, its durable session catalog, and the `/name' invocation gesture.")

(in-suite tool-skill-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (cordis:context-plugin ctx plugin config)
                   (cordis:context-plugin ctx plugin))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

(defun mount-skill-registry (ctx &optional config)
  "Mount the native skill registry over CTX, as the tree's row does.

The registry's record vocabulary and provider protocol are shared with the legacy
package, so the loader under test reads the same catalog a consumer resolves
under +SKILLS-SERVICE-NAME+."
  (values
   (eikonal.harness.test-support.skill-testkit:mount-native-skill
    ctx :configuration config)))

(defun skill-services (ctx)
  "The service instances the native skill loader is constructed from.

CTX is the context the registrations land in: the root for a deployment mount, or
the preset's standing scope for a scoped one.  The agent registry, the tool
registry, and the skill registry are read once here, which is what keeps every
tool body and listener free of a context lookup.

HOST-SERVICE asks CTX and falls back to its root, because a preset row activates
in a scope where a root-provided sibling is not visible without an inject
declaration — the same read the tree's hosted rule performs."
  (flet ((service (name)
           (eikonal.harness.native.compat:host-service ctx name)))
    (list :agents (service +agents-service-name+)
          :tools (service +tool-runtime-service-name+)
          :skills (service +skills-service-name+))))

(defun mount-tool-skill (ctx &optional config)
  "Mount the native skill loader over CTX's services, as the tree's row does.

The bridge constructs the service from the instances SKILL-SERVICES reads and
provides nothing to the surrounding tree: the tool registers itself into the tool
registry, and the two step listeners into the context.  Answers the plugin's
fiber, whose disposal stops the service and withdraws the registrations."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (make-tool-skill-service
                :context ctx
                :services (skill-services ctx)
                :configuration config))
         :provide nil)))

(defun mounted (&optional config)
  "Mount the deployment the tool runs inside, answering the root context.

The order is the spec's: the agent registry, the prompt registry, the tool
registry (which injects the prompt registry), the skill registry, and finally the
tool itself, which the native mount constructs from all three services it names."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-skill-registry ctx)
    ;; Re-signal a refused configuration the way PLUG does for a failed plugin
    ;; load, so a bad deployment surfaces where the caller mounted it.
    (let ((fiber (mount-tool-skill ctx config)))
      (when (eq :failed (cordis:fiber-state fiber))
        (cordis:fiber-await fiber)))
    ctx))

(defun registry-of (ctx)
  "The tool registry CTX provides, read by the name a consumer would use."
  (cordis:context-get ctx +tool-runtime-service-name+))

(defun skills-of (ctx)
  "The skill registry CTX provides, read by the name a consumer would use."
  (cordis:context-get ctx +skills-service-name+))

;;; ---------------------------------------------------------------------------
;;; Agents over real sessions
;;; ---------------------------------------------------------------------------

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defun test-session (&optional id)
  "A detached session named ID, or a minted one."
  (let ((id (or id (format nil "tool-skill-~d" (incf *session-counter*)))))
    (session-create id
                    :header (list :version +session-format-version+
                                  :id id :created-at 0 :is-seeded nil))))

(defun test-agent (&optional id)
  "A live agent over a fresh session of the same id."
  (let ((session (test-session id)))
    (make-instance 'agent :id (session-id session) :session session
                          :inbox nil :ctx nil)))

;;; ---------------------------------------------------------------------------
;;; The step boundary
;;; ---------------------------------------------------------------------------

(defun user-line (text)
  "One claimed user message carrying TEXT, as the testkit's stub does."
  (create-user-message (vector (list :type :text :text text))
                       (list :kind :user)))

(defun step-boundary (ctx agent &optional (messages (vector (user-line "boundary probe"))))
  "Dispatch the pre-step waterfall for AGENT, answering the composed decision.

The claimed batch is passed in so a case can put a gesture where the model would
have typed one, and the answer is the decision the loop would act on."
  (agent-dispatch-waterfall
   (agent-events ctx agent)
   'agent/pre-step
   (list :messages messages :turn 1 :step 1 :signal (make-abort-signal))
   (lambda () (list :kind :enter :messages messages))))

(defun inject-step (ctx agent &optional (messages (vector (user-line "boundary probe"))))
  "Dispatch the boundary and append the messages it added beyond the claim.

Answers the decision.  Appending is what the loop does with the extra messages,
so a case can observe how the next step's boundary reads what this one injected."
  (let* ((decision (step-boundary ctx agent messages))
         (composed (getf decision :messages))
         (stubs (length messages)))
    (loop for index from stubs below (length composed)
          do (session-append (agent-session agent) :user/message
                             (aref composed index) :surface-op :append))
    decision))

(defun added-messages (decision claimed)
  "The messages DECISION added beyond the CLAIMED batch, as a list."
  (let ((composed (getf decision :messages)))
    (loop for index from (length claimed) below (length composed)
          collect (aref composed index))))

(defun catalog-messages (agent)
  "Every `skill-catalog' message in AGENT's session log, in order."
  (loop for event across (session-events (agent-session agent) 0 nil :decode nil)
        when (and (eq (event-type event) :user/message)
                  (eq (message-source-kind (getf (event-data event) :source))
                      :skill-catalog))
          collect (event-data event)))

(defun catalog-text (message)
  "MESSAGE's one text block."
  (getf (aref (message-content message) 0) :text))

;;; ---------------------------------------------------------------------------
;;; Providers
;;; ---------------------------------------------------------------------------

(defclass memory-provider (skill-provider)
  ((candidates :initarg :candidates :accessor memory-provider-candidates)
   (get-calls :initform 0 :accessor memory-provider-get-calls)
   (incomplete :initarg :incomplete :initform nil :accessor memory-provider-incomplete-p))
  (:documentation
   "A provider over an in-memory candidate vector that counts its loads.

The original's class, with `replace' and the call count the same two things the
ported cases read."))

(defmethod skill-provider-list ((provider memory-provider) options)
  (declare (ignore options))
  ;; A provider may stop answering authoritatively without failing outright,
  ;; which is the arm the catalog refuses to publish from.
  (if (memory-provider-incomplete-p provider)
      (make-skill-provider-observation (memory-provider-candidates provider) nil)
      (memory-provider-candidates provider)))

(defmethod skill-provider-get ((provider memory-provider) candidate options)
  (declare (ignore options))
  (incf (memory-provider-get-calls provider))
  ;; The loaded body keeps the candidate's own metadata, as the original's
  ;; spread does: a policy the candidate declared must survive the load, or the
  ;; gesture and the tool would honour a policy the provider never stated.
  (let ((locator (skill-candidate-locator candidate)))
    (make-skill-definition
     :name (skill-summary-name candidate)
     :description (skill-summary-description candidate)
     :when-to-use (skill-summary-when-to-use candidate)
     :invocation (skill-summary-invocation candidate)
     :provider (skill-summary-provider candidate)
     :source (skill-summary-source candidate)
     :resource-base (skill-summary-resource-base candidate)
     :path (skill-summary-path candidate)
     :content (getf locator :content))))

(defun memory-provider-replace (provider candidates)
  "Replace PROVIDER's catalog, leaving its load count alone."
  (setf (memory-provider-candidates provider) candidates))

(defun memory-skill (name description &key (user-invocable t) (model-invocable t)
                                       (content (format nil "~a body." name))
                                       resource-base)
  "One candidate for the `memory' provider."
  (make-skill-candidate
   :name name
   :description description
   :invocation (make-skill-invocation-policy :model-invocable model-invocable
                                             :user-invocable user-invocable)
   :provider "memory"
   :source "memory"
   :rank 10
   :resource-base resource-base
   :locator (list :content content :resource-base resource-base)))

(defun register-provider (ctx provider)
  "Register PROVIDER on CTX's global layer.

Answers (VALUES DISPOSER INVALIDATE): the catalog cache is keyed by revision, so
a case that changes a provider's answer in place must invalidate before the next
read sees it — which is what the original's `control.invalidate()' is for."
  (let ((invalidate nil))
    (values
     (skill-registry-register-provider
      (skills-of ctx) ctx
      (lambda (control)
        (setf invalidate (skill-provider-control-invalidate control))
        provider))
     (lambda () (funcall invalidate)))))

;;; ---------------------------------------------------------------------------
;;; Calling a tool
;;; ---------------------------------------------------------------------------

(defvar *call-counter* 0
  "Makes every call id this run mints distinct.")

(defun call (ctx name args &key agent (signal nil))
  "Execute NAME through CTX's registry and answer the final result."
  (incf *call-counter*)
  (tool-runtime-execute
   (registry-of ctx)
   (append (list :call-id (format nil "call-~d" *call-counter*)
                 :name name
                 :arguments args
                 :signal (or signal (make-abort-signal)))
           (when agent (list :agent agent)))))

(defun result-text (result)
  "RESULT's text blocks joined, the model-facing content."
  (format nil "~{~a~}"
          (map 'list (lambda (block) (or (getf block :text) ""))
               (getf result :content))))

(defun field (object name)
  "NAME's value in the JSON object OBJECT."
  (json-object-field object name))

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signals-condition (thunk)
  "Call THUNK and answer the condition it signalled, or NIL when it returned."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (let ((condition (signals-condition thunk)))
    (and condition (search fragment (princ-to-string condition)) t)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests tool-skill-suite "Harness skill tool Common Lisp port")
