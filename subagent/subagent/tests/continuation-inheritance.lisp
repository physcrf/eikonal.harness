;;;; continuation-inheritance.lisp --- the continuable delegation policy seed
;;;;
;;;; Port of `packages/subagent/subagent/tests/continuation-inheritance.spec.ts'.
;;;; A fresh continuable start seeds the parent's Auto identity, explicit sandbox
;;;; override, and the pinned `approval/policy: never` onto the child's own log,
;;;; and a cold resume replays that persisted snapshot instead of re-capturing
;;;; the parent.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A policy value is read back in the durable wire spelling
;;;;     The log is JSON, so a keyword value is stored as its downcased name
;;;;     except where a registered unit's schema restores the keyword (the
;;;;     `sandbox/mode' mode is one).  MATCHES-POLICY-EVENTS normalizes both the
;;;;     stored value and the expectation, so a case states the string the
;;;;     original states whichever way the round trip spelled it.
;;;;   The provider's creation contribution is where the original awaits
;;;;     `const starting = startContinuable(…); …; await starting' opens a window
;;;;     between the synchronous policy capture and the awaited child creation.
;;;;     Every step of this port is synchronous, so no caller can interleave
;;;;     there; the exact interleaving point is the provider's `prepareContinuable'
;;;;     call, which runs after the capture and before any child exists.  The race
;;;;     case therefore switches the parent from inside that function.
;;;;   `agent/created` is the creation window the original reads after `await`
;;;;     `const started = await startContinuable(…)` returns only after the whole
;;;;     synchronous turn, so a caller cannot read the child's effective policy
;;;;     between creation and acceptance.  `agent/created` is dispatched inside
;;;;     publication, after the setup that appends the descriptor and the delegated
;;;;     policy, so a listener is that window.
;;;;   `foldedSandboxMode' folds a session rebuilt from the stored log
;;;;     `ctx.sessionProjections.stateOf(Session.create(id, events), …)' mints a
;;;;     detached session holding the log; here that is SESSION-CREATE with the
;;;;     stored events as its seed.
;;;;   `permissionPresets.current' is the stub roster
;;;;     `ctx.provide('permissionPresets', { current })' is
;;;;     PROVIDE-PERMISSION-PRESETS, whose stub records every read so a case can
;;;;     still assert the parent was read exactly once.
;;;;   A workspace root is the temporary directory
;;;;     The original passes its per-case `mkdtempSync' root to the sandbox
;;;;     policy; the port passes the process temporary directory, which is the
;;;;     same shape (an absolute, enterable directory).

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun workspace-sandbox-options ()
  "The sandbox-policy configuration the original's `setup' passes."
  (list :mode :workspace-write
        :workspace-root (string-right-trim "/"
                                           (namestring (uiop:temporary-directory)))))

(defun wire-plist (plist)
  "PLIST with each keyword value spelled as its downcased name.

See the file header: the durable log is JSON, so a keyword value round-trips as a
string except where a registered unit's schema restores the keyword."
  (loop for (key value) on plist by #'cddr
        collect key
        collect (if (keywordp value)
                    (string-downcase (symbol-name value))
                    value)))

(defun matches-policy-events (events expectations)
  "Whether EVENTS match EXPECTATIONS, a list of `(TYPE . DATA)` pairs in order.

The stored data is normalized first, so an expectation states the original's
string spelling."
  (and (= (length events) (length expectations))
       (loop for event in events
             for (type . data) in expectations
             always (and (eq type (event-type event))
                         (plist-matches-p (wire-plist (event-data event)) data)))))

