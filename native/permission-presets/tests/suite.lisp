;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `permission-presets/tests/permission-presets.spec.ts' and
;;;; `permission-presets/tests/projection.spec.ts' as one suite.  `invariant.spec.ts'
;;;; installs a durable-snapshot invariant through `dsh-invariants', which this
;;;; repository does not carry, so it is not ported (the same omission every
;;;; sibling package records).
;;;;
;;;; The source fixture mounted the Cordis plugin `permission-preset-service' and
;;;; read it back with `context-get'.  The native service is constructed from the
;;;; shell, approval, session-store, projection-registry, settings, and command
;;;; instances and mounted through EIKONAL.HARNESS.NATIVE.COMPAT's
;;;; NATIVE-CONTEXT-PLUGIN; its `:provide' mapping publishes it under the legacy
;;;; consumer-visible key.  A case that used to load the plugin now calls
;;;; MOUNT-NATIVE-PERMISSION-PRESETS; the rest of the assertions are the source
;;;; suite's, unchanged.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A shell stand-in is a real executor subclass
;;;;     The original provides a bare object with `sandboxMode' plus three methods
;;;;     that throw.  The capability fact is a generic function here, so the
;;;;     stand-in is a `SHELL-EXECUTOR' subclass answering SHELL-SANDBOX-MODE from
;;;;     its config — the reading EIKONAL.HARNESS.CORE.TOOLS' own suite takes for its PTC
;;;;     runtime.
;;;;
;;;;   The settings provider is the shared in-memory fixture
;;;;     `MemorySettings' becomes the native provider the settings testkit
;;;;     carries, mounted through the adapter under the consumer-visible key.
;;;;
;;;;   A promise is its value
;;;;     Every `await' is simply the value, so the cases are sequential calls.
;;;;     The two async `catalog-changed' rejection cases reduce to their
;;;;     synchronous halves: a Common Lisp listener returns or signals, so the
;;;;     `thenable' branch has no counterpart.
;;;;
;;;;   Two spies become structural assertions
;;;;     `vi.spyOn(ctx.sessionProjections, 'stateOf')' and `vi.spyOn(ctx.logger,
;;;;     'warn')' become, respectively, a case that is not ported (the projection
;;;;     key cannot be un-registered from outside) and an exporter that captures
;;;;     the rendered warnings.  The `agent.inject' spy becomes the recording
;;;;     agent EIKONAL.HARNESS.INTERACTION.USER-APPROVAL's suite already uses.
;;;;
;;;;   Three bridge cases are added
;;;;     The source has one provider.  The wave keeps both alive while the tree
;;;;     row is not swapped, so the suite asserts the shared key/vocabulary
;;;;     identity, a native consumer over the legacy provider, and the legacy
;;;;     protocol over the native instance.

(in-package #:eikonal.harness.native.permission-presets/tests)

(def-suite permission-presets-suite
  :description "Permission presets: the preset fold, the write path, the Auto integration, the new-session default, and the /permission command.")

(in-suite permission-presets-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defclass scripted-shell (shell-executor)
  ((mode :initarg :mode :initform nil :reader scripted-shell-mode))
  (:documentation
   "A shell executor whose sandbox mode is its configured `:mode'.

Nothing executes: the three execution generic functions are left to the base
class, which refuses them — the fixture exists for the CAPABILITY FACT alone.
The class is a native service through its SHELL-EXECUTOR parent, so the fixture
is constructed with :MODE and mounted through the compat adapter's testkit."))

(defmethod shell-sandbox-mode ((shell scripted-shell))
  "The mode the fixture was configured with, or NIL when it confines nothing."
  (scripted-shell-mode shell))

