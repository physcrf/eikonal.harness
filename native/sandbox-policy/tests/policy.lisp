;;;; policy.lisp --- the deployment default, per-session resolution, and the
;;;; request-time contribution
;;;;
;;;; Port of tests/policy.spec.ts, whose three describes are the three sections
;;;; below.  Its `it.each' over the three modes is one case here that walks the
;;;; vocabulary, which is the same three assemblies without three copies of the
;;;; setup.
;;;;
;;;; Two cases are this port's addition: one calls the legacy protocol spelling on
;;;; a native instance, and one calls the native spelling on a legacy instance.
;;;; Together they pin the two-way bridge the consumer wave depends on while the
;;;; tree row is still the source plugin.

(in-package #:eikonal.harness.native.sandbox-policy/tests)

(in-suite sandbox-policy-suite)

;;; ---------------------------------------------------------------------------
;;; The deployment default
;;; ---------------------------------------------------------------------------

(test defaults-to-read-only-under-the-process-cwd
  ;; The fail-safe default: a deployment that wants a workspace-writable agent
  ;; opts in explicitly.
  (let* ((ctx (mounted))
         (policy (policy-of ctx))
         (cwd (namestring (uiop:getcwd))))
    (is (eq :read-only (sandbox-policy-default-mode policy)))
    (is (string= (string-right-trim "/" cwd) (sandbox-policy-workspace-root policy)))
    ;; `process.cwd()' states no trailing separator, and the rendered text quotes
    ;; the root, so the spelling is part of the contract.
    (is (not (char= #\/ (char (sandbox-policy-workspace-root policy)
                             (1- (length (sandbox-policy-workspace-root policy)))))))))

(test preserves-an-absolute-execution-world-root-without-host-path-normalization
  ;; `..' and `.' survive: the enforcing provider resolves filesystem identity on
  ;; its own host, and this owner must not rewrite what it was handed.
  (let* ((ctx (mounted (list :mode :workspace-write
                             :workspace-root "/ws/../ws/./sub")))
         (policy (policy-of ctx)))
    (is (eq :workspace-write (sandbox-policy-default-mode policy)))
    (is (string= "/ws/../ws/./sub" (sandbox-policy-workspace-root policy)))))

(test rejects-a-relative-deployment-workspace-root-at-load
  (let ((ctx (make-context)))
    (mount-registry ctx)
    (is (signalled-with
         "sandbox-policy: workspace root must be an absolute execution-world path"
         (lambda ()
           (mount-native-sandbox-policy
            ctx (list :workspace-root "relative/workspace")))))
    ;; the root is resolved before anything is registered, so no half-mounted
    ;; service is left behind
    (is (null (policy-of ctx)))
    (fiber-dispose (context-fiber ctx))))

(test rejects-a-mode-outside-the-closed-vocabulary-at-load
  ;; Configuration validation runs before the first registration, and the policy
  ;; seam requires the projection registry to activate at all.
  (let ((ctx (make-context)))
    (mount-registry ctx)
    (is (signals-p (lambda ()
                     (mount-native-sandbox-policy ctx (list :mode :yolo)))))
    (is (null (policy-of ctx)))
    (fiber-dispose (context-fiber ctx))))

;;; ---------------------------------------------------------------------------
;;; Per-session resolution
;;; ---------------------------------------------------------------------------

