;;;; suite.lisp --- the agent-preset registry definitions
;;;;
;;;; Differences from the source suite:
;;;;
;;;;   The registry is constructed with keywords
;;;;     DEFINE-SERVICE generates MAKE-AGENT-PRESET-REGISTRY as the keyword
;;;;     constructor of the registry base class, and MAKE-AGENT-PRESETS-SERVICE
;;;;     wraps the mounted subclass.  A fixture that used the old positional
;;;;     `(make-agent-preset-registry owner policy)' spells the initargs instead.
;;;;   Service cases mount through the native host
;;;;     The source loaded the `agent-presets-service' Cordis plugin by name.  Here
;;;;     MOUNT-REGISTRY constructs the native service with its constructor
;;;;     arguments, mounts it through NATIVE-CONTEXT-PLUGIN with a `:provide'
;;;;     mapping onto +AGENT-PRESETS-SERVICE-NAME+, and the fixture resolves the
;;;;     instance with HOST-SERVICE.  The plugin-metadata assertions (fiber state,
;;;;     duplicate context reads) are replaced with the behavioral cases the
;;;;     source's three checks stood for: the provided object is the constructed
;;;;     one, it is a registry, and its policy answers the row's default.
;;;;   A config fault refuses construction
;;;;     The source observed a failed fiber.  The native service validates its
;;;;     configuration in INITIALIZE-INSTANCE, so the fixture asserts the
;;;;     condition and that nothing was published under the key.
;;;;   The probe plugins are renamed
;;;;     `cordis:defplugin' files a name into one global table, and the source
;;;;     suite runs in the same image, so a shared `mount-probe' would make every
;;;;     name lookup ambiguous.  The native probes carry a `native-' prefix; the
;;;;     behavior they exercise is unchanged.

(in-package #:eikonal.harness.native.agent-preset-registry/tests)

(def-suite agent-preset-registry-suite
  :description "The agent-preset domain's payloads, entry-list validator, and service.")

(in-suite agent-preset-registry-suite)

(defun same (a b)
  (deep-equal-json a b))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun mount-registry (ctx &key configuration projections agents)
  "Mount the native registry service over CTX, answering (VALUES SERVICE FIBER).

CONFIGURATION is the row's own config plist, PROJECTIONS the session-projection
registry instance (a constructor argument), and AGENTS the optional agent
registry.  The adapter maps the service's own `:AGENT-PRESETS-SERVICE' name onto
+AGENT-PRESETS-SERVICE-NAME+, which is the key every consumer imports, so
HOST-SERVICE resolves the same object production code receives."
  (let ((service (make-agent-presets-service :context ctx
                                             :configuration configuration
                                             :projections projections
                                             :agents agents)))
    (values service
            (host:context-mount-bundle ctx (list service) :provide (list (cons :agent-presets-service
                                        +agent-presets-service-name+))))))

(defun projections-of (ctx)
  "The session-projection registry mounted over CTX."
  (host-service ctx +session-projections-service-name+))

;;; ---------------------------------------------------------------------------
;;; Payloads
;;; ---------------------------------------------------------------------------

(test a-row-states-its-default-and-optional-fields
  (let ((plain (make-agent-preset-row :id "standard" :is-default t))
        (full (make-agent-preset-row :id "custom" :is-default nil
                                     :name "Custom" :description "Customised."
                                     :broken "plugin missing")))
    (is (string= "standard" (agent-preset-row-id plain)))
    (is (eq t (agent-preset-row-default-p plain)))
    (is (null (agent-preset-row-name plain)))
    (is (null (agent-preset-row-broken plain)))
    (is (eq nil (agent-preset-row-default-p full)))
    (is (string= "Custom" (agent-preset-row-name full)))
    (is (string= "Customised." (agent-preset-row-description full)))
    (is (string= "plugin missing" (agent-preset-row-broken full)))))

(test a-row-refuses-an-empty-identity
  (dolist (id (list "" nil 1))
    (signals error (make-agent-preset-row :id id))))

(test the-roster-and-document-carry-their-payloads
  (let ((roster (make-agent-preset-roster (vector (make-agent-preset-row :id "a")))))
    (is (= 1 (length (agent-preset-roster-presets roster)))))
  (let ((document (make-agent-preset-document
                   :agent-preset "standard" :content "- name: dsh-agent-loop")))
    (is (string= "standard" (agent-preset-document-agent-preset document)))
    (is (string= "- name: dsh-agent-loop" (agent-preset-document-content document)))))

(test a-preset-records-order-and-failure
  (let ((preset (make-agent-preset :id "a" :order 2 :broken "no plugins")))
    (is (eql 2 (agent-preset-order preset)))
    (is (string= "a" (agent-preset-id preset)))))

(test the-selection-policy-keeps-deployment-and-user-defaults-apart
  (let ((policy (make-agent-preset-policy :default "standard")))
    (is (string= "standard" (agent-preset-policy-default policy)))
    (is (null (agent-preset-policy-selected-default policy))))
  (let ((policy (make-agent-preset-policy :default "standard" :selected-default "custom")))
    (is (string= "custom" (agent-preset-policy-selected-default policy)))))