(defun folded-session (id events)
  "A detached session carrying ID's stored EVENTS, the original's `Session.create'."
  (session-create id :seed (coerce events 'list)))

(defun folded-sandbox-mode (ctx id events)
  "The `sandboxMode' projection ID's stored EVENTS fold to."
  (session-projection-registry-state-of
   (context-get ctx +session-projections-service-name+)
   (folded-session id events)
   "sandboxMode"))

(defun folded-approval-policy (ctx id events)
  "The approval policy ID's stored EVENTS fold to, or NIL.

The answer is normalized to the original's string spelling; see the file header."
  (let ((policy (approval-service-override-of (context-get ctx +approval-service-name+)
                                              (folded-session id events))))
    (if (keywordp policy) (string-downcase (symbol-name policy)) policy)))

(defun parent-turn (parent text)
  "Run one ordinary parent turn carrying TEXT."
  (agent-followup parent
                  (create-user-message (vector (list :type :text :text text))
                                       (list :kind :user))))

(defun sandbox-events (events)
  "The `sandbox/mode' events in EVENTS, in order."
  (remove-if-not (lambda (event) (eq :sandbox/mode (event-type event))) events))

(defun approval-events (events)
  "The `approval/policy' events in EVENTS, in order."
  (remove-if-not (lambda (event) (eq :approval/policy (event-type event))) events))

(defun preset-events (events)
  "The `permission/preset' events in EVENTS, in order."
  (remove-if-not (lambda (event) (eq :permission/preset (event-type event))) events))

(defun message-texts (events)
  "The text of every text block in the message EVENTS carry."
  (loop for event in events
        append (block-texts (message-content (event-data event)))))

(defun runtime-context-text (events)
  "The joined text of the runtime-context producer's messages in EVENTS."
  (format nil "~{~a~^~%~}"
          (loop for event in events
                when (and (eq :user/message (event-type event))
                          (eq :runtime-context
                              (getf (message-source (event-data event)) :kind)))
                  append (message-texts (list event)))))

(defun parent-sandbox-override (ctx session)
  "SESSION's live sandbox override according to CTX's policy service."
  (sandbox-policy-override-of (context-get ctx +sandbox-policy-service-name+) session))

(defun parent-approval-override (ctx session)
  "SESSION's live approval override according to CTX's approval service."
  (approval-service-override-of (context-get ctx +approval-service-name+) session))

(defun watch-created-children (ctx parent box)
  "Record every non-PARENT agent CTX announces in the one-element list BOX.

Answers NIL: `agent/created' is dispatched with bail semantics, so a listener that
returned the agent would stop every listener registered after it."
  (context-on ctx 'agent/created
              (lambda (payload)
                (let ((agent (getf payload :agent)))
                  (unless (eq agent parent)
                    (setf (car box) agent)))
                nil)))

;;; ---------------------------------------------------------------------------
;;; The delegated identity
;;; ---------------------------------------------------------------------------

(test persists-the-delegated-permission-identity-across-cold-resume
  "A delegated Auto/Full identity survives a cold resume without re-reading the parent."
  (dolist (preset '(:auto :danger-full-access))
    (let* ((stack (continuable-stack
                   :script (list (text-response "child done")
                                 (text-response "resumed child done"))
                   :sandbox-options (workspace-sandbox-options)
                   :approval-p t))
           (ctx (stack-ctx stack))
           (parent (stack-parent stack))
           (parent-session (agent-session parent))
           (other (if (eq preset :auto) :danger-full-access :auto)))
      (session-append parent-session :permission/preset (list :preset preset))
      (set-sandbox-mode parent-session :danger-full-access)
      (provide-permission-presets
       ctx (lambda (session) (if (eq session parent-session) preset :custom)))
      (let* ((started (start-continuable ctx parent))
             (child-id (getf started :child-id)))
        (is (eq t (settled-p ctx child-id)))
        (let* ((loaded (load-stored-session ctx child-id))
               (events (coerce (getf loaded :events) 'list)))
          (is (eq t (matches-policy-events
                     (policy-events events)
                     (list (cons :sandbox/mode (list :mode "danger-full-access"
                                                     :source "delegation"))
                           (cons :approval/policy (list :policy "never"
                                                        :source "delegation"))
                           (cons :permission/preset (list :preset (string-downcase preset)))))))
          (is (= 1 (length (permission-preset-reads ctx))))
          (session-append parent-session :permission/preset (list :preset other))
          (setf (stub-permission-presets-current
                 (context-get ctx eikonal.harness.subagent.subagent::+permission-presets-service-name+))
                (lambda (session)
                  (declare (ignore session))
                  (error "cold resume must not read parent permission")))
          (queue-host-prompt ctx parent child-id "continue please")
          (is (eq t (settled-p ctx child-id)))
          (let* ((resumed (load-stored-session ctx child-id))
                 (presets (preset-events (coerce (getf resumed :events) 'list))))
            (is (eq t (matches-policy-events
                       presets
                       (list (cons :permission/preset
                                   (list :preset (string-downcase preset)))))))
            (is (= 1 (length (permission-preset-reads ctx))))))))))

(test captures-the-delegated-preset-before-child-creation-and-overrides-the-fork-prefix
  "A fresh delegated preset lands after the fork prefix, so it wins the stale seed."
  (dolist (case '((:auto . :danger-full-access)
                  (:danger-full-access . :auto)))
    (destructuring-bind (seed-preset . preset) case
      (let* ((stack (continuable-stack
                     :script (list (text-response "parent turn")
                                   (text-response "forked child"))
                     :sandbox-options (workspace-sandbox-options)
                     :approval-p t))
             (ctx (stack-ctx stack))
             (parent (stack-parent stack))
             (parent-session (agent-session parent)))
        ;; The stale seed lands inside the completed turn the fork prefix replays.
        (session-append parent-session :permission/preset (list :preset seed-preset))
        (set-sandbox-mode parent-session :danger-full-access)
        (parent-turn parent "parent work")
        (is (eq t (agent-when-idle parent)))
        (session-append parent-session :permission/preset (list :preset preset))
        (provide-permission-presets
         ctx (lambda (session) (if (eq session parent-session) preset :custom)))
        (let* ((started (start-continuable ctx parent :provider "fork"))
               (child-id (getf started :child-id))
               (loaded (load-stored-session ctx child-id))
               (presets (preset-events (coerce (getf loaded :events) 'list))))
          (is (eq t (settled-p ctx child-id)))
          (is (eq t (matches-policy-events
                     presets
                     (list (cons :permission/preset
                                 (list :preset (string-downcase seed-preset)))
                           (cons :permission/preset
                                 (list :preset (string-downcase preset))))))))))))

;;; ---------------------------------------------------------------------------
;;; The sandbox override and the approval pin
;;; ---------------------------------------------------------------------------

(test seeds-the-parent-sandbox-override-and-pins-approval-to-never
  "The child's effective policy is the seeded snapshot and the pinned approval."
  (let* ((stack (continuable-stack :script (list (text-response "child done"))
                                   :sandbox-options (workspace-sandbox-options)
                                   :approval-p t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-session (agent-session parent))
         (child-box (list nil)))
    (watch-created-children ctx parent child-box)
    (set-sandbox-mode parent-session :danger-full-access)
    ;; No parent approval override: the child pin must not depend on one.
    (is (null (parent-approval-override ctx parent-session)))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (child (car child-box)))
      (is (typep child 'agent))
      (is (eq :danger-full-access
              (parent-sandbox-override ctx (agent-session child))))
      (is (eq :never
              (parent-approval-override ctx (agent-session child))))
      (is (eq t (settled-p ctx child-id)))
      (let* ((loaded (load-stored-session ctx child-id))
             (events (coerce (getf loaded :events) 'list)))
        (is (eq t (matches-policy-events
                   (policy-events events)
                   (list (cons :sandbox/mode (list :mode "danger-full-access"
                                                   :source "delegation"))
                         (cons :approval/policy (list :policy "never"
                                                      :source "delegation"))))))
        ;; Durable: a reload folds the same effective policy.
        (is (eq :danger-full-access (folded-sandbox-mode ctx child-id events)))
        (is (equal "never" (folded-approval-policy ctx child-id events)))
        (is (null (parent-approval-override ctx parent-session)))
        (is (search "You are a delegated subagent" (runtime-context-text events)))))))

(test captures-policy-at-delegation-before-asynchronous-child-creation
  "A parent switch after the synchronous capture belongs to the parent's future."
  (let* ((stack (continuable-stack
                 :script (list (text-response "child done"))
                 :sandbox-options (workspace-sandbox-options)
                 :approval-p t
                 :providers
                 (list (cons "spawn"
                             (lambda (request)
                               ;; The exact interleaving point: after the capture,
                               ;; before any child exists.
                               (set-sandbox-mode (agent-session (getf request :parent))
                                                 :danger-full-access)
                               nil)))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-session (agent-session parent)))
    (set-sandbox-mode parent-session :read-only)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (loaded (load-stored-session ctx child-id))
           (events (coerce (getf loaded :events) 'list)))
      (is (eq :danger-full-access (parent-sandbox-override ctx parent-session)))
      (is (eq :read-only (folded-sandbox-mode ctx child-id events))))))

(test leaves-an-unswitched-sandbox-on-the-deployment-default-while-pinning-approval
  "An unswitched parent seeds no sandbox event but still pins approval."
  (let* ((stack (continuable-stack :script (list (text-response "child done"))
                                   :sandbox-options (workspace-sandbox-options)
                                   :approval-p t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id))
           (loaded (load-stored-session ctx child-id))
           (events (coerce (getf loaded :events) 'list)))
      (is (eq t (matches-policy-events
                 (policy-events events)
                 (list (cons :approval/policy (list :policy "never"
                                                    :source "delegation"))))))
      (is (null (folded-sandbox-mode ctx child-id events))))))

(test pins-approval-after-the-fork-prefix-of-an-unswitched-fork-child
  "A fork child inherits a prefix, then gets the approval pin after it."
  (let* ((stack (continuable-stack
                 :script (list (text-response "parent turn")
                               (text-response "forked child"))
                 :sandbox-options (workspace-sandbox-options)
                 :approval-p t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (parent-turn parent "parent work")
    (is (eq t (agent-when-idle parent)))
    (let* ((started (start-continuable ctx parent :provider "fork"))
           (child-id (getf started :child-id))
           (loaded (load-stored-session ctx child-id))
           (events (coerce (getf loaded :events) 'list)))
      (is (plusp (getf loaded :inherited-event-count)))
      (is (eq t (matches-policy-events
                 (policy-events events)
                 (list (cons :approval/policy (list :policy "never"
                                                    :source "delegation"))))))
      (is (null (folded-sandbox-mode ctx child-id events))))))

(test lets-a-later-child-side-switch-win-over-the-delegation-snapshot
  "The child's own runtime switch beats the seeded snapshot.

The switch must land while the child is live, which is exactly the window the
child's own model call opens; a scripted function entry runs there."
  (let* ((child-box (list nil))
         (stack (continuable-stack
                 :script (list (lambda (options)
                                 (declare (ignore options))
                                 (set-sandbox-mode (agent-session (car child-box))
                                                   :read-only)
                                 (text-response "child done")))
                 :sandbox-options (workspace-sandbox-options)
                 :approval-p t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-session (agent-session parent)))
    (watch-created-children ctx parent child-box)
    (set-sandbox-mode parent-session :danger-full-access)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq :read-only
              (parent-sandbox-override ctx (agent-session (car child-box)))))
      (is (eq t (settled-p ctx child-id)))
      (let* ((loaded (load-stored-session ctx child-id))
             (events (coerce (getf loaded :events) 'list)))
        (is (eq :read-only (folded-sandbox-mode ctx child-id events)))))))

;;; ---------------------------------------------------------------------------
;;; Cold resume replays the persisted snapshot
;;; ---------------------------------------------------------------------------

(test cold-resumes-on-the-persisted-snapshot-without-re-capturing-the-parent
  "A widened parent does not widen a resumed child; the pin is seeded once."
  (let* ((stack (continuable-stack
                 :script (list (text-response "first")
                               (text-response "after resume"))
                 :sandbox-options (workspace-sandbox-options)
                 :approval-p t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-session (agent-session parent)))
    (set-sandbox-mode parent-session :read-only)
    (let* ((started (start-continuable ctx parent))
           (child-id (getf started :child-id)))
      (is (eq t (settled-p ctx child-id)))
      ;; The parent widens AFTER the child was created; the resumed child keeps
      ;; the delegation-time snapshot from its own log.
      (set-sandbox-mode parent-session :danger-full-access)
      (queue-host-prompt ctx parent child-id "continue please")
      (is (eq t (settled-p ctx child-id)))
      (let* ((loaded (load-stored-session ctx child-id))
             (events (coerce (getf loaded :events) 'list)))
        (is (eq t (matches-policy-events
                   (sandbox-events events)
                   (list (cons :sandbox/mode (list :mode "read-only"
                                                   :source "delegation"))))))
        (is (eq :read-only (folded-sandbox-mode ctx child-id events)))
        (is (eq t (matches-policy-events
                   (approval-events events)
                   (list (cons :approval/policy (list :policy "never"
                                                      :source "delegation"))))))))))

(test places-inherited-events-after-a-fork-prefix-so-fresh-policy-wins-stale-seed-state
  "The stale seeded mode is inside the prefix; the fresh delegation wins."
  (let* ((stack (continuable-stack
                 :script (list (text-response "parent turn")
                               (text-response "forked child"))
                 :sandbox-options (workspace-sandbox-options)
                 :approval-p t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-session (agent-session parent)))
    ;; The stale mode lands inside the completed turn the fork seed replays.
    (set-sandbox-mode parent-session :workspace-write)
    (parent-turn parent "parent work")
    (is (eq t (agent-when-idle parent)))
    (set-sandbox-mode parent-session :read-only)
    (let* ((started (start-continuable ctx parent :provider "fork"))
           (child-id (getf started :child-id))
           (loaded (load-stored-session ctx child-id))
           (events (coerce (getf loaded :events) 'list)))
      (is (plusp (getf loaded :inherited-event-count)))
      (is (eq t (matches-policy-events
                 (sandbox-events events)
                 (list (cons :sandbox/mode (list :mode "workspace-write"))
                       (cons :sandbox/mode (list :mode "read-only"
                                                 :source "delegation"))))))
      (is (eq :read-only (folded-sandbox-mode ctx child-id events))))))

(test the-roster-seam-reads-the-ported-service-under-its-own-name
  ;; A context resolves a service name by identity, so a symbol this package
  ;; spelled itself never reached the ported roster's registration: the optional
  ;; lookup answered NIL forever and a child never inherited its parent's preset.
  ;; The native class and the legacy class both keep a method while the row is
  ;; not swapped.
  (is (eq eikonal.harness.subagent.subagent::+permission-presets-service-name+
          eikonal.harness.native.permission-presets:+permission-presets-service-name+))
  (dolist (class-name
           (list 'eikonal.harness.native.permission-presets:permission-preset-service
                 'eikonal.harness.interaction.permission-presets:permission-preset-service))
    (is (not (null (find-method #'eikonal.harness.subagent.subagent::permission-presets-current
                                nil
                                (list (find-class class-name) (find-class 't))))))))