(test resolves-the-deployment-policy-for-an-agentless-call
  (let* ((ctx (mounted (list :mode :workspace-write :workspace-root "/fallback")))
         (policy (policy-of ctx)))
    ;; no `:SESSION-ID' member rather than a null one: the original spreads the
    ;; key in conditionally
    (is (equal (list :mode :workspace-write :workspace-root "/fallback")
               (sandbox-policy-resolve policy)))))

(test resolves-each-session-mode-and-cwd-together-without-changing-the-fallback
  (let* ((ctx (mounted (list :mode :workspace-write :workspace-root "/fallback")))
         (policy (policy-of ctx))
         (first (new-session "sess-first" "/projects/first"))
         (second (new-session "sess-second" "/projects/second")))
    (set-sandbox-mode second :read-only)
    (is (equal (list :mode :workspace-write :workspace-root "/projects/first"
                     :session-id "sess-first")
               (sandbox-policy-resolve policy (list :session first))))
    (is (equal (list :mode :read-only :workspace-root "/projects/second"
                     :session-id "sess-second")
               (sandbox-policy-resolve policy (list :session second))))
    (is (null (sandbox-policy-override-of policy first)))
    (is (eq :read-only (sandbox-policy-override-of policy second)))
    (is (equal (list :mode :workspace-write :workspace-root "/fallback")
               (sandbox-policy-resolve policy)))))

(test preserves-symlink-sensitive-session-cwd-for-its-enforcing-provider
  ;; The cwd travels as the session recorded it, so a path through a link keeps
  ;; the lexical spelling the caller's workspace was named with.
  (let* ((root (make-scratch-dir))
         (lexical (merge-pathnames "lexical/" root))
         (physical (merge-pathnames "physical/" root))
         (child (merge-pathnames "child/" physical))
         (link (merge-pathnames "link" lexical)))
    (ensure-directories-exist (merge-pathnames "probe" lexical))
    (ensure-directories-exist (merge-pathnames "probe" child))
    (sb-posix:symlink (namestring child) (namestring link))
    (let* ((cwd (concatenate 'string (namestring link) ".."))
           (ctx (mounted (list :mode :workspace-write :workspace-root "/fallback")))
           (policy (policy-of ctx)))
      (is (equal (list :mode :workspace-write :workspace-root cwd
                       :session-id "sess-symlink-parent")
                 (sandbox-policy-resolve
                  policy
                  (list :session (new-session "sess-symlink-parent" cwd))))))))

(test lets-an-approved-mode-outrank-the-session-mode-while-retaining-its-root
  (let* ((ctx (mounted (list :workspace-root "/fallback")))
         (policy (policy-of ctx))
         (active (new-session "sess-approved" "/projects/approved")))
    (set-sandbox-mode active :read-only)
    (is (equal (list :mode :danger-full-access :workspace-root "/projects/approved"
                     :session-id "sess-approved")
               (sandbox-policy-resolve policy
                                       (list :session active
                                             :mode :danger-full-access))))))

(test uses-the-configured-root-when-a-session-has-no-cwd
  (let* ((ctx (mounted (list :workspace-root "/fallback")))
         (policy (policy-of ctx)))
    (is (string= "/fallback"
                 (getf (sandbox-policy-resolve policy
                                               (list :session (new-session "sess-no-cwd")))
                       :workspace-root)))))

(test disposes-the-service-and-context-contribution-from-a-child-fiber
  ;; HMR safety: a reloaded provider must not leave the old one registered, and
  ;; the request-time contribution is an effect on the same fiber.
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (mount-registry ctx)
    (multiple-value-bind (policy fiber)
        (mount-native-sandbox-policy ctx)
      (declare (ignore policy))
      (let ((active (new-session "sess-hmr")))
        (is (typep (policy-of ctx) 'sandbox-policy))
        (is (search "read-only" (policy-context ctx active)))
        (fiber-dispose fiber)
        (is (null (policy-of ctx)))
        (is (null (context-entry ctx active)))))))

;;; ---------------------------------------------------------------------------
;;; The sandbox:policy request context
;;; ---------------------------------------------------------------------------

(defparameter +read-only-text+
  "Current DSH file policy: read-only. Any available operation enforced by the DSH file sandbox cannot modify files in the standing mode. Do not refuse a required modification from this policy alone: try an available tool normally and follow any denial and escalation guidance it returns."
  "The read-only policy text, as the model receives it.")

(defparameter +workspace-write-prefix+
  "Current DSH file policy: workspace-write. Any available operation enforced by the DSH file sandbox may modify files under the session workspace: "
  "The workspace-write text up to the quoted root.")

(defparameter +workspace-write-suffix+
  ". Some platform temporary areas may also be writable."
  "The workspace-write text after the quoted root.")

(defparameter +danger-full-access-text+
  "Current DSH file policy: danger-full-access. The DSH file sandbox does not restrict file modifications by available operations."
  "The danger-full-access policy text, as the model receives it.")

(test renders-the-exact-policy-for-each-mode-without-a-capability-inventory
  ;; One text per mode, quoted verbatim: the context describes the policy and
  ;; names no tool, so it is identical whatever is mounted.
  (let ((cwd "/projects/../projects/current"))
    (dolist (pair (list (cons :read-only +read-only-text+)
                        (cons :workspace-write
                              (concatenate 'string +workspace-write-prefix+
                                           "\"" cwd "\""
                                           +workspace-write-suffix+))
                        (cons :danger-full-access +danger-full-access-text+)))
      (let* ((mode (car pair))
             (ctx (prompt-mounted (list :mode mode :workspace-root "/fallback")))
             (active (new-session (format nil "sess-~a" (string-downcase (symbol-name mode)))
                                  cwd)))
        (is (string= (cdr pair) (policy-context ctx active)))))))

(test keeps-the-complete-rendered-prompt-byte-stable-across-tmpdir-changes
  ;; Nothing in the rendered prompt may depend on where the host keeps its
  ;; temporary files, or a cache keyed on the prompt would churn per machine.
  (let* ((ctx (prompt-mounted (list :mode :workspace-write)))
         (active (new-session "sess-tmpdir-stability" "/projects/current"))
         (prompts (context-get ctx +system-prompt-service-name+)))
    (with-tmpdir ("/tmp/first-host-temp")
      (let* ((first (system-prompt-assemble prompts ctx (list :agent (agent-for active))))
             (first-prompt (render-prompt first))
             (first-context (render-context-snapshot first)))
        (with-tmpdir ("/tmp/second-host-temp")
          (let ((second (system-prompt-assemble prompts ctx (list :agent (agent-for active)))))
            (is (string= first-prompt (render-prompt second)))
            (is (string= first-context (render-context-snapshot second)))
            (is (not (search "host-temp" first-context)))))))))

(test reflects-the-latest-durable-switch-on-the-next-assembly-and-stays-byte-stable-otherwise
  (let* ((ctx (prompt-mounted))
         (active (new-session "sess-switch" "/projects/current"))
         (first (policy-context ctx active)))
    (is (string= +read-only-text+ first))
    ;; an unchanged log renders the same text
    (is (string= first (policy-context ctx active)))
    (set-sandbox-mode active :danger-full-access)
    (let ((danger (policy-context ctx active)))
      (is (string= +danger-full-access-text+ danger))
      (is (string= danger (policy-context ctx active))))
    (set-sandbox-mode active :workspace-write)
    (is (string= (concatenate 'string +workspace-write-prefix+
                              "\"/projects/current\""
                              +workspace-write-suffix+)
                 (policy-context ctx active)))))

(test reconstructs-resumed-policy-from-the-session-log-and-omits-diagnostics-without-an-agent
  (let ((active (new-session "sess-resume" "/projects/current")))
    (set-sandbox-mode active :workspace-write)
    ;; the override is a logged event, so a replay of the same log reaches the
    ;; same mode under a deployment whose default is read-only
    (let* ((resumed (session-create (session-id active)
                                    :seed (session-events active 0 nil :decode nil)
                                    :header (session-header active)))
           (ctx (prompt-mounted (list :mode :read-only)))
           (prompts (context-get ctx +system-prompt-service-name+)))
      (is (search "workspace-write" (policy-context ctx resumed)))
      ;; an agentless assembly has no session to resolve a policy for, so the
      ;; entry is present and empty rather than absent
      (is (string= "" (getf (find "sandbox:policy"
                                  (getf (system-prompt-assemble prompts ctx) :contexts)
                                  :key (lambda (entry) (getf entry :name))
                                  :test #'equal)
                            :text))))))

;;; ---------------------------------------------------------------------------
;;; The sandbox/mode session kit
;;; ---------------------------------------------------------------------------

(test the-mode-vocabulary-lists-every-mode-for-advertisement-and-validation
  (is (equal '(:read-only :workspace-write :danger-full-access) +sandbox-modes+))
  (is (every #'sandbox-mode-p +sandbox-modes+))
  (is (not (sandbox-mode-p :yolo))))

(test the-sandbox-mode-projection-folds-to-the-last-switch-or-null-without-one
  (let* ((ctx (mounted))
         (registry (context-get ctx +session-projections-service-name+))
         (active (new-session "sess-fold")))
    (is (null (session-projection-registry-state-of registry active "sandboxMode")))
    (set-sandbox-mode active :workspace-write)
    (set-sandbox-mode active :read-only)
    (is (eq :read-only
            (session-projection-registry-state-of registry active "sandboxMode")))))

(test set-sandbox-mode-appends-exactly-one-sandbox-mode-event-per-switch
  (let* ((active (new-session "sess-write"))
         (logged (set-sandbox-mode active :danger-full-access))
         (mode-events (remove-if-not (lambda (event) (eq :sandbox/mode (event-type event)))
                                     (coerce (session-events active 0 nil :decode nil) 'list))))
    (is (= 1 (length mode-events)))
    (is (equal '(:mode :danger-full-access) (event-data (first mode-events))))
    ;; the answer is the logged event, whose data is the snapshot that entered
    ;; the log
    (is (equal '(:mode :danger-full-access) (event-data logged)))))

;;; ---------------------------------------------------------------------------
;;; Extra writable roots (this port's addition)
;;; ---------------------------------------------------------------------------

(test a-stated-extra-write-root-travels-with-the-resolved-policy-and-its-text
  (let* ((ctx (prompt-mounted (list :mode :workspace-write
                                    :workspace-root "/ws"
                                    :extra-roots '("/extra/one" "/extra/two"))))
         (policy (policy-of ctx))
         (active (new-session "sess-extra" "/ws")))
    (is (equal '("/extra/one" "/extra/two") (sandbox-policy-extra-roots policy)))
    (let ((resolved (sandbox-policy-resolve policy (list :session active))))
      (is (eq :workspace-write (getf resolved :mode)))
      (is (equal '("/extra/one" "/extra/two") (getf resolved :extra-roots))))
    ;; The rendered policy names them: the model reads this text to know where it
    ;; may write, and a root the fence allows but the text omits reads as a denial.
    (let ((text (policy-context ctx active)))
      (is (search "/extra/one" text))
      (is (search "/extra/two" text))
      (is (search "/ws" text)))))

(test a-deployment-with-no-extra-roots-resolves-to-the-original-shape
  (let* ((ctx (mounted (list :mode :workspace-write :workspace-root "/ws")))
         (policy (policy-of ctx))
         (resolved (sandbox-policy-resolve policy)))
    (is (null (sandbox-policy-extra-roots policy)))
    (is (not (member :extra-roots resolved)))
    (is (equal '(:mode :workspace-write :workspace-root "/ws") resolved))))

;;; ---------------------------------------------------------------------------
;;; The two-way bridge with the legacy protocol spelling
;;; ---------------------------------------------------------------------------

(test the-legacy-protocol-spelling-reaches-the-native-service
  ;; The legacy SANDBOX-POLICY-RESOLVE / -OVERRIDE-OF are ordinary functions that
  ;; read the imported accessors and the legacy internal %PROJECTION-HANDLE.  The
  ;; native class names its slots with those exact symbols, so a consumer that has
  ;; not switched its import yet keeps working against the native instance.
  (let* ((ctx (mounted (list :mode :workspace-write :workspace-root "/fallback")))
         (policy (policy-of ctx))
         (session (new-session "sess-legacy-protocol" "/projects/legacy")))
    ;; The two exported constants are the legacy module's own symbols, not equal
    ;; copies: the adapter's `:provide' key and every consumer's comparison depend
    ;; on that identity.
    (is (eq +sandbox-policy-service-name+
            eikonal.harness.sandbox.sandbox-policy:+sandbox-policy-service-name+))
    (is (eq +sandbox-modes+
            eikonal.harness.sandbox.sandbox-policy:+sandbox-modes+))
    (is (eq :workspace-write
            (eikonal.harness.sandbox.sandbox-policy:sandbox-policy-default-mode
             policy)))
    (is (equal (list :mode :workspace-write
                     :workspace-root "/projects/legacy"
                     :session-id "sess-legacy-protocol")
               (eikonal.harness.sandbox.sandbox-policy:sandbox-policy-resolve
                policy (list :session session))))
    (is (null (eikonal.harness.sandbox.sandbox-policy:sandbox-policy-override-of
               policy session)))
    (set-sandbox-mode session :danger-full-access)
    (is (eq :danger-full-access
            (eikonal.harness.sandbox.sandbox-policy:sandbox-policy-override-of
             policy session)))))

(test the-native-protocol-spelling-reaches-a-legacy-service
  ;; The other direction: the native functions read only the imported accessors and
  ;; the legacy %PROJECTION-HANDLE slot, both of which a legacy instance carries.
  (let ((ctx (make-context)))
    (mount-registry ctx)
    (load-plugin ctx 'eikonal.harness.sandbox.sandbox-policy:sandbox-policy
                 (list :mode :workspace-write :workspace-root "/fallback"))
    (let ((legacy (context-get ctx +sandbox-policy-service-name+))
          (session (new-session "sess-legacy-instance" "/projects/legacy")))
      (is (eq :workspace-write (sandbox-policy-default-mode legacy)))
      (is (equal (list :mode :workspace-write
                       :workspace-root "/projects/legacy"
                       :session-id "sess-legacy-instance")
                 (sandbox-policy-resolve legacy (list :session session))))
      (is (null (sandbox-policy-override-of legacy session)))
      (set-sandbox-mode session :read-only)
      (is (eq :read-only (sandbox-policy-override-of legacy session))))))