;;; ---------------------------------------------------------------------------
;;; Entry-list validation
;;; ---------------------------------------------------------------------------

(test a-well-formed-entry-list-passes
  (is (null (entry-list-problem
             (vector (list :name "dsh-agent-loop")
                     (list :name "dsh-session")
                     (list :name "group" :group t
                           :config (vector (list :name "dsh-tool-fs"))))))))

(test malformed-entry-lists-name-their-first-problem
  (is (string= "the composition must be a top-level list of plugin rows"
               (entry-list-problem +empty-object+)))
  (is (string= "row 2 is not a plugin row (expected a map with a \"name\")"
               (entry-list-problem (vector (list :name "a") "not a row"))))
  (is (string= "row 1 names no plugin (a \"name\" string is required)"
               (entry-list-problem (vector (list :name "")))))
  (is (string= "row 1 names no plugin (a \"name\" string is required)"
               (entry-list-problem (vector (list :config +empty-object+)))))
  ;; A nested group is validated with its own label, and its failure is surfaced.
  (is (string= "row 2 row 1 names no plugin (a \"name\" string is required)"
               (entry-list-problem
                (vector (list :name "ok")
                        (list :name "group" :group t
                              :config (vector (list :name ""))))))))

;;; ---------------------------------------------------------------------------
;;; The session projection
;;; ---------------------------------------------------------------------------

(defun event (type data)
  (decode-event (list :type type :seq 0 :time 1 :data data)))

