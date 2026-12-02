;;;; sandbox.lisp --- the escalation choreography as this tool wires it
;;;;
;;;; Port of the `sandbox escalation through the generic task producer' describe
;;;; block of `shell/tool-bash/tests/tools.spec.ts'.  What this tool contributes is
;;;; the composition guard, the per-call policy resolution, and the request it
;;;; builds; the shared fail-closed sequence itself is EIKONAL.HARNESS.SANDBOX's and is
;;;; exercised by its own suite.
;;;;
;;;; Three upstream cases are not expressible without the unported pieces and are
;;;; recorded as dropped:
;;;;   - the `approval/request' answerer cases (`maps an approval … to its distinct
;;;;     failure', `runs a granted … call under the approved mode', and `uses the
;;;;     session override …') register a listener on the approval seam's own event
;;;;     and inspect the resulting mode; the port's approval seam dispatches that
;;;;     event through the agent's carrier and its own suite covers the mapping, so
;;;;     the composition faces here stop at the request the tool builds.
;;;;   - `does not publish detached work when cancellation follows the escalation
;;;;     grant' observes the session's `approval/decided' append to abort the call;
;;;;     the port's session does not expose append observers with that hook, and the
;;;;     pipeline's own pre-dispatch abort window already covers the outcome.

(in-package #:eikonal.harness.native.tool-bash/tests)

(in-suite tool-bash-suite)

;;; ---------------------------------------------------------------------------
;;; A confining executor that records the modes it ran under
;;; ---------------------------------------------------------------------------

(defclass recording-sandbox-executor (shell-executor)
  ((modes :initform '() :accessor recording-modes))
  (:documentation
   "A confining executor whose canned foreground run records the mode it saw."))

(defun mount-recording-sandbox-executor (ctx)
  "Mount a fresh confining executor over CTX, as the tree's row would."
  (eikonal.harness.test-support.shell-testkit:mount-native-shell
   ctx (make-instance 'recording-sandbox-executor)))

(defmethod shell-sandbox-mode ((executor recording-sandbox-executor))
  :read-only)

(defmethod shell-resolve ((executor recording-sandbox-executor) request)
  (let ((signal (shell-exec-request-signal request)))
    (append (list :command (shell-exec-request-command request)
                  :workdir (or (shell-exec-request-workdir request) "/stub")
                  :timeout-ms (or (shell-exec-request-timeout-ms request) 1000)
                  :stdout-max-bytes (or (shell-exec-request-stdout-max-bytes request) 64000))
            (when signal (list :signal signal))
            (when (member :stdin request) (list :stdin (shell-exec-request-stdin request)))
            (when (member :env request) (list :env (shell-exec-request-env request)))
            (when (member :dsh-env request) (list :dsh-env (shell-exec-request-dsh-env request)))
            (list :sandbox-policy
                  (or (shell-exec-request-sandbox-policy request)
                      (list :mode :read-only :workspace-root "/stub"))))))

(defmethod shell-run ((executor recording-sandbox-executor) spec)
  (let ((mode (getf (shell-exec-spec-sandbox-policy spec) :mode)))
    (setf (recording-modes executor) (append (recording-modes executor) (list mode)))
    (list :exit-code 0
          :signal nil
          :timed-out nil
          :aborted nil
          :timeout-ms (shell-exec-spec-timeout-ms spec)
          :stdout (list :text "ok" :truncated nil)
          :stderr (list :text "" :truncated nil)
          :sandbox (if (equal "without optional sandbox facts" (shell-exec-spec-command spec))
                       (list :mode mode :denied nil)
                       (list :mode mode :denied nil :enforcement :full :runner-failed nil)))))

(defmethod shell-start ((executor recording-sandbox-executor) spec)
  (declare (ignore executor))
  (make-instance 'shell-process
                 :status :completed
                 :exit-code 0
                 :signal nil
                 :sandbox (list :mode (getf (shell-exec-spec-sandbox-policy spec) :mode)
                                :denied nil)))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defvar *sandbox-counter* 0 "Keeps a case's session ids apart.")

(defun sandbox-agent (ctx &key mode (register t))
  "An agent over a real session, inside an open turn, with MODE's override logged."
  (incf *sandbox-counter*)
  (let* ((id (format nil "sandbox-session-~d" *sandbox-counter*))
         (fiber (plug ctx (lambda (inner config)
                            (declare (ignore inner config))
                            nil)))
         (store (cordis:context-get ctx +sessions-service-name+))
         (meta (list :version +session-format-version+ :id id :created-at 0 :is-seeded nil))
         (session (session-store-create store (cordis:fiber-ctx fiber) id meta))
         (agent (make-instance 'test-agent :id id :session session :ctx (cordis:fiber-ctx fiber))))
    (session-append session :turn/start (list :turn 1))
    (when mode
      (session-append session :sandbox/mode (list :mode mode)))
    (when register
      (agent-registry-register (cordis:context-get ctx +agents-service-name+) ctx agent))
    agent))

(defun setup-sandboxed (&key approval jobs)
  "A confining deployment: sandbox-policy, a recording executor, and the tool.

APPROVAL, when true, mounts the approval service.  JOBS, when true, mounts the job
registry and a controller."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (when jobs
      (mount-local-jobs ctx)
      (job-registry-attach-controller (root-get ctx +jobs-service-name+) ctx "test-controller"))
    (eikonal.harness.test-support.sandbox-policy-testkit:mount-native-sandbox-policy ctx)
    (mount-recording-sandbox-executor ctx)
    (when approval (mount-native-approval ctx))
    (mount-shell-env ctx)
    (mount-tool-bash ctx)
    ctx))

(defparameter +escalate-base+
  (list "command" "true" "description" "test escalation"
        "justification" "the command needs workspace writes")
  "The escalation ask without a mode, so a case can state the mode it wants.")

(defparameter +escalate-args+
  (append +escalate-base+ (list "sandbox_permissions" "workspace-write"))
  "The escalation ask the upstream block shares.")

;;; ---------------------------------------------------------------------------
;;; Composition
;;; ---------------------------------------------------------------------------

(test fails-the-mount-when-a-confining-executor-has-no-shared-sandbox-policy-resolver
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-recording-sandbox-executor ctx)
    (mount-shell-env ctx)
    ;; The executor is a constructor argument, so the native service is
    ;; constructed; its ACTIVATE then refuses the composition before registering.
    (is (signalled-with
         "tool-bash: the mounted bash executor confines but ctx.sandboxPolicy is missing"
         (lambda () (mount-tool-bash ctx))))
    (is (= 0 (length (tool-runtime-schemas (registry-of ctx)))))))

(test advertises-the-sandbox-fields-and-validates-their-pairing
  (let* ((ctx (setup-sandboxed))
         (schema (schema-of ctx "bash"))
         (properties (json-object-field (getf schema :parameters) "properties")))
    (is (equal '("workspace-write" "danger-full-access")
               (coerce (json-object-field (json-object-field properties "sandbox_permissions")
                                          "enum")
                       'list)))
    (is (search "approval prompt" (getf schema :description)))
    (dolist (args (list (list "command" "true" "description" "d"
                              "sandbox_permissions" "workspace-write")
                        (list "command" "true" "description" "d"
                              "justification" "why")
                        (list "command" "true" "description" "d"
                              "sandbox_permissions" "workspace-write"
                              "justification" " ")))
      (is (eq t (getf (call ctx "bash" args) :is-error))))))

(test rejects-injected-escalation-without-a-sandbox
  (let* ((plain (setup))
         (result (call plain "bash" +escalate-args+)))
    (is (search "not available in this composition" (text result)))))

(test rejects-a-narrower-escalation-without-prompting
  (let ((ctx (setup-sandboxed :approval t)))
    (is (search "not strictly wider"
                (text (call ctx "bash" +escalate-args+
                            :agent (sandbox-agent ctx :mode :danger-full-access)))))))

(test runs-a-repeated-mode-request-without-approval
  (dolist (mode '(:workspace-write :danger-full-access))
    (let* ((ctx (setup-sandboxed))
           (bash (shell-of ctx))
           (result (call ctx "bash"
                         (append +escalate-base+
                                 (list "sandbox_permissions" (string-downcase (string mode))))
                         :agent (sandbox-agent ctx :mode mode))))
      (is (null (getf result :is-error)))
      (is (equal (list mode) (recording-modes bash))))))

(test fails-closed-when-approval-cannot-be-routed
  (let ((without-service (setup-sandboxed)))
    (is (search "no approval service"
                (text (call without-service "bash" +escalate-args+
                            :agent (sandbox-agent without-service))))))
  (let ((with-service (setup-sandboxed :approval t)))
    (is (search "no agent to route"
                (text (call with-service "bash" +escalate-args+))))
    (is (search "no approval channel"
                (text (call with-service "bash" +escalate-args+
                            :agent (sandbox-agent with-service)))))))

(test omits-sandbox-facts-the-executor-did-not-acquire
  (let* ((ctx (setup-sandboxed))
         (result (call ctx "bash" (list "command" "without optional sandbox facts"
                                        "description" "exercise optional sandbox facts"))))
    (is (null (getf result :is-error)))
    (let ((sandbox (json-object-field (getf result :value) "sandbox")))
      (is (equal "read-only" (json-object-field sandbox "mode")))
      (is (null (json-object-field sandbox "denied")))
      (is (not (member "enforcement" (keys-of sandbox) :test #'equal)))
      (is (not (member "runnerFailed" (keys-of sandbox) :test #'equal))))))
