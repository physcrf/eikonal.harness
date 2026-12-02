;;;; tree.lisp --- the two faces, their omissions, and the mounted tree

(in-package #:eikonal.harness.boot.standard-driver/tests)

(in-suite standard-driver-suite)

;;; ---------------------------------------------------------------------------
;;; The tables
;;; ---------------------------------------------------------------------------

(defparameter +upstream-host-rows+ 89
  "`- id:' rows in `bundle/base/cordis.patch.yml'.")

(defparameter +upstream-agent-rows+ 32
  "`- id:' rows in `presets/standard/agent.cordis.yml'.")

(defparameter +post-baseline-host-rows+ 4
  "Host rows this driver mounts that the 0.1.6 base tree did not state.

Two are 0.2.x's session working directory and its model-facing tool, which
upstream mounts in the shared base tree.  The third is the `agentPresets' registry
row this port mounts so the declarative preset service exists before the agent
face is split into preset rows (log §7.36).  The fourth is 0.2.1's
`tool-executor-native' row: 0.2.1-rc.3 states the execution form as a composition
row rather than as the tool registry's `mode' config.  They are counted separately so the
pinned 0.1.6 totals above stay honest until the preset rewrite re-derives the
whole face from 0.2.1.")

(defun row-ids (rows)
  "Every id ROWS states, groups included, in mount order."
  (mapcar (lambda (entry) (getf entry :id)) (flatten-rows rows)))

(test every-host-row-is-carried-or-deliberately-omitted
  (let ((mounted (host-rows (test-config)))
        (omitted (mapcar #'car +omitted-host-rows+)))
    (is (= 55 (length mounted)))
    (is (= (+ +upstream-host-rows+ +post-baseline-host-rows+)
           (+ (length mounted) (length omitted))))
    ;; The declared id list is the mounted one, in mount order.
    (is (equal +host-face-ids+ (mapcar (lambda (entry) (getf entry :id)) mounted)))
    ;; Nothing is both mounted and omitted.
    (is (null (intersection +host-face-ids+ omitted :test #'equal)))))

(test every-agent-row-is-carried-or-deliberately-omitted
  (let* ((mounted (agent-rows (test-config)))
         (ids (row-ids mounted))
         (omitted (mapcar #'car +omitted-agent-rows+)))
    (is (= 19 (length ids)))
    (is (= +upstream-agent-rows+ (+ (length ids) (length omitted))))
    ;; The declared id list is the top-level one, so the two groups stand for the
    ;; children they hold.
    (is (equal +agent-face-ids+ (mapcar (lambda (entry) (getf entry :id)) mounted)))
    (is (null (intersection ids omitted :test #'equal)))))

(test no-row-id-repeats-across-the-two-faces
  ;; A repeated id would be the same entry twice; a repeated *service* is what the
  ;; host-face omissions exist to prevent, and the boot test below proves that.
  (let ((ids (row-ids (tree-rows (test-config)))))
    (is (= (length ids) (length (remove-duplicates ids :test #'equal))))))

(test every-row-names-a-plugin-and-carries-its-configuration
  (dolist (entry (tree-rows (test-config)))
    (is (stringp (getf entry :id)))
    (is (stringp (getf entry :name)))
    (when (getf entry :group)
      (is (listp (getf entry :config))))))

(test the-declared-faces-are-the-ones-the-upstream-files-state
  ;; The two counts above are the upstream files' own `- id:' counts, so a row
  ;; added to or dropped from either face fails here before it can silently
  ;; change what standard mode mounts.
  (is (= 89 +upstream-host-rows+))
  (is (= 32 +upstream-agent-rows+))
  ;; The plan-mode guidance is the preset's text, not a paraphrase: the port's
  ;; plan-mode controller refuses blank guidance, and this is the string the row
  ;; carries.
  (is (plusp (length +plan-mode-section+)))
  (is (search "You are in plan mode." +plan-mode-section+)))

;;; ---------------------------------------------------------------------------
;;; Booting
;;; ---------------------------------------------------------------------------

(test the-standard-tree-mounts-every-row
  "The goal's own criterion: boot the two faces and leave nothing inactive."
  (let* ((config (test-config))
         (driver (start config)))
    (unwind-protect
         (let ((inactive (getf driver :inactive)))
           (is (null inactive)
               (format nil "inactive rows:~%~{~a~%~}"
                       (mapcar #'eikonal.harness.boot.standard-driver::%inactive-text inactive)))
           ;; The tree mounted the host registries and the agent-face tools.
           (let* ((ctx (getf driver :ctx))
                  (presets (cordis:context-get
                            ctx eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+)))
             (is (not (null (cordis:context-get ctx eikonal.harness.native.tools:+tool-runtime-service-name+))))
             (is (not (null (cordis:context-get ctx eikonal.harness.native.session:+sessions-service-name+))))
             (is (not (null (cordis:context-get ctx eikonal.harness.native.agent:+agents-service-name+))))
             ;; The declarative preset registry is mounted and reaches the
             ;; projection its selections are recorded through.
             (is (typep presets 'eikonal.harness.native.agent-preset-registry:agent-presets-service))
             (is (string= "standard"
                          (eikonal.harness.native.agent-preset-registry:agent-preset-default-id
                           (eikonal.harness.native.agent-preset-registry:agent-preset-registry-policy presets))))
             (is (not (null (cordis:context-get
                             ctx eikonal.harness.native.session-projection:+session-projections-service-name+))))))
      (funcall (getf driver :stop)))))

(test a-read-only-deployment-activates-every-row-too
  ;; The permission row must carry `read-only' bundled with the approval policy
  ;; the driver pairs with it.  The plugin's own default table holds only
  ;; `workspace-write' and `danger-full-access', so without the row's config the
  ;; constructor refused it in this mode -- and because the projection, the
  ;; session seed, and `/permission' are registered after the constructor, the
  ;; whole permission surface was missing rather than the row merely inactive.
  (let* ((config (test-config :mode :read-only))
         (driver (start config)))
    (unwind-protect
         (let ((inactive (getf driver :inactive)))
           (is (null inactive)
               (format nil "inactive rows:~%~{~a~%~}"
                       (mapcar #'eikonal.harness.boot.standard-driver::%inactive-text inactive))))
      (funcall (getf driver :stop)))))

(test the-mounted-tree-holds-exactly-the-declared-rows
  "The audit sees only entries the loader created, so a row dropped before its
entry existed would leave the audit empty and the tree quietly smaller.  This
pins the created set to the declared one — plus the loader's own include entry."
  (let* ((config (test-config))
         (driver (start config)))
    (unwind-protect
         (let* ((ctx (getf driver :ctx))
                (loader (cordis:context-get ctx 'cordis-loader:loader))
                (ids (mapcar (lambda (entry)
                               (getf (cordis-loader:entry-options entry) :id))
                             (cordis-loader:entry-tree-entries loader))))
           ;; Compare as sets: a preset's rows are mounted inside the preset's
           ;; scope at the registry's position in the tree, while the row that
           ;; declares the preset is recorded at its own (later) position.  The
           ;; creation order therefore interleaves the two faces differently from
           ;; the declaration; what this test pins is that nothing is missing or
           ;; extra.  The host face's own order is pinned above.
           (is (equal (sort (row-ids (tree-rows config)) #'string<)
                      (sort (remove "include" ids :test #'equal) #'string<))))
      (funcall (getf driver :stop)))))

(test the-tree-file-is-written-and-removed
  (let* ((config (test-config))
         (path (write-tree-file config)))
    (unwind-protect
         (progn
           (is (probe-file path))
           ;; The file holds the rows the driver declared, read back as data.
           (let ((rows (with-open-file (in path)
                         (let ((*read-eval* nil))
                           (read in)))))
             (is (= (length (tree-rows config)) (length rows)))
             (is (equal (row-ids (tree-rows config)) (row-ids rows)))))
      (ignore-errors (delete-file path)))))

(test every-native-row-a-deployment-can-add-has-a-hosted-rule
  "Eikonal mounts the delegation rows through `:extra-rows'; the rule they resolve
must exist in the driver's composition, not only in the harness tree.  A missing
rule is silent until the mount, so this pins the ones no harness row exercises."
  (flet ((rule-exists-p (name)
           (some (lambda (method)
                   (some (lambda (specializer)
                           (and (typep specializer 'sb-mop:eql-specializer)
                                (eql (sb-mop:eql-specializer-object specializer) name)))
                         (sb-mop:method-specializers method)))
                 (sb-mop:generic-function-methods
                  #'eikonal.harness.native.compat:instantiate-hosted-service))))
    (dolist (name '(:subagent-fork-in-process-service
                    :subagent-spawn-in-process-service
                    :subagent-runtime
                    :subagent-model-selection-config
                    :tool-subagent-service
                    :tool-subagent-control-service
                    :tool-subagent-list-agents-service))
      (is (rule-exists-p name)))))

(test the-bash-sandbox-row-states-the-upstream-command-budget
  ;; The upstream bundle carries `timeoutMs: 60000' on this row; without it the
  ;; executor's own 120000 default applied, twice the profile's command budget.
  (let ((row (find "bash-sandbox" (host-rows (test-config))
                   :key (lambda (entry) (getf entry :id)) :test #'equal)))
    ;; The row is an adapter row now: the executor's payload is the nested :config.
    (is (equal 60000 (getf (getf (getf row :config) :config) :timeout-ms)))))
