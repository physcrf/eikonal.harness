;;;; service.lisp --- the seam's service contract
;;;;
;;;; Port of tests/service.spec.ts.  The original's `StubSubprocessRuntime' is a
;;;; minimal concrete provider — the seam is spawn-only, so a hand-built handle is
;;;; all an implementation owes the abstract class — and the three cases here are
;;;; its registration, the duplicate-service refusal, and the scrub.

(in-package #:eikonal.harness.subprocess.subprocess/tests)

(in-suite subprocess-suite)

;;; ---------------------------------------------------------------------------
;;; A minimal concrete provider
;;; ---------------------------------------------------------------------------

(cordis:defservice stub-runtime (subprocess-runtime) ())

(defmethod subprocess-terminal-environment ((runtime stub-runtime) &optional signal)
  (declare (ignore runtime signal))
  (list :platform :posix))

(defmethod subprocess-resolve-executable ((runtime stub-runtime) command
                                          &optional env signal)
  (declare (ignore runtime env signal))
  (format nil "/bin/~a" command))

(defclass stub-handle (subprocess-handle) ())

(defmethod subprocess-handle-done ((handle stub-handle))
  (declare (ignore handle))
  (list :exit-code 0 :signal nil))

(defmethod subprocess-handle-terminate ((handle stub-handle))
  (declare (ignore handle))
  nil)

(defmethod subprocess-handle-wait-for-exit ((handle stub-handle) &optional signal)
  (declare (ignore handle signal))
  t)

(defclass stub-output-reader (subprocess-output-reader) ())

(defmethod subprocess-output-reader-read-from ((reader stub-output-reader) from-byte)
  (declare (ignore reader from-byte))
  (list :text "" :next-offset 0 :lossy nil))

(defmethod subprocess-spawn ((runtime stub-runtime) spec)
  "A hand-built handle: the seam is spawn-only, so this is all an implementation owes."
  (declare (ignore runtime))
  (make-instance
   'stub-handle
   :collected (when (collect-mode-p (stdio-stdout (spawn-spec-stdio spec)))
                (list :stdout (make-instance 'stub-output-reader)))))

(cordis:defservice stub-runtime-twin (stub-runtime) ())

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test a-concrete-provider-registers-as-subprocess-and-serves-the-abstract-api
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'stub-runtime)))
    (is (eq :active (cordis:fiber-state fiber)))
    (let ((runtime (cordis:context-get ctx +subprocess-service-name+)))
      ;; The service name is the base class's, so a consumer reading the seam's
      ;; own constant finds a provider whatever the provider is called.
      (is (typep runtime 'stub-runtime))
      (is (string= "/bin/true" (subprocess-resolve-executable runtime "true")))
      (is (equal (list :platform :posix)
                 (subprocess-terminal-environment runtime)))
      (let ((handle (subprocess-spawn runtime (sample-spec))))
        (is (typep handle 'subprocess-handle))
        (is (null (subprocess-handle-stdin handle)))
        (is (equal (list :text "" :next-offset 0 :lossy nil)
                   (subprocess-output-reader-read-from
                    (subprocess-collected-stdout
                     (subprocess-handle-collected handle))
                    0)))
        (subprocess-handle-terminate handle)
        (is (subprocess-handle-wait-for-exit handle))
        (is (equal (list :exit-code 0 :signal nil)
                   (subprocess-handle-done handle)))))))

(test a-piped-output-mode-yields-no-collected-reader
  ;; The reader is present exactly when the stream asked for collect mode; a
  ;; caller that asked for a raw stream gets the stream and nothing here.
  (let* ((ctx (cordis:make-context))
         (handle (progn (cordis:context-plugin ctx 'stub-runtime)
                        (subprocess-spawn
                         (cordis:context-get ctx +subprocess-service-name+)
                         (list :argv #("true") :cwd "/stub"
                               :stdio (list :stdin :ignore
                                            :stdout :pipe
                                            :stderr :inherit)
                               :grace-ms 1)))))
    (is (null (subprocess-handle-collected handle)))))

(test a-second-implementation-is-refused
  ;; One implementation per context.  The original's `ctx.plugin' rejects; here
  ;; the framework reports a failed load on the fiber instead of signalling, so
  ;; the failure is read back from the fiber's state.
  (let ((ctx (cordis:make-context)))
    (is (eq :active (cordis:fiber-state (cordis:context-plugin ctx 'stub-runtime))))
    (is (eq :failed (cordis:fiber-state
                     (cordis:context-plugin ctx 'stub-runtime-twin))))
    ;; the first implementation is still the one registered
    (is (typep (cordis:context-get ctx +subprocess-service-name+) 'stub-runtime))))

(test disposal-releases-the-service
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'stub-runtime)))
    (is (typep (cordis:context-get ctx +subprocess-service-name+) 'stub-runtime))
    (cordis:fiber-dispose fiber)
    (is (null (cordis:context-get ctx +subprocess-service-name+)))))

;;; ---------------------------------------------------------------------------
;;; The abstract members
;;; ---------------------------------------------------------------------------

(test the-base-service-implements-nothing
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'subprocess-runtime)))
    (is (eq :active (cordis:fiber-state fiber)))
    (let ((runtime (cordis:context-get ctx +subprocess-service-name+)))
      (is (signals-p (lambda () (subprocess-resolve-executable runtime "true"))))
      (is (signals-p (lambda () (subprocess-terminal-environment runtime))))
      (is (signals-p (lambda () (subprocess-spawn runtime (sample-spec)))))
      (is (signals-p (lambda () (subprocess-spawn-terminal
                                  runtime (list :argv #("bash")))))))))
