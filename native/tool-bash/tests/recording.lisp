;;;; recording.lisp --- the request the tool builds from named args only
;;;;
;;;; Port of the `the model-facing bash tool builds its request from named args
;;;; only' describe block of `shell/tool-bash/tests/tools.spec.ts'.  A recording
;;;; executor stores every request the consumer hands to SHELL-RESOLVE, so a case
;;;; can assert what the tool DID and DID NOT forward.  The block's purpose is a
;;;; guard, not a trust boundary: the tool must never spread the model's raw
;;;; arguments into the request, which would thread model input into the
;;;; post-scrub environment merge.

(in-package #:eikonal.harness.native.tool-bash/tests)

(in-suite tool-bash-suite)

;;; ---------------------------------------------------------------------------
;;; The recording executor
;;; ---------------------------------------------------------------------------

(defclass recording-bash-executor (shell-executor)
  ((requests :initform '() :accessor recording-requests))
  (:documentation
   "An executor that records every request it is asked to resolve and answers canned."))

(defun mount-recording-executor (ctx)
  "Mount a fresh recording executor over CTX, as the tree's row would."
  (eikonal.harness.test-support.shell-testkit:mount-native-shell
   ctx (make-instance 'recording-bash-executor)))

(defmethod shell-resolve ((executor recording-bash-executor) request)
  (setf (recording-requests executor) (append (recording-requests executor) (list request)))
  (append (list :command (shell-exec-request-command request)
                :workdir (or (shell-exec-request-workdir request) "/stub")
                :timeout-ms (or (shell-exec-request-timeout-ms request) 0)
                :stdout-max-bytes (or (shell-exec-request-stdout-max-bytes request) 64000))
          (when (shell-exec-request-signal request)
            (list :signal (shell-exec-request-signal request)))
          (when (member :dsh-env request) (list :dsh-env (shell-exec-request-dsh-env request)))
          (list :sandbox-policy (shell-exec-request-sandbox-policy request))))

(defmethod shell-run ((executor recording-bash-executor) spec)
  (declare (ignore executor))
  (list :exit-code 0 :signal nil :timed-out nil :aborted nil
        :timeout-ms (shell-exec-spec-timeout-ms spec)
        :stdout (list :text "ok" :truncated nil)
        :stderr (list :text "" :truncated nil)))

(defmethod shell-start ((executor recording-bash-executor) spec)
  (declare (ignore executor spec))
  (make-instance 'stub-process :status :completed :exit-code 0 :signal nil))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun recording-home ()
  "A fresh scratch directory to stand in for the harness home."
  (make-scratch-dir "dsh-tool-bash-home-"))

(defun requests-of (ctx)
  "The requests CTX's recording executor stored, in arrival order."
  (recording-requests (shell-of ctx)))

(defun setup-recording-with-home (home)
  "A recording deployment whose shell-env registry uses HOME."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (mount-local-jobs ctx)
    (job-registry-attach-controller (root-get ctx +jobs-service-name+) ctx "test-controller")
    (mount-recording-executor ctx)
    (mount-shell-env ctx (list :dsh-home home))
    (mount-tool-bash ctx)
    ctx))

(test describes-the-managed-harness-environment-namespace-to-the-model
  (let* ((home (recording-home))
         (ctx (setup-recording-with-home home)))
    (is (search "$DSH_*" (getf (schema-of ctx "bash") :description)))))

(test injects-built-ins-and-the-stable-session-id-into-a-foreground-request
  (let* ((home (recording-home))
         (ctx (setup-recording-with-home home)))
    (multiple-value-bind (subject subject-fiber) (make-agent ctx "request-fg")
      (declare (ignore subject-fiber))
      (call ctx "bash" (list "command" "true" "description" "run command") :agent subject)
      (is-true (wait-until (lambda () (= 1 (length (requests-of ctx))))))
      (is (equal (list (cons "DSH_HOME" home)
                       (cons "DSH_SESSION_ID" "request-fg")
                       (cons "DSH_SHELL" "1"))
                 (shell-exec-request-dsh-env (first (requests-of ctx))))))))

(test injects-the-same-trusted-variables-into-a-background-request
  (let* ((home (recording-home))
         (ctx (setup-recording-with-home home)))
    (multiple-value-bind (agent agent-fiber) (make-agent ctx "request-bg")
      (declare (ignore agent-fiber))
      (let ((result (call ctx "bash"
                          (list "command" "sleep 1" "description" "run command"
                                "run_in_background" t
                                "env" (list "DSH_SESSION_ID" "spoofed"))
                          :agent agent)))
        (is (search "started background job" (text result)))
        (is-true (wait-until (lambda () (= 1 (length (requests-of ctx))))))
        (let ((request (first (requests-of ctx))))
          (is (not (member :env request)))
          (is (equal (list (cons "DSH_HOME" home)
                           (cons "DSH_SESSION_ID" "request-bg")
                           (cons "DSH_SHELL" "1"))
                     (shell-exec-request-dsh-env request))))))))

(test keeps-parent-and-child-agent-session-environments-isolated
  (let* ((home (recording-home))
         (ctx (setup-recording-with-home home)))
    (multiple-value-bind (parent parent-fiber) (make-agent ctx "request-parent")
      (declare (ignore parent-fiber))
      (multiple-value-bind (child child-fiber) (make-agent ctx "request-child")
        (declare (ignore child-fiber))
        (call ctx "bash" (list "command" "true" "description" "run command") :agent parent)
        (call ctx "bash" (list "command" "true" "description" "run command") :agent child)
        (is-true (wait-until (lambda () (= 2 (length (requests-of ctx))))))
        (is (equal (list (list (cons "DSH_HOME" home) (cons "DSH_SESSION_ID" "request-parent")
                               (cons "DSH_SHELL" "1"))
                         (list (cons "DSH_HOME" home) (cons "DSH_SESSION_ID" "request-child")
                               (cons "DSH_SHELL" "1")))
                   (mapcar #'shell-exec-request-dsh-env (requests-of ctx))))))))

(test does-not-forward-trusted-only-fields-even-when-the-model-includes-them
  (let* ((home (recording-home))
         (ctx (setup-recording-with-home home)))
    (call ctx "bash" (list "command" "echo hi" "description" "echo"
                           "env" (list "SNEAKY_API_KEY" "leak")
                           "stdin" "malicious payload"
                           "stdoutMaxBytes" 999999))
    (let ((request (first (requests-of ctx))))
      (is (equal "echo hi" (shell-exec-request-command request)))
      (is (not (member :env request)))
      (is (not (member :stdin request)))
      (is (not (member :stdout-max-bytes request))))))

(test a-background-bash-call-likewise-carries-no-trusted-only-fields
  (let* ((home (recording-home))
         (ctx (setup-recording-with-home home)))
    (let ((result (call ctx "bash" (list "command" "sleep 1" "description" "sleep"
                                         "run_in_background" t
                                         "env" (list "TOKEN" "leak")
                                         "stdin" "x"
                                         "stdoutMaxBytes" 999999))))
      (is (search "started background job" (text result)))
      (is-true (wait-until (lambda () (= 1 (length (requests-of ctx))))))
      (let ((request (first (requests-of ctx))))
        (is (equal "sleep 1" (shell-exec-request-command request)))
        (is (not (member :env request)))
        (is (not (member :stdin request)))
        (is (not (member :stdout-max-bytes request)))))))
