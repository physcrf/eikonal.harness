;;;; service.lisp --- the backend as a native service
;;;;
;;;; Port of the service specs in `subprocess/subprocess-local/tests'.  The
;;;; original loaded `LocalSubprocessRuntime' on a fresh context and read the
;;;; service back through `ctx.subprocess'; everything here mounts the native
;;;; instance through NATIVE-CONTEXT-PLUGIN with a `:PROVIDE' alist mapping its
;;;; native service key onto the seam's own `subprocess' key, then reads it back
;;;; with HOST-SERVICE — the route a production consumer takes.
;;;;
;;;; Differences from the source suite:
;;;;
;;;;   There is no plugin-metadata case
;;;;     The source's `the-base-service-implements-nothing' mounted the legacy
;;;;     `subprocess-runtime' plugin and asserted that the abstract class's default
;;;;     methods signal UNIMPLEMENTED-OPERATION-ERROR.  The native class is not
;;;;     that base class — it implements the seam directly — so the case is
;;;;     replaced by a behavioral one: the instance is not a
;;;;     SUBPROCESS-RUNTIME, is a native service, and serves the protocol.
;;;;
;;;;   The duplicate-implementation case is a tree-provide case
;;;;     The source relied on Cordis' duplicate-service guard when the same
;;;;     defservice plugin was loaded twice.  The native adapter provides the
;;;;     instance under +SUBPROCESS-SERVICE-NAME+, so the second mount's provide is
;;;;     what fails, and the fiber records it.

(in-package #:eikonal.harness.native.subprocess-local/tests)

(in-suite subprocess-local-suite)

(defun mount-runtime (ctx runtime)
  "Mount RUNTIME into CTX, provided under the seam's key, and answer the fiber.

The `:PROVIDE' alist is the counterpart of the source base class pinning its
service name to `subprocess': the native class is named for itself, and the
composition maps that key onto the one a consumer resolves."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services (list runtime)
         :provide (list (cons :local-subprocess-runtime +subprocess-service-name+)))))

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
  "One implementation per tree key.  Each native-context-plugin starts its own
native context, so the native side could hold two; what refuses the second is the
adapter's provide of +SUBPROCESS-SERVICE-NAME+, the same one-implementation-per-
context rule the source got from Cordis' own guard."
  (let* ((ctx (cordis:make-context))
         (first (make-local-subprocess-runtime)))
    (is (eq :active (cordis:fiber-state (mount-runtime ctx first))))
    (let ((second (mount-runtime ctx (make-local-subprocess-runtime))))
      (is (eq :failed (cordis:fiber-state second)))
      (is (typep (cordis:fiber-error second) 'cordis:duplicate-service-error)))
    ;; the first implementation is still the one registered
    (is (eq first
            (eikonal.harness.native.compat:host-service ctx +subprocess-service-name+)))))

(test the-native-service-implements-the-seam-without-the-cordis-base
  "The native class is a plain native service, not a `cordis:service' subclass.

Inheriting the seam's SUBPROCESS-RUNTIME would activate the instance a second time
once the adapter provides it under the seam's key, so this backend implements the
protocol generics directly.  The cases below read the same members a consumer
calls."
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (is (not (typep runtime 'subprocess-runtime)))
    (is (typep runtime 'eikonal.harness.native.service:service))
    (is (stringp (subprocess-resolve-executable runtime "sh")))
    (is (eq :posix (getf (subprocess-terminal-environment runtime) :platform)))))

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
