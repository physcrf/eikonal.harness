;;;; index.lisp --- workspace instruction loader for AGENTS.md-compatible files
;;;;
;;;; Port of @deepseek-ai/dsh-agent-instructions (src/index.ts).
;;;;
;;;; Baseline instructions enter durable context before the first request;
;;;; successful fs tool touches project nested, changed, and removed instructions
;;;; into the inbox.  The service takes the optional filesystem as a constructor
;;;; argument, so a providerless product mounts it as a no-op.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Every listener is synchronous
;;;;     The projection lifecycle, `compose', and `composeAndSync' answer values
;;;;     rather than promises; the per-agent projection tail (`projectionTails')
;;;;     and `waitForProjections' therefore have nothing to await and are gone.
;;;;     A file-result projection that lands outside an open step still runs in
;;;;     the `tools/result' handler, and one that lands inside a step still waits
;;;;     for `step/end' — the two commit boundaries the original names.
;;;;   Weak maps are weak hash tables
;;;;     `instructionVersions', `baselinePreparations', and `stepTouches' are
;;;;     `:weakness :key' tables keyed by the session; `executionTouches' is keyed
;;;;     by the execution token.  A collected key's state is worth nothing, which
;;;;     is what the WeakMaps were for.
;;;;   The abort controller is the port's signal
;;;;     `projectionLifecycle' is a `eikonal.harness.util.timeout' abort signal; disposal aborts
;;;;     it with the original's reason string, and a failure logs only while it is
;;;;     not aborted.
;;;;   The optional filesystem arrives as a constructor argument
;;;;     `ctx.get('fs')' is a reflection-store read that answers NIL when nothing
;;;;     provides the service; here the composition supplies the instance (or NIL
;;;;     when it mounts none) to AGENT-INSTRUCTIONS-SERVICE, so no body looks a
;;;;     service up.
;;;;   The plugin tail is a native service
;;;;     `defplugin-class' with an `:inject' list and a `CONFIG' validator becomes
;;;;     AGENT-INSTRUCTIONS-SERVICE: the agent registry, the optional filesystem,
;;;;     the listener capability, the warning sink, and the row's configuration
;;;;     are constructor arguments.  ACTIVATE resolves the configuration, opens
;;;;     the projection lifecycle, and registers the three listeners, keeping
;;;;     every disposer; DEACTIVATE withdraws them in reverse and then aborts the
;;;;     lifecycle.  The projection registry the original injected but never read
;;;;     is gone with the plugin class.
;;;;   A change and a message are plists
;;;;     `baseline.changes' is a scope-keyed map with its insertion order beside
;;;;     it (see state.lisp); a message is the plist EIKONAL.HARNESS.LLM.LLM builds.

(in-package #:eikonal.harness.native.agent-instructions)

(alexandria:define-constant +injects+ (list +agents-service-name+)
  :test #'equalp
  :documentation "The services the row's `:inject' states.

The agent registry is the one required host service; the filesystem is optional,
so the row does not wait on it and the hosted rule reads it with a fallback.")

;;; ---------------------------------------------------------------------------
;;; Reading a message and an execution
;;; ---------------------------------------------------------------------------

(defun %is-agent-instructions-message (message)
  "Whether MESSAGE carries an agent-instructions source."
  (eq (message-source-kind (message-source message)) :agent-instructions))

(defun %same-context-payload (left right)
  "Whether two messages hold the same content and source."
  (and (deep-equal-json (message-content left) (message-content right))
       (deep-equal-json (message-source left) (message-source right))))

(defun %baseline-source-p (source)
  "Whether SOURCE marks a complete visible baseline."
  (and (eq (message-source-kind source) :agent-instructions)
       (eq (getf source :baseline) t)))

(defun visible-baseline-source (agent authority-messages)
  "The visible baseline source, from the newest authority message or the surface."
  (dolist (message (reverse authority-messages))
    (let ((source (message-source message)))
      (when (%baseline-source-p source)
        (return-from visible-baseline-source source))))
  (let ((nodes (surface-manager-nodes (session-surface (agent-session agent)))))
    (loop for index from (1- (length nodes)) downto 0
          do (let ((event (session-at (agent-session agent) (aref nodes index) :decode t)))
               (when (and event (eq (event-type event) :user/message))
                 (let ((source (message-source (event-message event))))
                   (when (%baseline-source-p source)
                     (return-from visible-baseline-source source)))))))
  nil)

(alexandria:define-constant +file-touch-tool-names+ '("read" "write" "edit")
  :test #'equalp
  :documentation "The tool names a file touch is projected from.")

(defun %file-path-from-execution (exec)
  "The trimmed absolute file path EXEC names, or NIL."
  (let ((execution (execution-from-plist exec)))
  (when (member (execution-name execution) +file-touch-tool-names+ :test #'equal)
    (let ((arguments (execution-arguments execution)))
      (when (%is-record arguments)
        (multiple-value-bind (value present) (json-object-field arguments "file_path")
          (when (and present (stringp value))
            (let ((trimmed (string-trim +trim-whitespace+ value)))
              (when (plusp (length trimmed)) trimmed)))))))))

;;; ---------------------------------------------------------------------------
;;; Composing one desired context
;;; ---------------------------------------------------------------------------

(defun %with-baseline-source (text changes identity baseline-p)
  "A constructed baseline message over TEXT and CHANGES."
  (create-user-message
   (vector (list :type :text :text text))
   (append (list :kind :agent-instructions :form :instructions)
           (when baseline-p (list :baseline t))
           (when baseline-p (list :baseline-identity identity))
           (list :changes (coerce (mapcar #'instruction-change-plist changes)
                                  'vector)))))

(defun compose (file-system resolved instruction-versions baseline-preparations
                agent signal claimed pending &optional touched-paths)
  "Compose the desired workspace context for AGENT, or NIL when nothing is wanted.

FILE-SYSTEM is the optional filesystem instance the composition supplied, or NIL
when the deployment mounts none (a providerless product is a no-op).  RESOLVED is
the normalized configuration, and the two tables are the session-isolated caches.
CLAIMED is the authoritative batch, PENDING the workspace-only inbox projection,
and TOUCHED-PATHS the directories a file touch crossed."
  (let ((max-bytes (getf resolved :max-bytes)))
    (when (or (not (plusp max-bytes))
              (and (floatp max-bytes)
                   (or (sb-ext:float-nan-p max-bytes) (sb-ext:float-infinity-p max-bytes))))
      (return-from compose nil)))
  (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
    (return-from compose nil))
  ;; A binding-free block: the optional-filesystem check and the one big
  ;; composition below share this scope, as they did under the removed CTX slot.
  (let ()
    (when (null file-system)
      (return-from compose nil))
    (when (and (null touched-paths) (plusp (length pending)))
      (return-from compose (first pending)))
    (let* ((session (agent-session agent))
           (content '())
           (changes '())
           (desired-baseline nil)
           (authority-messages (coerce claimed 'list))
           (cwd (normalize-path (or (session-header-cwd (session-header session))
                                    (namestring (uiop:getcwd)))))
           (project-root (find-project-root cwd (getf resolved :project-root-markers)
                                            file-system signal))
           (identity (workspace-baseline-identity resolved cwd project-root))
           (visible-baseline (visible-baseline-source agent authority-messages))
           (baseline-present (not (null visible-baseline)))
           (keep-visible-baseline
             (and visible-baseline
                  (equal (getf visible-baseline :baseline-identity) identity)))
           (prepared (gethash session baseline-preparations))
           (excluded-baseline-scopes
             (when (and keep-visible-baseline prepared
                        (equal (getf prepared :identity) identity))
               (getf prepared :excluded-scopes)))
           (next-preparation nil))
      (when (or (not baseline-present)
                (not keep-visible-baseline)
                (null excluded-baseline-scopes))
        (let* ((replace-previous-baseline (and baseline-present (not keep-visible-baseline)))
               (instructions (load-baseline-instruction-set
                              (append (list :cwd cwd
                                            :dsh-home (getf resolved :dsh-home)
                                            :project-root-markers (getf resolved :project-root-markers)
                                            :max-bytes (getf resolved :max-bytes)
                                            :max-source-bytes (getf resolved :max-source-bytes)
                                            :instruction-file-candidates
                                            (getf resolved :instruction-file-candidates)
                                            :local-instruction-file-candidates
                                            (getf resolved :local-instruction-file-candidates)
                                            :project-root project-root)
                                      (when replace-previous-baseline
                                        (list :replace-previous-baseline t))
                                      (when signal (list :signal signal)))
                              file-system))
               (included (and instructions
                              (instruction-baseline-set-included instructions)))
               (observed (and instructions
                              (instruction-baseline-set-observed instructions)))
               (rendered (and instructions
                              (instruction-baseline-set-rendered instructions)))
               (baseline (baseline-instruction-state
                          included))
               (observed-baseline (baseline-instruction-state
                                   observed))
               (excluded-scopes (make-hash-table :test #'equal)))
          (dolist (scope (instruction-baseline-state-changes-order observed-baseline))
            (setf (gethash scope excluded-scopes) t))
          (dolist (scope (instruction-baseline-state-changes-order baseline))
            (remhash scope excluded-scopes))
          (setf excluded-baseline-scopes excluded-scopes
                next-preparation (list :identity identity :excluded-scopes excluded-scopes))
          (let ((version-states (gethash session instruction-versions)))
            (when (and (null version-states)
                       (plusp (hash-table-count
                               (instruction-baseline-state-versions baseline))))
              (setf version-states (make-hash-table :test #'equal)
                    (gethash session instruction-versions) version-states))
            (when version-states
              (dolist (scope (instruction-baseline-state-versions-order baseline))
                (setf (gethash scope version-states)
                      (gethash scope
                               (instruction-baseline-state-versions baseline))))))
          (when (and (not keep-visible-baseline)
                     instructions
                     (plusp (length (getf rendered :text))))
            (let* ((baseline-content (message-content
                                      (agent-instructions-message
                                       (getf rendered :text))))
                   (replacement-scopes (make-hash-table :test #'equal))
                   (replacement-removals '()))
              (dolist (scope (instruction-baseline-state-changes-order baseline))
                (setf (gethash scope replacement-scopes) t))
              (when replace-previous-baseline
                (dolist (change (%workspace-instruction-changes visible-baseline))
                  (unless (or (eq (instruction-change-action change) :remove)
                              (gethash (instruction-change-scope change)
                                       replacement-scopes))
                    (push (make-instruction-change
                           :action :remove
                           :scope (instruction-change-scope change)
                           :path (instruction-change-path change))
                          replacement-removals))))
              (setf replacement-removals (nreverse replacement-removals))
              (let ((baseline-changes (append replacement-removals
                                              (loop for scope in
                                                    (instruction-baseline-state-changes-order
                                                     baseline)
                                                    collect (gethash scope
                                                                     (instruction-baseline-state-changes
                                                                      baseline))))))
                (loop for block across baseline-content do (push block content))
                (setf changes (append changes baseline-changes))
                (setf authority-messages
                      (append authority-messages
                              (list (%with-baseline-source
                                     (getf rendered :text)
                                     baseline-changes identity t))))
                (setf desired-baseline t))))))
      (let* ((update (reconcile-instruction-context
                      agent resolved instruction-versions file-system
                      (append (list :authority-messages authority-messages
                                    :scope-messages pending
                                    :include-baseline-scopes (and keep-visible-baseline t)
                                    :touched-paths touched-paths
                                    :project-root project-root)
                              (when keep-visible-baseline
                                (list :excluded-baseline-scopes excluded-baseline-scopes))
                              (when signal (list :signal signal))))))
        (when update
          (let ((context (getf update :context)))
            (loop for block across (message-content context) do (push block content))
            (let ((source (message-source context)))
              (when (eq (getf source :kind) :agent-instructions)
                (setf changes (append changes
                                      (mapcar #'%as-instruction-change
                                              (coerce (getf source :changes) 'list))))))
            (apply-instruction-version-updates session (getf update :version-updates)
                                               instruction-versions))))
      (when next-preparation
        (setf (gethash session baseline-preparations) next-preparation))
      (when (null content)
        (return-from compose nil))
      (create-user-message
       (coerce (nreverse content) 'vector)
       (append (list :kind :agent-instructions :form :instructions)
               (when desired-baseline (list :baseline t))
               (when desired-baseline (list :baseline-identity identity))
               (list :changes (coerce (mapcar #'instruction-change-plist changes)
                                      'vector)))))))

;;; ---------------------------------------------------------------------------
;;; Synchronizing the inbox
;;; ---------------------------------------------------------------------------

(defun %pending-instructions (agent)
  "The agent-instructions messages currently pending on AGENT's next step.

A list, because the inbox reader answers a vector and every consumer here treats
the pending projection as a list."
  (coerce (remove-if-not #'%is-agent-instructions-message
                         (inbox-next-step (agent-inbox agent)))
          'list))

(defun %sync-inbox (agent claimed desired)
  "Make AGENT's next-step workspace context exactly DESIRED."
  (let ((inbox (agent-inbox agent))
        (session (agent-session agent))
        (pending (%pending-instructions agent)))
    (let ((already-supplied
            (and desired
                 (or (some (lambda (message) (%same-context-payload message desired))
                           (coerce claimed 'list))
                     (some (lambda (seq)
                             (let ((event (session-at session seq :decode t)))
                               (and event
                                    (eq (event-type event) :user/message)
                                    (%same-context-payload (event-data event) desired))))
                           (coerce (surface-manager-nodes (session-surface session)) 'list))))))
      (if (or (null desired) already-supplied)
          (dolist (message pending) (inbox-remove inbox (message-id message)))
          (let ((reusable (find-if (lambda (message) (%same-context-payload message desired))
                                   pending)))
            (if reusable
                (dolist (message pending)
                  (unless (eq message reusable) (inbox-remove inbox (message-id message))))
                (progn
                  (let ((replaced (first pending)))
                    (if (null replaced)
                        (inbox-prepend inbox :next-step desired)
                        (inbox-replace inbox (message-id replaced) desired)))
                  (dolist (message (rest pending)) (inbox-remove inbox (message-id message))))))))))

(defun %compose-and-sync (file-system resolved instruction-versions baseline-preparations
                          agent signal claimed &optional touched-paths)
  "Compose for AGENT and install the result on its inbox."
  (let ((desired (compose file-system resolved instruction-versions baseline-preparations
                          agent signal claimed (%pending-instructions agent) touched-paths)))
    (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
      (return-from %compose-and-sync nil))
    (%sync-inbox agent claimed desired)))

;;; ---------------------------------------------------------------------------
;;; The projection lifecycle
;;; ---------------------------------------------------------------------------

(defun step-is-open (agents session)
  "Whether SESSION has an open step inside its current turn.

AGENTS is the agent registry, which owns turn state (0.2.1-rc.3)."
  (let ((boundary (agent-registry-turn-boundary-of agents session)))
    (unless boundary
      (error 'turn-boundary-projection-missing-error))
    (let ((boundary-kind (getf (getf boundary :last-step-boundary) :kind))
          (boundary-seq (getf (getf boundary :last-step-boundary) :seq))
          (open-seq (getf boundary :open-turn-start-seq)))
      (and (not (null open-seq))
           (eq boundary-kind :start)
           (> boundary-seq open-seq)))))

(defun %queue-projection (file-system resolved instruction-versions baseline-preparations
                          lifecycle warn agent touched-path)
  "Project one file touch and install the result, logging a failure through WARN."
  (handler-case
      (%compose-and-sync file-system resolved instruction-versions baseline-preparations
                         agent lifecycle '() (list touched-path))
    (error (condition)
      (unless (eikonal.harness.util.timeout:abort-signal-aborted-p lifecycle)
        (funcall (or warn #'%ignore-warning)
                 "workspace instruction refresh failed: ~a" condition)))))

(defun %project-touch (file-system resolved instruction-versions baseline-preparations
                       lifecycle warn agents step-touches touch)
  "Queue or defer one file-touch projection."
  (let ((session (agent-session (getf touch :agent))))
    (if (not (step-is-open agents session))
        (%queue-projection file-system resolved instruction-versions baseline-preparations
                           lifecycle warn (getf touch :agent) (getf touch :path))
        (setf (gethash session step-touches)
              (append (gethash session step-touches) (list touch))))))

;;; ---------------------------------------------------------------------------
;;; The listeners
;;; ---------------------------------------------------------------------------
;;; Each listener is a plain function of the service instance, so the closures
;;; ACTIVATE registers read the slots the composition filled instead of resolving
;;; a service from a context.  The projection lifecycle is the service's own abort
;;; signal, exactly as the plugin's context effect owned one.

(defun %ignore-warning (&rest arguments)
  "A warning sink that discards its arguments.

A direct construction need not carry a logger: losing a refresh failure's wording
changes no behaviour, because the failed projection already left the inbox alone."
  (declare (ignore arguments))
  nil)

(defun %session-event-listener (service session event)
  "Flush the touches a closed step deferred, projecting each one."
  (when (eq (event-type event) :step/end)
    (let ((pending (gethash session (agent-instructions-service-step-touches service))))
      (when pending
        (remhash session (agent-instructions-service-step-touches service))
        (dolist (touch pending)
          (%queue-projection (agent-instructions-service-filesystem service)
                             (agent-instructions-service-resolved service)
                             (agent-instructions-service-instruction-versions service)
                             (agent-instructions-service-baseline-preparations service)
                             (agent-instructions-service-projection-lifecycle service)
                             (agent-instructions-service-warn service)
                             (getf touch :agent) (getf touch :path)))))))

(defun %pre-step-listener (service payload next)
  "Reconcile the pending workspace context with the step PAYLOAD claims."
  (let* ((agent (getf payload :agent))
         (messages (getf payload :messages))
         (step (getf payload :step))
         (signal (getf payload :signal))
         (decision (funcall next))
         (pending (%pending-instructions agent))
         (desired (compose (agent-instructions-service-filesystem service)
                           (agent-instructions-service-resolved service)
                           (agent-instructions-service-instruction-versions service)
                           (agent-instructions-service-baseline-preparations service)
                           agent signal (coerce messages 'list) pending)))
    ;; A cancelled reconciliation leaves the pending context exactly as it was:
    ;; the original rejects the pre-step, and this port returns the decision
    ;; untouched.
    (if (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
        decision
        ;; An empty first entry owns a no-step turn; keep context pending instead
        ;; of turning it into a standalone request.
        (if (or (eq (getf decision :kind) :reject)
                (and (eql step 1)
                     (zerop (length (getf decision :messages)))))
            (progn (%sync-inbox agent messages desired) decision)
            (progn
              (dolist (message pending)
                (inbox-remove (agent-inbox agent) (message-id message)))
              (if (or (null desired)
                      (some (lambda (message)
                              (%same-context-payload message desired))
                            (coerce (getf decision :messages) 'list)))
                  decision
                  (let* ((decision-messages
                           (coerce (getf decision :messages) 'list))
                         (last-claimed-index
                           ;; 与上游的 findLastIndex 对齐：找不到时是 -1，随后
                           ;; (1+ -1) 就是 0（插到最前）。CL 的 POSITION-IF 在
                           ;; 找不到时给 NIL，直接 1+ 会报 NIL is not of type
                           ;; NUMBER —— 回合中途 AGENTS.md 变更、下一步没有新
                           ;; claimed 消息时就会走到这里。
                           (or (position-if (lambda (message)
                                              (find message messages :test #'eq))
                                            decision-messages :from-end t)
                               -1))
                         (entered (append
                                   (subseq decision-messages 0 (1+ last-claimed-index))
                                   (list desired)
                                   (subseq decision-messages (1+ last-claimed-index)))))
                    (list* :kind (getf decision :kind)
                           :messages (coerce entered 'vector)
                           (loop for (key value) on decision by #'cddr
                                 unless (member key '(:kind :messages))
                                   append (list key value))))))))))

(defun %tools-result-listener (service exec result)
  "Project the files EXEC touched, or defer them to the enclosing step's end.

The execution's parent chain is folded first, so a nested file result projects
once on the outermost committed result, exactly as the original does."
  (let* ((execution (execution-from-plist exec))
         (token (execution-token execution))
         (execution-touches (agent-instructions-service-execution-touches service))
         (touches (or (gethash token execution-touches) (list))))
    (remhash token execution-touches)
    (when (and (not (getf result :is-error))
               (execution-agent execution)
               (not (eikonal.harness.util.timeout:abort-signal-aborted-p
                     (execution-signal execution))))
      (let ((own-path (%file-path-from-execution execution)))
        (when own-path
          (push (list :agent (execution-agent execution) :path own-path) touches))))
    (if (execution-parent execution)
        (when touches
          (let ((parent-touches
                  (gethash (execution-parent execution) execution-touches)))
            (if parent-touches
                (setf (gethash (execution-parent execution) execution-touches)
                      (append parent-touches touches))
                (setf (gethash (execution-parent execution) execution-touches)
                      touches))))
        (dolist (touch touches)
          (%project-touch (agent-instructions-service-filesystem service)
                          (agent-instructions-service-resolved service)
                          (agent-instructions-service-instruction-versions service)
                          (agent-instructions-service-baseline-preparations service)
                          (agent-instructions-service-projection-lifecycle service)
                          (agent-instructions-service-warn service)
                          (agent-instructions-service-agents service)
                          (agent-instructions-service-step-touches service)
                          touch)))))

(defun register-agent-instructions-listeners (service)
  "Register the three listeners through SERVICE's ON capability; answer disposers.

A registration that fails part way rolls its own listeners back, so a failed
ACTIVATE leaves none behind — the context never calls DEACTIVATE for a service
whose ACTIVATE signalled."
  (let ((on (agent-instructions-service-on service))
        (disposers '())
        (success nil))
    (unwind-protect
         (progn
           (push (funcall on 'session/event
                          (lambda (session event)
                            (%session-event-listener service session event)))
                 disposers)
           (push (funcall on 'agent/pre-step
                          (lambda (payload next)
                            (%pre-step-listener service payload next)))
                 disposers)
           (push (funcall on 'tools/result
                          (lambda (exec result)
                            (%tools-result-listener service exec result)))
                 disposers)
           (setf success t)
           (nreverse disposers))
      (unless success
        (dolist (dispose disposers) (funcall dispose))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service agent-instructions-service
    (:requires +injects+
     :mixins disposable-service-mixin
     :documentation
     "The workspace instruction loader: discovery, rendering, and inbox injection.

AGENTS is the agent registry that owns turn state, which is how the loader tells
whether a tool result landed inside an open step.  FILESYSTEM is the optional
filesystem instance the composition supplies, or NIL for a providerless product;
ON is the host listener capability `(NAME HANDLER)' and WARN the optional warning
sink `(FORMAT-CONTROL &REST ARGUMENTS)'.  CONFIGURATION is the row's own config.

ACTIVATE resolves the configuration (a missing required MAX-BYTES refuses before
any registration), creates the session-isolated caches and the projection
lifecycle, then registers the `session/event', `agent/pre-step', and `tools/result'
listeners and keeps every disposer.  DEACTIVATE withdraws them in reverse, aborts
the lifecycle, and drops the execution-touch table, which is what the original's
one context effect did on disposal.  The projection registry the original
injected but never read is not a constructor argument.")
  ((agents :initarg :agents :reader agent-instructions-service-agents)
   (filesystem :initarg :filesystem :initform nil
               :reader agent-instructions-service-filesystem)
   (on :initarg :on :reader agent-instructions-service-on)
   (warn :initarg :warn :initform nil
         :reader agent-instructions-service-warn)
   (configuration :initarg :configuration :initform nil
                  :reader agent-instructions-service-configuration)
   (resolved :initform nil :accessor agent-instructions-service-resolved)
   (instruction-versions :initform nil
                         :accessor agent-instructions-service-instruction-versions)
   (baseline-preparations :initform nil
                          :accessor agent-instructions-service-baseline-preparations)
   (step-touches :initform nil :accessor agent-instructions-service-step-touches)
   (execution-touches :initform nil
                      :accessor agent-instructions-service-execution-touches)
   (projection-lifecycle :initform nil
                         :accessor agent-instructions-service-projection-lifecycle)))

(defmethod activate ((service agent-instructions-service))
  "Resolve the configuration, then start the loader's three listeners.

The configuration is resolved before the caches exist, so a deployment the schema
refuses registers nothing at all."
  (setf (agent-instructions-service-resolved service)
        (resolve-service-config (agent-instructions-service-configuration service))
        (agent-instructions-service-instruction-versions service)
        (instruction-version-cache)
        (agent-instructions-service-baseline-preparations service)
        (make-hash-table :test 'eq :weakness :key)
        (agent-instructions-service-step-touches service)
        (make-hash-table :test 'eq :weakness :key)
        (agent-instructions-service-execution-touches service)
        (make-hash-table :test 'eq)
        (agent-instructions-service-projection-lifecycle service)
        (eikonal.harness.util.timeout:make-abort-signal))
  (service-add-disposers service
                         (register-agent-instructions-listeners service))
  service)

(defmethod deactivate ((service agent-instructions-service))
  "Withdraw the listeners in reverse, then abort the projection lifecycle.

Safe after a partial ACTIVATE: the listener list only holds what landed, and a
missing lifecycle is a no-op."
  (call-next-method)
  (let ((lifecycle (agent-instructions-service-projection-lifecycle service)))
    (when lifecycle
      (eikonal.harness.util.timeout:abort-signal-abort lifecycle
                                                       "agent-instructions disposed")))
  (let ((touches (agent-instructions-service-execution-touches service)))
    (when touches (clrhash touches)))
  (values))
