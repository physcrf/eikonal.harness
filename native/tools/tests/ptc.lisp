;;;; ptc.lisp --- the reserved `run_code' transport and the presentation modes
;;;;
;;;; One test per upstream `it' in `ptc.spec.ts' that has a counterpart here.
;;;; That spec is 2366 lines, and the largest family of it does not survive the
;;;; port: the per-run scheduler's OVERLAP cases.  The original's driver lane lets
;;;; parallel-classified sub-calls run at once and orders their commits through a
;;;; head-of-line cursor, so its cases watch two bodies interleave, a barrier hold
;;;; behind an exclusive call, and `maxParallelSubCalls' throttle a pool.  There is
;;;; no event loop here — a program's binding calls run one at a time inside the
;;;; host's own execution — so what those cases pin about ORDER is covered here by
;;;; the dispatch-pair case, and the overlap itself has no event to describe.
;;;;
;;;; The remaining dropped families are named where they stood: the sandbox
;;;; escalation choreography (which `sandbox.sandbox' owns and tests), and the
;;;; cases that observe a promise or a frozen object.

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)
;;; The PTC executor is a selection, not an implementation: the registry owns the
;;; transport, the SDK projection, and the dispatch denial.  EIKONAL.HARNESS.NATIVE.TOOL-
;;; EXECUTOR-PTC is the production row for it, and it still consumes the legacy
;;; package; the fixture below states the same three members against this package
;;; so the suite can exercise the selection without a cross-package bridge.  The
;;; wave that switches that consumer to EIKONAL.HARNESS.NATIVE.TOOLS makes this
;;; local stand-in redundant.
(defclass test-ptc-executor (tool-executor)
  ((registry :initarg :registry :reader %test-ptc-executor-registry)))

(defmethod tool-executor-mode ((executor test-ptc-executor))
  "PTC presents the program-running transport and denies direct tool calls."
  (declare (ignore executor))
  :ptc)

(defmethod tool-executor-describe ((executor test-ptc-executor) definitions)
  "Only the reserved transport is callable directly under PTC."
  (declare (ignore definitions))
  (list :schemas (vector (tool-runtime-transport-schema
                          (%test-ptc-executor-registry executor)))
        :known-names (list +run-code-name+)))

(defmethod tool-executor-execute ((executor test-ptc-executor) input)
  "Run INPUT's calls through the shared batch scheduler."
  (execute-tool-batch (getf input :ctx)
                      (getf input :turn)
                      (getf input :step)
                      (getf input :calls)
                      (getf input :signal)
                      (getf input :accept-context)
                      (getf input :pool)
                      :tool-set (getf input :tool-set)
                      :registry (%test-ptc-executor-registry executor)
                      :agents (getf input :agents)))