(test the-projection-seeds-from-the-header-and-folds-its-one-event
  (let* ((definition (agent-preset-projection-definition))
         (init (projection-definition-init definition))
         (apply-fn (projection-definition-apply definition)))
    (is (string= "agentPreset" (projection-definition-key definition)))
    (is (string= "custom" (funcall init (list :id "s" :agent-preset "custom") 0)))
    (is (null (funcall init (list :id "s") 0)))
    (is (string= "next"
                 (funcall apply-fn "custom" (event +agent-preset-selected-event+
                                                   (list :agent-preset "next")))))
    (let ((state "custom"))
      (is (eq state (funcall apply-fn state (event :turn/start (list :turn 1))))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests agent-preset-registry-suite "Harness agent-preset registry native port")

;;; ---------------------------------------------------------------------------
;;; Display resolution
;;; ---------------------------------------------------------------------------

(defun translator (table)
  (lambda (key) (or (cdr (assoc key table :test #'eq)) (symbol-name key))))

(test a-shipped-preset-resolves-through-the-locale-copy
  (let ((preset (make-agent-preset-row :id "standard")))
    (is (built-in-preset-p preset))
    (is (same (list :name "Standard"
                    :description "The standard preset.")
              (preset-display-text
               preset
               (translator (list (cons :preset-standard-name "Standard")
                                 (cons :preset-standard-description "The standard preset."))))))))

(test user-authored-copy-is-never-translated
  ;; A declaration that names itself owns its copy even when it reuses a shipped
  ;; id, and an unnamed non-shipped preset falls back to its id.
  (let ((named (make-agent-preset-row :id "standard" :name "Mine" :description "Own copy.")))
    (is (not (built-in-preset-p named)))
    (is (same (list :name "Mine" :description "Own copy.")
              (preset-display-text named (lambda (key) (symbol-name key))))))
  (let ((anonymous (make-agent-preset-row :id "custom")))
    (is (not (built-in-preset-p anonymous)))
    (is (same (list :name "custom")
              (preset-display-text anonymous (lambda (key) (symbol-name key))))))
  ;; A shipped id without a published name is a built-in even when it states a
  ;; description: the dictionary copy wins for both fields.
  (let ((shipped-with-description (make-agent-preset-row :id "ptc" :description "PTC.")))
    (is (same (list :name "PRESET-PTC-NAME" :description "PRESET-PTC-DESCRIPTION")
              (preset-display-text shipped-with-description
                                   (lambda (key) (symbol-name key)))))))

;;; ---------------------------------------------------------------------------
;;; Declared compositions
;;; ---------------------------------------------------------------------------

(defun always-true (form) (declare (ignore form)) t)
(defun always-false (form) (declare (ignore form)) nil)
(defun refuses (form) (declare (ignore form)) (error "refused"))

(test a-declared-composition-flattens-groups-in-order
  (let* ((rows (vector (list :name "dsh-agent-loop")
                       (list :name "group-row" :group t
                             :config (vector (list :id "inner" :name "dsh-session")))))
         (result (definition-composition rows #'always-false))
         (flattened (getf result :rows)))
    (is (null (getf result :broken)))
    (is (= 2 (length flattened)))
    (is (string= "dsh-agent-loop" (agent-preset-composition-row-module-name (aref flattened 0))))
    (is (eq t (agent-preset-composition-row-enabled (aref flattened 0))))
    (is (string= "inner" (agent-preset-composition-row-entry-id (aref flattened 1))))
    (is (string= "dsh-session" (agent-preset-composition-row-module-name (aref flattened 1))))))

(test disabled-ancestors-and-expressions-compose
  (let* ((rows (vector (list :name "always" )
                       (list :name "off" :disabled t)
                       (list :name "expr" :disabled '(:expr off))
                       (list :name "group-g" :group t :disabled t
                             :config (vector (list :name "inside-group")))))
         (truthy (definition-composition rows #'always-true))
         (falsy (definition-composition rows #'always-false))
         (refused (definition-composition rows #'refuses)))
    (is (eq t (agent-preset-composition-row-enabled (aref (getf truthy :rows) 0))))
    (is (null (agent-preset-composition-row-enabled (aref (getf truthy :rows) 1))))
    ;; An evaluated true expression disables its row; a false one enables it.
    (is (null (agent-preset-composition-row-enabled (aref (getf truthy :rows) 2))))
    (is (eq t (agent-preset-composition-row-enabled (aref (getf falsy :rows) 2))))
    ;; A refusal leaves the decision to a mount.
    (is (eq :conditional (agent-preset-composition-row-enabled (aref (getf refused :rows) 2))))
    ;; An ancestor group's literal true disables its children.
    (is (null (agent-preset-composition-row-enabled (aref (getf refused :rows) 3))))
    ;; The row's own expression is reported as its condition.
    (is (string= "OFF" (string-upcase (agent-preset-composition-row-condition
                                       (aref (getf truthy :rows) 2)))))))

(test a-malformed-declared-composition-reports-its-first-problem
  (let ((result (definition-composition "not a list" #'always-true)))
    (is (string= "the composition must be a top-level list of plugin rows"
                 (getf result :broken)))
    (is (null (getf result :rows)))))

(test composition-payloads-validate-their-shape
  (signals error (make-agent-preset-composition-row :entry-id 1 :module-name "m" :enabled t))
  (signals error (make-agent-preset-composition-row :module-name "" :enabled t))
  (signals error (make-agent-preset-composition-row :module-name "m" :enabled :maybe))
  (let ((composition (make-agent-preset-composition :id "a" :rows (vector))))
    (is (string= "a" (agent-preset-composition-id composition)))))

;;; ---------------------------------------------------------------------------
;;; Registry selection
;;; ---------------------------------------------------------------------------

(defun definition (&key (id "a") order name plugins)
  (list :config (append (list :id id :name name :order order)
                        (list :plugins (or plugins (vector (list :name "dsh-agent-loop")))))))

(test the-user-default-wins-over-the-deployment-default
  (is (string= "standard" (agent-preset-default-id
                           (make-agent-preset-policy :default "standard"))))
  (is (string= "custom" (agent-preset-default-id
                         (make-agent-preset-policy :default "standard"
                                                   :selected-default "custom")))))

(test rows-sort-by-order-then-identity
  (let* ((definitions (list (definition :id "b" :order 2)
                            (definition :id "a" :order 1)
                            (definition :id "c")))
         (rows (agent-preset-rows definitions)))
    (is (equal '("a" "b" "c") (mapcar #'agent-preset-id rows)))))

(test the-roster-marks-exactly-the-default
  (let* ((definitions (list (definition :id "a") (definition :id "b")))
         (roster (agent-preset-roster definitions "b"))
         (presets (agent-preset-roster-presets roster)))
    (is (= 2 (length presets)))
    (is (eq nil (agent-preset-row-default-p (aref presets 0))))
    (is (eq t (agent-preset-row-default-p (aref presets 1))))))

(test resolution-refuses-an-unknown-identity-with-the-available-list
  (let ((definitions (list (definition :id "a") (definition :id "b"))))
    (handler-case
        (progn (agent-preset-resolve definitions
                                     (make-agent-preset-policy :default "a") "missing")
               (is nil "expected a refusal"))
      (agent-preset-error (condition)
        (is (string= "agent-preset/not-found" (agent-preset-error-code condition)))
        (is (equal '("a" "b") (agent-preset-error-available condition))))))
  ;; A stated broken definition still resolves, with its diagnostic.
  (let* ((definitions (list (list :config (list :id "a" :plugins (vector))
                                  :broken "row 1 names no plugin")))
         (row (agent-preset-resolve definitions
                                    (make-agent-preset-policy :default "a"))))
    (is (string= "row 1 names no plugin"
                 (agent-preset-broken row)))))

(test a-document-is-rendered-by-the-injected-dumper
  (let* ((definitions (list (definition :id "a" :name "Alpha")))
         (document (agent-preset-document definitions "a"
                                          (lambda (plugins)
                                            (declare (ignore plugins))
                                            "- name: dsh-agent-loop"))))
    (is (string= "a" (agent-preset-document-agent-preset document)))
    (is (string= "- name: dsh-agent-loop"
                 (agent-preset-document-content document)))
    (is (string= "Alpha" (getf document :name))))
  (handler-case
      (progn (agent-preset-document nil "missing" (lambda (plugins) (declare (ignore plugins)) ""))
             (is nil "expected a refusal"))
    (agent-preset-error (condition)
      (is (string= "agent-preset/not-found" (agent-preset-error-code condition))))))

;;; ---------------------------------------------------------------------------
;;; Entry-list YAML
;;; ---------------------------------------------------------------------------

(defun yaml-lines (&rest lines)
  (format nil "~{~a~%~}" lines))

(test a-simple-entry-list-is-one-line-per-row
  (is (string= (yaml-lines "- name: dsh-agent-loop")
               (entry-list-yaml (vector (list :name "dsh-agent-loop")))))
  (is (string= (yaml-lines "- name: a" "- name: b")
               (entry-list-yaml (vector (list :name "a") (list :name "b"))))))

(test a-row-config-and-group-nest-by-indent
  (is (string= (yaml-lines "- name: x" "  config:" "    level: 1")
               (entry-list-yaml (vector (list :name "x" :config (list :level 1))))))
  (is (string= (yaml-lines "- name: group" "  group: true" "  config:"
                           "    - name: child")
               (entry-list-yaml
                (vector (list :name "group" :group t
                              :config (vector (list :name "child"))))))))

(test expressions-keep-their-tag-and-empty-collections-stay-inline
  (is (string= (yaml-lines "- name: x" "  disabled: !!js (OR A B)")
               (entry-list-yaml
                (vector (list :name "x" :disabled '(:expr (or a b)))))))
  (is (string= (yaml-lines "- name: \"\"" "  config: {}")
               (entry-list-yaml
                (vector (list :name "" :config +empty-object+)))))
  (is (string= (yaml-lines "- name: x" "  config: []")
               (entry-list-yaml (vector (list :name "x" :config (vector)))))))

(test unsafe-scalars-are-quoted
  (is (string= (yaml-lines "- name: \"true\"")
               (entry-list-yaml (vector (list :name "true")))))
  (is (string= (yaml-lines "- name: \"123\"")
               (entry-list-yaml (vector (list :name "123")))))
  (is (string= (yaml-lines "- name: \"with space\"")
               (entry-list-yaml (vector (list :name "with space")))))
  (is (string= (yaml-lines "- name: \"a\\\"b\"")
               (entry-list-yaml (vector (list :name "a\"b"))))))

(test a-document-defaults-to-the-entry-list-writer
  (let* ((definitions (list (definition :id "a")))
         (document (agent-preset-document definitions "a")))
    (is (string= (yaml-lines "- name: dsh-agent-loop")
                 (agent-preset-document-content document)))))

;;; ---------------------------------------------------------------------------
;;; Mounts
;;; ---------------------------------------------------------------------------
;;; A preset row names a hosted-service rule, exactly as a production tree does.
;;; The probes are plain native services whose rules construct them; the audit
;;; reads the host tree's own failed and pending entries.

(eikonal.harness.native.service:define-service native-mount-probe () ())

(eikonal.harness.native.service:define-service native-audit-probe () ())

(host:define-hosted-service native-mount-probe (host config))

(host:define-hosted-service native-audit-probe (host config))

(defun audit-tree (&rest rows)
  "A fresh host tree under a fresh context whose entries are ROWS."
  (let* ((root (host:make-context))
         (scope (create-scope root (list :audit))))
    (values (host:mount-tree (scope-ctx scope) rows) scope)))

(test an-audit-reports-failed-and-pending-rows
  ;; Every row started and needs nothing.
  (multiple-value-bind (tree scope) (audit-tree (list :name "native-audit-probe"))
    (declare (ignore scope))
    (let ((audit (audit-rows tree)))
      (is (null (row-audit-failed audit)))
      (is (null (row-audit-pending audit)))))
  ;; A row naming a rule nothing registers never starts.
  (multiple-value-bind (tree scope) (audit-tree (list :name "no-such-plugin"))
    (declare (ignore scope))
    (let ((audit (audit-rows tree)))
      (is (= 1 (length (row-audit-failed audit))))
      (is (search "NO-SUCH-PLUGIN" (first (row-audit-failed audit))))
      (is (null (row-audit-pending audit))))))

(test mount-detail-renders-a-condition-and-passes-a-string
  (is (string= "plain" (mount-detail "plain")))
  (is (search "boom" (mount-detail (make-condition 'simple-error :format-control "boom")))))

(test mounting-requires-a-scope
  (signals error
    (mount-preset (host:make-context) "p" (vector (list :name "native-mount-probe")))))

(test a-scoped-mount-loads-its-rows-and-disposal-stops-them
  (let* ((root (host:make-context))
         (scope (create-scope root (list :mount-test)))
         (mount (mount-preset (scope-ctx scope) "p"
                              (vector (list :name "native-mount-probe"))))
         (tree (preset-mount-tree mount)))
    (is (string= "p" (preset-mount-preset-id mount)))
    (is (= 1 (length (host:tree-entries tree))))
    (is (null (row-audit-failed (audit-rows tree))))
    (scope-dispose scope)
    (is (every (lambda (entry)
                 (eq :disposed (host:fiber-state (host:entry-fiber entry))))
               (host:tree-entries tree)))))

(test a-mount-rejects-a-row-that-never-starts
  (let* ((root (host:make-context))
         (scope (create-scope root (list :mount-failure))))
    (is (search "NO-SUCH-PLUGIN"
                (handler-case
                    (progn (mount-preset (scope-ctx scope) "p"
                                         (vector (list :name "no-such-plugin")))
                           "")
                  (error (condition) (mount-detail condition)))))))

;;; ---------------------------------------------------------------------------
;;; The registry service
;;; ---------------------------------------------------------------------------

(defun registry-with-owner (policy &rest configs)
  "A registry over a fresh owner context, with CONFIGS registered."
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry :owner owner :policy policy)))
    (dolist (config configs)
      (agent-preset-registry-register registry config :context owner))
    registry))

(defun preset-config (&key (id "a") order name plugins)
  (append (list :id id :name name :order order :plugins
                (or plugins (vector (list :name "native-mount-probe"))))))

(test registering-refuses-an-empty-or-duplicate-identity
  (let ((registry (make-agent-preset-registry
                   :owner (host:make-context)
                   :policy (make-agent-preset-policy :default "a"))))
    (signals error (agent-preset-registry-register registry (preset-config :id "")))
    (agent-preset-registry-register registry (preset-config :id "a"))
    (signals error (agent-preset-registry-register registry (preset-config :id "a")))))

(test registration-activates-and-a-broken-definition-stays-visible
  ;; A good definition mounts; a broken one stays visible with its diagnostic.
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "good")))
         (unregister (agent-preset-registry-register
                      registry (preset-config :id "good") :context owner)))
    (is (null (agent-preset-definition-broken
               (agent-preset-registry-definition registry "good"))))
    (let ((rows (agent-preset-registry-rows registry)))
      (is (equal '("good") (mapcar #'agent-preset-id rows))))
    ;; Retention works for the mounted revision and refuses a missing one.
    (let ((generation (agent-preset-registry-retain registry "good")))
      (is (string= "good" (preset-mount-preset-id (generation-mount generation))))
      (agent-preset-registry-release registry generation))
    (handler-case
        (progn (agent-preset-registry-retain registry "missing") (is nil "expected a refusal"))
      (agent-preset-error (condition)
        (is (string= "agent-preset/not-found" (agent-preset-error-code condition)))))
    (funcall unregister))
  ;; A malformed declaration is registered and broken.
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "bad")))
         (unregister (agent-preset-registry-register
                      registry (preset-config :id "bad" :plugins "not a list") :context owner)))
    (let* ((row (first (agent-preset-registry-rows registry))))
      (is (string= "bad" (agent-preset-id row)))
      (is (string= "the composition must be a top-level list of plugin rows"
                   (agent-preset-broken row))))
    (handler-case
        (progn (agent-preset-registry-retain registry "bad") (is nil "expected a refusal"))
      (agent-preset-error (condition)
        (is (string= "agent-preset/invalid" (agent-preset-error-code condition)))))
    (funcall unregister))
  ;; Registering without any mountable context still records the declaration.
  (let ((registry (make-agent-preset-registry
                   :owner nil
                   :policy (make-agent-preset-policy :default "a"))))
    (agent-preset-registry-register registry (preset-config :id "a"))
    (let ((row (first (agent-preset-registry-rows registry))))
      (is (search "mounting requires a scope" (agent-preset-broken row))))))

(test unregistration-retires-a-revision-and-releases-its-scope
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "a")))
         (unregister (agent-preset-registry-register
                      registry (preset-config :id "a" :plugins (vector (list :name "native-mount-probe")))
                      :context owner))
         (generation (agent-preset-definition-generation
                      (agent-preset-registry-definition registry "a"))))
    (is (= 1 (length (agent-preset-registry-rows registry))))
    (funcall unregister)
    (funcall unregister)
    (is (null (agent-preset-registry-rows registry)))
    (is (null (generation-scope generation)))
    ;; The retained host tree keeps its entry records; disposal is visible on
    ;; each entry's fiber.
    (is (every (lambda (entry)
                 (eq :disposed (host:fiber-state (host:entry-fiber entry))))
               (host:tree-entries (preset-mount-tree (generation-mount generation)))))))

(test a-retained-revision-outlives-unregistration-until-released
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "a"))))
    (agent-preset-registry-register registry (preset-config :id "a" :plugins (vector (list :name "native-mount-probe")))
                                    :context owner)
    (let ((generation (agent-preset-registry-retain registry "a")))
      (is (= 1 (generation-users generation)))
      (agent-preset-registry-unregister registry "a")
      ;; Retired while a reader holds it: the scope stays.
      (is (not (null (generation-scope generation))))
      (agent-preset-registry-release registry generation)
      (is (zerop (generation-users generation)))
      (is (null (generation-scope generation))))))

(test the-composition-inventory-reads-live-or-declared-rows
  (let* ((registry (registry-with-owner
                    (make-agent-preset-policy :default "a")
                    (preset-config :id "a" :plugins (vector (list :name "native-mount-probe")))
                    (preset-config :id "b"
                                   :plugins (vector (list :name "no-such-plugin")
                                                    (list :name "no-such-plugin"))))))
    (let* ((inventory (agent-preset-registry-composition-inventory registry))
           (active (aref inventory 0))
           (broken (aref inventory 1)))
      (is (= 2 (length inventory)))
      (is (string= "a" (agent-preset-composition-id active)))
      (is (eq t (getf active :is-default)))
      (is (null (agent-preset-composition-broken active)))
      (is (= 1 (length (agent-preset-composition-rows active))))
      ;; The broken declaration answers its declared rows instead of live ones.
      (is (string= "b" (agent-preset-composition-id broken)))
      (is (eq nil (getf broken :is-default)))
      (is (stringp (agent-preset-composition-broken broken)))
      (is (= 2 (length (agent-preset-composition-rows broken))))
      ;; A declaration that never mounted answers its declared rows too.
      (let* ((unmounted (make-agent-preset-registry
                         :owner nil :policy (make-agent-preset-policy :default "c"))))
        (agent-preset-registry-register unmounted
                                        (preset-config :id "c"
                                                       :plugins (vector (list :name "native-mount-probe"))))
        (is (= 1 (length (agent-preset-composition-rows
                          (aref (agent-preset-registry-composition-inventory unmounted) 0)))))))))

;;; ---------------------------------------------------------------------------
;;; Selection
;;; ---------------------------------------------------------------------------

(test a-started-session-refuses-a-selection
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "a")))
         (session (session-create "preset-select-locked")))
    (agent-preset-registry-register registry (preset-config :id "a") :context owner)
    (dolist (boundary (list (list :open-turn-start-seq 0 :last-turn 1)
                            (list :open-turn-start-seq nil :last-turn 1)
                            (list :open-turn-start-seq 3 :last-turn 0)))
      (handler-case
          (progn (agent-preset-registry-select registry session "a" :boundary boundary)
                 (is nil "expected a refusal"))
        (agent-preset-error (condition)
          (is (string= "agent-preset/locked" (agent-preset-error-code condition))))))))

(test a-blank-session-commits-the-selection-to-its-log
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "a")))
         (session (session-create "preset-select-blank")))
    (agent-preset-registry-register registry (preset-config :id "a") :context owner)
    (is (string= "a" (agent-preset-registry-select registry session "a"
                                                   :boundary (list :open-turn-start-seq nil
                                                                   :last-turn 0))))
    (let ((selected (find :agent-preset/selected (session-events session 0 nil :decode nil)
                          :key #'event-type)))
      (is (not (null selected)))
      (is (string= "a" (getf (event-data selected) :agent-preset))))
    ;; An unknown identity is refused before anything is appended.
    (handler-case
        (progn (agent-preset-registry-select registry session "missing"
                                             :boundary (list :open-turn-start-seq nil :last-turn 0))
               (is nil "expected a refusal"))
      (agent-preset-error (condition)
        (is (string= "agent-preset/not-found" (agent-preset-error-code condition)))))))

;;; ---------------------------------------------------------------------------
;;; The durable projection
;;; ---------------------------------------------------------------------------

(defun mounted-projection-fixture ()
  "Mount session projections and the native registry, answering both.

Answers (VALUES OWNER REGISTRY PROJECTIONS).  The registry is mounted through the
native host with the session-projection registry as a constructor argument, so
the `agentPreset' unit is registered by ACTIVATE exactly as a deployment would."
  (let* ((owner (host:make-context)))
    (mount-native-session-projection owner)
    (let* ((projections (projections-of owner))
           (registry (mount-registry owner
                                     :configuration (list :default "standard")
                                     :projections projections)))
      (values owner registry projections))))

(test the-registry-registers-the-agent-preset-projection
  (multiple-value-bind (owner registry projections) (mounted-projection-fixture)
    (declare (ignore registry))
    (let ((session (session-create "preset-projection"
                                   :header (list :version 5 :id "preset-projection"
                                                 :created-at 1 :is-seeded nil
                                                 :delegation-depth 0
                                                 :agent-preset "standard"))))
      (declare (ignore owner))
      (is (string= "standard"
                   (session-projection-registry-state-of projections session "agentPreset")))
      ;; A committed selection advances the projection.
      (session-append session :agent-preset/selected (list :agent-preset "ptc"))
      (is (string= "ptc"
                   (session-projection-registry-state-of projections session "agentPreset"))))))

;;; ---------------------------------------------------------------------------
;;; Agent bindings
;;; ---------------------------------------------------------------------------

(test an-agent-context-binds-to-a-retained-revision
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "a"))))
    (agent-preset-registry-register registry (preset-config :id "a"
                                                           :plugins (vector (list :name "native-mount-probe")))
                                    :context owner)
    (let* ((agent-scope (create-scope owner (list :agent-binding)))
           (agent-ctx (scope-ctx agent-scope)))
      (is (string= "a" (agent-preset-registry-mount registry agent-ctx)))
      (is (string= "a" (agent-preset-registry-composed-preset registry agent-ctx)))
      (is (not (null (agent-preset-registry-generation-for registry agent-ctx))))
      ;; Disposing the Agent scope releases its binding record.
      (let ((key (scope-of agent-ctx)))
        (is (not (null (gethash key (agent-preset-registry-bindings registry)))))
        (scope-dispose agent-scope)
        (is (null (gethash key (agent-preset-registry-bindings registry))))))))

(test a-child-joins-the-exact-revision-its-parent-retains
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "a"))))
    (agent-preset-registry-register registry (preset-config :id "a"
                                                           :plugins (vector (list :name "native-mount-probe")))
                                    :context owner)
    (let ((parent-scope (create-scope owner (list :parent-binding)))
          (child-scope (create-scope owner (list :child-binding))))
      (agent-preset-registry-mount registry (scope-ctx parent-scope))
      (is (string= "a" (agent-preset-registry-compose-from
                        registry (scope-ctx child-scope) (scope-ctx parent-scope))))
      (is (string= "a" (agent-preset-registry-composed-preset
                        registry (scope-ctx child-scope))))
      ;; A child scope may join only once.
      (let ((refused nil))
        (handler-case
            (agent-preset-registry-compose-from
             registry (scope-ctx child-scope) (scope-ctx parent-scope))
          (error () (setf refused t)))
        (is (not (null refused))))
      (scope-dispose parent-scope)
      (scope-dispose child-scope))))

(test a-preset-free-parent-inherits-nothing
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "a"))))
    (let ((parent-scope (create-scope owner (list :free-parent)))
          (child-scope (create-scope owner (list :free-child))))
      (is (null (agent-preset-registry-compose-from
                 registry (scope-ctx child-scope) (scope-ctx parent-scope))))
      (is (null (agent-preset-registry-composed-preset
                 registry (scope-ctx child-scope))))
      (scope-dispose parent-scope)
      (scope-dispose child-scope))))

;;; ---------------------------------------------------------------------------
;;; The mounted service
;;; ---------------------------------------------------------------------------

(test the-registry-mounts-as-the-agent-presets-service
  (let* ((owner (host:make-context)))
    (mount-native-session-projection owner)
    (let* ((projections (projections-of owner)))
      (multiple-value-bind (service fiber)
          (mount-registry owner :configuration (list :default "standard")
                                :projections projections)
        (is (not (null fiber)))
        (is (eq :active (host:fiber-state fiber)))
        (is (eq service (host-service owner +agent-presets-service-name+)))
        (is (typep service 'agent-preset-registry))
        (is (string= "standard"
                     (agent-preset-default-id (agent-preset-registry-policy service))))
        ;; The mounted service registers the durable projection like a cold reader.
        (let ((session (session-create "service-projection"
                                       :header (list :version 5 :id "service-projection"
                                                     :created-at 1 :is-seeded nil
                                                     :delegation-depth 0
                                                     :agent-preset "standard"))))
          (is (string= "standard"
                       (session-projection-registry-state-of
                        projections session "agentPreset"))))))))

(test the-service-refuses-a-config-without-a-deployment-default
  ;; The service validates its configuration before registration, so an unusable
  ;; row fails construction and nothing is published under the consumer key.
  (dolist (config (list (list) (list :default "")))
    (let* ((owner (host:make-context))
           (condition
             (handler-case
                 (progn (make-agent-presets-service :context owner
                                                    :configuration config)
                        nil)
               (error (cause) cause))))
      (is (not (null condition)))
      (is (typep condition 'validation-error))
      (is (null (host-service owner +agent-presets-service-name+ :errorp nil))))))

(test an-unscoped-context-can-still-mount-a-revision
  ;; This port's Agent contexts carry no scope tag, so a binding records the
  ;; context itself; the revision and its composition are otherwise unchanged.
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "a")))
         (agent-ctx (host:context-extend owner)))
    (agent-preset-registry-register registry (preset-config :id "a"
                                                           :plugins (vector (list :name "native-mount-probe")))
                                    :context owner)
    (is (null (scope-of agent-ctx)))
    (is (string= "a" (agent-preset-registry-mount registry agent-ctx)))
    (is (string= "a" (agent-preset-registry-composed-preset registry agent-ctx)))
    (let ((child-ctx (host:context-extend agent-ctx)))
      (is (string= "a" (agent-preset-registry-compose-from
                        registry child-ctx agent-ctx)))
      (is (string= "a" (agent-preset-registry-composed-preset registry child-ctx))))))

(test selection-reads-the-turn-boundary-from-the-projections
  ;; A committed turn fixes the composition; select reads that through the
  ;; projection registry, not through a caller-threaded boundary.
  (let* ((owner (host:make-context))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "a"))))
    (mount-native-session-projection owner)
    (let* ((projections (projections-of owner))
           (session (session-create "preset-locked-projection")))
      (session-projection-registry-register projections owner
                                            +turn-boundary-projection-definition+)
      (agent-preset-registry-register registry (preset-config :id "a") :context owner)
      ;; Blank: the selection commits and is announced.
      (is (string= "a" (agent-preset-registry-select
                        registry session "a" :projections projections)))
      (session-append session :turn/start (list :turn 1))
      (session-append session :turn/end (list))
      (handler-case
          (progn (agent-preset-registry-select
                  registry session "a" :projections projections)
                 (is nil "expected a refusal"))
        (agent-preset-error (condition)
          (is (string= "agent-preset/locked" (agent-preset-error-code condition))))))))

(test a-selection-identical-to-the-running-revision-is-not-reappended
  (multiple-value-bind (owner registry projections) (mounted-projection-fixture)
    (let* ((agent-ctx (host:context-extend owner))
           (session (session-create "preset-same")))
      (agent-preset-registry-register
       registry (preset-config :id "a" :plugins (vector (list :name "native-mount-probe")))
       :context owner)
      (agent-preset-registry-mount registry agent-ctx "a")
      (session-append session :agent-preset/selected (list :agent-preset "a"))
      (is (string= "a" (agent-preset-registry-select
                        registry session "a" :projections projections :ctx agent-ctx)))
      ;; Nothing is appended twice.
      (is (= 1 (count :agent-preset/selected (session-events session 0 nil :decode nil)
                      :key #'event-type))))))

(test a-committed-selection-is-announced-on-the-hosting-context
  (let* ((owner (host:make-context)))
    (mount-registry owner :configuration (list :default "a"))
    (let ((session (session-create "preset-announced"))
          (announced '()))
      (host:context-on owner 'agent-preset/selected
                         (lambda (session-id agent-preset)
                           (push (cons session-id agent-preset) announced)))
      (host:context-emit owner 'session/event
                           session (list :type :agent-preset/selected :seq 1 :time 0
                                         :data (list :agent-preset "focused")))
      (is (equal '(("preset-announced" . "focused")) announced)))))

;;; ---------------------------------------------------------------------------
;;; Preset isolation
;;; ---------------------------------------------------------------------------
;;; A host group realm is opaque, so a preset row's provision stays inside the
;;; preset's scope.  The earlier port mounted a Cordis tree and detected a
;;; provider that leaked into the root realm by reading the reflected store; the
;;; host makes that leak unreachable, which is what this test pins instead.

(eikonal.harness.native.service:define-service native-leaky-service-probe () ())

(defmethod eikonal.harness.native.service:activate
    ((service native-leaky-service-probe))
  (host:context-provide (eikonal.harness.native.service:service-owner service)
                        'leaky-service 42)
  service)

(host:define-hosted-service native-leaky-service-probe (host config))

(test a-preset-row-provision-stays-inside-the-preset-scope
  (let* ((owner (host:make-context))
         (scope (create-scope owner (list :preset-isolation)))
         (registry (make-agent-preset-registry
                    :owner owner
                    :policy (make-agent-preset-policy :default "isolated"))))
    (agent-preset-registry-register
     registry (preset-config :id "isolated"
                             :plugins (vector (list :name "native-leaky-service-probe")))
     :context owner)
    (let* ((definition (agent-preset-registry-definition registry "isolated"))
           (generation (agent-preset-definition-generation definition))
           (mount-ctx (scope-ctx (generation-scope generation))))
      (is (null (agent-preset-definition-broken definition)))
      (is (not (null generation)))
      ;; The row's provision is visible inside the preset's mount scope but not
      ;; in the root realm above it.
      (is (eql 42 (host:context-get mount-ctx 'leaky-service :strict nil)))
      (is (null (host:context-get owner 'leaky-service :strict nil)))
      (is (null (host:context-get (scope-ctx scope) 'leaky-service :strict nil))))))

(test admission-runs-before-the-subtree-mounts
  (let* ((root (host:make-context))
         (scope (create-scope root (list :mount-admission)))
         (seen '())
         (warnings '())
         (mount (mount-preset
                 (scope-ctx scope) "p"
                 (vector (list :id "row" :name "native-mount-probe"))
                 :admission (lambda (rows report)
                              (setf seen rows)
                              (funcall report (first rows) "not compatible")
                              ;; Deny the row by marking it disabled, as the policy does.
                              (values (list (append (copy-list (first rows))
                                                    (list :disabled t)))
                                      t))
                 :warn (lambda (message) (push message warnings)))))
    (is (= 1 (length seen)))
    (is (equal "row" (getf (first seen) :id)))
    ;; The denied row mounted disabled, which the audit reads as inactive.
    (is (null (row-audit-failed (audit-rows (preset-mount-tree mount)))))
    (is (= 1 (length (host:tree-entries (preset-mount-tree mount)))))
    (is (= 1 (length warnings)))
    (is (search "row \"row\" denied" (first warnings)))))
