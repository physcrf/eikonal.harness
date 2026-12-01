;;;; service.lisp --- the executor service's contract
;;;;
;;;; A minimal concrete executor: canned foreground results and a hand-built
;;;; process handle.  The seam is TASK-FREE — `start' answers a process handle and
;;;; task semantics live in `ctx.jobs' — so this stub is all an implementation owes
;;;; the abstract class.
;;;;
;;;; The source mounted the stub as a Cordis service whose base class pinned the
;;;; `shell' name.  The native stub is a plain native service, so the shared
;;;; testkit mounts it through the compat adapter and maps its own service name
;;;; onto +SHELL-SERVICE-NAME+ — the key a consumer reads.  The rest of the suite
;;;; therefore reads the same `shell' key the source did.

(in-package #:eikonal.harness.native.shell/tests)

(in-suite shell-suite)

;;; ---------------------------------------------------------------------------
;;; The stub provider
;;; ---------------------------------------------------------------------------

(defclass stub-process (shell-process) ()
  (:documentation
   "A hand-built process handle that reports nothing and settles at once."))

(defmethod shell-process-read-output ((process stub-process))
  (declare (ignore process))
  (list :delta "" :lossy nil))

(defmethod shell-process-kill ((process stub-process))
  (if (eq (shell-process-status process) :running)
      (progn (setf (shell-process-status process) :killed) t)
      nil))

(defmethod shell-process-done ((process stub-process))
  (declare (ignore process))
  nil)

(defclass stub-executor (shell-executor) ()
  (:documentation
   "A concrete executor with the canned answers the service contract needs."))

(defmethod shell-resolve ((executor stub-executor) request)
  (declare (ignore executor))
  (let ((signal (shell-exec-request-signal request)))
    (append (list :command (shell-exec-request-command request)
                  :workdir (or (shell-exec-request-workdir request) "/stub")
                  :timeout-ms (or (shell-exec-request-timeout-ms request) 1000)
                  :stdout-max-bytes (or (shell-exec-request-stdout-max-bytes request)
                                        64000))
            (when signal (list :signal signal))
            (list :sandbox-policy (shell-exec-request-sandbox-policy request)))))

(defmethod shell-run ((executor stub-executor) spec)
  (declare (ignore executor))
  (list :exit-code 0
        :signal nil
        :timed-out nil
        :aborted nil
        :timeout-ms (shell-exec-spec-timeout-ms spec)
        :stdout (list :text "ok" :truncated nil)
        :stderr (list :text "" :truncated nil)))

(defmethod shell-start ((executor stub-executor) spec)
  (declare (ignore executor spec))
  (make-instance 'stub-process :status :running :exit-code nil :signal nil))

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test a-concrete-subclass-registers-as-shell-and-serves-the-abstract-api
  (let* ((ctx (cordis:make-context))
         (executor (make-instance 'stub-executor :name :stub-executor)))
    (eikonal.harness.test-support.shell-testkit:mount-native-shell ctx executor)
    (is (eq executor (cordis:context-get ctx +shell-service-name+)))
    (let ((spec (shell-resolve executor (list :command "echo hi"))))
      (is (equal (list :command "echo hi" :workdir "/stub" :timeout-ms 1000
                       :stdout-max-bytes 64000 :sandbox-policy nil)
                 spec)))
    (let ((result (shell-run executor (shell-resolve executor (list :command "echo hi")))))
      (is (eql 0 (shell-run-result-exit-code result)))
      (is (equal "ok" (collected-output-text (shell-run-result-stdout result)))))
    (let ((process (shell-start executor (shell-resolve executor (list :command "echo hi")))))
      (is (eq :running (shell-process-status process)))
      (is (equal (list :delta "" :lossy nil) (shell-process-read-output process)))
      (is (eq t (shell-process-kill process)))
      (is (null (shell-process-kill process)))  ; already settled → no-op
      (is (null (shell-process-done process))))))

(test reports-no-default-sandbox-mode-from-the-task-free-base-seam
  (let* ((ctx (cordis:make-context))
         (executor (make-instance 'stub-executor :name :stub-executor)))
    (eikonal.harness.test-support.shell-testkit:mount-native-shell ctx executor)
    (is (null (shell-sandbox-mode executor)))))

(defclass second-executor (stub-executor) ()
  (:documentation "A second provider, which the one-service rule must refuse."))

(test loading-a-second-implementation-refuses-one-bash-service-per-context
  (let* ((ctx (cordis:make-context))
         (executor (make-instance 'stub-executor :name :stub-executor)))
    (eikonal.harness.test-support.shell-testkit:mount-native-shell ctx executor)
    ;; One implementation per tree key.  Each native-context-plugin starts its own
    ;; native context, so the native side could hold two executors; what refuses
    ;; the second is the adapter's provide of +SHELL-SERVICE-NAME+, which is the
    ;; same one-implementation-per-context rule the source got from Cordis' guard.
    (let ((second-fiber
            (nth-value
             1
             (eikonal.harness.test-support.shell-testkit:mount-native-shell
              ctx (make-instance 'second-executor :name :second-executor)))))
      (is (typep (cordis:fiber-error second-fiber) 'cordis:duplicate-service-error))
      (is (search "has been registered"
                  (princ-to-string (cordis:fiber-error second-fiber)))))))
