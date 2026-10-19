;;;; service.lisp --- the backend as a cordis service
;;;;
;;;; Port of the service specs in `subprocess/subprocess-local/tests'.  The
;;;; original loads `LocalSubprocessRuntime' on a fresh context and reads the
;;;; service back through `ctx.subprocess'; everything here goes through the
;;;; plugin, never around it.

(in-package #:eikonal.harness.subprocess.subprocess-local/tests)

(in-suite subprocess-local-suite)

(cordis:defservice local-subprocess-runtime-twin (local-subprocess-runtime) ())

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test the-backend-registers-as-subprocess-and-serves-the-seam
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (is (typep runtime 'local-subprocess-runtime))
    (is (string= "/bin/sh" (subprocess-resolve-executable runtime "/bin/sh")))))

(test the-terminal-environment-reports-posix-and-a-default-shell
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((environment (subprocess-terminal-environment runtime)))
      (is (eq :posix (getf environment :platform)))
      (let ((shell (getf environment :default-shell)))
        (is (stringp shell))
        (is (plusp (length shell)))))))

(test a-second-implementation-is-refused
  "One implementation per context.  Cordis records the refusal on the second
fiber rather than signalling, so the failure is read back from its state."
  (let ((ctx (cordis:make-context)))
    (is (eq :active (cordis:fiber-state
                     (cordis:context-plugin ctx 'local-subprocess-runtime))))
    (is (eq :failed (cordis:fiber-state
                     (cordis:context-plugin ctx 'local-subprocess-runtime-twin))))
    (is (typep (cordis:context-get ctx +subprocess-service-name+)
               'local-subprocess-runtime))))

(test the-base-service-implements-nothing
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'subprocess-runtime))
         (runtime (cordis:context-get ctx +subprocess-service-name+)))
    (is (eq :active (cordis:fiber-state fiber)))
    (dolist (call (list (lambda () (subprocess-resolve-executable runtime "sh"))
                        (lambda () (subprocess-terminal-environment runtime))
                        (lambda () (subprocess-spawn
                                    runtime (spec :argv #("/bin/true"))))
                        (lambda () (subprocess-spawn-terminal
                                    runtime (list :argv #("/bin/sh"))))))
      (let ((condition (signaled-condition call)))
        (is (typep condition 'unimplemented-operation-error))))
    (cordis:fiber-dispose fiber)))

;;; ---------------------------------------------------------------------------
;;; Spawn, ownership, and disposal
;;; ---------------------------------------------------------------------------

(test a-spawn-through-the-service-yields-a-managed-handle
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((handle (subprocess-spawn
                   runtime (spec :argv (sh-argv runtime "printf hi")
                                 :stdout (collect-mode 1024)
                                 :stderr :inherit))))
      (is (typep handle 'local-subprocess-handle))
      (is (equal (list :exit-code 0 :signal nil)
                 (subprocess-handle-done handle)))
      (is (string= "hi" (collected-text handle :stdout))))))

(test a-handle-is-forgotten-once-its-managed-range-is-empty
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((handle (subprocess-spawn
                   runtime (spec :argv (sh-argv runtime "true")
                                 :stdout :inherit
                                 :stderr :inherit))))
      (subprocess-handle-done handle)
      (subprocess-handle-wait-for-exit handle)
      (is (wait-until (lambda () (null (live-handles runtime)))
                      :seconds 5)))))

(test disposing-the-service-terminates-every-live-process
  (multiple-value-bind (runtime fiber)
      (load-runtime :spill-dir (make-scratch-dir))
    (let ((handle (subprocess-spawn
                   runtime (spec :argv (sh-argv runtime "sleep 30")
                                 :stdout :inherit
                                 :stderr :inherit
                                 :grace-ms 5000))))
      (is (= 1 (length (live-handles runtime))))
      (cordis:fiber-dispose fiber)
      ;; disposal terminates, waits, and forgets, so the handle is settled and
      ;; the runtime no longer owns it by the time the call returns
      (is (equal (list :exit-code nil :signal :sigterm)
                 (subprocess-handle-done handle)))
      (is (null (live-handles runtime))))))