(defun mount-ptc-executor (ctx &optional max-parallel-sub-calls)
  "Select the PTC executor over CTX's tool registry, applying the row's cap."
  (let ((registry (registry-of ctx)))
    (when max-parallel-sub-calls
      (tool-runtime-set-max-parallel-sub-calls registry max-parallel-sub-calls))
    (tool-runtime-set-executor
     registry
     (make-instance 'test-ptc-executor :registry registry))))


;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun ptc-mounted (&key (mode :ptc) (sandbox :workspace-write) budget language program
                              program-format max-parallel-sub-calls)
  "A registry presenting MODE, with a PTC runtime stand-in as a constructor argument.

SANDBOX defaults to the confining mode, because most cases are about a deployment
that can confine; a case about an unconfining runtime says so.

The runtime and the policy seam are constructed before the registry because they
are its constructor arguments; the adapter mounts them afterwards, which is the
order a tree can use too — activation order does not change which object the
registry holds."
  (let ((ctx (make-context))
        (policy nil))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt
     ctx :configuration '())
    (when sandbox
      ;; A runtime that enforces file policy reads standing Session authority
      ;; before a program runs, so the deployment it stands in for composes the
      ;; policy seam — which itself needs the projection registry that drives its
      ;; mode fold.
      (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
      (setf policy
            (nth-value 0
                       (eikonal.harness.test-support.sandbox-policy-testkit:mount-native-sandbox-policy
                        ctx))))
    (let ((runtime (make-scripted-runtime
                    :program program :sandbox sandbox
                    :budget budget :language language
                    :program-format program-format)))
      (mount-tool-runtime ctx :ptc-runtime runtime :sandbox-policy policy)
      (when (eq mode :native)
        (tool-runtime-set-executor (registry-of ctx) (make-native-tool-executor)))
      (when (eq mode :ptc)
        ;; The execution form is the executor a composition mounts, as 0.2.1-rc.3
        ;; states it; the tool registry's own `:mode' field is gone.
        (mount-ptc-executor ctx max-parallel-sub-calls))
      (when runtime
        (mount-scripted-runtime ctx runtime))
      ctx)))

(defun run-code-arguments (code &rest overrides)
  "A `run_code' argument object carrying CODE and any OVERRIDES.

OVERRIDES come first: the wire-object reader answers the FIRST entry of a name, so
an override has to precede the default it replaces."
  (append overrides (list "code" code "description" "a test program")))

(defun program-binding (spec name)
  "The program-visible binding NAME from the resolved SPEC."
  (gethash name (getf (aref (getf spec :bindings) 0) :functions)))

(defun run-code-schema (ctx)
  "The projected `run_code' schema CTX's registry presents.

The language-aware description and parameter texts are resolved by the
PROJECTION, so that is what a case about a flavor reads."
  (schema-named ctx +run-code-name+))

(defun run-code-properties (ctx)
  "The declared properties of CTX's `run_code' parameter schema."
  (field (getf (run-code-schema ctx) :parameters) "properties"))

(defun running (name &optional (arguments '()))
  "A program that calls the binding NAME with ARGUMENTS and answers its value."
  (lambda (runtime spec)
    (declare (ignore runtime))
    (list :logs (vector) :value (funcall (program-binding spec name) arguments))))

(defun collapsing (error-message)
  "A program that fails, as a backend reports a failed program: a result field."
  (lambda (runtime spec)
    (declare (ignore runtime spec))
    (list :logs (vector "some output")
          :error (list :kind :exception :message error-message))))

(defun rendered (ctx &key scope)
  "The assembled prompt's section texts, joined with blank lines."
  (let ((assembly (system-prompt-assemble
                   (host-service ctx +system-prompt-service-name+)
                   ctx (if scope (list :scope scope) '()))))
    (format nil "~{~a~^~%~%~}"
            (map 'list (lambda (section) (getf section :text))
                 (coerce (getf assembly :sections) 'list)))))

;;; ---------------------------------------------------------------------------
;;; Which surface a mode presents
;;; ---------------------------------------------------------------------------

(test a-native-mode-presents-every-visible-tool-and-no-transport
  (let ((ctx (ptc-mounted :mode :native)))
    (registered ctx (echo-definition))
    (is (equal '("echo") (scope-names ctx)))
    (is (null (tool-runtime-get (registry-of ctx) +run-code-name+)))))

(test a-ptc-mode-presents-only-the-transport
  (let ((ctx (ptc-mounted :mode :ptc)))
    (registered ctx (echo-definition))
    ;; The registry VIEW still knows every name — that is what a presenter reads —
    ;; while the model-facing projection collapses to one.
    (is (equal (list "echo" +run-code-name+) (scope-names ctx)))
    (let ((assembly (system-prompt-assemble
                     (host-service ctx +system-prompt-service-name+) ctx '())))
      (is (equal (list +run-code-name+)
                 (map 'list (lambda (schema) (getf schema :name)) (getf assembly :tools)))))))

(test a-script-runtime-presents-the-program-syntax
  ;; 0.2.1-rc.3 added the `script' program format.  It has no `return' position, so
  ;; the schema must describe a program to execute rather than a function body.
  (let* ((ctx (ptc-mounted :mode :ptc :program-format :script
                           :program (lambda (runtime spec)
                                      (declare (ignore runtime spec))
                                      (list :logs (vector)))))
         (schema (run-code-schema ctx)))
    (is (search "the program to execute" (getf schema :description)))
    (is (null (search "body of an async" (getf schema :description))))))

(test a-second-executor-selection-is-refused
  ;; The execution form is a composition decision now: one deployment, one
  ;; executor.  Selecting a second one is refused rather than layered.
  (let ((ctx (ptc-mounted)))
    (is (signalled-with "already selected"
                        (lambda ()
                          (mount-ptc-executor ctx))))))

(test the-overlap-cap-belongs-to-the-executor-row
  ;; 0.2.1-rc.3 moved `maxParallelSubCalls' from the tools row to the PTC executor
  ;; row.  The default stays ten; a stated cap is the executor's own.
  (let ((default (ptc-mounted)))
    (is (= 10 (tool-runtime-max-parallel-sub-calls (registry-of default)))))
  (let ((capped (ptc-mounted :max-parallel-sub-calls 3)))
    (is (= 3 (tool-runtime-max-parallel-sub-calls (registry-of capped)))))
  ;; A non-positive cap is refused where it is stated.  The executor row is now
  ;; pending until its runtime arrives, so the refusal is asserted on the setter
  ;; the row calls rather than on mount.
  (is (signalled-with "positive integer"
                      (lambda ()
                        (tool-runtime-set-max-parallel-sub-calls
                         (registry-of (mounted nil :executor nil)) 0)))))

(test the-removed-mode-config-field-is-refused
  ;; 0.2.1-rc.3 moved the execution form to the executor a composition mounts.
  ;; The schema no longer declares `mode', and the object parser keeps undeclared
  ;; keys, so the refusal has to be explicit: a deployment still writing it must
  ;; not start with a silently ignored answer.
  (is (signalled-with "was removed"
                      (lambda () (mounted (list :mode :native)))))
  (is (signalled-with "was removed"
                      (lambda () (mounted (list :max-parallel-sub-calls 3))))))

(test a-model-direct-call-under-ptc-may-only-name-the-transport
  (let ((ctx (ptc-mounted :mode :ptc)))
    (registered ctx (echo-definition))
    ;; The transport itself resolves.
    (is (not (null (tool-runtime-get (registry-of ctx) +run-code-name+))))
    (let ((result (call ctx "echo")))
      (is (getf result :is-error))
      (is (contains "unknown tool" (text-of result)))
      ;; The name IS visible, so the denial carries the route the model must take.
      (is (contains "call `echo` from inside a `run_code` program instead" (text-of result))))))

(test a-nested-sub-dispatch-bypasses-the-collapse
  (let ((ctx (ptc-mounted :mode :ptc)))
    (registered ctx (echo-definition))
    (let ((result (call ctx "echo" :parent (make-symbol "outer"))))
      (is (not (getf result :is-error)))
      (is (equal "" (text-of result))))))

(test the-transport-name-is-reserved-for-registration-and-restriction
  (let* ((ctx (ptc-mounted :mode :ptc))
         (scope (mint-scope ctx (agent-key "a"))))
    (is (signalled-with "is reserved for the PTC mode presentation transport"
                        (lambda ()
                          (tool-runtime-register (registry-of ctx) ctx
                                                 (string-tool +run-code-name+)))))
    (is (signalled-with "cannot name reserved PTC mode presentation transport"
                        (lambda ()
                          (tool-runtime-restrict (registry-of ctx) (scope-ctx scope)
                                                 (list :deny (list +run-code-name+))))))))

;;; ---------------------------------------------------------------------------
;;; The two prompt sections a collapse registers
;;; ---------------------------------------------------------------------------

(test the-collapse-section-states-the-rule-only-under-ptc
  (let ((ctx (ptc-mounted :mode :ptc)))
    (is (contains "is the only tool you can call directly" (rendered ctx))))
  (let ((ctx (ptc-mounted :mode :native)))
    ;; Native calls execute directly, so the rule would be false and the section
    ;; renders empty.
    (is (not (contains "is the only tool you can call directly" (rendered ctx))))))

(test the-sdk-section-declares-the-loaded-runtimes-language
  (let ((ctx (ptc-mounted :mode :ptc :language "typescript")))
    (registered ctx (echo-definition))
    (is (contains "interface ToolArgsMap" (rendered ctx))))
  (let ((ctx (ptc-mounted :mode :ptc :language "python")))
    (registered ctx (echo-definition))
    (is (contains "from typing import" (rendered ctx)))))

(test the-sdk-section-is-empty-for-an-agent-that-presents-natively
  (let* ((ctx (ptc-mounted :mode :ptc :language "typescript"))
         (key (agent-key "a"))
         (scope (mint-scope ctx key)))
    (registered ctx (echo-definition))
    (tool-runtime-present-as (registry-of ctx) (scope-ctx scope) :native)
    (is (not (contains "declare function" (rendered ctx :scope key))))
    ;; The deployment's own scope still sees the SDK.
    (is (contains "interface ToolArgsMap" (rendered ctx)))))

(test present-as-changes-only-its-own-scopes-surface-and-refuses-a-second-declaration
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key)))
    (registered ctx (echo-definition))
    (is (equal '("echo") (scope-names ctx key)))
    (let ((restore (tool-runtime-present-as (registry-of ctx) (scope-ctx scope) :ptc)))
      (is (equal (list "echo" +run-code-name+) (scope-names ctx key)))
      ;; A global view is untouched by a scoped declaration.
      (is (equal '("echo") (scope-names ctx)))
      ;; One composition selects one presentation.
      (is (signalled-with "conflicts with"
                          (lambda () (tool-runtime-present-as (registry-of ctx) (scope-ctx scope) :native))))
      (funcall restore)
      (is (equal '("echo") (scope-names ctx key))))
    (is (signalled-with "requires a scoped context"
                        (lambda () (tool-runtime-present-as (registry-of ctx) ctx :ptc))))))

;;; ---------------------------------------------------------------------------
;;; Misconfiguration
;;; ---------------------------------------------------------------------------

(test a-ptc-deployment-without-a-runtime-refuses-at-use
  ;; A native executor cannot wait on a cordis provider, so the service selects the
  ;; transport unconditionally and the missing runtime is refused at first assembly
  ;; with the same actionable sentence.
  (let ((ctx (mounted nil :executor nil)))
    (mount-ptc-executor ctx)
    (is (typep (tool-runtime-executor (registry-of ctx)) 'test-ptc-executor))
    (is (signalled-with "requires a PTC runtime"
                        (lambda () (rendered ctx))))))

(test an-unknown-runtime-language-is-refused-rather-than-guessed
  (let ((ctx (ptc-mounted :mode :ptc :language "ruby")))
    (registered ctx (echo-definition))
    (is (signalled-with "no SDK renderer registered for runtime language"
                        (lambda () (rendered ctx))))))

;;; ---------------------------------------------------------------------------
;;; The run_code schema
;;; ---------------------------------------------------------------------------

(test the-flavors-follow-the-loaded-runtimes-language
  (let ((ctx (ptc-mounted :mode :ptc :language "python")))
    (registered ctx (echo-definition))
    (is (contains "Execute a Python program" (getf (run-code-schema ctx) :description)))
    (is (contains "the body of an async Python function"
                  (field (field (run-code-properties ctx) "code") "description")))))

(test the-controls-follow-the-runtimes-capabilities
  ;; A runtime that confines nothing and supports no budget advertises neither
  ;; control, which is what tells the model the lever does not exist.
  (let ((ctx (ptc-mounted :mode :ptc :sandbox nil)))
    (registered ctx (echo-definition))
    (let ((properties (run-code-properties ctx)))
      (is (not (stated-p properties "sandbox_permissions")))
      (is (not (stated-p properties "timeoutMs"))))))

(test the-controls-are-advertised-with-the-runtime-s-own-budget-and-targets
  (let ((ctx (ptc-mounted :mode :ptc :sandbox :workspace-write
                          :budget (list :default-ms 1000 :max-ms 2000))))
    (registered ctx (echo-definition))
    (let* ((properties (run-code-properties ctx))
           (timeout (field properties "timeoutMs"))
           (targets (field properties "sandbox_permissions")))
      (is (contains "Default 1000; capped at 2000." (field timeout "description")))
      ;; The escalation targets are advertised as the wire strings the model
      ;; writes, which is where the keyword vocabulary crosses to the schema.
      (is (same #("workspace-write" "danger-full-access") (field targets "enum"))))))

;;; ---------------------------------------------------------------------------
;;; Executing a program
;;; ---------------------------------------------------------------------------

(test refuses-a-blank-description-and-an-unsupported-budget
  (let ((ctx (ptc-mounted :mode :ptc :budget nil)))
    (is (contains "invalid description"
                  (text-of (call ctx +run-code-name+ :arguments (run-code-arguments "return 1"
                                                                                    "description" "  ")))))
    (is (contains "timeoutMs is not available for this PTC runtime"
                  (text-of (call ctx +run-code-name+
                                 :arguments (run-code-arguments "return 1" "timeoutMs" 10)))))))

(test refuses-an-escalation-argument-pairing-a-schema-cannot-express
  (let ((ctx (ptc-mounted :mode :ptc)))
    (is (contains "sandbox_permissions requires a justification"
                  (text-of (call ctx +run-code-name+
                                 :arguments (run-code-arguments "return 1"
                                                                "sandbox_permissions" "danger-full-access")))))))

(test returns-the-programs-curated-output
  (let ((ctx (ptc-mounted :mode :ptc :sandbox nil :program (running "echo" '()))))
    (registered ctx (string-tool "echo" :reply "sub-result"))
    (let* ((result (call ctx +run-code-name+
                         :arguments (run-code-arguments "await tools.echo({})")))
           (value (getf result :value)))
      (is (not (getf result :is-error)))
      (is (equal "sub-result" (text-of result)))
      ;; The canonical output is a wire object keyed by the declared property
      ;; names, which is what its own schema enforces.
      (is (equal "sub-result" (field value "result")))
      (is (not (stated-p value "sandbox"))))))

(test logs-and-the-sandbox-outcome-are-rendered-for-the-model
  (let ((ctx (ptc-mounted :mode :ptc)))
    (scripted-runtime-set-program
     (stand-in-of ctx)
     (lambda (runtime spec)
       (declare (ignore runtime spec))
       (list :logs (vector "line one" "line two")
             :value "done"
             :sandbox (list :mode :workspace-write :denied nil :enforcement :partial))))
    (is (equal (format nil "line one~%line two~%done~%File sandbox enforcement is partial on this host.")
               (text-of (call ctx +run-code-name+ :arguments (run-code-arguments "return 1")))))))

(test a-denied-sandbox-outcome-carries-the-escalation-guidance
  (let ((ctx (ptc-mounted :mode :ptc)))
    (scripted-runtime-set-program
     (stand-in-of ctx)
     (lambda (runtime spec)
       (declare (ignore runtime spec))
       (list :logs (vector)
             :sandbox (list :mode :workspace-write :denied t))))
    (let ((text (text-of (call ctx +run-code-name+ :arguments (run-code-arguments "return 1")))))
      (is (contains "The workspace-write file sandbox denied an operation." text))
      (is (contains "Programs are never replayed automatically." text)))))

(test a-program-failure-becomes-the-code-run-failure-with-its-captured-output
  (let ((ctx (ptc-mounted :mode :ptc :program (collapsing "boom"))))
    (let ((result (call ctx +run-code-name+ :arguments (run-code-arguments "throw new Error()"))))
      (is (getf result :is-error))
      (is (equal "code-run-failed-error" (getf (error-info result) :name)))
      (is (equal "CODE_RUN_FAILED" (error-code result)))
      (is (contains "code run failed (exception): boom" (text-of result)))
      (is (contains "Captured output:" (text-of result))))))

(test a-caller-cancellation-of-a-running-program-reports-aborted
  ;; The runtime reports the abort, and the caller's signal is the reason.  The
  ;; answer must classify as cancellation (AbortError/ABORTED) and drop the
  ;; captured output and sandbox summary, so a consumer can tell a user cancel
  ;; from a failed program.
  (let* ((signal (make-abort-signal))
         (ctx (ptc-mounted
               :mode :ptc
               :program (lambda (runtime spec)
                          (declare (ignore runtime spec))
                          (abort-signal-abort signal "user cancelled")
                          (list :logs (vector "partial output")
                                :error (list :kind :abort
                                             :message "cancelled")))))
         (result (call ctx +run-code-name+
                       :arguments (run-code-arguments "await tools.echo({})")
                       :tool-signal signal))
         (text (text-of result)))
    (is (getf result :is-error))
    (is (equal "AbortError" (getf (error-info result) :name)))
    (is (equal "ABORTED" (error-code result)))
    (is (string= "Error: tool call aborted" text))
    (is (not (contains "Captured output" text)))
    (is (not (contains "File sandbox" text)))))

(test a-runtime-abort-without-caller-cancellation-stays-a-code-run-failure
  ;; A runtime that gives up on its own (a timeout, a worker exit) is a failed
  ;; program, not a cancellation: only the caller's signal changes the class.
  (let ((ctx (ptc-mounted
              :mode :ptc
              :program (lambda (runtime spec)
                         (declare (ignore runtime spec))
                         (list :logs (vector "some output")
                               :error (list :kind :abort
                                            :message "worker exited"))))))
    (let ((result (call ctx +run-code-name+ :arguments (run-code-arguments "return 1"))))
      (is (getf result :is-error))
      (is (equal "CODE_RUN_FAILED" (error-code result)))
      (is (contains "code run failed (abort): worker exited" (text-of result))))))

;;; ---------------------------------------------------------------------------
;;; Sub-dispatch
;;; ---------------------------------------------------------------------------

(test logs-both-halves-of-every-sub-dispatch-for-reconstruction
  (let* ((ctx (ptc-mounted :mode :ptc :program (running "echo" (list "value" "hi"))))
         (agent (agent-key "a")))
    (registered ctx (string-tool "echo" :reply "sub-result"))
    (let* ((result (call ctx +run-code-name+
                         :arguments (run-code-arguments "await tools.echo({value: 'hi'})")
                         :agent agent))
           (events (ptc-session-events (agent-session agent))))
      (is (not (getf result :is-error)))
      ;; The pair, in order, inside the open turn.
      (is (equal '(:tool/ptc-dispatch-start :tool/ptc-dispatch) (mapcar #'first events)))
      (destructuring-bind (type data) (first events)
        (declare (ignore type))
        (is (equal "c1:ptc:1" (getf data :sub-call-id)))
        (is (equal "echo" (getf data :name)))
        (is (equal (list "value" "hi") (getf data :arguments))))
      (destructuring-bind (type data) (second events)
        (declare (ignore type))
        (is (not (getf data :is-error)))
        (is (equal "sub-result" (getf (aref (getf data :content) 0) :text)))))))

(test an-image-bearing-sub-dispatch-result-becomes-deferred-context
  (let* ((ctx (ptc-mounted :mode :ptc))
         (agent (agent-key "a")))
    (scripted-runtime-set-program
     (stand-in-of ctx)
     (lambda (runtime spec)
       (declare (ignore runtime))
       (funcall (program-binding spec "pictured") +empty-object+)
       (list :logs (vector) :value "done")))
    (registered ctx
                (content-tool "pictured" (vector (list :type :image :attachment "a1"))))
    (let ((result (call ctx +run-code-name+
                        :arguments (run-code-arguments "await tools.pictured({})")
                        :agent agent)))
      ;; The image cannot ride a text-only tool result, so the composite carries
      ;; it back as a fresh producer-sourced message for the loop.
      (is (equal '(:ptc-mode)
                 (map 'list (lambda (message) (getf (getf message :source) :kind))
                      (getf result :additional-contexts)))))))

(test a-failing-sub-dispatch-reaches-the-program-as-a-thrown-error
  (let* ((ctx (ptc-mounted :mode :ptc))
         (seen nil))
    (scripted-runtime-set-program
     (stand-in-of ctx)
     (lambda (runtime spec)
       (declare (ignore runtime))
       (handler-case (progn (funcall (program-binding spec "angry") '()) "no failure")
         (error (condition) (setf seen (princ-to-string condition))))
       (list :logs (vector) :value "handled")))
    (registered ctx
                (string-tool "angry"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (error "sub-tool exploded"))))
    (let ((result (call ctx +run-code-name+
                        :arguments (run-code-arguments "try { await tools.angry({}) } catch {}"))))
      ;; The program sees the message and nothing else: native content and the
      ;; internal error metadata stay outside its contract.
      (is (equal "sub-tool exploded" seen))
      (is (not (getf result :is-error))))))

;;; ---------------------------------------------------------------------------
;;; The session working directory
;;; ---------------------------------------------------------------------------

(test run-code-captures-the-session-working-directory
  "A program starts in the Session's committed directory, not the header's origin."
  (let* ((ctx (make-context))
         (root (make-scratch-dir))
         (child (concatenate 'string root "/child")))
    (unwind-protect
         (progn
           (ensure-directories-exist (concatenate 'string child "/"))
           (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt
            ctx :configuration '())
           (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
           (eikonal.harness.test-support.fs-testkit:mount-native-fs
             ctx
             (eikonal.harness.native.fs-local:make-local-file-system
              :configuration
              (eikonal.harness.native.fs-local:make-local-file-system-config
               (list :cwd root))))
           ;; The working directory and the PTC runtime are constructor arguments
           ;; of the registry: construct them first, mount them through the
           ;; adapter afterwards, and the registry holds the same instances the
           ;; tree provides.
           (let* ((wd-service
                    (eikonal.harness.native.working-directory:make-working-directory-service
                     :context ctx
                     :filesystem (host-service
                                  ctx eikonal.harness.native.fs:+fs-service-name+)
                     :projections (host-service
                                   ctx eikonal.harness.native.session-projection:+session-projections-service-name+)
                     :prompts (host-service
                               ctx eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                     :warn (lambda (control &rest arguments)
                             (declare (ignore control arguments))
                             nil)
                     :configuration
                     (eikonal.harness.native.working-directory:make-working-directory-config
                      nil)))
                  (runtime (make-scripted-runtime :sandbox nil)))
             (mount-tool-runtime ctx :ptc-runtime runtime :working-directory wd-service)
             (mount-ptc-executor ctx)
             (load-plugin ctx 'native-context-plugin
                          (list :services (list wd-service)
                                :provide (list (cons :working-directory-service
                                                     eikonal.harness.native.working-directory:+working-directory-service-name+))))
             (mount-scripted-runtime ctx runtime)
             (let* ((scope (mint-scope ctx (list :agent "run-code-wd")))
                    (session (session-create
                              "run-code-wd"
                              :header (list :version eikonal.harness.native.session:+session-format-version+
                                            :id "run-code-wd" :created-at 0
                                            :is-seeded nil :cwd root)))
                    (agent (make-instance 'agent :id "run-code-wd"
                                                 :session session
                                                 :inbox nil :ctx (scope-ctx scope)))
                    (service wd-service))
               (let ((result (call ctx +run-code-name+
                                   :arguments (run-code-arguments "return 1")
                                   :agent agent)))
                 (is (not (getf result :is-error)))
                 (is (equal root (bound-spec (stand-in-of ctx) :cwd))))
               (eikonal.harness.native.working-directory:working-directory-service-set
                service agent child)
               (call ctx +run-code-name+
                     :arguments (run-code-arguments "return 1")
                     :agent agent)
               (is (equal child (bound-spec (stand-in-of ctx) :cwd))))))
      (remove-scratch-dir root))))

(test images-removed-by-a-nested-post-execute-decision-are-not-deferred
  ;; The composite forwards the FINAL nested content, so a policy that blocks or
  ;; replaces an image result leaves nothing image-bearing to defer.
  (dolist (decision (list (lambda () (list :kind :block
                                           :feedback (vector (list :type :text :text "blocked"))))
                          (lambda () (list :kind :accept
                                           :content (vector (list :type :text :text "replaced"))))))
    (let* ((ctx (ptc-mounted :mode :ptc))
           (agent (agent-key "a")))
      (scripted-runtime-set-program
       (stand-in-of ctx)
       (lambda (runtime spec)
         (declare (ignore runtime))
         (handler-case (funcall (program-binding spec "pictured") +empty-object+)
           (error () nil))
         (list :logs (vector) :value "done")))
      (registered ctx
                  (content-tool "pictured" (vector (list :type :image :attachment "a1"))))
      (context-on ctx 'tools/post-execute
                  (lambda (exec result next)
                    (declare (ignore result))
                    (if (equal "pictured" (execution-name exec))
                        (funcall decision)
                        (funcall next))))
      (let ((result (call ctx +run-code-name+
                          :arguments (run-code-arguments "await tools.pictured({})")
                          :agent agent)))
        (is (not (getf result :is-error)))
        (is (null (getf result :additional-contexts)))))))
