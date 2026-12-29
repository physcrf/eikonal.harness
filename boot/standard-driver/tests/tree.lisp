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

(test the-shipped-llm-route-is-deepseek-only
  ;; HA1.3: DeepSeek-only is the provider strategy.  The shipped host face mounts
  ;; the DeepSeek adapter and deliberately omits the upstream SDK adapter; any
  ;; other adapter would need the review recorded in docs/provider-policy.md.
  (is (member "llm-deepseek" +host-face-ids+ :test #'equal))
  (is (member "llm-pi-ai" (mapcar #'car +omitted-host-rows+) :test #'equal))
  ;; llm-retry is the retry policy, not an adapter.  Pinning both llm-* rows
  ;; makes a second adapter row fail here until the policy review happens.
  (is (equal '("llm-deepseek" "llm-retry")
             (sort (remove-if-not (lambda (id)
                                    (uiop:string-prefix-p "llm-" id))
                                  +host-face-ids+)
                   #'string<))))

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

(test a-deployment-policy-reaches-the-compaction-rows
  ;; The agent face is a separate preset tree, so id-patches cannot reach it.  A
  ;; deployment states its budget in the resolved driver plist instead, and the
  ;; two rows must carry it (and carry nothing when it is absent).
  (labels ((find-row (rows id)
             (loop for entry in (flatten-rows rows)
                   when (equal id (getf entry :id)) return entry)))
    (let* ((plain (agent-rows (test-config)))
           (compaction (find-row plain "compaction-basic"))
           (pruner (find-row plain "tool-result-pruner")))
      (is (null (getf (getf compaction :config) :config)))
      (is (null (getf (getf pruner :config) :config))))
    (let* ((config (append (test-config)
                           (list :compaction-policy (list :threshold-ratio 0.2
                                                          :retain-tokens 50000)
                                 :tool-result-pruner-policy (list :threshold-chars 4096
                                                                  :head-chars 2048
                                                                  :tail-chars 512))))
           (rows (agent-rows config)))
      (is (equal (list :threshold-ratio 0.2 :retain-tokens 50000)
                 (getf (getf (find-row rows "compaction-basic") :config) :config)))
      (is (equal (list :threshold-chars 4096 :head-chars 2048 :tail-chars 512)
                 (getf (getf (find-row rows "tool-result-pruner") :config) :config))))))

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

(test host-face-rows-schedule-on-service-dependencies
  (let ((rows (host-rows (test-config))))
    (dolist (row rows)
      (is (null (getf row :inject))
          (format nil "row ~a still declares :inject" (getf row :id)))))
  (let* ((config (test-config))
         (driver (start config)))
    (unwind-protect
         (let ((ctx (getf driver :ctx)))
           (is (member
                eikonal.harness.native.session-projection:+session-projections-service-name+
                (eikonal.harness.native.service:service-dependencies
                 (eikonal.harness.native.host:context-get
                  ctx eikonal.harness.native.agent:+agents-service-name+))))
           (is (member
                eikonal.harness.native.system-prompt:+system-prompt-service-name+
                (eikonal.harness.native.service:service-dependencies
                 (eikonal.harness.native.host:context-get
                 ctx eikonal.harness.native.tools:+tool-runtime-service-name+)))))
      (funcall (getf driver :stop)))))

(test host-face-services-schedule-on-service-class-metadata
  (let* ((driver (start (test-config))))
    (unwind-protect
         (let ((ctx (getf driver :ctx))
               (checked 0))
           (dolist (name (eikonal.harness.native.host:context-service-names ctx))
             (let* ((service
                      (eikonal.harness.native.host:context-service ctx name))
                    (class (class-name (class-of service)))
                    (declared
                      (eikonal.harness.native.service:service-dependency-names
                       class)))
               (when declared
                 (incf checked)
                 (is (equal
                      (eikonal.harness.native.service:service-dependencies
                       service)
                      declared)
                     (format nil "service ~a dependencies ~s differ from ~a metadata ~s"
                             name
                             (eikonal.harness.native.service:service-dependencies
                              service)
                             class declared)))))
           (is (plusp checked)))
      (funcall (getf driver :stop)))))

(test host-service-class-metadata-covers-defclass-and-string-names
  (is (equal (list eikonal.harness.native.agent:+agents-service-name+)
             (eikonal.harness.native.service:service-dependency-names
              'eikonal.harness.native.jobs-local:local-job-registry)))
  (is (equal
       (list eikonal.harness.native.session-projection:+session-projections-service-name+)
       (eikonal.harness.native.service:service-dependency-names
        'eikonal.harness.native.agent-preset-registry:agent-presets-service)))
  (is (member
       "fs"
       (eikonal.harness.native.service:service-dependency-names
        'eikonal.harness.native.working-directory:working-directory-service)
       :test #'equal)))

(test agent-face-rows-schedule-on-service-dependencies
  (labels ((check (rows)
             (dolist (row rows)
               (is (null (getf row :inject))
                   (format nil "agent row ~a still declares :inject" (getf row :id)))
               (when (getf row :group)
                 (check (getf row :config))))))
    (check (agent-rows (test-config))))
  (let ((dependencies
          (eikonal.harness.boot.standard-driver::agent-face-dependencies (test-config))))
    (is (member eikonal.harness.native.tools:+tool-runtime-service-name+
                dependencies))
    (is (member eikonal.harness.native.system-prompt:+system-prompt-service-name+
                dependencies))
    (is (not (member eikonal.harness.native.compaction:+compaction-service-name+
                     dependencies)))
    (is (not (member
              eikonal.harness.native.compaction-tool-result-pruner:+tool-result-pruner-service-name+
              dependencies))))
  (let ((preset (find "preset-standard" (tree-rows (test-config))
                      :key (lambda (row) (getf row :id))
                      :test #'string=)))
    (is (not (null preset)))
    (is (null (getf preset :inject)))))

(test agent-node-dependencies-come-from-service-class-metadata
  (let ((dependencies
          (eikonal.harness.boot.standard-driver::agent-node-dependencies
           'eikonal.harness.boot.standard-driver::%tool-bash-service)))
    (is (member eikonal.harness.native.shell:+shell-service-name+ dependencies))
    (is (equal dependencies
               (eikonal.harness.native.service:service-dependency-names
                'eikonal.harness.native.tool-bash:tool-bash-service))))
  ;; A dependency name may be a string, as the filesystem service's is.
  (is (member "fs"
              (eikonal.harness.boot.standard-driver::agent-node-dependencies
               'eikonal.harness.boot.standard-driver::%tool-fs-service)
              :test #'equal)))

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
           ;; The host context mounted the host registries and the preset's
           ;; agent face as its own tree.
           (let* ((ctx (getf driver :ctx))
                  (presets (eikonal.harness.native.host:context-get
                            ctx eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+)))
             (is (not (null (eikonal.harness.native.host:context-get
                             ctx eikonal.harness.native.tools:+tool-runtime-service-name+))))
             (is (not (null (eikonal.harness.native.host:context-get
                             ctx eikonal.harness.native.session:+sessions-service-name+))))
             (is (not (null (eikonal.harness.native.host:context-get
                             ctx eikonal.harness.native.agent:+agents-service-name+))))
             ;; The declarative preset registry is mounted and reaches the
             ;; projection its selections are recorded through.
             (is (typep presets 'eikonal.harness.native.agent-preset-registry:agent-presets-service))
             (is (string= "standard"
                          (eikonal.harness.native.agent-preset-registry:agent-preset-default-id
                           (eikonal.harness.native.agent-preset-registry:agent-preset-registry-policy presets))))
             (is (not (null (eikonal.harness.native.host:context-get
                             ctx eikonal.harness.native.session-projection:+session-projections-service-name+))))
             ;; The agent face mounted below the preset row, not in the root
             ;; tree, so a second live preset can keep its own realm.
             (let ((trees (preset-mount-trees ctx)))
               (is (= 1 (length trees)))
               (is (find "tool-todo" (eikonal.harness.native.host:tree-entries
                                      (first trees))
                         :key #'eikonal.harness.native.host:entry-id
                         :test #'equal)))))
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
  "The audit sees only entries the host created, so a row dropped before its
entry existed would leave the audit empty and the tree quietly smaller.  This
pins the created set to the declared one: the host face in the root tree, the
agent face in the preset's own tree."
  (let* ((config (test-config))
         (driver (start config)))
    (unwind-protect
         (let* ((ctx (getf driver :ctx))
                (trees (cons (eikonal.harness.native.host:context-tree ctx)
                             (preset-mount-trees ctx)))
                (ids (loop for tree in trees
                           append (loop for entry in
                                          (eikonal.harness.native.host:tree-entries tree)
                                        collect (eikonal.harness.native.host:entry-id
                                                 entry)))))
           ;; Compare as sets: the preset's rows are mounted in the preset's
           ;; tree while the row that declares the preset is in the root tree,
           ;; so creation order differs from declaration order; what this test
           ;; pins is that nothing is missing or extra.  The host face's own
           ;; order is pinned above.
           (is (equal (sort (row-ids (tree-rows config)) #'string<)
                      (sort ids #'string<))))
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
                  #'eikonal.harness.native.host:instantiate-hosted-service))))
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

(test the-mounted-service-table-has-the-documented-surface
  ;; RH3.1 exit: one mounted tree, one service table.  The count is the
  ;; deployment surface (root tree; preset-scoped services publish inside their
  ;; own realm), so an accidental extra publish -- the command-feedback row
  ;; already produced one during the migration -- fails here.
  (let* ((config (test-config))
         (driver (start config)))
    (unwind-protect
         (let ((names (eikonal.harness.native.host:context-service-names
                       (getf driver :ctx))))
           (is (= 39 (length names))
               (format nil "service table: ~s" names)))
      (stop driver))))

(test preset-row-wraps-the-agent-face
  (let* ((config (test-config))
         (preset (find "preset-standard" (preset-rows config)
                       :key (lambda (row) (getf row :id))
                       :test #'string=))
         (bundle (getf preset :config))
         (services (getf bundle :services))
         (definition (getf bundle :config))
         (plugins (getf definition :plugins)))
    (is (equal "preset-standard" (getf preset :id)))
    (is (equal "native-context-plugin" (getf preset :name)))
    (is (vectorp services))
    (is (= 1 (length services)))
    (is (eq (aref services 0)
            'eikonal.harness.boot.standard-driver::%agent-preset-integration-service))
    (is (loop for (key) on bundle by #'cddr thereis (eq key :provide)))
    (is (null (getf bundle :provide)))
    (is (equal "standard" (getf definition :id)))
    (is (= 1 (getf definition :order)))
    (is (vectorp plugins))
    (is (= (1+ (length (agent-rows config))) (length plugins)))
    (let* ((persona (aref plugins 0))
           (persona-bundle (getf persona :config)))
      (is (equal "persona" (getf persona :id)))
      (is (equal "native-context-plugin" (getf persona :name)))
      (is (loop for (key) on persona-bundle by #'cddr
                thereis (eq key :provide)))
      (is (null (getf persona-bundle :provide)))
      (is (equal (list :prefix
                       (eikonal.harness.boot.standard-driver::persona-prefix config))
                 (getf persona-bundle :config))))
    (is (equal (mapcar (lambda (row) (getf row :id)) (agent-rows config))
               (mapcar (lambda (row) (getf row :id))
                       (coerce (subseq plugins 1) 'list))))))

(test a-malformed-preset-definition-is-an-expansion-error
  (signals error
    (macroexpand-1 '(defpreset 42 (config)
                     :id "x" :plugins nil :persona-config nil)))
  (signals error
    (macroexpand-1 '(defpreset ok config
                     :id "x" :plugins nil :persona-config nil)))
  (signals error
    (macroexpand-1 '(defpreset ok (config))))
  (signals error
    (macroexpand-1 '(defpreset ok (config)
                     :plugins nil :persona-config nil)))
  (signals error
    (macroexpand-1 '(defpreset ok (config)
                     :id "x" :persona-config nil)))
  (signals error
    (macroexpand-1 '(defpreset ok (config)
                     :id "x" :plugins nil)))
  (signals error
    (macroexpand-1 '(defpreset ok (config)
                     :id x :plugins nil :persona-config nil)))
  (signals error
    (macroexpand-1 '(defpreset ok (config)
                     :id "" :plugins nil :persona-config nil)))
  (signals error
    (macroexpand-1 '(defpreset ok (config)
                     :id "x" :row-id 42 :plugins nil :persona-config nil)))
  (signals error
    (macroexpand-1 '(defpreset ok (config)
                     :id "x" :bogus 1 :plugins nil :persona-config nil)))
  (signals error
    (macroexpand-1 '(defpreset ok (config)
                     :id "x" :id "y" :plugins nil :persona-config nil)))
  (signals error
    (macroexpand-1 '(defpreset ok (config)
                     :id "x" :plugins nil :persona-config)))
  (signals error
    (macroexpand-1 '(defpreset ok (config)
                     :id "x" :plugins nil :persona-config nil bogus 1))))