(defun mount-scripted-shell (ctx mode)
  "Mount a fresh shell stand-in over CTX, confined to MODE.

The adapter provides it under +SHELL-SERVICE-NAME+, the key the service resolves,
which is what the source got from the fixture's own `shell' registration."
  (eikonal.harness.test-support.shell-testkit:mount-native-shell
   ctx (make-instance 'scripted-shell :mode mode)))

(defclass recording-agent (agent)
  ((injected :initform '() :accessor recording-agent-injected))
  (:documentation
   "A live agent that records what was injected instead of queueing it."))

(defmethod agent-inject ((agent recording-agent) message)
  "Record MESSAGE on AGENT and answer it."
  (push message (recording-agent-injected agent))
  message)

(defun fresh-session (id)
  "A detached session with ID, which no store has announced.

A session id is a string here, so ID is passed straight to SESSION-CREATE."
  (session-create id))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (let ((fiber (if config (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defvar *services* (make-hash-table :test 'eq)
  "The native permission service mounted per context.

A deployment row publishes the instance through the adapter's `:provide' alist;
the fixture also remembers it here, so a case can still resolve the object after
the provider has been unloaded and the key is gone.")

(defvar *fibers* (make-hash-table :test 'eq)
  "The adapter plugin fiber that mounted each context's native service.")

(defun %optional-service (ctx name)
  "The service NAME mounted on CTX, or NIL when this composition mounts none.

HOST-SERVICE asks CTX and falls back to its root; a missing optional neighbour is
a value here rather than a failed mount."
  (handler-case (host-service ctx name)
    (error () nil)))

(defun mount-native-permission-presets (ctx &key config (settings t) (commands t))
  "Mount the native permission-presets service over CTX, answering (VALUES SERVICE FIBER).

CONFIG is the row's own configuration plist.  SHELL, APPROVAL, SESSIONS, and
PROJECTIONS default to the services CTX already provides; SETTINGS and COMMANDS
are optional constructor arguments, so a composition without them mounts the
service with no section and no command.  The adapter's `:provide' entry maps the
service's own keyword onto +PERMISSION-PRESETS-SERVICE-NAME+, the key a consumer
resolves, which is the mapping a deployment row states."
  (let* ((shell (host-service ctx +shell-service-name+))
         (approval (host-service ctx +approval-service-name+))
         (sessions (host-service ctx +sessions-service-name+))
         (projections (host-service ctx +session-projections-service-name+))
         (settings-service (and settings (%optional-service ctx 'settings)))
         (commands-service (and commands
                                (%optional-service ctx +commands-service-name+)))
         (service (make-permission-preset-service
                   :context ctx
                   :shell shell
                   :approval approval
                   :sessions sessions
                   :projections projections
                   :settings settings-service
                   :commands commands-service
                   :configuration config))
         (fiber
           (context-plugin
            ctx 'native-context-plugin
            (list :services (list service)
                  :provide (list (cons (service-name service)
                                       +permission-presets-service-name+))))))
    (setf (gethash ctx *services*) service
          (gethash ctx *fibers*) fiber)
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    (values service fiber)))

(defun mounted (&key config (shell-mode :workspace-write) (approval-policy :ask)
                      (projection t) (settings t) (commands t))
  "A context composing the services every case needs, answering it.

`:SHELL-MODE' NIL composes an executor that confines nothing (the misconfiguration
case); `:PROJECTION' NIL omits the projection registry, so the source's mandatory
injection leaves the plugin inactive and this fixture mounts no native service
either; `:SETTINGS' and `:COMMANDS' control the two optional constructor
arguments."
  (let ((ctx (make-context)))
    (load-plugin ctx 'eikonal.harness.core.session:session-store)
    (when projection
      (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx))
    (when commands
      (eikonal.harness.test-support.commands-testkit:mount-native-commands ctx))
    (mount-scripted-shell ctx shell-mode)
    (load-plugin ctx 'eikonal.harness.interaction.user-approval:approval-service
                 (if approval-policy (list :policy approval-policy) '()))
    (when settings
      (eikonal.harness.test-support.settings-testkit:mount-native-settings ctx))
    (when projection
      (mount-native-permission-presets ctx :config config
                                           :settings settings
                                           :commands commands))
    ctx))

(defun ctx-with-service (ctx &optional config)
  "Mount the permission service on the already-composed CTX, answering its fiber."
  (mount-native-permission-presets ctx :config config))

(defun service-of (ctx)
  "The permission service CTX provides, or NIL when it did not activate."
  (or (gethash ctx *services*)
      (handler-case (host-service ctx +permission-presets-service-name+)
        (error () nil))))

(defun service-fiber-of (ctx)
  "The adapter fiber that mounted CTX's native permission service."
  (gethash ctx *fibers*))

(defun store-of (ctx) (context-get ctx +sessions-service-name+))

(defun create-and-announce (ctx id &optional options)
  "Create ID in CTX's store, then announce the agent that carries it.

0.2.1-rc.3 pins the new-session permission defaults when the AGENT is created, so a
case that only created a session would never reach the pin.  The event is emitted
directly because these cases need no live registry entry."
  (let ((session (session-store-create (store-of ctx) ctx id options)))
    (cordis:context-emit ctx 'agent/created
                         (list :agent (make-instance 'recording-agent
                                                     :id id :session session
                                                     :inbox nil :ctx nil)
                               :source :startup))
    session))
(defun registry-of (ctx) (context-get ctx +session-projections-service-name+))

(defun mount-auto (ctx &optional (admit (lambda () nil)))
  "Mount a plugin that registers the Auto integration, answering its fiber."
  (context-inject-auto ctx admit))

(defun context-inject-auto (ctx admit)
  (cordis:context-inject
   ctx (list +permission-presets-service-name+)
   (lambda (inner config)
     (declare (ignore config))
     (permission-preset-service-register-auto (service-of inner) inner admit))))

;;; ---------------------------------------------------------------------------
;;; Reads
;;; ---------------------------------------------------------------------------

(defun events-of (session)
  "SESSION's events, oldest first, as a list."
  (coerce (session-events session 0 nil :decode nil) 'list))

(defun event-pairs (session &optional types)
  "SESSION's `(TYPE DATA)' pairs, optionally restricted to TYPES."
  (loop for event in (events-of session)
        when (or (null types) (member (event-type event) types))
          collect (list (event-type event) (event-data event))))

(defun event-pairs-from (session start &optional types)
  "SESSION's event pairs from index START on, optionally restricted to TYPES."
  (loop for event in (nthcdr start (events-of session))
        when (or (null types) (member (event-type event) types))
          collect (list (event-type event) (event-data event))))

(defun event-types (session &optional types)
  (loop for event in (events-of session)
        when (or (null types) (member (event-type event) types))
          collect (event-type event)))

(defun state-of (ctx session)
  "SESSION's folded permission state, or NIL when the key is not registered."
  (multiple-value-bind (state present)
      (session-projection-registry-state-of (registry-of ctx) session
                                            +permissions-projection-key+)
    (values state present)))

(defun preset-of (ctx session)
  "The folded preset member of SESSION's state, or NIL."
  (getf (state-of ctx session) :preset))

(defun snapshot-values (ctx session)
  "SESSION's served projection values."
  (getf (session-projection-registry-snapshot (registry-of ctx) session) :values))

(defun value-field (values key)
  "KEY's value in a served-values object, plus whether it was present."
  (if (eq values +empty-object+)
      (values nil nil)
      (loop for (k v) on values by #'cddr
            when (equal k key) return (values v t)
            finally (return (values nil nil)))))

(defun signalled (thunk)
  "Call THUNK, answering the condition it signalled, or NIL when it returned."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signal-message (thunk)
  "The rendered message of what THUNK signalled, or NIL when it returned."
  (let ((condition (signalled thunk)))
    (and condition (princ-to-string condition))))

(defun capture-warnings (ctx)
  "Register an exporter capturing rendered WARN lines; answer a reader closure."
  (let ((lines '())
        (levels (make-hash-table :test #'eq)))
    (setf (gethash :default levels) +log-debug+)
    (logger-service-add-exporter
     ctx
     (make-exporter :levels levels :export-fn (lambda (message)
                                 (when (= (message-level message) +log-warn+)
                                   (let ((args (message-args message)))
                                     (push (apply #'format nil (car args) (cdr args))
                                           lines))))))
    (lambda () (reverse lines))))

;;; ---------------------------------------------------------------------------
;;; The preset fold
;;; ---------------------------------------------------------------------------

(test folds-the-latest-preset-selection-and-steps-over-unrelated-events
  (let* ((ctx (mounted))
         (session (fresh-session "sess-fold")))
    (is (null (preset-of ctx session)))
    (session-append session :permission/preset (list :preset "danger-full-access"))
    (session-append session :permission/preset (list :preset "workspace-write"))
    (is (equal "workspace-write" (preset-of ctx session)))
    (session-append session :sandbox/mode (list :mode :read-only))
    (is (equal "workspace-write" (preset-of ctx session)))
    (let ((seeded (session-create "sess-fold-seeded" :seed (vector))))
      (is (getf (state-of ctx seeded) :seeded)))))

;;; ---------------------------------------------------------------------------
;;; Activation
;;; ---------------------------------------------------------------------------

(test does-not-activate-without-the-required-projection-registry
  (let ((ctx (mounted :projection nil)))
    (is (null (service-of ctx)))))

(test advertises-the-preset-table-in-declaration-order-and-resolves-bundles
  (let* ((ctx (mounted))
         (service (service-of ctx)))
    (is (equal '("workspace-write" "danger-full-access")
               (permission-preset-service-names service)))
    (let ((spec (permission-preset-service-resolve service "danger-full-access")))
      (is (eq :danger-full-access (preset-spec-sandbox spec)))
      (is (eq :never (preset-spec-approval spec))))
    (is (search "unknown preset \"plan\""
                (signal-message
                 (lambda () (permission-preset-service-resolve service "plan")))))))

;;; ---------------------------------------------------------------------------
;;; The Auto integration
;;; ---------------------------------------------------------------------------

(test publishes-an-effect-scoped-preset-and-removes-it-on-unload
  (let* ((ctx (mounted))
         (service (service-of ctx))
         (fiber (mount-auto ctx)))
    (is (equal (list "workspace-write" "danger-full-access" +auto-preset+)
               (permission-preset-service-names service)))
    (let ((spec (permission-preset-service-resolve service +auto-preset+)))
      (is (eq :danger-full-access (preset-spec-sandbox spec)))
      (is (eq :never (preset-spec-approval spec))))
    (let ((option (permission-preset-service-option-of service +auto-preset+)))
      (is (equal +auto-preset+ (getf option :value)))
      (is (equal +auto-preset+ (getf option :name))))
    (fiber-dispose fiber)
    (is (equal (list "workspace-write" "danger-full-access")
               (permission-preset-service-names service)))
    (is (search "unknown preset \"auto\""
                (signal-message
                 (lambda () (permission-preset-service-resolve service +auto-preset+)))))))

(test rejects-a-duplicate-auto-integration
  (let* ((ctx (mounted))
         (service (service-of ctx)))
    (permission-preset-service-register-auto service ctx (lambda () nil))
    (is (search "already registered"
                (signal-message
                 (lambda ()
                   (permission-preset-service-register-auto service ctx (lambda () nil))))))))

(test runs-auto-admission-before-any-write-including-a-no-op-selection
  (let* ((ctx (mounted))
         (admissions 0)
         (session (fresh-session "sess-auto-admit")))
    (mount-auto ctx (lambda () (incf admissions)))
    (permission-preset-service-set (service-of ctx) session +auto-preset+)
    (is (= 1 admissions))
    (is (equal (list (list :permission/preset (list :preset +auto-preset+))
                     (list :sandbox/mode (list :mode :danger-full-access))
                     (list :approval/policy (list :policy :never)))
               (event-pairs session)))
    (is (equal +auto-preset+ (permission-preset-service-current (service-of ctx) session)))
    (permission-preset-service-set (service-of ctx) session +auto-preset+)
    (is (= 2 admissions))
    (is (= 3 (length (events-of session))))))

(test leaves-the-session-untouched-when-dynamic-admission-rejects
  (let* ((ctx (mounted))
         (session (fresh-session "sess-auto-closed")))
    (mount-auto ctx (lambda () (error "auto review is closing")))
    (is (search "closing"
                (signal-message
                 (lambda ()
                   (permission-preset-service-set (service-of ctx) session +auto-preset+)))))
    (is (null (events-of session)))))

(test records-shared-bundle-switches-by-preset-identity-only
  (let* ((ctx (mounted :config (list :presets
                                     (list "read-only" (list :sandbox :read-only :approval :ask)
                                           "workspace-write" (list :sandbox :workspace-write :approval :ask)
                                           "danger-full-access" (list :sandbox :danger-full-access :approval :never)))))
         (service (service-of ctx))
         (session (fresh-session "shared-bundle-switch")))
    (mount-auto ctx)
    (permission-preset-service-set service session +auto-preset+)
    (let ((baseline (length (events-of session))))
      (permission-preset-service-set service session "danger-full-access")
      (is (equal (list (list :permission/preset (list :preset "danger-full-access")))
                 (event-pairs-from session baseline))
          "the bundle is shared, so only the identity is recorded")
      (is (= (+ baseline 1) (length (events-of session))))
      (is (equal "danger-full-access" (permission-preset-service-current service session)))
      (permission-preset-service-set service session +auto-preset+)
      (is (= (+ baseline 2) (length (events-of session))))
      (is (equal +auto-preset+ (permission-preset-service-current service session))))))

;;; ---------------------------------------------------------------------------
;;; Deriving the current value
;;; ---------------------------------------------------------------------------

(test current-derives-from-the-effective-knobs
  (let* ((ctx (mounted))
         (service (service-of ctx))
         (session (fresh-session "sess-current")))
    (is (equal "workspace-write" (permission-preset-service-current service session)))
    (permission-preset-service-set service session "danger-full-access")
    (is (equal "danger-full-access" (permission-preset-service-current service session)))))

(test a-knob-state-matching-no-table-entry-derives-custom
  (let* ((ctx (mounted))
         (service (service-of ctx))
         (session (fresh-session "sess-custom")))
    (session-append session :sandbox/mode (list :mode :read-only))
    (is (equal +custom-preset+ (permission-preset-service-current service session)))
    (permission-preset-service-set service session "danger-full-access")
    (is (equal "danger-full-access" (permission-preset-service-current service session)))
    (is (search "unknown preset"
                (signal-message
                 (lambda () (permission-preset-service-resolve service +custom-preset+)))))))

(test composition-defaults-outside-the-table-derive-custom-with-an-explicit-default
  (let* ((ctx (mounted :approval-policy :never
                       :config (list :default-preset "workspace-write")))
         (session (fresh-session "sess-defaults-custom")))
    (is (equal +custom-preset+ (permission-preset-service-current (service-of ctx) session)))))

(test the-fold-breaks-bundle-ties-then-falls-back-to-table-order
  (let* ((ctx (mounted :config (list :presets
                                     (list "workspace-write" (list :sandbox :workspace-write :approval :ask)
                                           "agentish" (list :sandbox :workspace-write :approval :ask)
                                           "danger-full-access" (list :sandbox :danger-full-access :approval :never)))))
         (service (service-of ctx))
         (session (fresh-session "sess-tie")))
    (permission-preset-service-set service session "agentish")
    (is (equal "agentish" (permission-preset-service-current service session)))
    (session-append session :approval/policy (list :policy :never))
    (session-append session :sandbox/mode (list :mode :danger-full-access))
    (is (equal "danger-full-access" (permission-preset-service-current service session)))))

;;; ---------------------------------------------------------------------------
;;; The write path
;;; ---------------------------------------------------------------------------

(test set-writes-through-one-preset-event-plus-both-knob-events
  (let* ((ctx (mounted))
         (session (fresh-session "sess-set")))
    (permission-preset-service-set (service-of ctx) session "danger-full-access")
    (is (equal (list (list :permission/preset (list :preset "danger-full-access"))
                     (list :sandbox/mode (list :mode :danger-full-access))
                     (list :approval/policy (list :policy :never)))
               (event-pairs session)))))

(test set-to-the-current-preset-is-a-no-op
  (let* ((ctx (mounted))
         (session (fresh-session "sess-noop")))
    (permission-preset-service-set (service-of ctx) session "workspace-write")
    (is (null (events-of session)))))

(test re-asserting-a-preset-from-a-drifted-state-records-and-repairs
  (let* ((ctx (mounted))
         (service (service-of ctx))
         (session (fresh-session "sess-drift")))
    (permission-preset-service-set service session "danger-full-access")
    (session-append session :sandbox/mode (list :mode :read-only))
    (let ((baseline (length (events-of session))))
      (permission-preset-service-set service session "danger-full-access")
      (is (equal (list (list :permission/preset (list :preset "danger-full-access"))
                       (list :sandbox/mode (list :mode :danger-full-access)))
                 (event-pairs-from session baseline))
          "only the drifted knob is repaired")
      (is (= (+ baseline 2) (length (events-of session)))))))

(test rejects-composition-over-a-non-confining-executor-at-load
  (is (search "does not confine"
              (signal-message
               (lambda () (mounted :shell-mode nil))))))

(test option-of-presents-labels-descriptions-falls-back-and-fixes-custom
  (let* ((ctx (mounted))
         (service (service-of ctx)))
    (let ((option (permission-preset-service-option-of service "danger-full-access")))
      (is (equal "danger-full-access" (getf option :value)))
      (is (equal "danger-full-access" (getf option :name)))
      (is (equal "Full file access without approval prompts." (getf option :description))))
    (let ((option (permission-preset-service-option-of service +custom-preset+)))
      (is (equal +custom-preset+ (getf option :value)))
      (is (equal "Custom" (getf option :name)))
      (is (equal "Current sandbox and approval settings do not match a preset."
                 (getf option :description))))
    (let* ((bare (mounted :config (list :presets
                                        (list "plain" (list :sandbox :workspace-write :approval :ask))))))
      (let ((option (permission-preset-service-option-of (service-of bare) "plain")))
        (is (equal "plain" (getf option :value)))
        (is (equal "plain" (getf option :name)))
        (is (not (member :description option)))))
    (is (search "unknown preset"
                (signal-message
                 (lambda () (permission-preset-service-option-of service "plan")))))))

(test rejects-a-table-entry-named-custom
  (is (search "reserved for the derived not-a-preset state"
              (signal-message
               (lambda ()
                 (mounted :config (list :presets
                                        (list "custom" (list :sandbox :read-only :approval :ask)))))))))

(test reserves-auto-for-an-integration-contribution
  (is (search "\"auto\" is reserved"
              (signal-message
               (lambda ()
                 (mounted :config (list :presets
                                        (list "auto" (list :sandbox :danger-full-access :approval :never)))))))))

(test requires-an-explicit-default-when-composition-defaults-match-no-preset
  (is (search "configure defaultPreset explicitly"
              (signal-message (lambda () (mounted :approval-policy :never))))))

(test reads-an-approval-default-of-ask-when-the-config-states-none
  (let* ((ctx (mounted :approval-policy nil))
         (session (fresh-session "sess-standin")))
    (permission-preset-service-set (service-of ctx) session "workspace-write")
    (is (null (events-of session)))
    (is (equal "workspace-write" (permission-preset-service-current (service-of ctx) session)))))

;;; ---------------------------------------------------------------------------
;;; The new-session default
;;; ---------------------------------------------------------------------------

(test rejects-persisted-auto-at-agent-creation-without-its-integration
  (let* ((ctx (mounted))
         (source (fresh-session "auto-source")))
    (session-append source :permission/preset (list :preset +auto-preset+))
    (session-append source :sandbox/mode (list :mode :danger-full-access))
    (session-append source :approval/policy (list :policy :never))
    (is (search "cannot restore preset \"auto\""
                (signal-message
                 (lambda ()
                   (create-and-announce ctx "auto-without-integration"
                                         (list :seed (session-events source 0 nil :decode nil)))))))
    ;; The session itself is live by the time the agent edge runs; the refusal
    ;; happens before any permission fact is pinned onto it.
    (is (not (null (session-store-get (store-of ctx) "auto-without-integration"))))
    (is (null (find :permission/preset
                    (subseq (events-of (session-store-get (store-of ctx)
                                                          "auto-without-integration"))
                            4)
                    :key #'event-type)))
    (is (eq :approval/policy (event-type (car (last (events-of source))))))))

(test admits-persisted-auto-through-the-live-integration-without-rewriting
  (let* ((ctx (mounted))
         (admissions 0)
         (source (fresh-session "auto-source-present")))
    (mount-auto ctx (lambda () (incf admissions)))
    (session-append source :permission/preset (list :preset +auto-preset+))
    (session-append source :sandbox/mode (list :mode :danger-full-access))
    (session-append source :approval/policy (list :policy :never))
    (let ((resumed (create-and-announce ctx "auto-with-integration"
                                         (list :seed (session-events source 0 nil :decode nil)))))
      (is (= 1 admissions))
      (is (equal +auto-preset+ (permission-preset-service-current (service-of ctx) resumed)))
      (is (= 1 (length (event-pairs resumed (list :permission/preset))))))))

(test pins-the-current-setting-into-each-new-session
  (let* ((ctx (mounted))
         (settings-svc (context-get ctx 'settings)))
    (let ((first (create-and-announce ctx "first")))
      (is (equal (list (list :permission/preset (list :preset "workspace-write"))
                       (list :sandbox/mode (list :mode :workspace-write))
                       (list :approval/policy (list :policy :ask)))
                 (event-pairs first))))
    (settings-update settings-svc +permission-settings-namespace+
                     (list :default-preset "danger-full-access"))
    (is (equal "danger-full-access"
               (permission-preset-service-default-preset (service-of ctx))))
    (let ((first (session-store-get (store-of ctx) "first"))
          (second (create-and-announce ctx "second")))
      (is (equal "workspace-write" (permission-preset-service-current (service-of ctx) first)))
      (is (equal "danger-full-access" (permission-preset-service-current (service-of ctx) second)))
      (is (equal (list :permission/preset :sandbox/mode :approval/policy)
                 (event-types second))))))

(test preserves-a-seeded-legacy-session-instead-of-applying-the-latest-default
  (let* ((ctx (mounted))
         (settings-svc (context-get ctx 'settings)))
    (settings-update settings-svc +permission-settings-namespace+
                     (list :default-preset "danger-full-access"))
    (let ((legacy (fresh-session "legacy-source")))
      (session-append legacy :turn/start (list :turn 1))
      (session-append legacy :turn/end (list :turn 1 :reason (list :kind :completed)))
      (let ((resumed (create-and-announce ctx "legacy-resumed"
                                           (list :seed (session-events legacy 0 nil :decode nil)))))
        (is (equal "workspace-write" (permission-preset-service-current (service-of ctx) resumed)))
        (is (equal (list :permission/preset :sandbox/mode :approval/policy)
                   (event-types resumed (list :permission/preset :sandbox/mode :approval/policy))))))))

(test preserves-composition-defaults-when-an-empty-stored-session-resumes
  (let* ((ctx (mounted))
         (settings-svc (context-get ctx 'settings)))
    (settings-update settings-svc +permission-settings-namespace+
                     (list :default-preset "danger-full-access"))
    (let ((resumed (create-and-announce ctx "empty-resumed"
                                         (list :seed (vector)))))
      (is (equal "workspace-write" (permission-preset-service-current (service-of ctx) resumed)))
      (is (equal (list :session/end-seed :permission/preset :sandbox/mode :approval/policy)
                 (event-types resumed))))))

(test pins-sessions-that-already-exist-when-the-service-remounts
  (let ((ctx (make-context)))
    (load-plugin ctx 'eikonal.harness.core.session:session-store)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (mount-scripted-shell ctx :workspace-write)
    (load-plugin ctx 'eikonal.harness.interaction.user-approval:approval-service (list :policy :ask))
    (let ((existing (create-and-announce ctx "existing-before-permission")))
      (is (null (events-of existing)))
      (ctx-with-service ctx)
      (is (equal (list :permission/preset :sandbox/mode :approval/policy)
                 (event-types existing)))
      (is (equal "workspace-write"
                 (permission-preset-service-current (context-get ctx +permission-presets-service-name+)
                                                    existing))))))

(test preserves-existing-knob-overrides-when-remounting-over-a-knob-bearing-session
  (let ((ctx (make-context)))
    (load-plugin ctx 'eikonal.harness.core.session:session-store)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (mount-scripted-shell ctx :workspace-write)
    (load-plugin ctx 'eikonal.harness.interaction.user-approval:approval-service (list :policy :ask))
    (let ((existing (create-and-announce ctx "existing-knobs")))
      (session-append existing :sandbox/mode (list :mode :read-only))
      (session-append existing :approval/policy (list :policy :never))
      (ctx-with-service ctx)
      (is (equal (list :sandbox/mode :approval/policy) (event-types existing)))
      (is (equal +custom-preset+
                 (permission-preset-service-current
                  (context-get ctx +permission-presets-service-name+) existing))))))

(test fills-only-missing-legacy-facts
  (let* ((ctx (mounted))
         (service (service-of ctx)))
    (let ((partial (fresh-session "partial-source")))
      (session-append partial :sandbox/mode (list :mode :workspace-write))
      (session-append partial :approval/policy (list :policy :ask))
      (let ((resumed (create-and-announce ctx "partial-resumed"
                                           (list :seed (session-events partial 0 nil :decode nil)))))
        (is (eq :permission/preset (event-type (car (last (events-of resumed))))))))
    (let ((custom (fresh-session "custom-source")))
      (session-append custom :sandbox/mode (list :mode :read-only))
      (session-append custom :approval/policy (list :policy :never))
      (let ((unmatched (create-and-announce ctx "custom-resumed"
                                             (list :seed (session-events custom 0 nil :decode nil)))))
        (is (equal +custom-preset+ (permission-preset-service-current service unmatched)))
        (is (eq :session/end-seed (event-type (car (last (events-of unmatched))))))))))

(test materializes-ask-when-a-legacy-seed-omits-the-policy
  (let* ((ctx (mounted :approval-policy nil))
         (service (service-of ctx)))
    (let ((partial (fresh-session "approval-fallback-source")))
      (session-append partial :sandbox/mode (list :mode :workspace-write))
      (let ((resumed (create-and-announce ctx "approval-fallback-resumed"
                                           (list :seed (session-events partial 0 nil :decode nil)))))
        (declare (ignore service))
        (is (equal (list :approval/policy (list :policy :ask))
                   (car (last (event-pairs resumed)))))))))

(test rejects-a-stored-default-outside-the-configured-preset-table
  (let* ((ctx (mounted))
         (settings-svc (context-get ctx 'settings)))
    (mount-auto ctx)
    (is (signalled (lambda ()
                     (settings-update settings-svc +permission-settings-namespace+
                                      (list :default-preset +auto-preset+)))))
    (is (equal "workspace-write"
               (permission-preset-service-default-preset (service-of ctx))))))

;;; ---------------------------------------------------------------------------
;;; The permissions projection
;;; ---------------------------------------------------------------------------

(test serves-only-the-pinned-new-session-current-value
  (let* ((ctx (mounted))
         (session (create-and-announce ctx "perm-projected")))
    (multiple-value-bind (value present) (value-field (snapshot-values ctx session) "permissions")
      (is (not (null present)))
      (is (equal "workspace-write" (getf value :current-value)))
      (is (not (member :options value))))))

(test folds-the-knob-events-and-notifies-the-change-feed-per-knob-append
  (let* ((ctx (mounted))
         (session (create-and-announce ctx "perm-changes"))
         (changes '()))
    (session-projection-registry-on-changed
     (registry-of ctx) ctx
     (lambda (s key value seq) (declare (ignore s))
       (push (list key value seq) changes)))
    (permission-preset-service-set (service-of ctx) session "danger-full-access")
    (let ((permission-changes (remove-if-not (lambda (change)
                                              (equal "permissions" (car change)))
                                            changes)))
      (is (= 3 (length permission-changes)))
      (is (equal "danger-full-access"
                 (getf (second (first permission-changes)) :current-value))))
    (session-append session :turn/start (list :turn 1))
    (is (= 3 (length changes)))))

(test projects-custom-as-a-current-value-when-the-knobs-match-no-preset
  (let* ((ctx (mounted))
         (session (create-and-announce ctx "perm-custom")))
    (session-append session :sandbox/mode (list :mode :read-only))
    (multiple-value-bind (value present) (value-field (snapshot-values ctx session) "permissions")
      (is (not (null present)))
      (is (equal +custom-preset+ (getf value :current-value))))))

(test publishes-auto-only-through-the-process-catalog
  (let* ((ctx (mounted))
         (service (service-of ctx))
         (session (create-and-announce ctx "perm-catalog"))
         (before-seq (session-next-seq session))
         (options-before (snapshot-values ctx session))
         (notifications 0))
    (context-on ctx +catalog-changed-event+
                (lambda () (incf notifications)))
    (is (equal '("workspace-write" "danger-full-access")
               (map 'list (lambda (option) (getf option :value))
                    (getf (permission-preset-service-catalog service) :options))))
    (let ((fiber (mount-auto ctx)))
      (is (equal (list "workspace-write" "danger-full-access" +auto-preset+)
                 (map 'list (lambda (option) (getf option :value))
                      (getf (permission-preset-service-catalog service) :options))))
      (is (= before-seq (session-next-seq session)))
      (is (equal options-before (snapshot-values ctx session)))
      (fiber-dispose fiber)
      (is (equal '("workspace-write" "danger-full-access")
                 (map 'list (lambda (option) (getf option :value))
                      (getf (permission-preset-service-catalog service) :options))))
      (is (= before-seq (session-next-seq session)))
      (is (equal options-before (snapshot-values ctx session))))
    (let ((reinstalled (mount-auto ctx)))
      (is (member +auto-preset+
                  (map 'list (lambda (option) (getf option :value))
                       (getf (permission-preset-service-catalog service) :options))
                  :test #'equal))
      (is (= 3 notifications))
      (fiber-dispose reinstalled)
      (is (= 4 notifications)))))

(test contains-catalog-notification-failures
  "Every listener runs even when an earlier one fails, and each failure is warned."
  (let* ((ctx (mounted))
         (warnings (capture-warnings ctx)))
    (context-on ctx +catalog-changed-event+
                (lambda () (error "sync observer failed")))
    (context-on ctx +catalog-changed-event+
                (lambda () (error "sync non-error failed")))
    (let ((fiber (mount-auto ctx)))
      (is (member "permission: catalog-changed listener failed: sync observer failed"
                  (funcall warnings) :test #'search))
      (is (member "permission: catalog-changed listener failed: sync non-error failed"
                  (funcall warnings) :test #'search))
      (is (= 2 (length (funcall warnings))))
      (is (member +auto-preset+
                  (permission-preset-service-names (service-of ctx)) :test #'equal))
      (fiber-dispose fiber))))

(test has-no-permissions-key-without-the-service-and-drops-it-on-unload
  (let* ((ctx (mounted))
         (session (create-and-announce ctx "perm-hmr")))
    (multiple-value-bind (value present) (value-field (snapshot-values ctx session) "permissions")
      (is (not (null present)))
      (is (equal "workspace-write" (getf value :current-value))))
    ;; Unload the adapter fiber that mounted the service: DEACTIVATE releases
    ;; the projection key with the rest of the registrations.
    (fiber-dispose (service-fiber-of ctx))
    (multiple-value-bind (value present) (value-field (snapshot-values ctx session) "permissions")
      (declare (ignore value))
      (is (null present)))))

;;; ---------------------------------------------------------------------------
;;; The /permission command
;;; ---------------------------------------------------------------------------

(defun agent-for (ctx session)
  "A recording agent over SESSION with a command-scoped context."
  (let ((agent (make-instance 'recording-agent
                              :id (session-id session) :session session
                              :inbox nil :ctx nil)))
    (cordis:context-inject
     ctx (list +commands-service-name+)
     (lambda (inner config)
       (declare (ignore config))
       (create-scope inner agent)))
    agent))

(defun run-command (ctx agent line)
  "Execute LINE as AGENT, answering the `:RESULT'."
  (let ((execution (command-runtime-execute (context-get ctx +commands-service-name+)
                                            agent line #() (make-abort-signal))))
    (and execution (getf execution :result))))

(test lists-and-switches-a-contributed-current-session-preset
  (let* ((ctx (mounted))
         (session (create-and-announce ctx "perm-cmd")))
    (mount-auto ctx)
    (let ((agent (agent-for ctx session)))
      (is (equal (list :kind :success
                       :text "current preset workspace-write (available: workspace-write, danger-full-access, auto)")
                 (run-command ctx agent "/permission")))
      (is (equal (list :kind :success :text "preset auto")
                 (run-command ctx agent "/permission auto")))
      (is (equal +auto-preset+
                 (permission-preset-service-current (service-of ctx) session))))))

(test switches-through-set-and-logs-the-lifecycle-pair
  (let* ((ctx (mounted))
         (session (create-and-announce ctx "perm-cmd-set"))
         (agent (agent-for ctx session)))
    (is (equal (list :kind :success :text "preset danger-full-access")
               (run-command ctx agent "/permission danger-full-access")))
    (is (equal "danger-full-access"
               (permission-preset-service-current (service-of ctx) session)))
    (is (search "The approval policy changed from \"ask\" to \"never\" (changed by the user)."
                (princ-to-string
                 (mapcar #'encode-message (recording-agent-injected agent)))))
    (let ((run (find :command/run (events-of session) :key #'event-type)))
      (is (eq :command/run (event-type run)))
      (is (equal "permission" (getf (event-data run) :name))))))

(test reports-the-current-preset-and-the-table-on-bare-invocation
  (let* ((ctx (mounted))
         (session (create-and-announce ctx "perm-cmd-bare"))
         (agent (agent-for ctx session)))
    (is (equal (list :kind :success
                     :text "current preset workspace-write (available: workspace-write, danger-full-access)")
               (run-command ctx agent "/permission")))
    (is (= 1 (length (event-pairs session (list :permission/preset)))))))

(test rejects-an-unknown-preset-without-touching-the-log
  (let* ((ctx (mounted))
         (session (create-and-announce ctx "perm-cmd-yolo"))
         (before (event-pairs session (list :permission/preset)))
         (agent (agent-for ctx session)))
    (is (equal (list :kind :error
                     :text "unknown preset \"yolo\" (available: workspace-write, danger-full-access)")
               (run-command ctx agent "/permission yolo")))
    (is (equal before (event-pairs session (list :permission/preset))))))

;;; ---------------------------------------------------------------------------
;;; The legacy bridge
;;; ---------------------------------------------------------------------------
;;; The tree row is not swapped yet, so both providers answer the same key for
;;; one wave.  These three cases pin the identity of the shared names and both
;;; dispatch directions.

(test shares-the-key-vocabulary-and-failure-family-with-the-legacy-anchor
  (is (eq +permission-presets-service-name+
          eikonal.harness.interaction.permission-presets:+permission-presets-service-name+))
  (is (eq +permission-presets-inject+
          eikonal.harness.interaction.permission-presets:+permission-presets-inject+))
  (is (eq +custom-preset+
          eikonal.harness.interaction.permission-presets:+custom-preset+))
  (is (eq +auto-preset+
          eikonal.harness.interaction.permission-presets:+auto-preset+))
  (is (eq +permission-settings-namespace+
          eikonal.harness.interaction.permission-presets:+permission-settings-namespace+))
  (is (eq +permissions-projection-key+
          eikonal.harness.interaction.permission-presets:+permissions-projection-key+))
  (is (eq +catalog-changed-event+
          eikonal.harness.interaction.permission-presets:+catalog-changed-event+))
  (is (eq (find-class 'preset-spec)
          (find-class 'eikonal.harness.interaction.permission-presets:preset-spec)))
  (is (eq (find-class 'permission-presets-error)
          (find-class 'eikonal.harness.interaction.permission-presets:permission-presets-error))))

(test keeps-a-native-consumer-running-over-the-legacy-service
  (let ((ctx (make-context)))
    (load-plugin ctx 'eikonal.harness.core.session:session-store)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (mount-scripted-shell ctx :workspace-write)
    (load-plugin ctx 'eikonal.harness.interaction.user-approval:approval-service
                 (list :policy :ask))
    (load-plugin ctx
                 'eikonal.harness.interaction.permission-presets:permission-preset-service
                 '())
    (let ((legacy (context-get ctx +permission-presets-service-name+))
          (session (fresh-session "sess-native-over-legacy")))
      (is (typep legacy
                 'eikonal.harness.interaction.permission-presets:permission-preset-service))
      (is (equal '("workspace-write" "danger-full-access")
                 (permission-preset-service-names legacy)))
      (is (equal "workspace-write"
                 (permission-preset-service-current legacy session)))
      (permission-preset-service-set legacy session "danger-full-access")
      (is (equal "danger-full-access"
                 (permission-preset-service-current legacy session)))
      ;; The Auto integration the auto-review consumer registers is the other
      ;; forwarding path: a native generic over the legacy provider.
      (let ((fiber
              (cordis:context-inject
               ctx (list +permission-presets-service-name+)
               (lambda (inner config)
                 (declare (ignore config))
                 (permission-preset-service-register-auto legacy inner
                                                          (lambda () nil))))))
        (is (member +auto-preset+ (permission-preset-service-names legacy)
                    :test #'equal))
        (fiber-dispose fiber)
        (is (not (member +auto-preset+ (permission-preset-service-names legacy)
                         :test #'equal)))))))

(test keeps-the-legacy-protocol-running-over-a-native-instance
  (let* ((ctx (mounted))
         (service (service-of ctx))
         (session (fresh-session "sess-legacy-over-native")))
    ;; The legacy functions resolve their neighbours through SERVICE-CTX; the
    ;; native class answers the registration context, and its four retained
    ;; slots are named with the legacy accessors.
    (is (eq ctx (cordis:service-ctx service)))
    (is (equal '("workspace-write" "danger-full-access")
               (eikonal.harness.interaction.permission-presets:permission-preset-service-names
                service)))
    (is (equal "workspace-write"
               (eikonal.harness.interaction.permission-presets:permission-preset-service-current
                service session)))
    (eikonal.harness.interaction.permission-presets:permission-preset-service-set
     service session "danger-full-access")
    (is (equal "danger-full-access"
               (eikonal.harness.interaction.permission-presets:permission-preset-service-current
                service session)))
    (is (equal "danger-full-access"
               (permission-preset-service-current service session)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests permission-presets-suite "Harness permission presets Common Lisp port")

(test reads-a-preset-spec-object
  (let ((spec (make-preset-spec :sandbox :read-only :approval :ask
                                :name "Read only" :description "No writes")))
    (is (preset-spec-p spec))
    (is (eq :read-only (preset-spec-sandbox spec)))
    (is (eq :ask (preset-spec-approval spec)))
    (is (equal "Read only" (preset-spec-name spec)))
    (is (equal "No writes" (preset-spec-description spec)))
    (is (eq spec (ensure-preset-spec spec)))))
